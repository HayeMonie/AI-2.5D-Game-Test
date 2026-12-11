extends Node
## BUG-111/112/113 + BUG-114/115/116 的 headless 回归。
## 用法: godot --headless --path . res://games/duckov/tools/bug87_120_grid_defense_test.tscn

const CELL_PX := 40.0
const COLS := 6
const CELLS := 18

const PANEL_RENDERER := preload("res://games/duckov/scripts/inventory_panel.gd")
const GRID_RENDERER := preload("res://games/duckov/scripts/ui/inventory_grid_renderer.gd")
const DEFENSE_SCRIPT := "res://games/duckov/scripts/ai/rust/rust_defense.gd"
const DEFENSE_SCENE := "res://games/duckov/scenes/rust_defense.tscn"
const RUST_TUNING := "res://games/duckov/data/tuning/rust.tres"
const RUST_FIELD := "res://games/duckov/scripts/ai/rust/rust_field.gd"
const DESIGN_DOC := "res://docs/01_策划设计/Warducks_逃离鸭科夫1比1还原_差距清单与分工方案_v1.md"

var _ok := 0
var _bad := 0


func _ready() -> void:
	var root := Control.new()
	root.name = "CellCanvas"
	root.size = Vector2(400.0, 200.0)
	add_child(root)
	var buttons := _buttons(root)

	await _test_grid_gap(root)
	var inv := _inventory()
	await _test_multi_cell(inv, root, buttons)
	_test_count_and_icon(inv, buttons)
	_test_renderer_entry(inv, root, buttons)
	await _test_defense()
	root.queue_free()
	print("[bug87_120] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[bug87_120] PASS %s %s" % [name, detail])
	else:
		_bad += 1
		print("[bug87_120] FAIL %s %s" % [name, detail])


func _near(a: float, b: float, tol := 0.51) -> bool:
	return absf(a - b) <= tol


func _buttons(root: Control) -> Array:
	var out: Array = []
	for i in CELLS:
		var b := Button.new()
		b.name = "Cell%d" % i
		b.custom_minimum_size = Vector2(CELL_PX, CELL_PX)
		b.size = Vector2(CELL_PX, CELL_PX)
		b.position = Vector2(float(i % COLS) * (CELL_PX + DuckovSkin.INVENTORY_GRID_GAP),
			float(int(i / COLS)) * (CELL_PX + DuckovSkin.INVENTORY_GRID_GAP))
		var icon := TextureRect.new()
		icon.name = "Icon"
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(icon)
		root.add_child(b)
		out.append(b)
	return out


func _data(id: String, w: int, h: int) -> ItemData:
	var d := ItemData.new()
	d.id = id
	d.display_name = id
	d.grid_w = w
	d.grid_h = h
	d.max_stack = 500
	return d


func _inventory() -> Inventory:
	var inv := Inventory.new(CELLS, COLS)
	inv.place_at(0, ItemStack.new(_data("long_gun", 3, 1), 1))
	inv.place_at(8, ItemStack.new(_data("armor", 2, 2), 1))
	inv.place_at(4, ItemStack.new(_data("ammo_120", 1, 1), 120))
	inv.place_at(5, ItemStack.new(_data("cash_500", 1, 1), 500))
	return inv


func _test_grid_gap(_root: Control) -> void:
	var gap := float(DuckovSkin.INVENTORY_GRID_GAP)
	_ck("BUG.32 格距是 0–1 px 细分隔线", gap >= 0.0 and gap <= 1.0,
		"gap=%.1f" % gap)
	_ck("共享后绘制层也用 0–1 px", GRID_RENDERER.GRID_GAP >= 0.0
		and GRID_RENDERER.GRID_GAP <= 1.0,
		"gap=%.1f" % GRID_RENDERER.GRID_GAP)
	var grid := GridContainer.new()
	DuckovSkin.configure_inventory_grid(grid)
	var h := grid.get_theme_constant("h_separation")
	var v := grid.get_theme_constant("v_separation")
	_ck("共享网格配置横竖都生效", h == int(gap) and v == int(gap),
		"h=%d v=%d" % [h, v])
	PANEL_RENDERER.configure_grid(grid)
	_ck("inventory_panel 转调共享网格配置",
		grid.get_theme_constant("h_separation") == int(gap)
		and grid.get_theme_constant("v_separation") == int(gap),
		"h=%d v=%d" % [grid.get_theme_constant("h_separation"),
			grid.get_theme_constant("v_separation")])
	GRID_RENDERER.configure_grid(grid)
	_ck("InventoryGridRenderer 接入共享网格配置",
		grid.get_theme_constant("h_separation") == int(gap)
		and grid.get_theme_constant("v_separation") == int(gap),
		"h=%d v=%d" % [grid.get_theme_constant("h_separation"),
			grid.get_theme_constant("v_separation")])
	grid.free()
	await get_tree().process_frame


func _test_multi_cell(inv: Inventory, root: Control, buttons: Array) -> void:
	var anchor := DuckovSkin.inventory_cell_state(inv, 0, CELL_PX)
	var middle := DuckovSkin.inventory_cell_state(inv, 1, CELL_PX)
	var tail := DuckovSkin.inventory_cell_state(inv, 2, CELL_PX)
	_ck("1×3 锚点记录整块占位",
		str(anchor.get("kind", "")) == "anchor"
		and bool(anchor.get("merged", false))
		and anchor.get("footprint", Vector2i.ZERO) == Vector2i(3, 1),
		str(anchor.get("footprint", "")))
	_ck("1×3 覆盖格继承整块底色",
		str(middle.get("kind", "")) == "continuation"
		and str(tail.get("kind", "")) == "continuation"
		and bool(middle.get("merged", false))
		and bool(tail.get("merged", false))
		and middle.get("bg", Color()) == anchor.get("bg", Color.TRANSPARENT)
		and tail.get("bg", Color()) == anchor.get("bg", Color.TRANSPARENT), "")
	_ck("1×3 只在整块外沿描边",
		bool(anchor.get("edge_left", false)) and bool(anchor.get("edge_top", false))
		and bool(anchor.get("edge_bottom", false)) and not bool(anchor.get("edge_right", true))
		and not bool(middle.get("edge_left", true)) and not bool(middle.get("edge_right", true))
		and bool(middle.get("edge_top", false)) and bool(middle.get("edge_bottom", false))
		and bool(tail.get("edge_right", false)) and not bool(tail.get("edge_left", true)), "")

	var a2 := DuckovSkin.inventory_cell_state(inv, 8, CELL_PX)
	var b2 := DuckovSkin.inventory_cell_state(inv, 9, CELL_PX)
	var c2 := DuckovSkin.inventory_cell_state(inv, 14, CELL_PX)
	var d2 := DuckovSkin.inventory_cell_state(inv, 15, CELL_PX)
	_ck("2×2 锚点记录整块占位",
		str(a2.get("kind", "")) == "anchor" and bool(a2.get("merged", false))
		and a2.get("footprint", Vector2i.ZERO) == Vector2i(2, 2),
		str(a2.get("footprint", "")))
	_ck("2×2 三个覆盖格都合并到锚点",
		str(b2.get("kind", "")) == "continuation"
		and str(c2.get("kind", "")) == "continuation"
		and str(d2.get("kind", "")) == "continuation"
		and b2.get("bg", Color()) == a2.get("bg", Color.TRANSPARENT)
		and c2.get("bg", Color()) == a2.get("bg", Color.TRANSPARENT)
		and d2.get("bg", Color()) == a2.get("bg", Color.TRANSPARENT), "")
	_ck("2×2 四角外沿方向正确",
		bool(a2.get("edge_left", false)) and bool(a2.get("edge_top", false))
		and not bool(a2.get("edge_right", true)) and not bool(a2.get("edge_bottom", true))
		and bool(b2.get("edge_right", false)) and bool(b2.get("edge_top", false))
		and not bool(b2.get("edge_left", true)) and not bool(b2.get("edge_bottom", true))
		and bool(c2.get("edge_left", false)) and bool(c2.get("edge_bottom", false))
		and not bool(c2.get("edge_right", true)) and not bool(c2.get("edge_top", true))
		and bool(d2.get("edge_right", false)) and bool(d2.get("edge_bottom", false))
		and not bool(d2.get("edge_left", true)) and not bool(d2.get("edge_top", true)), "")

	for entry in [[0, anchor], [1, middle], [2, tail], [8, a2], [9, b2], [14, c2], [15, d2]]:
		var i := int(entry[0])
		var st := entry[1] as Dictionary
		DuckovSkin.draw_inventory_cell(buttons[i] as Button, st)
		var sb := (buttons[i] as Button).get_theme_stylebox("normal") as StyleBoxFlat
		var want_l := int(DuckovSkin.INVENTORY_CELL_BORDER) if bool(st.get("edge_left", false)) else 0
		var want_r := int(DuckovSkin.INVENTORY_CELL_BORDER) if bool(st.get("edge_right", false)) else 0
		var want_t := int(DuckovSkin.INVENTORY_CELL_BORDER) if bool(st.get("edge_top", false)) else 0
		var want_b := int(DuckovSkin.INVENTORY_CELL_BORDER) if bool(st.get("edge_bottom", false)) else 0
		_ck("第 %d 格合并描边宽度" % i,
			sb != null and sb.border_width_left == want_l and sb.border_width_right == want_r
			and sb.border_width_top == want_t and sb.border_width_bottom == want_b
			and sb.bg_color == st.get("bg", Color())
			and sb.border_color == DuckovSkin.INVENTORY_MERGED_BORDER,
			"L%d R%d T%d B%d" % [sb.border_width_left, sb.border_width_right,
				sb.border_width_top, sb.border_width_bottom])

	var fp1 := DuckovSkin.inventory_footprint_state(inv, buttons, root, 0, CELL_PX)
	var fp2 := DuckovSkin.inventory_footprint_state(inv, buttons, root, 8, CELL_PX)
	var r1 := fp1.get("rect", Rect2()) as Rect2
	var r2 := fp2.get("rect", Rect2()) as Rect2
	var gap := float(DuckovSkin.INVENTORY_GRID_GAP)
	_ck("1×3 整块状态跨首尾格且计入间距",
		bool(fp1.get("merged", false)) and fp1.get("footprint", Vector2i.ZERO) == Vector2i(3, 1)
		and fp1.get("cells", []) == [0, 2]
		and _near(r1.size.x, 3.0 * CELL_PX + 2.0 * gap)
		and _near(r1.size.y, CELL_PX), "rect=%s" % str(r1))
	_ck("2×2 整块状态跨四格且计入间距",
		bool(fp2.get("merged", false)) and fp2.get("footprint", Vector2i.ZERO) == Vector2i(2, 2)
		and fp2.get("cells", []) == [8, 15]
		and _near(r2.size.x, 2.0 * CELL_PX + gap)
		and _near(r2.size.y, 2.0 * CELL_PX + gap), "rect=%s" % str(r2))
	_ck("整块边界落在网格容器内",
		r1.position.x >= 0.0 and r1.position.y >= 0.0
		and r1.end.x <= root.size.x and r1.end.y <= root.size.y
		and r2.position.x >= 0.0 and r2.position.y >= 0.0
		and r2.end.x <= root.size.x and r2.end.y <= root.size.y,
		"r1=%s r2=%s" % [str(r1), str(r2)])
	_ck("1×1 不产生跨格整块",
		DuckovSkin.inventory_footprint_state(inv, buttons, root, 4, CELL_PX).is_empty(), "")

	var drawn := [0]
	var cb := func() -> void:
		for i in [0, 8]:
			var st := PANEL_RENDERER.draw_footprint(root, inv, buttons, i, CELL_PX)
			if bool(st.get("merged", false)):
				drawn[0] += 1
	root.draw.connect(cb)
	root.queue_redraw()
	await get_tree().process_frame
	root.draw.disconnect(cb)
	_ck("inventory_panel 的整块绘制在 draw 回调可执行",
		drawn[0] >= 2, "draws=%d" % drawn[0])


func _test_count_and_icon(inv: Inventory, buttons: Array) -> void:
	for entry in [[4, "120"], [5, "500"]]:
		var index := int(entry[0])
		var want := str(entry[1])
		var st := DuckovSkin.inventory_cell_state(inv, index, CELL_PX)
		var cr := st.get("count_rect", Rect2()) as Rect2
		var ir := st.get("icon_rect", Rect2()) as Rect2
		var margin := float(DuckovSkin.INVENTORY_CELL_COUNT_MARGIN)
		var border := float(DuckovSkin.INVENTORY_CELL_BORDER)
		_ck("数量 %s 在右下角并留出四边空白" % want,
			str(st.get("count_text", "")) == want
			and cr.position.x >= CELL_PX - cr.size.x - margin - border - 0.51
			and cr.position.y >= CELL_PX - cr.size.y - margin - border - 0.51
			and cr.position.x >= margin and cr.position.y >= margin
			and cr.end.x <= CELL_PX - margin - border
			and cr.end.y <= CELL_PX - margin - border,
			"rect=%s" % str(cr))
		_ck("数量 %s 不压图标与边框" % want,
			ir.position.x >= border and ir.position.y >= border
			and ir.end.x <= CELL_PX - border and ir.end.y <= cr.position.y
			and ir.size.x > 8.0 and ir.size.y > 8.0,
			"icon=%s count_y=%.1f" % [str(ir), cr.position.y])
		var b := buttons[index] as Button
		DuckovSkin.draw_inventory_cell(b, st)
		var lab := b.get_node_or_null("__duckov_count") as Label
		var icon := b.get_node_or_null("Icon") as TextureRect
		var sb := b.get_theme_stylebox("normal") as StyleBoxFlat
		_ck("数量 %s 的 Label 按状态落位" % want,
			lab != null and _near(lab.offset_left, cr.position.x)
			and _near(lab.offset_top, cr.position.y)
			and _near(lab.offset_right, cr.end.x)
			and _near(lab.offset_bottom, cr.end.y),
			"label=%s" % (str(lab.offset_left) if lab != null else "null"))
		_ck("数量 %s 的图标不裁切且主题不留内容边距" % want,
			icon != null and _near(icon.offset_left, ir.position.x)
			and _near(icon.offset_top, ir.position.y)
			and _near(icon.offset_right, ir.end.x)
			and _near(icon.offset_bottom, ir.end.y)
			and icon.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			and sb != null and sb.content_margin_left == 0
			and sb.content_margin_right == 0 and sb.content_margin_top == 0
			and sb.content_margin_bottom == 0,
			"icon_rect=%s" % str(ir))


func _test_renderer_entry(inv: Inventory, _root: Control, buttons: Array) -> void:
	var st := PANEL_RENDERER.draw_cell(buttons[8] as Button, inv, 8, CELL_PX)
	_ck("inventory_panel 单格入口调用 DuckovSkin API",
		str(st.get("kind", "")) == "anchor"
		and bool(st.get("merged", false))
		and st.get("footprint", Vector2i.ZERO) == Vector2i(2, 2), "")


func _test_defense() -> void:
	RustDefs.boot()
	var keys := ["initial_turrets", "initial_shields", "initial_jammers"]
	for key in keys:
		_ck("默认开局 %s = 0" % key,
			RustDefs.int_num("defense", key, 99) == 0
			and int(RustDefs.effective("defense").get(key, 99)) == 0,
			"runtime=%d" % RustDefs.int_num("defense", key, 99))
	var table := load(RUST_TUNING) as TuningTable
	var cfg := table.by_key.get("defense", {}) as Dictionary if table != null else {}
	for key in keys:
		_ck("rust.tres 覆盖层 %s = 0" % key, int(cfg.get(key, 99)) == 0,
			"tres=%d" % int(cfg.get(key, 99)))
	var tuning_note := FileAccess.get_file_as_string(RUST_TUNING)
	_ck("rust.tres 注明代码资产保留与重新设计入口",
		tuning_note.contains("代码资产保留、重新设计后加回")
		and tuning_note.contains("DEFENSE_SPAWN_ENABLED"), "")
	_ck("一键恢复开关默认关闭且旧数量保留",
		RustDefs.DEFENSE_SPAWN_ENABLED == false
		and RustDefs.defense_spawn_enabled() == false
		and int(RustDefs.LEGACY_DEFENSE_COUNTS.get("initial_turrets", -1)) == 3
		and int(RustDefs.LEGACY_DEFENSE_COUNTS.get("initial_shields", -1)) == 1
		and int(RustDefs.LEGACY_DEFENSE_COUNTS.get("initial_jammers", -1)) == 1, "")

	var defense_script := load(DEFENSE_SCRIPT) as Script
	var defense_scene := load(DEFENSE_SCENE) as PackedScene
	_ck("防御设备脚本与场景资源保留",
		defense_script != null and defense_scene != null, "")
	var defense := defense_scene.instantiate() as RustDefense if defense_scene != null else null
	_ck("防御设备实例仍带 GM 修复入口",
		defense != null and defense.has_method("gm_repair"), "")
	if defense != null:
		defense.free()
	var field_text := FileAccess.get_file_as_string(RUST_FIELD)
	_ck("rust_field 生成链和场景 preload 保留",
		field_text.contains("DEFENSE_SCENE := preload")
		and field_text.contains("func _place_defense()")
		and field_text.contains("defense_spawn_enabled()")
		and field_text.contains("rust_defense.tscn"), "")

	var field := RustField.new()
	var repaired := field.repair_all()
	field.free()
	_ck("默认零防御设备时 GM repair_all 正常返回 0", repaired == 0,
		"repaired=%d" % repaired)

	var duck_registered := false
	for path in NetDefs.AI_SCENES:
		var f := str(path).get_file().to_lower()
		if f.begins_with("duck") or f.contains("_duck") or f.contains("duck_enemy"):
			duck_registered = true
	_ck("AI_SCENES 仍为 5 类且未注册鸭型敌人",
		NetDefs.AI_SCENES.size() == 5 and not duck_registered,
		"count=%d duck=%s" % [NetDefs.AI_SCENES.size(), str(duck_registered)])

	var doc := FileAccess.get_file_as_string(DESIGN_DOC)
	_ck("设定文档不再把鸭型敌人 / Boss 列为待上线",
		doc.contains("不再列为待上线项")
		and not doc.contains("| A6 | Boss 工程师 |")
		and not doc.contains("没有原作敌人与 Boss")
		and not doc.contains("不作为正式对局待上线清单") == false, "")
	_ck("设定文档注明代码资产保留、重新设计后加回",
		doc.contains("代码资产保留、重新设计后加回")
		and doc.contains("RustDefs.DEFENSE_SPAWN_ENABLED"), "")
	await get_tree().process_frame
