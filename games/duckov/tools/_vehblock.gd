extends Node3D
## 临时诊断：在真实关卡里从出生点朝各方向真开车，记录卡住的位置和挡路的碰撞体。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_vehblock.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const VEH := "res://games/duckov/scenes/vehicle.tscn"
const WAIT := 90
const RUN := 420

var _main: Node3D = null
var _spawn := Vector3.ZERO
var _n := 0
var _i := 0
var _phase := 0
var _v: Vehicle = null
var _d: TestDriver = null
var _start := Vector3.ZERO
var _stuck := 0
var _angles: Array[float] = []


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	for i in 16:
		_angles.append(TAU * float(i) / 16.0)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n == WAIT:
		var lv := _main.get_node("LevelCollision") as LevelCollision
		_spawn = lv.spawn_position
		for v in get_tree().get_nodes_in_group("vehicle"):
			v.queue_free()
		return
	if _n < WAIT + 5:
		return
	_run()


func _run() -> void:
	if _v == null:
		if _i >= _angles.size():
			get_tree().quit(0)
			return
		_begin(_angles[_i])
		return
	_phase += 1
	if _phase == 1:
		_v.enter(_d, 0)
		_start = _v.global_position
		return
	_d.input = Vector2(0.0, 1.0)
	if _phase >= RUN or (_stuck > 40 and _phase > 120):
		_report()
		_v.queue_free()
		_d.queue_free()
		_v = null
		_d = null
		_phase = 0
		_stuck = 0
		_i += 1
		return
	if _phase % 10 == 0:
		if absf(_v.speed()) < 0.6:
			_stuck += 10
		else:
			_stuck = 0


func _begin(a: float) -> void:
	_v = (load(VEH) as PackedScene).instantiate() as Vehicle
	_v.def_id = "vehicle_sedan"
	_v.start_heading_degrees = rad_to_deg(a)
	add_child(_v)
	_v.global_position = _spawn + Vector3(0.0, 1.5, 0.0)
	_d = TestDriver.new()
	add_child(_d)
	_phase = 0


func _report() -> void:
	var total := Vector2(_v.global_position.x - _start.x, _v.global_position.z - _start.z).length()
	var a := _angles[_i]
	print("== 方向 %3d°  行驶 %.1f m  终点 (%.1f, %.2f, %.1f)  末速 %.2f  卡住=%s" % [
		int(rad_to_deg(a)), total, _v.global_position.x, _v.global_position.y,
		_v.global_position.z, _v.speed(), "是" if _stuck > 40 else "否"])
	var lc := _v.get_last_slide_collision()
	if lc != null:
		var n: Node3D = lc.get_collider() as Node3D
		print("   最后滑动碰撞: %s  法线=(%.2f,%.2f,%.2f)  点=(%.1f,%.2f,%.1f)" % [
			str(n.name if n != null else "-"), lc.get_normal().x, lc.get_normal().y,
			lc.get_normal().z, lc.get_position(0).x, lc.get_position(0).y, lc.get_position(0).z])
	# 车头前方一排水平射线，看撞的东西有多高
	var space := get_world_3d().direct_space_state
	var fwd := Vector3(sin(a), 0.0, cos(a))
	var base := _v.global_position
	for h in [0.05, 0.2, 0.45, 0.7, 1.0, 1.3, 1.7]:
		var f := base + fwd * 1.7 + Vector3(0.0, h, 0.0)
		var t := base + fwd * 8.0 + Vector3(0.0, h, 0.0)
		var q := PhysicsRayQueryParameters3D.create(f, t, 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			continue
		var hp: Vector3 = r["position"]
		var cn: Node3D = r["collider"] as Node3D
		print("   车前 y+%.2f  %.1f m 处撞 %s" % [h, hp.distance_to(base),
			str(cn.name if cn != null else "-")])
	# 车身两侧各探 3 m，量这条通道到底多宽
	var side := Vector3(fwd.z, 0.0, -fwd.x)
	var lw := _free_side(space, base, -side)
	var rw := _free_side(space, base, side)
	print("   通道半宽: 左 %.2f m  右 %.2f m" % [lw, rw])


func _free_side(space: PhysicsDirectSpaceState3D, base: Vector3, s: Vector3) -> float:
	var best := 6.0
	for h in [0.3, 0.9]:
		var q := PhysicsRayQueryParameters3D.create(
			base + Vector3(0.0, h, 0.0), base + s * 6.0 + Vector3(0.0, h, 0.0), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			continue
		var hp: Vector3 = r["position"]
		best = minf(best, Vector2(hp.x - base.x, hp.z - base.z).length())
	return best
