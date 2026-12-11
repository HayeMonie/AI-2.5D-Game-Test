extends RefCounted
## 改枪台的切图与控件样式。槽位、候选、预设的状态由 GunsmithPanel 提供。

const GREEN := Color(0.32, 0.98, 0.05)
const TEXT := Color(0.92, 0.94, 0.96)
const DIM := Color(0.64, 0.69, 0.73)
const BACKGROUND := preload("res://games/duckov/art/ui/gunsmith/background.png")
const PANEL_LEFT := preload("res://games/duckov/art/ui/gunsmith/panel_left.png")
const PANEL_RIGHT := preload("res://games/duckov/art/ui/gunsmith/panel_right.png")
const PANEL_TITLE := preload("res://games/duckov/art/ui/gunsmith/panel_title.png")
const SECTION := preload("res://games/duckov/art/ui/gunsmith/section.png")
const PART_ROW := preload("res://games/duckov/art/ui/gunsmith/part_row.png")
const PART_HOVER := preload("res://games/duckov/art/ui/gunsmith/part_hover.png")
const INSTALLED := preload("res://games/duckov/art/ui/gunsmith/installed.png")
const INSTALLED_HOVER := preload("res://games/duckov/art/ui/gunsmith/installed_hover.png")
const PRESET := preload("res://games/duckov/art/ui/gunsmith/preset.png")
const PRESET_HOVER := preload("res://games/duckov/art/ui/gunsmith/preset_hover.png")
const DROPDOWN_HOVER := preload("res://games/duckov/art/ui/gunsmith/dropdown_hover.png")
const BUTTON := preload("res://games/duckov/art/ui/gunsmith/button.png")
const BUTTON_HOVER := preload("res://games/duckov/art/ui/gunsmith/button_hover.png")
const BUTTON_PRESSED := preload("res://games/duckov/art/ui/gunsmith/button_pressed.png")
const SLOT_EMPTY := preload("res://games/duckov/art/ui/gunsmith/slot_empty.png")
const SLOT_EMPTY_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_empty_selected.png")
const PART_POPUP := preload("res://games/duckov/art/ui/gunsmith/part_popup.png")
const SLOT_1 := preload("res://games/duckov/art/ui/gunsmith/slot_1.png")
const SLOT_1_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_1_selected.png")
const SLOT_2 := preload("res://games/duckov/art/ui/gunsmith/slot_2.png")
const SLOT_2_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_2_selected.png")
const SLOT_3 := preload("res://games/duckov/art/ui/gunsmith/slot_3.png")
const SLOT_3_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_3_selected.png")
const SLOT_4 := preload("res://games/duckov/art/ui/gunsmith/slot_4.png")
const SLOT_4_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_4_selected.png")
const SLOT_5 := preload("res://games/duckov/art/ui/gunsmith/slot_5.png")
const SLOT_5_SELECTED := preload("res://games/duckov/art/ui/gunsmith/slot_5_selected.png")
const SLOTS: Array[Texture2D] = [SLOT_EMPTY, SLOT_1, SLOT_2, SLOT_3, SLOT_4, SLOT_5]
const SLOTS_SELECTED: Array[Texture2D] = [SLOT_EMPTY_SELECTED, SLOT_1_SELECTED,
	SLOT_2_SELECTED, SLOT_3_SELECTED, SLOT_4_SELECTED, SLOT_5_SELECTED]
static var _menu_mark: Texture2D
static var _menu_unmarked: Texture2D


static func image(texture: Texture2D) -> TextureRect:
	var node := TextureRect.new()
	node.texture = texture
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node


static func plate(texture: Texture2D, inset := Vector2.ZERO, cap := 0) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = texture
	if cap > 0:
		style.set_texture_margin_all(cap)
	style.content_margin_left = inset.x
	style.content_margin_right = inset.x
	style.content_margin_top = inset.y
	style.content_margin_bottom = inset.y
	return style


static func flat(bg: Color, border := Color.TRANSPARENT, inset := Vector2.ZERO) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(int(border.a > 0.0))
	style.content_margin_left = inset.x
	style.content_margin_right = inset.x
	style.content_margin_top = inset.y
	style.content_margin_bottom = inset.y
	return style


static func button_skin(button: Button, active := false) -> void:
	button.add_theme_stylebox_override("normal",
		plate(BUTTON_HOVER if active else BUTTON, Vector2(11.0, 3.0), 8))
	button.add_theme_stylebox_override("hover", plate(BUTTON_HOVER, Vector2(11.0, 3.0), 8))
	button.add_theme_stylebox_override("pressed", plate(BUTTON_PRESSED, Vector2(11.0, 3.0), 8))
	button.add_theme_stylebox_override("disabled",
		flat(Color(0.09, 0.12, 0.15), Color.TRANSPARENT, Vector2(11.0, 3.0)))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_color_override("font_color", GREEN if active else TEXT)
	button.add_theme_color_override("font_hover_color", GREEN)
	button.add_theme_color_override("font_pressed_color", GREEN)
	button.add_theme_color_override("font_focus_color", GREEN)
	button.add_theme_color_override("font_disabled_color", DIM)
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


static func option_skin(button: OptionButton) -> void:
	button_skin(button)
	var inset := Vector2(12.0, 3.0)
	var normal := plate(PRESET, inset, 8)
	var active := plate(PRESET_HOVER, inset, 8)
	var disabled := flat(Color(0.09, 0.12, 0.15), Color.TRANSPARENT, inset)
	for state in ["normal", "normal_mirrored"]:
		button.add_theme_stylebox_override(state, normal)
	for state in ["hover", "hover_mirrored", "pressed", "pressed_mirrored", "hover_pressed"]:
		button.add_theme_stylebox_override(state, active)
	for state in ["disabled", "disabled_mirrored"]:
		button.add_theme_stylebox_override(state, disabled)
	var focus := flat(Color.TRANSPARENT, GREEN.darkened(0.34))
	focus.draw_center = false
	button.add_theme_stylebox_override("focus", focus)
	button.add_theme_constant_override("arrow_margin", 10)
	button.add_theme_constant_override("modulate_arrow", 1)
	button.add_theme_font_size_override("font_size", 15)
	button.fit_to_longest_item = false
	var menu := button.get_popup()
	menu.add_theme_stylebox_override("panel", flat(Color(0.033, 0.047, 0.060),
		Color(0.27, 0.40, 0.34), Vector2(8.0, 5.0)))
	menu.add_theme_stylebox_override("hover", plate(DROPDOWN_HOVER))
	menu.add_theme_color_override("font_color", TEXT)
	menu.add_theme_color_override("font_hover_color", GREEN)
	menu.add_theme_color_override("font_disabled_color", DIM)
	menu.add_theme_font_size_override("font_size", 14)
	menu.add_theme_constant_override("v_separation", 8)
	menu.add_theme_constant_override("h_separation", 6)
	if _menu_mark == null:
		var mark := Image.create_empty(8, 14, false, Image.FORMAT_RGBA8)
		_menu_unmarked = ImageTexture.create_from_image(mark)
		mark.fill_rect(Rect2i(2, 1, 2, 12), GREEN)
		_menu_mark = ImageTexture.create_from_image(mark)
	menu.add_theme_icon_override("radio_checked", _menu_mark)
	menu.add_theme_icon_override("radio_unchecked", _menu_unmarked)


static func edit_skin(edit: LineEdit) -> void:
	edit.add_theme_stylebox_override("normal",
		flat(Color(0.02, 0.025, 0.035, 0.86), Color(0.25, 0.29, 0.33), Vector2(9.0, 3.0)))
	edit.add_theme_stylebox_override("focus",
		flat(Color(0.02, 0.025, 0.035, 0.86), GREEN.darkened(0.35), Vector2(9.0, 3.0)))
	edit.add_theme_color_override("font_color", TEXT)
	edit.add_theme_color_override("font_placeholder_color", DIM)


static func slot_texture(quality: int, selected: bool) -> Texture2D:
	var level := clampi(quality, 0, SLOTS.size() - 1)
	return SLOTS_SELECTED[level] if selected else SLOTS[level]
