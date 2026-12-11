extends Node3D
## 动画探针：把四类锈潮单位摆出来，在前方挂一个 POI 逼它们走，
## 然后在 1.5 s / 3.5 s 各打一行 RustPose 的状态，看骨骼到底有没有被驱动。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/_rust_anim_probe.tscn

const HUSK_SCENE := preload("res://games/duckov/scenes/rust_husk.tscn")
const GNAWER_SCENE := preload("res://games/duckov/scenes/rust_gnawer.tscn")
const BUTCHER_SCENE := preload("res://games/duckov/scenes/rust_butcher.tscn")
const SWARM_SCENE := preload("res://games/duckov/scenes/rust_swarm.tscn")

## 跑几秒就退出
const RUN := 4.2
## 两帧都打印的时间点
const SHOT_A := 1.5
const SHOT_B := 3.5

var _units: Array = []
var _clock := 0.0
var _shot := 0


func _ready() -> void:
	_build_ground()
	var plan := [HUSK_SCENE, GNAWER_SCENE, BUTCHER_SCENE, SWARM_SCENE]
	for i in plan.size():
		var inst := (plan[i] as PackedScene).instantiate() as Node3D
		if inst == null:
			continue
		inst.name = "U%d" % i
		add_child(inst)
		var pos := Vector3(i * 4.0 - 6.0, 0.0, 0.0)
		if inst is RustUnit:
			(inst as RustUnit).place_at(pos)
		else:
			inst.global_position = pos
		_units.append(inst)
	print("[probe] 摆出 %d 个单位" % _units.size())


func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(cs)
	add_child(body)


func _physics_process(delta: float) -> void:
	_clock += delta
	# 每 0.4 s 补一次 POI：POI 会衰减，只发一次它们走到一半就不追了
	if fmod(_clock, 0.4) < delta:
		NoiseBus.emit_raw(Vector3(120.0, 0.0, 0.0), 1.0, 1.0, 1.0, 600.0, 0.0, "probe")
	if _shot == 0 and _clock >= SHOT_A:
		_shot = 1
		_dump("%.1fs" % SHOT_A)
	if _shot == 1 and _clock >= SHOT_B:
		_shot = 2
		_dump("%.1fs" % SHOT_B)
	if _clock >= RUN:
		_dump("end")
		get_tree().quit()


## 单位本体 + 蜂群个体：个体的姿态驱动挂在 SwarmUnit 自己身上
func _all_bodies() -> Array:
	var out: Array = []
	for n in _units:
		if is_instance_valid(n):
			out.append(n)
	for d in RustUnit.descendants_of(self):
		if d is SwarmUnit and not out.has(d):
			out.append(d)
	return out


func _dump(tag: String) -> void:
	print("[probe] ---- %s" % tag)
	for n in _all_bodies():
		if not is_instance_valid(n):
			continue
		var pose := n.get_node_or_null("ModelPivot/RustPose") as RustPose
		var spd := 0.0
		if n is CharacterBody3D:
			var v := (n as CharacterBody3D).velocity
			spd = Vector2(v.x, v.z).length()
		if pose == null:
			print("[probe] %-8s NO POSE                        spd=%.2f" % [n.name, spd])
		else:
			_dump_pose(n.name, pose, spd)


## 直接读骨架，别再依赖中文 debug_line（控制台编码会把中文吃掉）
func _dump_pose(nm: String, pose: RustPose, spd: float) -> void:
	var limbs: Array = pose._limbs
	var skel: Skeleton3D = pose.skeleton
	if skel == null:
		print("[probe] %-8s NO SKELETON                   spd=%.2f" % [nm, spd])
		return
	var kinds := PackedStringArray()
	var angs := PackedStringArray()
	for i in mini(limbs.size(), 4):
		var l: Dictionary = limbs[i]
		kinds.append("%s#%d" % [l["kind"], int(l["bone"])])
		# 取四元数的 x 分量（带符号），才能看出左右腿是不是反相
		var q := skel.get_bone_pose_rotation(int(l["bone"]))
		angs.append("%+.3f" % q.x)
	print("[probe] %-8s bones=%-3d limbs=%-2d amp=%.2f phase=%.2f | %s | qx=%s | spd=%.2f"
		% [nm, skel.get_bone_count(), limbs.size(), pose._amp, pose._phase,
			",".join(kinds), ",".join(angs), spd])
