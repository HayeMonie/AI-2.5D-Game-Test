extends Node
## G4 配件外观接入：装配真源、改枪事务、联机行、同枪刷新、掉线快照与双弹匣回归。
## 用法: godot --headless --path <proj> res://games/duckov/tools/g4_attach_state_test.tscn
const Store := preload("res://games/duckov/scripts/weapon_build_store.gd")
const Txn := preload("res://games/duckov/scripts/gunsmith_transaction.gd")
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const NetScript := preload("res://games/duckov/scripts/net/net_service.gd")
const WeaponScene := preload("res://games/duckov/scenes/weapon.tscn")
const S := WeaponDefs.SlotType

var _ok := 0
var _bad := 0


func _ready() -> void:
	ItemRegistry.reload()
	var m4 := WeaponRegistry.weapon_by_id("m4")
	_ck("M4 数据存在", m4 != null)
	if m4 == null:
		_finish()
		return
	var picks := _pick_parts(m4)
	_ck("每个关键槽至少有两件带新外观的配件", picks.size() == 3, str(picks.keys()))
	if picks.size() == 3:
		_test_store(m4, picks)
		_test_transaction(m4, picks)
		_test_rows_and_snapshot(m4, picks)
		await _test_weapon_view(m4, picks)
	_finish()


func _finish() -> void:
	print("[g4state] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[g4state] PASS %s %s" % [name, detail])
	else:
		_bad += 1
		print("[g4state] FAIL %s %s" % [name, detail])


## 每个槽挑两件有 G3 外观、且能装上 M4 的配件：[a, b]
func _pick_parts(m4: WeaponData) -> Dictionary:
	var out := {}
	for slot in [S.STOCK, S.SCOPE, S.MAGAZINE]:
		var list: Array = []
		for a in WeaponRegistry.attachments_for_slot(m4, slot):
			if Exterior.path_for(a.id, "m4").is_empty() or ItemRegistry.item_for_attachment(a) == null:
				continue
			var probe := WeaponRegistry.build_weapon(m4)
			if probe.get_attachment(slot) == a or not probe.attach(a):
				continue
			list.append(a)
			if list.size() == 2:
				break
		if list.size() == 2:
			out[slot] = list
	return out


func _fresh_stack(m4: WeaponData) -> ItemStack:
	var d := ItemRegistry.item_by_id("wpn_m4")
	var s := ItemStack.new(d, 1)
	Store.from_stack(s)
	return s


func _test_store(m4: WeaponData, picks: Dictionary) -> void:
	var a := _fresh_stack(m4)
	var b := _fresh_stack(m4)
	_ck("两把同型号 M4 build_id 独立", a.weapon_build_id != b.weapon_build_id and not a.weapon_build_id.is_empty())
	var ba := Store.from_stack(a)
	for slot in picks:
		ba.attach(picks[slot][0])
	Store.write_stack(a, ba)
	var bb := Store.from_stack(b)
	_ck("改 A 不影响 B", bb.get_attachment(S.SCOPE) != picks[S.SCOPE][0] and bb != ba)
	var ids := a.weapon_part_ids
	var keys_ok := ids.has("slot:%d" % S.STOCK) and ids.has("slot:%d" % S.SCOPE) and ids.has("slot:%d" % S.MAGAZINE)
	_ck("平面槽写成 slot:N", keys_ok, str(ids.keys()))
	var clone := WeaponRegistry.build_weapon(m4)
	Store.apply_part_ids(clone, ids)
	var same := true
	for slot in picks:
		same = same and clone.get_attachment(slot) == picks[slot][0]
	_ck("serialize -> apply_part_ids 往返一致", same and Store.serialize_parts(clone) == ids)
	# 空表 = 卸空，不回出厂件
	var bare := WeaponRegistry.build_weapon(m4)
	Store.apply_part_ids(bare, {})
	_ck("空配件表表示卸空", bare.mounted_list().is_empty(), str(bare.mounted_list().size()))


func _comp_with_m4(m4: WeaponData) -> Array:
	var c := InventoryComponent.new()
	add_child(c)
	var s := _fresh_stack(m4)
	c.backpack.add_stack(s)
	return [c, s]


func _count_item(c: InventoryComponent, att: AttachmentData) -> int:
	var d := ItemRegistry.item_for_attachment(att)
	var n := 0
	for cell in c.backpack.cells:
		if cell != null and cell.data == d:
			n += cell.count
	return n


func _test_transaction(m4: WeaponData, picks: Dictionary) -> void:
	var pair := _comp_with_m4(m4)
	var c := pair[0] as InventoryComponent
	var s := pair[1] as ItemStack
	var optic := picks[S.SCOPE][0] as AttachmentData
	var b := Store.from_stack(s)
	var before_parts := s.weapon_part_ids.duplicate(true)
	var r := c.submit_gunsmith(b, {"op": "mount", "part": optic.id})
	_ck("背包无配件时事务拒绝", not bool(r.ok), str(r.get("message", "")))
	_ck("失败后枪不变", s.weapon_part_ids == before_parts)
	c.pickup(ItemRegistry.item_for_attachment(optic), 1)
	r = c.submit_gunsmith(b, {"op": "mount", "part": optic.id})
	_ck("背包有配件时事务成功", bool(r.ok), str(r.get("message", "")))
	_ck("新件从背包扣除", _count_item(c, optic) == 0)
	_ck("ItemStack 写入新瞄具", str(s.weapon_part_ids.get("slot:%d" % S.SCOPE, "")) == optic.resource_path)
	# 客户端看到的是旧配置（before 过期）：权威事务必须拒绝，不能覆盖别人刚提交的结果。
	var stale := Txn.run(c, s, {"op": "remove", "slot": S.SCOPE, "before": before_parts,
		"previous_ammo": b.ammo.id if b.ammo != null else ""})
	_ck("过期 before 被拒（防并发覆盖）", not bool(stale.ok) and s.weapon_part_ids.has("slot:%d" % S.SCOPE), str(stale.get("message", "")))
	r = c.submit_gunsmith(b, {"op": "remove", "slot": S.SCOPE})
	_ck("卸下成功", bool(r.ok), str(r.get("message", "")))
	_ck("旧件退回背包", _count_item(c, optic) == 1)
	_ck("卸下后 slot 消失", not s.weapon_part_ids.has("slot:%d" % S.SCOPE))
	c.queue_free()


func _test_rows_and_snapshot(m4: WeaponData, picks: Dictionary) -> void:
	var net := NetScript.new()
	var pair := _comp_with_m4(m4)
	var c := pair[0] as InventoryComponent
	var s := pair[1] as ItemStack
	var b := Store.from_stack(s)
	for slot in picks:
		b.attach(picks[slot][1])
	var ammo := WeaponRegistry.ammo_for_weapon(m4)
	if ammo.size() > 1:
		b.set_ammo(ammo[1])
	Store.write_stack(s, b)
	var idx := c.backpack.cells.find(s)
	c.equip_cell(idx, ItemDefs.EquipSlot.PRIMARY)
	var worn: Array = net.call("_equip_rows", c)
	var row: Array = []
	for w in worn:
		if int(w[0]) == ItemDefs.EquipSlot.PRIMARY:
			row = w
	_ck("装备行带枪实例字段", row.size() >= 10, str(row.size()))
	var copy := ItemStack.new(s.data, 1)
	net.call("_restore_gun_fields", copy, row, 5)
	_ck("装备行往返：build_id", copy.weapon_build_id == s.weapon_build_id)
	_ck("装备行往返：配件", copy.weapon_part_ids == s.weapon_part_ids)
	_ck("装备行往返：弹种", copy.weapon_ammo_id == s.weapon_ammo_id, copy.weapon_ammo_id)
	# 掉线快照：服务器侧 build 缓存已被清掉（新进程），只靠行数据恢复
	var key := s.weapon_build_id
	var snap_row := (row as Array).duplicate(true)
	snap_row[5] = key + "#rejoin"
	var restored := ItemStack.new(s.data, 1)
	net.call("_restore_gun_fields", restored, snap_row, 5)
	var rb := Store.from_stack(restored)
	var all := true
	for slot in picks:
		all = all and rb.get_attachment(slot) == picks[slot][1]
	_ck("掉线快照恢复后配件仍在", all)
	_ck("掉线快照恢复后弹种仍在", (rb.ammo.id if rb.ammo != null else "") == s.weapon_ammo_id)
	var pack: Array = net.call("_inv_rows", c)
	_ck("背包行长度兼容（含弹种）", pack.size() == c.backpack.cells.size())
	net.free()
	c.queue_free()


func _parts_under(w: Node) -> Dictionary:
	var out := {}
	for n in w.find_children("*", "MeshInstance3D", true, false):
		if n.has_meta("exterior_path") and n.is_visible_in_tree():
			out[str(n.get_meta("exterior_path"))] = n
	return out


func _test_weapon_view(m4: WeaponData, picks: Dictionary) -> void:
	var c := InventoryComponent.new()
	add_child(c)
	var w := WeaponScene.instantiate()
	w.set("defer_loadout", true)
	add_child(w)
	var s := _fresh_stack(m4)
	var b := Store.from_stack(s)
	for slot in picks:
		b.attach(picks[slot][0])
	Store.write_stack(s, b)
	c.equipment.equip(ItemDefs.EquipSlot.PRIMARY, s)
	w.call("set_inventory", c)
	w.call("setup_from_equipment", c.equipment, ItemDefs.EquipSlot.PRIMARY)
	await get_tree().process_frame
	var seen := _parts_under(w)
	var fv: Node3D = w.get("field_visual")
	_ck("角色枪使用 Field M4 外观", fv != null)
	for slot in [S.STOCK, S.SCOPE]:
		var p := Exterior.path_for(picks[slot][0].id, "m4")
		_ck("角色枪显示新外观 slot=%d" % slot, seen.has(p), p.get_file())
	var mag_path := Exterior.path_for(picks[S.MAGAZINE][0].id, "m4")
	var mag_nodes := 0
	for n in w.find_children("Exterior", "MeshInstance3D", true, false):
		if str(n.get_meta("exterior_path", "")) == mag_path:
			mag_nodes += 1
	_ck("弹匣只由 Field 外观持有（不重复挂到 Attach）", not seen.has(mag_path) or seen[mag_path].name == "Exterior")
	_ck("至少一个弹匣载体挂新弹匣外观", mag_nodes >= 1, str(mag_nodes))
	if fv != null:
		_ck("旧瞄具 A07 已隐藏", not (fv.get_node("A07") as Node3D).visible)
		_ck("旧枪托 A03 已隐藏", not (fv.get_node("A03") as Node3D).visible)
		var skel := Skeleton3D.new()
		add_child(skel)
		fv.call("bind_actor", skel)
		var twin := fv.get_node_or_null("MagazineTwin")
		var twin_skin := twin.get_node_or_null("Exterior") if twin != null else null
		_ck("备用弹匣实例存在并换上同款新外观", twin_skin != null and str(twin_skin.get_meta("exterior_path", "")) == mag_path)
	# 同槽同枪仅改配件：模拟 _apply_worn_rows same_slots 分支的写法
	var next := s.weapon_part_ids.duplicate(true)
	for slot in picks:
		next["slot:%d" % slot] = picks[slot][1].resource_path
	s.weapon_part_ids = next
	c.equipment.changed.emit()
	await get_tree().process_frame
	seen = _parts_under(w)
	for slot in [S.STOCK, S.SCOPE]:
		var p2 := Exterior.path_for(picks[slot][1].id, "m4")
		_ck("同枪改件后外观刷新 slot=%d" % slot, seen.has(p2) and not seen.has(Exterior.path_for(picks[slot][0].id, "m4")), p2.get_file())
	if fv != null:
		var mag2 := Exterior.path_for(picks[S.MAGAZINE][1].id, "m4")
		var hit := 0
		for n in fv.find_children("Exterior", "MeshInstance3D", true, false):
			if str(n.get_meta("exterior_path", "")) == mag2:
				hit += 1
		_ck("同枪改弹匣后两个弹匣都换新外观", hit >= 2, str(hit))
	w.queue_free()
	c.queue_free()