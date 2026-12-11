extends Node
## BUG.32｜三面板共享紧凑网格 + M×N 合并显示的 headless 几何回归。
## 用法：godot --headless --path . res://games/duckov/tools/bug32_grid_renderer_test.tscn

const RENDERER := preload("res://games/duckov/scripts/ui/inventory_grid_renderer.gd")
const INVENTORY_UI := "res://games/duckov/scripts/inventory_ui.gd"
const VEHICLE_UI := "res://games/duckov/scripts/vehicle/vehicle_ui.gd"
const LOGI_UI := "res://games/duckov/scripts/logistics/v2/logi_v2_panel.gd"
const CELL := 40.0
const COLS := 8

var _ok := 0
var _bad := 0
var _host: Control = null
var _renderer: InventoryGridRenderer = null
var _grid: GridContainer = null
var _buttons: Array = []


func _ready() -> void:
	await _test_geometry()
	_test_rotation_and_count()
	await _test_panel_wiring()
	print("[bug32] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name_: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[bug32] PASS %s %s" % [name_, detail])
	else:
		_bad += 1
		print("[bug32] FAIL %s %s" % [name_, detail])


func _near(a: float, b: float, tol := 0.51) -> bool:
	return absf(a - b) <= tol


func _data(id: String, w: int, h: int) -> ItemData:
	var d := ItemData.new()
	d.id = id
	d.display_name = id
	d.grid_w = w
	d.grid_h = h
	d.max_stack = 500
	return d


func _inventory() -> Inventory:
	var inv := Inventory.new(48, COLS)
	inv.place_at(0, ItemStack.new(_data("small_1x1", 1, 1), 1))
	inv.place_at(1, ItemStack.new(_data("rifle_3x1", 3, 1), 1))
	inv.place_at(8, ItemStack.new(_data("armor_2x2", 2, 2), 1))
	inv.place_at(11, ItemStack.new(_data("bag_2x3", 2, 3), 1))
	inv.place_at(7, ItemStack.new(_data("ammo_120", 1, 1), 120))
	inv.place_at(4, ItemStack.new(_data("rotated_3x1", 3, 1), 1))
	inv.set_rotated(4, true)
	return inv


func _fixture(inv: Inventory) -> void:
	_host = Control.new()
	_host.name = "Bug32Host"
	_host.size = Vector2(420.0, 300.0)
	add_child(_host)
	_grid = GridContainer.new()
	_grid.name = "Bug32Grid"
	_grid.columns = COLS
	_grid.position = Vector2(10.0, 12.0)
	RENDERER.configure_grid(_grid)
	_host.add_child(_grid)
	_buttons.clear()
	for i in inv.cells.size():
		var b := Button.new()
		b.name = "Cell%d" % i
		b.custom_minimum_size = Vector2(CELL, CELL)
		_grid.add_child(b)
		_buttons.append(b)
	_renderer = RENDERER.attach(_host)
	_renderer.bind_inventory("probe", _grid, _buttons, inv)


func _test_geometry() -> void:
	var inv := _inventory()
	_fixture(inv)
	_ck("共享格距 1 px", RENDERER.GRID_GAP <= 1.0
		and _grid.get_theme_constant("h_separation") == int(RENDERER.GRID_GAP)
		and _grid.get_theme_constant("v_separation") == int(RENDERER.GRID_GAP),
		"gap=%.1f h=%d v=%d" % [RENDERER.GRID_GAP,
			_grid.get_theme_constant("h_separation"),
			_grid.get_theme_constant("v_separation")])
	_ck("DuckovSkin 与新渲染器同一格距常量",
		_near(DuckovSkin.INVENTORY_GRID_GAP, RENDERER.GRID_GAP),
		"skin=%.1f renderer=%.1f" % [DuckovSkin.INVENTORY_GRID_GAP,
			RENDERER.GRID_GAP])
	_ck("边框和圆角收敛为细线 / 无圆角",
		RENDERER.BORDER <= 1.0 and DuckovSkin.INVENTORY_CELL_CORNER == 0.0,
		"border=%.1f corner=%.1f" % [RENDERER.BORDER,
			DuckovSkin.INVENTORY_CELL_CORNER])
	_ck("格底与物品底色是统一常量，不按类别生成新底",
		RENDERER.EMPTY_BG == RENDERER.EMPTY_BG
		and RENDERER.ITEM_BG != RENDERER.EMPTY_BG
		and RENDERER.MERGED_BG != RENDERER.ITEM_BG,
		"empty=%s item=%s merged=%s" % [str(RENDERER.EMPTY_BG),
			str(RENDERER.ITEM_BG), str(RENDERER.MERGED_BG)])

	await get_tree().process_frame
	await get_tree().process_frame
	var g := _renderer.group_by_id("probe")
	_ck("绑定了唯一共享渲染组", _renderer.group_count() == 1 and g != null,
		"groups=%d" % _renderer.group_count())
	var gap := RENDERER.GRID_GAP
	var cases := [
		{"at": 0, "fp": Vector2i(1, 1), "name": "1×1"},
		{"at": 1, "fp": Vector2i(3, 1), "name": "1×3 横步枪"},
		{"at": 8, "fp": Vector2i(2, 2), "name": "2×2"},
		{"at": 11, "fp": Vector2i(2, 3), "name": "2×3"},
		{"at": 4, "fp": Vector2i(1, 3), "name": "旋转后 3×1→1×3"},
	]
	for c in cases:
		var at := int(c["at"])
		var fp := c["fp"] as Vector2i
		var actual := inv.footprint_size(at)
		var rect := RENDERER.footprint_rect(g, at, fp, _renderer)
		_ck("%s 模型尺寸与整块矩形一致" % str(c["name"]),
			actual == fp and rect.size.x > 0.0 and rect.size.y > 0.0
			and _near(rect.size.x, CELL * fp.x + gap * (fp.x - 1))
			and _near(rect.size.y, CELL * fp.y + gap * (fp.y - 1)),
			"footprint=%s rect=%s" % [str(actual), str(rect)])
		_ck("%s 图标按整块等比缩放且不裁切" % str(c["name"]),
			_icon_inside(rect, Vector2(96.0, 48.0), at == 7 or inv.get_stack(at).count > 1,
				inv.is_rotated(at)), "rect=%s" % str(rect))
	_ck("1×3 整块不是只占首格",
		RENDERER.footprint_rect(g, 1, Vector2i(3, 1), _renderer).size.x
		>= CELL * 3.0 - 0.51, "")
	_ck("2×3 整块跨三行且覆盖最后一格",
		_near(RENDERER.footprint_rect(g, 11, Vector2i(2, 3), _renderer).size.y,
			CELL * 3.0 + gap * 2.0), "")
	_host.queue_free()


func _icon_inside(rect: Rect2, tex_size: Vector2, has_count: bool,
		rotated: bool) -> bool:
	var ir := RENDERER.icon_rect(rect, tex_size, has_count, rotated)
	if ir.size.x <= 0.0 or ir.size.y <= 0.0:
		return false
	if ir.position.x < rect.position.x or ir.position.y < rect.position.y \
			or ir.end.x > rect.end.x or ir.end.y > rect.end.y:
		return false
	var ratio := ir.size.x / ir.size.y
	var source_ratio := tex_size.y / tex_size.x if rotated else tex_size.x / tex_size.y
	if not _near(ratio, source_ratio, 0.02):
		return false
	if has_count:
		var font: Font = DuckovSkin.THEME.default_font
		var size := RENDERER.count_font_size(minf(rect.size.x, rect.size.y),
			"120", font)
		var cr := RENDERER.count_rect(rect, "120", size, font)
		return cr.position.x >= rect.position.x and cr.position.y >= rect.position.y \
			and cr.end.x <= rect.end.x - RENDERER.COUNT_MARGIN \
			and cr.end.y <= rect.end.y - RENDERER.COUNT_MARGIN \
			and cr.position.y >= ir.end.y - 0.51
	return true


func _test_rotation_and_count() -> void:
	var inv := _inventory()
	_ck("Inventory 旋转后返回转置占位", inv.is_rotated(4)
		and inv.footprint_size(4) == Vector2i(1, 3),
		"footprint=%s" % str(inv.footprint_size(4)))
	var rect := Rect2(Vector2.ZERO, Vector2(CELL, CELL * 3.0 + 2.0))
	var icon := RENDERER.icon_rect(rect, Vector2(96.0, 48.0), false, true)
	_ck("旋转图标按转置宽高比铺整块",
		icon.size.x <= rect.size.x and icon.size.y <= rect.size.y
		and _near(icon.size.x / icon.size.y, 0.5, 0.02),
		"icon=%s" % str(icon))
	var font: Font = DuckovSkin.THEME.default_font
	var size := RENDERER.count_font_size(CELL, "500", font)
	_ck("数量字号收敛为 8–11 px", size >= RENDERER.COUNT_FONT_MIN
		and size <= RENDERER.COUNT_FONT_MAX, "font=%d" % size)
	var cr := RENDERER.count_rect(rect, "500", size, font)
	_ck("数量贴右下角且不压边框", cr.position.x > rect.position.x
		and cr.position.y > rect.position.y + CELL
		and cr.end.x <= rect.end.x - RENDERER.COUNT_MARGIN
		and cr.end.y <= rect.end.y - RENDERER.COUNT_MARGIN,
		"count=%s" % str(cr))


func _test_panel_wiring() -> void:
	for entry in [[INVENTORY_UI, "InventoryPanel"],
			[VEHICLE_UI, "VehicleUI"], [LOGI_UI, "LogiV2Panel"]]:
		var path := str(entry[0])
		var name_ := str(entry[1])
		var text := FileAccess.get_file_as_string(path)
		_ck("%s 接入共享后绘制层" % name_,
			text.contains("inventory_grid_renderer.gd")
			and (text.contains("GridRenderer.bind_inventory")
				or text.contains("GridRenderer.bind_slots")
				or text.contains("_grid_renderer.bind_inventory")
				or text.contains("_grid_renderer.bind_slots")
				or text.contains("_trunk_grid_renderer.bind_inventory")),
			path)
	var skin := FileAccess.get_file_as_string("res://games/duckov/scripts/ui/duckov_skin.gd")
	_ck("旧根 Control.draw 回调已从皮肤入口移除",
		not skin.contains("control.draw.connect"), "")
	await get_tree().process_frame
