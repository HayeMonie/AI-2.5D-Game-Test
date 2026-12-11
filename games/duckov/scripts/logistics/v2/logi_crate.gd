class_name LogiCrate
extends RefCounted
## 后勤 v2 · 箱装（L-20）。一个 LogiCrate 只描述“一箱什么、还有多少单位”。
##
## 背包里的实际载体是 `crate_<kind>` 物品（一格一箱）；账本里仍是单位数。
## 这里把两边共同的规则收在一处，避免 factory / depot / vehicle / log 各写一套。

var kind := ""
var units := 0
var seal := true


static func create(k: String, unit_count: int, is_sealed := true) -> LogiCrate:
	var c := LogiCrate.new()
	c.kind = str(k)
	c.units = maxi(unit_count, 0)
	c.seal = is_sealed
	return c


func is_valid() -> bool:
	return kind != "" and units > 0 and LogiMats.crate_size(kind) > 0


func form() -> String:
	return LogiMats.form_of(kind)


func is_whole() -> bool:
	return is_valid() and units % LogiMats.crate_size(kind) == 0


func open_units() -> int:
	if not seal or not is_whole():
		return 0
	var u := units
	units = 0
	seal = false
	return u
