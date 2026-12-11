extends Node3D
## GM 面板 -> 画面的肉眼验收（SYS.9 · S-59 / S-61）。
##
## 存在的目的只有一个：证明"GM 上切天气，主场景的画面真的跟着变"。
## 所以它不碰 WeatherService，而是走面板那条路 —— 选中下拉里的档位、
## 发 pressed 给"强制这个天气"那颗按钮，跟人手点是一回事。
##
## 必须带渲染驱动跑（headless 用的 RendererDummy 不出画面）：
##   godot --path <proj> --rendering-driver d3d12 \
##         res://games/duckov/tools/weather_gm_shot.tscn
## 出图落在 tools/_wx_gm_<name>.png。

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
## main 挂面板要几帧；粒子要渲几帧才铺满屏幕
const WARMUP := 110
const SETTLE := 60
## 每档：[出图名, 天气]。线上固定白天，不再切换相位。
const SHOTS: Array = [
	["cloudy_day", "cloudy"],
	["sunny_day", "sunny"],
	["rainy_day", "rainy"],
	["storm_ii_day", "storm_ii"],
]
## S-61 HUD 截图（面板不开，直接驱动 WeatherService —— 显示层本就只订阅它）：
## 晴 / 雨两张读数 + Storm_I 全屏预警一张。输出 _wx_hud_*.png
const HUD_SHOTS: Array = [
	["hud_sunny_day", "sunny", 0],
	["hud_rainy_day", "rainy", 0],
	["hud_storm_banner", "storm_i", 1],
]

var _vp: SubViewport = null
var _panel: GmPanel = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var game := (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(game)


func _process(_delta: float) -> void:
	if _done:
		return
	_done = true
	await _frames(WARMUP)
	_panel = _find_panel(_vp.get_child(0)) as GmPanel
	if _panel == null:
		print("[wx-gm] 没找到 GM 面板")
		get_tree().quit(1)
		return
	_panel._toggle()
	await _frames(4)
	for shot in SHOTS:
		var name := str((shot as Array)[0])
		var weather := str((shot as Array)[1])
		_force(weather)
		_panel._refresh_status()
		# 天气强制仍有效；收起面板后再出图，避免 GM 面板挡住实际世界。
		_panel._toggle()
		await _frames(SETTLE)
		_save("res://games/duckov/tools/_wx_gm_%s.png" % name)
		_panel._toggle()
		await _frames(4)
	# HUD 那批：把面板收起来，不然 UiGuard 会让 HUD 整层让位
	_panel._toggle()
	await _frames(4)
	for shot in HUD_SHOTS:
		var name := str((shot as Array)[0])
		var weather := str((shot as Array)[1])
		var stage := int((shot as Array)[2])
		_force(weather)
		if stage > 0:
			var ws := WeatherService.of(_vp.get_child(0).get_tree())
			if ws != null:
				ws.set_storm_stage(stage)
		await _frames(SETTLE if stage == 0 else 20)
		_save("res://games/duckov/tools/_wx_%s.png" % name)
	get_tree().quit(0)


## 走面板自己的控件：选中下拉里的档位 + 发 pressed 给按钮
func _force(weather: String) -> void:
	_select(_panel._weather_opt, _id_of(_panel._weather_opt, weather,
			WeatherDefs.WEATHER_KEYS.size(), func(i: int) -> String:
				return WeatherDefs.WEATHER_KEYS[i] as String))
	_click("强制这个天气")
	print("[wx-gm] 天气 %s / 固定白天 -> %s" % [weather, _panel._notice.text])


## 下拉框里 key 对应那一项的 index（按 id 反查，和 gm_test 一个套路）
func _id_of(opt: OptionButton, key: String, n: int, key_at: Callable) -> int:
	for i in n:
		if key_at.call(i) == key:
			for j in opt.item_count:
				if opt.get_item_id(j) == i:
					return j
	return -1


func _select(opt: OptionButton, idx: int) -> void:
	if opt != null and idx >= 0:
		opt.select(idx)


func _click(text: String) -> void:
	var btn := _find_button(_panel, text)
	if btn == null:
		print("[wx-gm] 没找到按钮 %s" % text)
		return
	btn.pressed.emit()


func _find_panel(node: Node) -> Node:
	if node is GmPanel:
		return node
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button(c, text)
		if found != null:
			return found
	return null


func _frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[wx-gm] %s err=%d" % [path, img.save_png(path)])
