extends Control
## 后备箱 V2.1 的视图；状态、容量和装卸动作由 VehicleUI 提供。

const SkinX := preload("res://games/duckov/scripts/ui/inventory_skin.gd")
const HudStyle := preload("res://games/duckov/scripts/vehicle/vehicle_hud_view.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const HudArt := preload("res://games/duckov/scripts/ui/raid_hud_art.gd")
const CORE_ICON := preload("res://games/duckov/art/ui/logi/energy.png")
const EDGE := Color("#38483d")
const GREEN := Color("#a1f47f")
const AMBER := Color("#ffd079")
const RED := Color("#ffab92")

var panel: PanelContainer
var scroll: ScrollContainer
var core_text: Label
var core_button: Button
var status_text: Label
var status_title: Label
var status_hint: Label
var progress: ProgressBar
var close_button: Button
var pack_col: VBoxContainer
var trunk_col: VBoxContainer
var bay_col: VBoxContainer
var _zones: Dictionary = {}
var _vehicle: Label
var _parking: Label
var _weight: Label
var _weight_bar: ProgressBar
var _crates: Label
var _status_mark: ColorRect
var _status_numbers: Label
var _status_meter: VBoxContainer
var _peek_name: Label
var _peek_desc: Label
var _peek_route: Label
var _pack_note: Label
var _columns: HBoxContainer
var _peek: PanelContainer
var _close_key := ""
var _close_cap: Label
var _compact := false
var _base: ColorRect
var _cap: ColorRect


func build(close_action: Callable, core_action: Callable) -> void:
	name = "TrunkRoot"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP
	DuckovSkin.apply(self)
	var mask := ColorRect.new()
	mask.name = "TrunkMask"
	mask.color = Color(0.035, 0.055, 0.042, 0.62)
	mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(mask)
	mask.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			close_action.call()
			mask.accept_event())
	_base = ColorRect.new()
	_base.color = Color("#141a16")
	_base.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_base)
	panel = PanelContainer.new()
	panel.name = "TrunkPanel"
	panel.add_theme_stylebox_override("panel", _texture(HudStyle.ART[&"panel"], Vector4(52, 7, 119, 14)))
	add_child(panel)
	_cap = ColorRect.new()
	_cap.color = HudStyle.GREEN
	_cap.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_cap)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	panel.add_child(outer)
	_build_top(outer, close_action)
	scroll = ScrollContainer.new()
	scroll.name = "TrunkGoods"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var handle := plate(Color("#77897b"))
	handle.content_margin_left = 3
	handle.content_margin_right = 3
	for key in ["grabber", "grabber_highlight", "grabber_pressed"]:
		scroll.get_v_scroll_bar().add_theme_stylebox_override(key, handle)
	scroll.get_v_scroll_bar().add_theme_stylebox_override("scroll", StyleBoxEmpty.new())
	outer.add_child(scroll)
	var body := _margin(14, 12, 14, 12)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	_columns = HBoxContainer.new()
	_columns.add_theme_constant_override("separation", 12)
	body.add_child(_columns)
	pack_col = _zone(_columns, "B", "随身背包", "点物品存入车辆")
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 10)
	_columns.add_child(right)
	trunk_col = _zone(right, "T", "通用货舱", "点物品取回背包")
	bay_col = _zone(right, "A", "专属弹槽", "弹药箱优先存这里")
	_build_footer(outer, core_action)


func _build_top(outer: VBoxContainer, close_action: Callable) -> void:
	var top := _plate_in(outer, plate(Color("#151d18"), EDGE, Vector2(16, 10)))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	top.add_child(row)
	var title := VBoxContainer.new()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_constant_override("separation", 2)
	row.add_child(title)
	title.add_child(SkinX.label("载具交互 / 货物转移", 12, GREEN))
	title.add_child(SkinX.label("载具后备箱", 27))
	var vehicle_info := VBoxContainer.new()
	vehicle_info.custom_minimum_size.x = 112
	row.add_child(vehicle_info)
	_vehicle = SkinX.label("", 17)
	vehicle_info.add_child(_vehicle)
	_parking = SkinX.label("● 已停车", 12, GREEN)
	vehicle_info.add_child(_parking)
	var weight_info := VBoxContainer.new()
	weight_info.custom_minimum_size.x = 96
	row.add_child(weight_info)
	_weight = SkinX.label("", 15)
	weight_info.add_child(_weight)
	_weight_bar = _bar(GREEN)
	weight_info.add_child(_weight_bar)
	_crates = SkinX.label("", 15)
	_crates.custom_minimum_size.x = 99
	row.add_child(_crates)
	close_button = Button.new()
	close_button.custom_minimum_size = Vector2(84, 36)
	close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_button.add_theme_font_size_override("font_size", 14)
	SkinX.menu_option(close_button)
	close_button.pressed.connect(close_action)
	row.add_child(close_button)
	var content := HBoxContainer.new()
	content.mouse_filter = MOUSE_FILTER_IGNORE
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_theme_constant_override("separation", 5)
	close_button.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_close_cap = SkinX.label("", 12)
	_close_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_close_cap.custom_minimum_size = Vector2(20, 24)
	var chip := _plate_in(content, _texture(HudArt.texture(&"key"), Vector4(4, 4, 4, 4)))
	chip.mouse_filter = MOUSE_FILTER_IGNORE
	chip.custom_minimum_size = Vector2(20, 22)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.add_child(_close_cap)
	var close_text := SkinX.label("关闭", 14)
	close_text.clip_text = false
	close_text.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	content.add_child(close_text)
	update_key()


func _zone(parent: Container, code: String, title: String, instruction: String) -> VBoxContainer:
	var frame := _plate_in(parent, plate(Color("#101711"), EDGE))
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	frame.add_child(wrap)
	var top := _plate_in(wrap, plate(Color("#202c22"), EDGE, Vector2(9, 6)))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	top.add_child(row)
	var badge := _plate_in(row, _texture(HudStyle.ART[&"section_title"], Vector4(5, 3, 5, 3)))
	badge.custom_minimum_size = Vector2(25, 26)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var letter := SkinX.label(code, 15)
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.add_child(letter)
	var identity := VBoxContainer.new()
	identity.add_theme_constant_override("separation", 1)
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(identity)
	identity.add_child(SkinX.label(title, 16))
	identity.add_child(SkinX.label(instruction, 12, SkinX.MUTED))
	var readout := SkinX.label("", 14, SkinX.PAPER)
	readout.custom_minimum_size.x = 62 if code != "A" else 132
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var counter := _plate_in(row, plate(Color("#101811"), EDGE, Vector2(6, 4)))
	counter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	counter.add_child(readout)
	var padding := _margin(9, 8, 9, 9)
	wrap.add_child(padding)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 6)
	padding.add_child(inner)
	var cells := VBoxContainer.new()
	cells.add_theme_constant_override("separation", 0)
	inner.add_child(cells)
	_zones[code] = {"header": top, "readout": readout, "frame": frame}
	if code == "B":
		_pack_note = SkinX.label("", 12, SkinX.MUTED)
		inner.add_child(_pack_note)
		_peek = _plate_in(inner, plate(Color("#18231a"), EDGE, Vector2(8, 5)))
		var detail := VBoxContainer.new()
		detail.add_theme_constant_override("separation", 1)
		_peek.add_child(detail)
		_peek_name = SkinX.label("物品一览", 14)
		_peek_desc = SkinX.label("将鼠标移到物品上查看装卸去向", 12, SkinX.MUTED)
		_peek_route = SkinX.label("", 12, GREEN)
		detail.add_child(_peek_name)
		detail.add_child(_peek_desc)
		detail.add_child(_peek_route)
	return cells


func _build_footer(outer: VBoxContainer, core_action: Callable) -> void:
	var foot := _plate_in(outer, plate(Color("#151d17"), EDGE, Vector2(13, 8)))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 7)
	foot.add_child(box)
	var row := HBoxContainer.new()
	row.name = "CoreTrunkBar"
	row.add_theme_constant_override("separation", 9)
	box.add_child(row)
	var icon_frame := _plate_in(row, plate(Color("#2d2a1e"), Color("#716245"), Vector2(2, 2)))
	icon_frame.custom_minimum_size = Vector2(36, 36)
	var icon := TextureRect.new()
	var sprite := AtlasTexture.new()
	sprite.atlas = CORE_ICON
	sprite.region = Rect2(0, 0, 56, 64)
	icon.texture = sprite
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = MOUSE_FILTER_IGNORE
	icon_frame.add_child(icon)
	var core_status := VBoxContainer.new()
	core_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	core_status.add_theme_constant_override("separation", 1)
	row.add_child(core_status)
	core_status.add_child(SkinX.label("能量核心", 15))
	core_text = SkinX.label("", 12, SkinX.MUTED)
	core_status.add_child(core_text)
	core_button = Button.new()
	core_button.name = "CoreTrunkButton"
	core_button.custom_minimum_size = Vector2(144, 36)
	core_button.add_theme_font_size_override("font_size", 14)
	SkinX.action(core_button)
	core_button.pressed.connect(core_action)
	row.add_child(core_button)
	var status := _plate_in(box, plate(Color("#0d150f"), Color("#4a5d4d"), Vector2(10, 5)))
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 8)
	status.add_child(strip)
	_status_mark = ColorRect.new()
	_status_mark.custom_minimum_size.x = 3
	_status_mark.mouse_filter = MOUSE_FILTER_IGNORE
	strip.add_child(_status_mark)
	var copy := VBoxContainer.new()
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.add_theme_constant_override("separation", 0)
	strip.add_child(copy)
	status_title = SkinX.label("", 15)
	status_text = SkinX.label("", 12, SkinX.MUTED)
	copy.add_child(status_title)
	copy.add_child(status_text)
	_status_meter = VBoxContainer.new()
	_status_meter.custom_minimum_size.x = 174
	strip.add_child(_status_meter)
	_status_numbers = SkinX.label("", 12)
	_status_numbers.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_meter.add_child(_status_numbers)
	progress = _bar(AMBER)
	_status_meter.add_child(progress)
	status_hint = status_text


func fit(viewport_size: Vector2) -> void:
	var width := floorf(minf(1120.0, viewport_size.x - 2.0 * clampf(viewport_size.x * 0.035, 12.0, 48.0)))
	var height := floorf(minf(730.0, viewport_size.y - 2.0 * clampf(viewport_size.y * 0.045, 12.0, 56.0)))
	for node: Control in [_base, panel]:
		node.set_anchors_preset(Control.PRESET_CENTER)
		node.offset_left = -width * 0.5
		node.offset_right = width * 0.5
		node.offset_top = -height * 0.5
		node.offset_bottom = height * 0.5
	_cap.set_anchors_preset(Control.PRESET_CENTER)
	_cap.offset_left = width * 0.5 - 120
	_cap.offset_right = width * 0.5
	_cap.offset_top = -height * 0.5 - 4
	_cap.offset_bottom = -height * 0.5
	_compact = width < 630
	_weight_bar.visible = not _compact
	_crates.custom_minimum_size.x = 75 if _compact else 99
	_vehicle.get_parent().custom_minimum_size.x = 76 if _compact else 112
	_weight.get_parent().custom_minimum_size.x = 65 if _compact else 96
	close_button.custom_minimum_size.x = 61 if _compact else 84
	_peek.visible = height >= 355
	_status_meter.custom_minimum_size.x = 106 if _compact else 174


func cell_size(viewport_size: Vector2, left_columns: int, right_columns: int) -> float:
	var width := minf(1120.0, viewport_size.x - 2.0 * clampf(viewport_size.x * 0.035, 12.0, 48.0))
	var column_space := (width - 28.0 - 12.0) * 0.5 - 32.0
	return clampf(floorf(column_space / float(maxi(maxi(left_columns, right_columns), 1))), 16.0, 68.0)


func update_key() -> void:
	var key := Paint.key_text(&"vehicle_trunk", "")
	if _close_key == key and not close_button.accessibility_name.is_empty():
		return
	_close_key = key
	_close_cap.text = key
	_close_cap.get_parent().visible = key != ""
	_close_cap.custom_minimum_size.x = maxf(20.0, Paint.font().get_string_size(key,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 7.0)
	close_button.accessibility_name = "%s 关闭" % key if key != "" else "关闭"
	close_button.tooltip_text = "Esc 关闭"


func present_vehicle(vehicle_name: String, load_value: float, crate_count: int, crate_limit: int,
		can_load: bool) -> void:
	_vehicle.text = vehicle_name
	_parking.text = "● 已停车" if can_load else "● 装卸受限"
	_parking.add_theme_color_override("font_color", GREEN if can_load else AMBER)
	_weight.text = "载重 %d%%" % roundi(load_value * 100.0)
	_weight_bar.value = load_value
	_crates.text = "后勤箱 %d/%d" % [crate_count, crate_limit]


func present_section(code: String, used: int, capacity: int, reserve := -1) -> void:
	var readout: Label = _zones[code]["readout"]
	var frame: PanelContainer = _zones[code]["frame"]
	frame.visible = capacity > 0
	readout.text = "%d / %d" % [used, capacity]
	if reserve >= 0:
		readout.text += "  备弹 %d 发" % reserve
	if code == "A":
		_pack_note.text = "B → T / A  按物品类型分流" if capacity > 0 else "B → T  存入通用货舱"


func show_destination(code: String) -> void:
	for tag in _zones:
		var top: PanelContainer = _zones[tag]["header"]
		var sb := top.get_theme_stylebox("panel") as StyleBoxFlat
		var active: bool = tag == code
		sb.border_color = AMBER if active else EDGE
		sb.set_border_width(SIDE_LEFT, 3 if active else 1)


func inspect(title: String, detail: String, route: String) -> void:
	_peek_name.text = title
	_peek_desc.text = detail
	_peek_route.text = route


func present_status(title: String, detail: String, ratio: float, remaining: float, tint: Color) -> void:
	status_title.text = title
	status_title.add_theme_color_override("font_color", tint)
	status_text.text = detail
	_status_mark.color = tint
	_status_meter.visible = ratio >= 0.0
	if ratio >= 0.0:
		progress.value = ratio
		_status_numbers.text = "%d%%    剩余 %.1f 秒" % [roundi(ratio * 100.0), remaining]
		_status_numbers.add_theme_color_override("font_color", tint)


static func plate(bg: Color, edge := Color.TRANSPARENT, padding := Vector2.ZERO) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = edge
	if edge.a > 0:
		box.set_border_width_all(1)
	box.set_content_margin(SIDE_LEFT, padding.x)
	box.set_content_margin(SIDE_RIGHT, padding.x)
	box.set_content_margin(SIDE_TOP, padding.y)
	box.set_content_margin(SIDE_BOTTOM, padding.y)
	return box


static func _texture(tex: Texture2D, edges: Vector4) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	box.texture = tex
	box.texture_margin_left = edges.x
	box.texture_margin_top = edges.y
	box.texture_margin_right = edges.z
	box.texture_margin_bottom = edges.w
	box.set_content_margin_all(0.0)
	return box


static func _margin(l: int, t: int, r: int, b: int) -> MarginContainer:
	var pad := MarginContainer.new()
	for spec in [["margin_left", l], ["margin_top", t], ["margin_right", r], ["margin_bottom", b]]:
		pad.add_theme_constant_override(spec[0], spec[1])
	return pad


static func _plate_in(parent: Control, skin: StyleBox) -> PanelContainer:
	var node := PanelContainer.new()
	node.add_theme_stylebox_override("panel", skin)
	parent.add_child(node)
	return node


static func _bar(color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.max_value = 1.0
	bar.step = 0.0
	bar.show_percentage = false
	bar.custom_minimum_size.y = 5
	bar.add_theme_stylebox_override("background", plate(Color("#304036")))
	bar.add_theme_stylebox_override("fill", plate(color))
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return bar
