class_name ItemStack
extends Resource
## 背包里的一格：某个物品 + 数量 + 当前耐久。
##
## 鸭科夫的 `Inventory.content` 就是一串 Item，一格一堆，所以这里也是
## "一个 ItemData + count" 而不是"每个子弹一个实例"。

@export var data: ItemData = null
@export var count := 1
## 当前耐久；0 = 这件物品不看耐久
@export var durability := 0.0
## 累计维修损耗：占 `max_durability` 的比例（0~1），修一次就永久掉一点上限。
## 出处：鸭科夫 `Item.durabilityLoss`（`ItemRepairView` IL 109220-109560 那段里
## 的 `GetRepairLossRatio()`，IL 27603）。只有 `max_durability > 0` 的物品看它。
@export var durability_loss := 0.0
## 代数（WorldX 经济 §8 / 锈潮 §4.4）：被锈潮吃掉再打回来一次就 +1。
## 商人收购价与赎回价都读它 —— 代数越高越便宜，这是 anti-farming 的天花板。
## 玩家的战利品出厂是 G0；从锈潮单位身上打回来的至少是 G1。
@export var generation := 0
## 模块化武器实例 ID；同型号多把枪靠它区分构建。
@export var weapon_build_id := ""
## 模块化武器已装部件：节点 ID -> AttachmentData.resource_path。
@export var weapon_part_ids: Dictionary = {}
## 已装部件总重（公斤）；由 Weapon.sync_build_to_stack() 维护。
@export var weapon_parts_weight := 0.0
## 改枪台选择的弹种跟随单枪实例；空值兼容旧存档。
@export var weapon_ammo_id := ""


func _init(item: ItemData = null, amount := 1) -> void:
	data = item
	count = maxi(amount, 1) if item != null else 0
	durability_loss = 0.0
	if item != null and item.max_durability > 0.0:
		durability = item.max_durability


func is_empty() -> bool:
	return data == null or count <= 0


func weight() -> float:
	if data == null:
		return 0.0
	return data.weight_of(count) + weapon_parts_weight


func value() -> int:
	return 0 if data == null else data.value_of(count)


func room() -> int:
	return 0 if data == null else maxi(data.max_stack - count, 0)


func is_full() -> bool:
	return room() <= 0


## 往这堆里塞，返回塞不下的部分。
func merge_amount(amount: int) -> int:
	if data == null:
		return amount
	var take := mini(amount, room())
	count += take
	return amount - take


## 从这堆里拿走 n 个，返回实际拿走的数量。
func take_amount(amount: int) -> int:
	var take := mini(amount, count)
	count -= take
	return take


func clone_stack() -> ItemStack:
	var s := ItemStack.new(data, count)
	s.durability = durability
	s.durability_loss = durability_loss
	s.generation = generation
	s.weapon_build_id = weapon_build_id
	s.weapon_part_ids = weapon_part_ids.duplicate()
	s.weapon_parts_weight = weapon_parts_weight
	s.weapon_ammo_id = weapon_ammo_id
	return s


## 拆出 n 个变成新的一堆（不改动原堆时用）。
func split(amount: int) -> ItemStack:
	var take := mini(amount, count)
	var s := ItemStack.new(data, take)
	s.durability = durability
	s.durability_loss = durability_loss
	s.generation = generation
	s.weapon_build_id = weapon_build_id
	s.weapon_part_ids = weapon_part_ids.duplicate()
	s.weapon_parts_weight = weapon_parts_weight
	s.weapon_ammo_id = weapon_ammo_id
	return s


func title() -> String:
	return "" if data == null else data.display_name


## 耐久百分比（0~1），没有耐久概念就返回 1。
func durability_ratio() -> float:
	if data == null or data.max_durability <= 0.0:
		return 1.0
	return clampf(durability / data.max_durability, 0.0, 1.0)


## 现在能修到的上限：`max_durability * (1 - durability_loss)`。
## 修过的东西回不到出厂值，这个数只会越修越低（S-09）。
func durability_cap() -> float:
	if data == null or data.max_durability <= 0.0:
		return 0.0
	return maxf(data.max_durability * (1.0 - clampf(durability_loss, 0.0, 1.0)), 0.0)


## 还能修多少（维修报价里那一句 amount）。
func repair_amount() -> float:
	return maxf(durability_cap() - durability, 0.0)
