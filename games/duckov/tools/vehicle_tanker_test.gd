extends Node3D
## 油罐车 / 软管自检（V-36）。
##
## 要回答的问题只有四句（任务书原文的验收）：
##   1. 5 m 内连得上，5 m 外连不上
##   2. 连上之后真能往一台目标车里加油（**硬指标**）
##   3. 任一方行驶 → 断开
##   4. 超出距离 → 断开
## 顺带守两件事：油罐车不带崩 V-49 的六档基线；发电机的鸭子接口能接上。
##
## 用法：
##   godot --headless --path <proj> res://games/duckov/tools/vehicle_tanker_test.tscn
##
## 全程不依赖 Player（跟 vehicle_test 一个规矩），也不依赖真关卡：
## 地面是一块自搭的 StaticBody3D，车是 `vehicle.tscn` 直接实例化。

const VehicleScene := preload("res://games/duckov/scenes/vehicle.tscn")
const VehicleHoseX := preload("res://games/duckov/scripts/vehicle/vehicle_hose.gd")
const VehicleFuelX := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")

const TANKER := "vehicle_tanker"
const CAR := "vehicle_pickup"
## 泵油速率（油罐车软管表里的值），断言按它算
const FRAME_DT := 1.0 / 60.0

var _n := 0
var _bad := 0
var _tanker: Vehicle = null
var _car: Vehicle = null
var _gen: FakeGenerator = null


func _ready() -> void:
	_build_ground()
	await get_tree().physics_frame
	_test_def()
	_test_connect_range()
	_test_refuel()
	_test_moved_breaks()
	_test_far_breaks()
	_test_type_mismatch()
	_test_generator()
	await _test_live_tick()
	_finish()


# ---------------------------------------------------------------- 准备

func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


## 造一台车。默认**关掉** `_physics_process` —— 逻辑断言要的是确定的
## 一小步一小步，交给物理帧去跑会掺进重力 / 碰撞的噪声。
## 集成段（`_test_live_tick`）单独开回来。
func _make(id: String, pos: Vector3, live := false) -> Vehicle:
	var v := VehicleScene.instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	v.set_physics_process(live)
	return v


## 一对车：油罐车在原点，目标车沿 **X 轴** 摆开（并排，不吃车身长度的影响 ——
## 车长 5.6 m 的油罐车沿 Z 轴摆会和皮卡咬在一起）
func _pair(dist: float, live := false) -> void:
	_kill_all()
	_tanker = _make(TANKER, Vector3.ZERO)
	_car = _make(CAR, Vector3(dist, 0.0, 0.0))


## ⚠ 必须**当场** free，不能用 `queue_free`：后者要等这一帧结束，而新的一对车
## 马上就摆在同一组坐标上 —— 旧车还在树里，两个 CharacterBody3D 严丝合缝地重叠，
## 物理解算会把新车推开 2.4 m（实测），集成段那个「距离还在 5 m 内」就废了。
func _kill_all() -> void:
	for v in [_tanker, _car, _gen]:
		if v != null and is_instance_valid(v):
			remove_child(v)
			v.free()
	_tanker = null
	_car = null
	_gen = null


# ---------------------------------------------------------------- 1. 油罐车本身

func _test_def() -> void:
	_check("油罐车 vehicle_tanker 在配表里", VehicleDefs.get_def(TANKER).has("id"))
	_check("DEFS 与全集档数一致", VehicleDefs.DEFS.size() == VehicleDefs.ORDER_ALL.size())
	# V-49 的底线：ORDER 必须还是那六档，油罐车只进 ORDER_ALL
	_check("ORDER 仍是六档（V-49 基线不被带崩）", VehicleDefs.ORDER.size() == 6)
	# V-65 加了喷气机，档位总数不再是固定九档，保留底线并放宽计数。
	_check("ORDER_ALL 至少九档", VehicleDefs.ORDER_ALL.size() >= 9)
	_check("ORDER_ALL 含油罐车", VehicleDefs.ORDER_ALL.has(TANKER))
	_check("直升机仍在 ORDER_ALL", VehicleDefs.ORDER_ALL.has("vehicle_heli_transport"))
	_check("油罐车有软管配表", VehicleDefs.has_hose(TANKER))
	_check("六档都没软管（只有油罐车有）", _no_hose_on_six())
	# 油罐车的健康车读数：不带任何额外乘区
	_pair(4.0)
	var d := VehicleDefs.get_def(TANKER)
	_check("油罐车 极速 = 表值 7.20", is_equal_approx(_tanker.max_speed(), 7.20))
	_check("油罐车 加速 = 表值 3.75", is_equal_approx(_tanker.accel_rate(), 3.75))
	_check("油罐车 油量 = 表值 260", is_equal_approx(float(_tanker.fuel), 260.0))
	_check("油罐车 座位 = 2（司机 + 跟车员）", _tanker.seat_count() == 2)
	_check("油罐车 无车载挂点", not _tanker.has_hardpoint())
	_check("油罐车 尺寸 5.6 x 2.4 x 2.4",
		is_equal_approx(float(d.get("length", 0.0)), 5.6)
		and is_equal_approx(float(d.get("width", 0.0)), 2.4)
		and is_equal_approx(float(d.get("height", 0.0)), 2.4))
	_check("软管 连接距离 = 5 m（表驱动）",
		is_equal_approx(_tanker.hose_range(), 5.0))
	_check("软管 速率 = 25/s（表驱动）", is_equal_approx(_tanker.hose_rate(), 25.0))
	_check("油罐车 自身 has_hose()", _tanker.has_hose())
	_check("皮卡 自身 has_hose() = false", not _car.has_hose())


func _no_hose_on_six() -> bool:
	for id in VehicleDefs.ORDER:
		if VehicleDefs.has_hose(String(id)):
			return false
	return true


# ---------------------------------------------------------------- 2. 5 m 连接判定

func _test_connect_range() -> void:
	_pair(4.0)
	_check("4 m：连接距离内 → 连得上", _tanker.hose_connect(_car))
	_check("连上后 hose_connected()", _tanker.hose_connected())
	_check("连上后 hose_target() 是那台车", _tanker.hose_target() == _car)

	_pair(4.99)
	_check("4.99 m：仍在 5 m 内 → 连得上", _tanker.hose_connect(_car))

	_pair(5.01)
	_check("5.01 m：超出 5 m → 连不上", not _tanker.hose_connect(_car))
	_check("连不上时 hose_connected() 为假", not _tanker.hose_connected())

	_pair(6.0)
	_check("6 m：连不上", not _tanker.hose_connect(_car))

	# 边界：正好 5 m 算连得上（任务书说「5 m 内」，含端点）
	_pair(5.0)
	_check("正好 5.0 m：算在内 → 连得上", _tanker.hose_connect(_car))

	# 不是受油方的东西连不上
	_pair(4.0)
	var rock := Node3D.new()
	add_child(rock)
	_check("不是受油方（普通节点）连不上", not _tanker.hose_connect(rock))
	rock.queue_free()
	_check("空目标连不上", not _tanker.hose_connect(null))


# ---------------------------------------------------------------- 3. 加油（验收硬指标）

func _test_refuel() -> void:
	_pair(4.0)
	# 目标车先抽干，腾出容量好量
	_car.siphon()
	var tank_before := float(_tanker.fuel)
	_check("连接成功", _tanker.hose_connect(_car))
	# 泵 1 秒（60 帧）：速率 25/s
	var got := 0.0
	for _i in 60:
		got += VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("泵 1 秒后目标车油量 +25（验收硬指标）",
		is_equal_approx(float(_car.fuel), 25.0))
	_check("tick 返回值合计 = 25", is_equal_approx(got, 25.0))
	_check("油罐车自己少了同样的量", is_equal_approx(float(_tanker.fuel), tank_before - 25.0))
	_check("泵完后仍连着（没超距没行驶）", _tanker.hose_connected())
	_check("油料类型跟着过去（普通燃油）", str(_car.fuel_type) == VehicleFuelX.REGULAR)

	# 目标加满就停：不再往外流，但管子还插着
	for _i in 600:
		VehicleHoseX.tick(_tanker, FRAME_DT)
	var car_max := float(_car.def.get("fuel_max", 160.0))
	_check("目标加满后不再溢出", is_equal_approx(float(_car.fuel), car_max))
	_check("目标加满后软管仍连着", _tanker.hose_connected())
	var tank_now := float(_tanker.fuel)
	for _i in 60:
		VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("加满后再 tick 不偷油", is_equal_approx(float(_tanker.fuel), tank_now))

	# 油罐空了 → 拔管
	_tanker.fuel = 0.0
	_car.siphon()
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("油罐空了 → 断开，原因「油罐已空」",
		not _tanker.hose_connected() and _tanker.hose_note() == VehicleHoseX.WHY_DRY)


# ---------------------------------------------------------------- 4. 行驶 → 断开

func _test_moved_breaks() -> void:
	# 油罐车自己开动
	_pair(4.0)
	_tanker.hose_connect(_car)
	_tanker._speed = 6.0
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("油罐车行驶 → 断开，原因「行驶中断开软管」",
		not _tanker.hose_connected() and _tanker.hose_note() == VehicleHoseX.WHY_MOVED)
	_check("断开后目标车一点油没多", float(_car.fuel) > 0.0 and _no_pump(_tanker, _car))

	# 目标车开动
	_pair(4.0)
	_tanker.hose_connect(_car)
	_car._speed = 6.0
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("目标车行驶 → 断开", not _tanker.hose_connected()
		and _tanker.hose_note() == VehicleHoseX.WHY_MOVED)

	# 速度门以下（0.5 m/s）不算行驶
	_pair(4.0)
	_tanker.hose_connect(_car)
	_tanker._speed = 0.4
	_car._speed = 0.4
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("0.4 m/s（速度门以下）不算行驶 → 仍连着", _tanker.hose_connected())

	# 行驶中连不上
	_pair(4.0)
	_tanker._speed = 6.0
	_check("行驶中连不上", not _tanker.hose_connect(_car))
	_check("can_connect() 在行驶中为假", not VehicleHoseX.can_connect(_tanker, _car))


## 断开后再 tick：目标油量不应变化
func _no_pump(t: Vehicle, c: Vehicle) -> bool:
	var before := float(c.fuel)
	for _i in 10:
		VehicleHoseX.tick(t, FRAME_DT)
	return is_equal_approx(float(c.fuel), before)


# ---------------------------------------------------------------- 5. 超距 → 断开

func _test_far_breaks() -> void:
	_pair(4.0)
	_tanker.hose_connect(_car)
	# 沿 X 轴挪到 6 m（> 5 m）
	_car.global_position = Vector3(6.0, 0.0, 0.0)
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("目标开到 6 m → 断开，原因「超出软管长度」",
		not _tanker.hose_connected() and _tanker.hose_note() == VehicleHoseX.WHY_FAR)

	# 油罐车自己开走也一样
	_pair(4.0)
	_tanker.hose_connect(_car)
	_tanker.global_position = Vector3(-6.0, 0.0, 0.0)
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("油罐车开走 → 同样断开", not _tanker.hose_connected()
		and _tanker.hose_note() == VehicleHoseX.WHY_FAR)

	# 目标没了（出树）。⚠ 用 remove_child 而不是 queue_free：后者要等这一帧结束
	# 才真的出树，`is_inside_tree()` 此刻还是 true，这条断言就永远红不了。
	_pair(4.0)
	_tanker.hose_connect(_car)
	remove_child(_car)
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("目标失效 → 断开，原因「目标已失效」",
		not _tanker.hose_connected() and _tanker.hose_note() == VehicleHoseX.WHY_GONE)
	_car.free()
	_car = null


# ---------------------------------------------------------------- 6. 油料类型（复用 V-35 规矩）

func _test_type_mismatch() -> void:
	_pair(4.0)
	# 目标车装的是高辛烷且还有油 → 不收油罐车的普通燃油
	_car.fuel_type = VehicleFuelX.OCTANE
	_car.fuel = 100.0
	_check("油型不符时连不上", not _tanker.hose_connect(_car))

	# 先连上再换油型 → 下一帧拔管
	_pair(4.0)
	_car.siphon()
	_tanker.hose_connect(_car)
	_car.fuel_type = VehicleFuelX.OCTANE
	_car.fuel = 50.0
	VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("连着时目标换了别的油 → 断开，原因「油料类型不符」",
		not _tanker.hose_connected() and _tanker.hose_note() == VehicleHoseX.WHY_TYPE)

	# 高辛烷油罐车给高辛烷车加：油型一致，正常流
	_pair(4.0)
	_tanker.fuel_type = VehicleFuelX.OCTANE
	_car.fuel_type = VehicleFuelX.OCTANE
	_car.fuel = 100.0
	_check("同油型（高辛烷）能连上", _tanker.hose_connect(_car))
	for _i in 60:
		VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("同油型泵 1 秒 +25", is_equal_approx(float(_car.fuel), 125.0))


# ---------------------------------------------------------------- 7. 发电机接口

func _test_generator() -> void:
	_pair(4.0)
	_gen = FakeGenerator.new()
	add_child(_gen)
	_gen.global_position = Vector3(3.0, 0.0, 0.0)
	_check("发电机（鸭子接口）被认成受油方", VehicleHoseX.is_target(_gen))
	_check("发电机不是车辆分支", not VehicleHoseX.is_vehicle(_gen))
	_check("发电机能连上", _tanker.hose_connect(_gen))
	for _i in 60:
		VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("发电机被加了 25 油", is_equal_approx(_gen.fuel, 25.0))
	_check("发电机收到的油型 = 油罐车的油型",
		_gen.last_type == VehicleFuelX.REGULAR)
	# 发电机满了就停
	for _i in 600:
		VehicleHoseX.tick(_tanker, FRAME_DT)
	_check("发电机加满到上限 80 就停", is_equal_approx(_gen.fuel, 80.0))
	_check("发电机加满后软管仍连着", _tanker.hose_connected())


# ---------------------------------------------------------------- 8. 集成：真物理帧

## 把 `_physics_process` 打开，确认 `vehicle.gd` 真的在每帧调软管
## （前面几段都是手点 `tick()`，这一段才算接进主循环）。
func _test_live_tick() -> void:
	_kill_all()
	_tanker = _make(TANKER, Vector3.ZERO)
	_car = _make(CAR, Vector3(4.0, 0.0, 0.0))
	# ⚠ 先让物理服务器同步一次变换，**再**开驱动。同一帧里 add_child 两台
	# CharacterBody3D，物理世界拿到的是「两台都在原点」的旧变换，解算会把油罐车
	# 顶到目标车头上（实测：y 抬到 1.5、x 直接吸附到对方那一列）。
	await get_tree().physics_frame
	_tanker.set_physics_process(true)
	_car.set_physics_process(true)
	await get_tree().physics_frame
	_car.siphon()
	var tank_before := float(_tanker.fuel)
	_tanker.hose_connect(_car)
	for _i in 30:
		await get_tree().physics_frame
	var moved := float(_car.fuel)
	var drained := tank_before - float(_tanker.fuel)
	_check("物理帧里真在泵油（目标油量上涨）", moved > 0.0)
	_check("油罐车少的 = 目标多的", is_equal_approx(drained, moved))
	_check("30 帧不超过速率上限（25/s）", moved <= 25.0 * (30.0 * FRAME_DT) + 1.0)
	_check("集成段结束时仍连着", _tanker.hose_connected())


# ---------------------------------------------------------------- 收尾

func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-42s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	print("[veh-tanker] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ---------------------------------------------------------------- 发电机替身

## 项目里今天**没有**发电机实体（S7 能源区的 `RustProducer(kind="energy")` 只有
## 血量没有油箱），所以这里按 `VehicleHose` 的鸭子接口做一个替身，证明那条路是通的。
## 谁真去做了发电机，实现这四个方法（`hose_fuel_max` / `hose_fuel` / `hose_refuel`
## / `hose_name`，可选 `hose_accepts` / `hose_speed`）就能直接接上软管。
class FakeGenerator extends Node3D:
	const CAP := 80.0
	var fuel := 0.0
	var last_type := ""

	func hose_fuel_max() -> float:
		return CAP

	func hose_fuel() -> float:
		return fuel

	func hose_refuel(amount: float, t: String) -> float:
		var got := minf(amount, maxf(CAP - fuel, 0.0))
		fuel += got
		if got > 0.0:
			last_type = t
		return got

	func hose_name() -> String:
		return "发电机"
