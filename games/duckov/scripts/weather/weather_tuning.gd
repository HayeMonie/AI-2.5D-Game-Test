class_name WeatherTuning
extends RefCounted
## 天气与昼夜数值的配置入口：`data/tuning/weather.tres`（数值编辑器里叫"天气"）。
##
## 和 `RustTuning` 一个规矩：不需要跑生成器；"应用到数据"只是把表合并进
## `WeatherDefs` 的运行时字典（`WeatherDefs.boot()` 重读一次即生效）。
##
## 结构：`by_key` 的键就是 `WeatherDefs.GROUPS` 里的分组名
## （clock / sampling / phase / light / rain_fx / sunny / cloudy / rainy / storm_i / storm_ii / snow）。
## 没写进表的字段 = 用 `weather_defs.gd` 里的策划案基线。
##
## 已接入数值编辑器（tuning_editor.gd 表清单里的"天气"）：面板改完
## 「应用到数据」走 `apply()`，热重载同一条路；缺文件时 `table()` 给一张空表并告警。

const TABLE := "weather"
const DIR := "res://games/duckov/data/tuning"

static var _cache: TuningTable = null


static func reload() -> void:
	_cache = null


## 读表。文件不存在时给一张空的。
static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := "%s/%s.tres" % [DIR, TABLE]
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[weather-tuning] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "天气"
	_cache = t
	return t


## "应用到数据"：合并进 WeatherDefs 的运行时字典。
static func apply() -> void:
	reload()
	WeatherDefs.boot()


## 编辑器左边"＋ 分组"下拉里能选的分组。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in WeatherDefs.GROUPS:
		out.append(str(g))
	return out


## 某个分组能填哪些字段（= 代码基线里已经有的键；想加新键得先加到基线里）。
static func field_keys(group: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for k in WeatherDefs.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out


## 分组名的中文说明。
static func group_label(group: String) -> String:
	match group:
		"clock":
			return "压缩时钟"
		"sampling":
			return "降水采样"
		"phase":
			return "昼夜相位（仅白天）"
		"light":
			return "光照基线（BUG.62~64）"
		"rain_fx":
			return "雨点体积（BUG.44）"
		"sunny":
			return "晴"
		"cloudy":
			return "阴"
		"rainy":
			return "雨"
		"storm_i":
			return "风暴 一阶"
		"storm_ii":
			return "风暴 二阶"
		"snow":
			return "雪（留位未实装）"
	return group


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))


## 天气档的中文名（`WeatherService._display()` 与 GM 面板共用这一处）。
## 相位那三个在下面 `LABELS` 里（昼夜与天气共用一对键名），这里只放天气。
static func weather_label(key: String) -> String:
	return str(LABELS_OF.get(key, label_of(key)))


## 天气 key -> 面板 / dump 上的显示名。没列出的退回 `label_of()` 给 key 本身。
const LABELS_OF := {
	"sunny": "晴", "cloudy": "阴", "rainy": "雨",
	"storm_i": "风暴 一阶", "storm_ii": "风暴 二阶",
	"snow": "雪（留位未实装）",
}


## 字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	# 压缩时钟
	"cycle_minutes": "一圈多少分钟",
	"day_hours": "白天几小时", "dusk_hours": "黄昏几小时", "night_hours": "夜间几小时",
	# 降水采样与风暴
	"resample_hours": "每多少局内小时重采一次降水",
	"cloudy_threshold": "转阴的降水阈值", "rainy_threshold": "转雨的降水阈值",
	"contrast": "降水对比度", "frequency": "噪声频率", "offset": "噪声偏移",
	"storm_stage1_hours": "风暴一阶 小时", "storm_stage2_hours": "风暴二阶 小时",
	"storm_sleep_hours": "风暴沉睡 小时（存档字段，v1 不用）",
	# 相位（与天气共用键名，标签取"昼夜"这层）
	"day": "白天", "dusk": "黄昏", "night": "夜间",
	# 雨点体积
	"rainy_width_m": "雨·雨丝宽度 m", "rainy_length_m": "雨·雨丝长度 m",
	"storm_i_width_m": "风暴一阶·雨丝宽度 m", "storm_i_length_m": "风暴一阶·雨丝长度 m",
	"storm_ii_width_m": "风暴二阶·雨丝宽度 m", "storm_ii_length_m": "风暴二阶·雨丝长度 m",
	# 光照
	"sunny_sun": "晴·平行光能量", "sunny_overcast": "晴·阴天混合",
	"sunny_ambient": "晴·环境光乘区",
	"cloudy_sun": "阴·平行光能量", "cloudy_overcast": "阴·阴天混合",
	"cloudy_ambient": "阴·环境光乘区",
	"rainy_sun": "雨·平行光能量", "rainy_overcast": "雨·阴天混合",
	"rainy_ambient": "雨·环境光乘区",
	"storm_i_sun": "风暴一阶·平行光能量", "storm_i_overcast": "风暴一阶·阴天混合",
	"storm_i_ambient": "风暴一阶·环境光乘区",
	"storm_ii_sun": "风暴二阶·平行光能量", "storm_ii_overcast": "风暴二阶·阴天混合",
	"storm_ii_ambient": "风暴二阶·环境光乘区",
	"snow_sun": "雪·平行光能量", "snow_overcast": "雪·阴天混合",
	"snow_ambient": "雪·环境光乘区", "min_sun": "最低平行光能量",
	# 各天气的调制系数
	"noise_radius": "噪音半径乘区", "noise_scale": "噪音强度乘区",
	"noise_ambient": "环境底噪",
	"rust_mult": "锈蚀入量乘区", "vision_mult": "视觉感知乘区",
	"vehicle_grip": "载具抓地乘区", "vehicle_fuel": "载具油耗乘区",
	"weapon_jam": "附加卡壳率",
}
