extends Node3D
## BUG.14 / BUG.18 / BUG.39：晴 / 雨 / 风暴二档 × 1080p / 720p
## 的真实渲染基线。必须带渲染驱动跑（headless 的 Dummy 驱动没有真实
## draw call / 帧时）：
##
##   godot --path <repo> --rendering-driver d3d12 --resolution 1920x1080 \
##         res://games/duckov/tools/weather_perf_probe.tscn
##   godot --path <repo> --rendering-driver d3d12 --resolution 1280x720 \
##         res://games/duckov/tools/weather_perf_probe.tscn
##
## 每个天气预热 2.5 s、采样 5 s；输出 JSON + 截图到
## `docs/04_开发报告/BUG_截图/`，文件名带实际分辨率。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_截图/"
const WEATHERS: Array[String] = ["sunny", "rainy", "storm_ii"]
const WARMUP_SEC := 2.5
const SAMPLE_SEC := 5.0
const CAM_POS := Vector3(600.0, 22.0, -512.0)
const CAM_LOOK := Vector3(700.0, 0.0, -620.0)

var _main: Node = null
var _ws: WeatherService = null
var _view: Node = null
var _cam: Camera3D = null
var _layer: CanvasLayer = null
var _label: Label = null
var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	# 项目默认基准分辨率是 1152x648，`canvas_items` 拉伸会把 --resolution
	# 的窗口尺寸折回逻辑分辨率，截图和统计都拿不到真正的 720p/1080p。
	# 这里按 --res=WxH 关掉拉伸，让根视口就是目标物理分辨率。
	var target := Vector2i.ZERO
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--res="):
			var parts := s.substr(len("--res=")).split("x")
			if parts.size() == 2:
				target = Vector2i(int(parts[0]), int(parts[1]))
	if target.x > 0 and target.y > 0:
		var win := get_window()
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		win.content_scale_size = target
		win.size = target
		await get_tree().process_frame
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	await get_tree().create_timer(4.0).timeout
	_ws = WeatherService.of(get_tree())
	_view = _find_class(get_tree().current_scene, "WeatherView")
	_cam = get_viewport().get_camera_3d()
	if _ws == null or _cam == null:
		print("[wx-perf] 主场景没跑起来")
		get_tree().quit(1)
		return
	_hide_game_ui()
	_cam.set_process(false)
	_cam.set_physics_process(false)
	_cam.global_position = CAM_POS
	_cam.look_at(CAM_LOOK, Vector3.UP)
	_build_overlay()
	# 第一轮会撞上主场景的 shader / 粒子材质首次编译；先空跑 5 s，
	# 否则 "晴" 这一档会把编译尖峰算进 p95。
	_ws.force_weather("sunny")
	_ws.force_phase("day")
	_label.text = "预热渲染管线…"
	await get_tree().create_timer(5.0).timeout
	var size := get_viewport().get_visible_rect().size
	var tag := "%dx%d" % [int(size.x), int(size.y)]
	var results: Array[Dictionary] = []
	for w in WEATHERS:
		var row := await _measure(w, tag)
		results.append(row)
	var out_path := OUT + "weather_perf_%s.json" % tag
	var doc := {
		"resolution": tag,
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"quality": _quality_tier(),
		"warmup_sec": WARMUP_SEC,
		"sample_sec": SAMPLE_SEC,
		"results": results,
	}
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		print("[wx-perf] 写不了 %s" % out_path)
		get_tree().quit(1)
		return
	f.store_string(JSON.stringify(doc, "\t"))
	f.close()
	print("[wx-perf] json=%s" % out_path)
	print("[wx-perf] 失败=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


func _measure(weather: String, tag: String) -> Dictionary:
	_ws.force_weather(weather)
	_ws.force_phase("day")
	_label.text = "%s · %s · 预热…" % [tag, weather]
	await get_tree().create_timer(WARMUP_SEC).timeout
	var gaps: Array[float] = []
	var dcs: Array[int] = []
	var prims: Array[int] = []
	var t0 := Time.get_ticks_usec()
	var last := t0
	var deadline := t0 + int(SAMPLE_SEC * 1000000.0)
	while Time.get_ticks_usec() < deadline:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		gaps.append(float(now - last) / 1000.0)
		last = now
		dcs.append(int(Performance.get_monitor(
			Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		prims.append(int(Performance.get_monitor(
			Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
	var dur := float(Time.get_ticks_usec() - t0) / 1000000.0
	var avg_ms := _avg(gaps)
	var p95 := _p95(gaps)
	var max_ms := _max(gaps)
	var avg_fps := float(gaps.size()) / maxf(dur, 0.001)
	var rain_amount := int(_child_num("Rain", "amount"))
	var splash_amount := int(_child_num("Splash", "amount"))
	var row := {
		"weather": weather,
		"frames": gaps.size(),
		"avg_fps": round(avg_fps * 10.0) / 10.0,
		"avg_frame_ms": round(avg_ms * 100.0) / 100.0,
		"p95_frame_ms": round(p95 * 100.0) / 100.0,
		"max_frame_ms": round(max_ms * 100.0) / 100.0,
		"draw_calls_avg": int(_avg_int(dcs)),
		"draw_calls_max": _max_int(dcs),
		"primitives_avg": int(_avg_int(prims)),
		"rain_particles": rain_amount,
		"splash_particles": splash_amount,
	}
	_label.text = "%s · %s · %.1f FPS · p95 %.1f ms · DC %d" % [
		tag, _label_cn(weather), avg_fps, p95, int(_avg_int(dcs))]
	await _frames(6)
	var img := get_viewport().get_texture().get_image()
	var shot := OUT + "weather_%s_%s.png" % [tag, weather]
	img.save_png(shot)
	print("[wx-perf] %s fps=%.1f p95=%.2fms dc=%d rain=%d splash=%d shot=%s" % [
		weather, avg_fps, p95, int(_avg_int(dcs)), rain_amount, splash_amount, shot])
	if gaps.is_empty() or avg_fps < 1.0:
		_fails += 1
	return row


func _hide_game_ui() -> void:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl != null:
			cl.visible = false


func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 300
	add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(24, 20)
	panel.add_theme_stylebox_override("panel",
		_style(Color(0.03, 0.05, 0.07, 0.82), Color(1.0, 0.82, 0.35, 0.9)))
	_layer.add_child(panel)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 20)
	_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.62))
	panel.add_child(_label)


func _style(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(1)
	s.set_corner_radius_all(6)
	s.content_margin_left = 12
	s.content_margin_right = 12
	s.content_margin_top = 8
	s.content_margin_bottom = 8
	return s


func _quality_tier() -> String:
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		var q = eng.get("quality")
		if q != null:
			return str(q.get("current_tier"))
	return "unknown"


func _find_class(n: Node, cls: String) -> Node:
	if n == null:
		return null
	if n.get_script() != null and str(n.get_script().get_global_name()) == cls:
		return n
	for c in n.get_children():
		var r := _find_class(c, cls)
		if r != null:
			return r
	return null


func _child_num(node_name: String, prop: String) -> float:
	if _view == null:
		return 0.0
	var n := _view.get_node_or_null(node_name)
	if n == null:
		return 0.0
	return float(n.get(prop))


func _label_cn(w: String) -> String:
	match w:
		"sunny": return "晴"
		"rainy": return "雨"
		"storm_ii": return "风暴 II"
	return w


func _frames(n: int) -> void:
	for _i in range(n):
		await get_tree().process_frame


func _avg(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += float(v)
	return s / float(a.size())


func _avg_int(a: Array[int]) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += float(v)
	return s / float(a.size())


func _p95(a: Array[float]) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	var idx := clampi(int(ceil(float(b.size()) * 0.95)) - 1, 0, b.size() - 1)
	return float(b[idx])


func _max(a: Array[float]) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, float(v))
	return m


func _max_int(a: Array[int]) -> int:
	var m := 0
	for v in a:
		m = maxi(m, int(v))
	return m
