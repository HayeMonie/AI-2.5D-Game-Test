extends RefCounted
## BUG.24R ｜ 单机与联机共用同一份开局物品、装备与快捷栏绑定。
## 权威侧生成后由 NetService 的背包行 / 快捷栏行统一下发，客户端不再各自播种。
## BUG.41：首次入场必须有一套能立刻作战、又明显区别于死亡后低配复活的装备；
## `ensure()` 只在空账本里发放，重连 / 换队 / 60 秒快照恢复不会覆盖玩家搜刮所得。

const KIT_META := &"starting_kit_granted"
const SCRIPT := preload("res://games/duckov/scripts/starting_kit.gd")

const ROWS: Array = [
	["wpn_m4", 1], ["wpn_toz66", 1], ["wpn_butcher_knife", 1],
	["backpack_lv4", 1], ["armor_lv2", 1], ["helmet_lv2", 1],
	["ammo_ar_1", 150], ["ammo_sht_1", 40], ["ammo_smg_1", 120],
	["med_bandage", 3], ["med_medkit", 1], ["food_apple", 2],
	["drink_water", 2], ["mat_scrap", 6], ["cash", 500],
	["acc_muzzle_ar_sil_1", 1], ["acc_scope_4x", 1], ["acc_magazine_ar_cap_2", 1],
	["container_injection_bag", 1], ["key_groundzero_storage", 1],
]
const QUICK_IDS: Array = ["med_bandage", "med_medkit", "food_apple", "drink_water"]
const EQUIP_SLOTS: Array[int] = [
	ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
	ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.BACKPACK,
	ItemDefs.EquipSlot.ARMOR, ItemDefs.EquipSlot.HELMET,
]


## 首次出生专用：只有「背包空、装备空、还没打过发放标记」才播种。
## 掉线快照落回来的账本不会被清空，带标记的空背包（玩家把东西全丢了）也不会复领。
static func ensure(inv: InventoryComponent, tag := "") -> bool:
	if inv == null or inv.backpack == null or inv.equipment == null:
		return false
	if bool(inv.get_meta(KIT_META, false)) or not is_empty(inv):
		return false
	SCRIPT.seed(inv)
	inv.set_meta(KIT_META, true)
	var avatar := inv.get_parent()
	var raid := avatar.get_parent() if avatar != null else null
	if raid != null and raid.has_method("grant_map_starting_supplies"):
		raid.call("grant_map_starting_supplies", inv)
	print("[starting-kit] granted %s pack=%d worn=%d quick=%s" % [
		tag, inv.backpack.used_count(), inv.equipment.equipped_list().size(),
		str(quick_ids(inv))])
	return true


static func is_empty(inv: InventoryComponent) -> bool:
	if inv == null or inv.backpack == null or inv.equipment == null:
		return true
	if not inv.equipment.equipped_list().is_empty():
		return false
	var tool_ids := ["tool_jerrycan", "tool_jerrycan_octane", "tool_repair_kit",
		"tool_ammo_box"]
	var useful := 0
	for cell in inv.backpack.cells:
		var s := cell as ItemStack
		if s == null or s.is_empty() or s.data == null:
			continue
		if tool_ids.has(s.data.id):
			continue
		useful += 1
	if useful > 0:
		return false
	for s in inv.quick:
		if s is ItemStack and not (s as ItemStack).is_empty():
			return false
	return true


## 在一份空背包里播种；重复调用会先清空，保证权威侧与客户端镜像一致。
static func seed(inv: InventoryComponent) -> void:
	if inv == null or inv.backpack == null or inv.equipment == null:
		return
	clear(inv)
	var pack := ItemRegistry.item_by_id("backpack_lv4")
	if pack != null:
		inv.pickup(pack, 1)
		var pi := inv.backpack.first_index_of(pack)
		if pi >= 0:
			inv.equip_cell(pi, ItemDefs.EquipSlot.BACKPACK)
	for raw in ROWS:
		var row := raw as Array
		if str(row[0]) == "backpack_lv4":
			continue
		var item := ItemRegistry.item_by_id(str(row[0]))
		if item == null:
			push_warning("[starting-kit] 起始装备缺少物品 id=%s" % str(row[0]))
			continue
		inv.pickup(item, int(row[1]))
	ItemRegistry.ensure_loaded()
	for slot in EQUIP_SLOTS:
		for i in inv.backpack.cells.size():
			var s := inv.backpack.get_stack(i)
			if s == null or s.data == null:
				continue
			if inv.equipment.accepts(slot, s.data):
				inv.equip_cell(i, slot, true)
				break
	_ensure_quick(inv)
	for i in QUICK_IDS.size():
		var idx := _first_index_of_id(inv, str(QUICK_IDS[i]))
		if idx < 0:
			inv.quick[i] = null
			continue
		if idx != i:
			inv.backpack.swap(idx, i)
		# 直接绑定本地 ItemStack，不经过 assign_quick()：播种不该弹四条提示。
		inv.quick[i] = inv.backpack.get_stack(i)
	inv.backpack.changed.emit()
	inv.changed.emit()


static func clear(inv: InventoryComponent) -> void:
	if inv == null or inv.backpack == null:
		return
	for i in inv.backpack.cells.size():
		inv.backpack.cells[i] = null
	for slot in inv.equipment.slots.keys():
		inv.equipment.slots[slot] = null
	inv.backpack.changed.emit()
	inv.equipment.changed.emit()
	inv.quick.clear()
	inv.quick.resize(ItemDefs.QUICK_SLOTS)
	inv.containers.clear()


## 只序列化快捷栏绑定的物品 id；背包格与堆实例由 `_cli_pack` 覆盖后重新绑定。
static func quick_ids(inv: InventoryComponent) -> Array:
	var out: Array = []
	if inv == null:
		return out
	for i in ItemDefs.QUICK_SLOTS:
		var s: ItemStack = null
		if i < inv.quick.size():
			s = inv.quick[i] as ItemStack
		out.append("" if s == null or s.is_empty() or s.data == null else s.data.id)
	return out


## 权威背包行落地后按物品 id 把快捷栏绑定到本进程自己的 ItemStack。
static func apply_quick_ids(inv: InventoryComponent, ids: Array) -> void:
	if inv == null or inv.backpack == null:
		return
	_ensure_quick(inv)
	for i in ItemDefs.QUICK_SLOTS:
		var id := str(ids[i]) if i < ids.size() else ""
		inv.quick[i] = null
		if id == "":
			continue
		for cell in inv.backpack.cells:
			var s := cell as ItemStack
			if s != null and not s.is_empty() and s.data != null and s.data.id == id:
				inv.quick[i] = s
				break
	inv.changed.emit()


static func _ensure_quick(inv: InventoryComponent) -> void:
	if inv.quick.size() == ItemDefs.QUICK_SLOTS:
		return
	var old := inv.quick.duplicate()
	inv.quick.resize(ItemDefs.QUICK_SLOTS)
	for i in ItemDefs.QUICK_SLOTS:
		inv.quick[i] = old[i] if i < old.size() else null


static func _first_index_of_id(inv: InventoryComponent, id: String) -> int:
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s != null and not s.is_empty() and s.data != null and s.data.id == id:
			return i
	return -1
