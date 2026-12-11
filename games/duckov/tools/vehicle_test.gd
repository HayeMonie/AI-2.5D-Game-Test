extends Node3D
## 载具系统自检：在一块平地上把六档车各开一遍，测加速 / 刹车 / 倒车 / 转向 / 滑行，
## 再单独测座位、后备箱、车载挂点、损毁和油尽熄火。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_test.tscn
##
## 它不依赖 Player（用 tools/test_driver.gd 的替身驾驶员），所以角色脚本在改动中
## 也不会挡住载具的回归测试。

const SETTLE_FRAMES := 40
const MAX_FRAMES := 600

var _ids: Array[String] = []
var _vi := 0
var _phase := 0
var _frames := 0
var _v: Vehicle = null
var _driver: TestDriver = null
var _start := Vector3.ZERO
var _accel_frames := -1
var _accel_dist := 0.0
var _brake_dist := 0.0
var _brake_frames := -1
var _rev_speed := 0.0
var _turn_delta := 0.0
var _turn_h0 := 0.0
var _coast_frames := -1
## 断言条数（汇总行用）。每条断言只在发生时打印一次，结尾不重放。
var _n := 0
var _bad := 0
## 带 await 的阶段要自己挡重入：_physics_process 每帧都会再调一次当前阶段的函数，
## 不加这道闸就会每帧新起一个协程，同一条断言被打上一百遍。
var _busy := false


func _ready() -> void:
	_ids = VehicleDefs.ORDER.duplicate() as Array[String]
	_build_ground()
	if OS.get_cmdline_user_args().has("--sedan-drive-only"):
		_ids.clear()
		_phase = 11
	print("[vehicle] 六档驾驶自检（平地、替身驾驶员） start ids=%d" % _ids.size())


func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800.0, 2.0, 800.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _physics_process(_delta: float) -> void:
	if _vi < _ids.size():
		_run_drive()
		return
	if _phase == 0:
		_test_seats()
	elif _phase == 1:
		_test_trunk()
	elif _phase == 2:
		_test_hardpoint()
	elif _phase == 3:
		_test_destroy()
	elif _phase == 4:
		_test_out_of_fuel()
	elif _phase == 5:
		_test_split()
	elif _phase == 6:
		_test_swap()
	elif _phase == 7:
		_test_escape()
	elif _phase == 8:
		_test_arc()
	elif _phase == 9:
		_test_defs_baseline()
	elif _phase == 11:
		_test_sedan_drive_regression()
	else:
		_finish()


# ---------------------------------------------------------------- 驾驶

func _run_drive() -> void:
	var id := _ids[_vi]
	if _v == null:
		_spawn(id, Vector3(float(_vi) * 30.0, 0.4, 0.0))
		return
	_frames += 1
	if _frames < SETTLE_FRAMES:
		return
	match _phase:
		0: _p_accel(id)
		1: _p_brake(id)
		2: _p_reverse(id)
		3: _p_turn(id)
		4: _p_coast(id)
		5: _p_exit(id)


func _spawn(id: String, pos: Vector3) -> void:
	_v = (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	_v.def_id = id
	add_child(_v)
	_v.global_position = pos
	_driver = TestDriver.new()
	add_child(_driver)
	_frames = 0
	_phase = 0
	_accel_frames = -1
	_brake_frames = -1
	_coast_frames = -1
	_accel_dist = 0.0
	_brake_dist = 0.0


func _p_accel(id: String) -> void:
	if _frames == SETTLE_FRAMES:
		_v.enter(_driver, 0)
		_start = _v.global_position
	_driver.input = Vector2(0.0, 1.0)
	var mx := _v.max_speed()
	if _v.speed() >= mx * 0.95 and _accel_frames < 0:
		_accel_frames = _frames - SETTLE_FRAMES
		_accel_dist = _v.global_position.distance_to(_start)
	if _accel_frames >= 0 and _frames >= SETTLE_FRAMES + _accel_frames + 20:
		_report_drive(id, "加速到 95% 上限", _accel_frames >= 0,
			"%.2fs  %.1f m  v=%.2f m/s (上限 %.2f)" % [
				float(_accel_frames) / 60.0, _accel_dist, _v.speed(), mx])
		_phase = 1
		_frames = SETTLE_FRAMES
		_start = _v.global_position


func _p_brake(id: String) -> void:
	_driver.input = Vector2(0.0, -1.0)
	# 每帧速度变化远大于 0.05，用"穿过 0"来判定刹停，别卡在采样窗口上
	if _v.speed() <= 0.0 and _brake_frames < 0:
		_brake_frames = _frames - SETTLE_FRAMES
		_brake_dist = _v.global_position.distance_to(_start)
	if _brake_frames >= 0 and _frames >= SETTLE_FRAMES + _brake_frames + 10:
		_report_drive(id, "刹停", _brake_frames >= 0,
			"%.2fs  %.2f m" % [float(_brake_frames) / 60.0, _brake_dist])
		_phase = 2
		_frames = SETTLE_FRAMES


func _p_reverse(id: String) -> void:
	_driver.input = Vector2(0.0, -1.0)
	if _frames >= SETTLE_FRAMES + 120:
		_rev_speed = _v.speed()
		var want := -_v.max_speed() * float(_v.def.get("reverse_mul", 0.35))
		_report_drive(id, "倒车挡", _rev_speed <= want * 0.8 and _rev_speed < -0.2,
			"v=%.2f m/s (上限 %.2f)" % [_rev_speed, want])
		_phase = 3
		_frames = SETTLE_FRAMES


# 转向要在一个稳定的前进速度上量，所以先 1 秒纯油门把车提起来，再打方向 1 秒
func _p_turn(id: String) -> void:
	if _frames < SETTLE_FRAMES + 60:
		_driver.input = Vector2(0.0, 1.0)
		return
	if _frames == SETTLE_FRAMES + 60:
		_turn_h0 = _v.heading()
	_driver.input = Vector2(1.0, 1.0)
	if _frames >= SETTLE_FRAMES + 120:
		# 往右打方向 = heading 减小（见 vehicle.gd 转向符号注释），所以取 h0 - h1
		_turn_delta = rad_to_deg(_turn_h0 - _v.heading())
		# 期望：1 秒转 (180/turn_rate) 度，再乘车速折扣
		var ratio := clampf(absf(_v.speed()) / _v.max_speed(), 0.0, 1.0)
		var mul := lerpf(1.0, float(_v.def.get("turn_mul", 0.8)), ratio)
		var want := 180.0 / float(_v.def.get("turn_rate", 1.0)) * mul
		# 仅获批限幅车型使用新的稳态目标；其他车型仍沿用原理论值/容差。
		var cap := float(_v.def.get("steer_max_yaw_deg", 0.0))
		if cap > 0.0:
			want = minf(want, cap)
		_report_drive(id, "转向（右打 1 秒）", _turn_delta > want * 0.6 and _turn_delta < want * 1.4,
			"%.1f° (期望 ≈%.1f°)" % [_turn_delta, want])
		_phase = 4
		_frames = SETTLE_FRAMES


func _p_coast(id: String) -> void:
	_driver.input = Vector2.ZERO
	if absf(_v.speed()) < 0.08 and _coast_frames < 0:
		_coast_frames = _frames - SETTLE_FRAMES
	if _coast_frames >= 0 or _frames > SETTLE_FRAMES + 600:
		_report_drive(id, "松油门滑行到停", _coast_frames >= 0,
			"%.2fs" % (float(_coast_frames) / 60.0))
		_phase = 5


func _p_exit(id: String) -> void:
	# 下车前人在座位锚点上，下车后应该被挪到车门旁边（横向挪开 1.3 m）
	var seat_pos := _driver.global_position
	_v.exit(_driver)
	var moved := _driver.global_position.distance_to(seat_pos)
	var after := _driver.global_position.distance_to(_v.global_position)
	var fuel_used := float(_v.def.get("fuel_max", 1.0)) - _v.fuel
	var hp_used := float(_v.def.get("hp_max", 1.0)) - _v.hp
	_report_drive(id, "下车挪到车门旁", moved > 1.0 and not _driver.is_riding(),
		"横移 %.2f m，离车心 %.2f m" % [moved, after])
	_report_drive(id, "油料按里程消耗", fuel_used > 0.0, "-%.2f 油 / -%.2f 耐久" % [fuel_used, hp_used])
	_vi += 1
	_phase = 0
	_frames = 0
	if _v != null:
		_v.queue_free()
		_v = null
	if _driver != null:
		_driver.queue_free()
		_driver = null


func _report_drive(id: String, what: String, ok: bool, detail: String) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-6s %-16s %s  %s" % [
		VehicleDefs.def_name(id), what, "OK " if ok else "BAD", detail])


# ---------------------------------------------------------------- 座位

func _test_seats() -> void:
	var v := _make("vehicle_sedan", Vector3(0.0, 0.4, 40.0))
	var d0 := _new_driver()
	var d1 := _new_driver()
	var d2 := _new_driver()
	var d3 := _new_driver()
	_check("座位 自动寻位（司机位优先）", v.enter(d0, -1) == 0 and v.enter(d1, -1) == 1)
	_check("座位 满员拒绝", v.enter(d2, -1) == 2 and v.enter(d3, -1) < 0)
	_check("座位 占到已占座位被拒", v.enter(d0, 1) < 0)
	_check("座位 换到已占座位被拒且不被丢下车", not v.swap_seat(d0, 1) and v.seat_of(d0) == 0)
	v.exit(d1)
	_check("座位 换到空座成功", v.swap_seat(d0, 1) and v.seat_of(d0) == 1)
	_check("座位 司机位空出后车不动", v.rider_at(0) == null)
	# V-03 席位声明化：六档席位表齐全且可查询
	var seats_expect := {
		"vehicle_moto": 1, "vehicle_sedan": 3, "vehicle_van": 4,
		"vehicle_pickup": 2, "vehicle_buggy": 2, "vehicle_apc": 6,
	}
	var count_ok := true
	var role_ok := true
	var driver_ok := true
	var gunner_ok := true
	var engineer_ok := true
	for tid in VehicleDefs.ORDER:
		var id := String(tid)
		if VehicleDefs.seat_count(id) != int(seats_expect.get(id, 0)):
			count_ok = false
		for i in VehicleDefs.seat_count(id):
			if VehicleDefs.seat_role(id, i) == "":
				role_ok = false
			if i == 0 and VehicleDefs.seat_role(id, i) != VehicleDefs.ROLE_DRIVER:
				driver_ok = false
		var want_gunner := id in ["vehicle_pickup", "vehicle_buggy", "vehicle_apc"]
		if VehicleDefs.has_role(id, VehicleDefs.ROLE_GUNNER) != want_gunner:
			gunner_ok = false
		if VehicleDefs.has_role(id, VehicleDefs.ROLE_ENGINEER) != (id == "vehicle_apc"):
			engineer_ok = false
	_check("席位 六档座位数与改造前一致", count_ok)
	_check("席位 每个座都声明了角色", role_ok)
	_check("席位 0 号席必为司机", driver_ok)
	_check("席位 gunner 只在皮卡/越野/装甲", gunner_ok)
	_check("席位 engineer 只在装甲运兵车", engineer_ok)
	_check("席位 实例侧可查角色与权限", v.seat_role(0) == VehicleDefs.ROLE_DRIVER
		and v.seat_can(0, VehicleDefs.CAP_DRIVE)
		and not v.seat_can(0, VehicleDefs.CAP_HARDPOINT))
	# V-21：挂点权限按角色查，不再是硬编码 seat == 1
	_check("权限 挂点归 gunner 席", VehicleDefs.seat_can("vehicle_pickup", 1,
		VehicleDefs.CAP_HARDPOINT) and not VehicleDefs.seat_can("vehicle_pickup", 0,
		VehicleDefs.CAP_HARDPOINT) and not VehicleDefs.seat_can("vehicle_sedan", 1,
		VehicleDefs.CAP_HARDPOINT))
	_check("权限 driver 可开车但不能操挂点", VehicleDefs.seat_can("vehicle_apc", 0,
		VehicleDefs.CAP_DRIVE) and not VehicleDefs.seat_can("vehicle_apc", 0,
		VehicleDefs.CAP_HARDPOINT))
	_check("权限 engineer 席可车内维修", VehicleDefs.seat_can("vehicle_apc", 2,
		VehicleDefs.CAP_REPAIR_INSIDE) and not VehicleDefs.seat_can("vehicle_pickup", 1,
		VehicleDefs.CAP_REPAIR_INSIDE))
	# V-04：座位契约 —— 替身仍可上车，契约不全的必须被挡在门外
	var bare := Node.new()
	_check("契约 替身驾驶员满足座位契约", Vehicle.fulfills_seat_contract(d0))
	_check("契约 缺方法的乘员被拒绝上车", not Vehicle.fulfills_seat_contract(bare)
		and v.enter(bare, -1) < 0)
	bare.free()
	# V-04 可选契约：get_role / can_fire（司机禁火规则保留）
	var seat0 := v.enter(d3, 0)
	_check("契约 可选 get_role / can_fire 生效", seat0 == 0
		and v.role_of(d3) == VehicleDefs.ROLE_DRIVER
		and v.role_of(d0) == VehicleDefs.ROLE_PASSENGER
		and not v.can_fire(d3) and v.can_fire(d0))
	v.queue_free()
	_phase = 1


# ---------------------------------------------------------------- 后备箱

func _test_trunk() -> void:
	var v := _make("vehicle_van", Vector3(20.0, 0.4, 40.0))
	_check("后备箱 面包车 16 格", v.trunk_slots() == 16 and v.has_trunk())
	var inv := Inventory.new(6, 3)
	VehicleItems.add_to(inv, VehicleItems.jerrycan(), 2)
	var s := inv.get_stack(0)
	var moved := VehicleItems.add_to(v.trunk(), s.data, s.count)
	_check("后备箱 存入油桶", moved == 0 and v.trunk().used_count() == 1)
	var back := v.trunk().get_stack(0)
	var left := VehicleItems.add_to(inv, back.data, back.count)
	_check("后备箱 取回背包", left == 0)
	var moto := _make("vehicle_moto", Vector3(30.0, 0.4, 40.0))
	_check("后备箱 摩托没有后备箱", moto.trunk_slots() == 0 and not moto.has_trunk())
	v.queue_free()
	moto.queue_free()
	_phase = 2


# ---------------------------------------------------------------- 车载挂点

func _test_hardpoint() -> void:
	var v := _make("vehicle_pickup", Vector3(40.0, 0.4, 40.0))
	var driver := _new_driver()
	var gunner := _new_driver()
	v.enter(driver, 0)
	v.enter(gunner, 1)
	_check("挂点 皮卡有挂点且满弹", v.has_hardpoint() and v.hardpoint_ammo() == 100)
	_check("挂点 司机不能操", not v.can_operate_hardpoint(driver))
	_check("挂点 副驾可操", v.can_operate_hardpoint(gunner))
	var before := v.hardpoint_ammo()
	# V-46：开火这一下之前清空噪声总线 —— 本函数是同步的，期间不会有别的发声体插进来
	NoiseBus.clear()
	var fired := v.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0))
	_check("挂点 开火扣车体弹仓", fired and v.hardpoint_ammo() == before - 1)
	_check_fire_noise(v)
	var cur := v.hardpoint_ammo()
	var room := v.hardpoint_mag_size() - cur
	var got := v.reload_hardpoint(VehicleDefs.AMMO_BOX_ROUNDS)
	# 弹仓是车的资源：补给量按"还能装多少"夹，不会溢出
	_check("挂点 弹药箱补给（不溢出）",
		got == mini(room, VehicleDefs.AMMO_BOX_ROUNDS) and v.hardpoint_ammo() == cur + got)
	var sedan := _make("vehicle_sedan", Vector3(50.0, 0.4, 40.0))
	_check("挂点 轿车没有挂点", not sedan.has_hardpoint())
	v.queue_free()
	sedan.queue_free()
	_phase = 3


## V-46 ｜ 挂点开火的噪声 = gun_noise(武器类别) 的排放表 × HARDPOINT_NOISE_MUL（1.5），
## 三通道强度和半径一起放大；source 是这台车的实例 id。
func _check_fire_noise(v: Vehicle) -> void:
	var beh := RustDefs.gun_noise(v._build.data.weapon_type) if v._build != null else ""
	var base := RustDefs.noise_of(beh)
	var mul := Vehicle.HARDPOINT_NOISE_MUL
	var src := str(v.get_instance_id())
	var poi: Dictionary = {}
	for p in NoiseBus.collect(v.global_position, Vector3.ONE):
		if str((p as Dictionary).get("source", "")) == src:
			poi = p as Dictionary
	var ok := beh != "" and not base.is_empty() and not poi.is_empty() \
		and NoiseBus.last_behavior() == beh and absf(mul - 1.5) < 0.0001
	var detail := "无事件"
	if ok:
		for ch in ["shake", "heat", "radio", "radius"]:
			if absf(float(poi.get(ch, -1.0)) - float(base.get(ch, 0.0)) * mul) > 0.001:
				ok = false
		detail = "%s shake %.1f heat %.1f radio %.1f r %.0f m" % [beh,
			float(poi.get("shake", 0.0)), float(poi.get("heat", 0.0)),
			float(poi.get("radio", 0.0)), float(poi.get("radius", 0.0))]
	_check("噪声 开火 gun_noise 强度与半径 ×1.5", ok)
	print("    · " + detail)


# ---------------------------------------------------------------- 损毁

func _test_destroy() -> void:
	var v := _make("vehicle_moto", Vector3(60.0, 0.4, 40.0))
	var d := _new_driver()
	v.enter(d, 0)
	NoiseBus.clear()
	v.apply_damage(500.0)
	_check("损毁 耐久归零后爆炸并弹出车上的人",
		v.destroyed and not d.is_riding() and v.rider_count() == 0)
	# V-46：损毁 = 一声 explosion（原表强度，不放大）+ vehicle 组 → wreck 组
	var boom := NoiseBus.best(v.global_position, Vector3.ONE)
	var eb := RustDefs.noise_of("explosion")
	_check("噪声 损毁发 explosion 且转 wreck 组",
		NoiseBus.last_behavior() == "explosion"
		and str(boom.get("source", "")) == str(v.get_instance_id())
		and absf(float(boom.get("radius", 0.0)) - float(eb.get("radius", -1.0))) < 0.001
		and v.is_in_group("wreck") and not v.is_in_group("vehicle"))
	_check("损毁 之后不能再上车", v.enter(d, 0) < 0)
	v.queue_free()
	_phase = 4


# ---------------------------------------------------------------- 油尽

func _test_out_of_fuel() -> void:
	# ⚠ 有 await 的步骤必须加锁：否则会被 `_physics_process` 每帧重入，
	# 同一条断言打 120 遍（W-C 报的重复输出）
	if _busy:
		return
	_busy = true
	var v := _make("vehicle_buggy", Vector3(70.0, 0.4, 40.0))
	var d := _new_driver()
	v.enter(d, 0)
	v.fuel = 0.0
	d.input = Vector2(0.0, 1.0)
	for i in 120:
		await get_tree().physics_frame
	_check("油尽 油门无效，车不动", absf(v.speed()) < 0.2)
	v.queue_free()
	_busy = false
	_phase = 5


# ---------------------------------------------------------------- 分层接缝（V-05）

## V-05 把 vehicle.gd 拆成了四个静态模块，这里是那条接缝的回归。
## 顺带守 V-46 的行驶 / 怠速两种噪声语义（开火 / 爆炸在挂点、损毁两段里）。
func _test_split() -> void:
	if _busy:
		return
	_busy = true
	var v := _make("vehicle_pickup", Vector3(80.0, 0.4, 40.0))
	# 部件初值来自载具自己的表，parts 与 parts_max 必须相等且与表一致
	var pv := true
	for k in VehicleParts.part_names():
		var want := VehicleParts.part_hp(v.def_id, k)
		if absf(float(v.parts.get(k, -1.0)) - want) > 0.001 \
				or absf(float(v.parts_max.get(k, -1.0)) - want) > 0.001:
			pv = false
	_check("分层 部件初值与 VehicleParts 一致", pv)
	# 弹仓夹在上限：先打掉一发，再塞一个远超弹仓的量，只能装回"缺的那些"
	var mag := v.hardpoint_mag_size()
	var shot := v.try_fire_hardpoint(Vector3.FORWARD)
	var after_shot := v.hardpoint_ammo()
	var refilled := v.reload_hardpoint(99999)
	_check("分层 弹仓夹在上限", v.has_hardpoint() and shot and after_shot == mag - 1
		and refilled == mag - after_shot and v.hardpoint_ammo() == v.hardpoint_mag_size())
	var d := _new_driver()
	v.enter(d, 0)
	# 油耗只按里程：静置不烧油，跑起来才烧
	d.input = Vector2.ZERO
	var idle_fuel := v.fuel
	NoiseBus.clear()
	for i in 60:
		await get_tree().physics_frame
	_check("分层 静置不烧油", absf(v.fuel - idle_fuel) < 0.001)
	_check("噪声 有人怠速发 vehicle_idle", _noise_from(v, "vehicle_idle"))
	d.input = Vector2(0.0, 1.0)
	NoiseBus.clear()
	for i in 120:
		await get_tree().physics_frame
	_check("分层 跑起来按里程烧油", v.fuel < idle_fuel - 0.001)
	_check("噪声 行驶发 vehicle_move", _noise_from(v, "vehicle_move"))
	_check("分层 heading 与 rotation.y 同步", absf(v.heading() - v.rotation.y) < 1e-6)
	# 损毁：转 wreck 组、退出 vehicle 组、把人弹下车
	v.apply_damage(9999.0)
	_check("分层 损毁转 wreck 组并弹出乘员", v.destroyed
		and v.is_in_group("wreck") and not v.is_in_group("vehicle")
		and v.rider_count() == 0 and not d.is_riding())
	# 车门点：下车后人落在车体侧面，座位确实空出来
	var v2 := _make("vehicle_pickup", Vector3(85.0, 0.4, 40.0))
	var d2 := _new_driver()
	v2.enter(d2, 0)
	v2.exit(d2)
	var lateral := Vector2(d2.global_position.x - v2.global_position.x,
		d2.global_position.z - v2.global_position.z).length()
	_check("分层 车门点在车侧且座位空出",
		lateral > 1.0 and v2.rider_at(0) == null and not d2.is_riding())
	v.queue_free()
	v2.queue_free()
	_busy = false
	_phase = 6


# ---------------------------------------------------------------- F3 换席（V-24）

func _test_swap() -> void:
	if _busy:
		return
	_busy = true
	# 裸 VehicleManager：只借它的换席判定，不进场景树（省得 _process 也跑起来）
	var mgr := VehicleManager.new()
	var v := _make("vehicle_pickup", Vector3(90.0, 0.4, 40.0))
	var d := _new_driver()
	v.enter(d, 0)
	# 停车（0 速）→ 司机换到炮手席
	mgr._try_swap_seat(d, v)
	_check("换席 停车时司机→炮手", v.seat_of(d) == 1
		and v.seat_role(v.seat_of(d)) == VehicleDefs.ROLE_GUNNER)
	# 换回司机位：油门只有司机席的输入会被读，坐在炮手席上车不会动
	mgr._try_swap_seat(d, v)
	_check("换席 炮手→司机（无空炮手席时往后找）", v.seat_of(d) == 0)
	# 开起来 → 速度门拒绝，座位不动
	d.input = Vector2(0.0, 1.0)
	for i in 90:
		await get_tree().physics_frame
	var held := v.seat_of(d)
	mgr._try_swap_seat(d, v)
	_check("换席 行驶中被拒且座位不动",
		v.speed() >= VehicleManager.SEAT_SWAP_SPEED and v.seat_of(d) == held)
	# V-25：车瘫了就允许在移动中换座
	v.damage_part("engine", 9999.0)
	mgr._try_swap_seat(d, v)
	_check("换席 immobile 放宽速度门", v.is_immobile()
		and v.seat_of(d) != held)


	# 摩托只有一个座：换座是无操作，人还在车上
	var moto := _make("vehicle_moto", Vector3(100.0, 0.4, 40.0))
	var md := _new_driver()
	moto.enter(md, 0)
	mgr._try_swap_seat(md, moto)
	_check("换席 摩托单座无操作且不甩人",
		moto.seat_of(md) == 0 and md.is_riding() and moto.rider_count() == 1)
	mgr.free()
	v.queue_free()
	moto.queue_free()
	_busy = false
	_phase = 7


# ---------------------------------------------------------------- 换座逃生（V-25）

func _test_escape() -> void:
	if _busy:
		return
	_busy = true
	var fresh := _make("vehicle_pickup", Vector3(95.0, 0.4, 40.0))
	_check("逃生 健康车不算瘫", not fresh.is_immobile())
	# 瘫 = 引擎废 或 轮子废（现在只有 tire 一条；V-11 拆四轮后这里要跟着改）
	var crip_e := _make("vehicle_pickup", Vector3(100.0, 0.4, 40.0))
	var crip_t := _make("vehicle_pickup", Vector3(105.0, 0.4, 40.0))
	crip_e.damage_part("engine", 9999.0)
	crip_t.damage_part("tire", 9999.0)
	_check("逃生 引擎废或轮子废都算瘫",
		crip_e.is_immobile() and crip_t.is_immobile())
	# 满员瘫车：每个人都能下车 —— 开不动也修不起的车不该把人困死在里面
	var full := _make("vehicle_apc", Vector3(110.0, 0.4, 40.0))
	var crew: Array = []
	for i in full.seat_count():
		var m := _new_driver()
		full.enter(m, i)
		crew.append(m)
	full.damage_part("engine", 9999.0)
	_check("逃生 满员瘫车全员可下车", full.rider_count() == full.seat_count()
		and full.is_immobile() and _all_can_exit(full, crew))
	fresh.queue_free()
	crip_e.queue_free()
	crip_t.queue_free()
	full.queue_free()
	_busy = false
	_phase = 8


# ---------------------------------------------------------------- 武器站射界（V-27）

## 只测钳制数学：`hardpoint_clamp_dir()` 是纯几何，不依赖挂点建没建出来
## （实弹开火 / 弹仓 / 噪声见挂点段与分层段）。
func _test_arc() -> void:
	if _busy:
		return
	_busy = true
	_check("射界 按档位查表（皮卡 70 / 越野 0 / 装甲 180）",
		absf(VehicleDefs.hardpoint_arc_deg("vehicle_pickup") - 70.0) < 0.001
		and absf(VehicleDefs.hardpoint_arc_deg("vehicle_buggy")) < 0.001
		and absf(VehicleDefs.hardpoint_arc_deg("vehicle_apc") - 180.0) < 0.001)
	# 落地的车 heading = 0，车头朝 +Z
	var pk := _make("vehicle_pickup", Vector3(120.0, 0.4, 40.0))
	var inside := _angle_of(pk.hardpoint_clamp_dir(_dir_at(30.0)))
	var edge := _angle_of(pk.hardpoint_clamp_dir(_dir_at(70.0)))
	var over := _angle_of(pk.hardpoint_clamp_dir(_dir_at(120.0)))
	_check("射界 皮卡 界内不钳、界外压到边界",
		absf(inside - 30.0) < 0.5 and absf(edge - 70.0) < 0.5
		and absf(over - 70.0) < 0.5)
	var ap := _make("vehicle_apc", Vector3(125.0, 0.4, 40.0))
	_check("射界 装甲全回转不被钳",
		absf(_angle_of(ap.hardpoint_clamp_dir(_dir_at(170.0))) - 170.0) < 0.5)
	var bg := _make("vehicle_buggy", Vector3(130.0, 0.4, 40.0))
	_check("射界 越野固定朝车身（任何方向都压回车头）",
		absf(_angle_of(bg.hardpoint_clamp_dir(_dir_at(90.0)))) < 0.5)
	pk.queue_free()
	ap.queue_free()
	bg.queue_free()
	_busy = false
	_phase = 9


# ---------------------------------------------------------------- 六档基线（V-49）

## V-49 ｜ 六档健康车数值 = 迁移版基线（Gate V 的回归底线）。
## 基线就是实测硬约束卡上那张六档表，`vehicle_defs.gd` 的 `DEFS` 是唯一真相源：
## 逐档逐键比对 speed / accel / brake / turn_rate / fuel / hp / seats / trunk。
## 两个改名键：`fuel` / `hp` 在表里叫 `fuel_max` / `hp_max`；`seats` 在 V-03 之后
## 从标量换成了 role 表，座位数取席位表长度（`VehicleDefs.seat_count()`）。
const BASELINE_KEYS: Array[String] = ["speed", "accel", "brake", "turn_rate",
	"fuel", "hp", "seats", "trunk"]
const BASELINE := {
	"vehicle_moto": {"speed": 11.25, "accel": 7.81, "brake": 12.61, "turn_rate": 0.50,
		"fuel": 100.0, "hp": 120.0, "seats": 1, "trunk": 0},
	"vehicle_sedan": {"speed": 9.00, "accel": 5.41, "brake": 9.61, "turn_rate": 0.90,
		"fuel": 140.0, "hp": 250.0, "seats": 3, "trunk": 8},
	"vehicle_van": {"speed": 8.10, "accel": 4.20, "brake": 7.81, "turn_rate": 1.40,
		"fuel": 180.0, "hp": 320.0, "seats": 4, "trunk": 16},
	"vehicle_pickup": {"speed": 8.55, "accel": 5.11, "brake": 9.01, "turn_rate": 1.00,
		"fuel": 160.0, "hp": 400.0, "seats": 2, "trunk": 12},
	"vehicle_buggy": {"speed": 9.90, "accel": 9.01, "brake": 13.81, "turn_rate": 0.45,
		"fuel": 110.0, "hp": 160.0, "seats": 2, "trunk": 4},
	"vehicle_apc": {"speed": 6.75, "accel": 3.30, "brake": 6.61, "turn_rate": 1.80,
		"fuel": 220.0, "hp": 900.0, "seats": 6, "trunk": 10},
}


func _test_defs_baseline() -> void:
	if _busy:
		return
	_busy = true
	var rows: Array[String] = []
	var n := 0
	for tid in VehicleDefs.ORDER:
		var id := String(tid)
		var want := BASELINE.get(id, {}) as Dictionary
		if want.is_empty():
			rows.append("%s  基线缺这一档" % VehicleDefs.def_name(id))
			continue
		for k in BASELINE_KEYS:
			var w: Variant = want.get(k, null)
			var got: Variant = _baseline_value(id, k)
			n += 1
			if not _baseline_eq(k, w, got):
				rows.append("%s / %s  期望 %s  实际 %s" % [
					VehicleDefs.def_name(id), k, str(w), str(got)])
	_check("基线 六档 8 键与迁移版 0 偏差（比对 %d 项）" % n, rows.is_empty())
	for r in rows:
		print("    ! " + r)
	# 生效值：车建出来之后读到的那份 —— 健康车不该带任何额外乘区
	var live: Array[String] = []
	for tid2 in VehicleDefs.ORDER:
		var id2 := String(tid2)
		var want2 := BASELINE.get(id2, {}) as Dictionary
		var v := _make(id2, Vector3(0.0, 0.4, 200.0))
		if not is_equal_approx(v.max_speed(), float(want2.get("speed", -1.0))):
			live.append("%s / max_speed  期望 %.2f  实际 %.2f" % [
				VehicleDefs.def_name(id2), float(want2.get("speed", 0.0)), v.max_speed()])
		if not is_equal_approx(v.accel_rate(), float(want2.get("accel", -1.0))):
			live.append("%s / accel  期望 %.2f  实际 %.2f" % [
				VehicleDefs.def_name(id2), float(want2.get("accel", 0.0)), v.accel_rate()])
		if v.seat_count() != int(want2.get("seats", -1)):
			live.append("%s / seats  期望 %d  实际 %d" % [
				VehicleDefs.def_name(id2), int(want2.get("seats", 0)), v.seat_count()])
		if v.trunk_slots() != int(want2.get("trunk", -1)):
			live.append("%s / trunk  期望 %d  实际 %d" % [
				VehicleDefs.def_name(id2), int(want2.get("trunk", 0)), v.trunk_slots()])
		v.queue_free()
	_check("基线 实例侧生效值同样 0 偏差（speed / accel / seats / trunk）", live.is_empty())
	for r2 in live:
		print("    ! " + r2)
	_busy = false
	_phase = 11


## 基线键 -> DEFS 里的实际键（fuel / hp / seats 三个名字对不上）
func _baseline_value(id: String, key: String) -> Variant:
	match key:
		"fuel":
			return VehicleDefs.get_def(id).get("fuel_max", -1.0)
		"hp":
			return VehicleDefs.get_def(id).get("hp_max", -1.0)
		"seats":
			return VehicleDefs.seat_count(id)
		_:
			return VehicleDefs.get_def(id).get(key, null)


## seats / trunk 是整数，其余是浮点（is_equal_approx）
func _baseline_eq(key: String, want: Variant, got: Variant) -> bool:
	if key == "seats" or key == "trunk":
		return int(got) == int(want)
	return is_equal_approx(float(got), float(want))


# ---------------------------------------------------------------- 工具

## V-46 ｜ 最近一次发声是 `behavior`，且总线上有这台车发的、半径与排放表一致的 POI
func _noise_from(v: Vehicle, behavior: String) -> bool:
	if NoiseBus.last_behavior() != behavior:
		return false
	var want := float(RustDefs.noise_of(behavior).get("radius", -1.0))
	var src := str(v.get_instance_id())
	for p in NoiseBus.collect(v.global_position, Vector3.ONE):
		var poi := p as Dictionary
		if str(poi.get("source", "")) == src and absf(float(poi.get("radius", 0.0)) - want) < 0.001:
			return true
	return false


## 车上的每个人都能下车（V-25 满员瘫车逃生）
func _all_can_exit(v: Vehicle, crew: Array) -> bool:
	for m in crew:
		if not v.exit(m):
			return false
	return v.rider_count() == 0


## heading = 0 时车头朝 +Z；deg 是绕 Y 的度数（往 +X 偏为正）
func _dir_at(deg: float) -> Vector3:
	var a := deg_to_rad(deg)
	return Vector3(sin(a), 0.0, cos(a))


func _angle_of(dir: Vector3) -> float:
	return rad_to_deg(atan2(dir.x, dir.z))


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


func _new_driver() -> TestDriver:
	var d := TestDriver.new()
	add_child(d)
	return d


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-34s %s" % [what, "OK " if ok else "BAD"])


## 固定步长直接走实际地面驾驶入口，隔离碰撞与耗油，锁定迁移前健康轿车轨迹。
func _test_sedan_drive_regression() -> void:
	if _busy:
		return
	_busy = true
	var v := _make("vehicle_sedan", Vector3(0.0, 20.0, 250.0))
	v.set_physics_process(false)
	v.collision_layer = 0
	v.collision_mask = 0
	var d := _new_driver()
	v.enter(d, 0)
	v._heading = 0.0
	var feel_def := v.def.duplicate(true)
	v.def = v.def.duplicate(true)
	for key in ["steer_response", "steer_return", "steer_full_speed", "steer_collision_guard", "drive_contact_feedback"]:
		v.def.erase(key)
	var segments := [
		[60, Vector2(0.0, 1.0)], [30, Vector2(1.0, 1.0)],
		[30, Vector2.ZERO], [30, Vector2(0.0, -1.0)],
		[90, Vector2(-1.0, -1.0)],
	]
	# 修改前实际 Vehicle._drive 采样，健康 / 干地 / 空载，有油；不复制旧算法。
	var golden := [
		Vector2(5.410000000, 0.000000000), Vector2(8.115000000, -1.484793612),
		Vector2(5.393858513, -1.484793612), Vector2(0.588858513, -1.484793612),
		Vector2(-3.150000000, -5.965521316),
	]
	for i in segments.size():
		d.input = segments[i][1]
		for _j in int(segments[i][0]):
			v._drive(1.0 / 60.0)
		_check("轿车 关闭手感候选时旧轨迹段%d不漂移" % i,
			absf(v.speed() - golden[i].x) < 0.000001
			and absf(v.heading() - golden[i].y) < 0.000001)
		print("    · fixed_dt=1/60 segment=%d speed=%.9f heading=%.9f" % [i, v.speed(), v.heading()])
	v.def = feel_def
	v._drive_steer = 0.0
	# 正向、静止、倒车分别按 W / S / 松油门：油尽只能停下，不可增加动能或跨零。
	v.fuel = 0.0
	for start in [-2.0, 0.0, 2.0]:
		for pedal in [-1.0, 0.0, 1.0]:
			v._speed = start
			d.input = Vector2(0.0, pedal)
			var monotonic := true
			for _j in 120:
				var before := v.speed()
				v._drive(1.0 / 60.0)
				if absf(v.speed()) > absf(before) + 0.000001 or v.speed() * start < -0.000001:
					monotonic = false
			_check("轿车 无油 初速%+.0f 输入%+.0f 停住且不反向" % [start, pedal],
				monotonic and absf(v.speed()) < 0.000001)
	# 低速踩刹车也不能在一帧内越过零速，变成无油倒车。
	v._speed = 0.06
	d.input = Vector2(0.0, -1.0)
	v._drive(1.0 / 60.0)
	_check("轿车 无油刹车跨零保护", v.speed() == 0.0)
	v.fuel = 100.0
	# 真实入口接回爆胎拉扯，前进与倒车方向相反。
	v.parts["wheel_fl"] = 0.0
	for start in [-2.0, 2.0]:
		v._speed = start
		v._heading = 0.0
		d.input = Vector2.ZERO
		v._drive(1.0 / 60.0)
		_check("轿车 爆胎真实驾驶偏航 初速%+.0f" % start,
			signf(v.heading()) == signf(start)
			and absf(v.heading()) > 0.0001)
	v.parts["wheel_fl"] = v.parts_max["wheel_fl"]
	# 后勤箱同时存在于货舱与 Logi 两层；本轮保留旧乘区，不新加 Cargo 转向。
	VehicleItems.add_to(v.trunk(), LogiItemsV2.unit_for("ammo"), 2)
	v._speed = 0.0
	d.input = Vector2(0.0, 1.0)
	var expected_accel := v.accel_rate()
	v._drive(1.0 / 60.0)
	_check("轿车 驾驶保留货舱/后勤加速乘区", expected_accel < 5.41
		and absf(v.speed() - expected_accel / 60.0) < 0.000001)
	v._speed = 3.0
	v._heading = 0.0
	d.input = Vector2(1.0, 0.0)
	v._drive_steer = 1.0
	var expected_turn := -PI / 0.9 * lerpf(1.0, 0.8, 3.0 / v.max_speed()) \
		* LogiVehicleBridge.turn_mult(v) / 60.0
	v._drive(1.0 / 60.0)
	_check("轿车 后勤转向保留且不新增货舱双惩罚", absf(v.heading() - expected_turn) < 0.000001)
	var tow := _make("vehicle_sedan", Vector3(30.0, 20.0, 250.0))
	tow.set_physics_process(false)
	v._hitched = tow
	v._speed = 100.0
	d.input = Vector2.ZERO
	var expected_max := v.max_speed()
	v._drive(1.0 / 60.0)
	_check("轿车 驾驶保留后勤/拖挂极速限制", expected_max < 9.0 * 0.6
		and absf(v.speed() - expected_max) < 0.000001)
	v._hitched = null
	tow.queue_free()
	var weather := WeatherService.new()
	weather.enabled = false
	add_child(weather)
	weather.force_weather("rain")
	var grip := v._weather_grip()
	v._speed = 3.0
	v._heading = 0.0
	d.input = Vector2(1.0, -1.0)
	v._drive_steer = 1.0
	expected_turn = -PI / 0.9 * lerpf(1.0, 0.8, 3.0 / v.max_speed()) \
		* grip * LogiVehicleBridge.turn_mult(v) / 60.0
	v._drive(1.0 / 60.0)
	_check("轿车 雨天转向/刹车仍吃抓地修正", grip < 1.0
		and absf(v.heading() - expected_turn) < 0.000001
		and absf(v.speed() - (3.0 - 9.61 * grip / 60.0)) < 0.000001)
	weather.free()
	_test_sedan_steering(v, d)
	v.queue_free()
	d.queue_free()
	await _test_sedan_contacts()
	_busy = false
	_phase = 12


func _test_sedan_steering(v: Vehicle, d: TestDriver) -> void:
	var headings: Array[float] = []
	for spd in [0.0, 0.01, 0.14, 0.15, 0.16, 0.5, 2.0]:
		v._speed = spd
		v._heading = 0.0
		v.rotation.y = 0.0
		v._drive_steer = 1.0
		d.input = Vector2(1.0, 0.0)
		v._drive(1.0 / 60.0)
		headings.append(absf(v.heading()))
	_check("轿车 停车可预打方向但车体不原地转", headings[0] == 0.0 and v._drive_steer == 1.0)
	var continuous := true
	for i in range(1, headings.size()):
		continuous = continuous and headings[i] > headings[i - 1]
	_check("轿车 低速转向从零连续增长无0.15阈值突变", continuous
		and headings[4] - headings[2] < 0.001)
	v._drive_steer = 0.0
	var first := VehicleDrive.steering_input(v, 1.0, 1.0 / 60.0)
	for _j in 59:
		VehicleDrive.steering_input(v, 1.0, 1.0 / 60.0)
	_check("轿车 方向渐入首帧轻且一秒建立", first > 0.0 and first < 0.15 and v._drive_steer > 0.99)
	var reverse_first := VehicleDrive.steering_input(v, -1.0, 1.0 / 60.0)
	for _j in 20:
		VehicleDrive.steering_input(v, -1.0, 1.0 / 60.0)
	_check("轿车 A/D反打不瞬间翻转且及时跟随", reverse_first > 0.0 and v._drive_steer < -0.7)
	v._drive_steer = 1.0
	VehicleDrive.steering_input(v, 0.0, 0.1)
	var released := float(v._drive_steer)
	VehicleDrive.steering_input(v, 0.0, 0.5)
	_check("轿车 松方向平滑回正", released > 0.0 and released < 0.4 and absf(v._drive_steer) < 0.003)
	var rates: Array[float] = []
	for ticks in [30, 60, 120]:
		v._drive_steer = 0.0
		for _j in ticks:
			VehicleDrive.steering_input(v, 1.0, 1.0 / ticks)
		rates.append(v._drive_steer)
	_check("轿车 30/60/120Hz方向响应一致", absf(rates[0] - rates[2]) < 0.000001)
	var signs: Array[float] = []
	for spd in [-2.0, 2.0]:
		v._speed = spd
		v._heading = 0.0
		v._drive_steer = 1.0
		d.input = Vector2(1.0, 0.0)
		v._drive(1.0 / 60.0)
		signs.append(v.heading())
	_check("轿车 渐进转向保持倒车方向反转", signs[0] > 0.0 and signs[1] < 0.0)
	var old := _make("vehicle_van", Vector3(0.0, 20.0, 280.0))
	old.set_physics_process(false)
	# 面包车也已配差异手感；显式移除候选字段，继续验证缺省兼容分支。
	old.def = old.def.duplicate(true)
	for key in ["steer_response", "steer_return", "steer_full_speed", "steer_max_yaw_deg"]:
		old.def.erase(key)
	_check("其他车型 未配置时保持即时方向", VehicleDrive.steering_input(old, -1.0, 1.0 / 60.0) == -1.0
		and not old.def.get("drive_contact_feedback", false))
	old.queue_free()


func _test_sedan_contacts() -> void:
	# 独立地面区的真实墙体与18cm路缘，不用替身碰撞结果。
	var wall := _drive_obstacle(Vector3(1.0, 2.0, 15.0), Vector3(202.5, 1.0, 200.0))
	var curb := _drive_obstacle(Vector3(6.0, 0.18, 1.0), Vector3(230.0, 0.09, 233.0))
	var v := _make("vehicle_sedan", Vector3(200.0, 0.04, 200.0))
	v.set_physics_process(false)
	var d := _new_driver()
	v.enter(d, 0)
	d.input = Vector2.ZERO
	for _j in 5:
		await get_tree().physics_frame
		v._drive(1.0 / 60.0)
	v._heading = 0.2
	v.rotation.y = 0.2
	v.global_position.x = 200.75
	var h0 := v.heading()
	VehicleDrive._apply_heading(v, 0.3)
	_check("轿车 贴墙转向不把碰撞盒旋入墙", v.heading() == h0)
	VehicleDrive._apply_heading(v, -0.1)
	_check("轿车 贴墙允许朝净空方向回轮", v.heading() < h0)
	var x0 := v.global_position.x
	for _j in 30:
		v._speed = -2.0
		await get_tree().physics_frame
		v._drive(1.0 / 60.0)
	_check("轿车 贴墙仍可倒车向外脱离", v.global_position.x < x0 - 0.04)
	v.global_position = Vector3(200.0, 0.04, 200.0)
	v.velocity = Vector3.ZERO
	v._heading = 0.35
	v.rotation.y = 0.35
	var touched := false
	var honest_speed := true
	for _j in 100:
		v._speed = 3.0
		await get_tree().physics_frame
		var before := v.global_position
		v._drive(1.0 / 60.0)
		if v.get_slide_collision_count() > 0 and v.speed() < 2.8:
			touched = true
			var actual := Vector2(v.global_position.x - before.x, v.global_position.z - before.z).length() * 60.0
			honest_speed = honest_speed and v.speed() <= actual + 0.001
	_check("轿车 擦墙速度反馈匹配水平实际进度", touched and honest_speed)
	v.global_position = Vector3(230.0, 0.04, 230.0)
	v.velocity = Vector3.ZERO
	v._heading = 0.0
	v.rotation.y = 0.0
	var biggest_step := 0.0
	var max_height := 0.0
	var stalled := false
	for _j in 90:
		v._speed = 3.0
		await get_tree().physics_frame
		var z0 := v.global_position.z
		v._drive(1.0 / 60.0)
		biggest_step = maxf(biggest_step, v.global_position.z - z0)
		max_height = maxf(max_height, v.global_position.y)
		stalled = stalled or v.speed() < 1.0
	_check("轿车 18cm路缘可越过且无重复前窜", v.global_position.z > 233.6
		and biggest_step < 0.055 and max_height < 0.4 and not stalled)
	print("    · curb z=%.3f max_dz=%.4f max_y=%.3f stalled=%s" % [v.global_position.z, biggest_step, max_height, stalled])
	v.queue_free()
	d.queue_free()
	wall.queue_free()
	curb.queue_free()


func _drive_obstacle(size: Vector3, pos: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	var s := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	s.shape = box
	b.add_child(s)
	b.position = pos
	add_child(b)
	return b


func _finish() -> void:
	print("[vehicle] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
