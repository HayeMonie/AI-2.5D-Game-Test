extends Node3D
## 机位体检：同一取景点，按不同水平偏转各截一张，并量化"两族墙在屏幕上摊开多少"。
## 判据：把世界 +X / +Z 两个水平轴投影到屏幕上，量它们的夹角。
##   夹角接近 0/180 度 -> 有一族墙被压成一条线（只能看到正对的那面墙）
##   夹角接近 90 度    -> 两族墙都摊开（等距视角）
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_yawcheck.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 130
const SETTLE := 26
## 取景点：站在建筑正门外若干米处，方便判断"能不能看到两面墙"
const SPOTS := [
	{"name": "gas", "pos": Vector3(200.8, 0.0, -69.1)},
	{"name": "stonegate", "pos": Vector3(329.1, 0.0, -279.3)},
]
const YAWS := [30.0]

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
	if _done or _busy or _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_terrain = _game.get_node("Terrain") as Node
		for sp in SPOTS:
			for y in YAWS:
				_queue.append({"spot": sp, "yaw": y})
	_step()


func _step() -> void:
	if _queue.is_empty():
		print("[yawcheck] 全部完成")
		_done = true
		get_tree().quit(0)
		return
	_busy = true
	var job: Dictionary = _queue.pop_front()
	var sp: Dictionary = job["spot"] as Dictionary
	var yaw: float = float(job["yaw"])
	var p: Vector3 = sp["pos"] as Vector3
	var gy := _terrain.call("height_at", p.x, p.z) as float
	_player.global_position = Vector3(p.x, gy + 0.2, p.z)
	_cam.set("yaw_degrees", yaw)
	_cam.call("set_distance", _cam.get("distance"))
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	_shoot("res://games/duckov/tools/_yc_%s_y%02d.png" % [
		String(sp["name"]), int(yaw)], sp, yaw)
	_busy = false
	_step()


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


## 量两个水平轴在屏幕上的夹角，作为"两族墙是否同时摊开"的硬指标
func _axis_angle(origin: Vector3) -> float:
	var o := _cam.unproject_position(origin)
	var ax := _cam.unproject_position(origin + Vector3(4.0, 0.0, 0.0)) - o
	var az := _cam.unproject_position(origin + Vector3(0.0, 0.0, 4.0)) - o
	if ax.length() < 0.5 or az.length() < 0.5:
		return -1.0
	return rad_to_deg(absf(ax.angle_to(az)))


func _shoot(path: String, sp: Dictionary, yaw: float) -> void:
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	var org := _player.global_position + Vector3(0.0, 1.0, 0.0)
	var fwd := -_cam.global_transform.basis.z
	var pitch := rad_to_deg(asin(-fwd.y))
	var head := rad_to_deg(atan2(fwd.x, fwd.z))
	print("[yawcheck] %s err=%d yaw=%.0f 视线俯角=%.1f 视线方位=%+.1f 轴夹角=%.1f cam=%s" % [
		path, err, yaw, pitch, head, _axis_angle(org), str(_cam.global_position)])
