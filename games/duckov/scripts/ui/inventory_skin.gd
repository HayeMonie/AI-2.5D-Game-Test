extends RefCounted

const ROOT := "res://games/duckov/art/ui/inventory/"
const GREEN := Color(0.28, 0.96, 0.11)
const PAPER := Color(0.93, 0.94, 0.90)
const MUTED := Color(0.72, 0.76, 0.73)
const SHADOW := Color(0.025, 0.032, 0.029, 0.92)
const AMBER := Color(1.0, 0.68, 0.22)
static var _art: Dictionary = {}
static var _option_normal: StyleBoxFlat
static var _option_hover: StyleBoxFlat


static func art(key: String) -> Texture2D:
	if not _art.has(key):
		var path := ROOT + key + ".png"
		if not ResourceLoader.exists(path):
			return null
		_art[key] = load(path) as Texture2D
	return _art.get(key) as Texture2D


static func release() -> void:
	_art.clear()


static func quality_textures() -> Array[Texture2D]:
	var textures: Array[Texture2D] = [null]
	for key in ["slot_common", "slot_fine", "slot_rare", "slot_epic", "slot_legend"]:
		textures.append(art(key))
	return textures


static func style(key: String, edges: Vector4, fallback: Color = SHADOW) -> StyleBox:
	var tex := art(key)
	if tex == null:
		var flat := StyleBoxFlat.new()
		flat.bg_color = fallback
		flat.border_color = Color(0.35, 0.41, 0.34, 0.75)
		flat.set_border_width_all(1)
		return flat
	var box := StyleBoxTexture.new()
	box.texture = tex
	box.texture_margin_left = edges.x
	box.texture_margin_top = edges.y
	box.texture_margin_right = edges.z
	box.texture_margin_bottom = edges.w
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		box.set_content_margin(side, 0.0)
	return box


static func panel() -> Panel:
	var p := Panel.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", style("panel", Vector4(92, 6, 100, 7)))
	return p


static func place(parent: Control, node: Control, rect: Rect2,
		padding := Vector4.ZERO) -> void:
	parent.add_child(node)
	node.anchor_left = rect.position.x
	node.anchor_top = rect.position.y
	node.anchor_right = rect.end.x
	node.anchor_bottom = rect.end.y
	node.offset_left = padding.x
	node.offset_top = padding.y
	node.offset_right = padding.z
	node.offset_bottom = padding.w


static func tile(parent: Control, key: String, rect: Rect2,
		sliced := false) -> Control:
	if sliced:
		var strip := Panel.new()
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		strip.add_theme_stylebox_override("panel", style(key, Vector4(12, 4, 12, 4),
			Color(0.19, 0.21, 0.18, 0.65)))
		place(parent, strip, rect)
		return strip
	var tr := TextureRect.new()
	tr.texture = art(key)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	place(parent, tr, rect)
	return tr


static func button(b: Button, variants: PackedStringArray, edges: Vector4,
		ink := GREEN) -> void:
	for i in variants.size():
		var name: String = ["normal", "hover", "pressed", "disabled"][i]
		b.add_theme_stylebox_override(name, style(variants[i], edges))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(key, ink)
	b.add_theme_color_override("font_disabled_color", MUTED.darkened(0.25))


static func action(b: Button) -> void:
	button(b, PackedStringArray(["button_normal", "button_hover", "button_pressed",
		"button_disabled"]), Vector4(10, 6, 10, 6))


## 还原“展开选项”的 1 px 灰框；键盘焦点和鼠标悬停共用原稿的浅绿描边。
static func menu_option(b: Button) -> void:
	var selected_ink := Color("#bfd89e")
	if _option_normal == null:
		_option_normal = StyleBoxFlat.new()
		_option_normal.bg_color = Color(0.47, 0.47, 0.47, 0.20)
		_option_normal.border_color = Color("#7a7a7a")
		_option_normal.set_border_width_all(1)
		_option_normal.content_margin_left = 10
		_option_normal.content_margin_right = 10
		_option_hover = _option_normal.duplicate() as StyleBoxFlat
		_option_hover.border_color = Color("#a2b986")
	b.add_theme_stylebox_override("normal", _option_normal)
	for mode in ["hover", "pressed", "hover_pressed", "focus"]:
		b.add_theme_stylebox_override(mode, _option_hover)
	b.add_theme_color_override("font_color", Color("#d6d6d6"))
	for color_key in ["font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(color_key, selected_ink)


static func label(text: String, px: int, tint := PAPER) -> Label:
	var l := Label.new()
	l.text = text
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", tint)
	l.add_theme_color_override("font_shadow_color", Color(0.025, 0.032, 0.029, 0.85))
	l.add_theme_constant_override("shadow_offset_y", 1)
	return l
