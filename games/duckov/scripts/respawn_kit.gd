extends RefCounted
## SYS.12 / S-92、S-93 ｜ 完整死亡并落地后的一次性基础装备。
##
## 与 `StartingKit`（首次入场 / 晚加入）分开：复活套件是低配、可立即作战的
## 一套补给；背包里原有物品、金币和已穿装备一律保留，只补齐空槽与消耗品。
## 发放与快照都只由权威侧执行，客户端按行覆盖本地镜像。

const ROWS: Array = [
	["wpn_ak47", 1], ["wpn_butcher_knife", 1],
	["backpack_lv1", 1], ["armor_lv1", 1], ["helmet_lv1", 1],
	["ammo_ar_1", 300], ["med_bandage", 3], ["med_medkit", 1],
]
## 槽位 → 物品 ID。空槽才穿，已有装备不替换、不清空。
const EQUIP_IDS: Dictionary = {
	ItemDefs.EquipSlot.PRIMARY: "wpn_ak47",
	ItemDefs.EquipSlot.MELEE: "wpn_butcher_knife",
	ItemDefs.EquipSlot.BACKPACK: "backpack_lv1",
	ItemDefs.EquipSlot.ARMOR: "armor_lv1",
	ItemDefs.EquipSlot.HELMET: "helmet_lv1",
}
const QUICK_IDS: Array = ["med_bandage", "med_medkit", "food_apple", "drink_water"]
const SNAPSHOT_PREFIX := "[sys12-kit]"


## 权威侧一次性发放。返回 {issued, missing, short, equip_worn, tx} 供日志与断言。
## tx 是本次发放的单调序号；调用方必须把同一序号连同行快照一起下发给客户端。
static func issue(inv: InventoryComponent, tx: int = 1) -> Dictionary:
	var out := {"issued": 0, "missing": [], "short": [], "equip_worn": 0, "tx": tx}
	if inv == null or inv.backpack == null or inv.equipment == null:
		out["short"] = ROWS.duplicate(true)
		return out
	ItemRegistry.ensure_loaded()
	# 背包空槽优先：先穿上复活包，后续 300 发弹药才能按 max_stack 分两摞入包。
	for slot in EQUIP_IDS:
		if not inv.equipment.is_empty(int(slot)):
			continue
		var equip_data := ItemRegistry.item_by_id(str(EQUIP_IDS[slot]))
		if equip_data == null or not inv.equipment.accepts(int(slot), equip_data):
			continue
		inv.equipment.equip(int(slot), ItemStack.new(equip_data, 1))
		out["equip_worn"] = int(out["equip_worn"]) + 1
	for raw in ROWS:
		var row := raw as Array
		var id := str(row[0])
		var want := int(row[1])
		var data := ItemRegistry.item_by_id(id)
		if data == null:
			(out["missing"] as Array).append(id)
			continue
		# 清单里的装备若已成功穿上，就不再往背包里放第二件。
		if _already_worn(inv, id, out):
			continue
		var left := _give_amount(inv, data, want)
		out["issued"] = int(out["issued"]) + want - left
		if left > 0:
			(out["short"] as Array).append([id, left])
	_rebind_quick(inv)
	inv.backpack.changed.emit()
	inv.equipment.changed.emit()
	inv.changed.emit()
	return out


## 沿用 GM 面板 `_give_amount` 的分批方式：每次最多塞 max_stack，直到入完或背包满。
## `Inventory.add()` 已经会填满多格；这里额外分批用于验证超堆叠数量不会只进一摞。
static func _give_amount(inv: InventoryComponent, data: ItemData, amount: int) -> int:
	if data == null or amount <= 0:
		return maxi(amount, 0)
	var left := amount
	var guard := 0
	while left > 0 and guard < 512:
		var batch := mini(left, maxi(data.max_stack, 1))
		var after := inv.pickup(data, batch)
		if after >= batch:
			break
		left -= batch - after
		guard += 1
	return left


static func _already_worn(inv: InventoryComponent, id: String, out: Dictionary) -> bool:
	for slot in EQUIP_IDS:
		if str(EQUIP_IDS[slot]) != id:
			continue
		var worn := inv.equipment.get_stack(int(slot))
		if worn != null and not worn.is_empty() and worn.data != null \
				and worn.data.id == id:
			out["issued"] = int(out["issued"]) + 1
			return true
	return false


## 快捷栏按本进程的 ItemStack 引用重绑；已有绑定只补空位，不挪玩家自己摆好的格子。
static func _rebind_quick(inv: InventoryComponent) -> void:
	if inv.quick.size() != ItemDefs.QUICK_SLOTS:
		var old := inv.quick.duplicate()
		inv.quick.resize(ItemDefs.QUICK_SLOTS)
		for i in ItemDefs.QUICK_SLOTS:
			inv.quick[i] = old[i] if i < old.size() else null
	for i in ItemDefs.QUICK_SLOTS:
		var bound := inv.quick[i] as ItemStack
		if bound != null and not bound.is_empty() and bound.data != null \
				and _stack_in_backpack(inv, bound):
			continue
		inv.quick[i] = null
		if i >= QUICK_IDS.size() or str(QUICK_IDS[i]) == "":
			continue
		for cell in inv.backpack.cells:
			var s := cell as ItemStack
			if s != null and not s.is_empty() and s.data != null \
					and s.data.id == str(QUICK_IDS[i]):
				inv.quick[i] = s
				break


static func _stack_in_backpack(inv: InventoryComponent, target: ItemStack) -> bool:
	for cell in inv.backpack.cells:
		if cell == target:
			return true
	return false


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


## 客户端按权威序号应用全量背包 / 装备 / 快捷栏。重复包或旧包直接丢弃。
## 权威侧把同一个 tx 对应的背包 / 装备 / 快捷栏行打成一份可靠包。
## `inventory_rows` / `equipment_rows` 由 NetService 现成的权威序列化器生成。
static func authority_rows(inv: InventoryComponent, tx: int,
		inventory_rows: Array, equipment_rows: Array) -> Dictionary:
	return {
		"tx": tx,
		"pack": inventory_rows,
		"worn": equipment_rows,
		"quick": quick_ids(inv),
	}


## 客户端只按 tx 增量应用整份权威账本；重发 / 乱序旧包不产生第二次发放。
## 返回是否真的落地，便于日志与断言区分「收到」和「应用」。
static func apply_snapshot(inv: InventoryComponent, snap: Dictionary,
		last_tx: int) -> bool:
	var tx := int(snap.get("tx", 0))
	if inv == null or inv.backpack == null or inv.equipment == null or tx <= last_tx:
		return false
	var rows := snap.get("pack", []) as Array
	var worn := snap.get("worn", []) as Array
	var cells := inv.backpack.cells
	# 先落装备，让复活包的容量加成先生效；再按格覆盖背包，最后按本进程
	# 的 ItemStack 重绑快捷栏。三者都来自同一个 tx，不各自拼接增量。
	for key in inv.equipment.slots.keys():
		inv.equipment.slots[key] = null
	for raw in worn:
		var w := raw as Array
		if w == null or w.size() < 5:
			continue
		var d := ItemRegistry.item_by_id(str(w[1]))
		if d == null or not inv.equipment.accepts(int(w[0]), d):
			continue
		var es := ItemStack.new(d, maxi(int(w[2]), 1))
		es.durability = float(w[3])
		es.generation = int(w[4])
		inv.equipment.slots[int(w[0])] = es
	for i in cells.size():
		cells[i] = null
	for i in mini(rows.size(), cells.size()):
		var row: Variant = rows[i]
		if row == null:
			continue
		var r := row as Array
		if r == null or r.size() < 4:
			continue
		var data := ItemRegistry.item_by_id(str(r[0]))
		if data == null:
			continue
		var s := ItemStack.new(data, maxi(int(r[1]), 1))
		s.durability = float(r[2])
		s.generation = int(r[3])
		cells[i] = s
	_rebind_from_ids(inv, snap.get("quick", []) as Array)
	inv.backpack.changed.emit()
	inv.equipment.changed.emit()
	inv.changed.emit()
	print("%s applied tx=%d pack=%d worn=%d" % [SNAPSHOT_PREFIX, tx,
		rows.size(), worn.size()])
	return true


static func _rebind_from_ids(inv: InventoryComponent, quick: Array) -> void:
	if inv.quick.size() != ItemDefs.QUICK_SLOTS:
		inv.quick.resize(ItemDefs.QUICK_SLOTS)
	for i in ItemDefs.QUICK_SLOTS:
		inv.quick[i] = null
		var id := str(quick[i]) if i < quick.size() else ""
		if id == "":
			continue
		for cell in inv.backpack.cells:
			var s := cell as ItemStack
			if s != null and not s.is_empty() and s.data != null and s.data.id == id:
				inv.quick[i] = s
				break
