extends Node3D
## BUG.62~65：天气亮度基线 + 画面亮度/伽马设置回归。
##
## 固定机位拍晴 / 雨 / 风暴二档，统计中央 60% 的亮度；再验证：
##   1) 雨天 / 风暴相对晴天平均亮度下降 ≤15%；
##   2) 画面亮度 + 伽马设置确实能提升世界层，且 HUD 不被这层改色；
##   3) settings.cfg 用临时文件读写，默认提亮值可持久化。
##
## 用法:
##   godot --path <proj> --rendering-driver d3d12 \
##         res://games/duckov/tools/wx_light_probe.tscn
## 产物：docs/04_开发报告/BUG_截图/BUG-62_亮度基线/

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "res://docs/04_开发报告/BUG_截图/BUG-62_亮度基线"
const OUT_JSON := "res://docs/04_开发报告/BUG_截图/BUG-62_亮度基线.json"
const SIZE := Vector2i(1280, 720)
const CAM_AT := Vector3(220.0, 22.0, -596.0)
const LOOK_AT := Vector3(220.0, 0.0, -620.0)
const WEATHERS: Array[String] = ["sunny", "rainy", "storm_ii"]
const TARGET_MEAN := 110.0
const MAX_DROP := 0.15

var _vp: SubViewport = null
var _game: Node = null
var _cam: Camera3D = null
var _ws: WeatherService = null
var _view: WeatherView = null
var _checks := 0
var _fails := 0
var _rows: Array = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	SettingsStore.brightness = 1.05
	SettingsStore.gamma = 1.10
	SettingsStore.apply()
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await get_tree().create_timer(3.0).timeout
	_ws = WeatherService.of(get_tree())
	_view = _find(_game, WeatherView) as WeatherView
	_cam = _vp.get_camera_3d()
	if _ws == null or _view == null or _cam == null:
		print("[wx-light] 主场景未就绪 ws=%s view=%s cam=%s" % [
			str(_ws), str(_view), str(_cam)])
		get_tree().quit(1)
		return
	_cam.set_process(false)
	_cam.global_position = CAM_AT
	_cam.look_at(LOOK_AT, Vector3.UP)
	await _run()


func _run() -> void:
	var means := {}
	for w in WEATHERS:
		_ws.force_weather(w)
		_ws.force_phase("day")
		await get_tree().create_timer(2.2).timeout
		var img := await _shot()
		var st := _stats(img)
		means[w] = float(st["mean"])
		var path := "%s/%s.png" % [OUT_DIR, w]
		img.save_png(path)
		_rows.append({
			"weather": w, "mean": st["mean"], "p10": st["p10"],
			"p50": st["p50"], "p90": st["p90"],
			"sun_energy": roundf(float(_view.get("_cur_sun_e")) * 1000.0) / 1000.0,
			"ambient": roundf(float(_view.get("_cur_amb")) * 1000.0) / 1000.0,
			"screenshot": path,
		})
		print("[wx-light] %-8s mean=%.1f p10=%.1f p50=%.1f p90=%.1f" % [
			w, st["mean"], st["p10"], st["p50"], st["p90"]])

	var sunny := float(means.get("sunny", 0.0))
	_check("晴天平均亮度 ≥ %.0f" % TARGET_MEAN, sunny >= TARGET_MEAN,
		"mean=%.1f" % sunny)
	for w in ["rainy", "storm_ii"]:
		var m := float(means.get(w, 0.0))
		var drop := 0.0 if sunny <= 0.0 else 1.0 - m / sunny
		_check("%s 相对晴天下降 ≤ %.0f%%" % [w, MAX_DROP * 100.0],
			drop <= MAX_DROP, "drop=%.1f%% mean=%.1f" % [drop * 100.0, m])

	await _check_display_fx()
	await _check_persist()
	_ws.force_weather("")
	_ws.force_phase("")
	_write_json()
	print("[wx-light] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check_display_fx() -> void:
	_ws.force_weather("sunny")
	await get_tree().create_timer(1.5).timeout
	SettingsStore.brightness = 1.0
	SettingsStore.gamma = 1.0
	SettingsStore.apply()
	await get_tree().create_timer(0.3).timeout
	var base_img := await _shot()
	var base := _stats(base_img)
	var hud0 := await _hud_stats()
	base_img.save_png("%s/亮度设置_关闭.png" % OUT_DIR)
	SettingsStore.brightness = 1.25
	SettingsStore.gamma = 1.35
	SettingsStore.apply()
	await get_tree().create_timer(0.6).timeout
	var lift_img := await _shot()
	var lift := _stats(lift_img)
	var hud1 := await _hud_stats()
	var we := _game.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		print("[wx-light] env exposure=%.3f adj=%s b=%.3f c=%.3f" % [
			we.environment.tonemap_exposure, str(we.environment.adjustment_enabled),
			we.environment.adjustment_brightness, we.environment.adjustment_contrast])
	lift_img.save_png("%s/亮度设置_开启.png" % OUT_DIR)
	_check("亮度/伽马设置能提亮世界", float(lift["mean"]) > float(base["mean"]) * 1.05,
		"base=%.1f lift=%.1f" % [base["mean"], lift["mean"]])
	_check("伽马先抬暗部", float(lift["p10"]) > float(base["p10"]) * 1.08,
		"p10 %.1f -> %.1f" % [base["p10"], lift["p10"]])
	# HUD 底色是半透明的，世界变亮时透出的底色会略亮；判定的是"文字仍然
	# 有对比、没有白成一片"，不是要求像素完全不变。
	_check("HUD 文字对比度仍可读",
		float(hud1["contrast"]) >= 0.12 and float(hud1["p90"]) < 0.98,
		"contrast %.3f -> %.3f p90=%.3f" % [
			hud0["contrast"], hud1["contrast"], hud1["p90"]])
	SettingsStore.brightness = 1.05
	SettingsStore.gamma = 1.10
	SettingsStore.apply()


func _check_persist() -> void:
	var old_path := SettingsStore.cfg_path
	SettingsStore.cfg_path = "user://settings_bug65_probe.cfg"
	SettingsStore.brightness = 1.30
	SettingsStore.gamma = 1.28
	SettingsStore.save_cfg()
	SettingsStore.brightness = 1.0
	SettingsStore.gamma = 1.0
	SettingsStore.reload_from_disk()
	_check("亮度设置写入 settings.cfg 后可读回",
		absf(SettingsStore.brightness - 1.30) < 0.001
		and absf(SettingsStore.gamma - 1.28) < 0.001,
		"b=%.2f g=%.2f" % [SettingsStore.brightness, SettingsStore.gamma])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SettingsStore.cfg_path))
	SettingsStore.cfg_path = old_path
	SettingsStore.brightness = 1.05
	SettingsStore.gamma = 1.10
	SettingsStore.apply()


func _hud_stats() -> Dictionary:
	var img := _vp.get_texture().get_image()
	var vals: Array[float] = []
	for y in range(8, 44, 3):
		for x in range(12, 220, 3):
			var c := img.get_pixel(x, y)
			vals.append(0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b)
	for y in range(610, 704, 4):
		for x in range(4, 260, 4):
			var c2 := img.get_pixel(x, y)
			vals.append(0.2126 * c2.r + 0.7152 * c2.g + 0.0722 * c2.b)
	vals.sort()
	var n := vals.size()
	var clipped := 0
	for v in vals:
		if v >= 0.96:
			clipped += 1
	return {
		"mean": vals[int(n * 0.5)],
		"contrast": vals[int(n * 0.90)] - vals[int(n * 0.10)],
		"p90": vals[int(n * 0.90)],
		"clipped": clipped,
	}


func _shot() -> Image:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return _vp.get_texture().get_image()


func _stats(img: Image) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var vals: Array[float] = []
	for y in range(int(h * 0.2), int(h * 0.8), 4):
		for x in range(int(w * 0.2), int(w * 0.8), 4):
			var c := img.get_pixel(x, y)
			vals.append(0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b)
	vals.sort()
	var n := vals.size()
	var sum := 0.0
	for v in vals:
		sum += v
	return {
		"mean": roundf(sum / float(maxi(n, 1)) * 255.0 * 1000.0) / 1000.0,
		"p10": roundf(vals[int(n * 0.10)] * 255.0 * 1000.0) / 1000.0,
		"p50": roundf(vals[int(n * 0.50)] * 255.0 * 1000.0) / 1000.0,
		"p90": roundf(vals[int(n * 0.90)] * 255.0 * 1000.0) / 1000.0,
	}


func _write_json() -> void:
	var data := {
		"camera": {"at": [CAM_AT.x, CAM_AT.y, CAM_AT.z],
			"look_at": [LOOK_AT.x, LOOK_AT.y, LOOK_AT.z], "size": [SIZE.x, SIZE.y]},
		"target_mean": TARGET_MEAN, "max_relative_drop": MAX_DROP,
		"rows": _rows, "checks": _checks, "fails": _fails,
	}
	var fa := FileAccess.open(OUT_JSON, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(data, "  "))
		fa.close()
		print("[wx-light] json=%s" % OUT_JSON)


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
	print("[wx-light] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
