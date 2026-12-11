extends Node3D
## 目视复核：诊断脚本报"被地形埋掉"的那几个点，到底是不是真被埋。
## 每个点拍两张（地形开 / 地形关），肉眼一比就知道。
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##            res://games/duckov/tools/_diag_buried_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 120
const SIZE := Vector2i(1280, 720)
## 复核点：诊断脚本里报"底差"最离谱的几处
const SPOTS := [
	{"id": "tree315", "p": Vector2(315.0, -350.0)},
	{"id": "car481", "p": Vector2(481.0, -347.0)},
	{"id": "table155", "p": Vector2(155.0, -301.0)},
	{"id": "spawn", "p": Vector2(227.7, -451.6)},
]

var _vp: SubViewport = null
var _game: Node = null
var _frames := 0
var _done := false
var _terr_mi: MeshInstance3D = null
var _terr: Node3D = null
var _cam: Camera3D = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_d: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	_shoot()


func _shoot() -> void:
	_cam = _game.get_node_or_null("Camera3D") as Camera3D
	if _cam != null:
		_cam.set_process(false)
		_cam.far = 4000.0
	_terr = _game.get_node_or_null("Terrain") as Node3D
	if _terr != null:
		_terr_mi = _terr.get_node_or_null("Mesh") as MeshInstance3D
	var player := _game.get_node_or_null("Player") as Node3D
	for s in SPOTS:
		var p: Vector2 = (s as Dictionary)["p"] as Vector2
		var h: float = _terr.call("height_at", p.x, p.y) if _terr != null else 0.0
		var w: Color = Color()
		if _terr != null and _terr.has_method("weight_at"):
			w = _terr.call("weight_at", p.x, p.y) as Color
		print("[buried] %s (%.0f, %.0f) 地形高 %.2f 掩码 路%.2f 土%.2f 草%.2f 泥%.2f" % [
			(s as Dictionary)["id"], p.x, p.y, h, w.r, w.g, w.b, w.a])
		if player != null:
			player.global_position = Vector3(p.x, h + 1.0, p.y)
		var at := Vector3(p.x, h, p.y)
		# 45 度俯视
		_cam.global_position = at + Vector3(18.0, 16.0, 18.0)
		_cam.look_at(at, Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_bur_%s_hi_on.png" % (s as Dictionary)["id"])
		# 人眼高度平视
		_cam.global_position = at + Vector3(0.0, 1.7, 0.0)
		_cam.look_at(at + Vector3(0.0, 1.2, -12.0), Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_bur_%s_eye_on.png" % (s as Dictionary)["id"])
		if _terr_mi != null:
			_terr_mi.visible = false
		await _two()
		_save("res://games/duckov/tools/_bur_%s_eye_off.png" % (s as Dictionary)["id"])
		_cam.global_position = at + Vector3(18.0, 16.0, 18.0)
		_cam.look_at(at, Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_bur_%s_hi_off.png" % (s as Dictionary)["id"])
		if _terr_mi != null:
			_terr_mi.visible = true
		# 正俯视：最能看出"地形有没有把地面上的东西糊住"
		_cam.global_position = at + Vector3(0.0, 55.0, 0.01)
		_cam.look_at(at, Vector3.UP)
		await _two()
		_save("res://games/duckov/tools/_bur_%s_top_on.png" % (s as Dictionary)["id"])
		_cam.fov = 30.0
		await _two()
		_save("res://games/duckov/tools/_bur_%s_topz_on.png" % (s as Dictionary)["id"])
		if _terr_mi != null:
			_terr_mi.visible = false
		await _two()
		_save("res://games/duckov/tools/_bur_%s_topz_off.png" % (s as Dictionary)["id"])
		_cam.fov = 70.0
		if _terr_mi != null:
			_terr_mi.visible = true
	get_tree().quit(0)


func _two() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[buried] %s err=%d" % [path, img.save_png(path)])
