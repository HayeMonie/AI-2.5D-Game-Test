class_name VehicleHose
extends RefCounted
## 载具软管层（V-36）：油罐车那根管子。规则全在这儿，状态挂在车身上（`Vehicle._hose`）。
##
## 三个硬规则（任务书原文）：
##   1. 连接：目标在 **5 m 内**（`hose.range`，表驱动）→ 连得上
##   2. 断开：**任一方行驶中**（速度 > `hose.stop_speed`）→ 拔管
##   3. 断开：**超出距离** → 拔管
##
## 泵油**不新造一套加油逻辑**：直接复用 V-34/V-35 的 `VehicleFuel.refuel_with()`，
## 于是「不同油不能混加、要换油先抽干」这条规矩对软管同样成立 —— 想给一台装了
## 高辛烷的车加普通燃油，连上也会立刻断（原因「油料类型不符」）。
##
## 受油方是**鸭子类型**，两条路：
##   · 车辆：有 `fuel` + `refuel_with()`（就是 `Vehicle`）
##   · 发电机：有 `hose_fuel_max()` + `hose_refuel()`（可选 `hose_fuel()` /
##     `hose_accepts()` / `hose_name()` / `hose_speed()`）
## 项目里今天**没有**发电机实体（S7 能源区的 `RustProducer(kind="energy")` 只有
## 血量没有油箱），所以这条路是提前留好的接口：谁做了发电机，实现这四个方法就能接上。

const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

## 断开原因（UI / 自检读 `Vehicle.hose_note()`）
const WHY_NONE := ""
const WHY_GONE := "目标已失效"
const WHY_MOVED := "行驶中断开软管"
const WHY_FAR := "超出软管长度"
const WHY_TYPE := "油料类型不符"
const WHY_DRY := "油罐已空"


## 连接状态挂在车身上：`{"target": Node, "why": String}`。
## ⚠ 运行时状态，**不需要持久化**：连着一根管子上一次存档没有意义。
static func _state(v) -> Dictionary:
	if v._hose == null or not (v._hose is Dictionary):
		v._hose = {}
	return v._hose as Dictionary


# ---------------------------------------------------------------- 本车读数

static func has_hose(v) -> bool:
	return VehicleDefsX.has_hose(str(v.def_id))


## 连接距离上限（m）。世界坐标中心距，和 `length` / `width` 一张表。
static func hose_range(v) -> float:
	return VehicleDefsX.hose_num(str(v.def_id), "range")


## 泵油速率（油量/秒）
static func hose_rate(v) -> float:
	return VehicleDefsX.hose_num(str(v.def_id), "rate")


## 「行驶中」的速度门（m/s）：任一方超过就算在跑
static func stop_speed(v) -> float:
	return VehicleDefsX.hose_num(str(v.def_id), "stop_speed")


# ---------------------------------------------------------------- 受油方契约

## 这是个能加油的东西吗（车辆 or 发电机接口）
static func is_target(n: Node) -> bool:
	return is_vehicle(n) or is_generator(n)


## 车辆：有油量字段 + `refuel_with()`
static func is_vehicle(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	return n.get("fuel") != null and n.has_method("refuel_with")


## 发电机（接口）：有 `hose_fuel_max()` + `hose_refuel()`
static func is_generator(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	return n.has_method("hose_fuel_max") and n.has_method("hose_refuel")


## 世界坐标（软管按中心距判，不按车体表面）
static func pos_of(n: Node) -> Vector3:
	if n is Node3D:
		return (n as Node3D).global_position
	return Vector3.ZERO


static func name_of(n: Node) -> String:
	if n == null or not is_instance_valid(n):
		return ""
	if is_vehicle(n) and n.has_method("def_name"):
		return str(n.def_name())
	if n.has_method("hose_name"):
		return str(n.hose_name())
	return str(n.name)


## 目标现在的速度（m/s）。发电机一般不动 = 0，除非它自己报 `hose_speed()`
static func speed_of(n: Node) -> float:
	if n == null or not is_instance_valid(n):
		return 0.0
	if n.has_method("hose_speed"):
		return absf(float(n.hose_speed()))
	if n.has_method("speed"):
		return absf(float(n.speed()))
	return 0.0


## 目标还装得下多少油
static func room_of(n: Node) -> float:
	if n == null or not is_instance_valid(n):
		return 0.0
	if is_vehicle(n):
		var mx := float(n.def.get("fuel_max", 1000.0))
		return maxf(mx - float(n.fuel), 0.0)
	var full := float(n.hose_fuel_max())
	var now := float(n.hose_fuel()) if n.has_method("hose_fuel") else 0.0
	return maxf(full - now, 0.0)


## 目标现在收不收这种油（复用 V-35 那条「有油只收同类」）
static func accepts(n: Node, t: String) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	if is_vehicle(n):
		return VehicleFuel.can_accept(n, t)
	if n.has_method("hose_accepts"):
		return bool(n.hose_accepts(t))
	return true


## 真加油。**复用 `VehicleFuel.refuel_with()`**，不另起炉灶。返回实际加进去的量
static func pour(n: Node, amount: float, t: String) -> float:
	if n == null or not is_instance_valid(n) or amount <= 0.0:
		return 0.0
	if is_vehicle(n):
		return float(n.refuel_with(amount, t))
	return float(n.hose_refuel(amount, t))


# ---------------------------------------------------------------- 连接 / 断开

static func target_of(v) -> Node:
	var n := _state(v).get("target") as Node
	if n == null or not is_instance_valid(n):
		return null
	return n


static func is_hose_connected(v) -> bool:
	return target_of(v) != null


## 上一次断开的原因（连着的时候是空串）
static func note_of(v) -> String:
	return str(_state(v).get("why", WHY_NONE))


static func distance_to(v, n: Node) -> float:
	return v.global_position.distance_to(pos_of(n))


## 现在能不能连上（不改动状态，UI 拿它亮不亮提示）
static func can_connect(v, n: Node) -> bool:
	if not has_hose(v) or v.destroyed:
		return false
	if not is_target(n):
		return false
	if not accepts(n, VehicleFuel.type_of(v)):
		return false
	if float(v.fuel) <= 0.0:
		return false
	if distance_to(v, n) > hose_range(v):
		return false
	if absf(float(v.speed())) > stop_speed(v) or speed_of(n) > stop_speed(v):
		return false
	return true


## 插管。成不成都返回一个 bool，UI 直接拿去说话。
## ⚠ 不叠连接：已经连着别的就先拔掉再连新的（一根管子只喂一台）。
static func connect_to(v, n: Node) -> bool:
	if not can_connect(v, n):
		return false
	_state(v)["target"] = n
	_state(v)["why"] = WHY_NONE
	return true


static func disconnect_hose(v, why := WHY_NONE) -> void:
	_state(v)["target"] = null
	_state(v)["why"] = why


# ---------------------------------------------------------------- 每帧

## 由 `Vehicle._physics_process()` 调（权威侧）。返回本帧真正泵出去的量。
## 每帧按序过三道闸：目标还在 → 没人在跑 → 没超距，然后才轮到泵油。
static func tick(v, delta: float) -> float:
	if not has_hose(v) or v.destroyed:
		return 0.0
	var tgt := target_of(v)
	if tgt == null:
		return 0.0
	if not is_target(tgt) or (tgt is Node3D and not (tgt as Node3D).is_inside_tree()):
		disconnect_hose(v, WHY_GONE)
		return 0.0
	# 1) 任一方行驶中 → 拔管
	if absf(float(v.speed())) > stop_speed(v) or speed_of(tgt) > stop_speed(v):
		disconnect_hose(v, WHY_MOVED)
		return 0.0
	# 2) 超出距离 → 拔管
	if distance_to(v, tgt) > hose_range(v):
		disconnect_hose(v, WHY_FAR)
		return 0.0
	# 3) 油罐空了 / 目标收不了这种油 → 拔管（V-35 的换油规矩对软管一样算数）
	var t := VehicleFuel.type_of(v)
	if float(v.fuel) <= 0.0:
		disconnect_hose(v, WHY_DRY)
		return 0.0
	if not accepts(tgt, t):
		disconnect_hose(v, WHY_TYPE)
		return 0.0
	# 4) 泵油：按速率、按目标余量、按自己还剩多少，三者取小
	var room := room_of(tgt)
	if room <= 0.0:
		return 0.0  # 目标满了，管子还插着，只是不流
	var want := minf(hose_rate(v) * maxf(delta, 0.0), room)
	want = minf(want, float(v.fuel))
	if want <= 0.0:
		return 0.0
	v.fuel = float(v.fuel) - want
	var got := pour(tgt, want, t)
	# 加不进去的部分（类型被拒 / 目标接口自己限流）原路退回油罐，别凭空蒸发
	if got < want:
		v.fuel = float(v.fuel) + (want - got)
	return got
