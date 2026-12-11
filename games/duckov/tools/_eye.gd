extends Node3D
## 定点取景：把角色放到指定 (x,z)，按指定机位偏转角截图。
##   EYE_SPOTS="x,z,yaw;x,z,yaw;..."  EYE_TAG=名字
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1024x640 res://games/duckov/tools/_eye.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1024, 640)
const WARMUP := 120
const SETTLE := 100

var _frames := 0
var _wait := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _queue: Array = []
var _idx := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_parse()
	print("[eye] 取景点 %d 个" % _queue.size())


func _parse() -> void:
	var raw := OS.get_environment("EYE_SPOTS")
	if raw.is_empty():
		return
	for item in raw.split(";", false):
		var parts := (item as String).split(",", false)
		if parts.size() < 3:
			continue
		_queue.append([float(parts[0]), float(parts[1]), float(parts[2])])


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_terrain = _game.get_node("Terrain") as Node
		var dr := OS.get_environment("EYE_DIST")
		if dr != "":
			_cam.set("distance", float(dr))
			_cam.set("distance_damping", 60.0)
	if _player == null or _cam == null or _terrain == null:
		return
	if _wait > 0:
		_wait -= 1
		return
	if _queue.is_empty():
		print("[eye] 全部完成")
		get_tree().quit(0)
		return
	_shoot(_queue.pop_front())


func _shoot(job: Array) -> void:
	var x: float = job[0]
	var z: float = job[1]
	var yaw: float = job[2]
	var gy := float(_terrain.call("height_at", x, z))
	_player.global_position = Vector3(x, gy + 0.2, z)
	_cam.set("yaw_degrees", yaw)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	_wait = SETTLE
	var tag := OS.get_environment("EYE_TAG")
	if tag.is_empty():
		tag = "shot"
	var path := "res://games/duckov/tools/_eye_%s_%02d_y%03d.png" % [tag, _idx, int(yaw)]
	var img := _vp.get_texture().get_image()
	print("[eye] %s player=(%.1f,%.1f,%.1f) err=%d" % [path, x, gy + 0.2, z, img.save_png(path)])
	_idx += 1
