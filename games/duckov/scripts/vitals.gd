class_name Vitals
extends Resource
## 角色的能量（饱食度）/ 水分。
##
## 基准值来自角色 StatCollection：`MaxEnergy = 100`、`MaxWater = 100`，
## 每分钟消耗量是 `EnergyCost = 8` / `WaterCost = 9`（`StatCollection_#95653.txt`）。
## 掉到 0 会挂 Starve / Thirsty buff，由 AttributesComponent 负责。
##
## F-08 之后这里还管体温：骨折 / 体温原先一个字段都没有（外部统计到
## `fracture 0 / temperature 0` 命中），现在补齐成和能量 / 水分同级的三个读数。
##
## 生命值不在这里：血量要走护甲 / 暴击 / 元素抗性那一整套结算，在
## `health_component.gd`（对应本体的 `Health.cs`）里。

## 体温的三档（阈值见 `FeelTuning.TEMP_COLD_THRESHOLD` / `TEMP_HEAT_THRESHOLD`）。
enum TempStatus {
	NORMAL = 0,  ## 正常
	COLD = 1,    ## 失温：耐力恢复变慢
	HEAT = 2,    ## 过热：水分掉得更快
}

# 注：@export / _init 的默认值必须是常量表达式，这里用编译期兜底常量；
# 运行时改数值请改 `data/tuning/core.tres` 后 `ItemDefs.reload()`。
@export var max_energy := ItemDefs.BASE_MAX_ENERGY_DEFAULT
@export var energy := ItemDefs.BASE_MAX_ENERGY_DEFAULT
@export var max_water := ItemDefs.BASE_MAX_WATER_DEFAULT
@export var water := ItemDefs.BASE_MAX_WATER_DEFAULT
## 体温（摄氏度）。
@export var body_temp := 37.0
## 环境温度：身体没本钱调节时，体温就往这个数漂。
@export var ambient_temp := 22.0


## 传负数（或不传）= 取 `core.tres` 里的当前值；显式传值则照传的来。
func _init(e := -1.0, w := -1.0) -> void:
	if e < 0.0:
		e = ItemDefs.BASE_MAX_ENERGY
	if w < 0.0:
		w = ItemDefs.BASE_MAX_WATER
	max_energy = e
	energy = e
	max_water = w
	water = w


func feed(amount: float) -> float:
	var before := energy
	energy = clampf(energy + amount, 0.0, max_energy)
	return energy - before


func drink(amount: float) -> float:
	var before := water
	water = clampf(water + amount, 0.0, max_water)
	return water - before


func energy_ratio() -> float:
	return clampf(energy / maxf(max_energy, 0.001), 0.0, 1.0)


func water_ratio() -> float:
	return clampf(water / maxf(max_water, 0.001), 0.0, 1.0)


func is_full() -> bool:
	return energy >= max_energy - 0.001 and water >= max_water - 0.001


# ---------------------------------------------------------------- 体温（F-08）

## 身体能不能自己把体温拉回正常：看能量和水分里更差的那个。
## 吃饱和喝足 = 1（满力调节）；任一见底 = 0（只能跟着环境走）。
func regulation() -> float:
	var worst := minf(energy_ratio(), water_ratio())
	return clampf(worst / maxf(FeelTuning.STAMINA_ENERGY_LOW, 0.001), 0.0, 1.0)


## 体温向"这一档能维持的温度"漂移（F-08）。
func tick_temperature(delta: float) -> void:
	var target := lerpf(ambient_temp, FeelTuning.TEMP_NORMAL, regulation())
	body_temp = move_toward(body_temp, target, FeelTuning.TEMP_DRIFT_RATE * delta)


func temp_status() -> TempStatus:
	if body_temp <= FeelTuning.TEMP_COLD_THRESHOLD:
		return TempStatus.COLD
	if body_temp >= FeelTuning.TEMP_HEAT_THRESHOLD:
		return TempStatus.HEAT
	return TempStatus.NORMAL


func is_cold() -> bool:
	return temp_status() == TempStatus.COLD


func is_overheated() -> bool:
	return temp_status() == TempStatus.HEAT


func temp_status_name() -> String:
	match temp_status():
		TempStatus.COLD:
			return "失温"
		TempStatus.HEAT:
			return "过热"
		_:
			return "正常"
