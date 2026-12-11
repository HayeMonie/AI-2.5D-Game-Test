class_name LogiItems
extends RefCounted
## 后勤物资 <-> 背包物品 的换算层。
##
## 后勤账本里记的是**单位数**（float，允许 0.4 批这种零头），背包里放的是
## **整数个物品**。这一层负责两头对齐：
##   - `data_for(kind)`：某种物资对应哪个 ItemData；
##   - `count_of/add_to/consume/room_for`：按 id 搬物品。
##
## 三种成品直接沿用载具补给品（弹药箱 / 维修包 / 油桶），于是"后勤背的一箱弹药"
## 和"给车补弹的那箱弹药"是同一个东西，不用两套油桶。能源块是这套里唯一新增的
## （能源区供能的便携形态），精核则是新的材料（能源区残骸里剥出来的核心碎片）。
##
## 走 `VehicleItems` 那套按 `ItemData.id` 认物品的做法，**不按 resource_path**——
## 现造的物品没有资源路径，按路径比对会把整包补给品互相认错。

const ID_CORE := "mat_refined_core"
const ID_ENERGY := "tool_energy_cell"


## 物资 -> ItemData。取不到给 null（调用方自己判空，别拿 null 去塞背包）。
static func data_for(kind: String) -> ItemData:
	match kind:
		"fuel":
			return VehicleItems.jerrycan()
		"repair":
			return VehicleItems.repair_kit()
		"ammo":
			return VehicleItems.ammo_box()
		"energy":
			return energy_cell()
		"log":
			return material_item("mat_log", "原木", "伐下来的原木，锯木厂能开成木板。",
				Color(0.44, 0.31, 0.19), "木", 9.0, 90, 2)
		"ore":
			return material_item("mat_ore", "矿石", "从残骸里敲下的矿石，冶炼厂能烧成锭。",
				Color(0.40, 0.41, 0.45), "矿", 11.0, 140, 2)
		"plank":
			return material_item("mat_plank", "木板", "锯好的木板，装配厂的原料之一。",
				Color(0.66, 0.51, 0.30), "板", 6.0, 210, 3)
		"ingot":
			return material_item("mat_ingot", "金属锭", "冶炼出来的金属锭，装配厂的原料之一。",
				Color(0.62, 0.65, 0.70), "锭", 8.0, 300, 2)
		"part":
			return material_item("mat_part", "零件", "木板 + 锭装出来的成品零件，全链终点。",
				Color(0.78, 0.68, 0.32), "件", 5.0, 620, 3)
	var id := LogiDefs.item_id(kind)
	if id == "":
		return null
	return ItemRegistry.item_by_id(id)


## 能源块：精炼过的核心能量块，据点和车载电池都吃这个。
## 现造（和载具三件套一个路子），不入战利品池，只由后勤产出。
static func energy_cell() -> ItemData:
	var d := ItemData.new()
	d.id = ID_ENERGY
	d.display_name = "能源块"
	d.description = "精炼过的核心能量块，能直接塞进据点或车载电池里。"
	d.category = ItemDefs.Category.OTHER
	d.quality = ItemDefs.Quality.COMMON
	d.max_stack = 2
	d.weight = 6.0
	d.value = 460
	d.icon_color = Color(0.40, 0.72, 0.86)
	d.icon_text = "能"
	d.use_time = 0.0
	return d


## S9 加工链的五种材料（log / ore / plank / ingot / part）。
## 和 `energy_cell()` 一样**现造**：只由后勤产出 / 消耗，不入战利品池，
## 所以不必去动 `ItemRegistry` 的生成器（那张表是"能搜到什么"，不是"链上有什么"）。
## 认物品一律按 `ItemData.id`，不是按资源路径——现造的物品没有路径。
static func material_item(id: String, name: String, desc: String, color: Color,
		ch: String, weight: float, value: int, stack: int) -> ItemData:
	var d := ItemData.new()
	d.id = id
	d.display_name = name
	d.description = desc
	d.category = ItemDefs.Category.OTHER
	d.quality = ItemDefs.Quality.COMMON
	d.max_stack = stack
	d.weight = weight
	d.value = value
	d.icon_color = color
	d.icon_text = ch
	d.use_time = 0.0
	return d


# ---------------------------------------------------------------- 背包操作

## 背包里有几个这种物资。
static func count_of(inv: Inventory, kind: String) -> int:
	var d := data_for(kind)
	if inv == null or d == null:
		return 0
	var n := 0
	for c in inv.cells:
		var s := c as ItemStack
		if s == null or s.is_empty() or s.data == null or s.data.id != d.id:
			continue
		n += s.count
	return n


## 往背包里塞 n 个这种物资，返回塞不下的部分（0 = 全塞进去了）。
static func add_to(inv: Inventory, kind: String, amount: int) -> int:
	return VehicleItems.add_to(inv, data_for(kind), amount)


## 从背包吃掉 n 个这种物资，返回实际吃掉的数量。
static func consume(inv: Inventory, kind: String, amount: int) -> int:
	var d := data_for(kind)
	if d == null:
		return 0
	return VehicleItems.consume_id(inv, d.id, amount)


## 这种物资在背包里还能再塞几个（只看堆叠上限，不看负重）。
static func room_for(inv: Inventory, kind: String) -> int:
	var d := data_for(kind)
	if inv == null or d == null:
		return 0
	var free_cells := 0
	var room := 0
	for c in inv.cells:
		var s := c as ItemStack
		if s == null or s.is_empty():
			free_cells += 1
			continue
		if s.data != null and s.data.id == d.id:
			room += s.room()
	return room + free_cells * d.max_stack


## 角色身上的背包（优先 InventoryComponent.backpack，没有就退回 inventory 属性）。
static func pack_of(player: Node) -> Inventory:
	return VehicleItems.pack_of(player)
