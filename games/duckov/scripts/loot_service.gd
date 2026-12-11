class_name LootService
extends RefCounted
## 掉落摇号（S-11）：容器里塞几件、地上刷新点冒几坨，全部走
## `data/loot/loot.tres`（由 `tools/gen_loot.gd` 从 `docs/ref/data/loot.json` 生成）。
##
## 还原的是"数量分布"这一层：本体 `count{min,max,expected}`（均匀整数分布，
## `expected = (min+max)/2`）乘以关卡倍率 `lootbox_item_count_multiplier`；
## `active_chance` / `spawn_chance` 决定这个点到底有没有东西。
## 具体摇出**哪种**物品没有真值（pid 无法反查，见 LootDatabase 的头注释），
## 这里按品质权重随机，并接受 `loot_box_high_quality_chance_multiplier` 的倾斜。

const DB_PATH := "res://games/duckov/data/loot/loot.tres"

## 当前关卡的掉落数量倍率 / 高品质倍率（main 开局调 `apply_level`）。
static var level_item_mult := 1.0
static var level_quality_mult := 1.0

static var _db: LootDatabase = null


## v3：分区档位（分区内容与地标 v3 §2.1）。越往里越肥、品质越高 ——
## 设定 §6.4「外围以外的容器第一次值得为它专门跑一趟」就是这两个表落地的。
## 键是 `ZoneMap.Layer`：1 资源区 / 2 能源区 / 3 主城；-1 = 野外 WILD（v4 起外围 0 作废）。
const ZONE_ITEM_MULT := {
	-1: 1.0, 1: 1.0, 2: 1.50, 3: 2.10,
}
const ZONE_QUALITY_MULT := {
	-1: 1.0, 1: 1.0, 2: 1.35, 3: 1.80,
}


## 某一层的件数倍率（乘在关卡倍率上）。层号非法时按野外 1.0。
static func zone_item_mult(layer: int) -> float:
	return float(ZONE_ITEM_MULT.get(layer, 1.0))


## 某一层的品质倍率：只影响 `_pick_item()` 的权重倾斜，不出新物品。
static func zone_quality_mult(layer: int) -> float:
	return float(ZONE_QUALITY_MULT.get(layer, 1.0))


## 越深越肥（自检用）：件数与品质倍率都对层号单调不减。
static func zone_mult_monotonic() -> bool:
	var pi := 0.0
	var pq := 0.0
	for i in [-1, 1, 2, 3]:
		var a := zone_item_mult(i)
		var b := zone_quality_mult(i)
		if a < pi - 0.0001 or b < pq - 0.0001:
			return false
		pi = a
		pq = b
	return true


static func db() -> LootDatabase:
	if _db == null:
		if ResourceLoader.exists(DB_PATH):
			_db = load(DB_PATH) as LootDatabase
		if _db == null:
			push_warning("[loot] 没有 %s，掉落退回均匀兜底" % DB_PATH)
			_db = LootDatabase.new()
	return _db


## 用哪一关的倍率（path_id 对不上就保持 1.0）。
static func apply_level(path_id: int) -> void:
	var cfg := db().level_config(path_id)
	level_item_mult = float(cfg.get("item_mult", 1.0))
	level_quality_mult = float(cfg.get("quality_mult", 1.0))
	if level_item_mult <= 0.0:
		level_item_mult = 1.0
	if level_quality_mult <= 0.0:
		level_quality_mult = 1.0


# ---------------------------------------------------------------- 摇数量

## 桶里按 weight 挑一条，过 active/spawn 那一关，再均匀摇 [min,max]。
## 倍率用**随机取整**（`floor(x + randf())`），期望值严格等于 mean*mult，
## 不会像四舍五入那样在 .5 上整体偏一格。
static func roll_count(bucket: Array[Dictionary], mult := 1.0, chance_key := "active") -> int:
	if bucket.is_empty():
		return 0
	var d := _pick(bucket)
	if randf() > float(d.get(chance_key, 1.0)):
		return 0
	var n := randi_range(int(d.get("min", 0)), int(d.get("max", 0)))
	return maxi(0, int(floor(float(n) * mult + randf())))


## 这个桶的理论期望件数（含 active/spawn 与倍率），自检拿它对拍抽样均值。
static func expected_count(bucket: Array[Dictionary], mult := 1.0,
		chance_key := "active") -> float:
	var tw := 0.0
	var acc := 0.0
	for e in bucket:
		var d := e as Dictionary
		var w := maxf(float(d.get("weight", 1.0)), 0.0)
		var mean := (float(d.get("min", 0)) + float(d.get("max", 0))) * 0.5
		acc += w * float(d.get(chance_key, 1.0)) * mean
		tw += w
	if tw <= 0.0:
		return 0.0
	return acc / tw * mult


static func container_bucket(size: int) -> Array[Dictionary]:
	return db().bucket_for(size)


static func roll_container_items(size: int, mult := -1.0) -> int:
	return roll_count(db().bucket_for(size),
		1.0 if mult < 0.0 else mult)


static func expected_container_items(size: int, mult := -1.0) -> float:
	return expected_count(db().bucket_for(size),
		1.0 if mult < 0.0 else mult)


static func roll_spawner_items(mult := -1.0) -> int:
	return roll_count(db().spawners, 1.0 if mult < 0.0 else mult, "spawn")


static func expected_spawner_items(mult := -1.0) -> float:
	return expected_count(db().spawners, 1.0 if mult < 0.0 else mult, "spawn")


# ---------------------------------------------------------------- 摇内容

## 给一个箱子摇内容。件数走上面的分布，种类在允许类别里按品质权重挑。
## `want > 0` 时按指定件数摇（测试 / 固定关卡用）。
## `quality_mult > 0` 时顶掉 `level_quality_mult`（v3 分区档位走这条路）。
static func roll_contents(box: ItemData, want := 0, mult := -1.0,
		quality_mult := -1.0) -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	if box == null:
		return out
	var size := maxi(box.container_capacity, 1)
	var n := want if want > 0 else roll_container_items(size, mult)
	n = mini(n, size)
	var pool := pool_for(box)
	if pool.is_empty() or n <= 0:
		return out
	var q_mult := maxf(level_quality_mult if quality_mult < 0.0 else quality_mult, 1.0)
	for _i in n:
		var d := _pick_item(pool, q_mult)
		if d == null:
			break
		var amount := mini(1 + randi() % maxi(d.max_stack, 1), maxi(d.max_stack, 1))
		out.append(ItemStack.new(d, amount))
	return out


## 这个箱子能装什么：容器套容器没意义，钥匙只在钥匙包里出现。
## `box = null` = 地上刷新点：除容器与钥匙之外全都要。
static func pool_for(box: ItemData) -> Array[ItemData]:
	var out: Array[ItemData] = []
	var cats: Array = [] if box == null else (box.container_categories as Array)
	for one in ItemRegistry.items():
		var d := one as ItemData
		if d == null or d.is_container():
			continue
		if not cats.is_empty():
			if cats.has(d.category):
				out.append(d)
			continue
		if d.category == ItemDefs.Category.KEY:
			continue
		out.append(d)
	return out


## 地上刷新点摇一堆：`ItemStack` 列表，main 把它们撒成一个个小坨。
## `quality_mult > 0` 时顶掉 `level_quality_mult`（v3 分区档位走这条路）。
static func roll_pile(mult := -1.0, quality_mult := -1.0) -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	var n := roll_spawner_items(mult)
	if n <= 0:
		return out
	var pool := pool_for(null)
	var q_mult := maxf(level_quality_mult if quality_mult < 0.0 else quality_mult, 1.0)
	for _i in n:
		var d := _pick_item(pool, q_mult)
		if d == null:
			break
		var amount := mini(1 + randi() % maxi(d.max_stack, 1), maxi(d.max_stack, 1))
		out.append(ItemStack.new(d, amount))
	return out


# ---------------------------------------------------------------- 内部

static func _pick(bucket: Array[Dictionary]) -> Dictionary:
	var total := 0.0
	for e in bucket:
		total += maxf(float((e as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return bucket[0] as Dictionary
	var r := randf() * total
	for e in bucket:
		var d := e as Dictionary
		r -= maxf(float(d.get("weight", 1.0)), 0.0)
		if r <= 0.0:
			return d
	return bucket[bucket.size() - 1] as Dictionary


## 品质越高越稀有：`quality_mult = 1` 时全平等，>1 时高品质那头被抬高。
## 原作的高品质概率表没导出，这是可替换的近似，倍率本身是真值。
static func _pick_item(pool: Array[ItemData], quality_mult: float) -> ItemData:
	if pool.is_empty():
		return null
	var tilt := (quality_mult - 1.0) * 2.0
	if tilt <= 0.0:
		return pool[randi() % pool.size()] as ItemData
	var total := 0.0
	for one in pool:
		total += 1.0 + float((one as ItemData).quality) * tilt
	var r := randf() * total
	for one in pool:
		var d := one as ItemData
		r -= 1.0 + float(d.quality) * tilt
		if r <= 0.0:
			return d
	return pool[pool.size() - 1] as ItemData
