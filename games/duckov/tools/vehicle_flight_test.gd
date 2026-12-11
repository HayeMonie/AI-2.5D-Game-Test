extends Node3D
## V-56 飞行底座自检：运输直升机的起飞 / 爬升 / 巡航 / 下降 / 接地全过程，
## 外加升限、松杆悬停、油尽不起飞、落地条件（坡度 / 净空 / 障碍）与六档基线不受影响。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_flight_test.tscn
##
## 和 `vehicle_test.gd` 一个路子：用 `TestDriver` 替身，输入直接给值，headless 可跑。

const SETTLE_FRAMES := 30
const MAX_FRAMES := 1800
## V-64 ｜ 手感层静态断言走 preload（不新增 class_name，也不用刷全局类缓存）。
const VehicleFlightX := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
## VehicleFlight.Phase.CRUISE = 3（GROUNDED=0 / TAKEOFF=1 / CLIMB=2 / CRUISE=3）
const CRUISE_PHASE := 3

var _v: Vehicle = null
var _driver: TestDriver = null
var _phase := 0
var _frames := 0
var _busy := false
var _peak_alt := 0.0
var _climb_alt0 := 0.0
var _hover_alt := 0.0
var _fwd0 := Vector3.ZERO
var _n := 0
var _bad := 0


func _ready() -> void:
	_build_world()
	_check_setup()
	_check_feel()
	_check_horizontal_yaw()
	if OS.get_cmdline_user_args().has("--heli-feel-only"):
		_finish()
		return
	_v = _make("vehicle_heli_transport", Vector3(0.0, 0.0, 0.0))
	_driver = TestDriver.new()
	add_child(_driver)
	_v.enter(_driver, 0)
	print("[veh-flight] V-56 运输直升机飞行底座自检 start")


func _build_world() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800.0, 2.0, 800.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


## 不依赖任何飞行实例的三条静态断言：档位集合、飞行器判定、六档基线没被动。
func _check_setup() -> void:
	var order := VehicleDefs.ORDER.duplicate() as Array[String]
	_check("ORDER 仍是六档", order.size() == 6)
	_check("ORDER_ALL 含直升机", (VehicleDefs.ORDER_ALL as Array).has("vehicle_heli_transport"))
	var d := VehicleDefs.get_def("vehicle_heli_transport")
	_check("直升机档位可读", not d.is_empty())
	_check("档位是飞行器", not (d.get("flight", {}) as Dictionary).is_empty())
	_check("除两个已知飞行器外，其余档位都不是飞行器", _no_other_aircraft())
	_check("无硬点（首版不打架）", (d.get("hardpoint", {}) as Dictionary).is_empty())
	_check("全员禁火 no_rider_fire", bool(d.get("no_rider_fire", false)))
	_check("1 驾驶员 + 5 乘客", (d.get("seats", []) as Array).size() == 6)
	_check("货舱 4 箱当量", int(d.get("logi_crates", 0)) == 4)


## 除两个已知飞行器（运输直升机 / 喷气机）外，其余档位都不该带 `flight` 段。
## ⚠ 保护意图别删：误给地面车加 flight 段时这条会变红。jet 的 `flight` 段只放
## `{"fixed_wing": true}` 作标记，数值在独立的 `jet` 字典里，不走 VehicleFlight 状态机。
func _no_other_aircraft() -> bool:
	for id in VehicleDefs.ORDER_ALL:
		if id in ["vehicle_heli_transport", "vehicle_jet"]:
			continue
		if not (VehicleDefs.get_def(id).get("flight", {}) as Dictionary).is_empty():
			return false
	return true


func _physics_process(_delta: float) -> void:
	if _v == null or _busy:
		return
	_frames += 1
	_busy = true
	match _phase:
		0: await _p_takeoff()
		1: await _p_climb()
		2: await _p_ceiling()
		3: await _p_hover()
		4: await _p_forward()
		5: await _p_descend()
		6: await _p_land_checks()
		7: await _p_out_of_fuel()
		# ⚠ 这两个阶段内部有 await，必须 await 掉：不 await 就等于每帧新起一个协程，
		# 同一条断言会被打上千遍（第一版就是这样刷出 13639 条断言的）。
		8: await _phase_passengers_and_cargo()
		_: _finish()
	_busy = false


## 起飞：先 spool（不离地），到点自动转爬升
func _p_takeoff() -> void:
	if _frames < SETTLE_FRAMES:
		return
	if _frames == SETTLE_FRAMES:
		_check("接地时 phase=grounded", _v.flight_phase() == "grounded")
		_check("motion_mode=FLOATING",
			_v.motion_mode == CharacterBody3D.MOTION_MODE_FLOATING)
		_check("接地下 is_airborne=false", not _v.is_airborne())
		_driver.lift = 1.0
		return
	if _v.flight_phase() == "takeoff":
		_check_cond("起飞准备中不离地", _v.altitude() < 0.3)
		return
	if _v.flight_phase() == "climb":
		_check("spool 结束后自动爬升", true)
		_climb_alt0 = _v.altitude()
		_frames = 0
		_phase = 1


func _p_climb() -> void:
	_peak_alt = maxf(_peak_alt, _v.altitude())
	_check_cond("爬升中 vario>0", _v.climb_rate() > 0.0)
	if _v.altitude() > 15.0:
		_check("爬升到 15 m 以上", true)
		_frames = 0
		_phase = 2


## 升限：一直拉满也到不了 max_alt + 1
func _p_ceiling() -> void:
	_peak_alt = maxf(_peak_alt, _v.altitude())
	var max_alt := float((VehicleDefs.get_def("vehicle_heli_transport")
		.get("flight", {}) as Dictionary).get("max_alt", 120.0))
	if _frames > 1200 or _v.altitude() >= max_alt - 0.5:
		_check("升限不超 max_alt", _v.altitude() <= max_alt + 0.5)
		_driver.lift = 0.0
		_frames = 0
		_phase = 3


## 松杆悬停：高度基本不动，阶段进 cruise
func _p_hover() -> void:
	if _frames < 20:
		return
	_check("松杆进 cruise", _v.flight_phase() == "cruise")
	_hover_alt = _v.altitude()
	await _wait(60)
	_check("悬停高度稳定", absf(_v.altitude() - _hover_alt) < 0.6)
	_check_cond("悬停 vario≈0", absf(_v.climb_rate()) < 0.05)
	_fwd0 = _v.global_position
	_driver.input = Vector2(0.0, 1.0)
	_frames = 0
	_phase = 4


## 前飞：巡航高度上给油门，水平位移要出来，高度不掉
func _p_forward() -> void:
	if _frames < 120:
		return
	var moved := Vector2(_v.global_position.x - _fwd0.x,
		_v.global_position.z - _fwd0.z).length()
	_check("巡航前飞位移 > 5 m", moved > 5.0)
	_check("前飞不掉高", _v.altitude() > _hover_alt - 1.0)
	# BUG.37：W = 世界 -Z（屏幕上方）；业务 +Z 前向对应 yaw = PI，机头跟移动方向
	var dz := _v.global_position.z - _fwd0.z
	_check("V-66 W 往屏幕上方（世界 -Z）平移", dz < -5.0)
	_check("BUG.37 机头与移动方向一致（-Z）",
		absf(wrapf(float(_v._heading) - PI, -PI, PI)) < 0.35)
	await _p_horizontal_control()
	_driver.input = Vector2.ZERO
	_driver.lift = -1.0
	_frames = 0
	_phase = 5


## 真实物理场景上的松杆/反向控制，纯函数数值之外再验证drive接线。
func _p_horizontal_control() -> void:
	_driver.input = Vector2.ZERO
	var hover_pos := _v.global_position
	var hover_height := _v.global_position.y
	var stop_frame := -1
	for i in 240:
		await get_tree().physics_frame
		if stop_frame < 0 and _v.speed() < 0.1:
			stop_frame = i + 1
	var hover_drift := Vector2(_v.global_position.x - hover_pos.x, _v.global_position.z - hover_pos.z).length()
	_check("实飞 松杆水平停住且世界高度保持", stop_frame > 0 and stop_frame <= 192
		and _v.speed() < 0.08 and absf(_v.global_position.y - hover_height) < 0.1)
	_check("实飞 松杆保留可见惯性滑行", hover_drift > 3.0 and hover_drift < 13.0)
	_driver.input = Vector2(0.0, 1.0)
	await _wait(120)
	var initial_velocity := Vector2(_v.velocity.x, _v.velocity.z)
	_check("实飞 BUG.37 前飞机头与实际速度同向",
		Vector2(sin(_v.heading()), cos(_v.heading())).dot(initial_velocity.normalized()) > 0.999)
	_driver.input = Vector2(0.0, -1.0)
	var reverse_frame := -1
	var reverse_yaw_aligned := true
	for i in 120:
		await get_tree().physics_frame
		var current := Vector2(_v.velocity.x, _v.velocity.z)
		if current.length() > 0.2:
			reverse_yaw_aligned = reverse_yaw_aligned and Vector2(
				sin(_v.heading()), cos(_v.heading())).dot(current.normalized()) > 0.995
		if reverse_frame < 0 and current.dot(initial_velocity) <= 0.0:
			reverse_frame = i + 1
	var reversed := Vector2(_v.velocity.x, _v.velocity.z).dot(initial_velocity) < 0.0
	_check("实飞 反向输入先制动后建立反向速度", reverse_frame >= 45 and reverse_frame <= 96 and reversed)
	_check("实飞 BUG.37 制动与反打全程机头跟最终速度", reverse_yaw_aligned)
	_driver.input = Vector2.ZERO
	await _wait(240)
	_check("实飞 反向后松杆仍能稳定悬停", _v.speed() < 0.08 and _v.flight_phase() == "cruise")
	print("    · heli_live hover_stop=%.3fs drift=%.3fm reverse_zero=%.3fs initial_speed=%.3f final_speed=%.3f" % [
		float(stop_frame) / 60.0, hover_drift, float(reverse_frame) / 60.0, initial_velocity.length(), _v.speed()])


## 下降 → 接地 → 回 grounded
func _p_descend() -> void:
	if _frames < 10:
		return
	_check_cond("下降中 phase=descend 或已接地",
		_v.flight_phase() == "descend" or _v.flight_phase() == "touchdown"
		or _v.flight_phase() == "grounded")
	if _v.altitude() < 0.3:
		await _wait(60)
		_check("接地后 phase=grounded", _v.flight_phase() == "grounded")
		_check("接地高度归零", _v.altitude() < 0.3)
		_driver.lift = 0.0
		_frames = 0
		_phase = 6


## 落地条件：平地可落、坡地拒、有天花板拒
func _p_land_checks() -> void:
	var flat := _v.can_land()
	_check("平地可落地", bool(flat.get("ok", false)))

	# 25° 斜坡：超过 land_slope 10°
	var slope := StaticBody3D.new()
	var s_shape := CollisionShape3D.new()
	var s_box := BoxShape3D.new()
	s_box.size = Vector3(60.0, 2.0, 60.0)
	s_shape.shape = s_box
	slope.add_child(s_shape)
	slope.position = Vector3(0.0, 9.0, 0.0)
	slope.rotation.z = deg_to_rad(25.0)
	slope.collision_layer = 1
	add_child(slope)
	await _wait(4)
	_v.global_position = Vector3(0.0, 14.0, 0.0)
	await _wait(4)
	var r_slope := _v.can_land()
	_check("25° 坡地拒绝落地", not bool(r_slope.get("ok", true)))
	_check("拒绝原因提到坡度", str(r_slope.get("why", "")).contains("坡度"))
	slope.queue_free()

	# 净空不足：头顶 3.1 m 处加一块板（板厚 1 m，底面 2.6 m，净空 2.1 m < 3 m）
	var ceil_body := StaticBody3D.new()
	var c_shape := CollisionShape3D.new()
	var c_box := BoxShape3D.new()
	c_box.size = Vector3(40.0, 1.0, 40.0)
	c_shape.shape = c_box
	ceil_body.add_child(c_shape)
	ceil_body.position = Vector3(0.0, 3.1, 0.0)
	ceil_body.collision_layer = 1
	add_child(ceil_body)
	await _wait(4)
	var r_ceil := _can_land_from(Vector3(0.0, 0.0, 0.0))
	_check("净空不足拒绝落地", not bool(r_ceil.get("ok", true)))
	_check("拒绝原因提到净空", str(r_ceil.get("why", "")).contains("净空"))
	ceil_body.queue_free()
	await _wait(4)
	_frames = 0
	_phase = 7
	_frames = 0
	_phase = 7


## 油尽：不能起飞，也不能靠拉升得到高度
func _p_out_of_fuel() -> void:
	# 先把车放回地面（上一段为了测坡地把它挪到了 14 m 高空）
	_driver.lift = 0.0
	_v.global_position = Vector3(0.0, 0.0, 0.0)
	await _wait(10)
	_v.fuel = 0.0
	_driver.lift = 1.0
	await _wait(200)
	_check("油尽不起飞", _v.altitude() < 0.3)
	_check("油尽不吃拉升指令",
		_v.flight_phase() == "grounded" or _v.flight_phase() == "touchdown")
	_driver.lift = 0.0
	_v.fuel = float(VehicleDefs.get_def("vehicle_heli_transport").get("fuel_max", 300.0))
	_frames = 0
	_phase = 8


## 席位与货舱读数（V-57 / V-59 的底座，这里只确认声明没被写错）
func _phase_passengers_and_cargo() -> void:
	_check("座位数 = 6", _v.seat_count() == 6)
	_check("0 席是 driver", _v.seat_role(0) == VehicleDefs.ROLE_DRIVER)
	_check("1~5 席是 passenger", _v.seat_role(1) == VehicleDefs.ROLE_PASSENGER
		and _v.seat_role(5) == VehicleDefs.ROLE_PASSENGER)
	_check("乘客不能开火（no_rider_fire）", not _driver.can_fire())
	_check("货舱容量 4", LogiVehicleBridge.crate_cap(_v) == 4)
	await _p_boarding()


## 接地能登离、空中允许手动离席但不允许登机、超员拒绝
func _p_boarding() -> void:
	_v.fuel = float(VehicleDefs.get_def("vehicle_heli_transport").get("fuel_max", 300.0))
	# 上一段把油抽干了（油尽会自转下沉），等它重新接地再开门
	await _wait(30)
	_check("接地时舱门开", _v.flight_grounded())
	# 装满 6 个座
	var riders: Array = [_driver]
	for i in range(1, 6):
		var d := TestDriver.new()
		add_child(d)
		riders.append(d)
		_check("第 %d 席可登机" % i, _v.enter(d, i) == i)
	_check("满员 6 人", _v.rider_count() == 6)
	var extra := TestDriver.new()
	add_child(extra)
	_check("超员拒绝登机", _v.enter(extra, -1) == -1)
	_check("超员后仍是 6 人", _v.rider_count() == 6)

	# 起飞后：普通乘员可手动离席，新增登机仍拒绝。
	_driver.lift = 1.0
	await _wait(200)
	_check("起飞后已升空", _v.altitude() > 3.0)
	_check("空中允许乘员手动离机", _v.exit(_v.rider_at(1)))
	_check("空中拒绝登机", _v.enter(extra, -1) == -1)
	_check("空中舱门关", not _v.flight_grounded())

	# 落地后恢复
	_driver.lift = -1.0
	for _i in 600:
		await get_tree().physics_frame
		if _v.flight_phase() == "grounded":
			break
	_driver.lift = 0.0
	_check("落地后舱门重开", _v.flight_grounded())
	_check("接地后其他乘员可离机", _v.exit(_v.rider_at(2)))
	_check("空中与接地各离席一人后剩 4 人", _v.rider_count() == 4)
	extra.queue_free()
	_phase = 9


# ---------------------------------------------------------------- 工具

func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


## 站在指定位置量落地条件（临时挪车再挪回去，测完由调用方复位）
func _can_land_from(pos: Vector3) -> Dictionary:
	var saved := _v.global_position
	_v.global_position = pos
	var r := _v.can_land()
	_v.global_position = saved
	return r


## 只报一次的断言（每阶段可能连续跑很多帧）
func _check_cond(what: String, ok: bool) -> void:
	if _seen.has(what):
		if not ok:
			_seen[what] = false
		return
	_seen[what] = ok


var _seen: Dictionary = {}


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-34s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	for k in _seen:
		_check(str(k), bool(_seen[k]))
	print("[veh-flight] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ---------------------------------------------------------------- V-64 手感层断言

## V-66 ｜ Cleared Hot 式周期变距 / 屏幕方向输入 / 机身姿态 / spool 升力断言。
## 全部走 `VehicleFlightX.xxx` 静态函数 + 轻量探针，不推进物理帧、不碰场上的
## `_v`，所以既有时序断言一条都不会被扰动。
func _check_feel() -> void:
	var d := VehicleDefs.get_def("vehicle_heli_transport")
	var f := d.get("flight", {}) as Dictionary
	var p := FeelProbe.new()
	p.def = d
	p._flight = {"phase": CRUISE_PHASE, "spool": 0.0,
		"altitude": 10.0, "vario": 0.0}

	for k in ["pitch_mul", "roll_mul", "spool_lift", "cyclic_accel", "tilt_response",
			"hover_brake", "lift_response"]:
		_check("V-66 手感键已配 " + k, f.has(k))

	# a) Cleared Hot 式周期变距：满杆加速、极速收敛在 speed、松杆滑一段后自稳刹停
	var mx := float(d.get("speed", 14.0))
	var dt := 1.0 / 60.0
	var vel := Vector2.ZERO
	var tilt := Vector2.ZERO
	var after_quarter := 0.0
	for i in 600:
		var st := VehicleFlightX.cyclic_step(p, vel, tilt, Vector2(0.0, -1.0), mx, dt)
		vel = st["vel"]
		tilt = st["tilt"]
		if i == 14:
			after_quarter = vel.length()
	_check("V-66 起步先倾机身（0.25 s 内速度 < 满速 25%）", after_quarter < mx * 0.25)
	_check("V-66 满杆 10 s 极速收敛到 speed（±5%）", absf(vel.length() - mx) < mx * 0.05)
	_check("V-66 速度方向 = 输入方向", vel.normalized().dot(Vector2(0.0, -1.0)) > 0.99)
	var v_release := vel.length()
	var drift := 0.0
	for _i in 180:
		var st2 := VehicleFlightX.cyclic_step(p, vel, tilt, Vector2.ZERO, mx, dt)
		vel = st2["vel"]
		tilt = st2["tilt"]
		drift += vel.length() * dt
	_check("V-66 松杆有惯性滑行（3 s 漂移 > 4 m）", drift > 4.0)
	_check("V-66 松杆自稳 3 s 刹到 20% 以下", vel.length() < v_release * 0.2)
	_check("V-66 自稳时机身后仰（倾角反向速度）",
		tilt.dot(Vector2(0.0, -1.0)) <= 0.0)

	# b) 屏幕方向：W = 屏幕上方，按相机偏航转；与步行同一套约定
	_check("V-66 W 在 yaw=0 时是世界 -Z",
		VehicleFlightX.screen_wish(Vector2(0.0, 1.0), 0.0).distance_to(Vector2(0.0, -1.0)) < 0.001)
	var rot := VehicleFlightX.screen_wish(Vector2(0.0, 1.0), deg_to_rad(30.0))
	var want := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, deg_to_rad(30.0))
	_check("V-66 W 跟随相机偏航", rot.distance_to(Vector2(want.x, want.z)) < 0.001)

	# c) 姿态：倾角投到机身系 —— 往机头方向倾 = 低头，往右侧倾 = 右倾
	var fwd_tilt := Vector2(sin(0.0), cos(0.0))
	var right_tilt := Vector2(-cos(0.0), sin(0.0))
	var att_f := VehicleFlightX.attitude_from_tilt(p, fwd_tilt, 0.0)
	var att_r := VehicleFlightX.attitude_from_tilt(p, right_tilt, 0.0)
	_check("V-66 前倾满倾角 = pitch_mul 低头",
		is_equal_approx(rad_to_deg(att_f.x), float(f.get("pitch_mul", 0.0))) and absf(att_f.y) < 0.001)
	_check("V-66 右倾满倾角 = roll_mul 侧倾",
		is_equal_approx(rad_to_deg(att_r.y), float(f.get("roll_mul", 0.0))) and absf(att_r.x) < 0.001)
	_check("V-66 机头转 180° 后同一倾角变后仰",
		VehicleFlightX.attitude_from_tilt(p, fwd_tilt, PI).x < 0.0)

	# d) spool 未满时升力小于满 spool
	var tt := float(f.get("takeoff_time", 2.0))
	var low := VehicleFlightX.spool_lift_scale(p, tt * 0.25)
	var mid := VehicleFlightX.spool_lift_scale(p, tt)
	var high := VehicleFlightX.spool_lift_scale(p, tt * 2.0)
	_check("V-64 spool 未满升力 < 满 spool", low < mid and mid < high)
	_check("V-64 满 spool 升力系数为 1", is_equal_approx(high, 1.0))

	# 缺省：摘掉姿态 / spool 键，姿态零倾斜、spool 恒满升力；hover_brake=0 时松杆一直飘
	var plain := d.duplicate(true) as Dictionary
	var pf := (plain.get("flight", {}) as Dictionary).duplicate(true) as Dictionary
	for k in ["pitch_mul", "roll_mul", "spool_lift"]:
		pf.erase(k)
	pf["hover_brake"] = 0.0
	plain["flight"] = pf
	var p0 := FeelProbe.new()
	p0.def = plain
	p0._flight = p._flight.duplicate(true)
	_check("V-66 缺省姿态零倾斜",
		VehicleFlightX.attitude_from_tilt(p0, Vector2(0.7, 0.7), 0.3).length() < 0.0001)
	_check("V-64 缺省 spool 升力恒 1",
		is_equal_approx(VehicleFlightX.spool_lift_scale(p0, 0.0), 1.0))
	var st0 := VehicleFlightX.cyclic_step(p0, Vector2(0.0, 5.0), Vector2.ZERO,
		Vector2.ZERO, mx, dt)
	_check("V-66 hover_brake=0 不自稳（倾角保持为零）",
		(st0["tilt"] as Vector2).length() < 0.0001)


## V-64 ｜ 手感层静态断言用的轻量探针：只喂 `def` / `_flight` / `_speed`，
## 不进场景树、不跑物理，纯粹把档位字典递给 `VehicleFlight` 的纯函数。
func _check_horizontal_yaw() -> void:
	var p := FeelProbe.new()
	p.def = VehicleDefs.get_def("vehicle_heli_transport")
	var mx := float(p.def.get("speed", 14.0))
	var traces: Array[Dictionary] = []
	for hz in [30, 60, 120]:
		var dt: float = 1.0 / float(hz)
		var vel := Vector2(0.0, -mx)
		var tilt := Vector2(0.0, -1.0)
		var drift := 0.0
		var stop := -1.0
		var backwards := false
		for i in 8 * hz:
			var step := VehicleFlightX.cyclic_step(p, vel, tilt, Vector2.ZERO, mx, dt)
			vel = step["vel"]
			tilt = step["tilt"]
			drift += vel.length() * dt
			backwards = backwards or vel.y > 0.001
			if stop < 0.0 and vel.length() < 0.1:
				stop = (i + 1) * dt
		_check("悬停 %dHz满速松杆保留滑行并可控停住" % hz,
			stop > 0.5 and stop <= 3.2 and drift > 8.0 and drift < 13.0)
		_check("悬停 %dHz最终收口无反弹且机身回正" % hz,
			not backwards and vel == Vector2.ZERO and tilt == Vector2.ZERO)
		traces.append({"stop": stop, "drift": drift})
		print("    · heli_hover hz=%d stop_0.1=%.3fs drift=%.3fm" % [hz, stop, drift])
	_check("悬停 30/120Hz停时和滑行距离接近", absf(traces[0]["stop"] - traces[2]["stop"]) <= 0.15
		and absf(traces[0]["drift"] - traces[2]["drift"]) < 0.8)
	var vel := Vector2(0.0, -mx)
	var tilt := Vector2(0.0, -1.0)
	var reverse_time := -1.0
	var reverse_drift := 0.0
	for i in 240:
		var step := VehicleFlightX.cyclic_step(p, vel, tilt, Vector2(0.0, 1.0), mx, 1.0 / 60.0)
		vel = step["vel"]
		tilt = step["tilt"]
		if reverse_time < 0.0:
			reverse_drift += maxf(-vel.y, 0.0) / 60.0
			if vel.y >= 0.0:
				reverse_time = (i + 1) / 60.0
	_check("反打 先制动保留惯性后反向建立", reverse_time >= 1.1 and reverse_time <= 1.6
		and reverse_drift > 5.0 and vel.y > 5.0)
	print("    · heli_reverse zero=%.3fs forward_drift=%.3fm" % [reverse_time, reverse_drift])
	# 有明显倾角时即使速度很小也不硬钉住；主动输入也不被悬停收口吞掉。
	var active := VehicleFlightX.cyclic_step(p, Vector2.ZERO, Vector2.ZERO, Vector2(0.02, 0.0), mx, 1.0 / 60.0)
	var inertia := VehicleFlightX.cyclic_step(p, Vector2(0.01, 0.0), Vector2(0.5, 0.0), Vector2.ZERO, mx, 1.0 / 60.0)
	_check("悬停收口 不吞主动微输入或明显惯性", (active["vel"] as Vector2).x > 0.0
		and (inertia["vel"] as Vector2).x > 0.01)
	for initial in [Vector2(5.0, 0.0), Vector2(3.0, 4.0), Vector2(0.03, -0.04)]:
		vel = initial
		tilt = initial.normalized() if initial.length() > 0.1 else Vector2(0.01, 0.0)
		var peak := vel.length()
		for _i in 480:
			var step := VehicleFlightX.cyclic_step(p, vel, tilt, Vector2.ZERO, mx, 1.0 / 60.0)
			vel = step["vel"]
			tilt = step["tilt"]
			peak = maxf(peak, vel.length())
		_check("悬停 横向/对角/近零状态收敛 %s" % str(initial),
			vel == Vector2.ZERO and tilt == Vector2.ZERO and peak < initial.length() + 1.0)
		print("    · heli_hover initial=%s peak=%.3f final=%.3f" % [str(initial), peak, vel.length()])
	var v := _make("vehicle_heli_transport", Vector3(70.0, 30.0, 70.0))
	v.set_physics_process(false)
	var aim_vel := Vector2(0.0, -8.0)
	var dirs := [Vector3(20.0, 0.0, 0.0), Vector3(-20.0, 10.0, 3.0),
		Vector3(0.0, 0.0, -20.0), Vector3(0.1, 100.0, 0.1)]
	var fed_yaws: Array[float] = []
	var fed_headings: Array[float] = []
	var aligned := true
	var yaws_stable := true
	var rotations_stable := true
	for offset in dirs:
		var aim_point := v.global_position + (offset as Vector3)
		v._heading = -0.6
		v.rotation.y = -0.6
		v._flight["yaw_rate"] = deg_to_rad(150.0)
		v._flight["vario"] = 0.0
		v._flight["spool"] = 4.0
		v._flight["tilt"] = Vector2.ZERO
		v._flight["vel_h"] = aim_vel
		v._flight["phase"] = CRUISE_PHASE
		# 真实驾驶员会提供 get_aim_point()；TestDriver 注入 4 个不同准星，
		# 再调用一帧权威 drive，证明生产控制链不会被鼠标准星带走。
		var driver := TestDriver.new()
		add_child(driver)
		driver.point = aim_point
		v._seats[0] = driver
		v.global_position = Vector3(70.0, 30.0, 70.0)
		v._speed = aim_vel.length()
		v.velocity = Vector3(aim_vel.x, 0.0, aim_vel.y)
		# 只调用本帧的朝向结算，避免 drive() 依赖完整飞行场景 / 地面射线。
		# 前面的真实物理前飞阶段会覆盖整条 drive() 接线。
		VehicleFlightX._steer_heading(v,
			Vector2(v.velocity.x, v.velocity.z), true)
		var fwd := Vector2(sin(v.heading()), cos(v.heading()))
		aligned = aligned and fwd.dot(aim_vel.normalized()) > 0.9999
		fed_yaws.append(v.heading())
		fed_headings.append(v.rotation.y)
		yaws_stable = yaws_stable and absf(wrapf(v.heading() - PI, -PI, PI)) < 0.0001
		rotations_stable = rotations_stable and absf(wrapf(v.rotation.y - PI, -PI, PI)) < 0.0001
		driver.queue_free()
		v._seats[0] = null
	_check("BUG.37 鼠标准星移动四次，机头始终等于速度方向", aligned
		and fed_yaws.size() == dirs.size()
		and fed_headings.size() == dirs.size()
		and yaws_stable and rotations_stable
		and float(v._flight["yaw_rate"]) == 0.0)
	_check("BUG.37 目标角只读 vel_h（-Z 速度对应 yaw=PI）",
		absf(wrapf(VehicleFlightX._yaw_target(aim_vel) - PI, -PI, PI)) < 0.0001)
	_check("BUG.37 目标角 +X 速度为 +PI/2",
		absf(VehicleFlightX._yaw_target(Vector2(6.0, 0.0)) - PI * 0.5) < 0.0001)
	_check("BUG.37 目标角 -Z 速度为 PI",
		absf(wrapf(VehicleFlightX._yaw_target(Vector2(0.0, -8.0)) - PI, -PI, PI)) < 0.0001)
	_check("BUG.37 静止没有方向目标", is_nan(VehicleFlightX._yaw_target(Vector2.ZERO)))
	v._heading = 0.4
	v.rotation.y = 0.4
	VehicleFlightX._steer_heading(v, Vector2.ZERO, true)
	_check("BUG.37 低速悬停保留最后航向", absf(v.heading() - 0.4) < 0.0001
		and absf(v.rotation.y - 0.4) < 0.0001)
	VehicleFlightX._steer_heading(v, Vector2(6.0, 0.0), false)
	_check("BUG.37 接地不按残余速度转机头", absf(v.heading() - 0.4) < 0.0001
		and absf(v.rotation.y - 0.4) < 0.0001
		and float(v._flight["yaw_rate"]) == 0.0)
	v.queue_free()


class FeelProbe:
	extends RefCounted
	var def: Dictionary = {}
	var _flight: Dictionary = {}
	var _speed := 0.0
