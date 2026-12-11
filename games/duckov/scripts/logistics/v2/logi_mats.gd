class_name LogiMats
extends RefCounted
## 后勤 v2 · 物资与配方层（L-01 / L-02 / L-03 / L-05 / L-06）。
##
## 和 v1 `LogiDefs` 的差别就一条：**物资从"平铺 11 类"换成三层 12 类**
## （设计方案 §4.1 / §15.3）：
##   RAW    原料（资源田挖）      scrap 锈料 / coal 煤炭 / ore 矿石 / cell 精核
##   MAT    材料（精炼厂产）      bmats 建材 / ingot 锭 / coke 焦炭 / energy 能源块
##   SUPPLY 补给（工厂产，出厂即箱）ammo 弹药箱 / repair 维修件 / fuel 燃油 / shirt 兵员补给
##
## 数量没涨多少（11 → 12），涨的是层级与出口：同一原料可以有多条出口
## （scrap → bmats 主 / scrap → ingot 低效），"这一车锈料炼成什么"才是决策点。
##
## 取值规则和 `LogiDefs` 一样分两层：const 是出厂基线，`data/tuning/logi_v2.tres`
## 是数值面板的覆盖层，运行时盖上来。取值一律走 `num()`，别直接读 const。
##
## 全部数值按 **20 人 × 30 分钟** 标定（§15.3 覆盖前文同名项），
## 需求量推算见 `docs/02_实现移植/LOG_LOG.0_LOG.1_移植说明.md`。
##
## 边界：这个文件**不 import 任何 v1 `logi_*`**（L-38 的 v1/v2 隔离），
## 旧 11 类只通过 `ALIAS` 做只读映射，v1 那边一行都不改。

# ---------------------------------------------------------------- 三层物资
const LAYER_RAW := "RAW"
const LAYER_MAT := "MAT"
const LAYER_SUPPLY := "SUPPLY"

const RAW: Array[String] = ["scrap", "coal", "ore", "cell"]
const MAT: Array[String] = ["bmats", "ingot", "coke", "energy"]
const SUPPLY: Array[String] = ["ammo", "repair", "fuel", "shirt"]
## 前线基地收货清单：整箱补给仍可入库，但只有兵员补给参与复活结算。
const BASE_ACCEPTS: Array[String] = ["ammo", "repair", "fuel", "shirt", "energy"]
const KINDS: Array[String] = RAW + MAT + SUPPLY
## 兼容常量：前线基地不再按时间烧补给，保留空列表供旧循环安全跳过。
const CONSUME: Array[String] = []

const KIND_NAMES := {
	"scrap": "锈料", "coal": "煤炭", "ore": "矿石", "cell": "精核",
	"bmats": "建材", "ingot": "锭", "coke": "焦炭", "energy": "能源块",
	"ammo": "弹药箱", "repair": "维修件", "fuel": "燃油", "shirt": "兵员补给",
}

const LAYER_NAMES := {"RAW": "原料", "MAT": "材料", "SUPPLY": "补给"}

## 物资 -> 背包物品 id。六种是新东西（生成器重跑会清空 data/items，
## 所以不落 .tres，走 `LogiItemsV2` 运行时现造，和 v1 `energy_cell()` 同款）。
const ITEM_ID := {
	"scrap": "mat_scrap", "coal": "mat_coal", "ore": "mat_ore", "cell": "mat_refined_core",
	"bmats": "mat_bmats", "ingot": "mat_ingot", "coke": "mat_coke", "energy": "tool_energy_cell",
	"ammo": "tool_ammo_box", "repair": "tool_repair_kit", "fuel": "tool_jerrycan",
	"shirt": "tool_soldier_supplies",
}

## 物资表。crate_size = 每箱几个单位（0 = 不装箱，只能散着背）；
## unit_weight = 散装单件 kg（L-06 接既有负重）；batch = 落地批次。
const MATS := {
	"scrap": {"layer": LAYER_RAW, "crate_size": 0, "unit_weight": 0.8, "batch": "M1"},
	"coal": {"layer": LAYER_RAW, "crate_size": 0, "unit_weight": 0.8, "batch": "M1"},
	"ore": {"layer": LAYER_RAW, "crate_size": 0, "unit_weight": 1.0, "batch": "M1"},
	"cell": {"layer": LAYER_RAW, "crate_size": 0, "unit_weight": 1.0, "batch": "M1"},
	"bmats": {"layer": LAYER_MAT, "crate_size": 100, "unit_weight": 0.8, "batch": "M1"},
	"ingot": {"layer": LAYER_MAT, "crate_size": 40, "unit_weight": 2.0, "batch": "M1"},
	"coke": {"layer": LAYER_MAT, "crate_size": 60, "unit_weight": 1.2, "batch": "M1"},
	"energy": {"layer": LAYER_MAT, "crate_size": 30, "unit_weight": 1.2, "batch": "M1"},
	"ammo": {"layer": LAYER_SUPPLY, "crate_size": 5, "unit_weight": 1.0, "batch": "M1"},
	"repair": {"layer": LAYER_SUPPLY, "crate_size": 5, "unit_weight": 1.0, "batch": "M1"},
	"fuel": {"layer": LAYER_SUPPLY, "crate_size": 5, "unit_weight": 1.2, "batch": "M1"},
	"shirt": {"layer": LAYER_SUPPLY, "crate_size": 5, "unit_weight": 0.6, "batch": "M1"},
}

## 旧 11 类 -> 新表的**只读**别名（L-01）。给"还在按旧名查"的代码一个出口，
## 不做反向映射，也不给旧链路回写。三条被砍的加工线（log 原木 / plank 木板 /
## part 零件）并入 bmats / ingot —— 20 人局里它们没有独立产线。
const ALIAS := {
	"scrap": "scrap", "cell": "cell", "ore": "ore",
	"ingot": "ingot", "energy": "energy",
	"ammo": "ammo", "repair": "repair", "fuel": "fuel",
	"log": "bmats", "plank": "bmats", "part": "ingot",
}

# ---------------------------------------------------------------- 配方（表驱动，允许多出口）
## `site` 决定这条配方在哪种设施里下（refinery 吃 RAW 出 MAT，factory 吃 MAT 出 SUPPLY）；
## `ins` 是投入表（可多种），`out_n` 是每批产出**单位数**。
## SUPPLY 的产出按箱记：out_n = 箱数 × crate_size，出厂即箱（L-03）。
## 同一个 `out` 出现两次 = 两种做法（这里是 scrap 的双出口）。
const RECIPES: Array[Dictionary] = [
	{"id": "r_bmats", "site": "refinery", "out": "bmats",
		"ins": {"scrap": 20.0}, "out_n": 10.0, "time": 25.0, "batch": "M1"},
	{"id": "r_ingot_scrap", "site": "refinery", "out": "ingot",
		"ins": {"scrap": 30.0}, "out_n": 3.0, "time": 35.0, "batch": "M1"},
	{"id": "r_coke", "site": "refinery", "out": "coke",
		"ins": {"coal": 20.0}, "out_n": 12.0, "time": 30.0, "batch": "M1"},
	{"id": "r_ingot", "site": "refinery", "out": "ingot",
		"ins": {"ore": 12.0}, "out_n": 4.0, "time": 30.0, "batch": "M1"},
	{"id": "r_energy", "site": "refinery", "out": "energy",
		"ins": {"cell": 10.0}, "out_n": 3.0, "time": 30.0, "batch": "M1"},
	{"id": "f_ammo", "site": "factory", "out": "ammo",
		"ins": {"bmats": 20.0}, "out_crates": 4.0, "time": 30.0, "batch": "M1"},
	{"id": "f_repair", "site": "factory", "out": "repair",
		"ins": {"bmats": 12.0, "ingot": 2.0}, "out_crates": 3.0, "time": 35.0, "batch": "M1"},
	{"id": "f_fuel", "site": "factory", "out": "fuel",
		"ins": {"coke": 12.0}, "out_crates": 3.0, "time": 30.0, "batch": "M1"},
	{"id": "f_shirt", "site": "factory", "out": "shirt",
		"ins": {"bmats": 12.0}, "out_crates": 2.0, "time": 60.0, "batch": "M1"},
]

# ---------------------------------------------------------------- 配置分组
const GROUPS: Array[String] = ["mats", "tool", "recipe", "crate", "store", "scale"]
## L-40 的面板口径：六个对外分组。`order/base/haul` 保存时会映射进
## 运行时的 scale/store/crate，旧分组继续存在到 v1 下线。
const EDITOR_GROUPS: Array[String] = ["mats", "recipe", "crate", "order", "base", "haul"]
const EDITOR_GROUP_TARGET := {
	"mats": "mats", "recipe": "recipe", "crate": "crate",
	"order": "scale", "base": "store", "haul": "crate",
}

const BASE_MATS := {
	"regen_restore": 0.30,          # 采空后回来多少比例
	# 资源田共享且暂不枯竭：1 = 无限（不扣存量、无回料冷却），0 = 走旧的枯竭/再生
	"field_infinite": 1.0,
	# 资源田：存量 / 单次读条 秒 / 单次产出 / 采空冷却 秒（L-05 三档）
	"cap_scrap": 180.0, "time_scrap": 4.0, "amt_scrap": 6.0, "regen_scrap": 150.0,
	"cap_coal": 150.0, "time_coal": 4.5, "amt_coal": 5.0, "regen_coal": 240.0,
	"cap_ore": 110.0, "time_ore": 6.0, "amt_ore": 4.0, "regen_ore": 360.0,
	"cap_cell": 90.0, "time_cell": 6.0, "amt_cell": 4.0, "regen_cell": 360.0,
	# 散装重量 kg / 装箱规格（L-06 / L-03）
	"w_bmats": 0.8, "w_ingot": 2.0, "w_fuel": 1.2, "w_ore": 1.0,
	"w_scrap": 0.8, "w_coal": 0.8, "w_cell": 1.0, "w_coke": 1.2,
	"w_energy": 1.2, "w_ammo": 1.0, "w_repair": 1.0, "w_shirt": 0.6,
	"cs_bmats": 100.0, "cs_ingot": 40.0, "cs_coke": 60.0, "cs_energy": 30.0,
	"cs_ammo": 5.0, "cs_repair": 5.0, "cs_fuel": 5.0, "cs_shirt": 5.0,
}

## 工具 × 物资 的二维系数（L-04）：读条 = 表值 × t_<tool>，产出 = 表值 × a_<tool>。
## 免工具的物资徒手就是 1.0；要工具的物资**没有对应工具时直接拒**（不是打折）。
const BASE_TOOL := {
	"t_none": 1.0, "a_none": 1.0,
	"t_sledge": 1.0, "a_sledge": 1.0,
}

## 采集工具门槛：空字符串 = 徒手/小锤就行
const TOOL_OF := {"scrap": "", "coal": "", "ore": "sledge", "cell": "sledge"}
const TOOL_NAMES := {"": "徒手/小锤", "sledge": "大锤"}

const BASE_CRATE := {
	"tx_crate": 4.0,                # 单笔存取上限（箱）
	"tx_bulk": 40.0,                # 单笔存取上限（散装单位）
	"trunk_crates_small": 2.0,      # 越野
	"trunk_crates_medium": 4.0,     # 皮卡
	"trunk_crates_large": 8.0,      # 卡车
	# L-21 载重惩罚（满载目标值；空载到满载线性插值）
	"load_speed_mult": 0.80,
	"load_accel_mult": 0.65,
	"load_turn_mult": 0.70,
	"load_fuel_mult": 1.25,
	# L-25 NPC 托运：只接整箱，按箱 × 距离计价
	"haul_base": 15.0,
	"haul_per_crate_m": 0.05,
	"haul_fog_weight": 0.8,
	# L-34/L-35 最小联动（账本级；完整 AI 装甲模型后续接管）
	"garrison_ammo": 1.0,
	"garrison_repair": 1.0,
	"garrison_radius": 20.0,
	"vision_t0": 36.0,
	"vision_t1": 27.0,
	"vision_t2": 16.0,
	"vision_t3": 0.0,
}

## 库容（上限一律按**单位**写：补给类写成 箱数 × crate_size 之后的值）
const BASE_STORE := {
	"cap_ammo": 800.0, "cap_repair": 400.0, "cap_fuel": 400.0, "cap_shirt": 200.0,
	"cap_bmats": 1200.0, "cap_coke": 400.0, "cap_ingot": 60.0, "cap_energy": 540.0,
	"cap_scrap": 600.0, "cap_coal": 600.0, "cap_ore": 400.0, "cap_cell": 300.0,
	"front_mult": 0.5,              # 前线库 ×0.5（§15.3）
}

## 20 人局标定（L-49）
const BASE_SCALE := {
	"base_count": 3.0,              # 前线基地数
	"rate_ammo": 0.0,               # 时间消耗全部停用
	"rate_repair": 0.0,
	"rate_energy": 0.0,
	"rate_fuel": 0.0,
	"shirt_start": 20.0,            # 每基地起始兵员补给 / 可用复活次数
	"respawn_cost": 1.0,            # 本队每次前线复活扣除的兵员补给
	"buffer_min": 12.0,             # 兼容旧标定量；新规则不再按分钟判定
	"start_stock_min": 24.0,        # 兼容旧标定量；新规则不再铺四类起始库存
	"queue_per_kind": 3.0,          # 每补给/材料类别队列上限（§15.3）
	"queue_per_player": 2.0,        # 单人同时在产上限
	"expire_sec": 300.0,            # 个人单充公
	"auto_on": 1.0,                 # 后方自动底盘产能开关
	"auto_rate": 0.30,              # ≈ 需求 30%，只产材料不产成品（L-51）
	"auto_mat_mult": 1.3,           # 玩家跑链时，自动底盘把材料供给乘到 1.3 倍
	"worker_units_per_min": 9.0,    # 单人每分钟能送到前线的补给单位（L-53 模拟口径：
									#   一趟 40 单位 ÷ 4.4 分钟 ≈ 9 —— 见移植说明 §3）
	"coin_per_unit": 4.0,           # 一键补给结算
	"coin_urgent_max": 2.0,         # 紧急度 1.0~2.0 倍（L-18）
}

# ---------------------------------------------------------------- 运行时取值
static var _runtime: Dictionary = {}
static var _booted := false


static func boot() -> void:
	_runtime.clear()
	var t := LogiMatsTuning.table()
	for g in GROUPS:
		var name := str(g)
		var merged := base_group(name).duplicate()
		var over := (t.by_key.get(name, {}) as Dictionary)
		for k in over:
			merged[k] = over[k]
		_runtime[name] = merged
	for g in EDITOR_GROUPS:
		var target := str(EDITOR_GROUP_TARGET.get(str(g), str(g)))
		if not _runtime.has(target):
			_runtime[target] = base_group(target).duplicate()
		var merged2 := _runtime[target] as Dictionary
		var over2 := (t.by_key.get(str(g), {}) as Dictionary)
		for k in over2:
			merged2[str(k)] = over2[k]
	_booted = true


static func base_group(group: String) -> Dictionary:
	match group:
		"mats":
			return BASE_MATS
		"tool":
			return BASE_TOOL
		"recipe":
			return _recipe_base()
		"crate":
			return BASE_CRATE
		"store":
			return BASE_STORE
		"scale":
			return BASE_SCALE
		"order":
			return BASE_SCALE
		"base":
			return BASE_STORE
		"haul":
			return BASE_CRATE
	return {}


## 配方分组的基线：把 RECIPES 摊平成 `<id>_time` / `<id>_out` / `<id>_in_<kind>`
## 注意：**这里不能调 `num()`** —— boot() 就是它自己发起的，
## 在基线里回头读运行时表会无限递归，所以一律读 const。
static func _recipe_base() -> Dictionary:
	var out: Dictionary = {}
	for r in RECIPES:
		var id := str(r.get("id", ""))
		out[id + "_out"] = _base_out_units(r)
		out[id + "_time"] = float(r.get("time", 30.0))
		for k in (r.get("ins", {}) as Dictionary):
			out["%s_in_%s" % [id, str(k)]] = float((r.get("ins", {}) as Dictionary).get(k, 0.0))
	return out


## 基线产出单位（SUPPLY 按箱 × crate_size，crate_size 也读 const）
static func _base_out_units(r: Dictionary) -> float:
	var out_kind := str(r.get("out", ""))
	var cs := float((MATS.get(out_kind, {}) as Dictionary).get("crate_size", 0))
	if r.has("out_crates"):
		return float(r.get("out_crates", 1.0)) * cs
	return float(r.get("out_n", 1.0))


static func _group(group: String) -> Dictionary:
	if not _booted:
		boot()
	if not _runtime.has(group):
		_runtime[group] = base_group(group).duplicate()
	return _runtime.get(group, {}) as Dictionary


static func num(group: String, key: String, fallback := 0.0) -> float:
	return float(_group(group).get(key, fallback))


static func int_num(group: String, key: String, fallback := 0) -> int:
	return int(num(group, key, float(fallback)))


static func effective(group: String) -> Dictionary:
	return _group(group).duplicate()


## 运行时改一个值（GM 面板的旋钮用：改完立刻生效，不必写回 .tres）
static func set_num(group: String, key: String, value: float) -> void:
	_group(group)[key] = value


# ---------------------------------------------------------------- 物资查询

static func layer_of(kind: String) -> String:
	return str((MATS.get(kind, {}) as Dictionary).get("layer", ""))


static func is_raw(kind: String) -> bool:
	return RAW.has(kind)


static func is_mat(kind: String) -> bool:
	return MAT.has(kind)


static func is_supply(kind: String) -> bool:
	return SUPPLY.has(kind)


static func kind_name(kind: String) -> String:
	return str(KIND_NAMES.get(kind, kind))


static func layer_name(layer: String) -> String:
	return str(LAYER_NAMES.get(layer, layer))


## 旧 11 类别名 -> 新 12 类（没有映射的原样返回）
static func alias(kind: String) -> String:
	return str(ALIAS.get(kind, kind))


static func item_id(kind: String) -> String:
	return str(ITEM_ID.get(kind, ""))


## 装箱规格（0 = 这种物资不装箱）
static func crate_size(kind: String) -> int:
	if SUPPLY.has(kind) or MAT.has(kind):
		return int(num("mats", "cs_" + kind, float((MATS.get(kind, {}) as Dictionary).get("crate_size", 0))))
	return 0


## 散装单件重量 kg
static func unit_weight(kind: String) -> float:
	return num("mats", "w_" + kind, float((MATS.get(kind, {}) as Dictionary).get("unit_weight", 1.0)))


## 一箱的净重（箱装时才用得上）
static func crate_weight(kind: String) -> float:
	return unit_weight(kind) * float(crate_size(kind)) * 0.2


static func form_of(kind: String) -> String:
	if kind == "fuel":
		return "liquid"
	if kind == "ore":
		return "dump"
	return "crate" if crate_size(kind) > 0 and SUPPLY.has(kind) else "bulk"


static func form_name(form: String) -> String:
	match form:
		"crate": return "箱装"
		"bulk": return "散装"
		"liquid": return "液体"
		"dump": return "自卸/平板"
	return form


# ---------------------------------------------------------------- 采集点（L-04 / L-05）

static func node_capacity(kind: String) -> float:
	return num("mats", "cap_" + kind, 180.0)


## 采集一次读条：表值 × 工具系数
static func node_time(kind: String, tool := "") -> float:
	return num("mats", "time_" + kind, 4.0) * num("tool", "t_" + _tool_key(tool), 1.0)


## 采集一次产出：表值 × 工具系数
static func node_amount(kind: String, tool := "") -> float:
	return num("mats", "amt_" + kind, 6.0) * num("tool", "a_" + _tool_key(tool), 1.0)


## 采空后的再生冷却（L-05 三档：150 / 240 / 360 秒）
static func regen_sec(kind: String) -> float:
	return num("mats", "regen_" + kind, 240.0)


static func regen_restore() -> float:
	return num("mats", "regen_restore", 0.30)


## 资源田无限（两队共享、暂不枯竭）：采集不扣存量、没有回料冷却。
## 关掉（0）就回到 L-05 的枯竭 / 三档再生老路子。
static func field_infinite() -> bool:
	return num("mats", "field_infinite", 1.0) > 0.5


static func tool_of(kind: String) -> String:
	return str(TOOL_OF.get(kind, ""))


static func tool_name(tool: String) -> String:
	return str(TOOL_NAMES.get(tool, tool))


## 这种物资要不要工具。`tool` 传 "" 表示没带
static func tool_ok(kind: String, tool := "") -> bool:
	return tool_of(kind) == "" or tool == tool_of(kind)


static func _tool_key(tool: String) -> String:
	return "sledge" if tool == "sledge" else "none"


# ---------------------------------------------------------------- 配方查询（L-02）

static func recipe_by_id(id: String) -> Dictionary:
	for r in RECIPES:
		if str(r.get("id", "")) == id:
			return _live(r)
	return {}


## 跑当前数值的配方（覆盖层生效后）
static func _live(r: Dictionary) -> Dictionary:
	var id := str(r.get("id", ""))
	var out_kind := str(r.get("out", ""))
	var ins: Dictionary = {}
	for k in (r.get("ins", {}) as Dictionary):
		ins[str(k)] = num("recipe", "%s_in_%s" % [id, str(k)],
			float((r.get("ins", {}) as Dictionary).get(k, 0.0)))
	return {
		"id": id, "site": str(r.get("site", "")), "out": out_kind, "ins": ins,
		"out_n": recipe_out_units(r), "time": num("recipe", id + "_time",
			float(r.get("time", 30.0))), "batch": str(r.get("batch", "M1")),
	}


## SUPPLY 的产出写成箱，运行时按 crate_size 折成单位
static func recipe_out_units(r: Dictionary) -> float:
	var id := str(r.get("id", ""))
	if r.has("out_crates"):
		return num("recipe", id + "_out",
			float(r.get("out_crates", 1.0)) * float(crate_size(str(r.get("out", "")))))
	return num("recipe", id + "_out", float(r.get("out_n", 1.0)))


## 一种原料的全部出口（L-02 的核心：同一原料能排出两种订单）
static func recipes_for_input(kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in RECIPES:
		var ins := (r.get("ins", {}) as Dictionary)
		if ins.has(kind):
			out.append(_live(r))
	return out


## 产出某种物资的全部做法
static func recipes_for_output(kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in RECIPES:
		if str(r.get("out", "")) == kind:
			out.append(_live(r))
	return out


## 某种设施能下的全部配方
static func recipes_of_site(site_role: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in RECIPES:
		if str(r.get("site", "")) == site_role:
			out.append(_live(r))
	return out


# ---------------------------------------------------------------- 库容与运力（L-06 / L-28）

static func tx_max(is_crate: bool) -> float:
	return num("crate", "tx_crate", 4.0) if is_crate else num("crate", "tx_bulk", 40.0)


## 某种物资在一个库里的上限（单位）。`front` = 前线库打对折。
static func cap_of(kind: String, front := false) -> float:
	var c := num("store", "cap_" + kind, 400.0)
	if front:
		c *= num("store", "front_mult", 0.5)
	return c


## 后备箱格数 -> 能装几箱（§15.4：越野 2 / 皮卡 4 / 卡车 8）
## L-21 会接管这张表，这里先按同口径给 L-52 的一键清单用。
static func crate_cap(trunk_slots: int) -> int:
	if trunk_slots <= 0:
		return 0
	if trunk_slots <= 4:
		return int(num("crate", "trunk_crates_small", 2.0))
	if trunk_slots <= 12:
		return int(num("crate", "trunk_crates_medium", 4.0))
	return int(num("crate", "trunk_crates_large", 8.0))


# ---------------------------------------------------------------- 20 人局标定（L-49 / L-53）

## 新规则：前线基地没有时间消耗。旧接口保留给读数和旧工具，恒为 0。
static func burn_per_min(kind: String, per_base := true) -> float:
	return 0.0


## 本队在前线基地复活一次需要多少份兵员补给。
static func respawn_cost() -> float:
	return maxf(1.0, floorf(num("scale", "respawn_cost", 1.0)))


## 一个基地 12 分钟（buffer）需要多少单位
static func demand_window(kind: String, minutes := 0.0) -> float:
	var m := minutes if minutes > 0.0 else num("scale", "buffer_min", 12.0)
	return burn_per_min(kind) * m


## 起始库存 = start_stock_min 分钟的消耗量
static func start_stock(kind: String) -> float:
	return burn_per_min(kind) * num("scale", "start_stock_min", 12.0)


## 维持全场基地所需的**材料**分钟需求（从 SUPPLY 配方反推，不是写死的）
static func mat_demand_per_min() -> Dictionary:
	var need: Dictionary = {}
	for k in CONSUME:
		var r := burn_per_min(k, false)
		if r <= 0.0:
			continue
		if MAT.has(k):
			need[k] = float(need.get(k, 0.0)) + r
			continue
		for rec in recipes_for_output(k):
			if str(rec.get("site", "")) != "factory":
				continue
			var out_n := float(rec.get("out_n", 0.0))
			if out_n <= 0.0:
				continue
			for ik in (rec.get("ins", {}) as Dictionary):
				if MAT.has(str(ik)):
					var amt := float((rec.get("ins", {}) as Dictionary).get(ik, 0.0))
					need[str(ik)] = float(need.get(str(ik), 0.0)) + r * amt / out_n
	return need


## 后方自动底盘产能：需求的 auto_rate 倍，只产 MAT（L-51）
static func auto_mat_per_min() -> Dictionary:
	var rate := num("scale", "auto_rate", 0.30)
	var need := mat_demand_per_min()
	var out: Dictionary = {}
	for k in need:
		out[str(k)] = float(need.get(k, 0.0)) * rate
	return out
