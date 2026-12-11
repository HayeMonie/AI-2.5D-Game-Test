class_name VehicleTuning
extends RefCounted
## V-06 ｜ 载具数值（`vehicle_parts` + `vehicle_defs`）的热重载桥。
##
## 两张表自己只管"重读"（`VehicleParts.reload()` / `VehicleDefs.apply()`），
## **通知场上实例**这件事只能由知道场景树的那一层做 —— 就是这个文件：
##
##   改表 -> `apply_all()` -> 重读两张表 -> `refresh_live()` 遍历 "vehicle" 组，
##   逐台换掉 `def` 引用 + 按新的部件上限等比缩放当前损伤。
##
## 为什么不放在 `vehicle.gd`：载具脚本不该认识 tuning_editor；反过来
## `vehicle_parts.gd` / `vehicle_defs.gd` 互相 preload 会成环
## （parts 已经 preload 了 defs），所以桥单独立在插件这一侧。
##
## 生效时机（沿用锈潮 / 后勤那条老路）：编辑器里跑游戏是**同一个进程**，
## 静态字典是共用的 —— 面板按一下「应用到数据」，场上那台车下一帧就是新数值。

## 用 preload 而不是全局类名：headless `--script` 启动时全局类缓存还没刷到新文件。
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

const GROUP := "vehicle"


## 重读两张表并重新并档位表。只动数据层，不碰场上实例。
## ⚠ 走 `apply()` 而不是 `reload()`：`VehicleParts.reload()` 会命中 GDScript
## 原生的 `reload()`（重编译脚本 + 静态变量归零），不是清缓存。
static func reload_all() -> void:
	VehiclePartsX.apply()
	VehicleDefsX.apply()


## 只重读部件表 + 刷实例。
static func apply_parts() -> int:
	VehiclePartsX.apply()
	return refresh_live()


## 只重读档位表 + 刷实例。
static func apply_defs() -> int:
	VehicleDefsX.apply()
	return refresh_live()


## "应用到数据"：两张表一起重读，再推给场上所有车。返回刷新的车数。
static func apply_all() -> int:
	reload_all()
	return refresh_live()


static func parts_path() -> String:
	return VehiclePartsX.path_of()


static func defs_path() -> String:
	return VehicleDefsX.path_of()


static func parts_table() -> TuningTable:
	return VehiclePartsX.table()


static func defs_table() -> TuningTable:
	return VehicleDefsX.table()


## 落盘。编辑器里改完点「保存」走这里；自检可以传 `path_override` 的替身路径。
static func save(table: TuningTable, path: String) -> int:
	if table == null or path == "":
		return ERR_INVALID_PARAMETER
	return ResourceSaver.save(table, path)


## 场上（"vehicle" 组里）还活着的车有几台。
static func live_count() -> int:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return 0
	var n := 0
	for node in tree.get_nodes_in_group(GROUP):
		if node != null and is_instance_valid(node):
			n += 1
	return n


## 把新数值推给场上每一台车。返回真正刷新的台数。
## 没在跑场景（编辑器里没开游戏 / headless 脚本模式）就是 0，不算失败。
static func refresh_live() -> int:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return 0
	var n := 0
	for node in tree.get_nodes_in_group(GROUP):
		if node == null or not is_instance_valid(node):
			continue
		if _refresh_one(node):
			n += 1
	return n


## 刷一台车。规则：
##   1. `def` 整份换成新的（旧字典当场丢弃，不留悬挂引用）；
##   2. 部件按**新上限等比缩放** —— 保住当前损伤比例，改表不会顺手把车修好，
##      也不会因为上限变小而把半血的车变成满血；
##      表里新出现的部件按满血补进来；
##   3. 油量 / 车体耐久只夹到新上限：改大不会顺手加满，改小不会溢出。
static func _refresh_one(v: Node) -> bool:
	var id := str(v.get("def_id"))
	if id == "":
		return false
	var def := VehicleDefsX.get_def(id)
	if def.is_empty():
		return false
	v.set("def", def)

	var parts: Dictionary = v.get("parts") as Dictionary
	var parts_max: Dictionary = v.get("parts_max") as Dictionary
	if parts != null and parts_max != null:
		var old_max := parts_max.duplicate() as Dictionary
		var old_hp := parts.duplicate() as Dictionary
		parts_max.clear()
		parts.clear()
		for p in VehiclePartsX.part_set(id):
			var mx := VehiclePartsX.part_hp(id, p)
			var om := float(old_max.get(p, 0.0))
			var cur := float(old_hp.get(p, mx))
			# 这台车之前没这个部件（表里新增的）-> 按满血补
			var ratio := 1.0 if om <= 0.0 else clampf(cur / om, 0.0, 1.0)
			parts_max[p] = mx
			parts[p] = mx * ratio
		_sync_tire_alias(parts, parts_max)

	var fuel_max := float(def.get("fuel_max", 0.0))
	var hp_max := float(def.get("hp_max", 0.0))
	if fuel_max > 0.0:
		v.set("fuel", minf(float(v.get("fuel")), fuel_max))
	if hp_max > 0.0:
		v.set("hp", minf(float(v.get("hp")), hp_max))
	return true


## 四轮车的 "tire" 是四轮的只读聚合镜像（取最低 / 上限取最高），
## 和 `VehicleDamage._sync_tire_alias` 同一套语义，别在这里改出第二套。
static func _sync_tire_alias(parts: Dictionary, parts_max: Dictionary) -> void:
	if not parts.has("wheel_fl"):
		return
	var mn := 1.0e18
	var mx := 0.0
	for w in VehiclePartsX.WHEELS:
		if not parts.has(str(w)):
			continue
		mn = minf(mn, float(parts[str(w)]))
		mx = maxf(mx, float(parts_max[str(w)]))
	parts["tire"] = mn
	parts_max["tire"] = maxf(mx, 0.001)
