class_name RaidTuning
extends RefCounted
## 局内循环数值的配置入口：`data/tuning/raid.tres`（数值编辑器里叫"局内循环"）。
## 和 `LogiTuning` 同一套：不跑生成器，改完点"应用到数据"把表合并进 `RaidDefs`
## 的运行时字典，下一次判定就吃到新值。
##
## `by_key` 的键就是 `RaidDefs.GROUPS` 里的分组名（raid / safe）。

const TABLE := "raid"
const DIR := "res://games/duckov/data/tuning"
const _DEFS := preload("res://games/duckov/scripts/raid/raid_defs.gd")

static var _cache: TuningTable = null


static func reload() -> void:
	_cache = null


static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := "%s/%s.tres" % [DIR, TABLE]
	var t := load(path) as TuningTable
	if t == null:
		t = TuningTable.new()
		t.title = "局内循环"
	_cache = t
	return t


static func apply() -> void:
	reload()
	_DEFS.boot()


static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in _DEFS.GROUPS:
		out.append(str(g))
	return out


static func group_label(group: String) -> String:
	match group:
		"raid":
			return "局内循环"
		"safe":
			return "安全区"
	return group


const LABELS := {
	"core_pickup_reach": "核心拾取距离 m",
	"unload_reach": "设施交互点距离 m",
	"escort_sample_m": "护送距离采样步长 m",
	"ally_x": "蓝队安全区 圆心 X", "ally_z": "蓝队安全区 圆心 Z",
	"ally_r": "蓝队安全区 半径 m",
	"enemy_x": "橙队安全区 圆心 X", "enemy_z": "橙队安全区 圆心 Z",
	"enemy_r": "橙队安全区 半径 m",
}


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))


static func field_keys(group: String) -> PackedStringArray:
	var out := PackedStringArray()
	for k in _DEFS.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out
