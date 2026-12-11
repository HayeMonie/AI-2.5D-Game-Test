class_name BuffData
extends Resource
## 一个 buff 的定义。对应 `Duckov\Buffs\Buff.cs`：
##   id / maxLayers / exclusiveTag / exclusiveTagPriority / displayName /
##   limitedLifeTime / totalLifeTime / effects
##
## 本体的 effects 是一串 Effect（里面挂 ModifierAction 改属性、挂
## EffectAction_Damage 打持续伤害），这里摊平成两块：
##   * `modifiers` —— 属性改动，`CharStatMod` 的 type 就是
##     `ItemStatsSystem.ModifierType`（0 加 / 100 百分比加 / 200 百分比乘）
##   * `dot_*`     —— 每隔 `dot_period` 秒打一次 `dot_damage` 点伤害
##
## 数值来源：`D:\RE\ASExport` 里带真实 pathID 的 `Buff @N.json` ->
## `Effect @N.json` -> `Trigger @N.json`（周期）+ `ModifierAction @N.json` /
## `EffectAction_Damage @N.json`。文件 `D:\RE\tools\buff_detail.py` 能原样
## 复现这条链。

## 与 `Buff.BuffExclusiveTags` 一致：同一 tag 同时只能存在一个（按优先级顶掉）。
## 注意 0 号是"不互斥"——本体的伤口 / 骨裂就是 0，它们能同时挂在一个人身上。
enum ExclusiveTag {
	NOT_EXCLUSIVE = 0,
	BLEEDING = 1,
	STARVE = 2,
	THIRSTY = 3,
	WEIGHT = 4,
	POISON = 5,
	PAIN = 6,
	ELECTRIC = 7,
	BURNING = 8,
	SPACE = 9,
	STORM_PROTECTION = 10,
	NAUSEOUS = 11,
	STUN = 12,
	GHOST = 13,
	FREEZE = 14,
	FRACTURE = 15,
}

@export var id := -1
@export var display_name := ""
@export var description := ""
@export var max_layers := 1
@export var exclusive_tag: ExclusiveTag = ExclusiveTag.NOT_EXCLUSIVE
## 优先级高的顶掉优先级低的；同优先级比剩余时间；都不限时就后来的赢。
@export var exclusive_tag_priority := 0
@export var limited_life_time := false
@export var total_life_time := 10.0
@export var icon_color := Color(0.72, 0.73, 0.75)
@export var hide := false
@export var modifiers: Array[CharStatMod] = []

## 持续伤害。本体里流血 / 骨裂 / 饥饿都不是改属性，而是"每 period 秒打一次
## realDamage"，所以单独建模：`dot_armor_piercing` 和 `dot_ignore_armor`
## 就是那发伤害自己带的穿甲 / 无视护甲标记。
@export var dot_damage := 0.0
@export var dot_period := 0.0
@export var dot_armor_piercing := 0.0
@export var dot_ignore_armor := false
## 生存类 DoT（饥饿 / 口渴）无视安全区豁免，战斗类保持 false。
@export var dot_ignore_raid_rules := false
## 挂上时立刻跳第一下（不等满一个 dot_period）。仅饥饿 / 口渴开启，
## 流血 / 骨裂保持 false 以免改变既有伤害节奏。
@export var dot_immediate := false


func _init(buff_id := -1, name := "", life := 0.0) -> void:
	id = buff_id
	display_name = name
	if life > 0.0:
		limited_life_time = true
		total_life_time = life


func has_dot() -> bool:
	return dot_damage > 0.0 and dot_period > 0.0


func remaining_text(t: float) -> String:
	if not limited_life_time:
		return ""
	return "%d s" % int(ceilf(maxf(t, 0.0)))


## ----------------------------------------------------------------------
## 负重四档：`Buff @1021 / @1022 / @1023 / @1024`
## 数值来自对应 Effect 里的 ModifierAction（WalkSpeed / RunSpeed /
## EnergyCost / WaterCost，全是 PercentageAdd）：
##   Light      Walk +15%  Run +15%
##   Heavy      Walk -20%  Run -20%  Energy +10%  Water +10%
##   SuperHeavy Walk -40%  Run -40%  Energy +25%  Water +25%
##   Overweight Walk -100% Run -100% Energy +40%  Water +40%
## ----------------------------------------------------------------------

const ID_WEIGHT_LIGHT := 1021
const ID_WEIGHT_HEAVY := 1022
const ID_WEIGHT_SUPER_HEAVY := 1023
const ID_WEIGHT_OVERWEIGHT := 1024


static func weight_light() -> BuffData:
	var b := BuffData.new(ID_WEIGHT_LIGHT, "轻盈")
	b.exclusive_tag = ExclusiveTag.WEIGHT
	b.icon_color = Color(0.55, 0.92, 0.55)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_WALK_SPEED, 0.15),
		CharStatMod.pct_add(CharacterStats.K_RUN_SPEED, 0.15),
		CharStatMod.pct_add(CharacterStats.K_DASH_SPEED, 0.1),
	]
	return b


static func weight_heavy() -> BuffData:
	var b := BuffData.new(ID_WEIGHT_HEAVY, "负重")
	b.exclusive_tag = ExclusiveTag.WEIGHT
	b.icon_color = Color(0.92, 0.88, 0.45)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_WALK_SPEED, -0.2),
		CharStatMod.pct_add(CharacterStats.K_RUN_SPEED, -0.2),
		CharStatMod.pct_add(CharacterStats.K_DASH_SPEED, -0.15),
		CharStatMod.pct_add(CharacterStats.K_ENERGY_COST, 0.1),
		CharStatMod.pct_add(CharacterStats.K_WATER_COST, 0.1),
	]
	return b


static func weight_super_heavy() -> BuffData:
	var b := BuffData.new(ID_WEIGHT_SUPER_HEAVY, "超重")
	b.exclusive_tag = ExclusiveTag.WEIGHT
	b.icon_color = Color(0.98, 0.62, 0.30)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_WALK_SPEED, -0.4),
		CharStatMod.pct_add(CharacterStats.K_RUN_SPEED, -0.4),
		CharStatMod.pct_add(CharacterStats.K_DASH_SPEED, -0.35),
		CharStatMod.pct_add(CharacterStats.K_ENERGY_COST, 0.25),
		CharStatMod.pct_add(CharacterStats.K_WATER_COST, 0.25),
	]
	return b


static func weight_overweight() -> BuffData:
	var b := BuffData.new(ID_WEIGHT_OVERWEIGHT, "无法承受")
	b.exclusive_tag = ExclusiveTag.WEIGHT
	b.icon_color = Color(0.98, 0.38, 0.36)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_WALK_SPEED, -1.0),
		CharStatMod.pct_add(CharacterStats.K_RUN_SPEED, -1.0),
		# F-06：超重到 -100% 时 DashSpeed 也归零，翻滚直接起不来
		CharStatMod.pct_add(CharacterStats.K_DASH_SPEED, -1.0),
		CharStatMod.pct_add(CharacterStats.K_ENERGY_COST, 0.4),
		CharStatMod.pct_add(CharacterStats.K_WATER_COST, 0.4),
	]
	return b


## 按负重比例挑对应那一档（阈值来自 `CharacterMainControl.UpdateWeightState()`：
## >1.0 无法承受 / >0.75 超重 / >0.25 正常（没 buff）/ 其余 轻盈）。
## 本体还给"正常"留了 Weight_Heavy，但 UpdateWeightState 里 0.25 以上直接判
## normal，那一档实际用不上，这里保持一致。
static func weight_buff_of(ratio: float) -> BuffData:
	if ratio > 1.0:
		return weight_overweight()
	if ratio > 0.75:
		return weight_super_heavy()
	if ratio > 0.25:
		return null
	return weight_light()


## ----------------------------------------------------------------------
## 出血三档：`Buff @1001 BleedS` / `@1004 Wound` / `@1003 BoneCrack`
##
## 本体这三档不是"同一个 tag 里按优先级互相顶"，实际是：
##   BleedS    tag = Bleeding(1)，25 秒后自己消，每 1.5 秒 1 点真实伤害
##              （damageType = realDamage，armorPiercing 9999）
##   Wound     tag = 0（不互斥），不限时，MaxHealth -10（ModifierType = Add）
##   BoneCrack tag = 0（不互斥），不限时，每 0.5 秒 1 点真实伤害
##              （ignoreArmor，armorPiercing 9），并持续挂 Buff_Pain
## 所以骨裂和伤口可以同时挂在一个角色身上，跟流血也不冲突。
## ----------------------------------------------------------------------

const ID_BLEED := 1001
const ID_WOUND := 1004
const ID_BONE_CRACK := 1003
## 骨折（F-08）：本体统计里 `fracture` 这一路原先一个字段都没有。
const ID_FRACTURE := 1005


## 骨折。注意这里**故意不挂属性修饰**：移速惩罚由
## `FeelTuning.FRACTURE_SPEED_MULT` 在 `player.gd` 里统一压，
## 免得 buff 乘区和手感常量两处各扣一次。buff 只负责 HUD 显示与"能不能跑"。
static func fracture() -> BuffData:
	var b := BuffData.new(ID_FRACTURE, "骨折")
	b.exclusive_tag = ExclusiveTag.FRACTURE
	b.icon_color = Color(0.85, 0.45, 0.45)
	b.description = "移速下降，跑不起来"
	return b


static func bleeding() -> BuffData:
	var b := BuffData.new(ID_BLEED, "流血", 25.0)
	b.exclusive_tag = ExclusiveTag.BLEEDING
	b.max_layers = 3
	b.icon_color = Color(0.92, 0.32, 0.36)
	b.dot_damage = 1.0
	b.dot_period = 1.5
	b.dot_ignore_armor = true
	b.dot_armor_piercing = 9999.0
	b.description = "每 1.5 秒流失 1 点生命。"
	return b


static func wound() -> BuffData:
	var b := BuffData.new(ID_WOUND, "伤口")
	b.exclusive_tag = ExclusiveTag.NOT_EXCLUSIVE
	b.max_layers = 3
	b.icon_color = Color(0.86, 0.45, 0.28)
	b.modifiers = [CharStatMod.add(CharacterStats.K_MAX_HEALTH, -10.0)]
	b.description = "生命上限 -10。"
	return b


static func bone_crack() -> BuffData:
	var b := BuffData.new(ID_BONE_CRACK, "骨裂")
	b.exclusive_tag = ExclusiveTag.NOT_EXCLUSIVE
	b.max_layers = 3
	b.icon_color = Color(0.80, 0.30, 0.30)
	b.dot_damage = 1.0
	b.dot_period = 0.5
	b.dot_ignore_armor = true
	b.dot_armor_piercing = 9.0
	b.description = "持续剧痛：每 0.5 秒 1 点伤害。"
	return b


## ----------------------------------------------------------------------
## 饥 / 渴：`Buff @1032 Starve` / `Buff @1 Thirsty`
##
##   Starve  每 2 秒 1 点真实伤害；RunSpeed / WalkSpeed -10%；耐力恢复 -50%
##   Thirsty 耐力恢复 -70%
## ----------------------------------------------------------------------

const ID_STARVE := 1032
const ID_THIRSTY := 1


static func starve() -> BuffData:
	var b := BuffData.new(ID_STARVE, "饥饿")
	b.exclusive_tag = ExclusiveTag.STARVE
	b.max_layers = 3
	b.icon_color = Color(0.85, 0.70, 0.35)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_RUN_SPEED, -0.1),
		CharStatMod.pct_add(CharacterStats.K_WALK_SPEED, -0.1),
		CharStatMod.pct_add(CharacterStats.K_STAMINA_RECOVER_RATE, -0.5),
	]
	b.dot_damage = 1.0
	b.dot_period = 2.0
	b.dot_ignore_armor = true
	b.dot_armor_piercing = 9999.0
	b.dot_ignore_raid_rules = true
	b.dot_immediate = true
	b.description = "每 2 秒 1 点伤害，移动变慢，耐力恢复减半。"
	return b


static func thirsty() -> BuffData:
	var b := BuffData.new(ID_THIRSTY, "口渴")
	b.exclusive_tag = ExclusiveTag.THIRSTY
	b.max_layers = 1
	b.icon_color = Color(0.45, 0.78, 0.92)
	b.modifiers = [
		CharStatMod.pct_add(CharacterStats.K_STAMINA_RECOVER_RATE, -0.7),
	]
	b.dot_damage = 1.0
	b.dot_period = 2.0
	b.dot_ignore_armor = true
	b.dot_armor_piercing = 9999.0
	b.dot_ignore_raid_rules = true
	b.dot_immediate = true
	b.description = "每 2 秒 1 点伤害，耐力恢复大幅变慢。"
	return b
