extends Node3D
## BUG.54：20 机位地形验收截图（窗口 / D3D12 渲染）。
##
## 20 个机位按折线覆盖世界可玩区：每张相机在 terrain 基准面上方 25 m，
## 朝前下方看 40 m 地面。输出：
##   docs/04_开发报告/BUG_截图/BUG-54_地形20机位/shot_01_<x>_<z>.png
##
## 用法：
##   godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/terrain_flat_shots.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_截图/BUG-54_地形20机位/"
const SIZE := Vector2i(1280, 720)
const CAM_ABOVE := 18.0
const LOOK_AHEAD := 80.0
## x,z 按 4×5 排列，覆盖拼图世界的沙漠（x<1240）与农场（x>1240）两块。
const SHOTS: Array[Vector2] = [
	Vector2(150, -820), Vector2(700, -820), Vector2(1350, -820), Vector2(2000, -820),
	Vector2(150, -600), Vector2(700, -600), Vector2(1350, -600), Vector2(2000, -600),
	Vector2(150, -380), Vector2(700, -380), Vector2(1350, -380), Vector2(2000, -380),
	Vector2(150, -160), Vector2(700, -160), Vector2(1350, -160), Vector2(2000, -160),
	Vector2(150, 60), Vector2(700, 60), Vector2(1350, 60), Vector2(2000, 60),
]

var _vp: SubViewport = null
var _main: Node = null
var _cam: Camera3D = null
var _terrain: Node = null
var _weather: WeatherService = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(90)
	_cam = _vp.get_camera_3d()
	_terrain = _main.get_node_or_null("Terrain")
	_weather = WeatherService.of(_vp.get_child(0).get_tree())
	if _cam == null or _terrain == null:
		print("[terrain-shots] 主场景 / 地形没跑起来")
		get_tree().quit(1)
		return
	_cam.set_process(false)
	if _weather != null:
		_weather.force_weather("sunny")
		await get_tree().create_timer(1.6).timeout
	_hide_game_ui()
	var i := 0
	for p in SHOTS:
		i += 1
		_look(p)
		await get_tree().create_timer(0.45).timeout
		await _frames(4)
		_save("%02d_%d_%d.png" % [i, int(p.x), int(p.y)])
	print("[terrain-shots] 完成 %d 张" % SHOTS.size())
	get_tree().quit(0)


func _look(p: Vector2) -> void:
	var ground := _height_at(p)
	var target := Vector2(p.x + LOOK_AHEAD * 0.7, p.y - LOOK_AHEAD * 0.7)
	var target_ground := _height_at(target)
	_cam.global_position = Vector3(p.x, ground + CAM_ABOVE, p.y)
	_cam.look_at(Vector3(target.x, target_ground, target.y), Vector3.UP)


func _height_at(p: Vector2) -> float:
	if _terrain != null and _terrain.has_method("height_at"):
		return float(_terrain.call("height_at", p.x, p.y))
	return 0.0


func _hide_game_ui() -> void:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl != null:
			cl.visible = false


func _save(file_name: String) -> void:
	var path := OUT + file_name
	var img := _vp.get_texture().get_image()
	if img == null:
		print("[terrain-shots] 读不到视口图像：%s" % path)
		return
	print("[terrain-shots] %s err=%d" % [path, img.save_png(path)])


func _frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw
