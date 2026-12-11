class_name StatMod
extends Resource
## 一条属性加成：对哪个属性、加还是乘、加多少。
##
## 配件/弹药/天赋都用同一种"修饰符"描述自己改了什么，
## 所以以后加新配件只要新建 .tres 填几个修饰符，不用动代码。
## `stat` 写 WeaponStats 上的字段名（如 `damage` / `scatter_hip`）。

@export var stat: StringName = &"damage"
@export var mode: WeaponDefs.ModMode = WeaponDefs.ModMode.ADD
@export var value := 0.0


func _init(stat_id: StringName = &"damage", mod_mode: int = WeaponDefs.ModMode.ADD, amount := 0.0) -> void:
	stat = stat_id
	mode = mod_mode as WeaponDefs.ModMode
	value = amount


func describe() -> String:
	var name := _display_name()
	var mode_text := "×" if mode == WeaponDefs.ModMode.MUL else ""
	if mode == WeaponDefs.ModMode.MUL:
		return "%s %s%.2f" % [name, mode_text, value]
	var s := String(stat)
	if s.begins_with("scatter") or s.begins_with("recoil_co") or s.begins_with("crit_rate") \
			or s.begins_with("element_ratio") or s.begins_with("bleed") or s.begins_with("buff") \
			or s.begins_with("reload_speed") or s.begins_with("armor") or s.begins_with("move_speed") \
			or s.begins_with("ads_move") or s.begins_with("ads_aim"):
		return "%s %+d%%" % [name, int(round(value * 100.0))]
	return "%s %+.2f" % [name, value]


func _display_name() -> String:
	for f in WeaponStats.FIELDS:
		if (f["id"] as StringName) == stat:
			return f["name"] as String
	return String(stat)


## 这条是"变好"还是"变差"，改枪面板用它决定染绿还是染红。
func polarity() -> int:
	for f in WeaponStats.FIELDS:
		if (f["id"] as StringName) == stat:
			var better := int(f.get("better", 1))
			if better == 0:
				return 0
			var sign := signf(value) if mode == WeaponDefs.ModMode.ADD else signf(value - 1.0)
			return signi(int(sign) * better)
	return 0
