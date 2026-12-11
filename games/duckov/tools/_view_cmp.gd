extends Node3D
## 取景对比工具：同一个点，按不同机位方案各截一张，用来判定
## "能不能同时看到两面墙"。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_view_cmp.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 140
const SIZE := Vector2i(1280, 720)
const SETTLE := 24
## 取景点：站在建筑正门外若干米处，方便判断"能不能看到两面墙"
const SPOTS := [
	{"name": "t1", "pos": Vector3(96.0, 0.0, -276.0)},
	{"name": "t2", "pos": Vector3(88.0, 0.0, -252.0)},
	{"name": "t3", "pos": Vector3(141.0, 0.0, -272.0)},
]
const CASES := [
	{"name": "yaw00", "yaw": 0.0, "roll": 0.0},
	{"name": "yaw30", "yaw": 30.0, "roll": 0.0},
]

var _terrain: Node = null

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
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
	if _done or _busy or _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_terrain = _game.get_node("Terrain") as Node
		for sp in SPOTS:
			for cs in CASES:
				_queue.append({"spot": sp, "case": cs})
	_step()


func _step() -> void:
	if _queue.is_empty():
		print("[viewcmp] 全部完成")
		_done = true
		get_tree().quit(0)
		return
	_busy = true
	var job: Dictionary = _queue.pop_front()
	var spot: Dictionary = job["spot"] as Dictionary
	var cfg: Dictionary = job["case"] as Dictionary
	var yaw: float = float(cfg["yaw"])
	var roll: float = float(cfg["roll"])
	var p: Vector3 = spot["pos"] as Vector3
	var gy := _terrain.call("height_at", p.x, p.z) as float
	_player.global_position = Vector3(p.x, gy + 0.2, p.z)
	_cam.set_process(true)
	_cam.set("yaw_degrees", yaw)
	_cam.call("set_distance", float(_cam.get("distance")))
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	if absf(roll) > 0.001:
		# 只做画面倾斜（绕视线轴 roll），机位不动
		_cam.set_process(false)
		_cam.rotate_object_local(Vector3(0.0, 0.0, 1.0), deg_to_rad(roll))
		await _settle()
	_shoot("res://games/duckov/tools/_vc_%s_%s.png" % [
		String(spot["name"]), String(cfg["name"])], cfg)
	_busy = false
	_step()


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


func _shoot(path: String, cfg: Dictionary) -> void:
	var img := _vp.get_texture().get_image()
	print("[viewcmp] %s yaw=%.1f roll=%.1f cam=%s err=%d" % [
		path, float(cfg["yaw"]), float(cfg["roll"]),
		str(_cam.global_position), img.save_png(path)])
