extends Node3D
## 临时诊断：单方向真开车，逐帧打印位置/速度/碰撞/前方地面，看清卡在哪。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_drive1.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const VEH := "res://games/duckov/scenes/vehicle.tscn"
const WAIT := 90
const RUN := 420
## 要跑的方向（度）
const DIR := 270.0

var _main: Node3D = null
var _spawn := Vector3.ZERO
var _n := 0
var _phase := 0
var _v: Vehicle = null
var _d: TestDriver = null
var _stuck := 0
var _prev := Vector3.ZERO


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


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
	if _v == null:
		_v = (load(VEH) as PackedScene).instantiate() as Vehicle
		_v.def_id = "vehicle_sedan"
		_v.start_heading_degrees = DIR
		add_child(_v)
		_v.global_position = _spawn + Vector3(0.0, 1.5, 0.0)
		_d = TestDriver.new()
		add_child(_d)
		_phase = 0
		return
	_phase += 1
	if _phase == 1:
		_v.enter(_d, 0)
		_prev = _v.global_position
		print("[drive1] 起点 %s 方向 %.0f°" % [str(_v.global_position), DIR])
		return
	_d.input = Vector2(0.0, 1.0)
	var p := _v.global_position
	var step := Vector2(p.x - _prev.x, p.z - _prev.z).length()
	_prev = p
	if _phase % 4 == 0 or _v.speed() < 2.0:
		print("[drive1] f%-4d pos=(%.2f,%.2f,%.2f) spd=%.2f step=%.3f %s" % [
			_phase, p.x, p.y, p.z, _v.speed(), step, _ahead()])
		for i in _v.get_slide_collision_count():
			var c := _v.get_slide_collision(i)
			var cn: Node3D = c.get_collider() as Node3D
			print("          撞 %s n=(%.2f,%.2f,%.2f) p=(%.2f,%.2f,%.2f)" % [
				str(cn.name) if cn != null else "?", c.get_normal().x, c.get_normal().y,
				c.get_normal().z, c.get_position(0).x, c.get_position(0).y, c.get_position(0).z])
	if _v.speed() < 0.6:
		_stuck += 1
	else:
		_stuck = 0
	if _phase >= RUN or _stuck > 30:
		get_tree().quit(0)


## 车头前方每 0.4 m 探一次地面高度（相对车底），看前面到底是坡还是立面
func _ahead() -> String:
	var space := get_world_3d().direct_space_state
	var fwd := Vector3(sin(deg_to_rad(DIR)), 0.0, cos(deg_to_rad(DIR)))
	var base := _v.global_position
	var out := "前:"
	var k := 1
	while k <= 6:
		var d := float(k) * 0.4
		var p := base + fwd * (1.6 + d)
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(p.x, base.y + 1.0, p.z), Vector3(p.x, base.y - 1.0, p.z), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			out += "- "
		else:
			var hp: Vector3 = r["position"]
			out += "%.0f " % ((hp.y - base.y) * 100.0)
		k += 1
	return out
