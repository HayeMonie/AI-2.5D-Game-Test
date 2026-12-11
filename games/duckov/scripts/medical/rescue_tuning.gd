class_name RescueTuning
extends RefCounted
## 医疗救助核心闭环的配置表。
##
## 数值统一放在 `data/tuning/rescue.tres`，表缺失时退回下面这份出厂值。
## 倒地时间、扶人读条、AED 效果和爬行速度都只从这里读，救助状态机里不再写死。

const TABLE_PATH := "res://games/duckov/data/tuning/rescue.tres"

static var DOWNED_TIME := 30.0
static var CRAWL_SPEED := 0.8
static var REVIVE_RANGE := 2.0
static var REVIVE_BREAK_RANGE := 2.5
static var REVIVE_TIME := 4.0
static var REVIVE_RATIO := 0.30
static var AED_TIME := 2.5
static var AED_RATIO := 0.50
static var MARKER_RANGE := 30.0
static var DOWNED_DAMAGE_TIME_SCALE := 0.2
## BUG.58：DOWNED 期间长按「主动死亡」的确认时长（秒）。防误触靠这一条，
## 裁决计时跑在权威侧；纯客户端只画进度。
static var GIVE_UP_HOLD := 1.2

static var _table: TuningTable = null
static var _loaded := false


static func table() -> TuningTable:
	if _loaded:
		return _table
	_loaded = true
	_table = load(TABLE_PATH) as TuningTable
	if _table == null:
		push_warning("[rescue] 读不到配置 %s，使用代码基线" % TABLE_PATH)
		_table = TuningTable.new()
	return _table


static func boot() -> void:
	var t := table()
	DOWNED_TIME = _f(t, "downed_time", DOWNED_TIME)
	CRAWL_SPEED = _f(t, "crawl_speed", CRAWL_SPEED)
	REVIVE_RANGE = _f(t, "revive_range", REVIVE_RANGE)
	REVIVE_BREAK_RANGE = _f(t, "revive_break_range", REVIVE_BREAK_RANGE)
	REVIVE_TIME = _f(t, "revive_time", REVIVE_TIME)
	REVIVE_RATIO = clampf(_f(t, "revive_ratio", REVIVE_RATIO), 0.0, 1.0)
	AED_TIME = _f(t, "aed_time", AED_TIME)
	AED_RATIO = clampf(_f(t, "aed_ratio", AED_RATIO), 0.0, 1.0)
	MARKER_RANGE = _f(t, "marker_range", MARKER_RANGE)
	DOWNED_DAMAGE_TIME_SCALE = maxf(
		_f(t, "downed_damage_time_scale", DOWNED_DAMAGE_TIME_SCALE), 0.0)
	GIVE_UP_HOLD = clampf(_f(t, "give_up_hold", GIVE_UP_HOLD), 0.3, 10.0)


static func reload() -> void:
	_loaded = false
	_table = null
	boot()


static func _f(t: TuningTable, key: String, fallback: float) -> float:
	if t == null:
		return fallback
	return float(t.value(key, fallback))
