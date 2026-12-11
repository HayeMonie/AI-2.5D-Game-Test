class_name VehicleItems
extends RefCounted
## 载具补给品：油桶 / 维修包 / 弹药箱。
## origin 里是 ITEM_META 里的 tool_jerrycan(50 油) / tool_repair_kit(40 耐久) /
## tool_ammo_box(33003)，这里用 ItemData 现造，数值与 VehicleDefs 的补给常量同源。

const ID_JERRYCAN := "tool_jerrycan"
## V-34 ｜ 高辛烷油桶：和普通油桶不能混加（换油得先抽干，见 `VehicleFuel`）
const ID_JERRYCAN_OCTANE := "tool_jerrycan_octane"
const ID_REPAIR_KIT := "tool_repair_kit"
const ID_AMMO_BOX := "tool_ammo_box"


static func _item(id: String, name_: String, desc: String, color: Color, mark: String,
		max_stack: int, weight: float, value: int) -> ItemData:
	var d := ItemData.new()
	d.id = id
	d.display_name = name_
	d.description = desc
	d.category = ItemDefs.Category.OTHER
	d.quality = ItemDefs.Quality.COMMON
	d.max_stack = max_stack
	d.weight = weight
	d.value = value
	d.icon_color = color
	d.icon_text = mark
	d.use_time = 0.0
	return d


static func jerrycan() -> ItemData:
	return _item(ID_JERRYCAN, "油桶", "给载具加 %.0f 点油（读条 %.0f 秒，移动 / 受击会打断）" % [
		VehicleDefs.JERRYCAN_FUEL, VehicleDefs.REFUEL_TIME],
		Color(0.85, 0.62, 0.22), "油", 3, 4.0, 320)


static func jerrycan_octane() -> ItemData:
	return _item(ID_JERRYCAN_OCTANE, "高辛烷油桶",
		"给载具加 %.0f 点高辛烷燃油（极速、加速更高，但更费油）。和普通燃油不能混加，换油要先抽干" \
		% VehicleDefs.JERRYCAN_FUEL, Color(0.92, 0.36, 0.22), "辛", 3, 4.0, 520)


## 按 id 现造补给品（残骸回收 / 抽油回桶用）；不认识的 id 返回 null
static func by_id(id: String) -> ItemData:
	match id:
		ID_JERRYCAN:
			return jerrycan()
		ID_JERRYCAN_OCTANE:
			return jerrycan_octane()
		ID_REPAIR_KIT:
			return repair_kit()
		ID_AMMO_BOX:
			return ammo_box()
	return null


static func repair_kit() -> ItemData:
	return _item(ID_REPAIR_KIT, "维修包", "给载具修 %.0f 点耐久（读条 %.0f 秒）" % [
		VehicleDefs.REPAIR_KIT_HP, VehicleDefs.REPAIR_TIME],
		Color(0.55, 0.72, 0.55), "修", 2, 5.0, 420)


static func ammo_box() -> ItemData:
	return _item(ID_AMMO_BOX, "弹药箱", "给车载挂点补 %d 发（读条 %.0f 秒）" % [
		VehicleDefs.AMMO_BOX_ROUNDS, VehicleDefs.REARM_TIME],
		Color(0.72, 0.66, 0.42), "弹", 2, 6.0, 500)


## 开局随身带一套，方便直接试后备箱和补给
static func stock(inv: Inventory) -> void:
	if inv == null:
		return
	add_to(inv, jerrycan(), 2)
	add_to(inv, jerrycan_octane(), 1)
	add_to(inv, repair_kit(), 1)
	add_to(inv, ammo_box(), 1)


# ---------------------------------------------------------------- 背包操作
## Inventory 自带的 add / consume 是按 `resource_path` 认物品的，而这三种补给品
## 是代码里现造的（没有资源路径），会互相认错。这里统一按 `ItemData.id` 走。

static func add_to(inv: Inventory, data: ItemData, amount: int) -> int:
	if inv == null or data == null or amount <= 0:
		return 0
	var left := amount
	for i in inv.cells.size():
		if left <= 0:
			break
		var s := inv.cells[i] as ItemStack
		if s == null or s.is_empty() or s.data == null or s.data.id != data.id:
			continue
		left = s.merge_amount(left)
	for i in inv.cells.size():
		if left <= 0:
			break
		var cur := inv.cells[i] as ItemStack
		if cur != null and not cur.is_empty():
			continue
		var room := mini(left, data.max_stack)
		inv.cells[i] = ItemStack.new(data, room)
		left -= room
	return left


## 从背包吃掉 n 个指定 id 的物品，返回实际吃掉的数量。
static func consume_id(inv: Inventory, item_id: String, amount: int) -> int:
	if inv == null or amount <= 0:
		return 0
	var left := amount
	for i in inv.cells.size():
		if left <= 0:
			break
		var s := inv.cells[i] as ItemStack
		if s == null or s.is_empty() or s.data == null or s.data.id != item_id:
			continue
		left -= s.take_amount(left)
		if s.is_empty():
			inv.cells[i] = null
	return amount - left


## 找一个空格子号（没空格返回 -1）。
static func free_cell(inv: Inventory) -> int:
	if inv == null:
		return -1
	for i in inv.cells.size():
		var s := inv.cells[i] as ItemStack
		if s == null or s.is_empty():
			return i
	return -1


## 载具系统眼里的"背包"：优先用角色身上的 InventoryComponent.backpack，
## 没有这套组件时退回 `inventory` 属性（测试替身 / 还没接组件的时候）。
static func pack_of(player: Node) -> Inventory:
	if player == null:
		return null
	if player.has_method("get_inventory"):
		var comp: Node = player.get_inventory() as Node
		if comp != null:
			var pack := comp.get("backpack") as Inventory
			if pack != null:
				return pack
	var own := player.get("inventory") as Inventory
	return own
