extends Node3D
## BUG.9 / BUG.4 天气高度与画质回归。
## 相机手动抬到 5/15/30/60 m，检查雨层始终包住相机、溅点仍在地面；
## 再检查低画质只降粒子数，风暴仍然是风暴。

const MAIN := "res://games/duckov/scenes/main.tscn"
const XZ := Vector2(220.0, -620.0)

var _checks := 0
var _fails := 0
var _view: WeatherView = null
var _rain: Node = null
var _splash: Node = null
var _cam: Camera3D = null
var _ws: WeatherService = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_view = _find(get_tree().current_scene, WeatherView) as WeatherView
	_ws = WeatherService.of(get_tree())
	_cam = get_viewport().get_camera_3d()
	if _view == null or _ws == null or _cam == null:
		print("[wx-alt] 主场景没跑起来")
		get_tree().quit(1)
		return
	_rain = _view.get_node_or_null("Rain")
	_splash = _view.get_node_or_null("Splash")
	_cam.set_process(false)
	_ws.force_weather("rainy")
	_ws.force_phase("day")
	await get_tree().create_timer(0.5).timeout
	for h in [5.0, 15.0, 30.0, 60.0]:
		await _at_height(h)
	await _test_quality()
	print("[wx-alt] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _at_height(h: float) -> void:
	_cam.global_position = Vector3(XZ.x, h + 12.0, XZ.y + 12.0)
	_cam.look_at(Vector3(XZ.x, 0.0, XZ.y), Vector3.UP)
	await get_tree().create_timer(0.35).timeout
	var cam_y := _cam.global_position.y
	var rain_y := (_rain as Node3D).global_position.y
	var splash_y := (_splash as Node3D).global_position.y
	var half := float(_rain.get("span_half"))
	_check("%.0f m：雨层中心跟到相机高度" % h, absf(rain_y - cam_y) <= 1.0,
		"cam=%.1f rain=%.1f" % [cam_y, rain_y])
	_check("%.0f m：雨区半高 %.0f m 包住相机" % [h, half], half >= 20.0,
		"half=%.1f" % half)
	_check("%.0f m：溅点仍在地面" % h, absf(splash_y) <= 2.0,
		"splash_y=%.2f" % splash_y)
	_check("%.0f m：雨层可见" % h, bool(_rain.get("visible"))
		and bool(_rain.get("emitting")), "amount=%s" % str(_rain.get("amount")))


func _test_quality() -> void:
	_ws.force_weather("storm_ii")
	await get_tree().create_timer(0.5).timeout
	_view.set_quality_tier("high")
	await get_tree().create_timer(0.5).timeout
	var high := int(_rain.get("amount"))
	var high_ok := bool(_rain.get("visible")) and bool(_rain.get("emitting"))
	_view.set_quality_tier("low")
	await get_tree().create_timer(1.5).timeout
	var low := int(_rain.get("amount"))
	_check("风暴二档 high 有雨", high_ok and high > 1000, "%d" % high)
	_check("低画质降粒子数但仍保留风暴", low < high and low > 0
		and bool(_rain.get("visible")) and _ws.current_weather() == "storm_ii",
		"high=%d low=%d weather=%s" % [high, low, _ws.current_weather()])
	_check("低画质不会把风暴变成晴天",
		_ws.current_weather() == "storm_ii", _ws.current_weather())


func _find(n: Node, cls) -> Node:
	if is_instance_of(n, cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[wx-alt] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
