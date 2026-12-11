class_name EconomyTuning
extends RefCounted
## 经济数值的配置入口：`data/tuning/economy.tres`（数值编辑器里叫"经济"）。
##
## 和锈潮 / 后勤两张表一个路子：**不跑生成器**。数值本来就是运行时从
## `EconomyDefs.num()` 读的，所以"保存 + 应用到数据"只是把表合并进
## `EconomyDefs` 的运行时字典，下一次买卖 / 运输 / 结算就吃到新值。
##
## 结构：`by_key` 的键就是 `EconomyDefs.GROUPS` 里的分组名
## （freight / score / supply / right / transport / redeem / split / progress /
##  season / repair）。没写进表的字段 = 用 `economy_defs.gd` 里的出厂基线。

const TABLE := "economy"
const DIR := "res://games/duckov/data/tuning"

static var _cache: TuningTable = null


static func reload() -> void:
	_cache = null


## 读表。文件不存在时给一张空的（编辑器里可以照样往里加条目）。
static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := "%s/%s.tres" % [DIR, TABLE]
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[economy-tuning] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "经济"
	_cache = t
	return t


## "应用到数据"：合并进 EconomyDefs 的运行时字典。
static func apply() -> void:
	reload()
	EconomyDefs.boot()


## 编辑器左边"＋ 分组"下拉里能选的分组。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in EconomyDefs.GROUPS:
		out.append(str(g))
	return out


## 编辑器里字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	# A 货运轨
	"gold_per_unit": "交货 1 单位的金币",
	"safe_mult": "安全区设施价格倍率",
	"front_mult": "前线设施价格倍率",
	"gold_per_batch": "精炼一批的金币",
	"reach": "按 E 的距离",
	# B 战地分
	"capture": "占点 分", "destroy": "摧毁 分", "revive": "扶人 分",
	"repair": "维修造事 分", "haul": "运送 分", "assault": "攻坚 分",
	"escort": "护送 分",
	# 供给系数
	"per_unit": "每上市 1 单位压低多少",
	"tau": "上市量回落时间常数 秒",
	"min_factor": "供给系数地板",
	"max_factor": "供给系数天花板",
	"listed_cap": "单品类上市量记账上限",
	# 权限层
	"gear_upgrade_cost": "装备升级 金币",
	"safe_build_cost": "安全区建造 金币",
	"adv_gear_cost": "高级装备 金币",
	"gear_upgrade_progress_need": "装备升级 需拆设备台数",
	"safe_build_progress_need": "安全区建造 需拆设备台数",
	"adv_gear_progress_need": "高级装备 需拆设备台数",
	"adv_season_need": "高级装备 需赛季进度",
	# 运输
	"gold_per_unit_m": "每单位每米 金币",
	"fog_mult": "全程穿雾的价格倍率",
	"fog_samples": "穿雾系数采样点数",
	"vehicle_flat": "用车一趟的固定开销",
	"fuel_per_m": "用车每米油耗折金币",
	"foot_free": "徒步免费（1=免费）",
	"core_escort_free": "核心护送免费（1=免费）",
	# 维修
	"rust_surcharge": "满锈蚀的加价幅度",
	"eng_discount_per_level": "每级工程的折扣",
	"eng_max_discount": "工程折扣上限",
	# 赎回
	"window_hours": "赎回窗口 小时",
	"base_mult": "赎回倍率",
	"gen_mult": "每高一代的折价",
	"free_per_raid": "每局免费件数",
	"expire_gen_step": "逾期代数 +几",
	# 分流
	"gold_rate": "战地分 → 金币",
	"exp_rate": "战地分 → 经验值",
	# 世界推进
	"per_step": "每拆几台算一步",
	"density_drop": "每步密度下降",
	"density_start": "出厂密度",
	"density_min": "密度地板",
	"safe_penalty": "推到底时收益降到多少",
	# 赛季重置
	"reset_density": "重置后密度",
	"gen_step": "重置代数冲刷 +几",
	"safe_shrink": "安全区收缩比例",
	"keep_gold": "现金不清零（勿改）",
}


## 某个分组能填哪些字段（= 代码基线里已经有的键；想加新键得先加到基线里）。
static func field_keys(group: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for k in EconomyDefs.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out


## 分组名的中文说明，显示在面板顶部那行灰字里。
static func group_label(group: String) -> String:
	match group:
		"freight":
			return "货运轨"
		"score":
			return "战地分"
		"supply":
			return "供给系数"
		"right":
			return "权限层"
		"transport":
			return "运输成本"
		"redeem":
			return "装备赎回"
		"split":
			return "局末分流"
		"progress":
			return "世界推进"
		"season":
			return "赛季重置"
		"repair":
			return "维修保养"
	return group


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))
