extends Node3D
## 定点取景工具：把玩家瞬移到指定坐标，按不同机位偏转角各截一张，
## 用来核对"能不能同时看到两面墙"这种取景问题。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/spot_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 90
const SIZE := Vector2i(1280, 720)
## 取景点：{位置, 名字}
const SPOTS := [
	[Vector3(256.0, 0.0, -519.0), "shop"],
	[Vector3(278.0, 0.0, -471.0), "steel"],
	[Vector3(215.0, 0.0, -395.0), "booth"],
]
## 要对比的机位水平偏转（度）
const YAWS := [0.0, 30.0]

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
		for s in SPOTS:
			for y in YAWS:
				_queue.append([s[0], s[1], y])
	_step()


func _step() -> void:
	if _queue.is_empty():
		print("[spot] 全部完成")
		_done = true
		get_tree().quit(0)
		return
	_busy = true
	var job = _queue.pop_front()
	var p: Vector3 = job[0]
	var tag: String = job[1]
	var yaw: float = job[2]
	var gy := _terrain.call("height_at", p.x, p.z) as float
	_player.global_position = Vector3(p.x, gy + 0.2, p.z)
	_cam.set("yaw_degrees", yaw)
	_cam.call("set_distance", _cam.get("distance"))
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	_shoot("res://games/duckov/tools/_spot_%s_yaw%02d.png" % [tag, int(yaw)])


## 等两帧（位置改完要等相机 / 物理跟上）再存盘
func _shoot(path: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	print("[spot] %s err=%d player=%s" % [path, img.save_png(path), str(_player.global_position)])
	_busy = false
	_step()
