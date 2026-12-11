extends Node3D
## BUG.3 / BUG.10 载具联机表现回归（不需要真的开两个进程）。
##
## 用显式时间喂 `net_apply_at()`，再按 30 / 60 / 144 FPS 跑
## `_net_puppet_tick_at()`；同一轨迹的视觉速度必须一致，位置误差 ≤0.3 m。
## 旋翼部分直接驱动客户端 `puppet_tick()`，不跑权威侧 `drive()`。

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"

var _checks := 0
var _fails := 0
var _vehicles: Array[Vehicle] = []


func _ready() -> void:
	_test_fps_consistency()
	_test_gap_and_snap()
	_test_rotor()
	_test_visual_counters()
	for v in _vehicles:
		if is_instance_valid(v):
			v.queue_free()
	print("[veh-net] 断言=%d 失败=%d" % [_checks, _fails])
	print("[veh-visual] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _spawn(def_id := "vehicle_sedan") -> Vehicle:
	var sc := load(VEHICLE_SCENE) as PackedScene
	var v := sc.instantiate() as Vehicle
	v.def_id = def_id
	add_child(v)
	v.set_physics_process(false)
	v.global_position = Vector3.ZERO
	_vehicles.append(v)
	return v


func _path(t: float) -> Vector3:
	return Vector3(8.0 * t, 0.0, 3.0 * sin(t * 1.2))


func _feed(v: Vehicle, from_t: float, to_t: float, hz := 30.0) -> void:
	var n := int(round((to_t - from_t) * hz))
	for i in n + 1:
		var t := from_t + float(i) / hz
		v.net_apply_at(_path(t), 0.4 * t, 8.0, t)


func _run_fps(fps: int) -> Dictionary:
	var v := _spawn()
	var dt := 1.0 / float(fps)
	var now := 0.2
	var feed_i := 0
	# 先补 0..0.2 的包，之后按 30 Hz 随模拟时间继续到货。
	while float(feed_i) / 30.0 <= now + 0.001:
		var ft := float(feed_i) / 30.0
		v.net_apply_at(_path(ft), 0.4 * ft, 8.0, ft)
		feed_i += 1
	var max_err := 0.0
	var start_pos := Vector3.ZERO
	var end_pos := Vector3.ZERO
	var travelled := 0.0
	var prev := v.global_position
	var samples := 0
	while now <= 3.9:
		while float(feed_i) / 30.0 <= now + 0.001:
			var ft2 := float(feed_i) / 30.0
			v.net_apply_at(_path(ft2), 0.4 * ft2, 8.0, ft2)
			feed_i += 1
		v._net_puppet_tick_at(dt, now)
		if now > 0.5:
			var want := _path(maxf(now - Vehicle.NET_BUFFER_SEC, 0.0))
			max_err = maxf(max_err, v.global_position.distance_to(want))
			if samples == 0:
				start_pos = v.global_position
			end_pos = v.global_position
			travelled += prev.distance_to(v.global_position)
			prev = v.global_position
			samples += 1
		now += dt
	return {"max_err": max_err, "travelled": travelled,
		"span": end_pos.distance_to(start_pos), "speed": travelled / 3.4}


func _test_fps_consistency() -> void:
	var a := _run_fps(30)
	var b := _run_fps(60)
	var c := _run_fps(144)
	_check("30 FPS 位置误差 ≤0.3 m", float(a["max_err"]) <= 0.3,
		"%.3f m" % float(a["max_err"]))
	_check("60 FPS 位置误差 ≤0.3 m", float(b["max_err"]) <= 0.3,
		"%.3f m" % float(b["max_err"]))
	_check("144 FPS 位置误差 ≤0.3 m", float(c["max_err"]) <= 0.3,
		"%.3f m" % float(c["max_err"]))
	var sp30 := float(a["speed"])
	var sp60 := float(b["speed"])
	var sp144 := float(c["speed"])
	_check("30/60/144 视觉速度一致（±5%）",
		absf(sp30 - sp60) / maxf(sp60, 0.001) <= 0.05
		and absf(sp144 - sp60) / maxf(sp60, 0.001) <= 0.05,
		"%.2f / %.2f / %.2f m/s" % [sp30, sp60, sp144])
	_check("客户端速度随包更新", sp60 > 5.0, "%.2f m/s" % sp60)


func _test_gap_and_snap() -> void:
	var v := _spawn()
	v.global_position = Vector3.ZERO
	v.net_apply_at(Vector3.ZERO, 0.0, 8.0, 0.0)
	v.net_apply_at(Vector3(0.8, 0, 0), 0.0, 8.0, 0.1)
	# 0.1 s 后没有新包：最多外推 80 ms，不能飞出去
	for i in 60:
		v._net_puppet_tick_at(1.0 / 60.0, 0.1 + float(i) / 60.0)
	_check("丢包 0.9 s 不持续外推", v.global_position.x < 1.5,
		"x=%.2f" % v.global_position.x)
	var before := v.global_position
	v.net_apply_at(Vector3(40, 0, 0), 0.0, 8.0, 1.0)
	_check("超过 25 m 直接吸附（重生 / 刷车）",
		v.global_position.distance_to(Vector3(40, 0, 0)) < 0.01,
		"%s → %s" % [str(before), str(v.global_position)])


## BUG.20 ｜ 100 ms 快照队列的每次喂包 / 采样都不得碰视觉树或显隐。
func _test_visual_counters() -> void:
	var v := _spawn()
	var build := v.visual_build_count
	var attach := v.visual_tree_attach_count
	var visibility := v.visibility_change_count
	for i in 120:
		var t := float(i) / 30.0
		v.net_apply_at(_path(t), 0.4 * t, 8.0, t)
		v._net_puppet_tick_at(1.0 / 60.0, t + Vehicle.NET_BUFFER_SEC)
	_check("net_apply_at / puppet_tick 不改视觉与显隐计数",
		v.visual_build_count == build
		and v.visual_tree_attach_count == attach
		and v.visibility_change_count == visibility,
		"build=%d attach=%d visibility=%d" % [v.visual_build_count,
			v.visual_tree_attach_count, v.visibility_change_count])


func _test_rotor() -> void:
	var v := _spawn("vehicle_heli_transport")
	if v._flight.is_empty():
		VehicleFlight.init(v)
	v._flight["phase"] = VehicleFlight.Phase.CRUISE
	v._flight["spool"] = 1.0
	v._rotor_angle = 0.0
	v._rotor_target = 0.0
	var rotor := _find_rotor(v)
	_check("直升机场景有 Rotor 节点", rotor != null, "")
	if rotor == null:
		return
	var r0 := rotor.rotation.y
	var moved := 0.0
	var prev := rotor.rotation.y
	for i in 120:
		VehicleFlight.puppet_tick(v, 1.0 / 60.0)
		moved += absf(angle_difference(prev, rotor.rotation.y))
		prev = rotor.rotation.y
	var r1 := rotor.rotation.y
	_check("客户端旋翼 2 s 内持续转动（累计 ≥6 rad）", moved > 6.0,
		"%.2f → %.2f ｜ 累计 %.2f rad ｜ angle=%.2f phase=%s body=%s" % [r0, r1,
			moved,
			float(v._rotor_angle), str(v._flight.get("phase", -1)),
			str(v._body != null)])
	v.net_apply_rotor(1.2, 1.0)
	var corrected := v._rotor_angle
	for i in 120:
		VehicleFlight.puppet_tick(v, 1.0 / 60.0)
	_check("主机角到达后直接对齐，之后继续按时间转",
		absf(angle_difference(corrected, 1.2)) < 0.001
		and absf(angle_difference(corrected, rotor.rotation.y)) > 0.3,
		"包前 %.2f → 校正 %.2f → 2s 后 %.2f" % [r1, corrected, rotor.rotation.y])
	v._flight["phase"] = VehicleFlight.Phase.GROUNDED
	for i in 120:
		VehicleFlight.puppet_tick(v, 1.0 / 60.0)
	var grounded := rotor.rotation.y
	for i in 30:
		VehicleFlight.puppet_tick(v, 1.0 / 60.0)
	_check("落地后收桨（角度不再增长）",
		absf(angle_difference(grounded, rotor.rotation.y)) < 0.01,
		"%.3f → %.3f" % [grounded, rotor.rotation.y])


func _find_rotor(v: Vehicle) -> Node3D:
	if v._body == null:
		return null
	for c in v._body.get_children():
		var n := c as Node3D
		if n != null and str(n.name).begins_with("Rotor"):
			return n
	return null


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[veh-net] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
