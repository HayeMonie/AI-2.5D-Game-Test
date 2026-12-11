extends RefCounted

const Art := preload("res://games/duckov/scripts/ui/raid_hud_art.gd")
const ThemeSource := preload("res://games/duckov/scripts/ui/duckov_skin.gd")
const TEXT := Color(0.94, 0.95, 0.91)
const MUTED := Color(0.77, 0.81, 0.77)
const AMBER := Color(1.0, 0.73, 0.34)
const RED := Color(1.0, 0.41, 0.34)
const PANEL := Color(0.055, 0.075, 0.063, 0.70)
static var _key_ink: Dictionary = {}


static func font_px(s: float, pixels: float, minimum := 12) -> int:
	return maxi(int(roundf(s * pixels)), minimum)


static func font() -> Font:
	return ThemeSource.THEME.default_font


static func fit(value: String, width: float, px: int) -> String:
	var f := font()
	if f.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= width:
		return value
	var out := value
	while not out.is_empty():
		out = out.left(-1)
		if f.get_string_size(out + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= width:
			return out + "…"
	return ""


static func label(canvas: CanvasItem, box: Rect2, value: String, px: int,
		align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, color: Color = TEXT) -> void:
	if box.size.x <= 0.0 or value.is_empty():
		return
	var f := font()
	var baseline := box.position + Vector2(0.0,
		(box.size.y - f.get_height(px)) * 0.5 + f.get_ascent(px))
	var clipped := fit(value, box.size.x, px)
	canvas.draw_string_outline(f, baseline, clipped, align, box.size.x, px,
		2, Color(0.03, 0.04, 0.04, 0.82))
	canvas.draw_string(f, baseline, clipped, align, box.size.x, px, color)


static func keycap_label(canvas: CanvasItem, box: Rect2, value: String, px: int) -> void:
	var f := font()
	var width := f.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var baseline := box.get_center() + Vector2(-width * 0.5, px * 0.35)
	if value.length() == 1:
		var cache_key := Vector2i(value.unicode_at(0), px)
		if not _key_ink.has(cache_key):
			_key_ink[cache_key] = _glyph_ink(f, cache_key)
		var ink: Rect2 = _key_ink[cache_key]
		if ink.has_area():
			baseline = box.get_center() - ink.get_center()
	canvas.draw_string_outline(f, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 1,
		Color(0.045, 0.055, 0.039, 0.82))
	canvas.draw_string(f, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, px, TEXT)


static func hint_keycap(canvas: CanvasItem, right_center: Vector2, value: String,
		unit: float, px: int) -> Rect2:
	var mouse := value == "左键" or value == "右键"
	var width := unit if mouse else maxf(unit, ceilf(font().get_string_size(
		value, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x + 10.0))
	var box := Rect2(roundf(right_center.x - width), roundf(right_center.y - unit * 0.5),
		width, unit)
	if width <= unit:
		sprite(canvas, &"key", box, Color(0.86, 0.88, 0.80, 0.80))
	else:
		canvas.draw_rect(box, PANEL)
	if mouse:
		var mark := Vector2(10.0, 14.0) * (unit / 27.0)
		sprite(canvas, &"mouse_left" if value == "左键" else &"mouse_right",
			Rect2(box.get_center() - mark * 0.5, mark))
	else:
		keycap_label(canvas, box, value, px)
	return box


static func _glyph_ink(f: Font, key: Vector2i) -> Rect2:
	var ts := TextServerManager.get_primary_interface()
	var raster_size := Vector2i(key.y, 0)
	for face in f.get_rids():
		var glyph := ts.font_get_glyph_index(face, key.y, key.x, 0)
		if glyph > 0:
			ts.font_render_glyph(face, raster_size, glyph)
			return Rect2(ts.font_get_glyph_offset(face, raster_size, glyph),
				ts.font_get_glyph_size(face, raster_size, glyph))
	return Rect2()


static func sprite(canvas: CanvasItem, key: StringName, dest: Rect2, tint := Color.WHITE) -> void:
	var t := Art.texture(key)
	if t != null:
		canvas.draw_texture_rect(t, dest, false, tint)


static func icon(canvas: CanvasItem, t: Texture2D, box: Rect2, tint := Color.WHITE) -> void:
	if t == null or t.get_size().x <= 0.0 or t.get_size().y <= 0.0:
		return
	var ratio := minf(box.size.x / t.get_size().x, box.size.y / t.get_size().y)
	var extent := t.get_size() * ratio
	canvas.draw_texture_rect(t, Rect2(box.get_center() - extent * 0.5, extent), false, tint)


static func fill(canvas: CanvasItem, key: StringName, box: Rect2, ratio: float) -> void:
	var value := clampf(ratio, 0.0, 1.0)
	var t := Art.texture(key)
	if t == null or value <= 0.0:
		return
	var u := t.get_size()
	canvas.draw_texture_rect_region(t,
		Rect2(box.position, Vector2(box.size.x * value, box.size.y)),
		Rect2(0.0, 0.0, u.x * value, u.y))


static func bar(canvas: CanvasItem, box: Rect2, ratio: float, key: StringName = &"bar_white") -> void:
	sprite(canvas, &"bar_track", box)
	fill(canvas, key, box, ratio)


static func key_text(action: StringName, fallback: String = "") -> String:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var k: InputEventKey = event
			return OS.get_keycode_string(k.physical_keycode if k.physical_keycode != 0 else k.keycode)
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_LEFT:
				return "左键"
			if event.button_index == MOUSE_BUTTON_RIGHT:
				return "右键"
			return event.as_text()
	return fallback
