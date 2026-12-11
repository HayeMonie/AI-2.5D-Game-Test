class_name RustPose
extends Node
## 锈潮单位的"程序化动画"：fbx 里只有一帧静态姿态（没有 AnimationPlayer 片段），
## 所以这里直接在 _process 里驱动骨骼。
##
## 干什么：
##   * 走路：四肢按速度前后摆（左右反相、手脚反相），躯干上下起伏 + 左右摇 + 前倾
##   * 待机：呼吸起伏（幅度很小，不动的话像锈住的机器）
##   * 攻击：一次前冲（`lunge()`，由 `_hit_player()` 触发）
##   * 死亡：整体倒地（`play_death()`，由 `_die()` 触发）
##
## 为什么不用 AnimationPlayer：动画片段得回 Blender 做（本机没装），而这套骨架
## 是 AI 生成的、骨骼名一半是 bone_02 这种，重做动画的代价远高于先摆起来。
## 等真有了片段，把这个节点摘掉换成 AnimationTree 即可，接口就三个：
## `lunge()` / `play_death()` / `set_busy()`。

## 步频：待机时也慢慢晃，走动时按速度加快（每 m/s 多 0.35 个周期）
const BASE_RATE := 0.35
const RATE_PER_SPEED := 0.35
## 摆幅（弧度）：腿最大，翅膀其次，手臂小一点
const LEG_SWING := 0.55
const ARM_SWING := 0.34
const WING_SWING := 0.60
const TAIL_SWING := 0.30
## 躯干：起伏 / 侧摇 / 前倾
const BOB := 0.055
const ROLL := 0.05
const PITCH := 0.10
## 前冲距离（米）与回弹速度
const LUNGE_DIST := 0.38
const LUNGE_DECAY := 4.0
## 参考步速：单位跑到这个速度时摆幅拉满
const REF_SPEED := 2.5

const LEG_KEYS := ["thigh", "calf", "shin", "foot", "ankle", "knee", "leg",
	"upleg", "lowleg", "upperleg", "lowerleg"]
const ARM_KEYS := ["arm", "hand", "clavicle", "shoulder", "forearm", "wing",
	"elbow", "wrist"]
const TAIL_KEYS := ["tail"]
const SKIP_KEYS := ["root", "pelvis", "hips", "spine", "chest", "torso", "neck", "head"]

var host: Node3D = null
var model: Node3D = null
var pivot: Node3D = null
var skeleton: Skeleton3D = null

var _limbs: Array[Dictionary] = []
var _phase := 0.0
var _t := 0.0
var _amp := 0.0
var _speed := 0.0
var _lunge := 0.0
var _dead := false
var _busy := false
var _model_base_pos := Vector3.ZERO
var _model_base_rot := Vector3.ZERO
var _pivot_base := Vector3.ZERO
var _pivot_captured := false


## 在挂好的模型上装一套姿态驱动。没有骨架就只做躯干起伏（方块占位体 / SC2 剪影
## 走这条路），有骨架才摆四肢。
static func install(p_host: Node3D, p_model: Node3D, p_pivot: Node3D) -> RustPose:
	var pose := RustPose.new()
	pose.name = "RustPose"
	pose.host = p_host
	pose.model = p_model
	pose.pivot = p_pivot
	pose._model_base_pos = p_model.position
	pose._model_base_rot = Vector3(p_model.rotation.x, p_model.rotation.y, p_model.rotation.z)
	for d in RustUnit.descendants_of(p_model):
		if d is Skeleton3D:
			pose.skeleton = d as Skeleton3D
			break
	if pose.skeleton != null:
		pose._classify()
	p_pivot.add_child(pose)
	return pose


# ---------------------------------------------------------------- 骨骼分类

## 先按名字认（Gnawer / Butcher 这类有 clavicle_l / upperarm_l 的骨架），
## 认不出来再按"末端骨骼的高度"猜（Husk 全是 bone_02 这种名字）：
## 低于骨架中线的末端当腿，高于的当手/翅。
func _classify() -> void:
	var n := skeleton.get_bone_count()
	var child_count: Array = []
	for i in n:
		child_count.append(0)
	for i in n:
		var p := skeleton.get_bone_parent(i)
		if p >= 0 and p < n:
			child_count[p] = int(child_count[p]) + 1
	var mid := 0.0
	var heights: Array = []
	for i in n:
		var y := skeleton.get_bone_global_rest(i).origin.y
		heights.append(y)
		mid += y
	mid = mid / maxf(n, 1)

	var legs: Array = []
	var arms: Array = []
	var wings: Array = []
	var tails: Array = []
	for i in n:
		var nm := skeleton.get_bone_name(i).to_lower()
		if _any_match(nm, SKIP_KEYS):
			continue
		if _any_match(nm, TAIL_KEYS):
			tails.append(i)
		elif _any_match(nm, ["wing"]):
			wings.append(i)
		elif _any_match(nm, LEG_KEYS):
			legs.append(i)
		elif _any_match(nm, ARM_KEYS):
			arms.append(i)
	if legs.size() < 2:
		for i in n:
			if int(child_count[i]) > 0:
				continue
			if float(heights[i]) < mid and legs.size() < 4:
				legs.append(i)
	if arms.size() < 2 and wings.size() < 2:
		for i in n:
			if int(child_count[i]) > 0 or legs.has(i):
				continue
			if float(heights[i]) >= mid and arms.size() < 4:
				arms.append(i)
	for i in legs:
		_limbs.append(_limb(i, "leg", LEG_SWING, 0.0))
	for i in arms:
		_limbs.append(_limb(i, "arm", ARM_SWING, PI))
	for i in wings:
		_limbs.append(_limb(i, "wing", WING_SWING, PI * 0.5))
	for i in tails:
		_limbs.append(_limb(i, "tail", TAIL_SWING, PI * 0.25))
	# 认不出左右时同侧四肢会同相摆动，走起来像踩高跷，这里兜底隔一个反相
	_alternate("leg")
	_alternate("arm")
	_alternate("wing")


## 同类肢体里相位全一样的（说明左右没认出来），按索引隔一个反相。
## 认出来了就别动——`_limb()` 给的左右反相已经是对的。
func _alternate(kind: String) -> void:
	var idx: Array[int] = []
	for k in _limbs.size():
		if String(_limbs[k]["kind"]) == kind:
			idx.append(k)
	if idx.size() < 2:
		return
	var first := float(_limbs[idx[0]]["off"])
	for k in idx:
		if absf(float(_limbs[k]["off"]) - first) > 0.01:
			return
	for n in idx.size():
		_limbs[idx[n]]["off"] = first + (0.0 if n % 2 == 0 else PI)


func _limb(i: int, kind: String, swing: float, phase_off: float) -> Dictionary:
	var side := 1.0
	var nm := skeleton.get_bone_name(i).to_lower()
	if nm.ends_with("_l") or nm.begins_with("left") or nm.ends_with(".l"):
		side = -1.0
	elif nm.ends_with("_r") or nm.begins_with("right") or nm.ends_with(".r"):
		side = 1.0
	elif skeleton.get_bone_global_rest(i).origin.x < 0.0:
		side = -1.0
	return {
		"bone": i,
		"kind": kind,
		"swing": swing,
		# 左右反相：同侧的腿和手也反相，走起来才不是顺拐
		"off": phase_off + (0.0 if side > 0.0 else PI),
		# Godot 4 的 Skeleton3D 没有 get_bone_pose_rest()，只有 get_bone_rest()。
		# 写错不会编译报错，只在运行时刷一行 Invalid call，然后 rest 变 null、
		# 每帧算姿态时再静默失败——结果就是"模型挂上了但一动不动"。
		"rest": skeleton.get_bone_rest(i),
		"name": skeleton.get_bone_name(i),
	}


func _any_match(nm: String, keys: Array) -> bool:
	for k in keys:
		if nm.contains(String(k)):
			return true
	return false


# ---------------------------------------------------------------- 每帧

func _process(delta: float) -> void:
	if _dead or model == null:
		return
	if not _pivot_captured and pivot != null:
		_pivot_base = pivot.position
		_pivot_captured = true
	_t += delta
	_speed = _read_speed()
	_amp = clampf(_speed / REF_SPEED, 0.0, 1.0)
	var rate := BASE_RATE + _speed * RATE_PER_SPEED
	_phase += delta * rate * TAU
	_drive_limbs()
	_drive_torso(delta)


func _read_speed() -> float:
	if host == null or not is_instance_valid(host):
		return 0.0
	var v = host.get("velocity")
	if v == null or not (v is Vector3):
		return 0.0
	var lv := v as Vector3
	return Vector2(lv.x, lv.z).length()


func _drive_limbs() -> void:
	if skeleton == null:
		return
	var extra := 0.0
	if _busy:
		# 啃食者拆东西时手臂高频小幅抖，跟走路那套低频摆动区分开
		extra = sin(_t * 26.0) * 0.30
	for l in _limbs:
		var i := int(l["bone"])
		var swing := float(l["swing"])
		var rest = l["rest"]
		if rest == null:
			# rest 没取到就别摆这根：继续算下去只会每帧刷一行 Invalid call
			continue
		var a := sin(_phase + float(l["off"])) * swing * _amp
		if String(l["kind"]) == "arm":
			a += extra
		var axis := Vector3.RIGHT
		if String(l["kind"]) == "wing":
			axis = Vector3.FORWARD
		elif String(l["kind"]) == "tail":
			axis = Vector3.UP
		var q := Quaternion(rest.basis.orthonormalized()) * Quaternion(axis, a)
		skeleton.set_bone_pose_rotation(i, q)


func _drive_torso(delta: float) -> void:
	var bob := absf(sin(_phase)) * BOB * _amp
	# 待机呼吸：静止时留一点点起伏，不然像关机了
	bob += sin(_t * 1.4) * 0.008 * (1.0 - _amp)
	model.position.y = _model_base_pos.y + bob
	model.rotation.z = _model_base_rot.z + sin(_phase) * ROLL * _amp
	model.rotation.x = _model_base_rot.x + PITCH * _amp + _lunge * 0.22
	if _lunge > 0.0:
		_lunge = maxf(_lunge - delta * LUNGE_DECAY, 0.0)
	if pivot != null and _pivot_captured:
		pivot.position.z = _pivot_base.z + _lunge * LUNGE_DIST


# ---------------------------------------------------------------- 对外接口

## 一次前冲（近战命中时调）。重复调用只会把冲量顶满，不会叠加飞出去。
func lunge(strength := 1.0) -> void:
	if _dead:
		return
	_lunge = minf(maxf(_lunge, 0.0) + strength, 1.0)


## 拆设备 / 进食中的手臂高频动作
func set_busy(on: bool) -> void:
	_busy = on


## 倒地。骨架保持最后一帧的姿态，整体翻过去，1.6 s 后单位自毁。
func play_death() -> void:
	if _dead:
		return
	_dead = true
	if pivot == null:
		return
	if not _pivot_captured:
		_pivot_base = pivot.position
		_pivot_captured = true
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(pivot, "rotation:x", -PI * 0.5, 0.32).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(pivot, "position:y", _pivot_base.y + 0.12, 0.32)


## 调试用：看它到底在不在动
func debug_line() -> String:
	if skeleton == null:
		return "无骨架（只做躯干起伏） 速度%.2f 幅度%.2f" % [_speed, _amp]
	var l := _limbs[0] if _limbs.size() > 0 else {}
	var b := -1
	if not l.is_empty():
		b = int(l["bone"])
	var ang := 0.0
	if b >= 0:
		ang = skeleton.get_bone_pose_rotation(b).get_angle() * 2.0
	return "骨骼%d 驱动%d根<%s> 速度%.2f 幅度%.2f 相位%.2f 首骨转角%.2f" % [
		skeleton.get_bone_count(), _limbs.size(),
		",".join(_kinds()), _speed, _amp, _phase, ang]


func _kinds() -> PackedStringArray:
	var out := PackedStringArray()
	for l in _limbs:
		var k := String(l["kind"])
		if not out.has(k):
			out.append(k)
	return out
