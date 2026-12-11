class_name Butcher
extends RustUnit
## 屠夫（文档 §5）：载具的硬 counter，也是及格线 3 最强的一把枪。
##
## 它不是"只打车"的硬规则，而是权重算出来的（§2.4）：
##   行驶的车 = 12×1.5 + 10×3.0 = 48；奔跑的人 = 6×1.5 + 2×3.0 = 15 → 永远先选车。
## 对徒步玩家只在极近距离顺手一下（§5.2），不是目标。
##
## 四条追击上限全部来自既有机制，没有一条是写死的（§5.4）：
##   1) 分区边界 —— 没仇恨时不离开本分区；被仇恨拉出去可以，仇恨断了走 RETURN 回巢（v4 §3）
##   2) POI 衰减 —— 它追的是位置不是人，位置过期就扑空
##   3) 甩脱判定 —— 脱离热源自 lose_heat_sec 秒后放弃
##   4) 安全区硬边界 —— 目标 / 车辆进区立刻断仇恨回巢，圆心不得越过圆环
##
## 速度 5.0 m/s 是结构性的：必须慢于本项目最慢的车（装甲运兵车 6.75），
## 否则"开车"没有解法、驾驶域直接废掉。它抓到你只有三种情况：减速、停车、或者撞了。

## 分组名。所有数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "butcher"

enum St { PATROL, CHASE, FLIP, LOSE, RETURN }

const STATE_NAME := {
	St.PATROL: "巡逻", St.CHASE: "追击", St.FLIP: "掀车", St.LOSE: "失去",
	St.RETURN: "返回",
}

## 找不到 POI 之后在最后已知位置张望多久
const LOSE_TIME := 6.0
## 掀车目标搜索半径（比接触距离宽一点，避免贴着车绕圈）
const FLIP_SCAN := 9.0
## 回巢路上被地形/建筑卡住时，往侧面绕一步的距离（m）与偏转角
const DETOUR_STEP := 34.0
const DETOUR_ANGLE := deg_to_rad(75.0)

var state: int = St.PATROL
var _goal := Vector3.ZERO
var _lose_left := 0.0
var _flip_timer := 0.0
var _melee_timer := 0.0
var _scan := 0.0
var _car: Node = null
var _body: Node3D = null
## 绕障方向：卡住一次换一边，别在同一根柱子前左右横跳
var _detour_side := 1.0
## 调试计数：掀了几次车、最后一次打到哪个部件
var flip_count := 0
var last_part_hit := ""


func _ready() -> void:
	weights = RustDefs.weights_of("butcher")
	max_hp = RustDefs.num(GROUP, "hp")
	zone_bound = true
	super._ready()
	_goal = wander_point()
	_build_mesh()


func hit_radius() -> float:
	# 模型是按 2.30 m 高摆的，肩宽约 2.0 m —— 命中体跟着模型走，
	# 否则打在它胳膊上的那一发会穿过去。
	return 0.95


func hit_height() -> float:
	return 2.30


# ---------------------------------------------------------------- 外观

## 优先用美术模型（assets/fbx/Butcher-bone.fbx）；载不进来才退回占位方块。
func _build_mesh() -> void:
	_body = attach_model("Butcher", hit_height())
	if _body != null:
		return
	_build_box_body()


func _build_box_body() -> void:
	_body = Node3D.new()
	add_child(_body)
	var mat := _mat(Color(0.30, 0.25, 0.22))
	_body.add_child(_mesh_box(Vector3(1.70, 1.30, 1.20), mat, Vector3(0.0, 1.35, 0.0)))
	_body.add_child(_mesh_box(Vector3(0.95, 0.60, 0.85), _mat(Color(0.52, 0.24, 0.14)),
		Vector3(0.0, 2.25, 0.10)))
	_body.add_child(_mesh_box(Vector3(0.45, 0.85, 0.45), mat, Vector3(-0.55, 0.45, 0.10)))
	_body.add_child(_mesh_box(Vector3(0.45, 0.85, 0.45), mat, Vector3(0.55, 0.45, -0.10)))
	# 两条掀车臂：大到能抱住车头
	for sx in [-1.0, 1.0]:
		_body.add_child(_mesh_box(Vector3(0.34, 0.34, 1.25), mat, Vector3(sx * 1.02, 1.55, 0.55)))
		_body.add_child(_mesh_box(Vector3(0.46, 0.42, 0.46), _mat(Color(0.66, 0.38, 0.16)),
			Vector3(sx * 1.02, 1.42, 1.20)))
	# 热源感受器：一圈暗红，视觉上说明"它靠热找你"
	var eye := _mesh_box(Vector3(1.10, 0.14, 0.10), _mat(Color(0.90, 0.28, 0.10)),
		Vector3(0.0, 2.20, 0.56))
	_body.add_child(eye)


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.8
	m.metallic = 0.3
	return m


func _mesh_box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi


# ---------------------------------------------------------------- 行为

func _physics_process(delta: float) -> void:
	if not alive:
		return
	if _tick_lod(delta):
		return
	if _flip_timer > 0.0:
		_flip_timer -= delta
	if _melee_timer > 0.0:
		_melee_timer -= delta
	_sense()
	_scan -= delta
	if _scan <= 0.0:
		_scan = 0.35
		_car = _nearest_car()
	match state:
		St.PATROL:
			_st_patrol(delta)
		St.CHASE:
			_st_chase(delta)
		St.FLIP:
			_st_flip(delta)
		St.LOSE:
			_st_lose(delta)
		St.RETURN:
			_st_return(delta)


func _st_patrol(delta: float) -> void:
	# 掀车不需要 POI：车贴脸了就掀（热源一直在扫）
	if _try_flip(delta):
		return
	if has_poi() and poi_score() >= RustDefs.num(GROUP, "lock_score"):
		state = St.CHASE
		_goal = poi_position()
		_lose_left = RustDefs.num(GROUP, "lose_heat_sec")
		return
	if flat_dist(_goal) < 2.5 or is_stuck():
		clear_stuck()
		_goal = wander_point()
	_move_to(_goal, RustDefs.num(GROUP, "speed"), delta)


func _st_chase(delta: float) -> void:
	# v4 §3：这里**不再**判 out_of_zone —— 被仇恨（POI）拉出本分区是允许的：
	# 玩家把车开出资源区，屠夫就该跟着出来；上限改由"仇恨断没断"来收
	#（POI 过期 → LOSE → 人还在外面就走 RETURN 回本分区）。
	# 但安全区是比分区更硬的边界：目标一进区就断仇恨、回巢。
	if RaidZone.in_safe(_goal):
		_break_off_to_home()
		return
	if _try_flip(delta):
		return
	# 上限 2：POI 会过期。有新的就刷新目标，没有就开始倒计时
	if has_poi():
		_goal = poi_position()
		_lose_left = RustDefs.num(GROUP, "lose_heat_sec")
	else:
		_lose_left -= delta
		# 上限 3：脱离热源太久 → 放弃（§5.4-3）
		if _lose_left <= 0.0:
			_to_lose()
			return
	_try_melee()
	if flat_dist(_goal) < 1.5 or is_stuck():
		clear_stuck()
		if not has_poi():
			_to_lose()
			return
	_move_to(_goal, RustDefs.num(GROUP, "speed"), delta)


func _st_flip(delta: float) -> void:
	if _car == null or not is_instance_valid(_car) or bool(_car.get("destroyed")):
		state = St.CHASE
		_car = null
		return
	if RaidZone.in_safe((_car as Node3D).global_position):
		_break_off_to_home()
		return
	if flat_dist((_car as Node3D).global_position) > RustDefs.num(GROUP, "contact") * 1.6:
		state = St.CHASE
		return
	_face_dir(_flat_dir((_car as Node3D).global_position), delta)
	_idle(delta)
	if _flip_timer > 0.0:
		return
	_flip_timer = RustDefs.num(GROUP, "flip_interval")
	# 掀车：不直接摧毁载具，只拆部件（§5.3）
	if _car.has_method("damage_random_part"):
		var part := str(_car.call("damage_random_part",
			randf_range(RustDefs.num(GROUP, "flip_min"), RustDefs.num(GROUP, "flip_max"))))
		CombatFX.flame_puff((_car as Node3D).global_position + Vector3(0.0, 1.2, 0.0),
			Color(0.85, 0.45, 0.15))
		Sfx.play_impact()
		last_part_hit = part
		flip_count += 1


func _st_lose(delta: float) -> void:
	if RaidZone.in_safe(_goal):
		_break_off_to_home()
		return
	_lose_left -= delta
	if _lose_left <= 0.0:
		# 人还在本分区外面就先回巢，别在外面就地巡逻（v4 §3）
		if out_of_zone():
			state = St.RETURN
			_goal = home_return_point()
		else:
			state = St.PATROL
			_goal = wander_point()
		return
	if has_poi() and poi_score() >= RustDefs.num(GROUP, "lock_score"):
		state = St.CHASE
		_goal = poi_position()
		_lose_left = RustDefs.num(GROUP, "lose_heat_sec")
		return
	if flat_dist(_goal) < 2.0:
		_idle(delta)
		return
	_move_to(_goal, RustDefs.num(GROUP, "speed") * 0.6, delta)


## 回巢（v4 §3）：仇恨断了、人又不在本分区里，就走回自己那一圈。
## 路上再听见合格的热源照样被拉走 —— "回巢"不是无敌，只是归位。
func _st_return(delta: float) -> void:
	if _try_flip(delta):
		return
	if RaidZone.in_safe(_goal):
		_goal = home_return_point()
	if has_poi() and poi_score() >= RustDefs.num(GROUP, "lock_score"):
		state = St.CHASE
		_goal = poi_position()
		_lose_left = RustDefs.num(GROUP, "lose_heat_sec")
		return
	if not out_of_zone():
		state = St.PATROL
		_goal = wander_point()
		return
	if flat_dist(_goal) < 2.5:
		_goal = home_return_point()
	elif is_stuck():
		# 不做寻路，只会直线走 —— 撞上房柱 / 陡坡就永远卡在那儿，等于"回不了家"。
		# 卡住就朝回巢方向的侧面迈一步再继续，换边交替，几步就能绕开。
		clear_stuck()
		_goal = _detour_point()
	_move_to(_goal, RustDefs.num(GROUP, "speed") * 0.8, delta)


## 回巢绕障点：以"回巢方向"为轴，往侧面偏 DETOUR_ANGLE 走 DETOUR_STEP 米，
## 再夹回本分区环带。夹不回去（分区空 / 几何退化）就退回回巢点本身。
func _detour_point() -> Vector3:
	var home_pt := home_return_point()
	var dir := _flat_dir(home_pt)
	if dir.length_squared() < 0.0004:
		return home_pt
	var ang := atan2(dir.x, dir.z) + DETOUR_ANGLE * _detour_side
	_detour_side = -_detour_side
	var p := global_position + Vector3(sin(ang) * DETOUR_STEP, 0.0, cos(ang) * DETOUR_STEP)
	if zone().is_empty():
		return RaidZone.keep_out(p, hit_radius())
	return RaidZone.keep_out(ZoneMap.clamp_into(zone_id, p), hit_radius())


func _to_lose() -> void:
	state = St.LOSE
	_lose_left = LOSE_TIME
	_car = null


## 目标躲进安全区 / 车辆开进安全区：立刻结束这次追击，直接回自己的分区。
## 不在这里慢慢扣 `lose_heat_sec` —— 那会让它贴着圆环站十几秒。
func _break_off_to_home() -> void:
	state = St.RETURN
	_goal = home_return_point()
	_lose_left = 0.0
	_car = null


## 车贴到能掀的距离就开掀
func _try_flip(_delta: float) -> bool:
	if _car == null or not is_instance_valid(_car):
		return false
	var c := _car as Node3D
	if c == null or bool(_car.get("destroyed")):
		return false
	if RaidZone.in_safe(c.global_position):
		_car = null
		return false
	if flat_dist(c.global_position) > RustDefs.num(GROUP, "contact"):
		return false
	state = St.FLIP
	return true


func _nearest_car() -> Node:
	var best: Node = null
	var bd := FLIP_SCAN
	for n in get_tree().get_nodes_in_group("vehicle"):
		var v := n as Node3D
		if v == null or not is_instance_valid(v) or bool(n.get("destroyed")):
			continue
		if RaidZone.in_safe(v.global_position):
			continue
		# `speed` 在 Vehicle 上是方法不是属性，get() 拿不到，得 call
		var moved := absf(float(n.call("speed")) if n.has_method("speed") else 0.0)
		# 停着的车热源也高（怠速 8），但行驶中的更值得追；距离优先，热源只做加权
		var d := flat_dist(v.global_position) - minf(moved, 8.0) * 0.15
		if d < bd:
			bd = d
			best = n
	return best


## 对徒步玩家：只在极近距离顺手一下（§5.2 权重上是"顺便"，不是目标）
func _try_melee() -> void:
	if _melee_timer > 0.0:
		return
	var p := _player()
	if p == null:
		return
	if flat_dist(p.global_position) > RustDefs.num(GROUP, "contact") * 0.7:
		return
	# 垂直够不着就不打：XZ 重叠但玩家在直升机里高悬时不能隔空近战（同类隐患）
	if absf(p.global_position.y - global_position.y) > RustDefs.num(GROUP, "contact"):
		return
	_melee_timer = RustDefs.num(GROUP, "melee_interval")
	_hit_player(RustDefs.num(GROUP, "melee_damage"))


func state_name() -> String:
	return str(STATE_NAME.get(state, "巡逻"))


func debug_line() -> String:
	return "屠夫 %s poi=%.1f 掀车%d次 最后部件=%s" % [
		state_name(), poi_score(), flip_count, last_part_hit]
