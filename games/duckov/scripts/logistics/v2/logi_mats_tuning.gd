class_name LogiMatsTuning
extends RefCounted
## 后勤 v2 数值的配置入口：`data/tuning/logi_v2.tres`（数值编辑器里叫"后勤 v2"）。
##
## 和 v1 `LogiTuning` 完全同款：**不跑生成器**。数值本来就是运行时从
## `LogiMats.num()` 读的，所以"保存 + 应用到数据"只是把表合并进
## `LogiMats` 的运行时字典，下一次采集 / 精炼 / 消耗就吃到新值。
##
## `by_key` 的键就是 `LogiMats.EDITOR_GROUPS` 里的分组名。
## 没写进表的字段 = 用 `logi_mats.gd` 里的出厂基线。

const TABLE := "logi_v2"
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
		push_warning("[logi-v2-tuning] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "后勤 v2"
	_cache = t
	return t


## "应用到数据"：合并进 LogiMats 的运行时字典。
static func apply() -> void:
	reload()
	LogiMats.boot()


## 编辑器左边"＋ 分组"下拉里能选的分组。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in LogiMats.EDITOR_GROUPS:
		out.append(str(g))
	return out


## 某个分组能填哪些字段（= 代码基线里已经有的键）
static func field_keys(group: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for k in LogiMats.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out


static func group_label(group: String) -> String:
	match group:
		"mats":
			return "物资 / 资源田"
		"recipe":
			return "配方（多出口）"
		"crate":
			return "箱装与运力"
		"order":
			return "订单与产能"
		"base":
			return "基地与库容"
		"haul":
			return "托运与载重"
	return group


## 字段名 -> 中文标签。没列出的显示字段名本身。
static func label_of(key: String) -> String:
	var labels := {
		"regen_restore": "采空回料比例",
		"field_infinite": "资源田无限（暂不枯竭）",
		"front_mult": "前线库容倍率",
		"tx_crate": "单笔上限（箱）", "tx_bulk": "单笔上限（散装）",
		"trunk_crates_small": "越野车箱位", "trunk_crates_medium": "皮卡箱位",
		"trunk_crates_large": "卡车箱位",
		"base_count": "前线基地数", "buffer_min": "够用的库存 分钟",
		"start_stock_min": "起始库存 = 几分钟消耗",
		"queue_per_kind": "每类别队列上限", "queue_per_player": "单人同时在产上限",
		"expire_sec": "个人单充公 秒",
		"auto_on": "自动底盘产能开关", "auto_rate": "自动产能占需求比例",
		"auto_mat_mult": "自动底盘材料倍率",
		"worker_units_per_min": "单人每分钟送达量（模拟口径）",
		"coin_per_unit": "每单位补给金币", "coin_urgent_max": "紧急度最高倍率",
		"shirt_start": "每基地起始兵员补给",
		"respawn_cost": "本队每次前线复活成本",
		"t_none": "徒手读条倍率", "a_none": "徒手产出倍率",
		"t_sledge": "大锤读条倍率", "a_sledge": "大锤产出倍率",
	}
	if labels.has(key):
		return str(labels[key])
	# cap_ / time_ / amt_ / regen_ / w_ / cs_ 前缀按物资名拼
	var prefixes := {"cap": "资源田存量", "time": "采集读条 秒", "amt": "单次产出",
		"regen": "采空再生 秒", "w": "单件重量 kg", "cs": "每箱单位数"}
	for p in prefixes:
		if key.begins_with(p + "_"):
			var kind := key.substr(p.length() + 1)
			return "%s · %s" % [LogiMats.kind_name(kind), str(prefixes[p])]
	if key.find("_in_") > 0:
		var parts := key.split("_in_")
		return "%s 投入 %s" % [parts[0], LogiMats.kind_name(parts[1])]
	if key.ends_with("_out"):
		return "%s 每批产出" % key.substr(0, key.length() - 4)
	if key.ends_with("_time"):
		return "%s 每批 秒" % key.substr(0, key.length() - 5)
	return key
