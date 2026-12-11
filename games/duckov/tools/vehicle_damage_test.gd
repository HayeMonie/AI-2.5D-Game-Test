extends Node3D
## V-11~V-19 分区损伤断言（行 15/16/17/18/19/20/21/22 的护栏，行 17 备注：写断言守住）。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_damage_test.tscn
##
## 原静态结算断言 + 地面真实物理碰撞回归（不依赖联机），重点三条底线：
##   1. 健康车零症状（六档 × 全部件 symptom = 0，极速 / 加速零变化）；
##   2. 命中分区映射与溢流曲线和方案文档 §3 一致；
##   3. 迁移语义不破（默认 damage_part 不溢流，老调用方原样）。
##
## 已接入 CI：`tools/ci/run_ci.py` 的 `veh_damage` 门禁（V-20），判据是末行
## `[v-damage] 全部通过  断言=N  失败项=0` + 退出码 0。

const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const Damage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const Logistics := preload("res://games/duckov/scripts/vehicle/vehicle_logistics.gd")

## 断言条数（汇总行用）。每条断言只在发生时打印一次，结尾不重放。
var _n := 0
var _bad := 0
var _cars: Dictionary = {}


func _ready() -> void:
	_build_ground()
	if OS.get_cmdline_user_args().has("--ground-profiles-only"):
		await _test_ground_profiles()
		_report_result()
		return
	print("[v-damage] 分区损伤断言（V-11~V-19）")
	_spawn_all()
	_test_healthy_zero_symptom()
	_test_zone_mapping()
	_test_soft_mult()
	_test_bleed_overflow()
	_test_engine_b2()
	_test_wheel_flat()
	_test_armor_b2()
	_test_fuel_tank()
	_test_weapon_mount()
	# 静态用例结束后冻结旧车，物理回归在独立车道执行，避免相互碰撞。
	for child in get_children():
		if child is Vehicle:
			child.set_physics_process(false)
	await _test_collision_physics()
	_report_result()


func _report_result() -> void:
	print("[v-damage] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ---------------------------------------------------------------- 地面碰撞（实际move_and_slide，不直接调用伤害API伪造命中）

func _collision_box(pos: Vector3, size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	wall.position = pos
	wall.collision_layer = 1
	add_child(wall)
	return wall


func _collision_car(pos: Vector3, id := "vehicle_sedan") -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	v.set_physics_process(false)
	var driver := TestDriver.new()
	v.add_child(driver)
	v.enter(driver)
	return v


func _collision_ticks(v: Vehicle, frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame
		v._drive(get_physics_process_delta_time())


func _test_collision_physics() -> void:
	# 正撞不可爬的实体墙：前部结构与HUD读取的整体hp都必须真实变化。
	var wall := _collision_box(Vector3(-100.0, 1.5, 2.2), Vector3(12.0, 3.0, 0.4))
	var v := _collision_car(Vector3(-100.0, 0.02, 0.0))
	await _collision_ticks(v, 4)
	var hp_before := v.hp
	var engine_before := v.part_hp("engine")
	var hits: Array[String] = []
	v.part_hit.connect(func(_vehicle, part, _raw, _spill): hits.append(part))
	(v._seats[0] as TestDriver).input = Vector2(0.0, 1.0)
	v._speed = 9.0
	await _collision_ticks(v, 12)
	_check("真实正撞墙：车头engine与整体耐久同时降低", v.part_hp("engine") < engine_before and v.hp < hp_before)
	_check("真实正撞墙：健康轿车单次整体损失约21.6", absf(hp_before - v.hp - 21.6) < 1.0)
	_check("真实正撞墙：同帧多接触只结算一次", hits.size() == 1)
	var hp_after := v.hp
	var engine_after := v.part_hp("engine")
	await _collision_ticks(v, 90)
	_check("持续顶墙超过冷却时间不刷部件/整体伤害", hits.size() == 1 and is_equal_approx(v.hp, hp_after)
		and is_equal_approx(v.part_hp("engine"), engine_after))
	# 一帧未触墙不足以重新武装；然后真正分离0.2s以上才允许下一次新撞击。
	var touching := v.global_position
	v.global_position.z -= 0.5
	v._speed = 0.0
	(v._seats[0] as TestDriver).input = Vector2.ZERO
	await _collision_ticks(v, 1)
	v.global_position = touching - Vector3(0.0, 0.0, 0.02)
	v._speed = 9.0
	await _collision_ticks(v, 3)
	_check("一帧接触抖动不重新结算", hits.size() == 1 and is_equal_approx(v.hp, hp_after))
	v.global_position = Vector3(-100.0, 0.02, -1.0)
	v._speed = 0.0
	await _collision_ticks(v, 40)
	v._speed = 9.0
	await _collision_ticks(v, 25)
	_check("充分脱离同墙后新撞击重新结算", hits.size() == 2 and v.hp < hp_after)
	v.free()
	wall.free()

	# 车体转180度后倒撞：用真实接触点转回局部坐标，不能固定打engine。
	wall = _collision_box(Vector3(-100.0, 1.5, 2.2), Vector3(0.4, 3.0, 0.4))
	v = _collision_car(Vector3(-100.0, 0.02, 0.0))
	v._heading = PI
	v.rotation.y = PI
	await _collision_ticks(v, 4)
	var hull_before := v.part_hp("hull")
	hp_before = v.hp
	# 测试车倒向墙，保留真实接触点；reverse_mul扩大只用于碰撞试验初速。
	v.def = v.def.duplicate(true)
	v.def["reverse_mul"] = 1.0
	v._speed = -9.0
	await _collision_ticks(v, 12)
	_check("真实旋转倒撞：车尾hull与整体耐久各结算", v.part_hp("hull") < hull_before and v.hp < hp_before)
	v.free()
	wall.free()

	# 后左角低位障碍，高0.8m不可爬；按接触点应命中wheel_rl，不能误打中轴hull。
	wall = _collision_box(Vector3(-100.8, 0.4, 2.2), Vector3(0.3, 0.8, 0.4))
	v = _collision_car(Vector3(-100.0, 0.02, 0.0))
	v._heading = PI
	v.rotation.y = PI
	await _collision_ticks(v, 4)
	v.def = v.def.duplicate(true)
	v.def["reverse_mul"] = 1.0
	var wheel_before := v.part_hp("wheel_rl")
	hull_before = v.part_hp("hull")
	hp_before = v.hp
	v._speed = -9.0
	await _collision_ticks(v, 12)
	_check("真实旋转后左轮角撞击：wheel_rl与整体耐久降低", v.part_hp("wheel_rl") < wheel_before and v.hp < hp_before)
	_check("真实后左轮角撞击不误扣其他轮/中轴hull", is_equal_approx(v.part_hp("wheel_rr"), v.parts_max["wheel_rr"])
		and is_equal_approx(v.part_hp("hull"), hull_before))
	v.free()
	wall.free()

	# 轻擦：总车速高，但朝墙法向不足3m/s，不应按切向速度扣血。
	wall = _collision_box(Vector3(-98.5, 1.5, 0.0), Vector3(0.4, 3.0, 30.0))
	v = _collision_car(Vector3(-100.0, 0.02, -3.0))
	v._heading = deg_to_rad(8.0)
	v.rotation.y = v._heading
	await _collision_ticks(v, 4)
	hp_before = v.hp
	var parts_before := v.parts.duplicate()
	(v._seats[0] as TestDriver).input = Vector2(0.0, 1.0)
	v._speed = 9.0
	var scraped := false
	var scrape_normal_speed := 0.0
	for i in 40:
		await _collision_ticks(v, 1)
		for j in v.get_slide_collision_count():
			if v.get_slide_collision(j).get_collider() == wall and absf(v.get_slide_collision(j).get_normal().y) < 0.65:
				scraped = true
				scrape_normal_speed = maxf(scrape_normal_speed,
					absf(Vector3(sin(v._heading), 0.0, cos(v._heading)).dot(v.get_slide_collision(j).get_normal())) * 9.0)
	_check("高速轻擦确实发生墙面接触", scraped)
	_check("轻擦墙法向速度低于3m/s", scraped and scrape_normal_speed < 3.0)
	_check("高速轻擦墙不扣部件/整体耐久", is_equal_approx(v.hp, hp_before) and v.parts == parts_before)
	v.free()
	wall.free()

	# 路缘：已支持的0.1m台阶应走爬阶分支，不把成功跨越当撞墙。
	var curb := _collision_box(Vector3(-100.0, 0.05, 2.2), Vector3(12.0, 0.1, 2.0))
	v = _collision_car(Vector3(-100.0, 0.02, -1.0))
	await _collision_ticks(v, 4)
	hp_before = v.hp
	parts_before = v.parts.duplicate()
	v._speed = 7.0
	var climbed := false
	for i in 70:
		await _collision_ticks(v, 1)
		if v.global_position.y > 0.07:
			climbed = true
	_check("真实路缘爬阶成功通过", climbed and v.global_position.z > 2.0)
	_check("成功爬路缘不扣部件/整体耐久", is_equal_approx(v.hp, hp_before) and v.parts == parts_before)
	v.free()
	curb.free()

	# 真实L角：先遇到弱侧面，再遇到强正面；同一障碍多slide也必须取最强一次。
	for same_body in [true, false]:
		var side := _collision_box(Vector3(-98.04, 1.5, 0.0), Vector3(0.4, 3.0, 12.0))
		var front := _collision_box(Vector3(-100.0, 1.5, 2.12), Vector3(12.0, 3.0, 0.4))
		if same_body:
			var shape := front.get_child(0) as CollisionShape3D
			shape.reparent(side, true)
			front.free()
		v = _collision_car(Vector3(-100.0, 0.02, 0.0))
		v._heading = atan2(0.6, 0.8)
		v.rotation.y = v._heading
		await _collision_ticks(v, 4)
		hp_before = v.hp
		var corner_hits: Array[String] = []
		v.part_hit.connect(func(_vehicle, part, _raw, _spill): corner_hits.append(part))
		v._speed = 9.0
		await _collision_ticks(v, 1)
		var normals: Array[Vector3] = []
		for j in v.get_slide_collision_count():
			var normal := v.get_slide_collision(j).get_normal()
			if absf(normal.y) < 0.65:
				normals.append(normal)
		print("[collision corner] same_body=%s normals=%s hp_loss=%.3f hits=%s" % [same_body, normals, hp_before - v.hp, corner_hits])
		_check("L角同帧真实多墙面接触 same_body=%s" % same_body, normals.size() >= 2)
		_check("L角只结算强正面一次 same_body=%s" % same_body, corner_hits.size() == 1 and hp_before - v.hp > 8.0 and hp_before - v.hp < 11.0)
		v.free()
		side.free()
		if not same_body:
			front.free()

	# 已受损车的致命真实撞击：整体入口先销毁，后续部件入口不重复销毁/弹出乘员。
	wall = _collision_box(Vector3(-100.0, 1.5, 2.2), Vector3(12.0, 3.0, 0.4))
	v = _collision_car(Vector3(-100.0, 0.02, 0.0))
	await _collision_ticks(v, 4)
	v.hp = 5.0
	var destroy_events := [0]
	v.vehicle_destroyed.connect(func(_vehicle): destroy_events[0] += 1)
	v._speed = 9.0
	await _collision_ticks(v, 12)
	_check("低耐久真实撞击：整体入口正常摧毁", v.destroyed and is_zero_approx(v.hp))
	_check("致命碰撞只销毁一次且乘员已弹出", destroy_events[0] == 1 and v.rider_count() == 0)
	v.free()
	wall.free()

	var moto := _car("vehicle_moto")
	_check("摩托碰撞分区仍映射单tire", Damage.zone_at(moto, moto.to_global(Vector3(0.35, 0.3, 0.7))) == "tire")


# ---------------------------------------------------------------- 地面车型差异：实测驾驶入口，不复写响应/限幅公式

func _profile_reset(v: Vehicle, speed := 0.0, steer := 0.0) -> void:
	v.global_position = Vector3(-100.0, 0.02, -60.0)
	v.velocity = Vector3.ZERO
	v._heading = 0.0
	v.rotation.y = 0.0
	v._speed = speed
	v._drive_steer = steer


func _profile_run(v: Vehicle, input: Vector2, frames: int, speed := NAN) -> float:
	(v._seats[0] as TestDriver).input = input
	var h0 := v.heading()
	for i in frames:
		await get_tree().physics_frame
		if not is_nan(speed):
			v._speed = speed
		v._drive(1.0 / 60.0)
	return v.heading() - h0


func _test_ground_profiles() -> void:
	print("[ground-profiles] 八档地面车型真实驾驶入口")
	var ids := ["vehicle_moto", "vehicle_buggy", "vehicle_sedan", "vehicle_pickup",
		"vehicle_multigunner", "vehicle_van", "vehicle_apc", "vehicle_tanker"]
	var response: Dictionary = {}
	var low_speed_gain: Dictionary = {}
	for id in ids:
		var v := _collision_car(Vector3(-100.0, 0.02, -60.0), id)
		await _collision_ticks(v, 4)
		_profile_reset(v)
		var early := absf(await _profile_run(v, Vector2(1.0, 0.0), 6, 4.0))
		var build := absf(await _profile_run(v, Vector2(1.0, 0.0), 24, 4.0))
		var settled := absf(await _profile_run(v, Vector2(1.0, 0.0), 30, 4.0))
		var steady_window := absf(await _profile_run(v, Vector2(1.0, 0.0), 6, 4.0))
		response[id] = early / maxf(steady_window, 0.0001)
		_check("%s 方向逐步建立非瞬时满舵" % id, early > 0.0 and early < steady_window * 0.8
			and build > early and settled > steady_window)
		var release_first := absf(await _profile_run(v, Vector2.ZERO, 6, 4.0))
		await _profile_run(v, Vector2.ZERO, 12, 4.0)
		var release_late := absf(await _profile_run(v, Vector2.ZERO, 6, 4.0))
		_check("%s 松方向角速持续衰减" % id, release_first > release_late and release_late < steady_window * 0.3)

		var low_angles: Array[float] = []
		for speed in [0.0, 0.14, 0.15, 0.16, 0.5]:
			_profile_reset(v, speed, 1.0)
			low_angles.append(absf(await _profile_run(v, Vector2(1.0, 0.0), 1, speed)))
		low_speed_gain[id] = low_angles[4] / maxf(steady_window / 6.0, 0.0001)
		_check("%s 低速连续且无0.15开关突变" % id, is_zero_approx(low_angles[0]) and low_angles[1] > 0.0
			and low_angles[1] < low_angles[2] and low_angles[2] < low_angles[3]
			and low_angles[3] < low_angles[4] and low_angles[3] - low_angles[1] < low_angles[4] * 0.1)
		_profile_reset(v, -1.0, 1.0)
		var reverse_angle := await _profile_run(v, Vector2(1.0, 0.0), 1, -1.0)
		_profile_reset(v, 1.0, 1.0)
		var forward_angle := await _profile_run(v, Vector2(1.0, 0.0), 1, 1.0)
		_check("%s 倒车方向与前进相反" % id, reverse_angle > 0.0 and forward_angle < 0.0)

		_profile_reset(v)
		var mx := v.max_speed()
		await _profile_run(v, Vector2(1.0, 0.0), 90, mx)
		var rate := rad_to_deg(absf(await _profile_run(v, Vector2(1.0, 0.0), 12, mx))) / 0.2
		_check("%s 高速稳定满舵有有限有效转弯" % id, rate > 40.0 and rate < 180.0)
		if id == "vehicle_moto":
			_check("摩托高速满舵稳定150deg/s以内", rate > 145.0 and rate <= 150.01)
		elif id == "vehicle_buggy":
			_check("越野高速满舵稳定140deg/s以内", rate > 135.0 and rate <= 140.01)
		print("[ground-profile] %s turn1s_at4mps=%.3fdeg early/steady=%.3f release_first/late=%.3f/%.3f low_gain=%.3f high_yaw=%.3fdeg/s" % [
			id, rad_to_deg(early + build + settled), response[id], release_first / steady_window,
			release_late / steady_window, low_speed_gain[id], rate])
		v.free()
	_check("轻型方向建立快于中重型", minf(response["vehicle_moto"], response["vehicle_buggy"])
		> maxf(response["vehicle_sedan"], response["vehicle_pickup"]))
	_check("中型方向建立快于重型", minf(response["vehicle_sedan"], response["vehicle_pickup"])
		> maxf(response["vehicle_van"], response["vehicle_apc"]))
	_check("轻型低速转向更早起效", minf(low_speed_gain["vehicle_moto"], low_speed_gain["vehicle_buggy"])
		> maxf(low_speed_gain["vehicle_van"], low_speed_gain["vehicle_tanker"]))
	_check("多功能战车响应介于皮卡与油罐车", response["vehicle_pickup"] > response["vehicle_multigunner"]
		and response["vehicle_multigunner"] > response["vehicle_tanker"])
	await _test_profile_load_and_damage()
	await _test_profile_collisions()


func _test_profile_load_and_damage() -> void:
	# 中/重代表各一台，保留已存在的Cargo和Logi叠层，不锁具体乘法数值。
	for id in ["vehicle_pickup", "vehicle_van"]:
		var v := _collision_car(Vector3(-100.0, 0.02, -60.0), id)
		await _collision_ticks(v, 4)
		_profile_reset(v)
		await _profile_run(v, Vector2(0.0, 1.0), 30)
		var empty_speed := v.speed()
		for i in v.trunk().capacity:
			v.trunk().cells[i] = ItemStack.new(VehicleItems.repair_kit(), 1)
		_profile_reset(v)
		await _profile_run(v, Vector2(0.0, 1.0), 30)
		_check("%s 普通货舱负载实际起步更慢" % id, v.load_ratio() > 0.5 and v.speed() < empty_speed * 0.95)
		for i in v.trunk().capacity:
			v.trunk().cells[i] = null
		_profile_reset(v, 3.0, 1.0)
		var empty_angle := absf(await _profile_run(v, Vector2(1.0, 0.0), 12, 3.0))
		VehicleItems.add_to(v.trunk(), LogiItemsV2.unit_for("ammo"), LogiVehicleBridge.crate_cap(v))
		_profile_reset(v, 3.0, 1.0)
		var loaded_angle := absf(await _profile_run(v, Vector2(1.0, 0.0), 12, 3.0))
		_check("%s 后勤满箱同速转向更慢" % id, LogiVehicleBridge.load_ratio(v) > 0.9
			and loaded_angle < empty_angle * 0.9 and loaded_angle > 0.0)
		for i in v.trunk().capacity:
			v.trunk().cells[i] = null
		Damage.damage_part(v, "engine", v.part_hp("engine") * 0.6)
		_profile_reset(v)
		await _profile_run(v, Vector2(0.0, 1.0), 30)
		_check("%s 引擎warn实际起步更慢" % id, v.symptom_level("engine") == 1 and v.speed() < empty_speed * 0.9)
		v.free()


func _test_profile_collisions() -> void:
	# 摩托没有四轮部件：低位左轮角撞0.8m高障碍，明确命中现有单tire。
	var wall := _collision_box(Vector3(-99.68, 0.4, 1.6), Vector3(0.15, 0.8, 0.4))
	var v := _collision_car(Vector3(-100.0, 0.02, 0.0), "vehicle_moto")
	await _collision_ticks(v, 4)
	var tire_before := v.part_hp("tire")
	var hp_before := v.hp
	(v._seats[0] as TestDriver).input = Vector2(0.0, 1.0)
	v._speed = 9.0
	await _collision_ticks(v, 12)
	_check("摩托真实低轮角撞击扣单tire与整体", v.part_hp("tire") < tire_before and v.hp < hp_before
		and not v.parts.has("wheel_fl"))
	v.free()
	wall.free()
	# 长车按真实长度摆窄墙，避免尺寸增大导致出生即重叠或误撞轮角。
	var length := float(VehicleDefs.get_def("vehicle_tanker")["length"])
	wall = _collision_box(Vector3(-100.0, 1.5, length * 0.5 + 0.6), Vector3(0.4, 3.0, 0.4))
	v = _collision_car(Vector3(-100.0, 0.02, 0.0), "vehicle_tanker")
	await _collision_ticks(v, 4)
	var engine_before := v.part_hp("engine")
	hp_before = v.hp
	(v._seats[0] as TestDriver).input = Vector2(0.0, 1.0)
	v._speed = v.max_speed()
	await _collision_ticks(v, 12)
	_check("油罐车真实正撞扣车头engine与整体", v.part_hp("engine") < engine_before and v.hp < hp_before
		and not v.is_burning())
	v.free()
	wall.free()


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s" % [what, "OK " if ok else "BAD"])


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


func _spawn(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	_cars[id] = v
	return v


func _spawn_all() -> void:
	var i := 0
	for id in VehicleDefs.ORDER:
		_spawn(id, Vector3(float(i) * 25.0, 0.4, 0.0))
		i += 1


func _car(id: String) -> Vehicle:
	return _cars.get(id) as Vehicle


## 独立刷一台（不进 _cars）：需要"未被打过的全新车"的用例用这个，
## 避免用例之间互相污染部件状态。
var _fresh_x := 200.0
func _fresh(id: String) -> Vehicle:
	_fresh_x += 25.0
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = Vector3(_fresh_x, 0.4, 0.0)
	return v


# ---------------------------------------------------------------- 底线一：健康车零症状

func _test_healthy_zero_symptom() -> void:
	var all_zero := true
	for id in VehicleDefs.ORDER:
		var v := _car(id)
		for p in v.parts:
			if Damage.symptom_level(v, str(p)) != 0:
				all_zero = false
		if absf(Damage.speed_mult(v) - 1.0) > 0.0001 or absf(Damage.accel_mult(v) - 1.0) > 0.0001:
			all_zero = false
	_check("健康车六档零症状 + 损伤层乘区 = 1.0", all_zero)
	# 局部坐标下的极速就是 def 基线（损伤层不动它）
	var sedan := _car("vehicle_sedan")
	_check("健康车极速 = def.speed（0 偏差）",
		absf(sedan.max_speed() - 9.0) < 0.0001)


# ---------------------------------------------------------------- 底线二：分区映射（V-12）

func _test_zone_mapping() -> void:
	var sedan := _car("vehicle_sedan")
	# 轿车 L3.2 W1.9 H1.25：车头中段 → engine；中轴低位 → fuel_tank；轮区四角 → 轮
	_check("映射 车头 → engine", Damage.zone_at(sedan, sedan.to_global(Vector3(0.0, 0.8, 1.2))) == "engine")
	_check("映射 中轴低位 → fuel_tank", Damage.zone_at(sedan, sedan.to_global(Vector3(0.0, 0.4, 0.0))) == "fuel_tank")
	# 左右按驾驶员视角：车头朝局部 +Z 时，驾驶员左手 = 局部 +X
	_check("映射 左前轮区 → wheel_fl", Damage.zone_at(sedan, sedan.to_global(Vector3(0.85, 0.3, 1.1))) == "wheel_fl")
	_check("映射 右后轮区 → wheel_rr", Damage.zone_at(sedan, sedan.to_global(Vector3(-0.85, 0.3, -1.1))) == "wheel_rr")
	_check("映射 右前 / 左后轮区 → wheel_fr / wheel_rl",
		Damage.zone_at(sedan, sedan.to_global(Vector3(-0.85, 0.3, 1.1))) == "wheel_fr"
		and Damage.zone_at(sedan, sedan.to_global(Vector3(0.85, 0.3, -1.1))) == "wheel_rl")
	_check("映射 车尾中部 → hull", Damage.zone_at(sedan, sedan.to_global(Vector3(0.0, 0.8, -1.2))) == "hull")
	_check("映射 侧上装甲板 → armor", Damage.zone_at(sedan, sedan.to_global(Vector3(-0.9, 0.9, 0.4))) == "armor")
	_check("映射 车顶中部 → hull", Damage.zone_at(sedan, sedan.to_global(Vector3(0.0, 1.2, -0.6))) == "hull")
	# 摩托走 tire 分支（行 14 备注：别套四轮）
	var moto := _car("vehicle_moto")
	_check("映射 摩托轮区 → tire（不套四轮）", Damage.zone_at(moto, moto.to_global(Vector3(-0.3, 0.3, 0.0))) == "tire")
	# 皮卡的挂点锚点 → weapon_mount
	var pickup := _car("vehicle_pickup")
	_check("映射 挂点锚点 → weapon_mount",
		Damage.zone_at(pickup, pickup.to_global(Vector3(0.0, 2.05, 0.86))) == "weapon_mount")
	# 部件集：摩托有 tire 无 wheel_*；四轮车反之；硬点档有 weapon_mount
	var moto_has := moto.parts.has("tire") and not moto.parts.has("wheel_fl")
	var sedan_has := sedan.parts.has("wheel_fl") and sedan.parts.has("hull") \
		and sedan.parts.has("fuel_tank") and not sedan.parts.has("weapon_mount")
	var pickup_has := pickup.parts.has("weapon_mount")
	_check("部件集 摩托 tire / 四轮 wheel×4+hull+fuel_tank / 硬点 weapon_mount",
		moto_has and sedan_has and pickup_has)


# ---------------------------------------------------------------- 底线三：结算曲线（V-13/V-17）

func _test_soft_mult() -> void:
	var pickup := _car("vehicle_pickup")
	var before := Damage.part_hp(pickup, "fuel_tank")
	Damage.hit_at(pickup, pickup.to_global(Vector3(0.0, 0.4, 0.0)), 10.0)
	_check("软目标 皮卡油箱 10 点实扣 30（×3）",
		absf(before - Damage.part_hp(pickup, "fuel_tank") - 30.0) < 0.001)
	var moto := _car("vehicle_moto")
	var mb := Damage.part_hp(moto, "fuel_tank")
	Damage.hit_at(moto, moto.to_global(Vector3(0.0, 0.4, 0.0)), 10.0)
	_check("软目标 摩托油箱 10 点实扣 20（×2）",
		absf(mb - Damage.part_hp(moto, "fuel_tank") - 20.0) < 0.001)


func _test_bleed_overflow() -> void:
	var sedan := _car("vehicle_sedan")
	var hull0 := Damage.part_hp(sedan, "hull")
	# 左前轮 60 HP、bleed 0.3：打 100 → 轮废，溢出 (100-60)×0.3 = 12 入 hull
	Damage.hit_at(sedan, sedan.to_global(Vector3(0.85, 0.3, 1.1)), 100.0)
	_check("溢流 轮 100 点 → 轮废 + hull 掉 12",
		Damage.is_part_dead(sedan, "wheel_fl")
		and absf(hull0 - Damage.part_hp(sedan, "hull") - 12.0) < 0.001)
	# 下一发基于剩余状态结算：再打 100 → hull 再掉 100×1.0（hull 自身 bleed 0）
	var hull1 := Damage.part_hp(sedan, "hull")
	Damage.hit_at(sedan, sedan.to_global(Vector3(0.0, 0.9, 0.0)), 100.0)
	_check("溢流 下一发基于剩余状态（hull 再掉 100）",
		absf(hull1 - Damage.part_hp(sedan, "hull") - 100.0) < 0.001)
	# 迁移语义：默认 damage_part 不溢流（老调用方原样）
	var v2 := _car("vehicle_van")
	var hull2 := Damage.part_hp(v2, "hull")
	Damage.damage_part(v2, "wheel_fl", 9999.0)
	_check("迁移语义 damage_part 默认不溢流（hull 不动）",
		absf(Damage.part_hp(v2, "hull") - hull2) < 0.001)
	# hull 打穿 → 车毁（结构崩）
	Damage.damage_part(v2, "hull", 9999.0)
	_check("hull 归零 → 损毁", v2.destroyed)


# ---------------------------------------------------------------- B2 症状（V-14）

func _test_engine_b2() -> void:
	var sedan := _car("vehicle_sedan")
	var base := sedan.max_speed()
	var base_a := sedan.accel_rate()
	# ratio < 0.5 → warn：极速 ×0.85、加速 ×0.75
	Damage.damage_part(sedan, "engine", 120.0 * 0.6)
	_check("B2 引擎 warn 档 level=1", Damage.symptom_level(sedan, "engine") == 1)
	_check("B2 引擎 warn 极速 ×0.85", absf(sedan.max_speed() - base * 0.85) < 0.0001)
	_check("B2 引擎 warn 加速 ×0.75", absf(sedan.accel_rate() - base_a * 0.75) < 0.0001)
	# = 0 → dead：极速 ×0.70、加速 ×0.50（迁移键数值不变）
	Damage.damage_part(sedan, "engine", 9999.0)
	_check("B2 引擎 dead 极速 ×0.70（迁移键）",
		Damage.symptom_level(sedan, "engine") == 2
		and absf(sedan.max_speed() - base * 0.70) < 0.0001
		and absf(sedan.accel_rate() - base_a * 0.50) < 0.0001)


func _test_wheel_flat() -> void:
	var sedan := _fresh("vehicle_sedan")  # 全新车：engine_b2 已把共享那台打到半瘫
	var base := sedan.max_speed()
	# 单轮爆胎：极速 ×0.45 + 朝爆胎侧偏航（V-15）
	Damage.damage_part(sedan, "wheel_fl", 9999.0)
	_check("爆胎 单轮 dead 极速 ×0.45", absf(sedan.max_speed() - base * 0.45) < 0.0001)
	_check("爆胎 左前轮爆 → 偏航朝左（pull > 0，车头往驾驶员左侧 = 局部 +x）",
		Damage.wheel_pull(sedan) > 0.0)
	_check("爆胎 三轮没爆 → 不算瘫", not sedan.is_immobile())
	_check_pull_per_wheel()
	# 四轮全爆 → immobile（聚合镜像 tire 同步报废）
	Damage.damage_part(sedan, "wheel_fr", 9999.0)
	Damage.damage_part(sedan, "wheel_rl", 9999.0)
	Damage.damage_part(sedan, "wheel_rr", 9999.0)
	_check("爆胎 四轮全爆 → immobile + tire 镜像报废",
		sedan.is_immobile() and Damage.is_part_dead(sedan, "tire"))
	# warn 拖滞
	var v2 := _car("vehicle_buggy")
	var b2 := v2.max_speed()
	Damage.damage_part(v2, "wheel_rl", 60.0 * 0.6)  # ratio 0.4 → warn
	_check("爆胎 warn 拖滞 极速 ×0.92",
		Damage.symptom_level(v2, "wheel_rl") == 1
		and absf(v2.max_speed() - b2 * 0.92) < 0.0001)
	# 摩托 tire 走迁移键
	var moto := _fresh("vehicle_moto")
	var mb := moto.max_speed()
	Damage.damage_part(moto, "tire", 9999.0)
	_check("摩托 tire 废 → 极速 ×0.45（tire_speed_mult）+ immobile",
		absf(moto.max_speed() - mb * 0.45) < 0.0001 and moto.is_immobile())


## V-15 ｜ 偏航方向与轮位一致：四只轮各打一次（命中点 → zone_at → 那只轮报废），
## 拉扯的符号必须让车头偏向**那只轮所在的局部 x 侧**（heading 增大 = 车头往 +x 转，
## 见 vehicle_drive.gd 的 `_heading += pull`），且前轮（转向轮）拉得比后轮狠。
## 左右按驾驶员视角：局部 +x = 驾驶员左（wheel_fl / wheel_rl）。
func _check_pull_per_wheel() -> void:
	var spots := {
		"wheel_fl": Vector3(0.85, 0.3, 1.1), "wheel_fr": Vector3(-0.85, 0.3, 1.1),
		"wheel_rl": Vector3(0.85, 0.3, -1.1), "wheel_rr": Vector3(-0.85, 0.3, -1.1),
	}
	var side_ok := true
	var pulls := {}
	var rows: Array[String] = []
	for w in spots:
		var car := _fresh("vehicle_sedan")
		var at := spots[w] as Vector3
		var part := Damage.zone_at(car, car.to_global(at))
		Damage.damage_part(car, part, 9999.0)
		var pull := Damage.wheel_pull(car)
		pulls[w] = pull
		# 车头方向 = (sin h, 0, cos h)：pull 一推，车头的 x 分量必须与轮子同号
		var nose_x := sin(pull * 0.1)
		if part != w or signf(nose_x) != signf(at.x):
			side_ok = false
		rows.append("%s→%s pull=%+.2f" % [w, part, pull])
		car.queue_free()
	_check("爆胎 四轮各自偏向自己那一侧（命中→轮位→偏航）", side_ok)
	if not side_ok:
		print("    ! " + "  ".join(rows))
	_check("爆胎 前轮拉扯强于后轮",
		absf(float(pulls["wheel_fl"])) > absf(float(pulls["wheel_rl"]))
		and absf(float(pulls["wheel_fr"])) > absf(float(pulls["wheel_rr"])))


func _test_armor_b2() -> void:
	var sedan := _car("vehicle_sedan")
	sedan.hp = 100.0
	# warn ×1.3
	Damage.damage_part(sedan, "armor", 200.0 * 0.6)
	Damage.apply_damage(sedan, 10.0)
	_check("B2 装甲 warn 车体受伤 ×1.3", absf(sedan.hp - 87.0) < 0.001)
	# dead ×1.8（迁移断言同款）
	sedan.hp = 100.0
	Damage.damage_part(sedan, "armor", 9999.0)
	Damage.apply_damage(sedan, 10.0)
	_check("B2 装甲 dead 车体受伤 ×1.8", absf(sedan.hp - 82.0) < 0.001)


# ---------------------------------------------------------------- 油箱（V-16）

func _test_fuel_tank() -> void:
	var van := _fresh("vehicle_van")  # 溢流用例已把共享那台 van 打爆了，用全新车
	# warn：行驶油耗 ×1.3
	Damage.damage_part(van, "fuel_tank", 90.0 * 0.6)
	van.fuel = 100.0
	van._speed = 5.0
	Logistics.burn(van, 1.0)
	var burned := 100.0 - float(van.fuel)
	var want := 1.0 * 1.3 * (0.35 + 0.65 * clampf(5.0 / van.max_speed(), 0.0, 1.0))
	_check("油箱 warn 行驶油耗 ×1.3", absf(burned - want) < 0.001)
	# dead：停着也漏油
	Damage.damage_part(van, "fuel_tank", 9999.0)
	var f0 := float(van.fuel)
	Damage.tick(van, 1.0)
	_check("油箱 dead 持续漏油（-3/s）", absf(f0 - float(van.fuel) - 3.0) < 0.001)
	# 点燃 → 8 s 倒计时（可配）→ 损毁
	var ok := Damage.try_ignite(van)
	_check("油箱点燃 → 倒计时 8s（可配）", ok and van.is_burning()
		and absf(van.fuse_left() - 8.0) < 0.001)
	# 倒计时真的在走：tick 1 s → 剩 7 s，还没炸
	Damage.tick(van, 1.0)
	_check("倒计时 tick 1s → 剩 7s 且未损毁", van.is_burning() and not van.destroyed
		and absf(van.fuse_left() - 7.0) < 0.001)
	van._fuel_fuse = 0.05
	Damage.tick(van, 0.1)
	_check("倒计时归零 → 损毁", van.destroyed and not van.is_burning())
	# 健康油箱点不着
	var sedan := _car("vehicle_sedan")
	_check("健康油箱点不燃", not Damage.try_ignite(sedan))
	# 真实入口：爆炸类命中打在漏油的油箱上 → 点燃；打在健康油箱上 → 不燃
	var leak := _fresh("vehicle_van")
	Damage.damage_part(leak, "fuel_tank", 90.0 * 0.6)
	var hit := Damage.hit_at(leak, leak.to_global(Vector3(0.0, 0.4, 0.0)), 1.0, true)
	var clean := _fresh("vehicle_sedan")
	Damage.hit_at(clean, clean.to_global(Vector3(0.0, 0.4, 0.0)), 1.0, true)
	_check("爆炸命中漏油油箱 → 点燃；健康油箱不燃", hit == "fuel_tank"
		and leak.is_burning() and not clean.is_burning())
	leak.queue_free()
	clean.queue_free()


# ---------------------------------------------------------------- 挂点三档（V-18）

func _test_weapon_mount() -> void:
	var pickup := _car("vehicle_pickup")
	# warn：散布 ×1.4 + 卡壳概率 > 0
	Damage.damage_part(pickup, "weapon_mount", 80.0 * 0.6)
	_check("挂点 warn 散布 ×1.4 + 卡壳概率 0.08",
		Damage.mount_level(pickup) == 1
		and absf(Damage.mount_spread_mult(pickup) - 1.4) < 0.0001
		and absf(Damage.mount_jam_chance(pickup) - 0.08) < 0.0001)
	# dead：硬点失效
	Damage.damage_part(pickup, "weapon_mount", 9999.0)
	_check("挂点 dead → 硬点失效（开火被拒）",
		Damage.mount_level(pickup) == 2 and not pickup.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0)))
	# 无挂点的档位恒 0
	_check("无挂点档位 mount_level 恒 0", Damage.mount_level(_car("vehicle_sedan")) == 0)
