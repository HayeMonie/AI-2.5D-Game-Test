class_name CharStatMod
extends Resource
## 角色属性修饰器。对应 `ItemStatsSystem.dll` 里的 `Modifier` +
## `ModifierType`（解包 `D:\RE\primary content\Scripts\ItemStatsSystem\...
## \Stats\ModifierType.cs`）：
##   Add = 0 / PercentageAdd = 100 / PercentageMultiply = 200
## 排序用的 order 默认就等于 type 本身，所以永远是"先加、再百分比加、最后百分比乘"。
##
## 和武器配件那条 `StatMod` 不是一回事：那条改的是 WeaponStats 的字段，
## 这条改的是角色 StatCollection 上的属性键。

enum ModType {
	ADD = 0,                 ## 直接加
	PERCENTAGE_ADD = 100,    ## 百分比相加后统一乘一次
	PERCENTAGE_MULTIPLY = 200,## 逐个连乘
}

@export var stat: StringName = &"MaxHealth"
@export var type: int = ModType.ADD
@export var value := 0.0
## 想插队时打开：order 决定结算顺序（默认按 type 排）。
@export var override_order := false
@export var order_override := 0

## 来源标记（装备槽 / buff id / 天赋 …），用来整批撤掉同一来源的修饰。
var source: Variant = null


func _init(stat_id: StringName = &"MaxHealth", mod_type := ModType.ADD, amount := 0.0,
		src: Variant = null) -> void:
	stat = stat_id
	type = mod_type
	value = amount
	source = src


func order() -> int:
	return order_override if override_order else type


## ---------- 快速构造 ----------

## 直接加：`+value`
static func add(stat_id: StringName, amount: float, src: Variant = null) -> CharStatMod:
	return CharStatMod.new(stat_id, ModType.ADD, amount, src)


## 百分比相加：`+value%`（同 order 的会先加在一起，再一次性乘）
static func pct_add(stat_id: StringName, amount: float, src: Variant = null) -> CharStatMod:
	return CharStatMod.new(stat_id, ModType.PERCENTAGE_ADD, amount, src)


## 百分比连乘：`×(1 + value)`
static func pct_mul(stat_id: StringName, amount: float, src: Variant = null) -> CharStatMod:
	return CharStatMod.new(stat_id, ModType.PERCENTAGE_MULTIPLY, amount, src)


## ---------- 显示 ----------

func describe() -> String:
	var name := CharacterStats.stat_name(stat)
	match type:
		ModType.PERCENTAGE_MULTIPLY:
			return "%s ×%d%%" % [name, int(round((1.0 + value) * 100.0))]
		ModType.PERCENTAGE_ADD:
			return "%s %+d%%" % [name, int(round(value * 100.0))]
		_:
			return "%s %+g" % [name, value]


## 这条是变好还是变坏（+1 好 / -1 坏 / 0 无所谓），UI 染色用。
func polarity() -> int:
	var p := CharacterStats.stat_polarity(stat)
	if p == 0:
		return 0
	var s := signf(value) if type == ModType.ADD else signf(value)
	return signi(int(s) * p)
