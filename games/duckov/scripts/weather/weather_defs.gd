class_name WeatherDefs
extends RefCounted
## 天气与昼夜（SYS.9 · S-51 / S-52 / S-62）的数值。
##
## 分两层，和 `RustDefs` 一个规矩：
##   1) 下面这些 const = **策划案基线**（代码里的出厂值）；
##   2) `data/tuning/weather.tres` = 数值编辑器（底部面板 · 数值配置表）写的覆盖层，
##      运行时盖在基线上。
## 取值一律走 `num()` / `weather()` / `effective()`，**不要直接读 const** ——
## 直接读的话在编辑器里改了数也不会生效。
##
## 基线出处：`docs/ref/data/weather.json`（N-17 抽的真相源）与
## `docs/天气系统_策划案_v1.md`。标 `[待调]` 的表示还没有录像/实测锚点。
##
## 天气在这个项目里是**数值调制层**：它只给别的系统提供系数，不封锁区域、
## 不强制避风、不参与胜负判定（S-04 已决定局内无时间限制）。

## 编辑器左边列出的分组名。每个分组 = `weather.tres` 里的一条 `by_key`。
const GROUPS: Array[String] = [
	"clock", "sampling", "phase", "light", "rain_fx",
	"sunny", "cloudy", "rainy", "storm_i", "storm_ii", "snow",
]

## 天气种类。**Snow 留键但 v1 不实现**：`PLAYABLE` 才是状态机会选的四种半。
const WEATHER_KEYS: Array[String] = ["sunny", "cloudy", "rainy", "storm_i", "storm_ii", "snow"]
const PLAYABLE: Array[String] = ["sunny", "cloudy", "rainy", "storm_i", "storm_ii"]

# ---------------------------------------------------------------- 压缩时钟
## 一圈 = 30 分钟真实时间，按真相源 `time_of_day_controller` 的 12 / 4 / 8 拆三段。
## 这个时钟**只驱动天气与光照**：局内没有时间限制（S-04），谁也不许拿它做超时判负。
const CLOCK := {
	"cycle_minutes": 30.0,
	"day_hours": 12.0, "dusk_hours": 4.0, "night_hours": 8.0,
}

# ---------------------------------------------------------------- 降水采样与风暴
## `cloudy_threshold` / `rainy_threshold` / `contrast` / `frequency` / `offset`
## 直接来自真相源 `weather_manager.precipitation`；`storm_stage1/2_hours` = 12 / 12。
## `storm_sleep_hours`（216）只是存档字段：v1 的风暴由里程碑（S-53）触发一次，
## 不进"沉睡 → 复发"的循环，所以这里没有调用方。
const SAMPLING := {
	"resample_hours": 1.0,          # [待调] 每多少局内小时重采一次降水
	"cloudy_threshold": 0.66,
	"rainy_threshold": 0.68,
	"contrast": 1.17,
	"frequency": 0.05,
	"offset": 0.13,
	"storm_stage1_hours": 12.0,
	"storm_stage2_hours": 12.0,
	"storm_sleep_hours": 216.0,
}

# ---------------------------------------------------------------- 相位
## BUG.47：线上只保留白天。时钟继续驱动天气，但不再选择昼夜相位。
## 这个分组只保留 day=1.0，给感知层一个稳定的基准乘区。
const PHASE := {
	"day": 1.0,
}

# ---------------------------------------------------------------- 光照基线
## BUG.62~64：亮度不再由一条 "sunny=1.15 / storm_ii=0.14" 的斜坡单独决定。
## 每个天气档拆成三件独立的事：
##   *_sun      平行光能量（决定直射区和阴影对比）
##   *_overcast 天空灰化程度（保留阴云观感，不靠压暗表达暴雨）
##   *_ambient  环境光乘区（决定背光面 / 阴影里的可读性）
##
## 约束：storm_ii 相对 sunny 的太阳能量下降 ≤ 10%，环境光下降 ≤ 8%；
## display_fx 的画面亮度 / 伽马再兜底不同显示器。target 由 `wx_light_probe`
## 实测，改动后必须重跑。
const LIGHT := {
	"sunny_sun": 1.35, "sunny_overcast": 0.0, "sunny_ambient": 1.25,
	"cloudy_sun": 1.31, "cloudy_overcast": 0.30, "cloudy_ambient": 1.21,
	"rainy_sun": 1.27, "rainy_overcast": 0.48, "rainy_ambient": 1.20,
	"storm_i_sun": 1.24, "storm_i_overcast": 0.62, "storm_i_ambient": 1.18,
	"storm_ii_sun": 1.22, "storm_ii_overcast": 0.72, "storm_ii_ambient": 1.16,
	"snow_sun": 1.30, "snow_overcast": 0.35, "snow_ambient": 1.20,
	"min_sun": 0.85,
}

# ---------------------------------------------------------------- 雨点体积
## BUG.44 / BUG.45：雨丝 QuadMesh 的实际宽 / 长（米）。
## BUG.44 先把宽度压到旧值 60%、长度压到 75%；本轮再按用户要求把
## 宽和长都缩到 BUG.44 基线的 25%。数量与 alpha 不变。
## storm 相对 rainy：宽 1.25× / 1.50×，长 1.1875× / 1.375×，不超过 1.5 倍。
const RAIN_FX := {
	"rainy_width_m": 0.0198,
	"rainy_length_m": 0.30,
	"storm_i_width_m": 0.02475,
	"storm_i_length_m": 0.35625,
	"storm_ii_width_m": 0.0297,
	"storm_ii_length_m": 0.4125,
}

# ---------------------------------------------------------------- 各天气的调制系数
## 字段含义（对应 S-54 / S-55 / S-56 / S-57 / S-58）：
##   noise_radius / noise_scale —— 乘进 `NoiseBus.emit()` 的 `radius_scale` / `scale`
##   noise_ambient              —— 环境底噪（越大越能盖住枪声）
##   rust_mult                  —— 乘进 `AttributesComponent.add_rust()` 的入量
##   vision_mult                —— 乘视觉感知的距离与视锥命中权重
##   vehicle_grip / vehicle_fuel—— 抓地（转向/刹车/极速）与油耗
##   weapon_jam                 —— 附加卡壳率，与 `RustDefs.fog_jam` 分开累加
## 全部 [待调]，等 S-62 对拍；保持"Sunny = 全 1"这个基准不要动。
const SUNNY := {
	"noise_radius": 1.0, "noise_scale": 1.0, "noise_ambient": 0.0,
	"rust_mult": 1.0, "vision_mult": 1.0,
	"vehicle_grip": 1.0, "vehicle_fuel": 1.0,
	"weapon_jam": 0.0,
}
const CLOUDY := {
	"noise_radius": 1.0, "noise_scale": 1.0, "noise_ambient": 0.05,
	"rust_mult": 1.0, "vision_mult": 0.95,
	"vehicle_grip": 1.0, "vehicle_fuel": 1.0,
	"weapon_jam": 0.0,
}
const RAINY := {
	"noise_radius": 0.85, "noise_scale": 0.9, "noise_ambient": 0.3,
	"rust_mult": 1.35, "vision_mult": 0.8,
	"vehicle_grip": 0.85, "vehicle_fuel": 1.1,
	"weapon_jam": 0.02,
}
const STORM_I := {
	"noise_radius": 0.7, "noise_scale": 1.1, "noise_ambient": 0.6,
	"rust_mult": 1.6, "vision_mult": 0.6,
	"vehicle_grip": 0.7, "vehicle_fuel": 1.2,
	"weapon_jam": 0.04,
}
const STORM_II := {
	"noise_radius": 0.55, "noise_scale": 1.25, "noise_ambient": 1.0,
	"rust_mult": 2.0, "vision_mult": 0.45,
	"vehicle_grip": 0.55, "vehicle_fuel": 1.3,
	"weapon_jam": 0.06,
}
## 雪：留键不实现（策划案 §2）。数值先放着，等哪天真的下雪再接。
const SNOW := {
	"noise_radius": 0.9, "noise_scale": 0.8, "noise_ambient": 0.0,
	"rust_mult": 1.1, "vision_mult": 0.7,
	"vehicle_grip": 0.7, "vehicle_fuel": 1.15,
	"weapon_jam": 0.01,
}

const BASE_WEATHER := {
	"sunny": SUNNY, "cloudy": CLOUDY, "rainy": RAINY,
	"storm_i": STORM_I, "storm_ii": STORM_II, "snow": SNOW,
}

# ---------------------------------------------------------------- 运行时取值
static var _runtime: Dictionary = {}
static var _booted := false


## 把"代码基线 + 配置覆盖"并成一份运行时字典。改完配置重跑一次即可。
static func boot() -> void:
	_runtime.clear()
	var t := WeatherTuning.table()
	for g in GROUPS:
		var name := str(g)
		var merged := base_group(name).duplicate()
		var over := (t.by_key.get(name, {}) as Dictionary)
		for k in over:
			merged[k] = over[k]
		_runtime[name] = merged
	_booted = true


## 某个分组的"策划案基线"（不含编辑器覆盖）。编辑器列可填字段时用它。
static func base_group(group: String) -> Dictionary:
	match group:
		"clock":
			return CLOCK
		"sampling":
			return SAMPLING
		"phase":
			return PHASE
		"light":
			return LIGHT
		"rain_fx":
			return RAIN_FX
	return (BASE_WEATHER.get(group, {}) as Dictionary)


static func _group(group: String) -> Dictionary:
	if not _booted:
		boot()
	return _runtime.get(group, {}) as Dictionary


## 取一个数值。第一个参数是分组（编辑器里的条目名），第二个是字段名。
static func num(group: String, key: String, fallback := 0.0) -> float:
	return float(_group(group).get(key, fallback))


## 当前天气的某个系数，例如 `weather("rainy", "rust_mult")`。
static func weather(which: String, key: String, fallback := 0.0) -> float:
	return num(which, key, fallback)


## 这一分组当前生效的完整字典（数值编辑器的灰字初值用它）。
static func effective(group: String) -> Dictionary:
	return _group(group)


## v1 里状态机会不会选它（Snow 留键不实现）。
static func is_playable(which: String) -> bool:
	return PLAYABLE.has(which)
