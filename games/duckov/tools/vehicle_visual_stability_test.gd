extends Node3D
## BUG.20 ｜ 载具视觉节点稳定回归：名册去重、一次建树、显隐 1:1、位姿包零重建。
##
## 直接实例化 VehicleManager 并挂在测试根节点下：它把车挂到自己的父节点，
## 所以这里不需要完整 main.tscn，也不会牵进 NetService 的权威状态机。

const VEHICLE_MANAGER_SCRIPT := preload("res://games/duckov/scripts/vehicle/vehicle_manager.gd")
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const FPS_CASES := [30, 60, 144]
const CAR_COUNT := 6

var _checks := 0
var _fails := 0
var _mgr: VehicleManager = null
var _direct: Array[Vehicle] = []


func _ready() -> void:
	# 本测试只走显式时间 / 名册 API：关掉测试根的物理帧，避免测试进程触发
	# 正常关卡依赖的 NetService 每帧路径。
	set_physics_process(false)
	set_process(false)
	_mgr = VEHICLE_MANAGER_SCRIPT.new() as VehicleManager
	add_child(_mgr)
	_mgr.set_physics_process(false)
	_mgr.set_process(false)
	_test_manager_spawn_dedup()
	_test_manager_visibility_api()
	_test_visual_build_idempotence()
	_test_six_cars_three_fps()
	_test_visibility_transitions()
	_test_despawn_idempotence()
	_cleanup()
	print("[veh-visual] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_manager_spawn_dedup() -> void:
	var a := _mgr.spawn_named("vehicle_sedan", Vector3(1.0, 0.0, 2.0), 15.0,
		"RosterCar_0")
	var b := _mgr.spawn_named("vehicle_sedan", Vector3(3.0, 0.0, 5.0), 45.0,
		"RosterCar_0")
	_disable_physics(_mgr.vehicles())
	_check("同名 spawn_named 返回同一实例", a != null and b != null and a == b)
	_check("同名 spawn_named 只建一次视觉", a != null and a.visual_build_count == 1,
		"build=%d" % (a.visual_build_count if a != null else -1))
	_check("同名 spawn_named 只挂一次视觉树", a != null
		and a.visual_tree_attach_count == 1,
		"attach=%d" % (a.visual_tree_attach_count if a != null else -1))
	_check("同名 spawn_named 只更新位姿", a != null
		and a.global_position.distance_to(Vector3(3.0, 0.0, 5.0)) < 0.001
		and absf(a.rotation.y - deg_to_rad(45.0)) < 0.001)
	_check("find_by_name 精确命中原车", _mgr.find_by_name("RosterCar_0") == a)
	_check("find_by_name 未知名返回 null", _mgr.find_by_name("NoSuchCar") == null)


func _test_manager_visibility_api() -> void:
	var v := _mgr.find_by_name("RosterCar_0") as Vehicle
	_check("管理器 find_by_name 可转为 Vehicle", v != null)
	if v == null:
		return
	var before := v.visibility_change_count
	_mgr.set_vehicle_visible(v, true)
	_mgr.set_vehicle_visible(v, true)
	_check("管理器显隐只改 visible，同值只计一次",
		v.visibility_change_count == before and v.visible
		and v.visual_build_count == 1)
	_mgr.set_vehicle_visible(v, false)
	_check("管理器显隐翻转状态 1:1", not v.visible
		and v.visibility_change_count == before + 1
		and v.visual_build_count == 1)
	_mgr.set_vehicle_visible(v, true)
	_check("按名显隐调用有效", _mgr.set_named_vehicle_visible("RosterCar_0", true)
		and v.visible and v.visibility_change_count == before + 2)


func _test_visual_build_idempotence() -> void:
	var v := _mgr.spawn_named("vehicle_sedan", Vector3.ZERO, 0.0, "RosterCar_1")
	if v == null:
		_check("幂等测试车创建成功", false)
		return
	var one_car: Array[Vehicle] = [v]
	_disable_physics(one_car)
	var bodies_before := _count_named_children(v, "Body")
	v._build_visual()
	v._build_visual()
	v._build_collision()
	v._build_collision()
	_check("重复 build_visual 跳过并只留一套 Body",
		v.visual_build_count == 1 and v.visual_build_skips == 2
		and _count_named_children(v, "Body") == bodies_before,
		"build=%d skips=%d bodies=%d" % [v.visual_build_count,
			v.visual_build_skips, _count_named_children(v, "Body")])
	_check("重复 build_collision 不重建形状",
		v.collision_build_count == 1
		and _count_named_children(v, "CollisionShape3D") == 1,
		"build=%d shapes=%d" % [v.collision_build_count,
			_count_named_children(v, "CollisionShape3D")])


func _test_six_cars_three_fps() -> void:
	for fps in FPS_CASES:
		var cars: Array[Vehicle] = []
		for i in CAR_COUNT:
			var v := _direct_spawn("FPS%d_Car%d" % [fps, i])
			cars.append(v)
		var before_build := _total(cars, "visual_build_count")
		var before_visibility := _total(cars, "visibility_change_count")
		var before_attach := _total(cars, "visual_tree_attach_count")
		var max_error := 0.0
		var dt := 1.0 / float(fps)
		var t := 0.0
		for step in fps * 2:
			t = float(step) * dt
			for i in CAR_COUNT:
				var v := cars[i]
				var pos := _path(t, i)
				v.net_apply_at(pos, 0.2 * t, 8.0, t)
				v._net_puppet_tick_at(dt, t + Vehicle.NET_BUFFER_SEC)
				max_error = maxf(max_error, v.global_position.distance_to(pos))
		_check("%d FPS 6 车位姿包零视觉重建" % fps,
			_total(cars, "visual_build_count") == before_build
			and _total(cars, "visual_tree_attach_count") == before_attach,
			"build=%d attach=%d" % [_total(cars, "visual_build_count"),
				_total(cars, "visual_tree_attach_count")])
		_check("%d FPS 6 车位姿包零显隐变化" % fps,
			_total(cars, "visibility_change_count") == before_visibility,
			"visibility=%d" % _total(cars, "visibility_change_count"))
		_check("%d FPS 位置误差 ≤0.3 m" % fps, max_error <= 0.3,
			"%.3f m" % max_error)


func _test_visibility_transitions() -> void:
	var v := _direct_spawn("VisibilityCar")
	if v == null:
		_check("显隐测试车创建成功", false)
		return
	var build_before := v.visual_build_count
	for i in 20:
		v.set_vehicle_visible(true)
	_check("连续同值显隐不增加计数", v.visibility_change_count == 0
		and v.visible and v.visual_build_count == build_before)
	for i in 3:
		v.set_vehicle_visible(false)
		v.set_vehicle_visible(false)
		v.set_vehicle_visible(true)
		v.set_vehicle_visible(true)
	_check("状态翻转与计数 1:1（6 次）", v.visibility_change_count == 6
		and v.visible and v.visual_build_count == build_before,
		"count=%d" % v.visibility_change_count)


func _test_despawn_idempotence() -> void:
	_mgr.despawn_all()
	var v := _mgr.spawn_named("vehicle_sedan", Vector3(8.0, 0.0, 8.0), 0.0,
		"DespawnCar")
	_check("删除测试车创建成功", v != null)
	if v == null:
		return
	var despawn_car: Array[Vehicle] = [v]
	_disable_physics(despawn_car)
	var first := _mgr.despawn_vehicle(v)
	var second := _mgr.despawn_vehicle(v)
	_check("despawn_vehicle 首次 true / 重复 false", first and not second,
		"%s / %s" % [str(first), str(second)])
	_check("despawn_vehicle 从名册移除", _mgr.find_by_name("DespawnCar") == null)
	var a := _mgr.spawn_named("vehicle_sedan", Vector3.ZERO, 0.0, "AllCarA")
	var b := _mgr.spawn_named("vehicle_sedan", Vector3.ONE, 0.0, "AllCarB")
	var all_cars: Array[Vehicle] = []
	if a != null:
		all_cars.append(a)
	if b != null:
		all_cars.append(b)
	_disable_physics(all_cars)
	if a != null:
		a.queue_free()
	var removed := _mgr.despawn_all()
	_check("despawn_all 对已排队删除节点幂等",
		removed == 1 and _mgr.vehicles().is_empty(),
		"removed=%d left=%d b_queued=%s" % [removed, _mgr.vehicles().size(),
			str(b.is_queued_for_deletion() if b != null else false)])
	_check("despawn_all 重复调用返回 0", _mgr.despawn_all() == 0)


func _direct_spawn(nm: String) -> Vehicle:
	var sc := load(VEHICLE_SCENE) as PackedScene
	var v := sc.instantiate() as Vehicle
	v.name = nm
	v.def_id = "vehicle_sedan"
	add_child(v)
	v.set_physics_process(false)
	v.set_process(false)
	_direct.append(v)
	return v


func _path(t: float, index: int) -> Vector3:
	var offset := float(index) * 2.0
	return Vector3(offset + 8.0 * t, 0.0, 3.0 * sin(t * 1.2 + float(index)))


func _total(cars: Array[Vehicle], field: String) -> int:
	var total := 0
	for v in cars:
		total += int(v.get(field))
	return total


func _count_named_children(v: Node, child_name: String) -> int:
	var n := 0
	for c in v.get_children():
		if str(c.name) == child_name:
			n += 1
	return n


func _disable_physics(cars: Array) -> void:
	for v in cars:
		var n := v as Node
		if n == null or not is_instance_valid(n):
			continue
		n.set_physics_process(false)
		n.set_process(false)


func _cleanup() -> void:
	for v in _vehicles_of_manager():
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			v.queue_free()
	for v in _direct:
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			v.queue_free()


func _vehicles_of_manager() -> Array[Vehicle]:
	return _mgr.vehicles().duplicate()


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[veh-visual] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
