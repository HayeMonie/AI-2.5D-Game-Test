class_name LogiTuning
extends RefCounted
## 后勤数值的配置入口：`data/tuning/logi.tres`（数值编辑器里叫"后勤"）。
##
## 和锈潮表一个路子：**不跑生成器**。数值本来就是运行时从 `LogiDefs.num()` 读的，
## 所以"保存 + 应用到数据"只是把表合并进 `LogiDefs` 的运行时字典，
## 下一次采集 / 精炼 / 据点结算就吃到新值。
##
## 结构：`by_key` 的键就是 `LogiDefs.GROUPS` 里的分组名
## （node / refine / stockpile / outpost / transport / score）。
## 没写进表的字段 = 用 `logi_defs.gd` 里的出厂基线。

const TABLE := "logi"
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
		push_warning("[logi-tuning] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "后勤"
	_cache = t
	return t


## "应用到数据"：合并进 LogiDefs 的运行时字典。
static func apply() -> void:
	reload()
	LogiDefs.boot()


## 编辑器左边"＋ 分组"下拉里能选的分组。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in LogiDefs.GROUPS:
		out.append(str(g))
	return out


## 编辑器里字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	# 采集点
	"capacity": "总存量", "harvest_time": "采集一次读条 秒",
	"harvest_amount": "一次采出多少",
	"depleted_cooldown": "采空后多久回一点 秒",
	"depleted_restore": "回来时恢复到初始的比例",
	"cap_scrap": "锈料容量倍率", "cap_cell": "精核容量倍率",
	"amount_scrap": "锈料单次产出倍率", "amount_cell": "精核单次产出倍率",
	"time_scrap": "锈料读条倍率", "time_cell": "精核读条倍率",
	# 精炼
	"queue_max": "队列上限", "batch_time": "单批耗时 秒",
	"safe_rate": "安全区产能倍率", "front_rate": "前线产能倍率",
	"ammo_in": "弹药箱 每批投料", "ammo_out": "弹药箱 每批产出",
	"ammo_time": "弹药箱 单批 秒",
	"repair_in": "维修件 每批投料", "repair_out": "维修件 每批产出",
	"repair_time": "维修件 单批 秒",
	"energy_in": "能源块 每批投料", "energy_out": "能源块 每批产出",
	"energy_time": "能源块 单批 秒",
	"fuel_in": "燃油 每批投料", "fuel_out": "燃油 每批产出",
	"fuel_time": "燃油 单批 秒",
	# 库存
	"per_tx_max": "单笔存取上限", "safe_mult": "安全区总库容量倍率",
	"cap_ammo": "弹药箱容量倍率", "cap_repair": "维修件容量倍率",
	"cap_energy": "能源块容量倍率", "cap_fuel": "燃油容量倍率",
	# 据点
	"tick": "结算间隔 秒", "buffer": "够用的库存 分钟",
	"ammo_rate": "每分钟烧弹药箱", "repair_rate": "每分钟烧维修件",
	"energy_rate": "每分钟烧能源块", "fuel_rate": "每分钟烧燃油",
	"tier_t1": "T1 满足率下限", "tier_t2": "T2 满足率下限",
	"decay_mult": "全局消耗倍率",
	# 运输
	"foot_slots": "徒步基础携带量", "trunk_per_slot": "后备箱每格装几个",
	"haul_base": "托运起步价 金币", "haul_per_unit_m": "托运 每单位每米 金币",
	"fog_mult": "全程穿雾的价格倍率", "fog_samples": "穿雾系数采样点数",
	# 战地分
	"coin_per_deliver": "投递 1 单位的金币", "coin_per_haul_m": "每单位运 1 米的金币",
	"coin_per_batch": "精炼一批的金币",
	"exp_drive_per_unit": "每单位 → 驾驶经验",
	"exp_eng_per_batch": "每批 → 工程经验",
}


## 某个分组能填哪些字段（= 代码基线里已经有的键；想加新键得先加到基线里）。
static func field_keys(group: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for k in LogiDefs.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out


## 分组名的中文说明，显示在面板顶部那行灰字里。
static func group_label(group: String) -> String:
	match group:
		"node":
			return "采集点"
		"refine":
			return "精炼"
		"stockpile":
			return "库存"
		"outpost":
			return "据点"
		"transport":
			return "运输"
		"score":
			return "战地分"
	return group


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))
