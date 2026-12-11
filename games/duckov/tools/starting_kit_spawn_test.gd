extends Node
## BUG.41｜首次出生开局装备常驻回归：清单、一次性发放、重连快照防复领、
## 客户端权威快照覆盖，以及「没发放时必须判红」的缺陷注回。
##
## 用法：godot --headless --path <repo> \
##   res://games/duckov/tools/starting_kit_spawn_test.tscn

const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")
const NET_SERVICE_SCRIPT := preload("res://games/duckov/scripts/net/net_service.gd")
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")

var _checks := 0
var _fails: Array[String] = []


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	_test_first_spawn()
	_test_vehicle_supplies_do_not_block_kit()
	_test_one_time_grant()
	_test_reconnect_snapshot()
	await _test_authority_client_snapshot()
	await _test_early_snapshot_replay()
	await _test_early_snapshot_main_bootstrap()
	_test_negative_control()
	print("[starting-kit] 断言=%d 失败=%d" % [_checks, _fails.size()])
	if not _fails.is_empty():
		print("[starting-kit] 失败项: %s" % ", ".join(_fails))
	get_tree().quit(0 if _fails.is_empty() else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(name)
	print("[starting-kit] %-48s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _holder() -> InventoryComponent:
	var h := InventoryComponent.new()
	add_child(h)
	return h


func _player(id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = "StartingKitPlayer_%d" % id
	p.net_id = id
	p.downed_enabled = false
	p.stock_vehicle_supplies = false
	add_child(p)
	p.set_process(false)
	p.set_physics_process(false)
	return p


func _count(inv: InventoryComponent, id: String) -> int:
	var n := inv.backpack.count_of_id(id)
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s != null and not s.is_empty() and s.data != null and s.data.id == id:
			n += s.count
	return n


func _rows(inv: InventoryComponent) -> Array:
	var out: Array = []
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		out.append(null if s == null or s.is_empty() or s.data == null else [
			s.data.id, s.count, s.durability, s.generation])
	return out


func _worn(inv: InventoryComponent) -> Array:
	var out: Array = []
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s == null or s.is_empty() or s.data == null:
			continue
		out.append([int(key), s.data.id, s.count])
	out.sort()
	return out


func _test_first_spawn() -> void:
	var inv := _holder()
	_check("首次出生前账本为空", STARTING_KIT.is_empty(inv)
		and not bool(inv.get_meta(STARTING_KIT.KIT_META, false)))
	var granted := STARTING_KIT.ensure(inv, "unit")
	var all := true
	for raw in STARTING_KIT.ROWS:
		var row := raw as Array
		if _count(inv, str(row[0])) != int(row[1]):
			all = false
	var worn: Array[String] = []
	for slot in STARTING_KIT.EQUIP_SLOTS:
		var s := inv.equipment.get_stack(slot)
		worn.append("" if s == null or s.data == null else s.data.id)
	_check("首次出生 20 项物品数量齐全", granted and all,
		"pack=%d/%d worn=%s" % [inv.backpack.used_count(), inv.backpack.cells.size(),
			str(worn)])
	_check("六个装备槽按主/副/近战/包/甲/盔落地",
		str(worn) == '["wpn_m4", "wpn_toz66", "wpn_butcher_knife", "backpack_lv4", "armor_lv2", "helmet_lv2"]',
		str(worn))
	_check("快捷栏绑定绷带/急救箱/苹果/水",
		str(STARTING_KIT.quick_ids(inv)) == '["med_bandage", "med_medkit", "food_apple", "drink_water"]',
		str(STARTING_KIT.quick_ids(inv)))
	inv.queue_free()


## Player._ready() 会先放油桶 / 维修包 / 弹药箱；这些出生附带品不能被当成
## 玩家已有装备，否则 `ensure()` 会跳过发放，表现就是「开局什么都没有」。
func _test_vehicle_supplies_do_not_block_kit() -> void:
	var inv := _holder()
	inv.pickup(VehicleItems.jerrycan(), 2)
	inv.pickup(VehicleItems.repair_kit(), 1)
	inv.pickup(VehicleItems.ammo_box(), 1)
	var before := inv.backpack.used_count()
	var granted := STARTING_KIT.ensure(inv, "unit vehicle stock")
	_check("出生载具补给不阻塞首次装备发放",
		before == 2 and granted and _count(inv, "wpn_m4") == 1
			and _count(inv, "ammo_ar_1") == 150
			and inv.equipment.equipped_list().size() == 6,
		"before=%d granted=%s pack=%d worn=%d" % [before, str(granted),
			inv.backpack.used_count(), inv.equipment.equipped_list().size()])
	inv.queue_free()


func _test_one_time_grant() -> void:
	var inv := _holder()
	STARTING_KIT.ensure(inv, "unit")
	var before_rows := str(_rows(inv))
	var loot := ItemRegistry.item_by_id("wpn_ak47")
	inv.pickup(loot, 1)
	var again := STARTING_KIT.ensure(inv, "unit repeat")
	_check("同一次入场重复调用不会重发或清空拾取物",
		not again and str(_rows(inv)) != before_rows and _count(inv, "wpn_ak47") == 1,
		"again=%s ak=%d" % [str(again), _count(inv, "wpn_ak47")])
	STARTING_KIT.clear(inv)
	var empty_again := STARTING_KIT.ensure(inv, "unit after dropped all")
	_check("玩家主动清空背包后不再复领", not empty_again and STARTING_KIT.is_empty(inv))
	inv.queue_free()


func _test_reconnect_snapshot() -> void:
	var svc: Node = NET_SERVICE_SCRIPT.new()
	svc.name = "StartingKitNetService"
	add_child(svc)
	svc.set("role", NetDefs.Role.OFFLINE)
	var p := _player(1)
	var inv := p.get_inventory()
	svc.set("_avatars", {1: p})
	svc.set("_local_id", 1)
	STARTING_KIT.ensure(inv, "unit authority")
	# 模拟玩家把开局装全丢了，只捡到一把 AK；重连快照必须按掉线前的账本回来。
	STARTING_KIT.clear(inv)
	var ak := ItemRegistry.item_by_id("wpn_ak47")
	inv.pickup(ak, 1)
	var rows: Array = svc.call("_inv_rows", inv)
	var worn: Array = svc.call("_equip_rows", inv)
	var snap := {
		"pack": rows, "worn": worn, "quick": STARTING_KIT.quick_ids(inv),
		"active": -1, "hp": 1.0, "money": 800000, "pos": Vector3.ZERO,
		"respawn_kit_tx": 0,
	}
	svc.call("_restore_avatar_snapshot", 1, snap)
	_check("60 秒重连恢复掉线前账本，0 次高配开局复领",
		_count(inv, "wpn_ak47") == 1 and _count(inv, "wpn_m4") == 0
			and str(svc.call("_inv_rows", inv)) == str(rows),
		"ak=%d m4=%d" % [_count(inv, "wpn_ak47"), _count(inv, "wpn_m4")])
	_check("重连快照阻止后续首次出生补发",
		bool(inv.get_meta(STARTING_KIT.KIT_META, false))
			and not STARTING_KIT.ensure(inv, "unit after reconnect"))
	p.queue_free()
	svc.queue_free()


## 用真实 NetService 的装备 / 背包行把权威账本落到本地镜像；顺序必须是
## 装备先建 33 格容量，再逐格回放，不能截断成 10 格。
func _test_authority_client_snapshot() -> void:
	var svc: Node = NET_SERVICE_SCRIPT.new()
	svc.name = "StartingKitSnapshotService"
	add_child(svc)
	svc.set("role", NetDefs.Role.OFFLINE)
	var authority := _player(1)
	var client := _player(2)
	var a_inv := authority.get_inventory()
	var c_inv := client.get_inventory()
	STARTING_KIT.ensure(a_inv, "unit snapshot authority")
	STARTING_KIT.ensure(c_inv, "unit snapshot client")
	var rows: Array = svc.call("_inv_rows", a_inv)
	var worn: Array = svc.call("_equip_rows", a_inv)
	svc.call("_apply_worn_rows", client, worn, 0)
	svc.call("_apply_pack_rows", client, rows, true, STARTING_KIT.quick_ids(a_inv))
	_check("客户端权威快照覆盖开局镜像：33 格、6 槽、快捷栏一致",
		c_inv.backpack.cells.size() == 33 and c_inv.equipment.equipped_list().size() == 6
			and str(_rows(c_inv)) == str(_rows(a_inv))
			and str(_worn(c_inv)) == str(_worn(a_inv))
			and str(STARTING_KIT.quick_ids(c_inv)) == str(STARTING_KIT.quick_ids(a_inv)),
		"cells=%d used=%d worn=%d" % [c_inv.backpack.cells.size(),
			c_inv.backpack.used_count(), c_inv.equipment.equipped_list().size()])
	authority.queue_free()
	client.queue_free()
	svc.queue_free()
	await get_tree().process_frame


## 服务器快照比 `_cli_spawn` 早到时，客户端先暂存，等本人替身落地后
## 严格按「装备先、背包后」回放；否则 33 行会在 10 格基础包上被截断。
func _test_early_snapshot_replay() -> void:
	var svc: Node = NET_SERVICE_SCRIPT.new()
	svc.name = "StartingKitEarlyService"
	add_child(svc)
	svc.set("role", NetDefs.Role.CLIENT)
	var authority := _player(7)
	var a_inv := authority.get_inventory()
	STARTING_KIT.ensure(a_inv, "unit early authority")
	var rows: Array = svc.call("_inv_rows", a_inv)
	var worn: Array = svc.call("_equip_rows", a_inv)
	var quick: Array = STARTING_KIT.quick_ids(a_inv)
	NetSession.reset()
	NetSession.local_id = 7
	svc.set("_local_id", 7)
	# local_player() 此刻为 null：三份真实 RPC 入口的早到分支。
	svc.call("_cli_worn", [[7, worn, 0]])
	svc.call("_cli_pack", rows, quick)
	_check("权威快照早到时按本机 net_id 暂存而不丢包",
		not (svc.get("_pending_client_worn") as Dictionary).is_empty()
			and not (svc.get("_pending_client_pack") as Dictionary).is_empty(),
		"worn=%d pack=%d" % [worn.size(), rows.size()])
	var client := _player(7)
	svc.set("_avatars", {7: client})
	svc.call("_replay_pending_client_snapshot", client)
	var c_inv := client.get_inventory()
	_check("替身晚到后回放权威快照：33 格 / 6 槽 / 逐格一致",
		c_inv.backpack.cells.size() == 33 and c_inv.equipment.equipped_list().size() == 6
			and str(_rows(c_inv)) == str(_rows(a_inv))
			and str(_worn(c_inv)) == str(_worn(a_inv))
			and (svc.get("_pending_client_worn") as Dictionary).is_empty()
			and (svc.get("_pending_client_pack") as Dictionary).is_empty(),
		"cells=%d used=%d worn=%d" % [c_inv.backpack.cells.size(),
			c_inv.backpack.used_count(), c_inv.equipment.equipped_list().size()])
	NetSession.reset()
	authority.queue_free()
	client.queue_free()
	svc.queue_free()
	await get_tree().process_frame


## 早到包落到 `_cli_spawn` 的真实本机替身时，主场景初始化必须走同一条
## 补跑路径；这条断言盯住 main.gd 里「首次本机晚到」的判据不被改回旧逻辑。
func _test_early_snapshot_main_bootstrap() -> void:
	var file := FileAccess.open("res://games/duckov/scripts/main.gd", FileAccess.READ)
	var src: String = "" if file == null else file.get_as_text()
	if file != null:
		file.close()
	_check("首次本机晚到时 main.gd 仍会补跑一次性初始化",
		"var first_local := _player == null" in src
			and "first_local and _local_ready_for == 0" in src
			and "NetDefs.simulates(_net.role)" in src
			and "STARTING_KIT.ensure(inv" in src,
		"bytes=%d" % src.length())
	await get_tree().process_frame


func _test_negative_control() -> void:
	var inv := _holder()
	_check("有牙：未发放的空背包必须被判 FAIL",
		STARTING_KIT.is_empty(inv) and _count(inv, "wpn_m4") == 0
			and not bool(inv.get_meta(STARTING_KIT.KIT_META, false)))
	inv.queue_free()
