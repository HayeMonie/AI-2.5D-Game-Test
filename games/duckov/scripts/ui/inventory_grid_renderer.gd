class_name InventoryGridRenderer
extends Control
## BUG.32｜背包 / 后备箱 / 仓库共用的可见格子后绘制层。
##
## 这个节点盖在格子 Button 之上、菜单 / 弹窗之下，mouse_filter=IGNORE，
## 所以按钮的拖拽、点击、tooltip 和格号映射保持不变。所有可见的底色、
## 细分隔线、M×N 整块外框、跨格图标和数量角标都从这里绘制，避免上一版
## 根 Control._draw() 被随后绘制的子 Button 盖住。

const IconLibX := preload("res://games/duckov/scripts/ui/icon_lib.gd")
const AmmoPresentationX := preload("res://games/duckov/scripts/ammo_presentation.gd")
const Wishlist := preload("res://games/duckov/scripts/item_wishlist.gd")

const EMPTY_BG := Color(0.085, 0.095, 0.11, 1.0)
const GRID_LINE := Color(0.20, 0.225, 0.25, 1.0)
const ITEM_BG := Color(0.13, 0.145, 0.16, 1.0)
const ITEM_BORDER := Color(0.43, 0.50, 0.58, 1.0)
const MERGED_BG := Color(0.16, 0.18, 0.20, 1.0)
const MERGED_BORDER := Color(0.70, 0.78, 0.86, 1.0)
const COUNT_COLOR := Color(0.93, 0.95, 0.96, 1.0)
const COUNT_BACK := Color(0.025, 0.03, 0.035, 0.88)
const GRID_GAP := 1.0
const CONTIGUOUS_GRID_LINE := Color("#505550")
const BORDER := 1.0
const ICON_INSET := 3.0
const COUNT_MARGIN := 3.0
const COUNT_FONT_MIN := 8
const COUNT_FONT_MAX := 11

# 后备箱专用：每格左上角打 B01 / T01 / A01，状态条的 "B07 → A01" 才有落点。
# 默认空前缀，背包 / 仓库 / 装备等共用方完全不受影响。
const INDEX_COLOR := Color(0.66, 0.72, 0.78, 0.92)
const INDEX_BACK := Color(0.02, 0.025, 0.03, 0.78)
const INDEX_FONT_SIZE := 10

class Group extends RefCounted:
	var id: String = ""
	var grid: GridContainer = null
	var buttons: Array = []
	var inventory: Inventory = null
	var cols: int = 1
	var slots: Array[Dictionary] = []
	var index_prefix: String = ""
	## 装备卡这种非 GridContainer 的散列按钮：只画右侧物品块，不铺整卡底色。
	var cards := false
	var clip: ScrollContainer = null
	var frame: Control = null
	var painter: Control = null
	var selected := -1


var _groups: Array[Group] = []
var _drag_texture: Texture2D = null
var _drag_rect := Rect2()
var _drag_label := ""
var _drag_rotated := false
var _panel_skin := false
var _shared_edges := false
var _shared_edge_ink := Color("#747875")
var _shared_inner_edge_ink: Color
var _panel_empty: Texture2D = null
var _panel_qualities: Array[Texture2D] = []
var _panel_accent := Color.WHITE
var _drag_painter: Control = null


static func attach(host: Control) -> InventoryGridRenderer:
	if host == null:
		return null
	for child in host.get_children():
		if child is InventoryGridRenderer:
			return child as InventoryGridRenderer
	var layer := InventoryGridRenderer.new()
	layer.name = "InventoryGridRenderer"
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 保持与菜单 / 信息层同一 z，靠子节点顺序决定：格子 Button → 本层 → 弹窗。
	layer.z_index = 0
	host.add_child(layer)
	return layer


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	set_process(true)


func _process(_delta: float) -> void:
	# 网格会随窗口、滚动容器和刷新重建改变矩形；每帧重画保证旋转 / 拖拽 /
	# 移入移出后都跟实际按钮对齐。绘制都是当前状态的直接投影，没有缓存签名。
	for g in _groups:
		if g.frame == null:
			continue
		g.frame.visible = is_instance_valid(g.grid) and g.grid.is_visible_in_tree()
		if not g.frame.visible or not is_instance_valid(g.clip):
			continue
		var bounds := _local_rect(g.clip)
		var scroll_bar := g.clip.get_v_scroll_bar()
		if scroll_bar.visible:
			bounds.size.x = maxf(0.0, bounds.size.x - scroll_bar.size.x)
		g.frame.position = bounds.position
		g.frame.size = bounds.size
		g.painter.queue_redraw()
	if _drag_painter != null:
		_drag_painter.queue_redraw()
	queue_redraw()


## 紧贴的网格只取贴图内部颜色，相邻格使用同一条边线。
func apply_panel_skin(empty_tex: Texture2D, quality_textures: Array[Texture2D],
		accent: Color, shared_edges := false, edge_ink := Color("#747875"),
		inner_darkening := 0.0) -> void:
	_panel_skin = true
	_shared_edges = shared_edges
	_shared_edge_ink = edge_ink
	_shared_inner_edge_ink = edge_ink.darkened(inner_darkening)
	_panel_empty = _without_frame(empty_tex) if shared_edges else empty_tex
	_panel_qualities.clear()
	for tex in quality_textures:
		_panel_qualities.append(_without_frame(tex) if shared_edges else tex)
	_panel_accent = accent
	_drag_painter = Control.new()
	_drag_painter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_drag_painter)
	_drag_painter.draw.connect(func() -> void:
		_draw_drag_ghost(DuckovSkin.THEME.default_font, _drag_painter))


static func _without_frame(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var fill := AtlasTexture.new()
	fill.atlas = tex
	fill.region = Rect2(Vector2.ZERO, tex.get_size()).grow(-2)
	fill.filter_clip = true
	return fill


# 后绘层自身不在 ScrollContainer 树下，需要显式跟随滚动窗口裁掉跨越边缘的内容。
func clip_group(id: String, scroll: ScrollContainer) -> void:
	var g := group_by_id(id)
	if g == null or scroll == null:
		return
	g.clip = scroll
	g.frame = Control.new()
	g.frame.clip_contents = true
	g.frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.painter = Control.new()
	g.painter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.frame.add_child(g.painter)
	add_child(g.frame)
	g.frame.hide()
	g.painter.draw.connect(func() -> void:
		_draw_group(g, DuckovSkin.THEME.default_font, g.painter))
	if _drag_painter != null:
		move_child(_drag_painter, get_child_count() - 1)


func select_cell(id: String, index: int) -> void:
	var g := group_by_id(id)
	if g != null:
		g.selected = index


func clear_groups() -> void:
	for g in _groups:
		if g.frame != null:
			remove_child(g.frame)
			g.frame.queue_free()
	_groups.clear()
	queue_redraw()


## Inventory 网格：buttons 与 inv.cells 一一对应，覆盖格由 anchor_of() 识别。
func bind_inventory(id: String, grid: GridContainer, buttons: Array,
		inv: Inventory) -> void:
	var group := _new_group(id, grid, buttons)
	if group == null:
		return
	group.inventory = inv
	if inv != null:
		group.cols = maxi(inv.columns, 1)
	if not _panel_skin:
		_apply_grid_gap(grid)


## 后勤物资槽 / 搜刮格这类没有 Inventory 的网格：每项提供自己的图标和角标。
## slot = {"icon": Texture2D, "count": String, "label": String, "footprint": Vector2i}
func bind_slots(id: String, grid: GridContainer, buttons: Array,
		slots: Array[Dictionary], cols: int) -> void:
	var group := _new_group(id, grid, buttons)
	if group == null:
		return
	group.cols = maxi(cols, 1)
	group.slots = slots.duplicate(true)
	if not _panel_skin:
		_apply_grid_gap(grid)


## BUG.39｜装备卡与普通物品格共用同一套物品块绘制（底色 / 边框 / 图标 /
## 数量），但装备卡是散落在左右两列和武器行里的 Button，没有 GridContainer。
## `states` 与 `buttons` 一一对应，元素可为空字典（空槽不画）。
func bind_gear_cards(id: String, buttons: Array, states: Array[Dictionary]) -> void:
	if id == "" or buttons.is_empty():
		return
	var group := Group.new()
	group.id = id
	group.buttons = buttons.duplicate()
	group.slots = states.duplicate(true)
	group.cards = true
	group.cols = 1
	_groups.append(group)
	queue_redraw()


## 只给指定分组开启格号角标；其它分组保持原样。
func set_index_prefix(id: String, prefix: String) -> void:
	var g := group_by_id(id)
	if g != null:
		g.index_prefix = prefix
		queue_redraw()


func group_count() -> int:
	return _groups.size()


func group_ids() -> Array[String]:
	var out: Array[String] = []
	for g in _groups:
		out.append(g.id)
	return out


func group_by_id(id: String) -> Group:
	for g in _groups:
		if g.id == id:
			return g
	return null


## 拖动中的大图同样必须由后绘制层画：根 Control.draw 会被这一层盖住。
func set_drag_ghost(tex: Texture2D, rect: Rect2, label := "", rotated := false) -> void:
	_drag_texture = tex
	_drag_rect = rect
	_drag_label = label
	_drag_rotated = rotated
	queue_redraw()


func clear_drag_ghost() -> void:
	set_drag_ghost(null, Rect2(), "")


func _new_group(id: String, grid: GridContainer, buttons: Array) -> Group:
	if id == "" or grid == null or buttons == null:
		return null
	var g := Group.new()
	g.id = id
	g.grid = grid
	g.buttons = buttons.duplicate()
	if _shared_edges:
		_apply_grid_gap(grid, 0)
	_groups.append(g)
	queue_redraw()
	return g


static func configure_grid(grid: GridContainer, gap := int(GRID_GAP)) -> void:
	DuckovSkin.configure_inventory_grid(grid)
	_apply_grid_gap(grid, gap)


static func _apply_grid_gap(grid: GridContainer, gap := int(GRID_GAP)) -> void:
	if grid == null:
		return
	grid.add_theme_constant_override("h_separation", gap)
	grid.add_theme_constant_override("v_separation", gap)


## 测试与绘制共用的几何入口：矩形相对本绘制层，已包含 GridContainer 间距。
static func footprint_rect(group: Group, anchor: int, fp: Vector2i,
		host: Control) -> Rect2:
	if group == null or host == null or group.buttons.is_empty():
		return Rect2()
	var cols := maxi(group.cols, 1)
	var x := anchor % cols
	var y := int(anchor / cols)
	var last := (y + fp.y - 1) * cols + x + fp.x - 1
	if fp.x <= 0 or fp.y <= 0 or x + fp.x > cols or last >= group.buttons.size():
		return Rect2()
	var b0 := group.buttons[anchor] as Button
	var b1 := group.buttons[last] as Button
	if b0 == null or b1 == null:
		return Rect2()
	var inv := host.get_global_transform().affine_inverse()
	var p0 := inv * b0.get_global_rect().position
	var p1 := inv * (b1.get_global_rect().position + b1.get_global_rect().size)
	return Rect2(p0, p1 - p0).abs()


static func icon_rect(rect: Rect2, tex_size: Vector2, has_count: bool,
		rotated := false) -> Rect2:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return Rect2()
	var inset := ICON_INSET + BORDER
	var bottom := inset + (11.0 if has_count else 0.0)
	var safe := Rect2(rect.position + Vector2(inset, inset),
		Vector2(maxf(rect.size.x - 2.0 * inset, 2.0),
			maxf(rect.size.y - inset - bottom, 2.0)))
	var source := tex_size
	if rotated:
		source = Vector2(tex_size.y, tex_size.x)
	if source.x <= 0.0 or source.y <= 0.0:
		return safe
	var scale := minf(safe.size.x / source.x, safe.size.y / source.y)
	var size := source * scale
	return Rect2(safe.position + (safe.size - size) * 0.5, size)


static func count_rect(rect: Rect2, text: String, font_size: int,
		font: Font) -> Rect2:
	if text == "" or font == null:
		return Rect2()
	var measured := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var size := Vector2(measured.x + 4.0, maxf(measured.y, float(font_size)) + 2.0)
	size.x = minf(size.x, maxf(rect.size.x - 2.0 * (COUNT_MARGIN + BORDER), 6.0))
	return Rect2(rect.end - size - Vector2(COUNT_MARGIN + BORDER,
		COUNT_MARGIN + BORDER), size)


static func count_font_size(cell_px: float, text: String, font: Font) -> int:
	if text == "":
		return COUNT_FONT_MIN
	var size := int(clampf(cell_px * 0.25, float(COUNT_FONT_MIN), float(COUNT_FONT_MAX)))
	if font != null:
		while size > COUNT_FONT_MIN and font.get_string_size(text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > maxf(cell_px * 0.55, 8.0):
			size -= 1
	return size


func _draw() -> void:
	if not visible:
		return
	var font: Font = DuckovSkin.THEME.default_font
	for g in _groups:
		if g != null and g.frame == null:
			_draw_group(g, font, self)
	if _drag_painter == null:
		_draw_drag_ghost(font, self)


func _draw_group(g: Group, font: Font, canvas: Control) -> void:
	if g.cards:
		_draw_gear_cards(g, font)
		return
	if g.grid == null or not is_instance_valid(g.grid):
		return
	if not _panel_skin:
		_apply_grid_gap(g.grid)
	for item in g.buttons:
		var b := item as Button
		if b == null or not is_instance_valid(b):
			continue
		var rect := _local_rect(b, canvas)
		if not rect.has_area():
			continue
		if _panel_skin and _panel_empty != null:
			canvas.draw_texture_rect(_panel_empty, rect, false)
		else:
			canvas.draw_rect(rect, EMPTY_BG)
			if not _shared_edges:
				_draw_grid_line(rect, canvas)
	if g.inventory != null:
		_draw_inventory_group(g, font, canvas)
	else:
		_draw_slot_group(g, font, canvas)
	if _shared_edges:
		var owners := _grid_owners(g)
		_draw_shared_edges(g, owners, canvas)
		_draw_cell_focus(g, owners, canvas)
	if _panel_skin and g.selected >= 0 and g.selected < g.buttons.size():
		var b := g.buttons[g.selected] as Button
		if b != null and is_instance_valid(b):
			var fp := g.inventory.footprint_size(g.selected) if g.inventory != null else Vector2i.ONE
			var rect := footprint_rect(g, g.selected, fp, canvas)
			if rect.has_area():
				canvas.draw_rect(rect.grow(-1.0), _panel_accent, false, 1.5)
	_draw_index_labels(g, font, canvas)


func _draw_grid_line(rect: Rect2, canvas: Control) -> void:
	canvas.draw_line(rect.position + Vector2(rect.size.x - 0.5, 0.0),
		rect.position + Vector2(rect.size.x - 0.5, rect.size.y), GRID_LINE, 1.0)
	canvas.draw_line(rect.position + Vector2(0.0, rect.size.y - 0.5),
		rect.position + Vector2(rect.size.x, rect.size.y - 0.5), GRID_LINE, 1.0)


## 空格没有归属；占格矩形的相邻格共享同一物品锚点。
func _grid_owners(g: Group) -> PackedInt32Array:
	var owners := PackedInt32Array()
	owners.resize(g.buttons.size())
	owners.fill(-1)
	if g.inventory != null:
		for i in owners.size():
			owners[i] = g.inventory.anchor_of(i)
	else:
		for i in mini(g.slots.size(), owners.size()):
			if g.slots[i].is_empty():
				continue
			var fp := _slot_footprint(g, i)
			if fp.x <= 0 or fp.y <= 0 or i % g.cols + fp.x > g.cols \
					or i + (fp.y - 1) * g.cols + fp.x - 1 >= owners.size():
				continue
			for y in fp.y:
				for x in fp.x:
					owners[i + y * g.cols + x] = i
	return owners


func _slot_footprint(g: Group, anchor: int) -> Vector2i:
	return g.slots[anchor].get("footprint", Vector2i.ONE)


func _draw_shared_edges(g: Group, owners: PackedInt32Array, canvas: Control) -> void:
	# Canvas Items 的分数缩放下，一逻辑像素会交替占一或两屏幕像素。
	var to_pixels := canvas.get_viewport_transform() * canvas.get_global_transform()
	var to_local := to_pixels.affine_inverse()
	var pixel := to_local.basis_xform(Vector2.ONE).abs()
	for i in g.buttons.size():
		var b := g.buttons[i] as Button
		if not is_instance_valid(b):
			continue
		var rect := _local_rect(b, canvas)
		if not rect.has_area():
			continue
		var col := i % g.cols
		var p := to_local * (to_pixels * rect.position).round()
		var q := to_local * (to_pixels * rect.end).round()
		var empty := owners[i] < 0
		if col == 0 or empty or owners[i] != owners[i - 1]:
			canvas.draw_rect(Rect2(p, Vector2(pixel.x, q.y - p.y)),
				_shared_edge_ink if col == 0 else _shared_inner_edge_ink)
		if i < g.cols or empty or owners[i] != owners[i - g.cols]:
			var x := p.x + (pixel.x if col == 0 and i >= g.cols else 0.0)
			canvas.draw_rect(Rect2(x, p.y, q.x - x, pixel.y),
				_shared_edge_ink if i < g.cols else _shared_inner_edge_ink)
		if col == g.cols - 1 or i == g.buttons.size() - 1:
			canvas.draw_rect(Rect2(q.x - pixel.x, p.y, pixel.x, q.y - p.y), _shared_edge_ink)
		if i + g.cols >= g.buttons.size():
			canvas.draw_rect(Rect2(p.x, q.y - pixel.y, q.x - p.x, pixel.y), _shared_edge_ink)


func _draw_cell_focus(g: Group, owners: PackedInt32Array, canvas: Control) -> void:
	for i in g.buttons.size():
		var b := g.buttons[i] as Button
		if not is_instance_valid(b) or b.disabled or not (b.is_hovered() or b.has_focus()):
			continue
		var anchor := owners[i]
		if anchor < 0 or anchor == g.selected:
			continue
		var fp := g.inventory.footprint_size(anchor) if g.inventory != null else _slot_footprint(g, anchor)
		var rect := footprint_rect(g, anchor, fp, canvas)
		if rect.has_area():
			canvas.draw_rect(rect.grow(-1), Color("#aade8d"), false, 1.5)


func _draw_index_labels(g: Group, font: Font, canvas: Control) -> void:
	if g.index_prefix == "" or font == null:
		return
	for i in g.buttons.size():
		var b := g.buttons[i] as Button
		if b == null or not is_instance_valid(b):
			continue
		if _shared_edges and g.inventory != null:
			var anchor := g.inventory.anchor_of(i)
			if anchor >= 0 and anchor != i:
				continue
		var r := _local_rect(b, canvas)
		if r.size.x < 26.0 or r.size.y < 16.0:
			continue
		var text := "%s%02d" % [g.index_prefix, i + 1]
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			INDEX_FONT_SIZE).x + 4.0
		var box := Rect2(r.position + Vector2(1.0, 1.0),
			Vector2(minf(w, r.size.x - 2.0), 12.0))
		canvas.draw_rect(box, INDEX_BACK)
		canvas.draw_string(font, box.position + Vector2(2.0, 10.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, INDEX_FONT_SIZE, INDEX_COLOR)


func _draw_inventory_group(g: Group, font: Font, canvas: Control) -> void:
	var inv := g.inventory
	if inv == null or g.buttons.size() != inv.cells.size():
		return
	var drawn: Array[int] = []
	for i in inv.cells.size():
		var stack := inv.get_stack(i)
		if stack == null or stack.is_empty() or stack.data == null:
			continue
		var fp := inv.footprint_size(i)
		var rect := footprint_rect(g, i, fp, canvas)
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			continue
		# 旋转后 Inventory 仍保留占位覆盖格；这些格不能再画一次原尺寸整块，
		# 否则会盖掉已经画好的 1×3 转置图标。
		var skip := false
		for owner in drawn:
			var owner_fp := inv.footprint_size(owner)
			if _covers(owner, owner_fp, i, g.cols):
				skip = true
				break
		if skip:
			continue
		drawn.append(i)
		var merged := fp.x > 1 or fp.y > 1
		var count := "" if stack.count <= 1 else "%d" % stack.count
		if inv.is_locked(i):
			count = "%s L" % count if count != "" else "L"
		if _panel_skin and Wishlist.is_marked_data(stack.data):
			count = "%s ★" % count if count != "" else "★"
		_draw_item(rect, _item_texture(stack.data), count, font, merged,
			inv.is_rotated(i), stack.data.icon_text if _panel_skin else "",
			stack.data.quality, canvas)


func _covers(anchor: int, fp: Vector2i, index: int, cols: int) -> bool:
	var p := Vector2i(anchor % cols, int(anchor / cols))
	var q := Vector2i(index % cols, int(index / cols))
	return q.x >= p.x and q.x < p.x + fp.x and q.y >= p.y and q.y < p.y + fp.y


func _draw_slot_group(g: Group, font: Font, canvas: Control) -> void:
	for i in mini(g.buttons.size(), g.slots.size()):
		var slot := g.slots[i]
		if slot.is_empty():
			continue
		var fp := _slot_footprint(g, i)
		var rect := footprint_rect(g, i, fp, canvas)
		if not rect.has_area():
			continue
		if _panel_skin and bool(slot.get("pending", false)):
			_draw_pending(rect, canvas)
			continue
		var merged := fp.x > 1 or fp.y > 1
		_draw_item(rect, slot.get("icon", null) as Texture2D,
			str(slot.get("count", "")), font, merged, bool(slot.get("rotated", false)),
			str(slot.get("label", "")), int(slot.get("quality", 0)), canvas)


func _draw_pending(rect: Rect2, canvas: Control) -> void:
	var center := rect.get_center()
	var radius := minf(rect.size.x, rect.size.y) * 0.23
	var tick := int(Time.get_ticks_msec() / 95.0) % 12
	for i in 12:
		var dir := Vector2.from_angle(TAU * i / 12.0)
		var opacity := 0.14 + float(posmod(i - tick, 12)) * 0.054
		canvas.draw_line(center + dir * radius * 0.56, center + dir * radius,
			Color(0.83, 0.88, 0.82, opacity), maxf(1.0, radius * 0.14), true)


## 装备卡右侧的物品块。和格子里的 1×1 物品走同一个 `_draw_item()`，
## 这样图标取用、数量字号、空图兜底和背包格完全一致；卡片文字仍由 Button
## 自己画，绘制层只补物品块，不遮住槽位名和装备名。
func _draw_gear_cards(g: Group, font: Font) -> void:
	for i in g.buttons.size():
		if i >= g.slots.size():
			break
		var slot := g.slots[i]
		if slot.is_empty():
			continue
		var b := g.buttons[i] as Button
		if b == null or not is_instance_valid(b):
			continue
		var r := _local_rect(b)
		if r.size.x < 24.0 or r.size.y < 20.0:
			continue
		if _panel_skin:
			var area := Rect2(r.position + Vector2(r.size.x * 0.15, r.size.y * 0.34),
				Vector2(r.size.x * 0.70, r.size.y * 0.46))
			_draw_icon(area, slot.get("icon") as Texture2D, str(slot.get("label", "")), font, false, self)
			continue
		var side := minf(30.0, minf(r.size.y - 10.0, r.size.x * 0.34))
		if side < 8.0:
			continue
		var chip := Rect2(
			Vector2(r.end.x - side - 6.0,
				r.position.y + (r.size.y - side) * 0.5),
			Vector2(side, side))
		_draw_item(chip, slot.get("icon", null) as Texture2D,
			str(slot.get("count", "")), font, false, false,
			str(slot.get("label", "")))


func _draw_item(rect: Rect2, tex: Texture2D, count: String, font: Font,
		merged: bool, rotated: bool, fallback := "", quality := 0, canvas: Control = null) -> void:
	var target := self if canvas == null else canvas
	var plate: Texture2D = null
	if _panel_skin and quality >= 0 and quality < _panel_qualities.size():
		plate = _panel_qualities[quality]
	if plate != null:
		target.draw_texture_rect(plate, rect, false)
	else:
		var bg := MERGED_BG if merged else ITEM_BG
		var border := MERGED_BORDER if merged else ITEM_BORDER
		target.draw_rect(rect, bg)
		if not _shared_edges:
			target.draw_rect(rect, border, false, BORDER * (1.25 if merged else 1.0))
	var tex_size := tex.get_size() if tex != null else Vector2(16.0, 16.0)
	var icon := icon_rect(rect, tex_size, count != "", rotated)
	_draw_icon(icon, tex, fallback, font, rotated, target)
	if count != "" and font != null:
		var cell_px := minf(rect.size.x, rect.size.y)
		var font_px := count_font_size(cell_px, count, font)
		var cr := count_rect(rect, count, font_px, font)
		if cr.has_area():
			var baseline := cr.position + Vector2(2.0, cr.size.y - 2.0)
			if _panel_skin:
				target.draw_string_outline(font, baseline, count, HORIZONTAL_ALIGNMENT_LEFT,
					-1, font_px, 2, COUNT_BACK)
			else:
				target.draw_rect(cr.grow(1.0), COUNT_BACK)
			target.draw_string(font, baseline, count, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, COUNT_COLOR)


func _draw_icon(area: Rect2, tex: Texture2D, fallback: String, font: Font,
		rotated: bool, target: Control) -> void:
	if tex != null:
		var source := tex.get_size()
		var presented := Vector2(source.y, source.x) if rotated else source
		var extent := presented * minf(area.size.x / presented.x, area.size.y / presented.y)
		if rotated:
			var source_rotated := Vector2(extent.y, extent.x)
			target.draw_set_transform(area.get_center(), PI * 0.5, Vector2.ONE)
			target.draw_texture_rect(tex, Rect2(-source_rotated * 0.5, source_rotated), false)
			target.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			target.draw_texture_rect(tex, Rect2(area.get_center() - extent * 0.5, extent), false)
	elif fallback != "" and font != null:
		var text := fallback.substr(0, mini(2, fallback.length()))
		target.draw_string(font, area.position + Vector2(0.0, area.size.y * 0.5 + 4.0), text,
			HORIZONTAL_ALIGNMENT_CENTER, area.size.x, 11, COUNT_COLOR)


func _draw_drag_ghost(font: Font, target: Control) -> void:
	if not _drag_rect.has_area():
		return
	target.draw_rect(_drag_rect, Color(0.055, 0.06, 0.07, 0.93))
	if _panel_skin:
		_draw_icon(_drag_rect.grow(-4.0), _drag_texture, _drag_label, font, _drag_rotated, target)
	elif _drag_texture != null:
		target.draw_texture_rect(_drag_texture, _drag_rect.grow(-6.0), false)
	elif _drag_label != "" and font != null:
		target.draw_string(font, _drag_rect.position + Vector2(8.0, 20.0),
			_drag_label.substr(0, mini(2, _drag_label.length())),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 18, COUNT_COLOR)
	target.draw_rect(_drag_rect, _panel_accent if _panel_skin else MERGED_BORDER, false, 2.0)


func _item_texture(data: ItemData) -> Texture2D:
	if data == null:
		return null
	if AmmoPresentationX.is_ammo(data):
		return AmmoPresentationX.icon(data)
	return IconLibX.for_item(data.id, data.category)


func _local_rect(control: Control, canvas: Control = null) -> Rect2:
	var target := self if canvas == null else canvas
	var inv := target.get_global_transform().affine_inverse()
	var g := control.get_global_rect()
	return Rect2(inv * g.position, inv * g.end - inv * g.position).abs()
