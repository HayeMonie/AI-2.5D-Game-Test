extends Node3D
## 法线着色取证：把关卡所有网格临时换成"按世界法线涂色"的材质后截图，
## 再统计屏幕像素——朝 ±X 的墙涂红、朝 ±Z 的墙涂蓝、水平面涂灰。
## 这样"画面里有几面墙、各占多少像素"可以直接数出来，不用靠肉眼猜。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_nrm_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 130
const SETTLE := 26
const SPOTS := [
	{"name": "house", "pos": Vector3(603.0, 0.0, -458.0)},
	{"name": "shop", "pos": Vector3(256.0, 0.0, -519.0)},
]
const YAWS := [0.0, 30.0, 45.0]

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_back;
void fragment() {
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (n.y > 0.6) {
		ALBEDO = vec3(0.16, 0.16, 0.16);
	} else if (n.y < -0.6) {
		ALBEDO = vec3(0.04, 0.04, 0.04);
	} else if (abs(n.x) > abs(n.z)) {
		ALBEDO = vec3(1.0, 0.18, 0.18);
	} else {
		ALBEDO = vec3(0.18, 0.55, 1.0);
	}
}
"""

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
		_tint_all()
		for sp in SPOTS:
			for y in YAWS:
				_queue.append({"spot": sp, "yaw": y})
	_step()


## 关掉 HUD，免得统计到界面像素；再把关卡网格整体换成法线材质
func _tint_all() -> void:
	for n in _all(_game):
		if n is CanvasLayer:
			n.visible = false
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER
	mat.shader = sh
	var level := _game.get_node_or_null("LevelRender")
	if level == null:
		return
	var n_mesh := 0
	for n in _all(level):
		if n is GeometryInstance3D:
			(n as GeometryInstance3D).material_override = mat
			n_mesh += 1
	print("[nrm] 换成法线材质的可绘制对象 %d 个" % n_mesh)


func _step() -> void:
	if _queue.is_empty():
		print("[nrm] 全部完成")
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
	_shoot("res://games/duckov/tools/_nrm_%s_y%02d.png" % [
		String(sp["name"]), int(yaw)], yaw)
	_busy = false
	_step()


func _settle() -> void:
	for _i in range(SETTLE):
		await RenderingServer.frame_post_draw


## 数一数屏幕上有多少像素是"朝 ±X 的墙"（红）和"朝 ±Z 的墙"（蓝）
func _shoot(path: String, yaw: float) -> void:
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	var nx := 0
	var nz := 0
	var nf := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			if c.r - c.b > 0.15:
				nx += 1
			elif c.b - c.r > 0.15:
				nz += 1
			elif absf(c.r - c.b) <= 0.15 and c.r < 0.4:
				nf += 1
	var tot := (img.get_width() / 2) * (img.get_height() / 2)
	print("[nrm] %s err=%d yaw=%2.0f  朝±X墙 %.1f%%  朝±Z墙 %.1f%%  水平面 %.1f%%" % [
		path, err, yaw, 100.0 * float(nx) / tot, 100.0 * float(nz) / tot,
		100.0 * float(nf) / tot])


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
