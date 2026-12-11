class_name LogiDefs
extends RefCounted
## 后勤（S8 · Foxhole 式五环供应链）配表。
##
## 五环：**采集 → 精炼 → 库存 → 运输 → 据点消耗**。规则来源
## `docs/01_策划设计/WorldX_经济系统设计_v1.md`（§6.1 采集 / §7 战地分）与本文件注释。
##
## 和 `rust_defs.gd` 一样分两层：
##   1) 下面的 const = **出厂基线**；
##   2) `data/tuning/logi.tres` = 数值编辑器写的覆盖层，运行时盖在基线上。
## 取值一律走 `num()` / `int_num()`，**不要直接读 const**。
##
## 边界（这几条是设计决定，不是偷懒）：
##   · 一局内自洽，**不带任何东西到局外、不写存档**（S9 才谈持久化）；
##   · **不做建造 / 升级 / 科技树**：据点是地图固定点，只有 T0~T3 四档降级状态；
##   · **阵营公共库存**：所有人可存可取，但有单笔上限 + 全程日志；
##   · **禁止玩家间直接交易**（经济文档 §4.4 已同步修订）；
##   · 后勤**不新增胜利条件**：只改变"赢的难度曲线"，核心仍要运回安全区。

# ---------------------------------------------------------------- 物资
## 两种原料：锈料（资源区设备残骸）、精核（能源区设施残骸 / 核心碎片）
## S9 加了两种采集态：原木（林场 / 木结构残骸）、矿石（矿区 / 混凝土残骸）。
const RAW: Array[String] = ["scrap", "cell", "log", "ore"]
## 四种成品（据点烧的就是这四类）
const SUPPLY: Array[String] = ["ammo", "repair", "energy", "fuel"]
## 全部物资 = 原料 + 中间态 + 成品 + 成品（共 11 类）
const KINDS: Array[String] = ["scrap", "cell", "log", "ore",
	"plank", "ingot", "ammo", "repair", "energy", "fuel", "part"]

const KIND_NAMES := {
	"scrap": "锈料", "cell": "精核",
	"log": "原木", "ore": "矿石",
	"plank": "木板", "ingot": "金属锭",
	"ammo": "弹药箱", "repair": "维修件", "energy": "能源块", "fuel": "燃油",
	"part": "零件",
}

## 物资 <-> 背包物品。原料走既有材料（`mat_scrap` 已经在战利品池里），
## 成品直接沿用载具补给品（`tool_ammo_box` / `tool_repair_kit` / `tool_jerrycan`）——
## 于是"后勤背的一箱弹药"和"给车补弹的那箱弹药"是同一个东西，不用两套油桶。
## 能源块是这套里唯一新增的（能源区供能的便携形态）。
const ITEM_ID := {
	"scrap": "mat_scrap", "cell": "mat_refined_core",
	"log": "mat_log", "ore": "mat_ore",
	"plank": "mat_plank", "ingot": "mat_ingot", "part": "mat_part",
	"ammo": "tool_ammo_box", "repair": "tool_repair_kit",
	"energy": "tool_energy_cell", "fuel": "tool_jerrycan",
}

## S9 加工链（SYS.1c · S-48 / S-49）补的五类物资：
##   log 原木 / ore 矿石   采集态（和锈料、精核同层，能直接挖）
##   plank 木板 / ingot 锭 中间态（只能由锯木厂 / 冶炼厂产出）
##   part 零件             成品（装配厂用木板 + 锭合成）
## 两条链：log -> plank -> part、ore -> ingot -> part。
## 为什么要扩：S8 只有"一种原料 -> 一种成品"的单段链，"把货往前推一站"
## 这道选择题没有中间台阶，加工场所也就没有存在意义。
const MID: Array[String] = ["plank", "ingot"]
const FINISHED: Array[String] = ["part"]

# ---------------------------------------------------------------- 配置分组
## 编辑器左边列出的分组名。每个分组 = `logi.tres` 里的一条 `by_key`。
const GROUPS: Array[String] = [
	"node", "refine", "stockpile", "outpost", "transport", "score",
]

# ---------------------------------------------------------------- 采集点（第 1 环）
## Foxhole 的资源田：有总存量、会采空、空了要等很久才回一点。
## `harvest_time` 是**读条**时长（和拆设备一样：干活必然招怪，见 rust_defs 的 dismantle）。
const BASE_NODE := {
	"capacity": 180.0,           # [待调] 一个采集点的总存量（采完就没了）
	"harvest_time": 4.0,         # [待调] 采集一次的读条 秒
	"harvest_amount": 6.0,       # [待调] 一次采出多少
	"depleted_cooldown": 240.0,  # [待调] 采空后多久回一点（逼你换点，不是蹲一个点）
	"depleted_restore": 0.30,    # [待调] 回来时恢复到初始存量的比例
	# 按物资微调：精核比锈料稀（能源区更远更险），但一次采得也不多
	"cap_scrap": 1.0, "cap_cell": 0.55,
	"amount_scrap": 1.0, "amount_cell": 0.6,
	"time_scrap": 1.0, "time_cell": 1.5,
	# S9：原木堆头大但好挖（一次 1.2 倍、读条 0.9 倍）；矿石沉，挖得慢（1.4 倍读条）
	"cap_log": 1.2, "cap_ore": 0.9,
	"amount_log": 1.2, "amount_ore": 0.8,
	"time_log": 0.9, "time_ore": 1.4,
}

# ---------------------------------------------------------------- 精炼（第 2 环）
## 配方：**一种原料 → 一种成品**，每批固定投入 / 固定产出 / 固定耗时。
## 成品只有四种，所以配方写死在 `RECIPES` 里（结构性，不该给数值面板开旋钮）；
## 面板能调的是投入量 / 产出量 / 耗时（`ammo_in` / `ammo_out` / `ammo_time`）。
const RECIPES := {
	"ammo":   {"in": ["scrap"], "in_cost": 6.0, "out": 4.0, "time": 30.0},
	"repair": {"in": ["scrap"], "in_cost": 8.0, "out": 3.0, "time": 40.0},
	"energy": {"in": ["cell"], "in_cost": 5.0, "out": 3.0, "time": 45.0},
	"fuel":   {"in": ["cell"], "in_cost": 6.0, "out": 4.0, "time": 35.0},
	# S9 多段链（SYS.1c · S-49）：
	#   log -> plank（锯木厂）、ore -> ingot（冶炼厂）
	#   plank + ingot -> part（装配厂，两样都要，各吃 in_cost 个）
	"plank":  {"in": ["log"], "in_cost": 8.0, "out": 5.0, "time": 25.0},
	"ingot":  {"in": ["ore"], "in_cost": 8.0, "out": 4.0, "time": 35.0},
	"part":   {"in": ["plank", "ingot"], "in_cost": 4.0, "out": 3.0, "time": 50.0},
}

## 安全区的精炼厂满产能，前线的只有 `front_rate`：把精炼推到前面能省一趟路，
## 但产能打折 —— 这是"要不要把原料拉回安全区"这道选择题的正面代价。
const BASE_REFINE := {
	"queue_max": 4,              # [待调] 队列上限（Foxhole 的订单排队）
	"batch_time": 30.0,          # [待调] 单批耗时 秒（策划给的 20~60 s 区间中位）
	"safe_rate": 1.0,            # 安全区精炼厂产能倍率
	"front_rate": 0.45,          # [待调] 前线精炼厂产能倍率
	# 四种成品各自的投入 / 产出 / 耗时（不填就吃 batch_time）
	"ammo_in": 6.0,   "ammo_out": 4.0,   "ammo_time": 30.0,
	"repair_in": 8.0, "repair_out": 3.0, "repair_time": 40.0,
	"energy_in": 5.0, "energy_out": 3.0, "energy_time": 45.0,
	"fuel_in": 6.0,   "fuel_out": 4.0,   "fuel_time": 35.0,
	# S9 加工链的三种产物（面板同样能调）
	"plank_in": 8.0,  "plank_out": 5.0,  "plank_time": 25.0,
	"ingot_in": 8.0,  "ingot_out": 4.0,  "ingot_time": 35.0,
	"part_in": 4.0,   "part_out": 3.0,   "part_time": 50.0,
}

# ---------------------------------------------------------------- 库存（第 3 环）
## 阵营公共池：谁都能存、谁都能取，但**单笔有上限**（防一人搬空），
## 且每笔都进日志（`LogiService`）。禁止玩家间直接交易 = 只能过这一道池子。
const BASE_STOCKPILE := {
	"per_tx_max": 40.0,          # [待调] 单笔存取上限
	"capacity": 400.0,           # [待调] 每种物资在一个库里的上限
	# 按物资微调容量：成品比原料金贵，库里放不下太多
	"cap_scrap": 1.5, "cap_cell": 1.5,
	"cap_log": 1.2, "cap_ore": 1.2,
	"cap_plank": 1.0, "cap_ingot": 1.0, "cap_part": 0.8,
	"cap_ammo": 1.0, "cap_repair": 1.0, "cap_energy": 1.0, "cap_fuel": 1.0,
	"safe_mult": 2.0,            # 安全区总库比前线库大（囤货的地方）
}

# ---------------------------------------------------------------- 据点（第 5 环）
## 据点持续烧四类补给。库存够 → 满供；不够 → 按"满足率"降级到 T1 / T2 / T3。
## T3 = 断供失效（不再产出战地分、守军不补、不再给视野）。
## 消耗率按**每分钟**写，代码里换算成每秒。
const BASE_OUTPOST := {
	"tick": 5.0,                 # [待调] 结算间隔 秒
	"ammo_rate": 6.0,            # [待调] 每分钟烧多少弹药箱
	"repair_rate": 3.0,          # [待调] 维修件
	"energy_rate": 4.0,          # [待调] 能源块
	"fuel_rate": 3.0,            # [待调] 燃油
	"buffer": 12.0,              # [待调] 库存"够用"的分钟数：低于它就不算满供
	"tier_t1": 0.60,             # 满足率 ≥ 此值 = T1
	"tier_t2": 0.30,             # ≥ 此值 = T2，否则 T3
	"decay_mult": 1.0,           # 全局消耗倍率（想让一局更紧就调大）
}

# ---------------------------------------------------------------- 运输（第 4 环）
## 三档：徒步（背包受限）/ 自驾（后备箱 + 耗油）/ NPC 托运（花金币）。
## 托运价 = 起步价 + 距离 × 载重 × 穿雾系数 —— 锈雾越浓越贵（S2 的 fog 咬合点）。
const BASE_TRANSPORT := {
	"foot_slots": 8.0,           # [待调] 徒步一趟的基础携带量（还要过背包格数 / 重量）
	"trunk_per_slot": 3.0,       # [待调] 后备箱每格能放几个补给（0~16 格 → 最多 48）
	"haul_base": 15.0,           # [待调] 托运起步价 金币
	"haul_per_unit_m": 0.05,     # [待调] 每单位每米 金币
	"fog_mult": 1.8,             # [待调] 全程穿雾时的价格倍率
	"fog_samples": 16,           # 穿雾系数的采样点数（同 fog.path_samples）
}

# ---------------------------------------------------------------- 形态 × 载具档位（S-50）
## 物资形态：装车时看的是"这是什么形状的东西"，不是"这是第几环的东西"。
##   box    箱装（弹药箱 / 维修件 / 能源块 / 精核 / 零件）：什么车都能装
##   bulk   散装（锈料 / 矿石 / 锭）：散着堆，小车装不满
##   long   长材（原木 / 木板）：超出车斗就拒装
##   liquid 液体（燃油）：只有大车的封闭货舱能装
## 为什么只做规则表而不造油罐车（V-36 不在本轮）：新增一种车要动载具档位表、
## 生成表、UI 和测试五处，而"液体只能大车拉"这条约束本身就是玩法，不需要新车。
const FORM_OF := {
	"scrap": "bulk", "ore": "bulk", "ingot": "bulk",
	"log": "long", "plank": "long",
	"fuel": "liquid",
	"cell": "box", "ammo": "box", "repair": "box", "energy": "box", "part": "box",
}

## 载具档位：按后备箱格数分（摩托 0 格 = none，装不了任何后勤货）。
##   small  1~5 格（越野车 4）   medium 6~15 格（轿车 8 / 装甲车 10 / 皮卡 12）
##   large  16 格以上（面包车 16）
const FORM_TIERS: Array[String] = ["none", "small", "medium", "large"]

## 形态 × 档位 适配倍率（0 = 拒装，0~1 = 打折，1 = 满装）。
## "打折"不是扣东西，是**这一车只能装这么多**：倍率乘后备箱格数得实际能装的格数。
const FORM_FITS := {
	"box":    {"small": 1.0, "medium": 1.0, "large": 1.0},
	"bulk":   {"small": 0.5, "medium": 1.0, "large": 1.0},
	"long":   {"small": 0.0, "medium": 0.75, "large": 1.0},
	"liquid": {"small": 0.0, "medium": 0.0, "large": 1.0},
}

## 形态的顺序（UI / 自检列表用）
const FORMS: Array[String] = ["box", "bulk", "long", "liquid"]
const FORM_NAMES := {"box": "箱装", "bulk": "散装", "long": "长材", "liquid": "液体"}

# ---------------------------------------------------------------- 战地分（出口）
## 后勤**不新增胜利条件**，但要有出口：投递补给 / 跑运输换金币 + 驾驶 / 工程经验。
## 出口只有这两样（经济文档 §7.3），后勤不加第三种货币。
const BASE_SCORE := {
	"coin_per_deliver": 4.0,     # [待调] 往据点投递 1 单位补给
	"coin_per_haul_m": 0.02,     # [待调] 每单位运 1 米
	"coin_per_batch": 6.0,       # [待调] 精炼完成一批
	"exp_drive_per_unit": 0.6,   # [待调] 运输 → 驾驶经验
	"exp_eng_per_batch": 3.0,    # [待调] 精炼 → 工程经验
}

# ---------------------------------------------------------------- 运行时取值
static var _runtime: Dictionary = {}
static var _booted := false


## 把"代码基线 + 配置覆盖"并成一份运行时字典。改完配置重跑一次即可。
static func boot() -> void:
	_runtime.clear()
	var t := LogiTuning.table()
	for g in GROUPS:
		var name := str(g)
		var merged := base_group(name).duplicate()
		var over := (t.by_key.get(name, {}) as Dictionary)
		for k in over:
			merged[k] = over[k]
		_runtime[name] = merged
	_booted = true


## 某个分组的出厂基线（不含编辑器覆盖）。编辑器列可填字段时用它。
static func base_group(group: String) -> Dictionary:
	match group:
		"node":
			return BASE_NODE
		"refine":
			return BASE_REFINE
		"stockpile":
			return BASE_STOCKPILE
		"outpost":
			return BASE_OUTPOST
		"transport":
			return BASE_TRANSPORT
		"score":
			return BASE_SCORE
	return {}


static func _group(group: String) -> Dictionary:
	if not _booted:
		boot()
	return _runtime.get(group, {}) as Dictionary


## 取一个数值。第一个参数是分组（编辑器里的条目名），第二个是字段名。
static func num(group: String, key: String, fallback := 0.0) -> float:
	return float(_group(group).get(key, fallback))


static func int_num(group: String, key: String, fallback := 0) -> int:
	return int(num(group, key, float(fallback)))


## 当前生效值（给自检 / 调试看：和基线差多少）
static func effective(group: String) -> Dictionary:
	return _group(group).duplicate()


# ---------------------------------------------------------------- 物资查询

static func kind_name(kind: String) -> String:
	return str(KIND_NAMES.get(kind, kind))


static func is_raw(kind: String) -> bool:
	return RAW.has(kind)


static func is_supply(kind: String) -> bool:
	return SUPPLY.has(kind)


## 中间态：只能由加工场所产出，采不到
static func is_mid(kind: String) -> bool:
	return MID.has(kind)


## 成品（加工链的终点）
static func is_finished(kind: String) -> bool:
	return FINISHED.has(kind)


## 物资 -> 背包物品 id（没有对应物品就给空串）
static func item_id(kind: String) -> String:
	return str(ITEM_ID.get(kind, ""))


## 配方。**只能精炼成品**，原料没有配方（返回空字典）。
## 投入 / 产出 / 耗时都从 refine 组读，面板改了立刻生效。
static func recipe(out: String) -> Dictionary:
	var r := RECIPES.get(out, {}) as Dictionary
	if r.is_empty():
		return {}
	var ins: Array[String] = []
	for k in (r.get("in", []) as Array):
		ins.append(str(k))
	return {
		"ins": ins,
		# 单输入配方的老字段保留（第一样原料），多输入的必须走 `ins`
		"in": ins[0] if not ins.is_empty() else "",
		"in_cost": num("refine", out + "_in", float(r.get("in_cost", 6.0))),
		"out": num("refine", out + "_out", float(r.get("out", 4.0))),
		"time": num("refine", out + "_time",
			num("refine", "batch_time", float(r.get("time", 30.0)))),
	}


## 某种产物的全部输入（多段链的装配厂要木板 + 锭两样）
static func inputs_of(out: String) -> Array[String]:
	var r := (RECIPES.get(out, {}) as Dictionary).get("in", []) as Array
	var out2: Array[String] = []
	for k in r:
		out2.append(str(k))
	return out2


## 某种成品的原料是什么（原料自己返回自己）
static func input_of(out: String) -> String:
	var ins := inputs_of(out)
	return ins[0] if not ins.is_empty() else out


# ---------------------------------------------------------------- 形态查询（S-50）

static func form_of(kind: String) -> String:
	return str(FORM_OF.get(kind, "box"))


static func form_name(form: String) -> String:
	return str(FORM_NAMES.get(form, form))


## 后备箱格数 -> 载具档位
static func form_tier(trunk_slots: int) -> String:
	if trunk_slots >= 16:
		return "large"
	if trunk_slots >= 6:
		return "medium"
	if trunk_slots > 0:
		return "small"
	return "none"


## 这种物资装进这个后备箱能装几成：0 = 拒装，1 = 不打折。
static func form_mult(kind: String, trunk_slots: int) -> float:
	var tier := form_tier(trunk_slots)
	if tier == "none":
		return 0.0
	var row := FORM_FITS.get(form_of(kind), {}) as Dictionary
	return float(row.get(tier, 0.0))


## 这种物资能不能装进这个后备箱（`form_mult > 0` 的布尔版，给 UI 置灰用）
static func form_fits(kind: String, trunk_slots: int) -> bool:
	return form_mult(kind, trunk_slots) > 0.0


## 采集点：某个物资的总存量 / 单次产出 / 单次读条
static func node_capacity(kind: String) -> float:
	return num("node", "capacity", 180.0) * num("node", "cap_" + kind, 1.0)


static func node_amount(kind: String) -> float:
	return num("node", "harvest_amount", 6.0) * num("node", "amount_" + kind, 1.0)


static func node_time(kind: String) -> float:
	return num("node", "harvest_time", 4.0) * num("node", "time_" + kind, 1.0)


## 库存容量：每种物资单独一条（`cap_<kind>`），安全区总库再乘 `safe_mult`
static func pile_capacity(kind: String, safe := false) -> float:
	var c := num("stockpile", "capacity", 400.0) * num("stockpile", "cap_" + kind, 1.0)
	if safe:
		c *= num("stockpile", "safe_mult", 2.0)
	return c


## 据点每分钟烧多少（已乘全局倍率）
static func outpost_rate(kind: String) -> float:
	return num("outpost", kind + "_rate", 0.0) * num("outpost", "decay_mult", 1.0) / 60.0


## 据点档位：0 = T0 满供 … 3 = T3 断供失效
static func tier_of(ratio: float) -> int:
	if ratio >= 1.0:
		return 0
	if ratio >= num("outpost", "tier_t1", 0.6):
		return 1
	if ratio >= num("outpost", "tier_t2", 0.3):
		return 2
	return 3


static func tier_name(tier: int) -> String:
	match tier:
		0:
			return "T0 满供"
		1:
			return "T1 紧缺"
		2:
			return "T2 濒危"
	return "T3 失效"
