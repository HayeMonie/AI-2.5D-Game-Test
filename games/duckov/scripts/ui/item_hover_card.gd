extends VBoxContainer
## 从 305×165 原稿分出三段：每段随自己的文字长高，边线与投影不拉粗。
const BACK := preload("res://games/duckov/art/ui/inventory/menu.png")
const COIN := preload("res://games/duckov/art/ui/inventory/coin.png")
const HudArt := preload("res://games/duckov/scripts/ui/raid_hud_art.gd")
const UiSkin := preload("res://games/duckov/scripts/ui/duckov_skin.gd")
const Defs := preload("res://games/duckov/scripts/item_defs.gd")
const Ammo := preload("res://games/duckov/scripts/ammo_presentation.gd")
const Item := preload("res://games/duckov/scripts/item_data.gd")
const Part := preload("res://games/duckov/scripts/attachment_data.gd")

const INK := Color("#e1e1dd")
const MUTED := Color("#c3c3be")
var _stripe: ColorRect
var _name_text: Label
var _kind: Label
var _name_width := 0.0
var _metrics: HBoxContainer
var _price: Label
var _weight: Label
var _stats: GridContainer
var _footer: Label


func _ready() -> void:
	theme = UiSkin.THEME
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	add_theme_constant_override("separation", 0)
	var header := _section(Rect2(0, 0, 305, 32), Vector4(1, 1, 6, 1), Vector4(10, 4, 14, 4), 32)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 5)
	header.add_child(line)
	_stripe = ColorRect.new()
	_stripe.custom_minimum_size = Vector2(4, 19)
	_stripe.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(_stripe)
	_name_text = _label(17, INK)
	_name_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.add_child(_name_text)
	_kind = _label(13, MUTED)
	line.add_child(_kind)
	var body := _section(Rect2(0, 32, 305, 83), Vector4(1, 0, 6, 0), Vector4(10, 7, 15, 8), 82)
	var contents := VBoxContainer.new()
	contents.add_theme_constant_override("separation", 4)
	body.add_child(contents)
	_metrics = HBoxContainer.new()
	contents.add_child(_metrics)
	_price = _metric(COIN)
	_weight = _metric(HudArt.texture(&"weight_normal"))
	_stats = GridContainer.new()
	_stats.add_theme_constant_override("h_separation", 8)
	_stats.add_theme_constant_override("v_separation", 3)
	contents.add_child(_stats)
	var foot := _section(Rect2(0, 115, 305, 50), Vector4(1, 0, 6, 6), Vector4(10, 4, 15, 10), 50)
	_footer = _label(13, MUTED)
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.max_lines_visible = 4
	_footer.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	foot.add_child(_footer)


func _draw() -> void:
	# 给半透明原图垫一层，背后的物品格与文字不会透进提示里。
	draw_rect(Rect2(Vector2.ZERO, (size - Vector2(5, 5)).max(Vector2.ZERO)), Color("#555555"))


func _section(region: Rect2, edges: Vector4, pad: Vector4, min_height: float) -> PanelContainer:
	var box := PanelContainer.new()
	var art := StyleBoxTexture.new()
	art.texture = BACK
	art.region_rect = region
	art.texture_margin_left = edges.x
	art.texture_margin_top = edges.y
	art.texture_margin_right = edges.z
	art.texture_margin_bottom = edges.w
	art.content_margin_left = pad.x
	art.content_margin_top = pad.y
	art.content_margin_right = pad.z
	art.content_margin_bottom = pad.w
	box.add_theme_stylebox_override("panel", art)
	box.custom_minimum_size.y = min_height
	add_child(box)
	return box


func _label(px: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


func _metric(texture: Texture2D) -> Label:
	var pair := HBoxContainer.new()
	pair.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pair.add_theme_constant_override("separation", 4)
	_metrics.add_child(pair)
	var icon := TextureRect.new()
	icon.texture = texture
	icon.custom_minimum_size = Vector2(15, 15)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pair.add_child(icon)
	var value := _label(13, INK)
	pair.add_child(value)
	return value


static func item_stats(d: Item) -> Array[String]:
	var rows: Array[String] = []
	if Ammo.is_ammo(d):
		rows.append("口径：%s" % Ammo.caliber_label(d))
	if d.max_stack > 1:
		rows.append("每格可堆：%d" % d.max_stack)
	if d.max_durability > 0.0:
		rows.append("耐久上限：%.0f" % d.max_durability)
	if d.armor_value > 0.0:
		rows.append("护甲：%.1f" % d.armor_value)
	if d.move_speed_bonus != 0.0:
		rows.append("移速：%+.0f%%" % (d.move_speed_bonus * 100.0))
	if d.capacity_bonus != 0:
		rows.append("背包容量：%+d 格" % d.capacity_bonus)
	if d.use_heal > 0.0:
		rows.append("使用：回复生命 %.0f" % d.use_heal)
	if d.use_energy > 0.0:
		rows.append("使用：回复能量 %.0f" % d.use_energy)
	if d.use_water > 0.0:
		rows.append("使用：回复水分 %.0f" % d.use_water)
	if d.is_rescue_usable():
		rows.append("救助：倒地队友恢复至 %.0f%% 生命" % (d.revive_ratio * 100.0))
	if d.sticky:
		rows.append("受保护：不能卖出 / 丢弃")
	return rows


func present_item(d: Item, extra: Array[String]) -> void:
	if d.attachment != null:
		present_part(d.attachment, d, d.description, false, extra)
		return
	var title := d.display_name
	if Ammo.is_ammo(d):
		var tier := Ammo.tier_label(d)
		if not tier.is_empty() and not title.contains(tier):
			title += " · " + tier
		var caliber := Ammo.caliber_label(d).get_slice(" ", 0)
		if (caliber.contains("×") or caliber.to_lower().contains("x")) and not title.contains(caliber):
			title += " [%s]" % caliber
	_bind(title, Defs.category_name(d.category), d.quality_name(), d.quality_color(),
		d.value, d.weight, item_stats(d) + extra, 1, d.description, false)


func present_part(part: Part, item: Item, footer: String, status := true, extra: Array[String] = []) -> void:
	var rows: Array[String] = []
	for modifier in part.modifiers:
		if modifier != null:
			rows.append(modifier.describe())
	if rows.is_empty() and status and not part.description.is_empty():
		rows.append(part.description)
	var quality := item.quality if item != null else Defs.Quality.NONE
	_bind(part.display_name, "配件", Defs.quality_name(quality), Defs.quality_color(quality),
		item.value if item != null else part.base_value, -1, rows + extra,
		2 if part.modifiers.size() > 1 else 1, footer, status)


func present_text(title: String, rows: Array[String]) -> void:
	_bind(title, "", "", MUTED, -1, -1, rows, 1, "", false)


func _bind(title: String, category: String, quality: String, color: Color, price: int,
		weight: float, rows: Array[String], columns: int, foot: String, status: bool) -> void:
	_name_text.text = title
	_name_width = ceilf(_name_text.get_theme_font("font").get_string_size(title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x)
	_kind.text = "│ %s │ %s" % [category, quality]
	_kind.visible = not category.is_empty()
	_stripe.color = color.darkened(0.25)
	_metrics.visible = price >= 0
	_price.text = str(price)
	_weight.get_parent().visible = weight >= 0
	_weight.text = "%.2f KG" % weight
	for child in _stats.get_children():
		_stats.remove_child(child)
		child.queue_free()
	_stats.columns = columns
	for entry in rows:
		var label := _label(13, MUTED)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text = entry
		_stats.add_child(label)
	_footer.text = foot
	_footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if status else HORIZONTAL_ALIGNMENT_LEFT
	_footer.vertical_alignment = VERTICAL_ALIGNMENT_CENTER if status else VERTICAL_ALIGNMENT_TOP


## anchor 和 bounds 都用宿主局部坐标；键盘预览以候选行、鼠标预览以光标为锚。
func place_near(anchor: Rect2, bounds: Rect2, follow_mouse: bool) -> void:
	var safe := bounds.grow(-6)
	custom_minimum_size.x = minf(clampf(bounds.size.x * 0.22, 300, 350), maxf(1, safe.size.x))
	var meta_width := _kind.get_combined_minimum_size().x + 5.0 if _kind.visible else 0.0
	_name_text.custom_minimum_size.x = minf(_name_width, maxf(1, custom_minimum_size.x - 34 - meta_width))
	var fit := get_combined_minimum_size()
	if size != fit:
		size = fit
	var pos := Vector2(anchor.end.x + 14, anchor.position.y + (17 if follow_mouse else 0))
	if pos.x + size.x > safe.end.x:
		pos.x = anchor.position.x - size.x - 12
	if pos.y + size.y > safe.end.y and follow_mouse:
		pos.y = anchor.position.y - size.y - 9
	position = pos.clamp(safe.position, (safe.end - size).max(safe.position)).round()
