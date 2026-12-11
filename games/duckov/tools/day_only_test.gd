extends Node3D
## BUG.47 ~ BUG.50：只保留白天的回归。
##
## 覆盖源头固定、GM 快进、旧快照 / 联机摘要 coercion、HUD、AI 感知、
## WeatherView 打光、GM 面板不再有相位按钮。
##
## 用法：godot --headless --path <proj> res://games/duckov/tools/day_only_test.tscn
## 退出码 0 = 全绿。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _checks := 0
var _fails := 0
var _weather: WeatherService = null
var _view: WeatherView = null
var _hud: ShootingHud = null
var _gm: GmPanel = null
var _ai: Node = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	for _i in 900:
		await get_tree().physics_frame
		if WeatherService.of(get_tree()) != null:
			break
	_weather = WeatherService.of(get_tree())
	if _weather == null:
		_check("主场景天气服务启动", false, "20 s 内没找到")
		_finish()
		return
	await get_tree().create_timer(1.0).timeout
	_view = _find(get_tree().current_scene, WeatherView) as WeatherView
	_hud = _find(get_tree().current_scene, ShootingHud) as ShootingHud
	_gm = _find(get_tree().current_scene, GmPanel) as GmPanel
	_ai = _find_by_script(get_tree().current_scene, "ai_world.gd")
	_run()
	_finish()


func _run() -> void:
	_check("相位集合只有 day",
		WeatherService.PHASE_ORDER.size() == 1 and WeatherService.PHASE_ORDER[0] == "day",
		str(WeatherService.PHASE_ORDER))
	_check("启动即白天", _weather.current_phase() == "day", _weather.current_phase())
	_check("不再广播 phase_changed 夜间事件", not _weather.has_signal("phase_changed"), "")

	# 时钟全天扫描：每个整点都 day；天气采样仍随时钟变化。
	_weather.force_weather("")
	var precip0 := 0.0
	var hourly_bad := 0
	for h in range(24):
		_weather.set_hours(float(h))
		if _weather.current_phase() != "day":
			hourly_bad += 1
		if h == 0:
			precip0 = _weather.precipitation()
	var precip6 := 0.0
	_weather.set_hours(6.0)
	precip6 = _weather.precipitation()
	_check("24 个整点始终 day", hourly_bad == 0, "bad=%d" % hourly_bad)
	_check("时钟仍驱动天气采样", absf(precip6 - precip0) > 0.01,
		"0h=%.3f 6h=%.3f" % [precip0, precip6])

	# 48 × 0.5 h，等价于跑满 24 局内小时。
	_weather.set_hours(0.0)
	for _i in 48:
		_weather.advance_hours(0.5)
	_check("快进 24 h 后仍 day", _weather.current_phase() == "day",
		_weather.current_phase())

	# 旧联机摘要 / 旧存档若携带 night，客户端落地必须归 day。
	_weather.net_set_clock(18.0, "rainy", 0, "night")
	_check("旧快照 night 归一为 day",
		_weather.current_phase() == "day" and _weather.forced_phase() == "",
		"%s / forced=%s" % [_weather.current_phase(), _weather.forced_phase()])
	_check("归一后天气 / 小时仍生效",
		_weather.current_weather() == "rainy" and absf(_weather.cycle_hours() - 18.0) < 0.01,
		"%s / %.1fh" % [_weather.current_weather(), _weather.cycle_hours()])

	_weather.force_phase("dusk")
	_check("GM 请求黄昏被忽略", _weather.current_phase() == "day", _weather.current_phase())
	_weather.force_phase("night")
	_check("GM 请求夜间被忽略",
		_weather.current_phase() == "day" and _weather.forced_phase() == "",
		"%s / forced=%s" % [_weather.current_phase(), _weather.forced_phase()])
	_check("advance_phase 只返回 day", _weather.advance_phase() == "day",
		_weather.advance_phase())
	_check("相位乘区恒为 1", is_equal_approx(WeatherService.phase_mult_global(), 1.0),
		"%.3f" % WeatherService.phase_mult_global())

	if _view == null:
		_check("WeatherView 存在", false)
	else:
		_weather.force_weather("sunny")
		_view.apply("sunny")
		_check("打光表只有白天基准",
			is_equal_approx(float(WeatherView.DAY_SUN["energy"]), 1.0)
			and is_equal_approx(float(WeatherView.DAY_SKY["ambient"]), 1.0),
			"sun=%.2f amb=%.2f" % [
				float(WeatherView.DAY_SUN["energy"]), float(WeatherView.DAY_SKY["ambient"])])
		_check("目标太阳色是白天色", _view._tgt_sun_c == (WeatherView.DAY_SUN["color"] as Color),
			str(_view._tgt_sun_c))

	if _hud == null:
		_check("HUD 存在", false)
	else:
		_check("HUD 相位固定白天", _hud._wx_phase == "day", _hud._wx_phase)

	if _ai == null:
		_check("AiWorld 存在", false)
	else:
		_check("AI 感知按白天光照", float(_ai.call("_sample_light")) >= 0.7,
			"light=%.2f" % float(_ai.call("_sample_light")))

	if _gm == null:
		_check("GM 面板存在（debug 构建）", false)
	else:
		_check("GM 面板没有相位下拉", _gm.get("_phase_opt") == null, "")
		_check("GM 面板没有相位按钮",
			_find_button(_gm, "下一相位") == null
			and _find_button(_gm, "钉在这个相位") == null
			and _find_button(_gm, "相位自动") == null, "")


func _finish() -> void:
	print("[day-only] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[day-only] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _find(n: Node, cls) -> Node:
	if is_instance_of(n, cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _find_by_script(n: Node, file_name: String) -> Node:
	var s: Script = n.get_script() as Script
	if s != null and (s as Script).resource_path.ends_with(file_name):
		return n
	for c in n.get_children():
		var r := _find_by_script(c, file_name)
		if r != null:
			return r
	return null


func _find_button(n: Node, text: String) -> Button:
	if n is Button and (n as Button).text == text:
		return n as Button
	for c in n.get_children():
		var r := _find_button(c, text)
		if r != null:
			return r
	return null
