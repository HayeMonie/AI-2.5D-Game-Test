class_name LogiItemsV2
extends RefCounted
## 后勤 v2 的物资 <-> 背包物品 换算层。
##
## 和 v1 `LogiItems` 干同样的活，但**不 import 任何 v1 `logi_*`**（L-38 的隔离要求）：
## 背包那套一律走 `VehicleItems`（按 `ItemData.id` 认物品，不按资源路径），
## 物品目录走 `ItemRegistry`。
##
## 六个**新物品不在 `data/items/` 落 .tres**，而是运行时现造 —— 因为
## `tools/gen_item_data.gd:405-413` 重跑会把整个 `data/items` 清空重写，
## 手搓的资源文件会被静默冲掉。现造的物品没有资源路径，所以认物品一律按 id。
## 已知的旧物品（`mat_scrap` / `mat_ore` / `mat_ingot` / `tool_*`）优先走目录，
## 这样它们能被搜到 / 能入战利品池；只有 v2 新增的才现造。

const ID_COAL := "mat_coal"
const ID_BMATS := "mat_bmats"
const ID_COKE := "mat_coke"
const ID_SHIRT := "tool_soldier_supplies"
const ID_SLEDGE := "tool_sledge"
## 目录里查不到、必须现造的（v1 `LogiItems` 现造的那几个也在这里重做一遍，
## 因为 v2 不许 import v1）
const ID_ORE := "mat_ore"
const ID_INGOT := "mat_ingot"
const ID_SCRAP := "mat_scrap"
const ID_CORE := "mat_refined_core"
const ID_ENERGY := "tool_energy_cell"
## 补给箱专用物品。**故意不用** VehicleItems 的 tool_ammo_box / jerrycan：
## 那些是已开箱的单件补给，能直接给车加油/补弹；后勤出厂箱必须先在 depot 开箱。
const ID_CRATE_PREFIX := "crate_"

const NEW_IDS: Array[String] = [ID_COAL, ID_BMATS, ID_COKE, ID_SHIRT, ID_SLEDGE,
	ID_ORE, ID_INGOT, ID_SCRAP, ID_CORE, ID_ENERGY]


## 物资 -> ItemData。目录里有的走目录，没有的现造。
static func data_for(kind: String) -> ItemData:
	if LogiMats.is_supply(kind):
		return _crate_item(kind)
	var id := LogiMats.item_id(kind)
	if id == "":
		return null
	var found := ItemRegistry.item_by_id(id)
	if found != null:
		return found
	return _new_item(id)


## 已开箱的单件补给（车载补给 / 未来消耗用）。普通背包里多数仍是封箱。
static func unit_for(kind: String) -> ItemData:
	match kind:
		"ammo":
			return VehicleItems.ammo_box()
		"repair":
			return VehicleItems.repair_kit()
		"fuel":
			return VehicleItems.jerrycan()
	if LogiMats.is_supply(kind):
		var id := LogiMats.item_id(kind)
		var found := ItemRegistry.item_by_id(id)
		if found != null:
			return found
		return _new_item(id)
	return data_for(kind)


static func crate_id(kind: String) -> String:
	return ID_CRATE_PREFIX + str(kind) if LogiMats.is_supply(kind) else LogiMats.item_id(kind)


static func kind_for_item_id(item_id: String) -> String:
	if item_id.begins_with(ID_CRATE_PREFIX):
		var k := item_id.trim_prefix(ID_CRATE_PREFIX)
		return k if LogiMats.KINDS.has(k) else ""
	for k in LogiMats.KINDS:
		if LogiMats.item_id(str(k)) == item_id:
			return str(k)
	return ""


static func _crate_item(kind: String) -> ItemData:
	var cs := maxi(LogiMats.crate_size(kind), 1)
	var base := kind_name_text(kind)
	return _def(crate_id(kind), "%s（封箱）" % base,
		"一整箱 %s，%d 单位。只能在仓库/工厂开箱。" % [base, cs],
		Color(0.78, 0.63, 0.25), "箱", 1,
		LogiMats.crate_weight(kind), 40)


static func kind_name_text(kind: String) -> String:
	return LogiMats.kind_name(kind)


## 大锤工具（L-04 的门槛道具）
static func sledge() -> ItemData:
	var found := ItemRegistry.item_by_id(ID_SLEDGE)
	return found if found != null else _new_item(ID_SLEDGE)


static func _new_item(id: String) -> ItemData:
	match id:
		ID_COAL:
			return _def(id, "煤炭", "块煤，精炼厂能烧成焦炭，燃油线的前置。",
				Color(0.20, 0.20, 0.23), "煤", 20, 0.8, 60)
		ID_BMATS:
			return _def(id, "建材", "最通用的材料，弹药箱 / 维修件 / shirt 都吃它。",
				Color(0.70, 0.66, 0.52), "建", 20, 0.8, 120)
		ID_COKE:
			return _def(id, "焦炭", "煤炼出来的焦炭，燃油线的原料。",
				Color(0.32, 0.30, 0.32), "焦", 20, 1.2, 180)
		ID_SHIRT:
			return _def(id, "兵员补给", "一份兵员补给就是在这个基地的一次重生权。",
				Color(0.82, 0.78, 0.62), "兵", 5, 0.6, 260)
		ID_SLEDGE:
			return _def(id, "大锤", "挖矿石 / 精核要用的家伙，徒手挖不动。",
				Color(0.55, 0.55, 0.58), "锤", 1, 6.0, 420)
		ID_ORE:
			return _def(id, "矿石", "矿区敲下来的矿石，精炼厂能烧成锭。",
				Color(0.40, 0.41, 0.45), "矿", 20, 1.0, 140)
		ID_INGOT:
			return _def(id, "金属锭", "矿石炼出来的锭，维修件要吃它。",
				Color(0.62, 0.65, 0.70), "锭", 20, 2.0, 300)
		ID_SCRAP:
			return _def(id, "锈料", "设备残骸上剥下来的锈料，最通用的原料。",
				Color(0.66, 0.42, 0.24), "锈", 20, 0.8, 60)
		ID_CORE:
			return _def(id, "精核", "能源区设施里抠出来的核心碎片。",
				Color(0.30, 0.55, 0.62), "核", 20, 1.0, 500)
		ID_ENERGY:
			return _def(id, "能源块", "精炼过的核心能量块，基地和车载电池都吃它。",
				Color(0.40, 0.72, 0.86), "能", 20, 1.2, 460)
	return null


static func _def(id: String, name_: String, desc: String, color: Color, ch: String,
		stack: int, weight: float, value: int) -> ItemData:
	var d := ItemData.new()
	d.id = id
	d.display_name = name_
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

static func pack_of(player: Node) -> Inventory:
	return VehicleItems.pack_of(player)


static func count_of(inv: Inventory, kind: String) -> int:
	var d := data_for(kind)
	if inv == null or d == null:
		return 0
	var n := _count_id(inv, d.id)
	if LogiMats.is_supply(kind):
		return n * maxi(LogiMats.crate_size(kind), 1)
	return n


static func count_crate_item(inv: Inventory, kind: String) -> int:
	return _count_id(inv, crate_id(kind))


static func count_item(inv: Inventory, item_id: String) -> int:
	return _count_id(inv, item_id)


static func _count_id(inv: Inventory, item_id: String) -> int:
	if inv == null or item_id == "":
		return 0
	var n := 0
	for c in inv.cells:
		var s := c as ItemStack
		if s == null or s.is_empty() or s.data == null or s.data.id != item_id:
			continue
		n += s.count
	return n


## 往背包塞 n 个这种物资，返回塞不下的部分（0 = 全塞进去了）
static func add_to(inv: Inventory, kind: String, amount: int) -> int:
	if inv == null or amount <= 0:
		return 0
	var left := amount
	if LogiMats.is_supply(kind):
		var cs := maxi(LogiMats.crate_size(kind), 1)
		var boxes := int(floor(float(left) / float(cs)))
		var d := data_for(kind)
		for _i in boxes:
			var put := VehicleItems.add_to(inv, d, 1)
			if put > 0:
				break
			left -= cs
		return left
	return VehicleItems.add_to(inv, data_for(kind), amount)


## 从背包吃掉 n 个，返回实际吃掉的数量
static func consume(inv: Inventory, kind: String, amount: int) -> int:
	var d := data_for(kind)
	if d == null:
		return 0
	if LogiMats.is_supply(kind):
		var cs := maxi(LogiMats.crate_size(kind), 1)
		var boxes := int(ceil(float(amount) / float(cs)))
		var have := count_crate_item(inv, kind)
		var take := mini(boxes, have)
		if take <= 0:
			return 0
		return take * cs if VehicleItems.consume_id(inv, d.id, take) == take else 0
	return VehicleItems.consume_id(inv, d.id, amount)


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
	if LogiMats.is_supply(kind):
		var cs := maxi(LogiMats.crate_size(kind), 1)
		return room + free_cells * cs
	return room + free_cells * d.max_stack


## depot / factory 开箱。 crane=false 是无吊装的人力口径：3 倍耗时、5% 损耗。
static func open_crate(kind: String, boxes: int, crane := true) -> Dictionary:
	var cs := maxi(LogiMats.crate_size(kind), 1)
	var units := boxes * cs
	if units <= 0:
		return {"ok": false, "units": 0, "why": "没有可开箱"}
	if not crane:
		units = int(floor(float(units) * 0.95))
	return {"ok": true, "units": units, "crane": crane,
		"seconds": (1.0 if crane else 3.0)}


## 面板用的实际换物：crate 物品 → 单件补给物品。失败时箱和单位都还原。
static func open_crate_item(inv: Inventory, kind: String, boxes: int) -> Dictionary:
	var res := open_crate(kind, boxes, true)
	if not bool(res.get("ok", false)):
		return res
	var got := mini(boxes, count_crate_item(inv, kind))
	if got <= 0:
		res["ok"] = false
		res["why"] = "背包里没有封箱"
		res["units"] = 0
		return res
	var cs := maxi(LogiMats.crate_size(kind), 1)
	var unit_count := got * cs
	if consume_crate_item(inv, kind, got) < got:
		res["ok"] = false
		res["units"] = 0
		res["why"] = "开箱失败"
		return res
	var left := VehicleItems.add_to(inv, unit_for(kind), unit_count)
	var opened := unit_count - left
	if left > 0:
		VehicleItems.add_to(inv, data_for(kind), ceili(left / float(cs)))
		opened -= left
	res["units"] = opened
	res["crates"] = got
	return res


static func consume_crate_item(inv: Inventory, kind: String, boxes: int) -> int:
	var d := data_for(kind)
	if d == null:
		return 0
	return VehicleItems.consume_id(inv, d.id, boxes)


static func count_unit_item(inv: Inventory, kind: String) -> int:
	var d := unit_for(kind)
	if inv == null or d == null:
		return 0
	return _count_id(inv, d.id)


## 把散的单件补给重新封成箱；只在 depot / factory 面板调用。
static func pack_unit_item(inv: Inventory, kind: String, boxes: int) -> Dictionary:
	var cs := maxi(LogiMats.crate_size(kind), 1)
	var units := maxi(boxes, 0) * cs
	var res := {"ok": false, "boxes": 0, "units": 0, "why": ""}
	if units <= 0 or count_unit_item(inv, kind) < units:
		res["why"] = "单件补给不足一箱"
		return res
	if VehicleItems.consume_id(inv, unit_for(kind).id, units) < units:
		res["why"] = "封箱失败"
		return res
	var left := VehicleItems.add_to(inv, data_for(kind), boxes)
	var packed := boxes - left
	if left > 0:
		VehicleItems.add_to(inv, unit_for(kind), left * cs)
	res["ok"] = packed > 0
	res["boxes"] = packed
	res["units"] = packed * cs
	res["why"] = "背包放不下" if packed <= 0 else ""
	return res


# ---------------------------------------------------------------- 工具门槛（L-04）

## 背包里有没有挖这种物资要的工具。免工具的物资恒 true。
static func has_tool(inv: Inventory, kind: String) -> String:
	var need := LogiMats.tool_of(kind)
	if need == "":
		return ""
	if need == "sledge" and _count_id(inv, ID_SLEDGE) > 0:
		return "sledge"
	return ""


## 缺工具时给玩家的提示（有工具或不需要工具时给空串）
static func tool_prompt(inv: Inventory, kind: String) -> String:
	var need := LogiMats.tool_of(kind)
	if need == "" or has_tool(inv, kind) != "":
		return ""
	return "需要%s" % LogiMats.tool_name(need)


# ---------------------------------------------------------------- 负重（L-06）

## 背包总重 kg（走 Inventory 自己的统计，别处也用同一口径）
static func load_weight(inv: Inventory) -> float:
	return 0.0 if inv == null else inv.total_weight()
