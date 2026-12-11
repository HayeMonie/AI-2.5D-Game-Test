extends Node3D
## 临时诊断：出生点附近，车（Box）和玩家（Capsule）分别能走多远、被什么挡住。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_carprobe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 90
const RANGE := 70.0
const STEP := 2.0

var _n := 0
var _main: Node3D = null
var _spawn := Vector3.ZERO


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n > WAIT:
		return
	var lv := _main.get_node("LevelCollision") as LevelCollision
	_spawn = lv.spawn_position
	var space := get_world_3d().direct_space_state
	print("[carprobe] spawn=%s" % str(_spawn))

	# 1) 16 个方向：车 vs 人 的可通行距离
	for i in 16:
		var a := TAU * float(i) / 16.0
		var dir := Vector3(sin(a), 0.0, cos(a))
		var car := _safe_frac(space, _spawn + Vector3(0.0, 0.9, 0.0), dir * RANGE,
			_box(Vector3(1.9, 1.25, 3.2)), a)
		var man := _safe_frac(space, _spawn + Vector3(0.0, 0.9, 0.0), dir * RANGE, _capsule(0.4, 1.5), 0.0)
		print("  dir %3d°  车 %6.1f m   人 %6.1f m" % [
			int(rad_to_deg(a)), car * RANGE, man * RANGE])

	# 2) 被挡住的方向：看挡路的是什么
	for i in 16:
		var a := TAU * float(i) / 16.0
		var dir := Vector3(sin(a), 0.0, cos(a))
		var f := _safe_frac(space, _spawn + Vector3(0.0, 0.9, 0.0), dir * RANGE,
			_box(Vector3(1.9, 1.25, 3.2)), a)
		if f > 0.98:
			continue
		var at := _spawn + Vector3(0.0, 0.9, 0.0) + dir * RANGE * maxf(f, 0.0) + dir * 1.0
		print("[carprobe] 方向 %d° 在 %.1f m 处被挡，近旁碰撞体：" % [int(rad_to_deg(a)), f * RANGE])
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = _box(Vector3(1.9, 1.25, 3.2))
		q.transform = Transform3D(Basis.IDENTITY.rotated(Vector3.UP, a), at)
		q.collision_mask = 1
		var hits := space.intersect_shape(q, 8)
		for h in hits:
			var b := h["collider"] as Node3D
			if b == null:
				continue
			var bp: Vector3 = b.global_position
			print("    %s  owner=%s  dist=%.1f" % [
				b.name, str(b.owner.name if b.owner != null else "-"), bp.distance_to(_spawn)])
	get_tree().quit(0)


func _safe_frac(space: PhysicsDirectSpaceState3D, from: Vector3, motion: Vector3, shape: Shape3D, yaw: float) -> float:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY.rotated(Vector3.UP, yaw), from)
	q.motion = motion
	q.collision_mask = 1
	q.margin = 0.02
	var r := space.cast_motion(q)
	return float(r[0])


func _box(size: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = size
	return b


func _capsule(radius: float, height: float) -> CapsuleShape3D:
	var c := CapsuleShape3D.new()
	c.radius = radius
	c.height = height
	return c
