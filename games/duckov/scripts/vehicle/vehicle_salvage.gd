extends Node3D
## 载具残骸拆解回收（乙线 V-38）：损毁的车变成一个能蹲下来摸的容器。
##
## 复用锈潮 S5 的尸体转手模式（`RustWreck` / `Corpse`）：
##   * 本节点实现 `SearchState` 的宿主协议（can_search / search_entries /
##     search_take / search_invalidated），计时 / 揭示 / 打断 / 拿取全走 `SearchState`，
##     玩家按 E 搜残骸的流程和尸体、废铁堆、世界箱子一模一样；
##   * **懒摇**：损毁那一刻只记快照（残油、剩余弹药、油料类型），第一次有人要摸才按
##     掉落表摇出内容；
##   * 被啃食者拆完（`Vehicle.consume()`）→ 内容清空、正在摸的人被踢开。
##
## 产出 = 掉落表（零件 / 维修包，按档位）+ 残油（剩余油量 × salvage_fuel_ratio，按整桶、
## 同类油桶）+ 剩余弹药（弹仓 + 散弹 + 弹槽箱数 × salvage_ammo_ratio，按整箱）。
## 后备箱里的货不在这里（L-26 车毁货物掉率是后勤线的事）。
##
## 挂成车身的子节点 `Salvage`，车本身已经在 "wreck" 组里（啃食者认那个），这里不重复进组。

const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuelX := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const SELF_PATH := "res://games/duckov/scripts/vehicle/vehicle_salvage.gd"

const NODE_NAME := "Salvage"
const SLOTS := 8
const COLUMNS := 4

## 掉落表：每档一组 [物品 id, 概率, 最少, 最多]。`tool_*` 走 VehicleItems 现造，
## 其余走 ItemRegistry（取不到就跳过这一行）。没配的档位用 _default。
const DROP_TABLE := {
	"_default": [["mat_scrap", 1.0, 1, 2], ["tool_repair_kit", 0.25, 1, 1]],
	"vehicle_moto": [["mat_scrap", 1.0, 1, 1], ["tool_repair_kit", 0.15, 1, 1]],
	"vehicle_sedan": [["mat_scrap", 1.0, 1, 2], ["tool_repair_kit", 0.25, 1, 1]],
	"vehicle_van": [["mat_scrap", 1.0, 2, 3], ["tool_repair_kit", 0.30, 1, 1]],
	"vehicle_pickup": [["mat_scrap", 1.0, 2, 3], ["tool_repair_kit", 0.30, 1, 1]],
	"vehicle_buggy": [["mat_scrap", 1.0, 1, 2], ["tool_repair_kit", 0.25, 1, 1]],
	"vehicle_apc": [["mat_scrap", 1.0, 3, 4], ["tool_repair_kit", 0.50, 1, 2]],
	"vehicle_multigunner": [["mat_scrap", 1.0, 2, 3], ["tool_repair_kit", 0.35, 1, 1]],
}

var vehicle: Node3D = null
var contents: Inventory = null
var search: SearchState = null
## 损毁那一刻的快照
var tier := ""
var fuel_left := 0.0
var fuel_kind := VehicleFuelX.REGULAR
var rounds_left := 0
var taken := false


# ---------------------------------------------------------------- 挂接（VehicleDamage 调）

## 损毁时挂一个回收点（幂等）。返回挂上的节点。
static func attach(v) -> Node3D:
	var old := host_of(v)
	if old != null:
		return old
	var h = (load(SELF_PATH) as GDScript).new()
	h.name = NODE_NAME
	h.vehicle = v
	h.tier = str(v.def_id)
	h.fuel_left = maxf(float(v.fuel), 0.0)
	h.fuel_kind = str(v.fuel_type)
	h.rounds_left = int(v._hp_ammo) + VehicleCargoX.reserve_rounds(v)
	v.add_child(h)
	return h


static func host_of(v) -> Node3D:
	if v == null or not is_instance_valid(v):
		return null
	return v.get_node_or_null(NODE_NAME) as Node3D


## 啃食者拆完：东西随残骸一起没了，正在摸的人被踢开
static func clear(v) -> void:
	var h = host_of(v)
	if h != null:
		h.consume()


func _ready() -> void:
	search = SearchState.new()
	search.name = "SearchState"
	add_child(search)
	search.setup(self, "%s残骸" % VehicleDefs.def_name(tier), SearchState.TIME_WRECK, COLUMNS, SLOTS)


func consume() -> void:
	if taken:
		return
	taken = true
	if contents != null:
		for i in contents.cells.size():
			if contents.get_stack(i) != null:
				contents.remove_at(i)
	if search != null:
		search.abort()


# ---------------------------------------------------------------- 搜索（S6 · SearchState 宿主协议）

func can_search() -> bool:
	return not taken


func search_grid_inventory() -> Inventory:
	return contents


func search_entries() -> Array[ItemStack]:
	var inv := salvage_contents()
	var out: Array[ItemStack] = []
	for i in inv.cells.size():
		var s := inv.get_stack(i)
		if s != null and not s.is_empty():
			out.append(s)
	return out


## 拿走第 index 件（index 对的是 `search_entries()` 的顺序）—— 照抄 RustWreck 的转手写法
func search_take(index: int, comp: InventoryComponent) -> bool:
	var inv := salvage_contents()
	var cell := -1
	var seen := 0
	for i in inv.cells.size():
		var s := inv.get_stack(i)
		if s == null or s.is_empty():
			continue
		if seen == index:
			cell = i
			break
		seen += 1
	if cell < 0 or comp == null:
		return false
	var st := inv.get_stack(cell)
	if st == null or st.is_empty() or st.data == null:
		return false
	var moved := ItemStack.new(st.data, st.count)
	moved.durability = st.durability
	moved.durability_loss = st.durability_loss
	if not comp.pickup_stack(moved):
		return false
	inv.remove_at(cell)
	return true


func search_invalidated() -> bool:
	return not is_instance_valid(self) or taken


# ---------------------------------------------------------------- 掉落表

## 懒摇：第一次要摸才摇，之后一直复用这堆东西
func salvage_contents() -> Inventory:
	if contents != null:
		return contents
	contents = Inventory.new(SLOTS, COLUMNS)
	contents.display_name = "%s残骸" % VehicleDefs.def_name(tier)
	if taken:
		return contents
	for row in table_for(tier):
		var r := row as Array
		if randf() > float(r[1]):
			continue
		var n := randi_range(int(r[2]), int(r[3]))
		var data := item_data(str(r[0]))
		if data != null and n > 0:
			VehicleItems.add_to(contents, data, n)
	var cans := fuel_cans(tier, fuel_left)
	if cans > 0:
		VehicleItems.add_to(contents, VehicleItems.by_id(VehicleFuelX.can_id(fuel_kind)), cans)
	var boxes := ammo_boxes(tier, rounds_left)
	if boxes > 0:
		VehicleItems.add_to(contents, VehicleItems.ammo_box(), boxes)
	return contents


static func table_for(tier_id: String) -> Array:
	return DROP_TABLE.get(tier_id, DROP_TABLE["_default"]) as Array


## 残油 → 整桶数：floor(剩余油量 × salvage_fuel_ratio / 每桶油量)
static func fuel_cans(tier_id: String, fuel: float) -> int:
	var f := maxf(fuel, 0.0) * VehiclePartsX.num("salvage_fuel_ratio", tier_id)
	return int(floorf(f / VehicleDefs.JERRYCAN_FUEL + 0.0001))


## 剩余弹药 → 整箱数：floor(剩余发数 × salvage_ammo_ratio / 每箱发数)
static func ammo_boxes(tier_id: String, rounds: int) -> int:
	var r := float(maxi(rounds, 0)) * VehiclePartsX.num("salvage_ammo_ratio", tier_id)
	return int(floorf(r / float(VehicleDefs.AMMO_BOX_ROUNDS) + 0.0001))


static func item_data(id: String) -> ItemData:
	var d := VehicleItems.by_id(id)
	if d != null:
		return d
	return ItemRegistry.item_by_id(id)
