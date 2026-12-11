class_name AmmoData
extends Resource
## 一种子弹：口径 + 弹种等级 + 自己的弹道与异常属性。
##
## 逃离鸭科夫里每个口径都有一整套弹种等级：
## Rusted 劣质 / Normal 普通 / Piercing2 低级穿甲 / Piercing3 穿甲 /
## Piercing4 中级穿甲 / Piercing5 高级穿甲 / Piercing6 特种穿甲，
## 外加碎甲 Break / 燃烧 Burn / 肉伤 Dumdums / 感电 Electric /
## 毒性 Poison / 空间 Space 这类特殊弹。
## 规律是：穿甲越高、基础伤害倍率越低；肉伤弹对无甲目标伤害高但穿甲为 0。

@export var id := ""
@export var display_name := "子弹"
@export var description := ""
@export var caliber: CaliberData = null
@export var tier: WeaponDefs.AmmoTier = WeaponDefs.AmmoTier.NORMAL
@export var element: WeaponDefs.Element = WeaponDefs.Element.NONE

@export_group("弹道倍率")
## 伤害倍率（乘在枪械基础伤害上）
@export var damage_multiplier := 1.0
## 弹速倍率
@export var bullet_speed_multiplier := 1.0
## 射程倍率
@export var range_multiplier := 1.0
## 散布倍率（越准的弹越小）
@export var scatter_multiplier := 1.0

@export_group("穿甲")
## 穿甲等级 Stat_ArmorPiercing
@export var armor_piercing := 0.0
## 护甲破坏 Stat_ArmorBreak
@export var armor_break := 0.0
## 单位穿透 Stat_Penetrate
@export var penetrate := 0.0

@export_group("异常")
## 元素伤害占比（0~1）
@export var element_ratio := 0.0
## 元素强度加成
@export var element_power := 0.0
## 流血概率
@export var bleed_chance := 0.0
## 异常触发概率
@export var buff_chance := 0.0

@export_group("原作加成")
## 暴击率加成 CritRateGain（原作原值，N-03 落库）
@export var crit_rate_gain := 0.0
## 暴击伤害加成 CritDamageFactorGain
@export var crit_damage_factor_gain := 0.0
## 每发耐久消耗 DurabilityCost —— 原作里枪掉多少耐久由弹种决定
@export var durability_cost := 0.0
## 爆炸伤害 ExplosionDamage
@export var explosion_damage := 0.0
## 爆炸半径 ExplosionRange
@export var explosion_range := 0.0
@export_group("额外属性")
## 直接改枪械属性的修饰符（先加后乘，和配件同一套）
@export var modifiers: Array[StatMod] = []

@export_group("外观")
@export var bullet_color := Color(1.0, 0.86, 0.42)
@export var mesh_scale := 1.0
@export var mesh_trail := 3.0
@export var icon_color := Color(1.0, 0.86, 0.42)


func tier_name() -> String:
	return WeaponDefs.ammo_tier_name(tier)


func caliber_name() -> String:
	return caliber.short_name if caliber != null else "?"


## BUG.30R ｜ 口径的具体中文描述，交给 UI / tooltip 展示；short_name 仍用于 ID 拼接。
func caliber_detail_name() -> String:
	return caliber.detail_name() if caliber != null else "?"


func full_name() -> String:
	return "%s-%s" % [caliber_name(), tier_name()]


func tier_color() -> Color:
	return WeaponDefs.AMMO_TIER_COLORS.get(tier, Color.WHITE) as Color


func element_color() -> Color:
	return WeaponDefs.ELEMENT_COLORS.get(element, bullet_color) as Color


## 弹丸实际颜色：有元素就按元素色，否则用弹自己的颜色。
func trail_color() -> Color:
	return element_color() if element != WeaponDefs.Element.NONE else bullet_color
