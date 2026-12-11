class_name TutorialUi
extends CanvasLayer
## TUT.2 指示系统（TU-02）：底部步骤横幅 + 高亮框 + 边缘箭头 + 按键提示。
## 不遮挡准星与既有 HUD：横幅钉在屏幕底部居中（进度条区域上方），高亮层
## mouse_filter 全部 IGNORE，只有两个按钮接收点击。各分辨率下用锚点定位，
## 不写死像素坐标。

signal continue_pressed
signal skip_pressed

const HL_COLOR := Color(1.0, 0.84, 0.30)
const BANNER_W := 620.0

var _hl: Control = null
var _root: Control = null
var _progress: Label = null
var _text: Label = null
var _hint: Label = null
var _btn_go: Button = null
var _btn_skip: Button = null

var _target := Rect2()
var _target_on := false
var _arrow_at := Vector2.ZERO
var _arrow_dir := Vector2.ZERO
var _pulse := 0.0


func _ready() -> void:
	layer = 30
	_build()
	add_to_group(&"equipment_view_hints")


## Leave the active step and saved progress alone while the player inspects equipment.
func set_equipment_view(active: bool) -> void:
	_root.visible = not active
	_hl.modulate.a = 0.0 if active else 1.0


func _build() -> void:
	_hl = Control.new()
	_hl.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hl.draw.connect(_draw_hl)
	add_child(_hl)

	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	panel.add_theme_stylebox_override("panel", _panel_style())
	_root.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	_progress = Label.new()
	_progress.add_theme_font_size_override("font_size", 13)
	_progress.add_theme_color_override("font_color", Color(0.65, 0.85, 1.0))
	box.add_child(_progress)

	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(BANNER_W, 0.0)
	_text.add_theme_font_size_override("font_size", 17)
	box.add_child(_text)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 10)
	box.add_child(bottom)

	_hint = Label.new()
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.add_theme_font_size_override("font_size", 14)
	_hint.add_theme_color_override("font_color", HL_COLOR)
	bottom.add_child(_hint)

	_btn_go = Button.new()
	_btn_go.text = Loc.t("TUT_UI_CONTINUE", "继续")
	_btn_go.custom_minimum_size = Vector2(86.0, 30.0)
	_btn_go.pressed.connect(func() -> void: continue_pressed.emit())
	bottom.add_child(_btn_go)

	_btn_skip = Button.new()
	_btn_skip.text = Loc.t("TUT_UI_SKIP", "跳过")
	_btn_skip.custom_minimum_size = Vector2(64.0, 30.0)
	_btn_skip.pressed.connect(func() -> void: skip_pressed.emit())
	bottom.add_child(_btn_skip)

	# 底部居中、离下边缘留 140px：进度条 / 血条 / 提示带在更下面，不叠
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM,
		Control.PRESET_MODE_MINSIZE, 140.0)
	_hide_all()


func _panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.08, 0.82)
	sb.border_color = Color(HL_COLOR.r, HL_COLOR.g, HL_COLOR.b, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	return sb


## 显示一步。need_continue = 完成判定是"继续"或死亡暂停中。
func show_step(s: Dictionary, idx: int, total: int, need_continue: bool,
		death_paused := false) -> void:
	visible = true
	_hl.visible = true
	_progress.text = "%s · %s" % [
		Loc.t("TUT_UI_PROGRESS", "教学 %d / %d") % [idx + 1, total],
		str(s.get("phase", "")),
	]
	var body := Loc.t(str(s.get("text", "")))
	if death_paused:
		body += "\n" + Loc.t("TUT_UI_DEATH_PAUSED", "进度已保存，重生后继续。")
	_text.text = body
	_hint.text = _hint_text(s)
	_btn_go.visible = need_continue or death_paused
	_btn_go.text = Loc.t("TUT_UI_CONTINUE", "继续")
	_btn_skip.visible = bool(s.get("skippable", true)) and not death_paused


func _hint_text(s: Dictionary) -> String:
	var h := str(s.get("hint", ""))
	if h == "":
		return ""
	if h.begins_with("key:"):
		return "按键：%s" % TutorialUi.action_label(h.substr(4))
	return h


## 动作 → 可读键名（换过键位也能跟着显示对）。
static func action_label(action: String) -> String:
	if not InputMap.has_action(action):
		return action
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var k := ev as InputEventKey
			var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
			if code != 0:
				return OS.get_keycode_string(code)
	return action


func hide_all() -> void:
	_hide_all()


func _hide_all() -> void:
	visible = false
	if _hl != null:
		_hl.visible = false


## 每帧由 manager 喂目标位置。on=false 时画箭头把人往那儿指。
func set_target(rect: Rect2, on: bool, arrow_at: Vector2,
		arrow_dir: Vector2) -> void:
	_target = rect
	_target_on = on
	_arrow_at = arrow_at
	_arrow_dir = arrow_dir
	_hl.queue_redraw()


func _process(delta: float) -> void:
	if not visible or not _hl.visible:
		return
	_pulse = fmod(_pulse + delta * 3.0, TAU)
	if _target_on:
		_hl.queue_redraw()


func _draw_hl() -> void:
	if _target_on:
		var grow := sin(_pulse) * 3.0
		var r := _target.grow(grow)
		_hl.draw_rect(r, Color(HL_COLOR.r, HL_COLOR.g, HL_COLOR.b, 0.10), true)
		# 四角括号，比整框更不挡视线
		var arm := minf(18.0, r.size.x * 0.25)
		var arm_y := minf(18.0, r.size.y * 0.25)
		var w := 2.5
		for corner in [r.position, Vector2(r.end.x, r.position.y),
				Vector2(r.position.x, r.end.y), r.end]:
			var sx := -1.0 if corner.x == r.position.x else 1.0
			var sy := -1.0 if corner.y == r.position.y else 1.0
			_hl.draw_line(corner, corner + Vector2(arm * sx, 0), HL_COLOR, w)
			_hl.draw_line(corner, corner + Vector2(0, arm_y * sy), HL_COLOR, w)
	elif _arrow_dir != Vector2.ZERO:
		var tip := _arrow_at + _arrow_dir * 16.0
		var side := _arrow_dir.orthogonal() * 10.0
		var pts := PackedVector2Array([tip, _arrow_at + side,
			_arrow_at - side])
		_hl.draw_colored_polygon(pts, HL_COLOR)
