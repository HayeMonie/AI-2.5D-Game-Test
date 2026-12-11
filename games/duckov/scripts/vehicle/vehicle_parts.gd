class_name VehicleParts
extends RefCounted
## 载具部件的数值源：`data/tuning/vehicle_parts.tres`（数值编辑器里叫"载具部件"）。
##
## V-01：把载具部件的 HP 与失效乘区从 `RustDefs`（锈潮 `rust.tres` 的 `vehicle` 分组）
## 里摘出来。两边的职责本来就不是一回事：
##   * 锈潮那边管"屠夫掀一下打多少"；
##   * 这边管"部件本身多扛打、废了掉多少性能"。
## 载具不再为了读自己的血量去依赖锈潮的基线字典。
##
## 代价：**承认存在两套数值源**。`BASE_PARTS` / `BASE_MULTS` 是从
## `RustDefs.BASE_VEHICLE` 迁移过来的副本，数值必须逐键一致 —— 由
## `tools/tuning_drift_check.gd`（V-02）守着，漂移就报错。
##
## 取值优先级（沿用 `TuningTable` 的惯例）：
##   defaults（全局兜底） -> by_key[部件名]（按部件覆盖） -> by_id[档位 id]（按车型覆盖）
## 表里没有的字段 = 用下面的 BASE_* 基线。
##
## 不需要跑生成器：改完 .tres 调 `reload()`，下一次读就吃到新值。
##
## V-06 ｜ 数据层已接入数值编辑器（`addons/tuning_editor` 的「载具数值」页）：
##   ⚠ **外部一律调 `apply()`，别直接调 `reload()`**：`preload()` 出来的
##   `VehicleParts` 是个 GDScript 对象，`VehicleParts.reload()` 会命中
##   `GDScript` 原生的 `reload()` —— 那不是清缓存，是把脚本重新编译一遍，
##   静态变量（`path_override` / `_cache` / `seq`）当场全归零（V-06 实测踩过）。
##   脚本**内部**调 `reload()` 走的是自己那个静态，所以 `apply()` 才是对外入口。
##   **场上已经在跑的车**由 `VehicleTuning.apply_all()` 统一推一次刷新
##   （重读两张表 + 就地换 `def` / 按新上限等比缩部件），不在这里做 ——
##   `vehicle_parts.gd` 拿不到 Vehicle 实例，也不该认识场景树。

const TABLE := "vehicle_parts"
const DIR := "res://games/duckov/data/tuning"

## 部件名（迁移三键）。顺序同 `damage_random_part()` 随机时的候选顺序。
## 迁移自 `RustDefs.part_names()`；漂移守卫与 GM 面板仍按这三个键对拍。
## V-11 起实际部件集按档位给 `part_set(tier_id)`，见下面。
const PART_NAMES: Array[String] = ["tire", "engine", "armor"]

## 部件 HP 基线 —— 迁移三键来自 `RustDefs.BASE_VEHICLE`，数值逐键一致（V-01 验收底线）。
## 其余为 V-11 新增键（原创加强，对拍依据见方案文档 §2）。
## 健康车（ratio = 1）不触发任何症状，改这里会同时动到 rust_test 的断言。
const BASE_PARTS := {
	"tire": 60.0,        # 摩托单轮 / 四轮车的聚合镜像（取四轮最低，见 VehicleDamage）
	"engine": 120.0,     # 失效：加速与极速下降
	"armor": 200.0,      # 失效：车体扛伤能力下降
	"hull": 200.0,       # V-13：溢流的承接体，归零 = 车体结构崩 → 损毁
	"fuel_tank": 90.0,   # V-16：漏油 / 点燃的载体
	"weapon_mount": 80.0,  # V-18：车载挂点受损三档
	"wheel_fl": 60.0, "wheel_fr": 60.0, "wheel_rl": 60.0, "wheel_rr": 60.0,
	# V-67 ｜ 飞行器专属：主旋翼 / 尾桨 / 机翼 / 尾翼（地面档不会拿到这些部件）
	"rotor": 110.0,       # 主旋翼：废了升力与极速都掉
	"tail_rotor": 70.0,   # 尾桨：废了偏航 / 转向失灵
	"wing": 140.0,        # 固定翼机翼：废了极速大跌
	"tail": 90.0,         # 固定翼尾翼：废了转向变钝
}

## V-11 ｜ 每档的实际部件集（摩托走 tire 分支，不套四轮）。
## 四轮车的 "tire" 不进这个表 —— 它是四轮的只读聚合镜像，
## 在 `VehicleDamage.init_parts()` 里额外挂进 parts 字典以保住迁移契约。
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

const WHEELS: Array[String] = ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]

## wheel_* 共用的表字段前缀（wheel_fl_hp 没配就退回 wheel_hp）
const FAMILY := {
	"wheel_fl": "wheel", "wheel_fr": "wheel",
	"wheel_rl": "wheel", "wheel_rr": "wheel",
}

## V-67 ｜ 飞行器专属部件集：飞机没有左前轮 / 右前轮，受击面板不沿用地面车那一套。
## 内部键 hull / engine / fuel_tank / armor 继续复用现有结算链（溢流承接体、引擎乘区、
## 漏油点燃、装甲倍率），但面板显示的是机身 / 主旋翼 / 尾桨 / 机翼 / 尾翼。
##   · 旋翼机（heli_transport）：主旋翼 + 尾桨
##   · 固定翼（jet）：机翼 + 尾翼
const AIR_ROTOR_PARTS: Array[String] = [
	"hull", "rotor", "tail_rotor", "engine", "fuel_tank", "armor",
]
const AIR_JET_PARTS: Array[String] = [
	"hull", "wing", "tail", "engine", "fuel_tank", "armor",
]

static func is_air_tier(tier_id: String) -> bool:
	return not (VehicleDefsX.get_def(tier_id).get("flight", {}) as Dictionary).is_empty()

static func part_set(tier_id: String) -> Array[String]:
	if is_air_tier(tier_id):
		var air := VehicleDefsX.get_def(tier_id)
		var set := AIR_JET_PARTS if bool(air.get("fixed_wing", false)) else AIR_ROTOR_PARTS
		return set.duplicate() as Array[String]
	var out: Array[String] = ["hull", "engine", "fuel_tank", "armor"]
	if tier_id == "vehicle_moto":
		out.append("tire")
	else:
		out.append_array(WHEELS)
	# 有硬点的档位才有挂点部件（V-18）
	if not (VehicleDefsX.hardpoint_of(tier_id) as Dictionary).is_empty():
		out.append("weapon_mount")
	return out


## V-13 ｜ 溢流 bleed 比例：部件被打穿的溢出量 × 此比例灌入 hull。
## hull 自己 bleed = 0（溢流到此为止），armor / tire 迁移期不变。
const BASE_BLEED := {
	"hull": 0.0, "engine": 0.5, "fuel_tank": 0.5, "armor": 0.0, "tire": 0.0,
	"weapon_mount": 0.4,
	"wheel_fl": 0.3, "wheel_fr": 0.3, "wheel_rl": 0.3, "wheel_rr": 0.3,
	# V-67 ｜ 飞行器打穿的溢出也灌机身
	"rotor": 0.5, "tail_rotor": 0.4, "wing": 0.4, "tail": 0.35,
}


## V-17 ｜ 油箱软目标倍率（行 20）：打油箱的伤害 × 此倍率，按档位配。
## 来源：方案文档 §2（Wardogs 实测区间）。
## V-67：飞行器没配过，之前一律走 3.0 兜底；这里按机型显式给值。
const SOFT_MULT_FUEL := {
	"vehicle_moto": 2.0, "vehicle_sedan": 3.5, "vehicle_van": 4.0,
	"vehicle_pickup": 3.0, "vehicle_buggy": 5.0, "vehicle_apc": 4.5,
	"vehicle_multigunner": 4.0,
	"vehicle_heli_transport": 2.5, "vehicle_jet": 2.0,
}


## 失效乘区基线 —— 迁移四键来自 `RustDefs.BASE_VEHICLE`，数值逐键一致。
## 其余为 V-14~V-18 的症状数值（全部表驱动，可在 vehicle_parts.tres 覆盖）。
## 只有部件进对应档位才生效：健康的车（ratio = 1）数值跟迁移前完全一致。
const BASE_MULTS := {
	# 迁移四键（逐键一致，漂移守卫盯着）
	"tire_speed_mult": 0.45,
	"engine_speed_mult": 0.70,
	"engine_accel_mult": 0.50,
	"armor_damage_mult": 1.8,
	# V-14 B2 分档阈值：ratio < warn_ratio 触发 warn 症状，= 0 触发 dead
	"warn_ratio": 0.5,
	# V-14 引擎症状：warn 极速 ×0.85 / 加速 ×0.75；dead 走上面迁移的两键
	"engine_warn_speed": 0.85,
	"engine_warn_accel": 0.75,
	# V-14 装甲症状：warn 车体受伤 ×1.3；dead 走 armor_damage_mult 1.8
	"armor_warn_mult": 1.3,
	# V-15 轮胎：warn 拖滞（极速/加速微降 + 轻微偏航）；dead 极速 ×0.45（=tire_speed_mult）
	# + 偏航拉扯（前轮强、后轮弱），方向朝爆胎那一侧
	"wheel_warn_speed": 0.92,
	"wheel_warn_accel": 0.95,
	"wheel_dead_speed": 0.45,
	"wheel_warn_pull": 0.10,
	"wheel_pull_front": 0.60,
	"wheel_pull_rear": 0.35,
	# V-16 油箱：warn 行驶油耗 ×1.3；dead 持续漏油 + 可被点燃 → 倒计时（8 秒可配）
	"fuel_warn_burn": 1.3,
	"fuel_leak_dead": 30.0,
	"fuel_fire_fuse": 8.0,
	# V-18 挂点：warn 散布 ×1.4 + 每发 jam 概率；dead 硬点失效
	"weapon_mount_warn_spread": 1.4,
	"weapon_mount_jam_chance": 0.08,
	# V-67 ｜ 飞行器症状乘区：只有飞行器的 parts 里才有这些部件，地面六档一行不读。
	# 极速 / 加速走 VehicleDamage.speed_mult() / accel_mult()，飞行层复用 v.max_speed()。
	"rotor_warn_speed": 0.85, "rotor_dead_speed": 0.55,
	"tail_rotor_warn_speed": 0.92, "tail_rotor_dead_speed": 0.75,
	"wing_warn_speed": 0.88, "wing_dead_speed": 0.60,
	"tail_warn_speed": 0.90, "tail_dead_speed": 0.72,
}

## 乙线后勤（V-31~V-38）的数值基线。和 BASE_MULTS 一样走 `num(key, def_id)`，
## 可在 vehicle_parts.tres 的 defaults / by_id 覆盖。都是载具自有键，锈潮那边没有，
## 不进漂移守卫。⚠ 空载 + 普通燃油时所有乘区恰好 = 1.0（V-49 回归底线）。
const BASE_LOGI := {
	# V-31 专属弹药槽：从后备箱划出的格数（按档位 by_id 覆盖：皮卡 2 / 越野 1 / 装甲 3）
	"ammo_slots": 0.0,
	# V-31 弹仓打空后从弹槽续弹的耗时（秒）
	"ammo_feed_time": 1.5,
	# V-32 装卸：每次读条（秒）+ 视为"停车"的速度门（m/s）
	"cargo_time": 1.5,
	"cargo_stop_speed": 0.5,
	# V-33 载重系数：accel ×(1-k·load)、turn_rate ×(1+k·load)、油耗 ×(1+k·load)
	"load_accel_k": 0.25,
	"load_turn_k": 0.3,
	"load_burn_k": 0.4,
	# V-34 高辛烷燃油：极速 / 加速 / 油耗乘区
	"octane_speed": 1.08,
	"octane_accel": 1.15,
	"octane_burn": 1.25,
	# V-35 抽油（换油前必须抽干）读条（秒）
	"siphon_time": 3.0,
	# V-38 残骸回收：残油 / 剩余弹药的回收比例
	"salvage_fuel_ratio": 0.5,
	"salvage_ammo_ratio": 0.5,
	# V-67 ｜ 受击 → 车体耐久的总系数。0 = 关闭（迁移现状，六档 0 偏差）；
	# 飞行器在 vehicle_parts.tres 的 by_id 里开到 0.6。
	# 正常使用磨损仍走 def.wear（0.2 HP/s），与受击天然不是一个量级。
	"damage_hp_mult": 0.0,
}

## 迁移时从 rust 复制过来的键。V-02 的漂移守卫只查这几条，
## 新增的载具自有键（V-11 起）不在两边同时存在，不需要比对。
const MIGRATED_KEYS: Array[String] = [
	"tire_hp", "engine_hp", "armor_hp",
	"tire_speed_mult", "engine_speed_mult", "engine_accel_mult", "armor_damage_mult",
]

static var _cache: TuningTable = null
## 自检用：非空时 `table()` 改读这个路径，避免测试把真配置改了。
static var path_override := ""
## 每次 `reload()` 递增：面板 / 自检靠它判断"表是不是刚变过"。
static var seq := 0


static func reload() -> void:
	_cache = null
	seq += 1


## 表当前实际读的路径（保存也写这里，跟着 `path_override` 走）。
static func path_of() -> String:
	return path_override if path_override != "" else "%s/%s.tres" % [DIR, TABLE]


## 读表。文件不存在时给一张空的（编辑器里可以照样往里加条目）。
static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := path_of()
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[vehicle-parts] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "载具部件"
	_cache = t
	return t


## "应用到数据"：载具侧没有运行时字典要合并（每次取值都现读表），
## 所以只要把缓存清掉即可，下一次 `part_hp()` / `num()` 就吃到新值。
static func apply() -> void:
	reload()


static func part_names() -> Array[String]:
	return PART_NAMES.duplicate() as Array[String]


## V-67 ｜ 全部已知部件名（地面 + 飞行器）。GM 面板下拉框用这个，
## 不再硬编码 `RustDefs.part_names()` 那三个迁移键 —— 否则飞机只能选到"轮胎"。
## ⚠ 前三项必须保持 PART_NAMES 的迁移顺序（tire / engine / armor）：
## `gm_test` 的「打废选中的部件」按 OptionButton 的 index 0 取，改顺序会红。
## 新增部件一律追加在后面，排序只是为了让面板好读。
static func all_part_names() -> Array[String]:
	var out: Array[String] = PART_NAMES.duplicate()
	var extra: Array[String] = []
	for p in BASE_PARTS:
		var key := str(p)
		if not out.has(key):
			extra.append(key)
	extra.sort()
	for k in extra:
		out.append(k)
	return out


## V-67 ｜ 受击 → 车体耐久的部位权重：打机身 / 油箱比打装甲更"伤整体"。
## 表键 `<part>_hp_weight` 可覆盖，按档位 by_id 也能配。
const HP_ZONE_WEIGHT := {
	"hull": 1.0, "engine": 0.9, "fuel_tank": 1.0, "armor": 0.5,
	"weapon_mount": 0.7, "tire": 0.6,
	"wheel_fl": 0.6, "wheel_fr": 0.6, "wheel_rl": 0.6, "wheel_rr": 0.6,
	"rotor": 0.85, "tail_rotor": 0.7, "wing": 0.85, "tail": 0.7,
}

static func hp_zone_weight(tier_id: String, part: String) -> float:
	var m := table().merged(tier_id, -1, "")
	if m.has(part + "_hp_weight"):
		return float(m[part + "_hp_weight"])
	return float(HP_ZONE_WEIGHT.get(part, 1.0))


## 某个部件的满血。tier_id 传档位 id（`vehicle_sedan` 之类），表里没有按档位
## 覆盖就退回按部件覆盖，再退回全局兜底，最后退回代码基线。
## wheel_* 优先查 `wheel_fl_hp` 这类专属键，没配退回 `wheel_hp` 家族键。
static func part_hp(tier_id: String, part: String) -> float:
	var field := part + "_hp"
	var m := table().merged(tier_id, -1, "")
	if m.has(field):
		return float(m[field])
	var fam := str(FAMILY.get(part, ""))
	if fam != "" and m.has(fam + "_hp"):
		return float(m[fam + "_hp"])
	return float(BASE_PARTS.get(part, 0.0))


## V-13 ｜ 部件的溢流比例：被打穿的溢出量 × 此值灌入 hull。
## 表键 = `engine_bleed` 这类（wheel_* 退回 `wheel_bleed` 家族键）。
static func bleed_ratio(tier_id: String, part: String) -> float:
	var m := table().merged(tier_id, -1, "")
	if m.has(part + "_bleed"):
		return float(m[part + "_bleed"])
	var fam := str(FAMILY.get(part, ""))
	if fam != "" and m.has(fam + "_bleed"):
		return float(m[fam + "_bleed"])
	return float(BASE_BLEED.get(part, 0.0))


## V-17 ｜ 软目标倍率：目前只有油箱按档位配（表键 `fuel_tank_soft`，by_id 覆盖）。
static func soft_mult(tier_id: String, part: String) -> float:
	if part != "fuel_tank":
		return 1.0
	var m := table().merged(tier_id, -1, "")
	if m.has("fuel_tank_soft"):
		return float(m["fuel_tank_soft"])
	return float(SOFT_MULT_FUEL.get(tier_id, 3.0))


## 一个失效乘区。key 传 `tire_speed_mult` 这类全表通用的键；没配就回 1.0（不打折）。
static func num(key: String, tier_id := "", fallback := 1.0) -> float:
	return _lookup(tier_id, "", key, float(BASE_MULTS.get(key, BASE_LOGI.get(key, fallback))))


## V-06 ｜ 面板按字段名取当前生效值。`*_hp` / `*_bleed` / `fuel_tank_soft` 各有
## 各的读法（家族键回退、按档位配），别让面板自己拼键名拼错。
static func value(tier_id: String, key: String) -> float:
	if key.ends_with("_hp"):
		var p := key.substr(0, key.length() - 3)
		return part_hp(tier_id, "wheel_fl" if p == "wheel" else p)
	if key.ends_with("_bleed"):
		var p2 := key.substr(0, key.length() - 6)
		return bleed_ratio(tier_id, "wheel_fl" if p2 == "wheel" else p2)
	if key == "fuel_tank_soft":
		return soft_mult(tier_id, "fuel_tank")
	return num(key, tier_id)


## 当前生效值（给自检 / 漂移守卫看：表里覆盖了哪些、实际是多少）
static func effective(tier_id := "") -> Dictionary:
	var out: Dictionary = {}
	for p in PART_NAMES:
		out[p + "_hp"] = part_hp(tier_id, p)
	for k in BASE_MULTS:
		out[str(k)] = num(str(k), tier_id)
	for k2 in BASE_LOGI:
		out[str(k2)] = num(str(k2), tier_id)
	return out


static func _lookup(tier_id: String, key: String, field: String, fallback: float) -> float:
	var m := table().merged(tier_id, -1, key)
	if m.has(field):
		return float(m[field])
	return fallback


# ---------------------------------------------------------------- 编辑器（V-06 挂面板用）

## 字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	"tire_hp": "轮胎 HP", "engine_hp": "引擎 HP", "armor_hp": "装甲 HP",
	"hull_hp": "车体 HP", "fuel_tank_hp": "油箱 HP", "weapon_mount_hp": "武器挂点 HP",
	"wheel_hp": "车轮 HP（四轮通用）",
	# V-67 ｜ 飞行器专属部件
	"rotor_hp": "主旋翼 HP", "tail_rotor_hp": "尾桨 HP",
	"wing_hp": "机翼 HP", "tail_hp": "尾翼 HP",
	"rotor_warn_speed": "主旋翼警告 → 极速乘区",
	"rotor_dead_speed": "主旋翼报废 → 极速乘区",
	"tail_rotor_warn_speed": "尾桨警告 → 极速乘区",
	"tail_rotor_dead_speed": "尾桨报废 → 极速乘区",
	"wing_warn_speed": "机翼警告 → 极速乘区",
	"wing_dead_speed": "机翼报废 → 极速乘区",
	"tail_warn_speed": "尾翼警告 → 极速乘区",
	"tail_dead_speed": "尾翼报废 → 极速乘区",
	"tire_speed_mult": "轮胎废 → 极速乘区",
	"engine_speed_mult": "引擎废 → 极速乘区",
	"engine_accel_mult": "引擎废 → 加速乘区",
	"armor_damage_mult": "装甲废 → 车体受伤乘区",
	"warn_ratio": "B2 warn 阈值（ratio < 此值触发警告症状）",
	"engine_warn_speed": "引擎警告 → 极速乘区",
	"engine_warn_accel": "引擎警告 → 加速乘区",
	"armor_warn_mult": "装甲警告 → 车体受伤乘区",
	"wheel_warn_speed": "车轮警告（拖滞）→ 极速乘区",
	"wheel_warn_accel": "车轮警告（拖滞）→ 加速乘区",
	"wheel_dead_speed": "爆胎 → 极速乘区",
	"wheel_warn_pull": "车轮警告 → 偏航拉扯（rad/s）",
	"wheel_pull_front": "前轮爆胎 → 偏航拉扯（rad/s）",
	"wheel_pull_rear": "后轮爆胎 → 偏航拉扯（rad/s）",
	"fuel_warn_burn": "油箱警告 → 油耗乘区",
	"fuel_leak_dead": "油箱报废 → 漏油速率（每秒）",
	"fuel_fire_fuse": "油箱点燃 → 爆炸倒计时（秒）",
	"weapon_mount_warn_spread": "挂点警告 → 散布乘区",
	"weapon_mount_jam_chance": "挂点警告 → 每发卡壳概率",
	"fuel_tank_soft": "油箱软目标倍率（按档位 by_id 覆盖）",
	"ammo_slots": "专属弹药槽格数（按档位 by_id 覆盖）",
	"ammo_feed_time": "弹仓打空 → 弹槽续弹耗时（秒）",
	"cargo_time": "装卸读条（秒/次）",
	"cargo_stop_speed": "装卸停车速度门（m/s）",
	"load_accel_k": "载重 → 加速衰减系数",
	"load_turn_k": "载重 → 转向迟滞系数（turn_rate 是转 180° 秒数）",
	"load_burn_k": "载重 → 油耗增幅系数",
	"octane_speed": "高辛烷 → 极速乘区",
	"octane_accel": "高辛烷 → 加速乘区",
	"octane_burn": "高辛烷 → 油耗乘区",
	"siphon_time": "抽油读条（秒）",
	"salvage_fuel_ratio": "残骸回收 → 残油比例",
	"salvage_ammo_ratio": "残骸回收 → 剩余弹药比例",
	"damage_hp_mult": "受击 → 车体耐久系数（0 = 关闭，六档基线保持 0）",
}


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))


## V-06 ｜ 面板的档位下拉（八档全给：表是按档位 id 覆盖的）。
static func tier_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for t in VehicleDefsX.ORDER_ALL:
		out.append(str(t))
	return out


## V-06 ｜ 面板按档位列出的字段：这一档**真实存在**的部件（hp / bleed）
## + 全部乘区 / 后勤键。四轮车额外给 `wheel_hp` / `wheel_bleed` 家族键
## （四个轮子一起改），摩托只有 `tire_*`。
static func tier_field_keys(tier_id: String) -> PackedStringArray:
	var buf: Array[String] = []
	var set := part_set(tier_id)
	for p in set:
		buf.append(p + "_hp")
		buf.append(p + "_bleed")
	# V-67：只有真带轮子的档位才给家族键，飞行器不再冒出"车轮 HP"
	if set.has("wheel_fl"):
		buf.append("wheel_hp")
		buf.append("wheel_bleed")
	buf.append("fuel_tank_soft")
	for k in BASE_MULTS:
		buf.append(str(k))
	for k in BASE_LOGI:
		buf.append(str(k))
	buf.sort()
	var out := PackedStringArray()
	for s in buf:
		out.append(str(s))
	return out


## 编辑器左边"＋ 分组"下拉里能选的分组（= 部件名）。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for p in PART_NAMES:
		out.append(str(p))
	return out


## 某个分组能填哪些字段。
static func field_keys(part: String) -> PackedStringArray:
	var out := PackedStringArray()
	out.append(part + "_hp")
	for k in BASE_MULTS:
		out.append(str(k))
	out.sort()
	return out


static func group_label(part: String) -> String:
	return str(LABELS.get(part + "_hp", part))
