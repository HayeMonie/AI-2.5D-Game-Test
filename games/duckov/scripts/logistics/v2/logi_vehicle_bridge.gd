class_name LogiVehicleBridge
extends RefCounted
## LOG.4 载具最小桥接。这里做四件事：
##   1) 按形态和箱数决定能不能进后备箱；
##   2) 给载具一个可测的载重惩罚；
##   3) 车毁时把后勤箱按 60% 掉率落成可捡物品；
##   4) L-23 吊装口径：车上开箱认档位的 `crane` 标记——带吊臂的档位走吊装
##      （1 倍耗时、无损耗），没带的走人力（3 倍耗时、5% 损耗，规则在
##      `LogiItemsV2.open_crate`）。站点吊装位归站点侧，装/卸大件复用
##      `VehicleHitch` 的拖拽交互（V-39）。

const SALVAGE_RATIO := 0.60


static func is_crate_item(item_id: String) -> bool:
	for k in LogiMats.SUPPLY:
		if LogiItemsV2.crate_id(str(k)) == item_id \
				or LogiItemsV2.unit_for(str(k)).id == item_id:
			return true
	return false


static func is_logi_cargo(item_id: String) -> bool:
	if is_crate_item(item_id):
		return true
	for k in LogiMats.KINDS:
		if LogiMats.item_id(str(k)) == item_id:
			return true
	return false


static func crate_cap(v: Node3D) -> int:
	if v == null or not is_instance_valid(v):
		return 0
	var def := v.get("def") as Dictionary
	var explicit := int(def.get("logi_crates", -1))
	if explicit >= 0:
		return explicit
	return LogiMats.crate_cap(int(def.get("trunk", 0)))


static func crate_count(v: Node3D) -> int:
	if v == null or not is_instance_valid(v) or not v.has_method("trunk"):
		return 0
	var inv := v.call("trunk") as Inventory
	if inv == null:
		return 0
	var n := 0
	for cell in inv.cells:
		var s := cell as ItemStack
		if s != null and not s.is_empty() and s.data != null and is_crate_item(s.data.id):
			n += s.count
	return n


static func load_ratio(v: Node3D) -> float:
	var cap := crate_cap(v)
	return clampf(float(crate_count(v)) / float(maxi(cap, 1)), 0.0, 1.0)


static func can_load(v: Node3D, kind: String, units := 1.0) -> bool:
	if v == null or not is_instance_valid(v) or not v.has_method("trunk") or units <= 0.0:
		return false
	var def := v.get("def") as Dictionary
	var forms: Array = def.get("logi_forms", ["crate", "bulk"])
	if not forms.has(LogiMats.form_of(kind)):
		return false
	if not LogiMats.is_supply(kind):
		return true
	var cs := maxi(LogiMats.crate_size(kind), 1)
	var boxes := int(ceilf(units / float(cs)))
	return crate_count(v) + boxes <= crate_cap(v)


static func speed_mult(v: Node3D) -> float:
	return _load_mult(v, "load_speed_mult", 0.8)


static func accel_mult(v: Node3D) -> float:
	return _load_mult(v, "load_accel_mult", 0.65)


static func turn_mult(v: Node3D) -> float:
	return _load_mult(v, "load_turn_mult", 0.70)


static func fuel_mult(v: Node3D) -> float:
	return _load_mult(v, "load_fuel_mult", 1.25)


static func carrying_crate(player: Node) -> bool:
	var inv := LogiItemsV2.pack_of(player)
	if inv == null:
		return false
	for k in LogiMats.SUPPLY:
		if LogiItemsV2.count_crate_item(inv, str(k)) > 0:
			return true
	return false


## L-23 ｜ 这台车有没有吊臂。档位表 `crane: true` 才算；目前八档都没配，
## 所以车上开箱一律人力口径——等平板车（LOG.4 row 272 的 20 箱档）落地时
## 在它的 def 里加 `"crane": true` 即可，桥这边不用再改。
static func crane_capable(v: Node3D) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var def := v.get("def") as Dictionary
	return bool(def.get("crane", false))


## L-23 ｜ 在车上开箱：crane 口径由车的档位决定，规则统一走 LogiItemsV2。
## 返回 `{"ok", "units", "crane", "seconds"}`（人力口径 units 按 95% 折损）。
static func crane_open(v: Node3D, kind: String, boxes: int) -> Dictionary:
	return LogiItemsV2.open_crate(kind, boxes, crane_capable(v))


static func drop_salvage(v: Node3D) -> int:
	if v == null or not is_instance_valid(v) or not v.has_method("trunk"):
		return 0
	var inv := v.call("trunk") as Inventory
	if inv == null:
		return 0
	var dropped := 0
	var at := v.global_position
	for i in inv.cells.size():
		var s := inv.get_stack(i)
		if s == null or s.is_empty() or s.data == null or not is_crate_item(s.data.id):
			continue
		for _j in s.count:
			inv.take_from(i, 1)
			if randf() < SALVAGE_RATIO:
				WorldItem.spawn(ItemStack.new(s.data, 1),
					at + Vector3(randf_range(-1.2, 1.2), 0.2, randf_range(-1.2, 1.2)))
				dropped += 1
		if s.is_empty():
			inv.cells[i] = null
	return dropped


static func _load_mult(v: Node3D, key: String, fallback: float) -> float:
	var r := load_ratio(v)
	if r <= 0.0:
		return 1.0
	var target := LogiMats.num("crate", key, fallback)
	return lerpf(1.0, target, r)
