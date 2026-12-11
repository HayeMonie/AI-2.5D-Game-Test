class_name CharacterStats
extends Resource
## 角色属性表（StatCollection）。
##
## 属性键、基准值、极性、显示格式全部照搬逃离鸭科夫本体，证据是解包出来的两份文件：
##   * `D:\RE\asdump\StatCollection_#95653.txt`
##     —— 角色 Item 上的 StatCollection，71 条 `key / baseValue`
##   * `D:\RE\asdump\StatInfo.txt`
##     —— 78 条 `statName / polarity / displayFormat`，UI 显示与"越大越好"判定用
##
## 结算顺序也和本体一致（`ItemStatsSystem\Stats\Stat.cs` 的 `Recalculate`）：
## 按 order 升序（默认 order = type，所以 Add -> PercentageAdd -> PercentageMultiply），
##     Add               : result += value
##     PercentageAdd     : 先累加，换 order 时统一 result *= max(0, 1 + sum)
##     PercentageMultiply: result *= max(0, 1 + value)
##
## 谁都能往里塞修饰器：装备（护甲 / 背包）、buff（负重 / 流血 / 针剂）、天赋都走同一条路，
## 撤的时候按 `source` 整批撤。

# 注：Resource 自带 changed 信号，带参数的同名信号会冲突，故名 stat_changed
signal stat_changed(stat: StringName)

# ---------------------------------------------------------------- 属性键

const K_WALK_SPEED := &"WalkSpeed"
const K_RUN_SPEED := &"RunSpeed"
const K_TURN_SPEED := &"TurnSpeed"
const K_AIM_TURN_SPEED := &"AimTurnSpeed"
const K_WALK_ACC := &"WalkAcc"
const K_RUN_ACC := &"RunAcc"
const K_MAX_HEALTH := &"MaxHealth"
const K_MAX_ENERGY := &"MaxEnergy"
const K_ENERGY_COST := &"EnergyCost"
const K_MAX_WATER := &"MaxWater"
const K_WATER_COST := &"WaterCost"
const K_MAX_WEIGHT := &"MaxWeight"
const K_STAMINA := &"Stamina"
const K_STAMINA_DRAIN_RATE := &"StaminaDrainRate"
const K_STAMINA_RECOVER_RATE := &"StaminaRecoverRate"
const K_STAMINA_RECOVER_TIME := &"StaminaRecoverTime"
const K_BODY_ARMOR := &"BodyArmor"
const K_HEAD_ARMOR := &"HeadArmor"
const K_MOVEABILITY := &"Moveability"
const K_DASH_SPEED := &"DashSpeed"
const K_DASH_CAN_CONTROL := &"DashCanControl"
const K_INVENTORY_CAPACITY := &"InventoryCapacity"
const K_GUN_DAMAGE_MULTIPLIER := &"GunDamageMultiplier"
const K_GUN_SHOOT_SPEED_MULTIPLIER := &"GunShootSpeedMultiplier"
const K_GUN_SCATTER_MULTIPLIER := &"GunScatterMultiplier"
const K_GUN_CRIT_RATE_GAIN := &"GunCritRateGain"
const K_GUN_CRIT_DAMAGE_GAIN := &"GunCritDamageGain"
const K_RELOAD_SPEED_GAIN := &"ReloadSpeedGain"
const K_MELEE_DAMAGE_MULTIPLIER := &"MeleeDamageMultiplier"
const K_RECOIL_CONTROL := &"RecoilControl"
const K_HEAL_GAIN := &"HealGain"
const K_ELEMENT_PHYSICS := &"ElementFactor_Physics"
const K_ELEMENT_FIRE := &"ElementFactor_Fire"
const K_ELEMENT_POISON := &"ElementFactor_Poison"
const K_ELEMENT_ELECTRICITY := &"ElementFactor_Electricity"
const K_ELEMENT_SPACE := &"ElementFactor_Space"
const K_ELEMENT_GHOST := &"ElementFactor_Ghost"
const K_ELEMENT_ICE := &"ElementFactor_Ice"

# ---------------------------------------------------------------- 基准值

## 71 条基准值，逐条来自 `StatCollection_#95653.txt`。
const BASE_VALUES := {
	&"WalkSpeed": 4.0,
	&"RunSpeed": 6.0,
	&"AimTurnSpeed": 1200.0,
	&"TurnSpeed": 200.0,
	&"WalkAcc": 50.0,
	&"RunAcc": 70.0,
	## 2026-11-03 平衡调整：玩家生命上限 40 -> 200，其余数值仍为原作基准。
	&"MaxHealth": 200.0,
	&"MaxEnergy": 100.0,
	&"EnergyCost": 8.0,
	&"MaxWeight": 45.0,
	&"Stamina": 100.0,
	&"StaminaDrainRate": 7.0,
	&"StaminaRecoverRate": 20.0,
	&"StaminaRecoverTime": 1.5,
	&"HungerDurability": 0.0,
	&"BodyArmor": 0.0,
	&"HeadArmor": 0.0,
	&"Attack": 0.0,
	&"MaxWater": 100.0,
	&"WaterCost": 9.0,
	&"GunDamageMultiplier": 1.0,
	&"GunDistanceMultiplier": 1.0,
	&"GunShootSpeedMultiplier": 1.0,
	&"ReloadSpeedGain": 0.0,
	&"FoodGain": 0.0,
	&"WaterEnergyRecoverMultiplier": 1.0,
	&"HealGain": 0.0,
	&"GunCritRateGain": 0.0,
	&"GunCritDamageGain": 0.0,
	&"GunScatterMultiplier": 1.0,
	&"InventoryCapacity": 10.0,
	&"MeleeDamageMultiplier": 1.0,
	&"MeleeCritRateGain": 0.0,
	&"MeleeCritDamageGain": 0.0,
	&"WalkSoundRange": 8.0,
	&"RunSoundRange": 16.0,
	&"RecoilControl": 1.0,
	&"GasMask": 0.0,
	&"DashSpeed": 10.0,
	&"DashCanControl": 0.0,
	&"BulletSpeedMultiplier": 1.0,
	&"ElementFactor_Physics": 1.0,
	&"ElementFactor_Fire": 1.0,
	&"ElementFactor_Poison": 1.0,
	&"ElementFactor_Electricity": 1.0,
	&"ElementFactor_Space": 1.0,
	&"ElementFactor_Ghost": 1.0,
	&"ElementFactor_Ice": 1.0,
	&"Moveability": 1.0,
	&"ViewAngle": 100.0,
	&"SenseRange": 1.5,
	&"ViewDistance": 37.0,
	&"SoundVisable": 0.0,
	&"HearingAbility": 1.0,
	&"NightVisionAbility": 0.0,
	&"NightVisionType": 0.0,
	&"PetCapcity": 1.0,
	&"StormProtection": 0.0,
	&"FireProtection": 0.0,
	&"ElecProtection": 0.0,
	&"FishingTime": 1.0,
	&"FishingQualityFactor": 1.0,
	&"WeaponRepairLossFactor": 1.0,
	&"EquipmentRepairLossFactor": 1.0,
	&"VisableDistanceFactor": 1.0,
	&"ColdProtection": 0.0,
	&"HeatProtection": 0.0,
	&"HackRangeFactor": 2.0,
	&"HackTimeFactor": 1.0,
	&"HackSkillLevel": 0.0,
	&"CanSwim": 0.0,
}

## 显示名（`Stat_<key>` 本地化键的中文对照，挑常用的写了，其余回退到键名）。
const STAT_NAMES := {
	&"MaxHealth": "生命上限",
	&"Stamina": "耐力上限",
	&"StaminaDrainRate": "耐力消耗",
	&"StaminaRecoverRate": "耐力恢复",
	&"StaminaRecoverTime": "恢复延迟",
	&"BodyArmor": "身体护甲",
	&"HeadArmor": "头部护甲",
	&"WalkSpeed": "步行速度",
	&"RunSpeed": "奔跑速度",
	&"TurnSpeed": "转向速度",
	&"AimTurnSpeed": "瞄准转向",
	&"WalkAcc": "步行加速度",
	&"RunAcc": "奔跑加速度",
	&"Moveability": "机动性",
	&"MaxWeight": "负重上限",
	&"MaxEnergy": "能量上限",
	&"EnergyCost": "能量消耗",
	&"MaxWater": "水分上限",
	&"WaterCost": "水分消耗",
	&"InventoryCapacity": "背包格数",
	&"GunDamageMultiplier": "枪械伤害",
	&"GunShootSpeedMultiplier": "射速",
	&"GunScatterMultiplier": "散布",
	&"GunCritRateGain": "暴击率",
	&"GunCritDamageGain": "暴击伤害",
	&"ReloadSpeedGain": "换弹速度",
	&"MeleeDamageMultiplier": "近战伤害",
	&"RecoilControl": "后坐控制",
	&"HealGain": "治疗加成",
	&"DashSpeed": "冲刺速度",
	&"ElementFactor_Physics": "物理抗性",
	&"ElementFactor_Fire": "火焰抗性",
	&"ElementFactor_Poison": "毒性抗性",
	&"ElementFactor_Electricity": "电流抗性",
	&"ElementFactor_Space": "空间抗性",
	&"ElementFactor_Ghost": "灵能抗性",
	&"ElementFactor_Ice": "冰霜抗性",
}

## 极性：+1 越大越好，-1 越小越好，0 无所谓。来自 `StatInfo.txt` 的 polarity。
const STAT_POLARITY := {
	&"WalkSpeed": 1, &"RunSpeed": 1, &"TurnSpeed": 1, &"AimTurnSpeed": 1,
	&"WalkAcc": 1, &"RunAcc": 1,
	&"MaxHealth": 1, &"MaxEnergy": 1, &"EnergyCost": -1,
	&"MaxWater": 1, &"WaterCost": -1, &"MaxWeight": 1,
	&"Stamina": 1, &"StaminaDrainRate": -1, &"StaminaRecoverRate": 1,
	&"StaminaRecoverTime": -1,
	&"BodyArmor": 1, &"HeadArmor": 1, &"Moveability": 1, &"DashSpeed": 1,
	&"InventoryCapacity": 1, &"HealGain": 1, &"RecoilControl": 1,
	&"GunDamageMultiplier": 1, &"GunShootSpeedMultiplier": 1,
	&"GunScatterMultiplier": -1, &"GunCritRateGain": 1, &"GunCritDamageGain": 1,
	&"ReloadSpeedGain": 1, &"MeleeDamageMultiplier": 1,
	&"ElementFactor_Physics": -1, &"ElementFactor_Fire": -1,
	&"ElementFactor_Poison": -1, &"ElementFactor_Electricity": -1,
	&"ElementFactor_Space": -1, &"ElementFactor_Ghost": -1,
	&"ElementFactor_Ice": -1,
}

## WeaponDefs.Element -> 抗性属性键。
const ELEMENT_KEYS := {
	0: &"ElementFactor_Physics",
	1: &"ElementFactor_Physics",
	2: &"ElementFactor_Fire",
	3: &"ElementFactor_Poison",
	4: &"ElementFactor_Electricity",
	5: &"ElementFactor_Space",
	6: &"ElementFactor_Ghost",
	7: &"ElementFactor_Ice",
}

## `StatInfo.txt` 里 displayFormat 为 P0 / P1 的属性（按百分比显示）。
const PERCENT_STATS := [
	"GunDamageMultiplier", "GunShootSpeedMultiplier", "GunScatterMultiplier",
	"GunCritRateGain", "GunCritDamageGain", "ReloadSpeedGain",
	"MeleeDamageMultiplier", "MeleeCritRateGain", "MeleeCritDamageGain",
	"RecoilControl", "HealGain", "FoodGain", "CritRate", "BleedChance",
	"BulletSpeedMultiplier", "WeaponRepairLossFactor", "EquipmentRepairLossFactor",
	"CritDamageFactor", "ADSAimDistanceFactor",
]

## displayFormat 为 "0" 的属性（取整显示）。
const INT_STATS := [
	"MaxHealth", "Stamina", "MaxEnergy", "MaxWater", "InventoryCapacity",
	"Capacity", "BulletSpeed", "HungerDurability", "GasMask", "HearingAbility",
	"NightVisionType", "PetCapcity",
]

var _base: Dictionary = {}
var _mods: Dictionary = {}
var _cache: Dictionary = {}
var _dirty: Dictionary = {}


func _init() -> void:
	reset()


func reset() -> void:
	_base = BASE_VALUES.duplicate()
	_mods.clear()
	_cache.clear()
	_dirty.clear()


# ---------------------------------------------------------------- 修饰器

func add_modifier(m: CharStatMod) -> void:
	if m == null:
		return
	var key := StringName(m.stat)
	if not _mods.has(key):
		_mods[key] = []
	var list := _mods[key] as Array
	list.append(m)
	_dirty[key] = true
	stat_changed.emit(key)


func add_modifiers(list: Array) -> void:
	for m in list:
		add_modifier(m as CharStatMod)


func remove_modifier(m: CharStatMod) -> bool:
	if m == null:
		return false
	var key := StringName(m.stat)
	if not _mods.has(key):
		return false
	var list := _mods[key] as Array
	var idx := list.find(m)
	if idx < 0:
		return false
	list.remove_at(idx)
	_dirty[key] = true
	stat_changed.emit(key)
	return true


## 撤掉某个来源（装备槽位、buff 实例、天赋 …）挂上去的全部修饰。
func remove_modifiers_from(src: Variant) -> int:
	var n := 0
	for key in _mods.keys():
		var list := _mods[key] as Array
		var keep: Array = []
		for m in list:
			if _same_source((m as CharStatMod).source, src):
				n += 1
			else:
				keep.append(m)
		if keep.size() != list.size():
			_mods[key] = keep
			_dirty[key] = true
			stat_changed.emit(key)
	return n


## 来源可能是装备槽的 StringName，也可能是 buff 实例 / 装备本身（Object），
## 类型不同直接比 `==` 会报错，所以先比类型再比值。
static func _same_source(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return (a == null) == (b == null)
	if typeof(a) != typeof(b):
		return false
	return a == b


func modifiers_of(key: StringName) -> Array:
	return (_mods.get(key, []) as Array).duplicate()


# ---------------------------------------------------------------- 取值

func base_value(key: StringName) -> float:
	return float(_base.get(key, 0.0))


func set_base(key: StringName, v: float) -> void:
	_base[key] = v
	_dirty[key] = true
	stat_changed.emit(key)


## 修饰器的数值被外部改了（比如 buff 叠层）时手动标脏，下次取会重算。
func mark_dirty(key: StringName) -> void:
	_dirty[key] = true


## 结算后的值。算法与 `ItemStatsSystem.Stat.Recalculate` 逐行一致。
func get_value(key: StringName) -> float:
	if bool(_dirty.get(key, false)):
		_recalculate(key)
	if _cache.has(key):
		return float(_cache[key])
	_recalculate(key)
	return float(_cache[key])


func _recalculate(key: StringName) -> void:
	var result := base_value(key)
	var list := (_mods.get(key, []) as Array).duplicate()
	list.sort_custom(func(a: CharStatMod, b: CharStatMod) -> bool:
		return a.order() < b.order())
	var pct_sum := 0.0
	var pct_open := false
	var last_order := -2147483648
	for m in list:
		var mod := m as CharStatMod
		if pct_open and (mod.order() != last_order or mod.type != CharStatMod.ModType.PERCENTAGE_ADD):
			result = _flush_pct(result, pct_sum)
			pct_sum = 0.0
			pct_open = false
		last_order = mod.order()
		match mod.type:
			CharStatMod.ModType.PERCENTAGE_ADD:
				pct_open = true
				pct_sum += mod.value
			CharStatMod.ModType.PERCENTAGE_MULTIPLY:
				result *= maxf(0.0, 1.0 + mod.value)
			_:
				result += mod.value
	if pct_open:
		result = _flush_pct(result, pct_sum)
	_cache[key] = result
	_dirty[key] = false


func _flush_pct(result: float, pct_sum: float) -> float:
	return result * maxf(0.0, 1.0 + pct_sum)


# ---------------------------------------------------------------- 常用派生值

## 本体里 `CharacterWalkSpeed = WalkSpeed × Moveability`。
func walk_speed() -> float:
	return get_value(K_WALK_SPEED) * moveability()


## `CharacterRunSpeed = RunSpeed × Moveability`。
func run_speed() -> float:
	return get_value(K_RUN_SPEED) * moveability()


## F-01：步行 / 奔跑的加速度。本体 `MovementControl.UpdateNormalMove` 用
## `Vector3.MoveTowards(velocity, target, acc * dt)` 线性逼近（`Core.cs` 10719），
## 无输入（刹车）时取 `walkAcc`（`Core.cs` 10693）。
func walk_acc() -> float:
	return get_value(K_WALK_ACC)


func run_acc() -> float:
	return get_value(K_RUN_ACC)


## F-04：`CharacterTurnSpeed = TurnSpeed × Moveability`（`Core.cs` 6679）。
## 单位 度/秒，本体是匀速 `Quaternion.RotateTowards`。
func turn_speed() -> float:
	return get_value(K_TURN_SPEED) * moveability()


## F-04：`CharacterAimTurnSpeed = AimTurnSpeed × Moveability`（`Core.cs` 6681）。
func aim_turn_speed() -> float:
	return get_value(K_AIM_TURN_SPEED) * moveability()


func moveability() -> float:
	return get_value(K_MOVEABILITY)


func max_health() -> float:
	return get_value(K_MAX_HEALTH)


func body_armor() -> float:
	return get_value(K_BODY_ARMOR)


func head_armor() -> float:
	return get_value(K_HEAD_ARMOR)


func max_stamina() -> float:
	return get_value(K_STAMINA)


func stamina_drain_rate() -> float:
	return get_value(K_STAMINA_DRAIN_RATE)


func stamina_recover_rate() -> float:
	return get_value(K_STAMINA_RECOVER_RATE)


func stamina_recover_time() -> float:
	return get_value(K_STAMINA_RECOVER_TIME)


func max_weight() -> float:
	return get_value(K_MAX_WEIGHT)


func inventory_capacity() -> int:
	return int(round(get_value(K_INVENTORY_CAPACITY)))


func dash_speed() -> float:
	return get_value(K_DASH_SPEED)


func dash_can_control() -> bool:
	return get_value(K_DASH_CAN_CONTROL) > 0.0


## 元素抗性：1 = 原样吃伤害，<1 = 有抗性，>1 = 易伤。
func element_factor(element: int) -> float:
	var key := ELEMENT_KEYS.get(element, K_ELEMENT_PHYSICS) as StringName
	return get_value(key)


func heal_gain() -> float:
	return get_value(K_HEAL_GAIN)


# ---------------------------------------------------------------- 静态工具

static func stat_name(key: StringName) -> String:
	return STAT_NAMES.get(key, String(key)) as String


static func stat_polarity(key: StringName) -> int:
	return int(STAT_POLARITY.get(key, 0))


## 按 `StatInfo.txt` 的 displayFormat 格式化：P0/P1 = 百分比，0 / 0.## = 数值。
static func format_stat(key: StringName, v: float) -> String:
	var k := String(key)
	if k.begins_with("ElementFactor_"):
		return "%d%%" % int(round(v * 100.0))
	if PERCENT_STATS.has(k):
		return "%d%%" % int(round(v * 100.0))
	if INT_STATS.has(k):
		return "%d" % int(round(v))
	return "%.2f" % v
