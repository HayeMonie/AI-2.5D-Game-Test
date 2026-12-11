extends Node3D
## V-30 ｜ 车组与武器站自检：角色权限 / 换席 / 逃生 / 射界 / 工程师席（V-22）/
## 全回转炮塔（V-28）/ 散布曲线（V-29）/ 自动副驾（V-26，目标/射程/实弹）。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_crew_test.tscn
##
## 结构照 `vehicle_test.gd`：替身驾驶员（`tools/test_driver.gd`），`_check()` 即时打印。
## 末行只输出一句汇总：`[crew] 全部通过  断言=N  失败项=0` / `[crew] 有失败项  断言=N  失败项=M`。
##
## 新文件（engineer / 测试自己）一律 preload，不依赖 `.godot` 的全局类缓存。

const EngineerScript := preload("res://games/duckov/scripts/vehicle/vehicle_engineer.gd")
const AutoGunScript := preload("res://games/duckov/scripts/vehicle/vehicle_autogun.gd")
const TurretScript := preload("res://games/duckov/scripts/vehicle/vehicle_turret_visual.gd")
const DamageScript := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const PartsScript := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const TARGET_SCENE := preload("res://games/duckov/scenes/target.tscn")
const DEFENSE_SCENE := preload("res://games/duckov/scenes/rust_defense.tscn")


## 带背包的替身：`VehicleItems.pack_of()` 没有 InventoryComponent 时读 `inventory` 属性
class CrewDriver extends TestDriver:
	var inventory: Inventory = null


var _phase := 0
var _n := 0
var _bad := 0
## 带 await 的阶段要自己挡重入：_physics_process 每帧都会再调一次当前阶段函数
var _busy := false


func _ready() -> void:
	_build_ground()
	print("[crew] 车组自检 start")
	if "--exit-sample-only" in OS.get_cmdline_user_args():
		set_physics_process(false)
		await _test_exit_samples()
		_finish()
		return
	if "--vehicle-exit-only" in OS.get_cmdline_user_args():
		set_physics_process(false)
		await _test_vehicle_exit_motion()
		_finish()


func _test_exit_samples() -> void:
	var weather := WeatherService.new()
	weather.enabled = false
	add_child(weather)
	weather.force_weather("rain")
	var v := _make("vehicle_jet", Vector3(-200.0, 50.0, 0.0))
	v.set_physics_process(false)
	var pilot := _new_driver()
	# 先完成正常登机，再设在巡航态；只测试真实位移采样，不伪造sample字段。
	v.enter(pilot, 0)
	v.parts["engine"] = 0.0
	v._flight["phase"] = 3
	v._flight["throttle"] = 1.0
	v._speed = 55.0
	await get_tree().physics_frame
	v._physics_process(1.0 / 60.0)
	_check("受损雨天喷气机真实高速惯性样本不被误当传送", v.max_speed() < 36.0
		and v._exit_motion_sampled and Vector2(v._exit_motion_velocity.x, v._exit_motion_velocity.z).length() > 50.0)
	print("[exit sample] damaged_max=%.3f actual=%s" % [v.max_speed(), v._exit_motion_velocity])
	v.global_position.x += 100.0
	await get_tree().physics_frame
	v._physics_process(1.0 / 60.0)
	_check("非物理百米跳位设有效零样本而不回退请求", v._exit_motion_sampled and v._exit_motion_velocity == Vector3.ZERO)
	v.free()
	pilot.free()
	weather.free()


func _exit_player() -> Player:
	var p := (load("res://games/duckov/scenes/player.tscn") as PackedScene).instantiate() as Player
	p.position = Vector3(-200.0, 0.1, 0.0)
	p.keep_equipment_on_death = true
	p.stock_vehicle_supplies = false
	add_child(p)
	p.set_physics_process(false)
	p.set_process(false)
	return p


func _exit_car(id: String, p: Player, height: float, speed: float) -> Vehicle:
	var v := _make(id, Vector3(-200.0, height, 0.0))
	v.set_physics_process(false)
	v.enter(p, 0)
	p.apply_seat(v.to_global(VehicleDefs.seat_anchor(v.def, 0)), v.heading(), true)
	v._speed = speed
	v.velocity = Vector3(0.0, 0.0, speed)
	return v


func _exit_ticks(p: Player, frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame
		p._physics_process(1.0 / 60.0)


func _exit_obstacle(pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	body.collision_layer = 1
	add_child(body)
	return body


func _test_vehicle_exit_motion() -> void:
	var p := _exit_player()
	var v := _exit_car("vehicle_sedan", p, 0.02, 0.0)
	var health := p.get_attributes().health
	var hp := health.current_health
	_check("静止轿车手动离车成功", v.exit(p))
	await _exit_ticks(p, 40)
	_check("低速地面离车不受伤且落地状态清理", is_equal_approx(health.current_health, hp) and not p._vehicle_exit_pending)
	v.free()
	v = _exit_car("vehicle_sedan", p, 0.02, 9.0)
	hp = health.current_health
	_check("行驶中离车允许且继承实际速度", v.exit(p) and p.velocity.is_equal_approx(Vector3(0.0, 0.0, 9.0)))
	_check("9m/s离车水平初伤只扣12.8", absf(hp - health.current_health - 12.8) < 0.01)
	await _exit_ticks(p, 50)
	_check("普通落地不重复水平罚或叠徒步伤", absf(hp - health.current_health - 12.8) < 0.01)
	v.free()
	v = _exit_car("vehicle_sedan", p, 0.02, 9.0)
	var wall := _exit_obstacle(Vector3(-200.0, 1.5, 2.2), Vector3(20.0, 3.0, 0.4))
	Input.action_press("move_forward")
	for _i in 70:
		await get_tree().physics_frame
		v._physics_process(1.0 / 60.0)
	Input.action_release("move_forward")
	hp = health.current_health
	var creeping_safe := v._exit_motion_velocity.length() < 0.2 and v.exit(p) \
		and is_equal_approx(hp, health.current_health)
	v.enter(p, 0)
	v._speed = 0.0
	for _i in 4:
		await get_tree().physics_frame
		v._physics_process(1.0 / 60.0)
	# 保留刚由真实静止物理采出的0，再模拟FLOATING留下的高速请求值。
	v.velocity = Vector3(0.0, 0.0, 30.0)
	hp = health.current_health
	print("[exit wall] pos=%s sample=%s request=%s speed=%.3f candidate=%s" % [v.global_position,
		v._exit_motion_velocity, v.velocity, v.speed(), VehicleCrew.manual_exit_pos(v, p, 0)])
	var stopped_sample := v._exit_motion_sampled and v._exit_motion_velocity.length() < 0.05
	var wall_exit := v.exit(p)
	_check("真实顶墙微动/静止零速样本离车均不误罚", creeping_safe and stopped_sample and wall_exit and is_equal_approx(hp, health.current_health))
	v.free()
	wall.free()
	v = _exit_car("vehicle_sedan", p, 0.02, 0.0)
	hp = health.current_health
	p.get_medical_state().set_stabilized(true)
	_check("单纯换座保留机上稳定且无手动离车伤害", v.swap_seat(p, 1) and not p._vehicle_exit_pending
		and p.get_medical_state().is_stabilized() and is_equal_approx(hp, health.current_health))
	v.exit(p)
	v.enter(p, 0)
	_check("手动离车解除机上稳定且再上车清pending", not p._vehicle_exit_pending and not p.get_medical_state().is_stabilized())
	VehicleCrew.eject_all(v)
	_check("毁车强制弹出不走手动离车罚", not p._vehicle_exit_pending and is_equal_approx(hp, health.current_health))
	v.free()
	p.free()

	p = _exit_player()
	v = _exit_car("vehicle_jet", p, 20.0, 4.0)
	v._flight["phase"] = 3
	var seat_y := p.global_position.y
	var roof := _exit_obstacle(Vector3(-200.0, seat_y + 0.8, 0.0), Vector3(50.0, 1.0, 50.0))
	await get_tree().physics_frame
	hp = p.get_attributes().health.current_health
	_check("所有高空出口被顶棚阻挡则不穿透或传送地面", not v.exit(p) and p.is_riding()
		and absf(p.global_position.y - seat_y) < 0.01 and not p._vehicle_exit_pending
		and is_equal_approx(hp, p.get_attributes().health.current_health))
	roof.free()
	await get_tree().physics_frame
	_check("喷气机空中允许主动离席", v.exit(p))
	_check("喷气机出口保留席位高度且避开宽翼碰撞盒", absf(p.global_position.y - seat_y) < 0.001
		and absf(p.global_position.x - v.global_position.x) > float(v.def["width"]) * 0.5 + 0.45)
	var pos := p.global_position
	await _exit_ticks(p, 8)
	_check("空中离机初段保留水平惯性和重力", p.global_position.z > pos.z + 0.4 and p.global_position.y < pos.y
		and p.velocity.z > 3.9)
	# 真正落地，保留医疗倒地契约，而非直接写血量。
	var deaths := [0]
	p.get_attributes().died.connect(func(_info): deaths[0] += 1)
	await _exit_ticks(p, 180)
	_check("高空离机真实落地造成严重伤且触发死亡/倒地链", p._last_vehicle_fall_damage >= 100.0 and deaths[0] > 0)
	_check("高空落地仅结算一次并清理pending", not p._vehicle_exit_pending)
	v.free()
	p.free()

	p = _exit_player()
	v = _exit_car("vehicle_heli_transport", p, 1.0, 0.0)
	v._flight["phase"] = 3
	v.velocity = Vector3(0.0, -20.0, 0.0)
	_check("低空高速下沉离机继承向下速度", v.exit(p) and p.velocity.y < -19.9)
	await _exit_ticks(p, 80)
	_check("低空下沉用峰速结算严重着地伤而非仅看高度", p._last_vehicle_fall_damage > 40.0 and not p._vehicle_exit_pending)
	v.free()
	p.free()

	p = _exit_player()
	p.downed_enabled = false
	var final_deaths := [0]
	p.get_attributes().died.connect(func(_info): final_deaths[0] += 1)
	p.get_attributes().health.set_health(10.0)
	v = _exit_car("vehicle_sedan", p, 0.02, 9.0)
	_check("低血高速离车经Health死亡链而非直接改血", v.exit(p) and final_deaths[0] == 1)
	_check("死亡重生后离车pending清理", not p._vehicle_exit_pending)
	await _exit_ticks(p, 20)
	_check("重生后没有离车二次处罚", final_deaths[0] == 1 and p._last_vehicle_fall_damage == 0.0)
	var previous_service := NetService.current
	var client := NetService.new()
	client.role = NetDefs.Role.CLIENT
	NetService.current = client
	hp = p.get_attributes().health.current_health
	_check("纯客户端载具创伤不结算血量", not VehicleCrew.apply_vehicle_trauma(p, 200.0)
		and is_equal_approx(hp, p.get_attributes().health.current_health))
	NetService.current = previous_service
	client.free()
	v.free()
	p.free()


func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2000.0, 2.0, 2000.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _physics_process(_delta: float) -> void:
	if _busy:
		return
	match _phase:
		0: _test_roles()
		1: _test_swap()
		2: _test_escape()
		3: _test_arc()
		4: _test_engineer()
		5: _test_turret()
		6: _test_spread()
		7: _test_autogun_eligible()
		8: _test_autogun_fire()
		9: _test_autogun_rate()
		10: _test_autogun_target()
		11: _test_autogun_damage()
		12: _test_autogun_building()
		_: _finish()


# ---------------------------------------------------------------- 角色权限（V-21）

func _test_roles() -> void:
	_busy = true
	var pk := _make("vehicle_pickup", Vector3(0.0, 0.4, 0.0))
	var d := _new_driver()
	var g := _new_driver()
	pk.enter(d, 0)
	pk.enter(g, 1)
	_check("权限 皮卡 0 号司机 / 1 号炮手", pk.role_of(d) == VehicleDefs.ROLE_DRIVER
		and pk.role_of(g) == VehicleDefs.ROLE_GUNNER)
	_check("权限 司机禁火、不能操挂点", not pk.can_fire(d) and not pk.can_operate_hardpoint(d))
	_check("权限 炮手能开火、能操挂点", pk.can_fire(g) and pk.can_operate_hardpoint(g))
	var sd := _make("vehicle_sedan", Vector3(10.0, 0.4, 0.0))
	var sp := _new_driver()
	sd.enter(sp, 1)
	_check("权限 轿车乘客能用手枪、不能操挂点", sd.role_of(sp) == VehicleDefs.ROLE_PASSENGER
		and sd.can_fire(sp) and not sd.can_operate_hardpoint(sp))
	var mo := _make("vehicle_moto", Vector3(20.0, 0.4, 0.0))
	var md := _new_driver()
	mo.enter(md, 0)
	_check("权限 摩托骑乘全员禁火", not mo.can_fire(md))
	_check("权限 只有装甲车 2 号 engineer 席能车内维修",
		VehicleDefs.seat_can("vehicle_apc", 2, VehicleDefs.CAP_REPAIR_INSIDE)
		and VehicleDefs.seat_role("vehicle_apc", 2) == VehicleDefs.ROLE_ENGINEER
		and not VehicleDefs.seat_can("vehicle_apc", 1, VehicleDefs.CAP_REPAIR_INSIDE)
		and not VehicleDefs.seat_can("vehicle_pickup", 1, VehicleDefs.CAP_REPAIR_INSIDE))
	_free([pk, sd, mo, d, g, sp, md])
	_next()


# ---------------------------------------------------------------- 换席（V-24）

func _test_swap() -> void:
	_busy = true
	var mgr := VehicleManager.new()
	var v := _make("vehicle_pickup", Vector3(0.0, 0.4, 40.0))
	var d := _new_driver()
	v.enter(d, 0)
	mgr._try_swap_seat(d, v)
	_check("换席 停车时司机→炮手", v.seat_of(d) == 1)
	mgr._try_swap_seat(d, v)
	_check("换席 炮手→司机", v.seat_of(d) == 0)
	var other := _new_driver()
	v.enter(other, 1)
	_check("换席 目标席有人被拒且回原座", not v.swap_seat(d, 1) and v.seat_of(d) == 0
		and d.is_riding())
	v.exit(other)
	d.input = Vector2(0.0, 1.0)
	for i in 90:
		await get_tree().physics_frame
	var held := v.seat_of(d)
	mgr._try_swap_seat(d, v)
	_check("换席 行驶中被拒（≥ %.1f m/s）" % VehicleManager.SEAT_SWAP_SPEED,
		v.speed() >= VehicleManager.SEAT_SWAP_SPEED and v.seat_of(d) == held)
	v.damage_part("engine", 9999.0)
	mgr._try_swap_seat(d, v)
	_check("换席 immobile 放宽速度门", v.is_immobile() and v.seat_of(d) != held)
	mgr.free()
	_free([v, d, other])
	_next()


# ---------------------------------------------------------------- 逃生（V-25）

func _test_escape() -> void:
	_busy = true
	var fresh := _make("vehicle_pickup", Vector3(0.0, 0.4, 80.0))
	var wheels := _make("vehicle_pickup", Vector3(10.0, 0.4, 80.0))
	for w in PartsScript.WHEELS:
		wheels.damage_part(str(w), 9999.0)
	_check("逃生 健康车不瘫、四轮全爆算瘫", not fresh.is_immobile() and wheels.is_immobile())
	var full := _make("vehicle_apc", Vector3(20.0, 0.4, 80.0))
	var crew: Array = []
	for i in full.seat_count():
		var m := _new_driver()
		full.enter(m, i)
		crew.append(m)
	full.damage_part("engine", 9999.0)
	var all_out := full.rider_count() == full.seat_count() and full.is_immobile()
	for m in crew:
		if not full.exit(m):
			all_out = false
	_check("逃生 满员瘫车全员可下车", all_out and full.rider_count() == 0)
	_free([fresh, wheels, full])
	_free(crew)
	_next()


# ---------------------------------------------------------------- 射界钳制（V-27）

func _test_arc() -> void:
	_busy = true
	var pk := _make("vehicle_pickup", Vector3(0.0, 0.4, 120.0))
	var bg := _make("vehicle_buggy", Vector3(10.0, 0.4, 120.0))
	var ap := _make("vehicle_apc", Vector3(20.0, 0.4, 120.0))
	_check("射界 皮卡 30° 不钳、120° 压到 70°",
		absf(_angle_of(pk.hardpoint_clamp_dir(_dir_at(30.0))) - 30.0) < 0.5
		and absf(_angle_of(pk.hardpoint_clamp_dir(_dir_at(120.0))) - 70.0) < 0.5
		and absf(_angle_of(pk.hardpoint_clamp_dir(_dir_at(-120.0))) + 70.0) < 0.5)
	_check("射界 越野固定朝车头", absf(_angle_of(bg.hardpoint_clamp_dir(_dir_at(90.0)))) < 0.5)
	_check("射界 装甲全回转不钳", absf(_angle_of(ap.hardpoint_clamp_dir(_dir_at(170.0))) - 170.0) < 0.5)
	var ag := AutoGunScript.new()
	_check("射界 自动副驾判据：皮卡 60° 在界内、100° 在界外",
		ag._in_arc(pk, _dir_at(60.0)) and not ag._in_arc(pk, _dir_at(100.0)))
	ag.free()
	_free([pk, bg, ap])
	_next()


# ---------------------------------------------------------------- 工程师席（V-22）

func _test_engineer() -> void:
	_busy = true
	var v := _make("vehicle_apc", Vector3(0.0, 0.4, 160.0))
	var drv := _crew_driver(0)
	var gun := _crew_driver(2)
	var eng := _crew_driver(2)
	v.enter(drv, 0)
	v.enter(gun, 1)
	v.enter(eng, 2)
	_check("工程师 只认 repair_inside 席", EngineerScript.is_engineer(v, eng)
		and not EngineerScript.is_engineer(v, gun) and not EngineerScript.is_engineer(v, drv))
	_check("工程师 健康车不修、不吃维修包", EngineerScript.pick_part(v) == ""
		and EngineerScript.repair_once(v, eng).is_empty() and EngineerScript.kits_of(eng) == 2)
	# 引擎 0.3 / 左前轮 0.6 → 先修引擎（ratio 最低）
	_hurt_to(v, "engine", 0.3)
	_hurt_to(v, "wheel_fl", 0.6)
	_check("工程师 优先修 ratio 最低的部件", EngineerScript.pick_part(v) == "engine")
	_check("工程师 炮手席不能车内修", EngineerScript.repair_once(v, gun).is_empty()
		and EngineerScript.kits_of(gun) == 2)
	var e0 := v.part_hp("engine")
	var res := EngineerScript.repair_once(v, eng)
	_check("工程师 修一次 = 吃 1 包 + 引擎 +%.0f" % VehicleDefs.REPAIR_KIT_HP,
		str(res.get("part", "")) == "engine" and EngineerScript.kits_of(eng) == 1
		and absf(v.part_hp("engine") - e0 - VehicleDefs.REPAIR_KIT_HP) < 0.01)
	# 瘫车先救腿：四轮全爆 + 挂点同为 0 → 先修轮子
	_heal_all(v)
	for w in PartsScript.WHEELS:
		v.damage_part(str(w), 9999.0)
	_hurt_to(v, "weapon_mount", 0.0)
	_check("工程师 瘫车先修轮子（平局按机动优先）", v.is_immobile()
		and EngineerScript.pick_part(v) == "wheel_fl")
	# 部件全满、总耐久没满 → 修总耐久
	_heal_all(v)
	v.apply_damage(100.0)
	var hp0 := v.hp
	_check("工程师 部件全满时修总耐久", EngineerScript.pick_part(v) == EngineerScript.TARGET_HP
		and not EngineerScript.repair_once(v, eng).is_empty()
		and absf(v.hp - hp0 - VehicleDefs.REPAIR_KIT_HP) < 0.01)
	_check("工程师 没有维修包被拒", EngineerScript.kits_of(eng) == 0
		and EngineerScript.refusal(v, eng) == "没有维修包")
	# 读条：车在开也不打断
	_heal_all(v)
	_hurt_to(v, "fuel_tank", 0.4)
	VehicleItems.add_to(eng.inventory, VehicleItems.repair_kit(), 2)
	var node := EngineerScript.new()
	add_child(node)
	var started: bool = node.start(eng)
	drv.input = Vector2(0.0, 1.0)
	var top := 0.0
	var frames := int(ceil((EngineerScript.REPAIR_TIME + 0.4) * 60.0))
	for i in frames:
		await get_tree().physics_frame
		top = maxf(top, absf(v.speed()))
	_check("工程师 读条 %.0fs 完成（行驶中不打断，最高 %.1f m/s）" % [EngineerScript.REPAIR_TIME, top],
		started and not node.is_busy(eng) and top > 1.0
		and EngineerScript.kits_of(eng) == 1 and v.part_ratio("fuel_tank") > 0.4 + 0.001)
	# 离开工程师席 → 读条中断，维修包不扣
	drv.input = Vector2.ZERO
	_hurt_to(v, "armor", 0.2)
	var restarted: bool = node.start(eng)
	await get_tree().physics_frame
	v.swap_seat(eng, 3)
	for i in 5:
		await get_tree().physics_frame
	_check("工程师 离席即中断且不扣包", restarted and not node.is_busy(eng)
		and EngineerScript.kits_of(eng) == 1)
	node.queue_free()
	_free([v, drv, gun, eng])
	_next()


# ---------------------------------------------------------------- 全回转炮塔（V-28）

func _test_turret() -> void:
	_busy = true
	var v := _make("vehicle_apc", Vector3(0.0, 0.4, 200.0))
	var pk := _make("vehicle_pickup", Vector3(20.0, 0.4, 200.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var t := TurretScript.turret_of(v)
	var probe := _dir_at(33.0)
	_check("炮塔 只有装甲车是全回转炮塔", t != null and TurretScript.turret_of(pk) == null
		and TurretScript.fire_dir(pk, probe).is_equal_approx(probe))
	if t == null:
		_free([v, pk])
		_next()
		return
	_check("炮塔 出厂朝车头", absf(wrapf(t.turret_yaw - v.heading(), -PI, PI)) < 0.01)
	var slew := float(t.slew_deg())
	TurretScript.aim_turret(v, _dir_at(90.0))
	for i in 30:
		await get_tree().physics_frame
	var half := rad_to_deg(t.turret_yaw)
	_check("炮塔 回转有上限（0.5s ≈ %.0f°，实测 %.1f°）" % [slew * 0.5, half],
		absf(half - slew * 0.5) < 4.0)
	for i in 60:
		await get_tree().physics_frame
	_check("炮塔 追到目标朝向", absf(rad_to_deg(t.turret_yaw) - 90.0) < 0.5
		and float(t.aim_error_deg()) < 0.5)
	# 车身转弯：炮塔保持世界朝向，Muzzle 局部角 = 世界朝向 - 车头
	var drv := _new_driver()
	var gun := _new_driver()
	v.enter(drv, 0)
	v.enter(gun, 1)
	var h0 := v.heading()
	var y0: float = t.turret_yaw
	drv.input = Vector2(1.0, 1.0)
	for i in 90:
		await get_tree().physics_frame
	drv.input = Vector2.ZERO
	var muzzle := TurretScript.muzzle_of(v)
	var dh := rad_to_deg(absf(wrapf(v.heading() - h0, -PI, PI)))
	_check("炮塔 车身转 %.0f° 时炮塔世界朝向不动" % dh, dh > 10.0
		and rad_to_deg(absf(wrapf(t.turret_yaw - y0, -PI, PI))) < 0.5
		and absf(wrapf(muzzle.rotation.y - (t.turret_yaw - v.heading()), -PI, PI)) < 0.02)
	# 弹道一致：准星指 0°，炮管在 90° → 子弹沿炮管飞
	v._hp_timer = 0.0
	var before := get_tree().get_nodes_in_group("bullets")
	var fired := v.try_fire_hardpoint(TurretScript.fire_dir(v, _dir_at(0.0)))
	var b := _new_bullet(before)
	var lim := deg_to_rad(v._build.resolve().scatter_hip) \
		* float(VehicleDefs.hardpoint_of("vehicle_apc").get("spread_mul", 1.0)) * 1.5 + 0.002
	var off := INF
	if b != null:
		off = absf(t.world_dir().signed_angle_to(b.get_direction(), Vector3.UP))
	_check("炮塔 子弹沿炮管方向飞（偏差 %.2f° ≤ 散布）" % rad_to_deg(off),
		fired and b != null and off <= lim
		and absf(wrapf(v.heading() + muzzle.rotation.y - t.turret_yaw, -PI, PI)) < 0.02)
	_free([v, pk, drv, gun])
	_next()


# ---------------------------------------------------------------- 散布曲线（V-29）

## 曲线：spread = scatter_hip × spread_mul × mount_spread_mult × override × (1 + 0.5·|v|/vmax)。
## 测法：固定随机种子，同一个 u 下实弹量子弹偏角 —— 偏角 = spread × (2u − 1)，
## 所以每个点都能和期望值精确比对，不靠统计。
## warn 档每发先吃一个 randf() 判卡壳，健康档手动补吃一个，让散布用的是同一个 u。
func _test_spread() -> void:
	_busy = true
	var id := "vehicle_pickup"
	var v := _make(id, Vector3(0.0, 0.4, 240.0))
	await get_tree().physics_frame
	var base := deg_to_rad(v._build.resolve().scatter_hip) \
		* float(VehicleDefs.hardpoint_of(id).get("spread_mul", 1.0))
	var jam := PartsScript.num("weapon_mount_jam_chance", id, 0.08)
	var s := _pick_seed(jam)
	var k := _k_of(s)
	var a0 := _shot_offset(v, s, false, 0.0)
	_check("散布 健康静止 = 基础 × 1.0（%.3f°）" % rad_to_deg(a0),
		base > 0.0 and absf(a0 - base * k) < 1e-4)
	v._speed = v.max_speed()
	var a1 := _shot_offset(v, s, false, 0.0)
	_check("散布 满速 = 基础 × 1.5（%.3f°）" % rad_to_deg(a1), absf(a1 - base * 1.5 * k) < 1e-4)
	v._speed = 0.0
	var a2 := _shot_offset(v, s, false, AutoGunScript.SPREAD_MUL)
	_check("散布 自动副驾 override × %.1f" % AutoGunScript.SPREAD_MUL,
		absf(a2 - base * AutoGunScript.SPREAD_MUL * k) < 1e-4)
	_hurt_to(v, "weapon_mount", 0.3)
	var wm := PartsScript.num("weapon_mount_warn_spread", id, 1.4)
	var a3 := _shot_offset(v, s, true, 0.0)
	_check("散布 挂点受损（warn）= 基础 × %.2f" % wm, DamageScript.mount_level(v) == 1
		and absf(wm - 1.4) < 0.001 and absf(a3 - base * wm * k) < 1e-4)
	v._speed = v.max_speed()
	var a4 := _shot_offset(v, s, true, 0.0)
	_check("散布 受损 × 满速 叠乘", absf(a4 - base * wm * 1.5 * k) < 1e-4)
	v._speed = 0.0
	_free([v])
	_next()


## 选一个种子：第一发 randf() 不触发卡壳，且第二发 |2u−1| > 0.5（偏角够大，比对有分辨率）
func _pick_seed(jam: float) -> int:
	for s in range(1, 2000):
		seed(s)
		var u1 := randf()
		var k := randf_range(-1.0, 1.0)
		if u1 >= jam + 0.02 and absf(k) > 0.5:
			return s
	return 1


func _k_of(s: int) -> float:
	seed(s)
	randf()
	return randf_range(-1.0, 1.0)


## 沿车头打一发，返回子弹相对车头的水平偏角（弧度，带符号）
func _shot_offset(v: Vehicle, s: int, jam_path: bool, override: float) -> float:
	v._hp_timer = 0.0
	var fwd := Vector3(sin(v.heading()), 0.0, cos(v.heading()))
	var before := get_tree().get_nodes_in_group("bullets")
	seed(s)
	if not jam_path:
		randf()
	if not v.try_fire_hardpoint(fwd, override):
		return INF
	var b := _new_bullet(before)
	if b == null:
		return INF
	return fwd.signed_angle_to(b.get_direction(), Vector3.UP)


# ---------------------------------------------------------------- 自动副驾（V-26）

## ② ③ ④ ⑤
func _test_autogun_eligible() -> void:
	_busy = true
	var ag := _new_autogun()
	var pk := _make("vehicle_pickup", Vector3(0.0, 0.4, 300.0))
	var empty := _make("vehicle_pickup", Vector3(15.0, 0.4, 300.0))
	var sd := _make("vehicle_sedan", Vector3(30.0, 0.4, 300.0))
	var d := _new_driver()
	var sdd := _new_driver()
	pk.enter(d, 0)
	sd.enter(sdd, 0)
	_check("副驾② 皮卡有司机、gunner 席空 → eligible", ag.eligible(pk))
	_check("副驾③ 空车不 eligible", not ag.eligible(empty))
	var g := _new_driver()
	pk.enter(g, 1)
	_check("副驾④ 有人坐上 gunner 席 → 不 eligible", not ag.eligible(pk))
	_check("副驾⑤ 轿车不 eligible", not ag.eligible(sd))
	ag.queue_free()
	_free([pk, empty, sd, d, sdd, g])
	_next()


## ① ⑥ + V-28 装甲车炮塔对准才开火
func _test_autogun_fire() -> void:
	_busy = true
	var ag := _new_autogun()
	var dt := get_physics_process_delta_time()
	var pk := _make("vehicle_pickup", Vector3(0.0, 0.4, 340.0))
	var d := _new_driver()
	pk.enter(d, 0)
	var foe := _enemy(pk.global_position + Vector3(0.0, 0.0, 20.0))
	await get_tree().physics_frame
	var a0 := pk.hardpoint_ammo()
	for i in 60:
		await get_tree().physics_frame
		ag._process(dt)
	_check("副驾① F2 关闭时不开火（弹药不减）", not ag.enabled and pk.hardpoint_ammo() == a0)
	ag.set_enabled(true)
	for i in 60:
		await get_tree().physics_frame
		ag._process(dt)
	var a1 := pk.hardpoint_ammo()
	_check("副驾  F2 打开、目标在车头 → 开火", a1 < a0 and ag.active_vehicles().has(pk))
	foe.global_position = pk.global_position + Vector3(0.0, 0.0, -20.0)
	for i in 60:
		await get_tree().physics_frame
		ag._process(dt)
	_check("副驾⑥ 目标在车尾（射界外）不开火", pk.hardpoint_ammo() == a1)
	_free([pk, d, foe])
	# V-28：装甲车目标在右后 120°，炮塔从 0° 转过去才开火
	var ap := _make("vehicle_apc", Vector3(300.0, 0.4, 340.0))
	var ad := _new_driver()
	ap.enter(ad, 0)
	var foe2 := _enemy(ap.global_position + _dir_at(120.0) * 20.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var t := TurretScript.turret_of(ap)
	var b0 := ap.hardpoint_ammo()
	await get_tree().physics_frame
	ag._process(dt)
	var first_hold := ap.hardpoint_ammo() == b0
	for i in 150:
		await get_tree().physics_frame
		ag._process(dt)
	_check("副驾  装甲车炮塔没对准不打、转到位后开火", t != null and first_hold
		and ap.hardpoint_ammo() < b0 and float(t.aim_error_deg()) < AutoGunScript.FIXED_CONE_DEG)
	ag.queue_free()
	_free([ap, ad, foe2])
	_next()


## ⑦ 相同时长内发弹数 ≈ 手动 × 0.6
func _test_autogun_rate() -> void:
	_busy = true
	var dt := get_physics_process_delta_time()
	var frames := 180
	var man := _make("vehicle_pickup", Vector3(0.0, 0.4, 400.0))
	var md := _new_driver()
	var mg := _new_driver()
	man.enter(md, 0)
	man.enter(mg, 1)
	await get_tree().physics_frame
	var fwd := Vector3(sin(man.heading()), 0.0, cos(man.heading()))
	var m0 := man.hardpoint_ammo()
	for i in frames:
		await get_tree().physics_frame
		man.try_fire_hardpoint(fwd)
	var manual := m0 - man.hardpoint_ammo()
	_free([man, md, mg])
	await get_tree().physics_frame
	var ag := _new_autogun()
	ag.set_enabled(true)
	var au := _make("vehicle_pickup", Vector3(200.0, 0.4, 400.0))
	var ad := _new_driver()
	au.enter(ad, 0)
	var foe := _enemy(au.global_position + Vector3(0.0, 0.0, 20.0))
	await get_tree().physics_frame
	var u0 := au.hardpoint_ammo()
	for i in frames:
		await get_tree().physics_frame
		ag._process(dt)
	var auto := u0 - au.hardpoint_ammo()
	var ratio := float(auto) / maxf(float(manual), 1.0)
	_check("副驾⑦ 发弹数 ≈ 手动 × %.1f（手动 %d / 自动 %d = %.2f）" % [
		AutoGunScript.RPM_MUL, manual, auto, ratio],
		manual > 5 and absf(ratio - AutoGunScript.RPM_MUL) <= 0.1)
	ag.queue_free()
	_free([au, ad, foe])
	_next()


## ⑧ 多个敌人：选最近且可见的那个（墙后的更近也不选，友军不选）
func _test_autogun_target() -> void:
	_busy = true
	var ag := _new_autogun()
	var o := Vector3(0.0, 0.4, 500.0)
	var pk := _make("vehicle_pickup", o)
	var d := _new_driver()
	pk.enter(d, 0)
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(6.0, 4.0, 0.5)
	cs.shape = bx
	wall.add_child(cs)
	wall.collision_layer = 1
	add_child(wall)
	wall.global_position = o + Vector3(0.0, 1.5, 4.0)
	var friend := Node3D.new()
	add_child(friend)
	friend.add_to_group("faction_%s" % FactionDefs.ALLY)
	friend.global_position = o + Vector3(1.0, 0.0, 2.0)
	var hidden := _enemy(o + Vector3(0.0, 0.0, 8.0))
	var mid := _enemy(o + Vector3(-12.0, 0.0, 12.0))
	var far := _enemy(o + Vector3(25.0, 0.0, 20.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var pick := ag._pick_target(pk)
	_check("副驾⑧ 选最近且可见的敌人（跳过墙后 / 友军）", pick == mid)
	mid.remove_from_group("faction_%s" % FactionDefs.ENEMY)
	# pickup 的硬点武器是 RPD（27.6m）；far 在 32m，子弹会在目标前按射程销毁，
	# 所以自动副驾必须不选它。
	_check("副驾⑧ 超出硬点武器射程的目标不选", ag._pick_target(pk) == null)
	var near := _enemy(o + Vector3(10.0, 0.0, 10.0))
	_check("副驾⑧ 射程内仍有可见敌人 → 选最近的 near", ag._pick_target(pk) == near)
	ag.queue_free()
	_free([pk, d, wall, friend, hidden, mid, far, near])
	_next()


## ⑨ 自动副驾实弹伤害：枪口在 2m 高，必须带俯仰打到靶子的胸口；
## 只平射会从 1.3m 高的靶子头顶飞过，这是"自动命中但不掉血"的复现。
func _test_autogun_damage() -> void:
	_busy = true
	var ag := _new_autogun()
	var dt := get_physics_process_delta_time()
	var pk := _make("vehicle_pickup", Vector3(600.0, 0.4, 340.0))
	var d := _new_driver()
	d.add_to_group("faction_%s" % FactionDefs.ALLY)
	pk.enter(d, 0)
	var target := TARGET_SCENE.instantiate() as Shootable
	target.auto_respawn = false
	add_child(target)
	target.global_position = pk.global_position + Vector3(0.0, 0.0, 20.0)
	target.add_to_group("faction_%s" % FactionDefs.ENEMY)
	await get_tree().physics_frame
	await get_tree().physics_frame
	ag.set_enabled(true)
	var hp0 := target.health
	for i in 120:
		await get_tree().physics_frame
		ag._process(dt)
	_check("副驾⑨ 自动开火能打掉真实靶子的血", target.health < hp0)
	_check("副驾⑨ 靶子在硬点射程内", pk.global_position.distance_to(target.global_position) < 27.6)
	ag.queue_free()
	_free([pk, d, target])
	_next()


## ⑩ 建筑/炮塔：同一套自动副驾实弹，确认敌方装置也会掉血。
func _test_autogun_building() -> void:
	_busy = true
	var ag := _new_autogun()
	var dt := get_physics_process_delta_time()
	var pk := _make("vehicle_pickup", Vector3(900.0, 0.4, 340.0))
	var d := _new_driver()
	d.add_to_group("faction_%s" % FactionDefs.ALLY)
	pk.enter(d, 0)
	var building := DEFENSE_SCENE.instantiate() as RustDefense
	building.kind = "turret"
	add_child(building)
	building.global_position = pk.global_position + Vector3(0.0, 0.0, 20.0)
	building.add_to_group("faction_%s" % FactionDefs.ENEMY)
	await get_tree().physics_frame
	await get_tree().physics_frame
	ag.set_enabled(true)
	var hp0 := building.hp
	for i in 240:
		await get_tree().physics_frame
		ag._process(dt)
	_check("副驾⑩ 自动开火能打掉建筑/炮塔的血", building.hp < hp0)
	ag.queue_free()
	_free([pk, d, building])
	_next()


# ---------------------------------------------------------------- 工具

func _next() -> void:
	_phase += 1
	_busy = false


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load(VEHICLE_SCENE) as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


func _new_driver() -> TestDriver:
	var d := TestDriver.new()
	add_child(d)
	return d


func _crew_driver(kits: int) -> CrewDriver:
	var d := CrewDriver.new()
	d.inventory = Inventory.new(6, 3)
	if kits > 0:
		VehicleItems.add_to(d.inventory, VehicleItems.repair_kit(), kits)
	add_child(d)
	return d


## 自动副驾：挂进树（找候选要 get_tree），但关掉它自己的 _process，由测试逐帧手动推
func _new_autogun() -> AutoGunScript:
	var ag := AutoGunScript.new()
	add_child(ag)
	ag.set_process(false)
	return ag


## 敌人替身：普通 Node3D（不带碰撞，免得挡住自己的视线射线）+ 阵营组
func _enemy(pos: Vector3) -> Node3D:
	var n := Node3D.new()
	add_child(n)
	n.add_to_group("faction_%s" % FactionDefs.ENEMY)
	n.global_position = pos
	return n


func _new_bullet(before: Array) -> Node:
	var out: Node = null
	for b in get_tree().get_nodes_in_group("bullets"):
		if not before.has(b):
			out = b
	return out


## 把部件打到指定 ratio（bleed = 0，不溢流进 hull）
func _hurt_to(v: Vehicle, part: String, ratio: float) -> void:
	var mx := float(v.parts_max.get(part, 0.0))
	var cut := v.part_hp(part) - mx * ratio
	if cut > 0.0:
		v.damage_part(part, cut)


func _heal_all(v: Vehicle) -> void:
	for k in v.parts.keys():
		v.repair_part(str(k), 99999.0)


func _free(nodes: Array) -> void:
	for n in nodes:
		if n != null and is_instance_valid(n):
			n.queue_free()


func _dir_at(deg: float) -> Vector3:
	var a := deg_to_rad(deg)
	return Vector3(sin(a), 0.0, cos(a))


func _angle_of(dir: Vector3) -> float:
	return rad_to_deg(atan2(dir.x, dir.z))


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	_busy = true
	if _bad == 0:
		print("[crew] 全部通过  断言=%d  失败项=0" % _n)
	else:
		print("[crew] 有失败项  断言=%d  失败项=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
