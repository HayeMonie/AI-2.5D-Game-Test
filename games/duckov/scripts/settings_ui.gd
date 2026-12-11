class_name SettingsPanel
extends Control
## 设置界面（U-12）：F10 呼出，画质 / 音量 / 键位 / 辅助四区。
## Esc 关闭（与全屏面板同一惯例）。所有改动静默落盘 `user://settings.cfg`，
## 下次启动由 SettingsStore.apply() 恢复。

const ACTIONS := [
	["move_forward", "前进"], ["move_back", "后退"], ["move_left", "左移"],
	["move_right", "右移"], ["fire", "射击"], ["ads", "瞄准"],
	["reload", "换弹"], ["dodge", "翻滚"], ["sprint", "冲刺"],
	["inventory", "背包"], ["gunsmith", "改枪台"], ["quest_log", "任务日志"],
	["interact", "交互"], ["team_logi", "队伍物资"],
	["manual", "手册"],
	["heli_lift_up", "直升机上升"], ["heli_lift_down", "直升机下降"],
]
const BUS_ROWS := [
	["vol_master", "主音量"], ["vol_music", "音乐"], ["vol_sfx", "音效"],
]

static var is_open := false

var _rebinding := ""
var _bind_box: VBoxContainer = null
var _msg: Label = null
var _checks := {}
var _sliders := {}
var _quality: OptionButton = null
var _mods_box: VBoxContainer = null


func _ready() -> void:
	DuckovSkin.apply(self)
	mouse_filter = MOUSE_FILTER_STOP
	visible = false
	_build()


func _build() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.07, 0.88)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 60.0
	root.offset_top = 40.0
	root.offset_right = -60.0
	root.offset_bottom = -40.0
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	root.add_child(_label("设置", 28))
	_msg = _label("F10 关闭 · 修改即时生效并保存", 14)
	_msg.modulate = Color(0.62, 0.86, 1.0)
	root.add_child(_msg)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 24)
	root.add_child(cols)

	# 左列：画质 + 音量 + 辅助
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 8)
	cols.add_child(left)
	_section(left, "画质")
	_quality_row(left)
	_check(left, "fullscreen", "全屏", SettingsStore.fullscreen)
	_check(left, "vsync", "垂直同步", SettingsStore.vsync)
	_section(left, "Mod")
	_mods_box = VBoxContainer.new()
	_mods_box.add_theme_constant_override("separation", 2)
	left.add_child(_mods_box)
	_fill_mods()
	_section(left, "音量")
	for r in BUS_ROWS:
		_slider(left, r[0], r[1], SettingsStore.get_value(r[0]))
	_section(left, "辅助")
	_check(left, "screen_shake", "屏幕震动（开火 / 受击）", SettingsStore.screen_shake)
	_check(left, "damage_numbers", "伤害数字", SettingsStore.damage_numbers)
	_check(left, "tutorial_on", "新手引导", SettingsStore.tutorial_on)
	var tut_reset := Button.new()
	tut_reset.text = "重放新手引导（清进度）"
	tut_reset.pressed.connect(func() -> void:
		TutorialSave.reset()
		_msg.text = "新手引导将在下次进局重新播放")
	left.add_child(tut_reset)

	# 右列：键位重绑
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 4)
	cols.add_child(right)
	_section(right, "画面（只影响世界，不动 HUD）")
	_slider(right, "brightness", "画面亮度", SettingsStore.brightness,
		0.75, 1.4, 0.05)
	_slider(right, "gamma", "伽马 / 暗部", SettingsStore.gamma,
		0.8, 1.4, 0.05)
	var rh := _label("键位（点「改键」再按新键）", 18)
	rh.modulate = Color(1.0, 0.84, 0.30)
	right.add_child(rh)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(scroll)
	_bind_box = VBoxContainer.new()
	_bind_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bind_box.add_theme_constant_override("separation", 2)
	scroll.add_child(_bind_box)

	var ops := HBoxContainer.new()
	root.add_child(ops)
	_btn(ops, "恢复默认", _on_reset)


func _section(box: VBoxContainer, text: String) -> void:
	var l := _label(text, 18)
	l.modulate = Color(1.0, 0.84, 0.30)
	box.add_child(l)


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


func _btn(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _check(box: VBoxContainer, key: String, text: String, value: bool) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	row.add_child(_label(text, 15))
	var c := CheckButton.new()
	c.button_pressed = value
	c.toggled.connect(func(v: bool) -> void: _on_check(key, v))
	row.add_child(c)
	_checks[key] = c


func _slider(box: VBoxContainer, key: String, text: String, value: float,
		minv := 0.0, maxv := 1.0, step := 0.05) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var l := _label(text, 15)
	l.custom_minimum_size = Vector2(80.0, 0.0)
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = minv
	s.max_value = maxv
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(200.0, 20.0)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(s)
	var value_label := _label("%.2f" % value, 13)
	value_label.custom_minimum_size = Vector2(40.0, 0.0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	s.value_changed.connect(func(v: float) -> void:
		value_label.text = "%.2f" % v
		_on_slider(key, v))
	_sliders[key] = s


func _quality_row(box: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var label := _label("画质档位", 15)
	label.custom_minimum_size = Vector2(100.0, 0.0)
	row.add_child(label)
	_quality = OptionButton.new()
	for t in ["low", "medium", "high", "ultra"]:
		_quality.add_item({"low": "低", "medium": "中", "high": "高", "ultra": "极高"}[t])
		_quality.set_item_metadata(_quality.item_count - 1, t)
	var current := 2
	for i in _quality.item_count:
		if str(_quality.get_item_metadata(i)) == SettingsStore.quality_tier:
			current = i
	_quality.select(current)
	_quality.item_selected.connect(_on_quality_selected)
	row.add_child(_quality)


func _fill_mods() -> void:
	if _mods_box == null:
		return
	for c in _mods_box.get_children():
		c.queue_free()
	var eng := get_node_or_null("/root/EngRuntime")
	if eng == null:
		_mods_box.add_child(_label("ENG 运行时未加载", 13))
		return
	var entries: Array = eng.get("mods").scan()
	if entries.is_empty():
		_mods_box.add_child(_label("未安装 Mod（user://mods）", 13))
		return
	for entry in entries:
		var d: Dictionary = entry as Dictionary
		var cb := CheckButton.new()
		cb.text = "%s  %s" % [str(d.get("name", d.get("id", "Mod"))), str(d.get("version", ""))]
		cb.button_pressed = bool(d.get("enabled", false))
		var id := str(d.get("id", ""))
		cb.toggled.connect(func(v: bool) -> void:
			eng.get("mods").set_enabled(id, v)
			_say("Mod 启用状态已保存，重启客户端生效"))
		_mods_box.add_child(cb)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_F10:
			_toggle()
			get_viewport().set_input_as_handled()
			return
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE and visible:
			_toggle()
			get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	# 键位捕获优先级最高：改键等待中，下一个按键就是新键位
	if _rebinding == "" or not visible:
		return
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		var k := event as InputEventKey
		SettingsStore.rebind(_rebinding, k)
		_say("%s 已改为 %s" % [_action_label(_rebinding),
			OS.get_keycode_string(k.physical_keycode)])
		_rebinding = ""
		_fill_binds()
		get_viewport().set_input_as_handled()


func _toggle() -> void:
	is_open = not visible
	visible = is_open
	if visible:
		_sync_controls()
		_fill_binds()


func _sync_controls() -> void:
	_checks["fullscreen"].button_pressed = SettingsStore.fullscreen
	_checks["vsync"].button_pressed = SettingsStore.vsync
	_checks["screen_shake"].button_pressed = SettingsStore.screen_shake
	_checks["damage_numbers"].button_pressed = SettingsStore.damage_numbers
	if _quality != null:
		for i in _quality.item_count:
			if str(_quality.get_item_metadata(i)) == SettingsStore.quality_tier:
				_quality.select(i)
				break
	_fill_mods()
	for r in BUS_ROWS:
		_sliders[r[0]].value = SettingsStore.get_value(r[0])
	_sliders["brightness"].value = SettingsStore.brightness
	_sliders["gamma"].value = SettingsStore.gamma


func _on_check(key: String, v: bool) -> void:
	SettingsStore.set_value(key, v)
	SettingsStore.apply()
	SettingsStore.save_cfg()


func _on_slider(key: String, v: float) -> void:
	SettingsStore.set_value(key, v)
	SettingsStore.apply()
	SettingsStore.save_cfg()


func _on_quality_selected(index: int) -> void:
	var tier := str(_quality.get_item_metadata(index))
	SettingsStore.quality_tier = tier
	SettingsStore.save_cfg()
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		eng.call("set_quality", tier)
	_say("画质已切换为 %s" % _quality.get_item_text(index))


func _fill_binds() -> void:
	for c in _bind_box.get_children():
		c.queue_free()
	for a in ACTIONS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_bind_box.add_child(row)
		var l := _label("%s　%s" % [a[1], _key_text(a[0])], 14)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		_btn(row, "改键", _on_rebind.bind(a[0]))


func _key_text(action: String) -> String:
	if SettingsStore.keybinds.has(action):
		return OS.get_keycode_string(int(SettingsStore.keybinds[action]))
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var k := ev as InputEventKey
			return OS.get_keycode_string(
				k.physical_keycode if k.physical_keycode != 0 else k.keycode)
	return "—"


func _action_label(action: String) -> String:
	for a in ACTIONS:
		if a[0] == action:
			return a[1]
	return action


func _on_rebind(action: String) -> void:
	_rebinding = action
	_say("按下一个键，设为「%s」…（Esc 取消）" % _action_label(action))


func _on_reset() -> void:
	SettingsStore.keybinds = {}
	SettingsStore.fullscreen = false
	SettingsStore.vsync = true
	SettingsStore.vol_master = 0.8
	SettingsStore.vol_music = 0.8
	SettingsStore.vol_sfx = 0.8
	SettingsStore.quality_tier = "high"
	SettingsStore.brightness = 1.05
	SettingsStore.gamma = 1.10
	SettingsStore.screen_shake = true
	SettingsStore.damage_numbers = true
	SettingsStore.apply()
	SettingsStore.save_cfg()
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		eng.call("set_quality", "high")
	_sync_controls()
	_fill_binds()
	_say("已恢复默认")


func _say(text: String) -> void:
	if _msg != null:
		_msg.text = text
