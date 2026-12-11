extends Node3D
## 取景排查工具：同一个点，按不同机位水平偏转各截一张，
## 用来核对"能不能同时看到两面墙"。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_yaw_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 90
const SIZE := Vector2i(1280, 720)
const SPOT := Vector3(687.0, 0.0, -472.0)
const YAWS := [0.0, 30.0]
const SETTLE := 30

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _queue: Array = []
var _done := false
var _busy := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames < WARMUP:
		return
	if _busy:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_terrain = _game.get_node("Terrain") as Node
		for y in YAWS:
			_queue.append(y)
	_step()


func _step() -> void:
	if _queue.is_empty():
		print("[yawshot] 全部完成")
		_done = true
		get_tree().quit(0)
		return
	_busy = true
	var yaw: float = _queue.pop_front()
	var gy := _terrain.call("height_at", SPOT.x, SPOT.z) as float
	_player.global_position = Vector3(SPOT.x, gy + 0.2, SPOT.z)
	_cam.set("yaw_degrees", yaw)
	_cam.call("set_distance", _cam.get("distance"))
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	_shoot("res://games/duckov/tools/_yaw_%02d.png" % int(yaw), yaw)


func _shoot(path: String, yaw: float) -> void:
	# 等相机 / 物理 / 遮挡淡入淡出都稳定下来再存盘
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	print("[yawshot] %s err=%d yaw=%.1f cam=%s" % [
		path, img.save_png(path), yaw, str(_cam.global_position)])
	_busy = false
	_step()
