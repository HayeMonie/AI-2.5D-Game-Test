class_name TutorialHelp
extends CanvasLayer
## 游戏内 P 键教学手册。
##
## 页面定义在 `ManualPages.PAGES`，文案在 `data/manual/text_zh_en.json`。
## 本节点只负责渲染、翻页和“重看本页教学”信号；输入开关、暂停和角色
## 输入锁由 `TutorialManager` 统一处理，避免面板和教学总控各开一套热键。

signal replay_requested(phase: String)
signal opened
signal closed

## UiGuard 读它判断鼠标是否归 UI；也是其他面板互斥的唯一状态位。
static var is_open := false

const UiLayers := preload("res://games/duckov/scripts/ui/ui_layers.gd")
const PANEL_MIN := Vector2(960.0, 620.0)
const NAV_W := 210.0

var _page_index := 0
var _page_buttons: Array[Button] = []
var _title: Label = null
var _summary: Label = null
var _count: Label = null
var _status: Label = null
var _content: VBoxContainer = null
var _scroll: ScrollContainer = null
var _replay: Button = null


func _ready() -> void:
	layer = UiLayers.MODAL
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	ManualText.ensure()
	_build()


func _exit_tree() -> void:
	is_open = false


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_open or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_LEFT or k.keycode == KEY_PAGEUP:
		_select_page(_page_index - 1)
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_RIGHT or k.keycode == KEY_PAGEDOWN:
		_select_page(_page_index + 1)
		get_viewport().set_input_as_handled()


func _build() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.025, 0.035, 0.055, 0.9)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = PANEL_MIN
	panel.add_theme_stylebox_override("panel", _style())
	center.add_child(panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root.add_child(header)

	var title := Label.new()
	title.text = Loc.t("M_PANEL_TITLE", "Warducks 手册")
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(1.0, 0.84, 0.30))
	header.add_child(title)

	_count = Label.new()
	_count.add_theme_font_size_override("font_size", 13)
	_count.add_theme_color_override("font_color", Color(0.65, 0.85, 1.0))
	header.add_child(_count)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.62, 0.86, 1.0))
	header.add_child(_status)

	var close_hint := Label.new()
	close_hint.text = Loc.t("M_PANEL_CLOSE_HINT", "P / F1 / Esc 关闭")
	close_hint.add_theme_font_size_override("font_size", 13)
	close_hint.add_theme_color_override("font_color", Color(0.62, 0.86, 1.0))
	header.add_child(close_hint)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	root.add_child(body)

	var nav_panel := PanelContainer.new()
	nav_panel.custom_minimum_size = Vector2(NAV_W, 0.0)
	nav_panel.add_theme_stylebox_override("panel", _nav_style())
	body.add_child(nav_panel)

	var nav := VBoxContainer.new()
	nav.add_theme_constant_override("separation", 4)
	nav_panel.add_child(nav)

	var nav_title := Label.new()
	nav_title.text = Loc.t("M_PANEL_NAV", "目录")
	nav_title.add_theme_font_size_override("font_size", 14)
	nav_title.add_theme_color_override("font_color", Color(0.72, 0.78, 0.88))
	nav.add_child(nav_title)

	var group := ButtonGroup.new()
	for i in ManualPages.count():
		var p := ManualPages.page(i)
		var btn := Button.new()
		btn.text = "%02d  %s" % [i + 1, Loc.t(str(p.get("title", "")))]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.toggle_mode = true
		btn.button_group = group
		btn.custom_minimum_size = Vector2(NAV_W - 20.0, 34.0)
		btn.pressed.connect(_select_page.bind(i))
		nav.add_child(btn)
		_page_buttons.append(btn)

	var content_panel := PanelContainer.new()
	content_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_panel.add_theme_stylebox_override("panel", _content_style())
	body.add_child(content_panel)

	var content_box := VBoxContainer.new()
	content_box.add_theme_constant_override("separation", 8)
	content_panel.add_child(content_box)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(1.0, 0.84, 0.30))
	content_box.add_child(_title)

	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 14)
	_summary.add_theme_color_override("font_color", Color(0.68, 0.82, 0.95))
	content_box.add_child(_summary)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	content_box.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	_scroll.add_child(_content)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	root.add_child(footer)

	_replay = Button.new()
	_replay.text = Loc.t("TUT_HELP_REPLAY", "重看本页教学")
	_replay.custom_minimum_size = Vector2(150.0, 32.0)
	_replay.pressed.connect(_on_replay)
	footer.add_child(_replay)

	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)

	var close := Button.new()
	close.text = Loc.t("M_PANEL_CLOSE", "关闭")
	close.custom_minimum_size = Vector2(90.0, 32.0)
	close.pressed.connect(close_manual)
	footer.add_child(close)

	_select_page(0)


func open(page_id := "", pause_world := false) -> void:
	if not is_inside_tree():
		return
	var idx := ManualPages.index_of(page_id) if page_id != "" else _page_index
	if idx < 0:
		idx = _page_index
	_select_page(idx)
	visible = true
	is_open = true
	_set_status(pause_world)
	opened.emit()


func close_manual() -> void:
	if not is_open and not visible:
		return
	visible = false
	is_open = false
	closed.emit()


func toggle(pause_world := false) -> void:
	if is_open:
		close_manual()
	else:
		open("", pause_world)


func close_for_medical() -> void:
	close_manual()


func current_page_id() -> String:
	return str(ManualPages.page(_page_index).get("id", ""))


func page_count() -> int:
	return ManualPages.count()


func _select_page(index: int) -> void:
	if _page_buttons.is_empty():
		return
	_page_index = clampi(index, 0, _page_buttons.size() - 1)
	var p := ManualPages.page(_page_index)
	for i in _page_buttons.size():
		_page_buttons[i].button_pressed = i == _page_index
	_title.text = Loc.t(str(p.get("title", "")), "手册")
	_summary.text = Loc.t(str(p.get("summary", "")))
	_count.text = "%d / %d" % [_page_index + 1, ManualPages.count()]
	for child in _content.get_children():
		child.free()
	var sections := p.get("sections", []) as Array
	for key in sections:
		var body := RichTextLabel.new()
		body.bbcode_enabled = true
		body.fit_content = true
		body.scroll_active = false
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.add_theme_font_size_override("normal_font_size", 15)
		body.text = Loc.t(str(key))
		_content.add_child(body)
	var phase := str(p.get("phase", ""))
	_replay.visible = phase != ""
	_scroll.scroll_vertical = 0
	call_deferred("_reset_scroll")


func _reset_scroll() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = 0


func _on_replay() -> void:
	var p := ManualPages.page(_page_index)
	var phase := str(p.get("phase", ""))
	if phase == "":
		return
	close_manual()
	replay_requested.emit(phase)


func _set_status(pause_world: bool) -> void:
	if _status == null:
		return
	if pause_world:
		_status.text = Loc.t("M_PANEL_PAUSED", "已暂停 · 关闭后继续")
		_status.add_theme_color_override("font_color", Color(1.0, 0.84, 0.30))
	else:
		_status.text = Loc.t("M_PANEL_ONLINE", "联机中 · 世界继续运行")
		_status.add_theme_color_override("font_color", Color(1.0, 0.62, 0.42))


func _style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.10, 0.98)
	sb.border_color = Color(0.3, 0.5, 0.8, 0.65)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 14.0
	sb.content_margin_bottom = 14.0
	return sb


func _nav_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.08, 0.82)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	return sb


func _content_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.09, 0.12, 0.9)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	return sb
