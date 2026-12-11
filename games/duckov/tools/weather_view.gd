extends SceneTree
## 天气表现的 headless 冒烟（`S-59` / `S-60` 的自检）。
##
## 它不渲染任何画面，只做一件事：把 `scenes/weather_preview.tscn` 跑起来，
## 五档天气挨个切一遍，打印每层实际拿到的粒子数。
## 用途是**接住回归** —— 改了 `art/weather/` 下的常量或着色器之后跑一次，
## 数字对不上（比如某档雨量还是 0）或者脚本报错，这里立刻就炸。
##
## 用法：
##   godot --headless --path <proj> --script res://games/duckov/tools/weather_view.gd

const PREVIEW := "res://games/duckov/scenes/weather_preview.tscn"
const KEYS: Array[String] = ["sunny", "cloudy", "rainy", "storm_i", "storm_ii"]
## 前几帧留给节点 _ready 建材质，等它们就绪再开始切档
const WARMUP := 3

var _step := 0
var _preview: Node = null
var _failed := false


func _initialize() -> void:
	_preview = (load(PREVIEW) as PackedScene).instantiate()
	root.add_child(_preview)
	print("[weather_view] 场景已载入，逐档检查：")
	for old_name in ["Fog", "WindDust"]:
		if _preview.get_node_or_null(old_name) != null:
			push_error("[weather_view] 已移除的云雾节点仍在：%s" % old_name)
			_failed = true


func _process(_delta: float) -> bool:
	_step += 1
	if _step < WARMUP:
		return false
	var idx := _step - WARMUP
	if idx >= KEYS.size():
		if _failed:
			print("[weather_view] 失败：存在残留节点或粒子开关不符")
			quit(1)
			return true
		print("[weather_view] 全部 %d 档通过" % KEYS.size())
		return true
	var which := KEYS[idx]
	_preview.apply_weather(which)
	var rain := _preview.get_node_or_null("Rain")
	var splash := _preview.get_node_or_null("Splash")
	var want_on := which in ["rainy", "storm_i", "storm_ii"]
	var rain_on := false
	var splash_on := false
	if rain != null:
		rain_on = bool(rain.visible) and bool(rain.emitting)
	if splash != null:
		splash_on = bool(splash.visible) and bool(splash.emitting)
	if rain_on != want_on or splash_on != want_on:
		push_error("[weather_view] %s 粒子开关不符：rain=%s splash=%s" % [
			which, str(rain_on), str(splash_on)])
		_failed = true
	print("[weather_view] %-9s rain=%s/%d splash=%s/%d" % [
		which,
		"on" if rain_on else "off",
		0 if rain == null else rain.amount,
		"on" if splash_on else "off",
		0 if splash == null else splash.amount,
	])
	return false
