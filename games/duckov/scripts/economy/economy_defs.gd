class_name EconomyDefs
extends RefCounted
## 经济系统配表（SYS.6b · S-65 ~ S-75）。
##
## 规则来源 `docs/01_策划设计/WorldX_经济系统设计_v1.md`：§4.1/4.2（只有金币）、§4.4（禁交易）、
## §6.1/§6.2（两条入金轨 + 供给系数）、§7（Sink，含 S4 运输 / S5 维修）、
## §8（装备赎回）、§9.1（战地分分流）、§9.2（世界推进）、§9.3（赛季重置）。
##
## 和 `rust_defs.gd` / `logi_defs.gd` 一样分两层：
##   1) 下面的 const = **出厂基线**；
##   2) `data/tuning/economy.tres` = 数值编辑器写的覆盖层，运行时盖在基线上。
## 取值一律走 `num()` / `int_num()`，**不要直接读 const**。
##
## 边界（设计决定，不是偷懒）：
##   · **只有一种货币**：金币。所有入账出账都过 `Wallet`，本表不给第二种钱留字段；
##   · 战地分不是货币，是"局内做的事 → 局末分流"的中间件（§9.1）；
##   · 解锁条件不是钱：世界推进度 / 赛季进度 / 商人声望（§4.2）；
##   · 无存档：解锁 / 世界推进 / 赛季只在本局进程内持久（与后勤一致）。

# ---------------------------------------------------------------- 配置分组
## 编辑器左边列出的分组名。每个分组 = `economy.tres` 里的一条 `by_key`。
const GROUPS: Array[String] = [
	"freight", "score", "supply", "right", "transport", "redeem", "split",
	"progress", "season", "repair",
]

# ---------------------------------------------------------------- A 货运轨（§4.3 / §6.1）
## **在设施交互点按 E 卸货 / 交货时即时入账金币**；踏入安全区边界不入账（S-46）。
## 安全区满价，前线回收口打折（`front_mult`）——前线交货省一趟路，代价是少卖钱。
const BASE_FREIGHT := {
	"gold_per_unit": 4.0,        # [待调] 往设施交 1 单位物资的金币
	"safe_mult": 1.0,            # 安全区设施（满产能）
	"front_mult": 0.6,           # [待调] 前线设施（产能打折，收购价也打折）
	"gold_per_batch": 6.0,       # [待调] 精炼完成一批的即时金币
	"reach": 5.0,                # 站在多近才能按 E（和仓库同宽）
}

# ---------------------------------------------------------------- B 战地分轨（§9.1）
## 局内"做了什么"的分值。金币不在这里发 —— 这里只累积，局末由 `split` 组分流。
## 七类动作与 §9.1 那张表逐条对应，四类域（突击 / 工程 / 医疗 / 驾驶）各有分工。
const BASE_SCORE := {
	"capture": 12.0,             # [待调] 占点
	"destroy": 10.0,             # [待调] 摧毁产出设备 / 防御设施
	"revive": 8.0,               # [待调] 扶人
	"repair": 4.0,               # [待调] 维修造事（修车 / 修设施）
	"haul": 3.0,                 # [待调] 运送（每趟每单位）
	"assault": 20.0,             # [待调] 攻坚（打主城）
	"escort": 15.0,              # [待调] 护送（信号源 / 核心）
}

## 七种动作的中文名（面板 / 提示 / 自检用）
const KIND_NAMES := {
	"capture": "占点", "destroy": "摧毁", "revive": "扶人",
	"repair": "维修造事", "haul": "运送", "assault": "攻坚", "escort": "护送",
}
const KINDS: Array[String] = ["capture", "destroy", "revive", "repair",
	"haul", "assault", "escort"]

# ---------------------------------------------------------------- 供给系数（§6.2）
## 商人收购价 = 基准价 × 代数系数 × 供给系数。上市量越多、单价越低，
## 逼玩家轮换目标 —— 这是反通胀的核心闸门。
## 衰减：上市量按 `tau` 秒指数回落，停手一段时间后价格自己回表。
const BASE_SUPPLY := {
	"per_unit": 0.02,            # [待调] 每上市 1 个单位压低多少（线性段的斜率）
	"tau": 120.0,                # [待调] 上市量的回落时间常数 秒
	"min_factor": 0.35,          # [待调] 供给系数的地板（再刷也不至于白送）
	"max_factor": 1.0,           # 天花板（没人卖时按基准价收）
	"listed_cap": 400.0,         # [待调] 单品类上市量的记账上限
}

# ---------------------------------------------------------------- 权限层（§4.2 / §7 S3）
## 权限消费的门槛是**金币 + 解锁条件**两级。解锁条件 = 做过的事，不是第二种钱。
## 三种权限对应 §7 的 S2/S3：装备升级 / 基地建造 / 高级装备。
## 声望一路（§5）数据与好感度曲线都还没有，按 S-67 的约定恒为满足。
const BASE_RIGHT := {
	"gear_upgrade_cost": 120000.0,     # [待调] 装备升级
	"safe_build_cost": 250000.0,       # [待调] 安全区建造
	"adv_gear_cost": 400000.0,         # [待调] 高级装备
	"gear_upgrade_progress_need": 3.0, # [待调] 装备升级要拆够几台产出设备
	"safe_build_progress_need": 6.0,   # [待调] 安全区建造
	"adv_gear_progress_need": 9.0,     # [待调] 高级装备
	"adv_season_need": 1.0,            # [待调] 高级装备还要求赛季进度 ≥ 多少
}

## 三种权限：id -> 中文名。价格与条件都在上面那张表里（结构写死，数值可热改）。
const RIGHTS: Array[String] = ["gear_upgrade", "safe_build", "adv_gear"]
const RIGHT_NAMES := {
	"gear_upgrade": "装备升级",
	"safe_build": "安全区建造",
	"adv_gear": "高级装备",
}

# ---------------------------------------------------------------- 运输（§7 S4）
## 运输费 ≈ 距离 × 载重 × 穿雾系数。徒步免费但慢且危险，用车要钱要油；
## 核心护送免费（不能用钱买通关），途中维修 / 弹药照常计费。
## 穿雾系数复用 `RustFog.path_fog_ratio`（锈雾 = 纯 debuff 区，才敢按这条路计价）。
const BASE_TRANSPORT := {
	"gold_per_unit_m": 0.05,     # [待调] 每单位每米 金币
	"fog_mult": 1.8,             # [待调] 全程穿雾的价格倍率
	"fog_samples": 16,           # 穿雾系数采样点数（同 fog.path_samples）
	"vehicle_flat": 15.0,        # [待调] 用车一趟的固定开销（出车费）
	"fuel_per_m": 0.02,          # [待调] 用车每米耗油折成的金币
	"foot_free": 1.0,            # 徒步免费（1 = 免费，改 0 会变成按里程收钱）
	"core_escort_free": 1.0,     # 核心护送免费
}

# ---------------------------------------------------------------- 维修保养（§7 S5）
## 维修统一走金币 sink：锈蚀抬高费率，工程域降低费率。
const BASE_REPAIR := {
	"rust_surcharge": 0.5,       # [待调] 满锈蚀时的加价幅度（比例）
	"eng_discount_per_level": 0.15,  # [待调] 每级工程熟练的折扣
	"eng_max_discount": 0.40,    # [待调] 折扣上限
}

# ---------------------------------------------------------------- 装备赎回（§8）
## 赎回窗口 24h（或下次该单位被击杀前）；赎回价 = 基准价 × 代数系数 × 赎回倍率；
## 每局 1 件免费额度。三条路：赎回（花钱）/ 打啃食者（冒险）/ 逾期打锈潮单位（代数 +1）。
const BASE_REDEEM := {
	"window_hours": 24.0,        # 赎回窗口 小时
	"base_mult": 0.5,            # [待调] 赎回倍率（相对物品基准价）
	"gen_mult": 0.8,             # [待调] 每高一代的折价（G0 最贵）
	"free_per_raid": 1.0,        # 每局免费件数
	"expire_gen_step": 1.0,      # 逾期后被装上锈潮单位 → 代数 +1
}

# ---------------------------------------------------------------- 分流（§9.1）
## `战地分 → 金币 / 经验值` 各乘一个**固定**转化率：不分新人 / 老手两档，也不
## 随装备水平 / 账号阶段衰减。原来的两条衰减轴（装备估值、累计已入账）和金币
## 转化率下限已整体移除 —— 真要做 anti-snowball 时，再连同数值验证一起加回来。
const BASE_SPLIT := {
	"gold_rate": 1.0,            # [待调] 战地分 → 金币
	"exp_rate": 1.0,             # [待调] 战地分 → 经验值
}

# ---------------------------------------------------------------- 世界推进（§9.2）
## 拆产出设备的台数 → 该图锈潮密度**永久**下降 + 解锁权限层。
## "变安全也变穷"的收益下降读数由 `safe_penalty` 给出（密度低 → 收益低）。
const BASE_PROGRESS := {
	"per_step": 3.0,             # [待调] 每拆几台算一步
	"density_drop": 12.0,        # [待调] 每步该图密度下降多少
	"density_start": 100.0,      # 出厂密度
	"density_min": 20.0,         # [待调] 密度地板（推进到底也不是全图无兵）
	"safe_penalty": 0.6,         # [待调] 密度降到最低时收益降到多少（挂在读数上）
}

# ---------------------------------------------------------------- 赛季重置（§9.3）
## 锈潮反攻：安全区收缩、密度回升、装备池冲刷回高代数。
## **通用现金不清零** —— 这条由 `EconomyService` 保证，表里只给节奏参数。
const BASE_SEASON := {
	"reset_density": 100.0,      # 重置后回到出厂密度
	"gen_step": 1.0,             # 装备池代数冲刷 +几代
	"safe_shrink": 0.15,         # [待调] 安全区收缩比例
	"keep_gold": 1.0,            # 1 = 现金不清零（这条是 §9.3 的硬约束，别改）
}

# ---------------------------------------------------------------- 禁交易 / 公共库存（§4.4）
## 金币与物品都不可交易。安全区总库是阵营公共库存，单笔上限在后勤表里
## （`stockpile.per_tx_max`）——同一道夹子不给两处各留一份，免得改了一个不生效。
const NO_TRADE_NOTE := "禁玩家间交易：金币与物品都不可转让，只能进阵营公共库存"

# ---------------------------------------------------------------- 运行时取值
static var _runtime: Dictionary = {}
static var _booted := false


## 把"代码基线 + 配置覆盖"并成一份运行时字典。改完配置重跑一次即可。
static func boot() -> void:
	_runtime.clear()
	var t := EconomyTuning.table()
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
		"freight":
			return BASE_FREIGHT
		"score":
			return BASE_SCORE
		"supply":
			return BASE_SUPPLY
		"right":
			return BASE_RIGHT
		"transport":
			return BASE_TRANSPORT
		"redeem":
			return BASE_REDEEM
		"split":
			return BASE_SPLIT
		"progress":
			return BASE_PROGRESS
		"season":
			return BASE_SEASON
		"repair":
			return BASE_REPAIR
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


## 临时改一个数（GM 面板 / 自检用，不落盘）。改完下一次 `boot()` 就回到表上的值
## —— 这是刻意的：它不该变成"改数值的第二条路"，那条路只有 `economy.tres`。
static func set_num(group: String, key: String, value: float) -> void:
	if not _booted:
		boot()
	var row: Dictionary = _runtime.get(group, {})
	row[key] = value
	_runtime[group] = row


## 当前生效值（给自检 / 面板看：和基线差多少）
static func effective(group: String) -> Dictionary:
	return _group(group).duplicate()


# ---------------------------------------------------------------- 口径查询

static func kind_name(kind: String) -> String:
	return str(KIND_NAMES.get(kind, kind))


static func right_name(right_id: String) -> String:
	return str(RIGHT_NAMES.get(right_id, right_id))


## 某种权限的价格 / 推进度要求 / 赛季要求。
## `EconomyService` 判定门槛时只读这里，数值面板改了立刻生效。
static func right_cost(right_id: String) -> int:
	return int(num("right", right_id + "_cost", 0.0))


static func right_progress_need(right_id: String) -> float:
	return num("right", right_id + "_progress_need", 0.0)


static func right_season_need(right_id: String) -> float:
	return num("right", right_id + "_season_need", 0.0)
