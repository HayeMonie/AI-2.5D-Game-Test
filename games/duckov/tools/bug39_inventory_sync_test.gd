extends Node
## BUG.39｜联机背包不显示任何武器装备的常驻回归。
##
## 覆盖：装备槽先于背包行落地（容量 33 格）、逐格 ID/数量对拍、换枪整份重建
## 不丢件、1×3 旋转与整理锁过网、装备卡文字与共享绘制层状态；另带一条
## 「先背包后装备」的反向注入，必须复现 10 格截断，证明断言有牙。
##
## headless：godot --headless --path . res://games/duckov/tools/bug39_inventory_sync_test.tscn
## 截图：  godot --path . --rendering-driver d3d12 --resolution 1600x900 \
##           res://games/duckov/tools/bug39_inventory_sync_test.tscn -- --shot

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const KIT := preload("res://games/duckov/scripts/starting_kit.gd")
const PANEL_SCRIPT := preload("res://games/duckov/scripts/inventory_ui.gd")
const OUT_DIR := "res://docs/04_开发报告/BUG_20261113_BUG39_截图/"

var _ok := 0
var _bad := 0
var _shot := false
var _vp: SubViewport = null
var _panel: InventoryPanel = null
var _net: NetService = null
var _players: Array[Player] = []


func _ready() -> void:
	_shot = "--shot" in OS.get_cmdline_user_args()
	ItemRegistry.reload()
	var net := NetService.new()
	_net = net
	var srv := _player("Bug39Authority")
	var sinv := srv.get_inventory()
	KIT.seed(sinv)
	# 起始包是多格物品混排；整理一次腾出连续空位，便于把 2×2 也放进截图。
	sinv.sort(ItemDefs.SortMode.CATEGORY)
	KIT.apply_quick_ids(sinv, KIT.quick_ids(sinv))
	var staged := _stage_loot(sinv)

	var pack_rows: Array = net.call("_inv_rows", sinv)
	var worn: Array = net.call("_equip_rows", sinv)
	var quick: Array = KIT.quick_ids(sinv)
	var auth_used := sinv.backpack.used_count()

	_ck("权威侧背包行覆盖全部 33 格", pack_rows.size() == 33, "rows=%d" % pack_rows.size())
	_ck("权威侧装备行 6 件（主 / 副 / 近战 / 背包 / 护甲 / 头甲）",
		worn.size() == 6, "worn=%s" % str(worn))
	# BUG-241/242/243：行尾追加 4 个可选字段（武器实例身份 / 配件 / 重量 / 耐久损耗）。
	# 前 6 列语义不变、旧包按缺省兼容，故这里改为 >= 6，并单独锁新增字段存在，
	# 既不让旧断言失配，也不放松对「实例身份必须过网」的验收。
	var _pkrow := _row_at(pack_rows, int(staged.get("weapon_at", -1)))
	_ck("背包行携带旋转与锁定字段（>= 6 列）",
		_pkrow.size() >= 6, str(_pkrow))
	_ck("背包行携带武器实例身份与配件字段（BUG-243）",
		_pkrow.size() >= 10
		and typeof(_pkrow[6]) == TYPE_STRING
		and typeof(_pkrow[7]) == TYPE_DICTIONARY,
		str(_pkrow))
	_ck("权威侧 1×3 旋转枪与 2×2 护甲都已入包",
		sinv.backpack.footprint_size(int(staged.get("weapon_at", -1))) == Vector2i(1, 3)
		and sinv.backpack.footprint_size(int(staged.get("armor_at", -1))) == Vector2i(2, 2),
		"weapon=%s armor=%s" % [
			str(sinv.backpack.footprint_size(int(staged.get("weapon_at", -1)))),
			str(sinv.backpack.footprint_size(int(staged.get("armor_at", -1))))])

	# 反向注入：旧顺序（先背包、后装备）在 10 格基础背包上必然截断。
	var old_client := _player("Bug39OldOrder")
	net.call("_apply_pack_rows", old_client, pack_rows, true, quick)
	net.call("_apply_worn_rows", old_client, worn, 0)
	var old_used := old_client.get_inventory().backpack.used_count()
	_ck("反向注入：先背包后装备必须丢件（测试有牙）",
		old_used < auth_used, "old=%d authority=%d" % [old_used, auth_used])

	# 修复顺序：先装备建立 33 格容量，再覆盖背包。
	var client := _player("Bug39Client")
	net.call("_apply_worn_rows", client, worn, 0)
	net.call("_apply_pack_rows", client, pack_rows, true, quick)
	var cinv := client.get_inventory()
	_ck("客户端容量由背包槽建立为 33 格", cinv.backpack.cells.size() == 33,
		"cells=%d" % cinv.backpack.cells.size())
	_ck("客户端背包堆数与权威侧逐项一致",
		cinv.backpack.used_count() == auth_used,
		"client=%d authority=%d" % [cinv.backpack.used_count(), auth_used])
	_ck("客户端逐格 ID / 数量 / 耐久与权威一致",
		_same_pack(sinv.backpack, cinv.backpack), _pack_diff(sinv.backpack, cinv.backpack))
	_ck("客户端装备槽与权威 6 槽逐项一致",
		_same_worn(sinv.equipment, cinv.equipment), _worn_text(cinv.equipment))
	_ck("1×3 旋转与整理锁随背包行过网",
		cinv.backpack.footprint_size(int(staged.get("weapon_at", -1))) == Vector2i(1, 3)
		and cinv.backpack.is_locked(int(staged.get("weapon_at", -1))),
		"fp=%s locked=%s" % [
			str(cinv.backpack.footprint_size(int(staged.get("weapon_at", -1)))),
			str(cinv.backpack.is_locked(int(staged.get("weapon_at", -1))))])

	# 换枪：整份装备重建一次，背包容量与物品不得回退。
	var swapped := worn.duplicate(true)
	for raw in swapped:
		var row := raw as Array
		if row.size() >= 2 and int(row[0]) == ItemDefs.EquipSlot.PRIMARY:
			row[1] = "wpn_ak47"
			break
	net.call("_apply_worn_rows", client, swapped, 0)
	net.call("_apply_worn_rows", client, worn, 0)
	_ck("换枪重建后背包物品不回退",
		cinv.backpack.used_count() == auth_used
		and cinv.backpack.cells.size() == 33
		and _same_pack(sinv.backpack, cinv.backpack),
		"used=%d cells=%d" % [cinv.backpack.used_count(), cinv.backpack.cells.size()])
	_ck("换枪重建后主武器回到权威 M4",
		_slot_id(cinv.equipment, ItemDefs.EquipSlot.PRIMARY) == "wpn_m4",
		_slot_id(cinv.equipment, ItemDefs.EquipSlot.PRIMARY))

	_build_panel(client)
	await _frames(4)
	_check_panel(cinv, staged)
	# 联机重连会换一个新的本地替身 / InventoryComponent：面板只换数据源，
	# 不重建 UI，Tab 仍要显示新组件里的装备与背包。
	var rebound := _player("Bug39Rebound")
	net.call("_apply_worn_rows", rebound, worn, 0)
	net.call("_apply_pack_rows", rebound, pack_rows, true, quick)
	_panel.retarget(rebound.get_inventory())
	await _frames(2)
	var rb_primary := _panel._slot_buttons.get(ItemDefs.EquipSlot.PRIMARY) as Button
	_ck("重连换组件后面板跟随新背包",
		_panel._pack_title.text == "背包 17 / 33"
		and rb_primary != null and rb_primary.text.contains("M4"),
		_panel._pack_title.text)
	if _shot:
		await _capture()
	print("[bug39] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	var code := 0 if _bad == 0 else 1
	if _vp != null:
		_vp.queue_free()
	for p in _players:
		if is_instance_valid(p):
			p.queue_free()
	net.free()
	await _frames(2)
	get_tree().quit(code)


func _stage_loot(inv: InventoryComponent) -> Dictionary:
	var out := {"weapon_at": -1, "armor_at": -1}
	# 先放 2×2，避免先放 1×3 把剩余空位切碎后护甲无处可放。
	var armor := ItemRegistry.item_by_id("armor_lv2")
	if armor != null:
		for i in inv.backpack.cells.size():
			if i < 10 or not inv.backpack.is_empty_cell(i):
				continue
			if inv.backpack.place_at(i, ItemStack.new(armor, 1)):
				out["armor_at"] = i
				break
	if int(out.get("armor_at", -1)) < 0:
		print("[bug39] 2x2 无空位：free=%s spot=%s" % [
			str(_free_cells(inv.backpack)),
			str(inv.backpack.find_spot_for(Vector2i(2, 2)))])
	var gun := ItemRegistry.item_by_id("wpn_ak47")
	if gun != null:
		for i in inv.backpack.cells.size():
			if i < 10 or not inv.backpack.is_empty_cell(i):
				continue
			if not inv.backpack.place_at(i, ItemStack.new(gun, 1)):
				continue
			inv.backpack.set_rotated(i, true)
			if inv.backpack.footprint_size(i) != Vector2i(1, 3) \
					or not bool(inv.backpack.call("_footprint_fits", i)):
				inv.backpack.set_rotated(i, false)
				inv.backpack.remove_at(i)
				continue
			inv.backpack.set_locked(i, true)
			out["weapon_at"] = i
			break
	return out


func _free_cells(inv: Inventory) -> Array[int]:
	var out: Array[int] = []
	for i in inv.cells.size():
		if inv.is_empty_cell(i):
			out.append(i)
	return out


func _row_at(rows: Array, index: int) -> Array:
	if index < 0 or index >= rows.size():
		return []
	var row: Variant = rows[index]
	return [] if row == null else row as Array


func _same_pack(a: Inventory, b: Inventory) -> bool:
	if a == null or b == null or a.cells.size() != b.cells.size():
		return false
	for i in a.cells.size():
		var x := a.get_stack(i)
		var y := b.get_stack(i)
		if (x == null) != (y == null):
			return false
		if x == null:
			continue
		if x.data == null or y.data == null or x.data.id != y.data.id \
				or x.count != y.count or absf(x.durability - y.durability) > 0.001:
			return false
		if a.is_rotated(i) != b.is_rotated(i) or a.is_locked(i) != b.is_locked(i):
			return false
	return true


func _pack_diff(a: Inventory, b: Inventory) -> String:
	for i in mini(a.cells.size(), b.cells.size()):
		var x := a.get_stack(i)
		var y := b.get_stack(i)
		if (x == null) != (y == null):
			return "cell=%d authority=%s client=%s" % [i, _id(x), _id(y)]
		if x != null and (x.data.id != y.data.id or x.count != y.count):
			return "cell=%d %s×%d != %s×%d" % [i, x.data.id, x.count, y.data.id, y.count]
	return ""


func _id(s: ItemStack) -> String:
	return "null" if s == null or s.data == null else s.data.id


func _same_worn(a: Equipment, b: Equipment) -> bool:
	for slot in ItemDefs.SLOT_NAMES:
		if _slot_id(a, int(slot)) != _slot_id(b, int(slot)):
			return false
	return true


func _slot_id(eq: Equipment, slot: int) -> String:
	var s := eq.get_stack(slot)
	return "" if s == null or s.data == null else s.data.id


func _worn_text(eq: Equipment) -> String:
	var out: Array[String] = []
	for slot in ItemDefs.SLOT_NAMES:
		var id := _slot_id(eq, int(slot))
		if id != "":
			out.append("%s=%s" % [ItemDefs.slot_name(int(slot)), id])
	return " ".join(out)


func _build_panel(p: Player) -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(1600, 900)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var bg := ColorRect.new()
	bg.color = Color(0.035, 0.04, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(bg)
	_panel = PANEL_SCRIPT.new() as InventoryPanel
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(_panel)
	_panel.setup(p.get_inventory())
	_panel.visible = true
	InventoryPanel.is_open = true
	_panel._refresh()


func _check_panel(inv: InventoryComponent, staged: Dictionary) -> void:
	_ck("Tab 背包面板装备卡 12 槽齐全", _panel._slot_buttons.size() == 12,
		"slots=%d" % _panel._slot_buttons.size())
	for pair in [[ItemDefs.EquipSlot.PRIMARY, "M4"],
			[ItemDefs.EquipSlot.SECONDARY, "TOZ"],
			[ItemDefs.EquipSlot.MELEE, "刀"],
			[ItemDefs.EquipSlot.ARMOR, "护甲"],
			[ItemDefs.EquipSlot.HELMET, "头盔"],
			[ItemDefs.EquipSlot.BACKPACK, "背包"]]:
		var slot := int(pair[0])
		var b := _panel._slot_buttons.get(slot) as Button
		var text := "" if b == null else b.text
		_ck("装备卡显示 %s" % ItemDefs.slot_name(slot),
			text.contains(str(pair[1])), text.replace("\n", " / "))
	_ck("背包标题计数与权威堆数一致",
		_panel._pack_title.text == "背包 %d / %d" % [
			inv.backpack.used_count(), inv.backpack.cells.size()],
		_panel._pack_title.text)
	_ck("共享绘制层存在 gear 分组", _panel._grid_renderer.group_by_id("gear") != null,
		str(_panel._grid_renderer.group_ids()))
	var gear := _panel._grid_renderer.group_by_id("gear")
	var filled := 0
	if gear != null:
		for st in gear.slots:
			if not (st as Dictionary).is_empty():
				filled += 1
	_ck("装备区 6 件物品全部进入共享绘制状态", filled == 6, "filled=%d" % filled)
	var footprints := {}
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s != null and s.data != null:
			footprints[inv.backpack.footprint_size(i)] = true
	_ck("背包同时覆盖 1×1 / 1×3 / 2×2 占位",
		footprints.has(Vector2i(1, 1)) and footprints.has(Vector2i(1, 3))
		and footprints.has(Vector2i(2, 2)), str(footprints.keys()))
	_ck("窗口内装备区实际有有效矩形（不是整块留白）",
		_gear_rects_positive(), "")


func _gear_rects_positive() -> bool:
	if _panel == null or _panel._grid_renderer == null:
		return false
	var gear := _panel._grid_renderer.group_by_id("gear")
	if gear == null or gear.buttons.size() < 6:
		return false
	var n := 0
	for b in gear.buttons:
		var rect := (b as Button).get_global_rect()
		if rect.size.x > 30.0 and rect.size.y > 20.0:
			n += 1
	return n >= 6


func _capture() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var banner := _banner()
	_vp.add_child(banner)
	await _frames(6)
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var full := OUT_DIR + "BUG39_01_联机客户端背包_装备与武器.png"
	var err := img.save_png(full)
	_ck("截图写入成功（全屏）", err == OK, full)
	var gear := img.get_region(Rect2i(0, 40, 760, 700))
	var gear_path := OUT_DIR + "BUG39_02_装备区_主副近战与护具.png"
	var err2 := gear.save_png(gear_path)
	_ck("截图写入成功（装备区裁切）", err2 == OK, gear_path)
	var pack := img.get_region(Rect2i(760, 60, 480, 430))
	var pack_path := OUT_DIR + "BUG39_03_背包_1x1_1x3_2x2与锁定.png"
	var err3 := pack.save_png(pack_path)
	_ck("截图写入成功（背包占位裁切）", err3 == OK, pack_path)
	print("[bug39] shot=%s err=%d size=%dx%d" % [full, err, img.get_width(), img.get_height()])


func _banner() -> Control:
	var panel := PanelContainer.new()
	panel.position = Vector2(1010.0, 830.0)
	panel.custom_minimum_size = Vector2(560.0, 52.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.06, 0.94)
	sb.border_color = Color(0.78, 0.59, 0.20, 0.95)
	sb.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", sb)
	var lab := Label.new()
	lab.text = "BUG.39 修复验证｜权威 6 件装备 / 17 栈背包 / 33 格\n1×1 + 1×3（旋转并锁定）+ 2×2；换枪与重连不回退"
	lab.add_theme_font_size_override("font_size", 14)
	lab.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84))
	panel.add_child(lab)
	return panel


func _player(nm: String) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = nm
	add_child(p)
	p.global_position = Vector3.ZERO
	_players.append(p)
	return p


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[bug39] PASS %s %s" % [name, detail])
	else:
		_bad += 1
		print("[bug39] FAIL %s %s" % [name, detail])
