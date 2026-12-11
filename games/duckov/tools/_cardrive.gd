extends Node3D
## 临时诊断：在真实关卡里从出生点朝各方向开 6 秒，看车到底能走多远、卡在哪。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_cardrive.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 90
const RUN := 360
const VEH := "res://games/duckov/scenes/vehicle.tscn"

var _main: Node3D = null
var _spawn := Vector3.ZERO
var _n := 0
var _i := 0
var _v: Vehicle = null
var _d: TestDriver = null
var _phase := 0
var _start := Vector3.ZERO
var _last := Vector3.ZERO
var _stuck_at := Vector3.ZERO
var _angles: Array[float] = []


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	for i in 8:
		_angles.append(TAU * float(i) / 8.0)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n == WAIT:
		var lv := _main.get_node("LevelCollision") as LevelCollision
		_spawn = lv.spawn_position
		# 停车场那 6 辆车会挡路，先清掉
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
		_last = _start
		return
	_d.input = Vector2(0.0, 1.0)
	if _phase % 30 == 0:
		var moved := Vector2(_v.global_position.x - _last.x, _v.global_position.z - _last.z).length()
		print("    t=%.1fs  pos=(%.1f,%.2f,%.1f)  v=%.2f  半秒位移=%.2f m" % [
			float(_phase) / 60.0, _v.global_position.x, _v.global_position.y,
			_v.global_position.z, _v.speed(), moved])
		_last = _v.global_position
	if _phase >= RUN:
		var total := Vector2(_v.global_position.x - _start.x, _v.global_position.z - _start.z).length()
		print("  >> 方向 %3d°  6s 共走 %.1f m  末速 %.2f m/s  起点 y=%.2f 终点 y=%.2f" % [
			int(rad_to_deg(_angles[_i])), total, _v.speed(), _start.y, _v.global_position.y])
		_v.queue_free()
		_d.queue_free()
		_v = null
		_d = null
		_phase = 0
		_i += 1


func _begin(a: float) -> void:
	_v = (load(VEH) as PackedScene).instantiate() as Vehicle
	_v.def_id = "vehicle_sedan"
	_v.start_heading_degrees = rad_to_deg(a)
	add_child(_v)
	_v.global_position = _spawn + Vector3(0.0, 1.5, 0.0)
	_d = TestDriver.new()
	add_child(_d)
	_phase = 0
	print("[cardrive] 方向 %d° 起点 %s" % [int(rad_to_deg(a)), str(_spawn)])
