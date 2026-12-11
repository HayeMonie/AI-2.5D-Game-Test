extends Node3D
const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(1280, 720)
const SPOTS := [
	{"id": "g1", "p": Vector2(1030.0, -300.0)},
	{"id": "g2", "p": Vector2(850.0, -120.0)},
	{"id": "g3", "p": Vector2(1660.0, -420.0)},
	{"id": "g4", "p": Vector2(1000.0, -210.0)},
]
var _vp: SubViewport = null
var _game: Node = null
var _frames := 0
var _done := false
var _cam: Camera3D = null
var _terr: Node3D = null
func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
func _process(_d: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done: return
	_done = true
	_shoot()
func _shoot() -> void:
	_cam = _game.get_node_or_null("Camera3D") as Camera3D
	if _cam != null:
		_cam.set_process(false)
		_cam.far = 4000.0
	_terr = _game.get_node_or_null("Terrain") as Node3D
	var player := _game.get_node_or_null("Player") as Node3D
	for s in SPOTS:
		var p: Vector2 = (s as Dictionary)["p"] as Vector2
		var h: float = _terr.call("height_at", p.x, p.y)
		var w: Color = _terr.call("weight_at", p.x, p.y) as Color
		print("[gshot] %s (%.0f, %.0f) h=%.2f mask 路%.2f 土%.2f 草%.2f 泥%.2f" % [
			(s as Dictionary)["id"], p.x, p.y, h, w.r, w.g, w.b, w.a])
		if player != null:
			player.global_position = Vector3(p.x, h + 1.0, p.y)
		var at := Vector3(p.x, h, p.y)
		_cam.global_position = at + Vector3(0.0, 1.7, 0.0)
		_cam.look_at(at + Vector3(0.0, 1.2, -12.0), Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_grass_%s_eye.png" % (s as Dictionary)["id"])
		_cam.global_position = at + Vector3(30.0, 26.0, 30.0)
		_cam.look_at(at, Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_grass_%s_hi.png" % (s as Dictionary)["id"])
	get_tree().quit(0)
func _two() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[gshot] %s err=%d" % [path, img.save_png(path)])
