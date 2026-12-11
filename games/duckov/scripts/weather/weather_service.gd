class_name WeatherService
extends Node
## 天气与昼夜的唯一权威（SYS.9 · S-51 / S-52 / S-53）。
##
## 为什么要单独一层：天气是**数值调制层**——S-54 噪音 / S-55 锈蚀 / S-56 感知 /
## S-57 载具 / S-58 卡壳都从这里取系数。谁都能改当前天气的话，就会出现两个系统
## 各切一次的鬼畜。所以定死一条：**只有本节点的时钟推进与 GM 强制能改状态**，
## 别的系统只读（`coeff()` / `current_weather()` / `current_phase()`）。
##
## 与 `WeatherDefs` 的分工：那边是策划案基线 + 数值编辑器覆盖，这边是运行时推进。
##
## BUG.48：线上版本取消昼夜变化，只保留白天。30 分钟压缩时钟继续驱动
## 天气 / 风暴，但不再改变相位；旧快照或 GM 传来的 dusk / night 一律归 day。
## 局内没有超时判负（S-04 已定），谁也不许拿它做超时结算。
## 换算：一圈 24 局内小时铺满 30 分钟，所以 1 局内小时 = 75 真实秒。
signal weather_changed(key: String)
signal storm_stage_changed(stage: int)

const GROUP := &"weather_service"
## 一圈 24 局内小时 = 真相源 day 12 + dusk 4 + night 8
const HOURS_PER_CYCLE := 24.0
## 只保留白天。保留这个常量是为了给旧工具 / 网页面板一个合法值集合；
## 任何非 day 的输入都会被忽略。
const PHASE_ORDER: Array[String] = ["day"]

## 关掉就完全停摆：GM 想钉住一个状态慢慢看表现时用（不是暂停游戏）
@export var enabled := true

var _hours := 0.0
var _weather := "sunny"
var _storm_stage := 0
var _storm_hours := 0.0
var _sample_hours := 0.0
var _precip := 0.0

## GM 强制值。空串 = 不强制（交回时钟自己走）
var _forced_weather := ""
var _forced_phase := ""
## NET-12：纯客户端冻结自推进 —— 昼夜小时数 / 天气噪声 / 风暴曲线全停在
## 权威（服务器）下发的读数上，本进程只负责表现（天气视图照常过渡）。
var net_frozen := false


# ---------------------------------------------------------------- 生命周期

func _ready() -> void:
	add_to_group(GROUP)
	WeatherDefs.boot()
	_resample()
	_set_weather(_resolve_weather())


func _process(delta: float) -> void:
	if not enabled:
		return
	if net_frozen:
		return
	_hours = wrapf(_hours + delta / seconds_per_hour(), 0.0, HOURS_PER_CYCLE)
	_tick_storm(delta)
	_tick_sample(delta)
	if _forced_weather == "":
		_set_weather(_resolve_weather())


## 权威读数落地（NetSync 每 5 s 一次 + 事件通道即时校正，NET-12）。
## `phase` 参数只为兼容旧协议保留；客户端 / 旧存档送来 night 也仍然是 day。
func net_set_clock(hours: float, weather: String, storm: int, phase := "") -> void:
	net_frozen = true
	_hours = wrapf(hours, 0.0, HOURS_PER_CYCLE)
	_forced_phase = ""
	if weather != "" and weather != _weather:
		_set_weather(weather)
	if storm != _storm_stage:
		_storm_stage = storm
		storm_stage_changed.emit(_storm_stage)


## 树里那一个天气服务（没有就 null）。别的地方要取就走这里，不要自己 new。
static func of(tree: SceneTree) -> WeatherService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as WeatherService
		if s != null:
			return s
	return null


## 给拿不到 SceneTree 的地方（RefCounted / 静态总线）用的取值口：从主循环里摸出
## SceneTree，没有天气服务时按 **晴天基线** 返回（乘区一律 1、附加率一律 0），
## 这样单测 / 工具场景的行为跟晴天一样，不会被"没有天气节点"这件事改变。
static func coeff_global(key: String, fallback := 0.0) -> float:
	var tree := Engine.get_main_loop() as SceneTree
	var s := of(tree)
	if s != null:
		return s.coeff(key, fallback)
	return WeatherDefs.weather("sunny", key, fallback)


## 同上，昼夜那一层（S-56）。没有天气服务时返回白天基准 1.0。
static func phase_mult_global() -> float:
	var tree := Engine.get_main_loop() as SceneTree
	var s := of(tree)
	if s != null:
		return s.phase_mult()
	return WeatherDefs.num("phase", "day", 1.0)


# ---------------------------------------------------------------- 只读接口

func current_weather() -> String:
	return _weather


func current_phase() -> String:
	return "day"


func storm_stage() -> int:
	return _storm_stage


## 当前降水采样值（0~1），GM 面板显示用，也是"为什么今天是阴天"的解释
func precipitation() -> float:
	return _precip


## 当前局内小时（0~24），用于对拍与调试
func cycle_hours() -> float:
	return _hours


## 取当前天气的某个调制系数，例如 `coeff("rust_mult")`。
## 下游（S-54 ~ S-58）一律走这里，不许直接读 `WeatherDefs` 的 const。
func coeff(key: String, fallback := 0.0) -> float:
	return WeatherDefs.weather(_weather, key, fallback)


## 只保留白天，所以相位乘区恒为 day 的 1.0。
func phase_mult() -> float:
	return WeatherDefs.num("phase", "day", 1.0)


func dump() -> String:
	return "天气 %s    相位 %s    局内 %.1f h    降水 %.2f    风暴 %d 阶%s" % [
		_display(_weather), _display("day"), _hours, _precip, _storm_stage,
		"（GM 强制 %s）" % _forced_weather if _forced_weather != "" else "",
	]


# ---------------------------------------------------------------- GM 钩子

## 强制某个天气。传 "" 或非法 key 就是解除强制，交回时钟自己走。
func force_weather(key: String) -> void:
	_forced_weather = key if WeatherDefs.WEATHER_KEYS.has(key) else ""
	if _forced_weather != "":
		_set_weather(_forced_weather)
	else:
		_set_weather(_resolve_weather())


func clear_forced_weather() -> void:
	force_weather("")


func forced_weather() -> String:
	return _forced_weather


func force_phase(key: String) -> void:
	# 只接受 day（或空串解除）。dusk / night 一律忽略，并清掉旧的强制态。
	_forced_phase = "day" if key == "day" else ""


func clear_forced_phase() -> void:
	force_phase("")


func forced_phase() -> String:
	return _forced_phase


## 兼容旧 GM / 工具：相位只有一个 day，调用不会产生夜间。
func advance_phase() -> String:
	_forced_phase = ""
	return "day"


## 跳到下一风暴阶段（0 → I → II → 0）。S-53 的核心掉落走的是同一条路。
func advance_storm() -> int:
	_set_storm_stage((_storm_stage + 1) % 3)
	return _storm_stage


## 直接按到某一阶（0 = 散掉）。GM 要反复试 S-53 的表现，不能每次都等
## 二阶段自己熬过去。
func set_storm_stage(stage: int) -> void:
	_set_storm_stage(clampi(stage, 0, 2))


## GM 快进：按局内小时推进时钟，相位与天气立刻重解（蹲黄昏 / 夜间时省事）。
## 风暴按同样的小时数推进，否则跳 12 小时风暴还停在原地。
func advance_hours(hours: float) -> void:
	_hours = wrapf(_hours + hours, 0.0, HOURS_PER_CYCLE)
	_resample()
	_tick_storm(hours * seconds_per_hour())
	if _forced_weather == "":
		_set_weather(_resolve_weather())


## GM 直接拨表到某个局内小时（0~24）。与 `advance_hours` 的区别是绝对值，
## 网页面板拖时间轴时用它；强制相位 / 强制天气仍然优先。
func set_hours(hours: float) -> void:
	_hours = wrapf(hours, 0.0, HOURS_PER_CYCLE)
	_resample()
	if _forced_weather == "" and _storm_stage == 0:
		_set_weather(_resolve_weather())


## S-53 唯一里程碑：能源核心一掉，立刻强制 Storm_I，之后按压缩时钟自行推进
## 到 Storm_II。不接任何护盾 / 免伤类效果——风暴只改环境。
func notify_core_dropped() -> void:
	_set_storm_stage(1)
	print("[weather] 核心掉落 —— 强制进入 Storm_I")


func set_enabled(on: bool) -> void:
	enabled = on


func is_enabled() -> bool:
	return enabled


# ---------------------------------------------------------------- 内部推进

func seconds_per_hour() -> float:
	return maxf(WeatherDefs.num("clock", "cycle_minutes", 30.0) * 60.0, 1.0) / HOURS_PER_CYCLE


## 一圈 30 分钟 / 24 局内小时 = 每小时 75 秒。真相源改 cycle_minutes 这里跟着变
func cycle_seconds() -> float:
	return seconds_per_hour() * HOURS_PER_CYCLE


func _phase_at(h: float) -> String:
	return "day"


## 降水采样：**照真相源四个系数拼的周期函数**，没有录像 / 实测锚点，标 [待调]，
## 等 S-62 对拍（`docs/ref/data/weather.json` 的 precipitation）。
## 形状：0.5 是常年均值，contrast 拉振幅，frequency 是每小时推进的周期数，
## offset 挪相位；clamp 到 [0,1] 后再跟 cloudy / rainy 两个阈值比。
func _sample_precip(hours: float) -> float:
	var contrast := WeatherDefs.num("sampling", "contrast", 1.0)
	var freq := WeatherDefs.num("sampling", "frequency", 0.05)
	var off := WeatherDefs.num("sampling", "offset", 0.0)
	var wave := sin(TAU * (freq * hours + off))
	return clampf(0.5 + wave * contrast * 0.5, 0.0, 1.0)


func _resample() -> void:
	_precip = _sample_precip(_hours)


func _tick_sample(delta: float) -> void:
	_sample_hours += delta / seconds_per_hour()
	var every := WeatherDefs.num("sampling", "resample_hours", 1.0)
	if _sample_hours >= every:
		_sample_hours = 0.0
		_resample()


## 风暴阶段的推进：I 撑 `storm_stage1_hours` 局内小时后升 II，
## II 再撑 `storm_stage2_hours` 后散掉，交回降水采样自己决定晴还是阴。
func _tick_storm(delta: float) -> void:
	if _storm_stage == 0:
		return
	_storm_hours += delta / seconds_per_hour()
	if _storm_stage == 1 and _storm_hours >= WeatherDefs.num("sampling", "storm_stage1_hours", 12.0):
		_set_storm_stage(2)
	elif _storm_stage == 2 and _storm_hours >= WeatherDefs.num("sampling", "storm_stage1_hours", 12.0) \
			+ WeatherDefs.num("sampling", "storm_stage2_hours", 12.0):
		_set_storm_stage(0)


func _resolve_weather() -> String:
	if _storm_stage >= 2:
		return "storm_ii"
	if _storm_stage == 1:
		return "storm_i"
	if _precip >= WeatherDefs.num("sampling", "rainy_threshold", 0.68):
		return "rainy"
	if _precip >= WeatherDefs.num("sampling", "cloudy_threshold", 0.66):
		return "cloudy"
	return "sunny"


func _set_weather(key: String) -> void:
	if key == _weather:
		return
	_weather = key
	weather_changed.emit(key)


func _set_storm_stage(stage: int) -> void:
	_storm_hours = 0.0
	if stage == _storm_stage:
		return
	_storm_stage = stage
	storm_stage_changed.emit(stage)
	# 立刻重解天气：GM 按"风暴 +1 阶"时，拖到下一帧才换天气会让人以为没生效
	if _forced_weather == "":
		_set_weather(_resolve_weather())


## 面板上的中文名；没有对照表的就显示 key 本身（比如还没落表的天气）
func _display(key: String) -> String:
	return WeatherTuning.weather_label(key)
