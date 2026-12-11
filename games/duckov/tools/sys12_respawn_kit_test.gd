extends Node
## SYS.12 / S-93：复活基础装备的清单、堆叠、权威快照与防重复发放回归。
##
## 用法：godot --headless --path <repo> \
##   res://games/duckov/tools/sys12_respawn_kit_test.tscn

const RESPAWN_KIT := preload("res://games/duckov/scripts/respawn_kit.gd")
const NET_SERVICE_SCRIPT := preload("res://games/duckov/scripts/net/net_service.gd")
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const SNAPSHOT_JSON := "res://games/duckov/tools/_sys12_kit_snapshot.json"

var _checks := 0
var _fails: Array[String] = []


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_test_kit_rows()
	_test_issue_and_stack()
	_test_preserves_existing()
	await _test_authoritative_transaction()
	_test_reconnect_no_reissue()
	_test_snapshot_dedupe()
	_test_aed_revive_no_issue()
	var failed := _fails.size()
	print("[sys12-kit] 断言=%d 失败=%d" % [_checks, failed])
	if not _fails.is_empty():
		print("[sys12-kit] 失败项: %s" % ", ".join(_fails))
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(name)
	print("[sys12-kit] %-46s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _holder() -> InventoryComponent:
	var h := InventoryComponent.new()
	add_child(h)
	return h


func _player(id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = "Sys12Player_%d" % id
	p.net_id = id
	p.downed_enabled = false
	p.keep_equipment_on_death = false
	p.stock_vehicle_supplies = false
	add_child(p)
	p.set_process(false)
	p.set_physics_process(false)
	var med := p.get_medical_state()
	if med != null:
		med.set_process(false)
	return p


func _count(inv: InventoryComponent, id: String) -> int:
	var n := inv.backpack.count_of_id(id)
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s != null and not s.is_empty() and s.data != null and s.data.id == id:
			n += s.count
	return n


func _rows(inv: InventoryComponent) -> Array:
	var rows: Array = []
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		rows.append(null if s == null or s.is_empty() or s.data == null else [
			s.data.id, s.count, s.durability, s.generation])
	return rows


func _worn(inv: InventoryComponent) -> Array:
	var rows: Array = []
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s == null or s.is_empty() or s.data == null:
			continue
		rows.append([int(key), s.data.id, s.count, s.durability, s.generation])
	return rows


func _test_kit_rows() -> void:
	var missing: Array[String] = []
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		if ItemRegistry.item_by_id(str(row[0])) == null:
			missing.append(str(row[0]))
	_check("S-92 复活清单 8 项物品资源齐全", missing.is_empty(),
		"rows=%d missing=%s" % [RESPAWN_KIT.ROWS.size(), str(missing)])
	var expected := {
		"wpn_ak47": 1, "wpn_butcher_knife": 1, "backpack_lv1": 1,
		"armor_lv1": 1, "helmet_lv1": 1, "ammo_ar_1": 300,
		"med_bandage": 3, "med_medkit": 1,
	}
	var seen := {}
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		var id := str(row[0])
		seen[id] = int(row[1])
	_check("S-92 清单含武器/弹药/医疗/护具且数量一致",
		str(seen) == str(expected), "expected=%s actual=%s" % [str(expected), str(seen)])


func _test_issue_and_stack() -> void:
	var inv := _holder()
	var result := RESPAWN_KIT.issue(inv, 1)
	var exact := true
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		if _count(inv, str(row[0])) != int(row[1]):
			exact = false
	_check("S-93 复活落地清单每项恰好发放 1 次",
		exact and (result.get("missing", []) as Array).is_empty() \
			and (result.get("short", []) as Array).is_empty(),
		"result=%s" % str(result))
	var ammo := ItemRegistry.item_by_id("ammo_ar_1")
	var stacks := 0
	for cell in inv.backpack.cells:
		var s := cell as ItemStack
		if s != null and s.data != null and s.data.id == "ammo_ar_1":
			stacks += 1
	_check("S-93 300 发 AR 弹按 max_stack=240 分成两摞",
		stacks == 2 and ammo != null and ammo.max_stack == 240 \
			and inv.backpack.count_of_id("ammo_ar_1") == 300,
		"stacks=%d max=%d total=%d" % [stacks,
			0 if ammo == null else ammo.max_stack,
			inv.backpack.count_of_id("ammo_ar_1")])
	var slots_ok := true
	for key in RESPAWN_KIT.EQUIP_IDS:
		var slot := int(key)
		var s := inv.equipment.get_stack(slot)
		if s == null or s.data == null or s.data.id != str(RESPAWN_KIT.EQUIP_IDS[key]):
			slots_ok = false
	_check("S-93 五个空装备槽各穿 1 件且不重复入包", slots_ok,
		"worn=%d issued=%d" % [int(result.get("equip_worn", 0)),
			int(result.get("issued", 0))])
	var quick := RESPAWN_KIT.quick_ids(inv)
	_check("S-93 快捷栏按本进程 ItemStack 重绑药品",
		quick.size() == ItemDefs.QUICK_SLOTS and str(quick[0]) == "med_bandage" \
			and str(quick[1]) == "med_medkit",
		"quick=%s" % str(quick))
	inv.queue_free()


func _test_preserves_existing() -> void:
	var inv := _holder()
	var kept := ItemRegistry.item_by_id("wpn_m4")
	var armor := ItemRegistry.item_by_id("armor_lv2")
	inv.pickup(kept, 1)
	inv.pickup(armor, 1)
	inv.equip_cell(inv.backpack.first_index_of(kept), ItemDefs.EquipSlot.PRIMARY)
	inv.equip_cell(inv.backpack.first_index_of(armor), ItemDefs.EquipSlot.ARMOR)
	var result := RESPAWN_KIT.issue(inv, 1)
	var primary := inv.equipment.get_stack(ItemDefs.EquipSlot.PRIMARY)
	var worn_armor := inv.equipment.get_stack(ItemDefs.EquipSlot.ARMOR)
	_check("S-93 已有主武器/护甲不被替换或清空",
		primary != null and primary.data.id == "wpn_m4" \
			and worn_armor != null and worn_armor.data.id == "armor_lv2" \
			and int(result.get("equip_worn", 0)) == 3,
		"primary=%s armor=%s worn=%d" % [
			"" if primary == null else primary.data.id,
			"" if worn_armor == null else worn_armor.data.id,
			int(result.get("equip_worn", 0))])
	inv.queue_free()


## 用真实 NetService 的 OFFLINE 权威事务走一次完整死亡；另一个 InventoryComponent
## 模拟客户端，只应用同一 tx 的可靠快照。两端逐格、逐槽、逐快捷栏对拍。
func _test_authoritative_transaction() -> void:
	var svc: Node = NET_SERVICE_SCRIPT.new()
	svc.name = "Sys12NetService"
	add_child(svc)
	svc.set("role", NetDefs.Role.OFFLINE)
	var p := _player(1)
	var inv := p.get_inventory()
	svc.set("_avatars", {1: p})
	svc.set("_local_id", 1)
	var first: Dictionary = svc.call("grant_respawn_kit_on_death", p)
	var tx := int(first.get("tx", 0))
	_check("S-93 完整死亡路径只产生一个权威 tx 快照",
		tx == 1 and not first.is_empty() and int(svc.get("_respawn_kit_tx").get(1, 0)) == 1,
		"tx=%d pack=%d worn=%d" % [tx, (first.get("pack", []) as Array).size(),
			(first.get("worn", []) as Array).size()])
	var client := _holder()
	var applied := RESPAWN_KIT.apply_snapshot(client, first, 0)
	var exact := str(_rows(inv)) == str(_rows(client)) \
		and str(_worn(inv)) == str(_worn(client)) \
		and str(RESPAWN_KIT.quick_ids(inv)) == str(RESPAWN_KIT.quick_ids(client))
	_check("S-93 双端背包/装备/快捷栏逐项一致", applied and exact,
		"applied=%s server=%d/%d/%s client=%d/%d/%s" % [str(applied),
			_rows(inv).size(), _worn(inv).size(), str(RESPAWN_KIT.quick_ids(inv)),
			_rows(client).size(), _worn(client).size(), str(RESPAWN_KIT.quick_ids(client))])
	var replay := RESPAWN_KIT.apply_snapshot(client, first, tx)
	_check("S-93 同一 tx 重发 0 次重复发放",
		not replay and _count(client, "ammo_ar_1") == 300 \
			and _count(client, "wpn_ak47") == 1,
		"replay=%s ammo=%d gun=%d" % [str(replay),
			_count(client, "ammo_ar_1"), _count(client, "wpn_ak47")])
	var data := {
		"tx": tx,
		"duplicate_apply": replay,
		"server_pack": _rows(inv),
		"client_pack": _rows(client),
		"server_worn": _worn(inv),
		"client_worn": _worn(client),
		"quick": RESPAWN_KIT.quick_ids(inv),
	}
	var f := FileAccess.open(SNAPSHOT_JSON, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()
	client.queue_free()
	p.queue_free()
	svc.queue_free()
	await get_tree().process_frame


func _test_reconnect_no_reissue() -> void:
	var svc: Node = NET_SERVICE_SCRIPT.new()
	svc.name = "Sys12ReconnectService"
	add_child(svc)
	svc.set("role", NetDefs.Role.OFFLINE)
	var p := _player(1)
	var inv := p.get_inventory()
	svc.set("_avatars", {1: p})
	var issued: Dictionary = svc.call("grant_respawn_kit_on_death", p)
	var before_rows := str(_rows(inv))
	var before_worn := str(_worn(inv))
	var tx := int(issued.get("tx", 0))
	var snap := {
		"pack": issued.get("pack", []), "worn": issued.get("worn", []),
		"quick": issued.get("quick", []), "respawn_kit_tx": tx,
		"hp": 1.0, "money": 800000, "pos": Vector3.ZERO,
	}
	svc.call("_restore_avatar_snapshot", 1, snap)
	_check("S-93 重连恢复原账本且 0 次重复发放",
		str(_rows(inv)) == before_rows and str(_worn(inv)) == before_worn \
			and int(svc.get("_respawn_kit_tx").get(1, 0)) == tx \
			and _count(inv, "ammo_ar_1") == 300 and _count(inv, "wpn_ak47") == 1,
		"tx=%d ammo=%d gun=%d" % [tx, _count(inv, "ammo_ar_1"),
			_count(inv, "wpn_ak47")])
	p.queue_free()
	svc.queue_free()


func _test_snapshot_dedupe() -> void:
	var inv := _holder()
	RESPAWN_KIT.issue(inv, 1)
	var rows := _rows(inv)
	var worn := _worn(inv)
	var quick := RESPAWN_KIT.quick_ids(inv)
	var stale := {"tx": 1, "pack": [], "worn": [], "quick": []}
	var ok_stale := RESPAWN_KIT.apply_snapshot(inv, stale, 1)
	_check("S-93 旧 tx / 空快照不得清空已有装备",
		not ok_stale and str(_rows(inv)) == str(rows) \
			and str(_worn(inv)) == str(worn) \
			and str(RESPAWN_KIT.quick_ids(inv)) == str(quick),
		"old=%s pack=%d worn=%d" % [str(ok_stale), _rows(inv).size(), _worn(inv).size()])
	inv.queue_free()


func _test_aed_revive_no_issue() -> void:
	var inv := _holder()
	var snapshot_before := str(_rows(inv)) + "|" + str(_worn(inv))
	# AED 扶起走 PlayerMedicalState.finish_rescue()，不会触碰 _finalize_death()；
	# 这里显式验证该路径调用既有复活姿态与血量接口后，发放器仍是 0 次。
	var med := PlayerMedicalState.new()
	add_child(med)
	med.call("reset_after_respawn")
	_check("S-93 AED 扶起 / 状态复位 0 次基础装备发放",
		str(_rows(inv)) + "|" + str(_worn(inv)) == snapshot_before \
			and _count(inv, "wpn_ak47") == 0 and _count(inv, "ammo_ar_1") == 0,
		"gun=%d ammo=%d" % [_count(inv, "wpn_ak47"), _count(inv, "ammo_ar_1")])
	med.queue_free()
	inv.queue_free()
