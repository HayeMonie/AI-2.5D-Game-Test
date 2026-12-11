extends Node3D
## BUG.44：雨点体积基线 / 改版对比截图。
##
## 同一机位覆盖 3 档天气 × 地面 / 30 m 高空 × 720p / 1080p，共 12 张。
## 必须在有渲染驱动的窗口会话里跑（headless 的 Dummy 渲染器没有画面）：
##   godot --path <proj> --rendering-driver d3d12 \
##         res://games/duckov/tools/rain_fx_capture.tscn -- --tag=before
##
## 输出：docs/04_开发报告/BUG_截图/BUG-44_雨点对比/
## 文件名：<tag>_<weather>_<ground|30m>_<720p|1080p>.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_截图/BUG-44_雨点对比/"
const WEATHERS: Array[String] = ["rainy", "storm_i", "storm_ii"]
const HEIGHTS := {"ground": 12.0, "30m": 30.0}
const RESOLUTIONS := {
	"720p": Vector2i(1280, 720),
	"1080p": Vector2i(1920, 1080),
}
const LOOK_XZ := Vector2(330.0, -580.0)
const TARGET_XZ := Vector2(420.0, -660.0)

var _vp: SubViewport = null
var _main: Node = null
var _cam: Camera3D = null
var _weather: WeatherService = null
var _terrain: Node = null
var _tag := "after"


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_tag = _arg("--tag", "after")
	_vp = SubViewport.new()
	_vp.size = RESOLUTIONS["720p"]
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(90)
	_cam = _vp.get_camera_3d()
	_weather = WeatherService.of(_vp.get_child(0).get_tree())
	_terrain = _main.get_node_or_null("Terrain")
	if _cam == null or _weather == null:
		print("[rain-fx] 主场景 / 天气服务没跑起来")
		get_tree().quit(1)
		return
	_cam.set_process(false)
	_hide_game_ui()
	for res_name in RESOLUTIONS:
		_vp.size = RESOLUTIONS[res_name]
		for weather in WEATHERS:
			_weather.force_weather(weather)
			for height_name in HEIGHTS:
				_look(float(HEIGHTS[height_name]))
				await get_tree().create_timer(1.4).timeout
				await _frames(8)
				_save("%s_%s_%s_%s.png" % [_tag, weather, height_name, res_name])
	print("[rain-fx] 完成 tag=%s" % _tag)
	get_tree().quit(0)


func _look(cam_y: float) -> void:
	var ground := _height_at(LOOK_XZ)
	var target_ground := _height_at(TARGET_XZ)
	var target := Vector3(TARGET_XZ.x, target_ground, TARGET_XZ.y)
	_cam.global_position = Vector3(LOOK_XZ.x, ground + cam_y, LOOK_XZ.y)
	_cam.look_at(target, Vector3.UP)


func _height_at(xz: Vector2) -> float:
	if _terrain != null and _terrain.has_method("height_at"):
		return float(_terrain.call("height_at", xz.x, xz.y))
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
		print("[rain-fx] 读不到视口图像：%s" % path)
		return
	print("[rain-fx] %s err=%d %s" % [path, img.save_png(path), str(img.get_size())])


func _frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		var a := args[i] as String
		if a.begins_with(flag + "="):
			return a.substr(flag.length() + 1)
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
