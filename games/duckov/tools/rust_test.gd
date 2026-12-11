extends Node3D
## 锈潮四类单位自检（文档 §1-§5 + 锈行者策划案）：在一块平地上把感知 / 状态机 /
## 部件伤害 / 纠缠打断跑一遍。
## 用法: godot --headless --path <proj> res://games/duckov/tools/rust_test.tscn
##
## 它不依赖 Player（车用 tools/test_driver.gd 的替身驾驶员），所以角色脚本在改动中
## 也不会挡住锈潮的回归测试。
##
## 检查的核心是三条约束：
##   C（一切定位基于噪音，不基于视线）—— 用 POI 过期测
##   B（敌人不追活人）—— 用啃食者听到枪声也不掉头测
##   §5.3（屠夫拆部件不拆车）—— 用掀车后 max_speed 下降测
## 另外一组测"数值编辑器能盖住基线"：往 rust.tres 的 by_key 里写值 →
## RustTuning.apply() → RustDefs 立刻读出来；清掉 → 回到策划案基线。

const SETTLE := 20
## 枪口离地高度（实测 M4 约 0.78 m）：枪线从这一点出发，指向瞄准点
const MUZZLE_HEIGHT := 0.78
## S1 分区布局表（当前图：同心环那张）。分区自检拿它验结构；
## 圆心站不站得住交给 `tools/rust_zone_scan.gd`
const ZONE_LAYOUT := "res://games/duckov/data/rust_zones_world.tres"
const LEVEL_MAP := "res://games/duckov/data/level_map.tres"
## 分区行为自检自己搭的两个小分区：真实那四个中心离出生点 400 m，不适合在这块平地上跑
const TEST_ZONE_A := "t_zone_a"
const TEST_ZONE_B := "t_city"

## 测试替身：只提供 on_bite 需要的 add_rust，用来验证"咬中 = 加锈蚀"这条线
class StubTarget extends Node3D:
	var rust_got := 0.0

	func add_rust(amount: float) -> float:
		rust_got += amount
		return rust_got


## 锈行者的纠缠目标：得带一把"正在换弹的枪"，才能验到打断那条线
class StubGun extends Node:
	var reloading := true
	var cancelled := false

	func is_reloading() -> bool:
		return reloading

	func cancel_reload() -> bool:
		cancelled = true
		reloading = false
		return true


class StubVictim extends Node3D:
	var rust_got := 0.0
	var gun: StubGun = null

	func add_rust(amount: float) -> float:
		rust_got += amount
		return rust_got

	func get_weapon() -> Node:
		return gun

	func get_attributes() -> Node:
		return null


## S7 自检用的替身人：核心只要求携带者有 `get_attributes()`，属性节点有
## `health_ratio()` 和 `died` 信号；炮塔打人也走同一条 `take_damage`。
class StubBody extends Node:
	signal died(info: DamageInfo)
	const MAX_HP := 1000.0

	var hits := 0
	var hp := MAX_HP

	func health_ratio() -> float:
		return maxf(hp, 0.0) / MAX_HP

	func take_damage(info: DamageInfo) -> void:
		hits += 1
		hp -= info.damage_value
		if hp <= 0.0:
			died.emit(info)


class StubRunner extends Node3D:
	var body: StubBody = null

	func get_attributes() -> Node:
		return body


var _bad := 0
var _lines: Array[String] = []
## S4 自检用：记一下 `RustProducer.producer_destroyed` 信号到底发没发
var _s4_destroyed := false
## S7 自检用：记一下 `RustCore.core_destroyed` 信号到底发没发
var _s7_core_down := false


func _ready() -> void:
	_build_ground()
	print("[rust] 锈潮敌人系统自检（平地 / 替身驾驶员）")
	await _wait(SETTLE)
	await _test_swarm()
	await _test_swarm_expire()
	await _test_gnawer()
	await _test_butcher()
	await _test_husk()
	await _test_husk_crawl()
	await _test_kill()
	_test_rust()
	_test_s3()
	_test_tuning()
	await _test_s5()
	await _test_s6()
	await _test_zones()
	await _test_s4()
	await _test_s7()
	await _test_fog()
	await _test_wire()
	await _test_fog_view()
	_finish()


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


# ---------------------------------------------------------------- 蜂群

func _test_swarm() -> void:
	NoiseBus.clear()
	var s := _spawn_swarm(Vector3(0.0, 0.5, 0.0), 200.0)
	await _wait(10)
	_check("蜂群 一簇 8~12 只（§3.2）", s.unit_count() >= 8 and s.unit_count() <= 12,
		"%d 只" % s.unit_count())
	# 步行：震动 3×1.0 + 热源 1×1.0 = 4 分。低于汇聚线 7，只该到警戒
	NoiseBus.clear()
	NoiseBus.emit("walk", Vector3(0.0, 0.0, 15.0), "test")
	await _wait(45)
	_check("蜂群 步行只到警戒（4 分 < 汇聚 7 分）", s.state == Swarm.St.ALERT, s.state_name())
	# 奔跑：6×1.0 + 2×1.0 = 8 分 → 全簇扑上来
	NoiseBus.clear()
	var src := Vector3(0.0, 0.0, 25.0)
	NoiseBus.emit("run", src, "test")
	await _wait(45)
	var d0 := s.global_position.distance_to(src)
	_check("蜂群 奔跑触发汇聚（8 分 ≥ 7）", s.state == Swarm.St.CONVERGE, s.state_name())
	await _wait(120)
	var d1 := s.global_position.distance_to(src)
	_check("蜂群 汇聚后朝声源靠近", d1 < d0 - 2.0, "%.1f → %.1f m" % [d0, d1])
	s.queue_free()


## 约束 C：它追的是位置不是人。POI 过期 → 扑空 → 转搜索
func _test_swarm_expire() -> void:
	NoiseBus.clear()
	var s := _spawn_swarm(Vector3(60.0, 0.5, 0.0), 200.0)
	await _wait(10)
	# 手工发一个只活 2 s 的强声源（衰减时长是可调项，这里压短好让测试跑得快）
	NoiseBus.emit_raw(Vector3(60.0, 0.0, 25.0), 20.0, 8.0, 0.0, 35.0, 2.0, "test")
	await _wait(45)
	var saw_converge := s.state == Swarm.St.CONVERGE
	await _wait(80)
	var now := s.state
	_check("蜂群 POI 过期后扑空转搜索（约束 C）",
		saw_converge and (now == Swarm.St.SEARCH or now == Swarm.St.LOST or now == Swarm.St.PATROL),
		"汇聚=%s 之后=%s" % [str(saw_converge), s.state_name()])
	s.queue_free()


# ---------------------------------------------------------------- 啃食者

func _test_gnawer() -> void:
	NoiseBus.clear()
	var wreck := _spawn_wreck(Vector3(0.0, 0.0, 80.0))
	var g := _spawn_gnawer(Vector3(0.0, 0.5, 60.0), 200.0)
	# 在它正前方 10 m 开枪（步枪半径 150 m，它绝对听得见），但它权重全 0（§2.4）：
	# 活人根本不进它的目标表（§4.3）
	var z0 := g.global_position.z
	for _i in 12:
		NoiseBus.emit("rifle", Vector3(0.0, 0.0, 50.0), "player")
		await _wait(15)
	_check("啃食者 听到枪声也不追活人（约束 B / §4.3）", g.global_position.z > z0 + 1.0,
		"z %.1f → %.1f（枪声在 z=50，残骸在 z=80）" % [z0, g.global_position.z])
	_check("啃食者 锁的是残骸", g.state == Gnawer.St.APPROACH or g.state == Gnawer.St.DISMANTLE,
		g.state_name())
	# 拆解耗时 = 玩家抢回装备的窗口（§4.2 / §12.2）：残骸 30 s、尸体 45 s。
	# 用 time_scale 把这段模拟快进过去，POI 用的是真实时间，不受影响。
	Engine.time_scale = 8.0
	await _wait(330)
	Engine.time_scale = 1.0
	_check("啃食者 拆解完成 → 装备转手（§4.4 状态 3）", wreck.taken, g.state_name())
	g.queue_free()


# ---------------------------------------------------------------- 屠夫

func _test_butcher() -> void:
	NoiseBus.clear()
	# (1) 开车 = 震动 12×1.5 + 热源 10×3.0 + 无线电 1×0.3 = 48.3 分，远超锁定线 20
	var car := _spawn_car("vehicle_sedan", Vector3(0.0, 0.4, 60.0))
	var driver := _new_driver()
	car.enter(driver, 0)
	driver.input = Vector2(0.0, 1.0)
	var b := _spawn_butcher(Vector3(0.0, 0.5, 0.0), 300.0)
	await _wait(160)
	_check("屠夫 锁定行驶中的车（48 分 ≥ 锁定线 20 / §2.4）",
		b.state == Butcher.St.CHASE and b.poi_score() >= 20.0,
		"%s poi=%.1f" % [b.state_name(), b.poi_score()])
	# (2) 掀车：停着的车照样被掀（§5.3）—— 它拆部件，不直接摧毁载具
	var parked := _spawn_car("vehicle_sedan", Vector3(0.0, 0.4, -60.0))
	var b2 := _spawn_butcher(Vector3(0.0, 0.5, -57.5), 300.0)
	# V-11 之后部件集从 3 个扩到 8 个（hull / engine / fuel_tank / armor / 轮×4），
	# 屠夫是随机打部件的：只盯 tire/engine/armor 三个键会随机翻车（打到油箱/轮子就误判）。
	# 改成"任一部件掉了血"—— 语义没变（掀的是部件、不是直接摧毁），但不再靠运气。
	var before := {}
	for k in parked.parts:
		before[k] = float(parked.parts[k])
	await _wait(200)
	var dented := false
	for k in before:
		if float(parked.parts.get(k, 0.0)) < float(before[k]):
			dented = true
			break
	_check("屠夫 掀车打的是部件不是车体（§5.3）",
		b2.flip_count >= 1 and dented and not parked.destroyed,
		"掀了 %d 次，最后打到 %s" % [b2.flip_count, b2.last_part_hit])
	# (3) 部件失效的后果
	# 先把刚才掀出来的损伤修回去，这样量到的才是"部件从完好到失效"的落差
	parked.repair_part("tire", 9999.0)
	parked.repair_part("engine", 9999.0)
	parked.repair_part("armor", 9999.0)
	var base_speed := parked.max_speed()
	parked.damage_part("tire", 9999.0)
	var after_tire := parked.max_speed()
	_check("部件 轮胎废 → 极速掉到 45%（§5.3）",
		parked.is_part_dead("tire") and absf(after_tire
			- base_speed * VehicleParts.num("tire_speed_mult", parked.def_id)) < 0.01,
		"%.2f → %.2f m/s" % [base_speed, after_tire])
	parked.damage_part("engine", 9999.0)
	var after_engine := parked.max_speed()
	_check("部件 引擎废 → 极速再打七折",
		absf(after_engine - base_speed * VehicleParts.num("tire_speed_mult", parked.def_id)
			* VehicleParts.num("engine_speed_mult", parked.def_id)) < 0.01,
		"%.2f → %.2f m/s" % [after_tire, after_engine])
	parked.hp = 100.0
	parked.damage_part("armor", 9999.0)
	parked.apply_damage(10.0)
	_check("部件 装甲废 → 车体扛伤变差（×1.8）", absf(parked.hp - 82.0) < 0.01,
		"打 10 点掉了 %.1f" % (100.0 - parked.hp))
	# (4) 分区上限：越界即放弃（§5.4-1）
	var b3 := _spawn_butcher(Vector3(40.0, 0.5, 0.0), 10.0)
	await _wait(120)
	_check("屠夫 分区外的声音听不见（§5.4-1）", b3.state == Butcher.St.PATROL, b3.state_name())
	driver.input = Vector2.ZERO


# ---------------------------------------------------------------- 死亡 / 锈蚀

## 锈行者（锈行者策划案 §3-§5）：感知的两条过滤器 + 纠缠打断换弹
func _test_husk() -> void:
	NoiseBus.clear()
	var h := _spawn_husk(Vector3(0.0, 0.5, 0.0), 200.0)
	await _wait(10)
	# (1) 热源上限：行驶的车 heat 10 > 上限 6，直接丢掉 —— 车只属于屠夫
	NoiseBus.clear()
	NoiseBus.emit("vehicle_move", Vector3(0.0, 0.0, 25.0), "car")
	await _wait(30)
	_check("锈行者 高热源 POI 直接丢弃（车 heat 10 > 上限 6）",
		h.state == Husk.St.WANDER, h.state_name())
	# (2) 只响一次不盯上：hits_needed = 3（连续刷新 ≈ 2.5 s）
	NoiseBus.clear()
	NoiseBus.emit("walk", Vector3(0.0, 0.0, 12.0), "player")
	await _wait(20)
	_check("锈行者 单次信号不盯上（连续刷新 1 次 < 3）",
		h.state == Husk.St.WANDER, h.state_name())
	# (3) 连续刷够：停下来做事的人形信号才会被盯上
	for _i in 4:
		NoiseBus.emit("walk", Vector3(0.0, 0.0, 12.0), "player")
		await _wait(8)
	_check("锈行者 连续刷新够次数后盯上（§4.2）",
		h.state == Husk.St.NOTICE or h.state == Husk.St.FOLLOW, h.state_name())
	# (4) 纠缠：替身摆在 3.4 m（落在扑击距离 3.5 之内）
	var victim := StubVictim.new()
	victim.gun = StubGun.new()
	add_child(victim)
	victim.global_position = Vector3(0.0, 0.5, 3.4)
	victim.add_to_group("player")
	for _i in 10:
		NoiseBus.emit("walk", Vector3(0.0, 0.0, 12.0), "player")
		await _wait(14)
	_check("锈行者 扑击命中后抓人（§3.2）", h.grab_count >= 1,
		"扑 %d 次 抓 %d 次 状态=%s" % [h.lunge_count, h.grab_count, h.state_name()])
	_check("锈行者 纠缠附加锈蚀（+10 / 次）", victim.rust_got >= 10.0,
		"锈蚀 %.1f" % victim.rust_got)
	_check("锈行者 纠缠打断换弹（§5）", victim.gun.cancelled, str(victim.gun.cancelled))
	victim.remove_from_group("player")
	victim.queue_free()
	h.queue_free()


## 断腿：血线掉到 35% 以下转爬行（§3.2）。爬行单位照样会抓，只是慢。
func _test_husk_crawl() -> void:
	var h := _spawn_husk(Vector3(-120.0, 0.5, 0.0), 200.0)
	var info := DamageInfo.new()
	info.damage_value = RustDefs.num("husk", "hp") * 0.7
	h.hurt(info)
	await _wait(2)
	_check("锈行者 血线 35% 以下断腿爬行（§3.2）", h.is_crawling(),
		"hp=%.0f / %.0f" % [h.hp, h.max_hp])
	h.queue_free()

func _test_kill() -> void:
	NoiseBus.clear()
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	var b := _spawn_butcher(Vector3(-40.0, 0.5, 0.0), 200.0)
	b.hurt(info)
	_check("屠夫 可以被打死", not b.alive)
	var g := _spawn_gnawer(Vector3(-60.0, 0.5, 0.0), 200.0)
	g.hurt(info)
	_check("啃食者 可以被打死", not g.alive)
	var s := _spawn_swarm(Vector3(-80.0, 0.5, 0.0), 200.0)
	await _wait(4)
	for u in s.units().duplicate():
		(u as SwarmUnit).hurt(info)
	await _wait(4)
	_check("蜂群 打光一簇才算清掉（§11.1）", not s.alive, "%d 只" % s.unit_count())
	# 独立实体：个体挂在世界里（不是簇脑的子节点），可以一只一只打死
	var s2 := _spawn_swarm(Vector3(-90.0, 0.5, 0.0), 200.0)
	await _wait(4)
	var before := s2.unit_count()
	var one: SwarmUnit = s2.units()[0]
	_check("蜂群 个体是独立实体（不挂在簇脑下）",
		one.get_parent() == s2.get_parent(), str(one.get_parent().name))
	one.hurt(info)
	# 个体死亡后 0.35 s 才 queue_free（swarm_unit._die）：_wait 数的是物理帧，
	# 2 帧只有 0.03 s，等不到它出树。给 30 帧（0.5 s）留余量。
	await _wait(30)
	_check("蜂群 单只可以单独被打死",
		s2.unit_count() == before - 1 and not is_instance_valid(one),
		"%d → %d 只" % [before, s2.unit_count()])
	_check("蜂群 只死一只，簇还在", s2.alive, "剩 %d 只" % s2.unit_count())
	# 弹道：枪线是真 3D 的 —— 枪口(0.78 m) 指向命中盒中心，命中盒按模型本体包
	# 就够（0.42 m），不用为了迁就水平弹道撑到 0.85 m。
	var u0 := s2.units()[0] as Node3D
	var space := get_world_3d().direct_space_state
	var muzzle := u0.global_position + Vector3(0.0, MUZZLE_HEIGHT, -6.0)
	var center := u0.global_position + Vector3(0.0, SwarmUnit.HIT_HEIGHT * 0.5, 0.0)
	var line := (center - muzzle).normalized()
	var q := PhysicsRayQueryParameters3D.create(
		muzzle, muzzle + line * 12.0, (1 << 0) | (1 << 3))
	q.collide_with_bodies = true
	q.collide_with_areas = true
	var hit := space.intersect_ray(q)
	var ok := false
	if not hit.is_empty():
		var col := hit["collider"] as Node
		ok = col != null and col.get_parent() is SwarmUnit
	_check("蜂群 贴地的虫吃得到 3D 枪线（枪口 %.2f m / 命中盒 %.2f m）"
		% [MUZZLE_HEIGHT, SwarmUnit.HIT_HEIGHT], ok,
		"命中 %s" % (str((hit["collider"] as Node).get_parent().name) if not hit.is_empty() else "无"))
	var horiz := Vector2(line.x, line.z).length()
	var pitch := rad_to_deg(atan2(-line.y, maxf(horiz, 0.0001)))
	_check("蜂群 枪线带俯仰（不再水平飞过头顶）", line.y < -0.01,
		"俯角 %.1f°" % pitch)
	_check("蜂群 命中盒按模型本体包（不再为水平弹道撑高）",
		SwarmUnit.HIT_HEIGHT <= 0.5, "%.2f m" % SwarmUnit.HIT_HEIGHT)


func _test_rust() -> void:
	var stub := StubTarget.new()
	add_child(stub)
	var s := _spawn_swarm(Vector3(-100.0, 0.5, 0.0), 200.0)
	s.on_bite(stub, 4.0, 6.0)
	_check("蜂群 咬中附加锈蚀而不是掉血（§3.4）", absf(stub.rust_got - 6.0) < 0.001,
		"锈蚀 +%.1f" % stub.rust_got)
	var attrs := AttributesComponent.new()
	add_child(attrs)
	var got := attrs.add_rust(10.0)
	_check("锈蚀 记在属性组件上（0~100）", absf(got - 10.0) < 0.001 and absf(attrs.rust - 10.0) < 0.001,
		"rust=%.1f" % attrs.rust)


# ---------------------------------------------------------------- 锈蚀下游（S3）

## S3 把"只被写的 rust"接成卡壳 / 噪音放大 / 维修费三条下游（移植说明 §8）。
func _test_s3() -> void:
	_test_s3_numbers()
	_test_s3_noise()
	_test_s3_chain()
	await _test_s3_jam()
	_test_s3_tuning()
	_test_s3_switch()


func _test_s3_numbers() -> void:
	var jm := RustDefs.num("rust_downstream", "jam_max", 0.30)
	_check("S3 好枪不该卡（rust=0 → 卡壳率 0）",
		RustRepair.jam_chance(0.0, 0.0) <= 0.0001,
		"%.3f" % RustRepair.jam_chance(0.0, 0.0))
	var full := RustRepair.jam_chance(1.0, 0.0)
	_check("S3 rust=100 卡壳率 = jam_max", absf(full - jm) < 0.0001,
		"%.3f vs %.3f" % [full, jm])
	# 雾项是 S2 的输入：S2 没落地时恒 0，落地后按 fog_jam 叠
	var fogged := RustRepair.jam_chance(0.0, 1.0)
	_check("S3 雾浓度 1.0 叠 fog_jam 的卡壳",
		absf(fogged - RustDefs.num("rust_downstream", "fog_jam", 0.15)) < 0.0001,
		"%.3f" % fogged)

	var attrs := AttributesComponent.new()
	add_child(attrs)
	attrs.add_rust(200.0)
	var after := attrs.clear_rust(25.0)
	var floored := attrs.clear_rust(9999.0)
	_check("S3 clear_rust 可清除且不为负（§14-6）",
		absf(after - 75.0) < 0.001 and floored <= 0.0001,
		"100 → %.1f → %.1f" % [after, floored])
	attrs.queue_free()

	# 维修费：随耐久缺失单调上升，修满 = 0（§3.3，本步只出数不收钱）
	var c_full := RustRepair.cost_of(1.0, 0.0, 1000)
	var c_half := RustRepair.cost_of(0.5, 0.0, 1000)
	var c_broken := RustRepair.cost_of(0.0, 0.0, 1000)
	var c_rusty := RustRepair.cost_of(0.5, 1.0, 1000)
	_check("S3 维修费 随耐久缺失单调上升 / 修满 = 0 / 锈蚀加价",
		c_full == 0 and c_half > c_full and c_broken > c_half and c_rusty > c_half,
		"满=%d 半=%d 空=%d 锈满半=%d" % [c_full, c_half, c_broken, c_rusty])


func _test_s3_noise() -> void:
	var mult := RustDefs.num("rust_downstream", "noise_rust_mult", 0.8)
	_check("S3 噪音倍率 锈蚀满 = 1 + noise_rust_mult",
		absf(RustRepair.noise_scale(1.0) - (1.0 + mult)) < 0.0001,
		"%.2f" % RustRepair.noise_scale(1.0))
	NoiseBus.clear()
	NoiseBus.emit("run", Vector3(0.0, 0.0, 0.0), "s3-base")
	var base := NoiseBus.best(Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0))
	NoiseBus.clear()
	NoiseBus.emit("run", Vector3(400.0, 0.0, 0.0), "s3-rust", RustRepair.noise_scale(1.0))
	var loud := NoiseBus.best(Vector3(400.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0))
	var bs := float(base.get("shake", 0.0))
	var ls := float(loud.get("shake", 0.0))
	var br := float(base.get("radius", 0.0))
	var lr := float(loud.get("radius", 0.0))
	_check("S3 锈蚀满 走路更响（shake × 倍率）",
		bs > 0.0 and absf(ls - bs * (1.0 + mult)) < 0.001, "%.2f → %.2f" % [bs, ls])
	_check("S3 放大只动强度不动半径（更响 ≠ 传更远）",
		br > 0.0 and absf(lr - br) < 0.001, "%.0f m → %.0f m" % [br, lr])
	NoiseBus.clear()


## §3.4 的闭环：被咬 → 锈蚀 → 走路更响 → 更大的 POI → 更多蜂群 → 被咬更多。
func _test_s3_chain() -> void:
	var attrs := AttributesComponent.new()
	add_child(attrs)
	var before := RustRepair.noise_scale(attrs.rust_ratio())
	attrs.add_rust(RustDefs.num("swarm", "bite_rust", 6.0))
	var after := RustRepair.noise_scale(attrs.rust_ratio())
	_check("S3 咬一口 → 锈蚀 → 更响（§3.4 闭环）",
		absf(attrs.rust - 6.0) < 0.001 and after > before,
		"rust=%.0f  %.2f → %.2f" % [attrs.rust, before, after])
	attrs.queue_free()


## 真开一枪验卡壳：不耗弹 + 啃一次武器耐久。
func _test_s3_jam() -> void:
	var w := (_scene("weapon") as PackedScene).instantiate() as Weapon
	if w == null:
		_check("S3 卡壳 需要 weapon.tscn", false, "实例化失败")
		return
	add_child(w)
	await _wait(2)
	var inv := InventoryComponent.new()
	add_child(inv)
	var attrs := AttributesComponent.new()
	add_child(attrs)
	inv.attributes = attrs
	w.set_inventory(inv)
	# 塞一把有耐久的枪进主武器槽，卡壳才有耐久可啃
	var wd := WeaponRegistry.weapon_by_id("m4")
	var idata := ItemRegistry.item_for_weapon(wd)
	if idata != null:
		# 今天 `data/items/weapon/*.tres` 的 max_durability 全是 0（枪没有耐久概念），
		# 所以这里复制一份物品数据给它补上，才能验到"卡壳啃耐久"这条线本身。
		# 等枪械耐久真正配进表，这一句就可以删掉，断言不变。
		var durable := idata.duplicate() as ItemData
		durable.max_durability = 100.0
		var stack := ItemStack.new(durable, 1)
		inv.equipment.equip(ItemDefs.EquipSlot.PRIMARY, stack)
		w.setup_from_equipment(inv.equipment)
	await _wait(2)
	var st := w.current_stack()
	if st == null or st.data == null or st.data.max_durability <= 0.0:
		_check("S3 卡壳 需要装备槽上的带耐久武器", false, "没拿到武器堆")
		w.queue_free()
		return

	var t := RustTuning.table()
	var saved: Variant = t.by_key.get("rust_downstream", {})
	t.by_key["rust_downstream"] = {"jam_max": 1.0}
	RustTuning.apply()
	attrs.add_rust(100.0)
	w._mag = 10
	var mag_before := w.get_ammo()
	var dur_before := st.durability
	w._fire()
	var dur_after := st.durability
	_check("S3 卡壳 不耗弹（与空仓区分开）", w.get_ammo() == mag_before,
		"%d → %d" % [mag_before, w.get_ammo()])
	var wear := RustDefs.num("rust_downstream", "rust_wear", 2.0)
	_check("S3 卡壳 啃一次武器耐久（锈蚀咬的是枪机）",
		absf((dur_before - dur_after) - wear) < 0.001,
		"耐久 %.1f → %.1f" % [dur_before, dur_after])
	_check("S3 卡壳 硬直比空仓长（卡壳要够烦）",
		RustRepair.jam_cooldown() > 0.25, "%.2f s" % RustRepair.jam_cooldown())

	# 好枪不该卡：清掉锈蚀再来一次
	attrs.clear_rust(9999.0)
	w._mag = 10
	var dur2 := st.durability
	var mag2 := w.get_ammo()
	w._fire()
	_check("S3 锈蚀清零后 好枪打得出去（不卡）",
		w.get_ammo() == mag2 - 1 and absf(st.durability - dur2) < 0.001,
		"弹 %d → %d，耐久 %.1f → %.1f" % [mag2, w.get_ammo(), dur2, st.durability])

	# GM 关掉锈蚀：jam_max 还是 1.0，全靠开关兜住 —— 连开 20 枪一次都不该卡
	RustRepair.set_rust_enabled(false)
	attrs.clear_rust(AttributesComponent.RUST_MAX)
	w._mag = 30
	var dur3 := st.durability
	for _i in 20:
		w._fire_timer = 0.0
		w._fire()
	_check("S3 GM 关锈蚀 连开 20 枪一次都不卡",
		w.get_ammo() == 30 - 20 and absf(st.durability - dur3) < 0.001,
		"弹 30 → %d，耐久 %.1f → %.1f" % [w.get_ammo(), dur3, st.durability])
	RustRepair.set_rust_enabled(true)

	t.by_key["rust_downstream"] = saved
	RustTuning.apply()
	w.queue_free()
	attrs.queue_free()
	inv.queue_free()


## GM 锈蚀总开关（gm_panel 那个"锈蚀"开关）：关 = 整条下游停摆。
## 末尾**必须**把开关开回来，否则后面所有用例都按"锈蚀关闭"跑，全失真。
func _test_s3_switch() -> void:
	var attrs := AttributesComponent.new()
	add_child(attrs)
	var jm := RustDefs.num("rust_downstream", "jam_max", 0.30)
	var mult := RustDefs.num("rust_downstream", "noise_rust_mult", 0.8)
	attrs.add_rust(10.0)
	_check("S3 GM 开关 默认开：锈蚀照常累积",
		absf(attrs.rust - 10.0) < 0.001 and absf(attrs.rust_ratio() - 0.1) < 0.0001,
		"rust=%.0f" % attrs.rust)

	# 关：GM 面板那一层还会顺手 clear_rust 一次（立刻清零），这里照样模拟
	RustRepair.set_rust_enabled(false)
	attrs.clear_rust(AttributesComponent.RUST_MAX)
	_check("S3 GM 开关 关：锈蚀不再累积（源头短路）",
		absf(attrs.add_rust(10.0)) < 0.001 and attrs.rust <= 0.001,
		"rust=%.1f" % attrs.rust)
	_check("S3 GM 开关 关：比例恒 0（HUD / 维修费都读它）",
		attrs.rust_ratio() <= 0.0001, "%.2f" % attrs.rust_ratio())
	_check("S3 GM 开关 关：卡壳率 0（连锈雾那一项也归零）",
		RustRepair.jam_chance(1.0, 1.0) <= 0.0001,
		"%.2f（开时 ≥ %.2f）" % [RustRepair.jam_chance(1.0, 1.0), jm])
	_check("S3 GM 开关 关：噪音不放大",
		absf(RustRepair.noise_scale(1.0) - 1.0) < 0.0001,
		"%.2f（开时 %.2f）" % [RustRepair.noise_scale(1.0), 1.0 + mult])
	_check("S3 GM 开关 关：维修不吃锈蚀加价",
		RustRepair.cost_of(0.5, 1.0, 1000) == RustRepair.cost_of(0.5, 0.0, 1000),
		"%d vs %d" % [RustRepair.cost_of(0.5, 1.0, 1000),
			RustRepair.cost_of(0.5, 0.0, 1000)])

	# 开回来
	RustRepair.set_rust_enabled(true)
	attrs.clear_rust(AttributesComponent.RUST_MAX)
	_check("S3 GM 开关 开回来：恢复累积 / 比例 / 卡壳率",
		absf(attrs.add_rust(10.0) - 10.0) < 0.001
		and absf(attrs.rust_ratio() - 0.1) < 0.0001
		and RustRepair.jam_chance(1.0, 0.0) > 0.0,
		"rust=%.0f  jam=%.2f" % [attrs.rust, RustRepair.jam_chance(1.0, 0.0)])
	attrs.queue_free()


## 数值表接线：jam_max 改了立刻生效，清掉回基线（S3 §8 第 10 条）。
func _test_s3_tuning() -> void:
	var t := RustTuning.table()
	var saved: Variant = t.by_key.get("rust_downstream", {})
	t.by_key["rust_downstream"] = {"jam_max": 0.9, "noise_rust_mult": 2.0}
	RustTuning.apply()
	_check("S3 配置盖住基线（jam_max / noise_rust_mult）",
		absf(RustRepair.jam_chance(1.0, 0.0) - 0.9) < 0.0001
		and absf(RustRepair.noise_scale(1.0) - 3.0) < 0.0001,
		"%.2f / %.2f" % [RustRepair.jam_chance(1.0, 0.0), RustRepair.noise_scale(1.0)])
	t.by_key["rust_downstream"] = {}
	RustTuning.apply()
	_check("S3 清掉配置 → 回到策划案基线",
		absf(RustRepair.jam_chance(1.0, 0.0) - 0.30) < 0.0001
		and absf(RustRepair.noise_scale(1.0) - 1.8) < 0.0001,
		"%.2f / %.2f" % [RustRepair.jam_chance(1.0, 0.0), RustRepair.noise_scale(1.0)])
	t.by_key["rust_downstream"] = saved
	RustTuning.apply()


# ---------------------------------------------------------------- 锈雾（S2）
## 一团会飘的纯 debuff 云。第 10 / 11 两条是红线（移植说明 §1 / §6）：
## 锈雾一旦与"产兵"或"产货"挂钩，玩家就会为了刷它而主动往里钻 ——
## 它从"要绕开的危险"退化成"要蹲守的资源点"，hot cue 当场失效。
## 这两条是"纯 debuff"唯一能被机器验证的形式，不许标 skip。

func _test_fog() -> void:
	print("[rust] --- 锈雾（S2） ---")
	var radius := RustDefs.num("fog", "radius", 90.0)
	var speed := RustDefs.num("fog", "drift_speed", 0.8)
	var per_sec := RustDefs.num("fog", "rust_per_sec", 0.35)
	# (1) 浓度函数的形状：雾心 1、边缘 0、中间是 smoothstep 不是硬边
	RustFog.clear()
	RustFog.configure(Rect2(), [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	var d_center := RustFog.density_at(Vector3.ZERO)
	var d_half := RustFog.density_at(Vector3(radius * 0.5, 0.0, 0.0))
	var d_out := RustFog.density_at(Vector3(radius + 1.0, 0.0, 0.0))
	_check("锈雾 雾心 1.0 / 半径外 1 m 归零（浓度函数形状）",
		absf(d_center - 1.0) < 0.001 and d_out < 0.05,
		"心=%.3f 半腰=%.3f 外=%.3f" % [d_center, d_half, d_out])
	_check("锈雾 边缘是 smoothstep 不是硬边（二值会让玩家贴边走）",
		d_half > 0.2 and d_half < 0.8, "半径一半处=%.3f" % d_half)
	# (2) 真的在动
	RustFog.clear()
	RustFog.configure(Rect2(), [{"center": Vector2.ZERO, "vel": Vector2(speed, 0.0)}])
	RustFog.tick(1.0)
	var c2: Vector2 = (RustFog.blobs()[0] as Dictionary).get("center", Vector2.ZERO)
	_check("锈雾 tick 之后圆心位移 = 漂移速度 × delta", absf(c2.x - speed) < 0.001,
		"x=%.3f 期望=%.3f" % [c2.x, speed])
	# (3) 撞边界镜像反射：方向翻转、位置连续（不重置到随机点）
	RustFog.clear()
	RustFog.configure(Rect2(0.0, 0.0, 200.0, 200.0),
		[{"center": Vector2(195.0, 100.0), "vel": Vector2(speed, 0.0)}])
	# 一步一步走到"方向翻过来"那一刻再看：步长按当前漂移速度取小步长，
	# 这样速度调过之后这条仍然成立（原来写死 50 步 × 1 s，是按 0.8 m/s 标定的）
	var step := 0.25
	var prev: Vector2 = Vector2(195.0, 100.0)
	var flip_at := Vector2.ZERO
	for _i in 800:
		RustFog.tick(step)
		var c: Vector2 = (RustFog.blobs()[0] as Dictionary).get("center", Vector2.ZERO)
		if c.x < prev.x - 0.0001:
			flip_at = c
			break
		prev = c
	# 位置连续 = 反弹那一步的位移不超过一步该走的距离（重置到随机点会远超）
	var jump := absf(flip_at.x - prev.x)
	_check("锈雾 撞边界镜像反射（方向翻转、不重置到随机点）",
		flip_at.x > 190.0 and flip_at.x <= 200.0 and flip_at.y == 100.0
		and jump <= speed * step + 0.001,
		"右边界 200 → 反弹于 x=%.2f（位移 %.2f ≤ 一步 %.2f）" % [
			flip_at.x, jump, speed * step])
	# (4) 长时间飘不会出界
	var inside := true
	for _i in 600:
		RustFog.tick(0.25)
		var c: Vector2 = (RustFog.blobs()[0] as Dictionary).get("center", Vector2.ZERO)
		if not Rect2(0.0, 0.0, 200.0, 200.0).has_point(c):
			inside = false
			break
	_check("锈雾 长时间 tick 后圆心仍在边界内", inside, "150 s 后仍在矩形里")
	# (5) 腐蚀挂钩：站在雾心 N 秒 → 锈蚀 ≈ rust_per_sec × N
	RustFog.clear()
	RustFog.configure(Rect2(), [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	var player := (_scene("player") as PackedScene).instantiate() as Player
	if player == null:
		_check("锈雾 站在雾心 N 秒 → 锈蚀 ≈ rust_per_sec × N（腐蚀挂钩）", false,
			"player.tscn 实例化失败")
	else:
		add_child(player)
		player.global_position = Vector3(0.0, 1.0, 0.0)
		var attrs := player.get_attributes()
		var t0 := Time.get_ticks_msec()
		await _wait(60)
		var secs := float(Time.get_ticks_msec() - t0) * 0.001
		var want := per_sec * secs
		var got := 0.0 if attrs == null else attrs.rust
		_check("锈雾 站在雾心 N 秒 → 锈蚀 ≈ rust_per_sec × N（腐蚀挂钩）",
			got > 0.0 and absf(got - want) <= maxf(want * 0.5, 0.02),
			"%.2f s 后 rust=%.3f 期望≈%.3f" % [secs, got, want])
		player.queue_free()
	# (6)(7) 通讯失效：雾里一个 marker 都不画（含敌方），雾外照常
	var map_inst := (load("res://games/duckov/scenes/map_ui.tscn") as PackedScene).instantiate()
	add_child(map_inst)
	var map := map_inst.get_node_or_null("Panel") as MapHud
	var beacon := Node3D.new()
	beacon.add_to_group(MapHud.MARKER_GROUP)
	beacon.global_position = Vector3(300.0, 0.0, 300.0)
	add_child(beacon)
	var in_fog := Vector3.ZERO
	var out_fog := Vector3(radius + 60.0, 0.0, 0.0)
	var n_in := -1 if map == null else map._markers(in_fog).size()
	var n_out := -1 if map == null else map._markers(out_fog).size()
	_check("锈雾 浓度 > comm_cut 时 marker 全灭（通讯失效）",
		map != null and RustFog.comm_blocked(in_fog) and n_in == 0,
		"雾心 marker=%d（有 %d 个可画的）" % [n_in, n_out])
	_check("锈雾 浓度 < comm_cut 时 marker 照常（只在雾里失效，不误伤）",
		map != null and not RustFog.comm_blocked(out_fog) and n_out >= 1,
		"雾外 marker=%d" % n_out)
	map_inst.queue_free()
	beacon.queue_free()
	# (8) 穿雾系数（经济 §7 S4）
	RustFog.clear()
	RustFog.configure(Rect2(), [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	var core := RustFog.path_fog_ratio(Vector3(-5.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0))
	var through := RustFog.path_fog_ratio(Vector3(-(radius + 10.0), 0.0, 0.0),
		Vector3(radius + 10.0, 0.0, 0.0))
	var m1 := RustFog.path_fog_ratio(Vector3(-(radius + 10.0), 0.0, 40.0),
		Vector3(radius + 10.0, 0.0, 40.0))
	var m2 := RustFog.path_fog_ratio(Vector3(-(radius + 10.0), 0.0, 75.0),
		Vector3(radius + 10.0, 0.0, 75.0))
	var around := RustFog.path_fog_ratio(Vector3(-(radius + 10.0), 0.0, radius + 40.0),
		Vector3(radius + 10.0, 0.0, radius + 40.0))
	_check("穿雾系数 穿心 ≈ 1、绕边 ≈ 0（经济 §7 S4）",
		core > 0.95 and through > 0.4 and around < 0.02,
		"雾心段=%.2f 穿心=%.2f 绕边=%.3f" % [core, through, around])
	_check("穿雾系数 离雾心越远越小（中间单调）",
		through > m1 and m1 > m2 and m2 > around,
		"%.3f > %.3f > %.3f > %.3f" % [through, m1, m2, around])
	# (9) 结构性：漂移必须慢于玩家步行 —— 你永远跑得比雾快
	var ref_attrs := AttributesComponent.new()
	add_child(ref_attrs)
	var walk := ref_attrs.stats.walk_speed()
	_check("锈雾 漂移慢于玩家步行（结构性：跑得比雾快）", speed < walk,
		"雾 %.2f < 步行 %.2f m/s" % [speed, walk])
	# (10) 红线：雾盖住战利品刷新点，刷出来的数量不变
	RustFog.clear()
	for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
		(n as Node).queue_free()
	await _wait(2)
	var loot_at := Vector3(0.0, 0.5, 0.0)
	var before := get_tree().get_nodes_in_group(WorldItem.GROUP).size()
	var dry := _spawn_loot_piles(loot_at, 6, 0.0)
	RustFog.configure(Rect2(), [{"center": Vector2(loot_at.x, loot_at.z), "vel": Vector2.ZERO}])
	var covered := RustFog.density_at(loot_at)
	var wet := _spawn_loot_piles(loot_at, 6, 3.0)
	var after := get_tree().get_nodes_in_group(WorldItem.GROUP).size()
	_check("锈雾 盖住战利品刷新点，刷出来的数量不变（红线 §1）",
		covered > 0.99 and dry == 6 and wet == 6 and after - before == 12,
		"浓度=%.2f 无雾 %d 堆 / 雾里 %d 堆" % [covered, dry, wet])
	for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
		(n as Node).queue_free()
	# (11) 红线：雾里蜂群簇数不增加
	RustFog.clear()
	var fog_c := Vector2(0.0, 300.0)
	RustFog.configure(Rect2(), [{"center": fog_c, "vel": Vector2.ZERO}])
	var s_in := _spawn_swarm(Vector3(fog_c.x, 0.5, fog_c.y), 200.0)
	var s_out := _spawn_swarm(Vector3(fog_c.x, 0.5, fog_c.y + 400.0), 200.0)
	await _wait(10)
	var in0 := s_in.unit_count()
	var out0 := s_out.unit_count()
	var units0 := _count_swarms()
	for _i in 90:
		RustFog.tick(1.0)
		await get_tree().physics_frame
	var units1 := _count_swarms()
	_check("锈雾 雾里蜂群簇数不增加（红线 §1）",
		s_in.unit_count() == in0 and s_out.unit_count() == out0 and units1 == units0,
		"雾里 %d→%d 只，雾外 %d→%d 只，场上蜂群簇 %d→%d" % [
			in0, s_in.unit_count(), out0, s_out.unit_count(), units0, units1])
	s_in.queue_free()
	s_out.queue_free()
	# (12) 配置覆盖：radius 改了立刻生效，清掉回基线
	var t := RustTuning.table()
	var saved: Variant = t.by_key.get("fog", null)
	t.by_key["fog"] = {"radius": 40.0}
	RustTuning.apply()
	RustFog.clear()
	RustFog.configure(Rect2(), [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	var r_over := RustDefs.num("fog", "radius", 90.0)
	var d_over := RustFog.density_at(Vector3(60.0, 0.0, 0.0))
	if saved == null:
		t.by_key.erase("fog")
	else:
		t.by_key["fog"] = saved
	RustTuning.apply()
	var r_base := RustDefs.num("fog", "radius", 90.0)
	var d_base := RustFog.density_at(Vector3(60.0, 0.0, 0.0))
	_check("锈雾 配置覆盖：radius 改了立刻生效，清掉回基线",
		absf(r_over - 40.0) < 0.001 and d_over < 0.001
		and absf(r_base - 90.0) < 0.001 and d_base > 0.05,
		"覆盖后 r=%.0f（60 m 处 %.3f）→ 清掉 r=%.0f（%.3f）" % [
			r_over, d_over, r_base, d_base])
	RustFog.clear()


# ---------------------------------------------------------------- 导线草（S2b / §8）

## 导线草：雾走过的地方会长草，草把载具极速打到 `wire_speed_mult`、徒步到 `wire_foot_mult`。
## 上游 §4.2 的落点是"轮子 ≠ 安全"，所以除了网格本身，这里必须真的量到
## **车和人的速度掉下来** —— 只测网格等于什么都没测。
## 反过来 (9) 守的是"草不产任何东西"：它是减速带，不是资源点。
func _test_wire() -> void:
	print("[rust] --- 导线草（S2b） ---")
	var grow := RustDefs.num("fog", "wire_grow_rate", 0.020)
	var decay := RustDefs.num("fog", "wire_decay_rate", 0.004)
	var w_speed := RustDefs.num("fog", "wire_speed_mult", 0.55)
	var w_foot := RustDefs.num("fog", "wire_foot_mult", 0.75)
	var bounds := Rect2(-400.0, -400.0, 800.0, 800.0)
	var hot := Vector3(0.0, 0.0, 0.0)
	var cold := Vector3(320.0, 0.0, 320.0)
	RustFog.clear()
	RustFog.configure(bounds, [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	RustWire.configure(bounds)
	# (1) 雾心 N 秒 → 生长量 ≈ wire_grow_rate × N（雾不动，浓度恒 1）
	for _i in 10:
		RustWire.tick(1.0)
	var g10 := RustWire.growth_at(hot)
	_check("导线草 雾心 10 s → 生长量 ≈ wire_grow_rate × 10",
		absf(g10 - grow * 10.0) <= grow * 1.5,
		"%.3f 期望≈%.3f" % [g10, grow * 10.0])
	# (2) 雾走之后按 wire_decay_rate 衰退（不是永久地形改动）
	RustFog.clear()
	for _i in 10:
		RustWire.tick(1.0)
	var g20 := RustWire.growth_at(hot)
	_check("导线草 雾走后按 wire_decay_rate 衰退",
		g20 < g10 - 0.001 and absf((g10 - g20) - decay * 10.0) <= decay * 2.0,
		"%.3f → %.3f（掉了 %.3f，期望≈%.3f）" % [g10, g20, g10 - g20, decay * 10.0])
	# (3) 封顶 1.0：长满就不再长
	RustFog.configure(bounds, [{"center": Vector2.ZERO, "vel": Vector2.ZERO}])
	for _i in 8:
		RustWire.tick(30.0)
	var g_full := RustWire.growth_at(hot)
	_check("导线草 生长量封顶 1.0（长满就不再长）", absf(g_full - 1.0) < 0.001,
		"240 s 后 %.3f" % g_full)
	# (4) 没长草的地方乘区恒为 1.0：没雾的场景 / 没被雾扫过的角落不受影响
	_check("导线草 没长草的地方乘区是 1.0（正常驾驶不受影响）",
		absf(RustWire.speed_mult(cold) - 1.0) < 0.001
		and absf(RustWire.foot_mult(cold) - 1.0) < 0.001,
		"冷区 车×%.3f 人×%.3f" % [RustWire.speed_mult(cold), RustWire.foot_mult(cold)])
	# (5) 长满：车 wire_speed_mult / 人 wire_foot_mult
	_check("导线草 长满：车 ×wire_speed_mult、人 ×wire_foot_mult",
		absf(RustWire.speed_mult(hot) - w_speed) < 0.001
		and absf(RustWire.foot_mult(hot) - w_foot) < 0.001,
		"车×%.3f 人×%.3f" % [RustWire.speed_mult(hot), RustWire.foot_mult(hot)])
	_check("导线草 徒步减速比车轻（草主要缠轮子）", w_foot > w_speed,
		"人 %.2f > 车 %.2f" % [w_foot, w_speed])
	# (6) 网格外取样不能越界
	_check("导线草 网格外的点返回 0（不越界、不 NaN）",
		RustWire.growth_at(Vector3(99999.0, 0.0, -99999.0)) == 0.0, "图外取样")
	# (7) 载具：极速真的掉下来，开出草地能恢复
	var car := _spawn_car("vehicle_sedan", hot + Vector3(0.0, 0.4, 0.0))
	var base_speed := 9.0
	if car.def != null:
		base_speed = float((car.def as Dictionary).get("speed", 9.0))
	var ms_in := car.max_speed()
	car.global_position = cold + Vector3(0.0, 0.4, 0.0)
	var ms_out := car.max_speed()
	_check("导线草 载具：长满草处极速 ×wire_speed_mult，开出草地恢复",
		absf(ms_in - base_speed * w_speed) < 0.01 and absf(ms_out - base_speed) < 0.01,
		"草里 %.2f → 草外 %.2f m/s（裸极速 %.2f）" % [ms_in, ms_out, base_speed])
	car.queue_free()
	# (8) 徒步：也慢，但比车轻
	var walker := (_scene("player") as PackedScene).instantiate() as Player
	if walker == null:
		_check("导线草 徒步：草里 ×wire_foot_mult，草外恢复", false, "player.tscn 实例化失败")
	else:
		add_child(walker)
		walker.global_position = cold
		var w_out := walker._move_speed()
		walker.global_position = hot
		var w_in := walker._move_speed()
		_check("导线草 徒步：草里 ×wire_foot_mult，草外恢复",
			absf(w_in - w_out * w_foot) < 0.01 and w_in < w_out,
			"草里 %.2f → 草外 %.2f m/s" % [w_in, w_out])
		walker.queue_free()
	# (9) 红线：导线草不产任何东西 —— 长满草的地上战利品照样刷，不多不少
	var before := get_tree().get_nodes_in_group(WorldItem.GROUP).size()
	var batch_a := _spawn_loot_piles(hot, 4, 0.0)
	var batch_b := _spawn_loot_piles(hot, 4, 3.0)
	var after := get_tree().get_nodes_in_group(WorldItem.GROUP).size()
	_check("导线草 长满草的地上战利品照样刷（草不产东西、不挡刷新）",
		g_full > 0.99 and batch_a == 4 and batch_b == 4 and after - before == 8,
		"草量=%.2f，两批各 %d / %d 堆" % [g_full, batch_a, batch_b])
	for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
		(n as Node).queue_free()
	RustWire.clear()
	RustFog.clear()


# ---------------------------------------------------------------- 锈雾的世界可见性（§3.4）

## 上游 §4.1 的 hot cue 是"地图上永远存在一个'现在最烫的地方'，而**它在动**"。
## 只在小地图上画两个橙圈，等于不按 M 就看不见雾 —— 那半句在体感上不存在。
## 这里验的是三件事：画出来的浓度**就是**机制浓度、雾毯真的跟着雾心在飘、
## 以及漂移速度提上来之后仍然跑得掉。
func _test_fog_view() -> void:
	print("[rust] --- 锈雾 世界可见性（§3.4）---")
	var bounds := Rect2(-400.0, -400.0, 800.0, 800.0)
	var radius := RustDefs.num("fog", "radius", 90.0)
	var speed := RustDefs.num("fog", "drift_speed", 0.8)
	# (1) 视觉 == 机制：画到哪就得痛到哪，两边公式不许分叉
	RustFog.configure(bounds, [{"center": Vector2.ZERO, "vel": Vector2(speed, 0.0)}])
	var probes: Array[float] = [0.0, 0.25, 0.5, 0.75, 1.0, 1.2]
	var worst := 0.0
	for t in probes:
		var p := Vector3(radius * t, 0.0, 0.0)
		worst = maxf(worst, absf(RustFogView.visual_density(p) - RustFog.density_at(p)))
	_check("世界雾毯 画出来的浓度 == 机制浓度（画到哪就得痛到哪）", worst < 0.001,
		"%d 个采样点最大差 %.5f" % [probes.size(), worst])
	# (1b) 看得见的边界就是痛感的边界：浓度直接当 alpha 的话，外半圈（0.7R 处
	# 浓度只剩 0.22）几乎全透明 —— 那等于"有痛感的地方看不见"。
	var comm_cut := RustDefs.num("fog", "comm_cut", 0.35)
	var vis_cut := RustFogView.visibility(comm_cut)
	var vis_weak := RustFogView.visibility(0.05)
	var monotone := true
	for i in range(1, 21):
		if RustFogView.visibility(float(i - 1) * 0.05) > RustFogView.visibility(float(i) * 0.05) + 0.001:
			monotone = false
	_check("世界雾毯 开始吃 debuff（comm_cut）就一定要看得见",
		vis_cut > 0.9 and vis_weak < 0.15 and monotone,
		"浓度 %.2f → 能见度 %.2f；浓度 0.05 → %.3f（几乎无痛处几乎透明）" % [
			comm_cut, vis_cut, vis_weak])
	# (2) 雾毯跟着雾心走 —— "持续移动"的机器可验形式
	var view := (load("res://games/duckov/scenes/rust_fog_view.tscn") as PackedScene).instantiate() as RustFogView
	add_child(view)
	await get_tree().process_frame
	await get_tree().process_frame
	if not view.has_mesh():
		_check("世界雾毯 跟着雾心移动（雾毯在飘）", false, "雾毯没建起来")
	else:
		var c0: Vector2 = view.blob_xy()[0]
		RustFog.tick(10.0)
		await get_tree().process_frame
		var c1: Vector2 = view.blob_xy()[0]
		var want: Vector2 = c0 + Vector2(speed * 10.0, 0.0)
		_check("世界雾毯 跟着雾心移动（雾毯在飘）",
			view.blob_count_uniform() == 1 and c1.distance_to(want) < 0.01,
			"10 s 后 (%6.1f, %6.1f) 期望 (%6.1f, %6.1f)" % [c1.x, c1.y, want.x, want.y])
	# (3) 雾散了雾毯也得跟着没，不能留一层残影
	RustFog.clear()
	await get_tree().process_frame
	_check("世界雾毯 清掉雾后整片消失（不留残影）",
		view.blob_count_uniform() == 0, "uniform 团数=%d" % view.blob_count_uniform())
	view.queue_free()
	# (4) 漂移速度：hot cue 要读得出"在动"，但"跑得掉"的承诺不能破
	var ref_attrs := AttributesComponent.new()
	add_child(ref_attrs)
	var walk := ref_attrs.stats.walk_speed()
	_check("锈雾 漂移速度明显快于旧值 0.8、仍慢于步行（hot cue 在动又跑得掉）",
		speed > 1.6 and speed < walk,
		"雾 %.2f m/s：旧值 0.8 → 现 %.2f，步行 %.2f" % [speed, speed, walk])
	ref_attrs.queue_free()
	RustFog.clear()


## 往地上摆几坨战利品，返回摆成功的堆数（WorldItem.spawn 的薄封装）。
func _spawn_loot_piles(at: Vector3, count: int, spread: float) -> int:
	var item := ItemRegistry.item_by_id("mat_scrap")
	var placed := 0
	for i in count:
		if item == null:
			break
		var p := at + Vector3(float(i) * 0.2 + spread, 0.0, float(i) * 0.2)
		if WorldItem.spawn(ItemStack.new(item, 5), p) != null:
			placed += 1
	return placed


## 场上还有几簇蜂群（雾若产兵，这个数会涨）
func _count_swarms() -> int:
	var n := 0
	for c in get_children():
		if c is Swarm:
			n += 1
	return n


# ---------------------------------------------------------------- 数值编辑器

## 锈潮数值不走生成器：配置是运行时盖在代码基线上的一层，改完合并一次就生效。
func _test_tuning() -> void:
	var t := RustTuning.table()
	_check("配置表 分组齐全（数值编辑器下拉）",
		t.by_key.size() == RustDefs.GROUPS.size()
		and RustTuning.group_keys().size() == RustDefs.GROUPS.size(),
		"%d 个分组" % t.by_key.size())

	var base_speed := float(RustDefs.base_group("swarm").get("speed_patrol", 0.0))
	var base_radius := float(RustDefs.base_group("noise_run").get("radius", 0.0))
	var base_heat := float(RustDefs.base_group("weights_butcher").get("heat", 0.0))
	_check("基线 蜂群巡逻 / 奔跑半径 / 屠夫热源权重",
		absf(base_speed - 1.6) < 0.001 and absf(base_radius - 35.0) < 0.001
		and absf(base_heat - 3.0) < 0.001,
		"%.2f / %.0f m / %.1f" % [base_speed, base_radius, base_heat])

	t.by_key["swarm"] = {"speed_patrol": 99.0}
	t.by_key["noise_run"] = {"radius": 50.0}
	t.by_key["weights_butcher"] = {"heat": 6.0}
	RustTuning.apply()
	_check("配置 盖住基线（apply 后立刻读到）",
		absf(RustDefs.num("swarm", "speed_patrol") - 99.0) < 0.001
		and absf(float(RustDefs.noise_of("run").get("radius", 0.0)) - 50.0) < 0.001
		and absf(RustDefs.weights_of("butcher").y - 6.0) < 0.001,
		"%.2f / %.0f m / %.1f" % [RustDefs.num("swarm", "speed_patrol"),
			float(RustDefs.noise_of("run").get("radius", 0.0)),
			RustDefs.weights_of("butcher").y])

	# 清掉覆盖：必须回到基线，否则"没填的字段"这条约定就废了
	for g in ["swarm", "noise_run", "weights_butcher"]:
		t.by_key[g] = {}
	RustTuning.apply()
	_check("清掉配置 → 回到策划案基线",
		absf(RustDefs.num("swarm", "speed_patrol") - base_speed) < 0.001
		and absf(float(RustDefs.noise_of("run").get("radius", 0.0)) - base_radius) < 0.001
		and absf(RustDefs.weights_of("butcher").y - base_heat) < 0.001,
		"%.2f / %.0f m / %.1f" % [RustDefs.num("swarm", "speed_patrol"),
			float(RustDefs.noise_of("run").get("radius", 0.0)),
			RustDefs.weights_of("butcher").y])


# ---------------------------------------------------------------- 尸体与装备转手（S5）
## 尸体是"装备转手"的中间站（移植说明 §3 / §4.4 / §12.2），这里把那条链路整段跑一遍：
##   1 玩家死 → 地上多一具 Corpse（进 wreck 组，啃食者自己会来）
##   2 快照 = 死前背包 + 装备槽              3 拆解耗时 尸体 45 s / 残骸 30 s
##   4 啃食者拆完 = 装备转手                 5 拆完就搜不回来了
##   6 未拆时能搜回，重建后一格一条          7 掉落物不是残骸（别混进 wreck 组）
##   8 锈潮单位死了也留残骸                  9 躺够 TTL 自己消失
##  10 进度条单调（头顶读数不会往回跳）     11 拆解耗时归 corpse 数值组管
##  12 转手出去的东西代数 +1
func _test_s5() -> void:
	print("[rust] --- 尸体与装备转手（S5） ---")
	NoiseBus.clear()
	var t := RustTuning.table()
	var saved: Variant = t.by_key.get("corpse", {})
	# 别的测试留在场上的残骸先搬走：啃食者只认最近的那个，别让它抢了本次的目标
	var far := Vector3(0.0, 0.0, 6000.0)
	var trash: Array[Node] = []
	for n in get_tree().get_nodes_in_group("wreck"):
		var w := n as Node3D
		if w != null and not bool(w.get("taken")):
			w.global_position = far
			trash.append(w)

	# (1)(2) 玩家死 → 原地落一具尸体，身上的东西留在尸体上
	var p := (_scene("player") as PackedScene).instantiate() as Player
	add_child(p)
	p.global_position = Vector3(0.0, 0.0, -200.0)
	await _wait(3)
	var expect := 0
	var inv := p.get_inventory()
	if inv != null:
		if inv.backpack != null:
			for i in inv.backpack.cells.size():
				var bs := inv.backpack.get_stack(i)
				if bs != null and not bs.is_empty():
					expect += 1
		if inv.equipment != null:
			for key in inv.equipment.slots:
				var es := inv.equipment.get_stack(int(key))
				if es != null and not es.is_empty():
					expect += 1
	var pre: Array[Node] = []
	for n in get_tree().get_nodes_in_group("wreck"):
		pre.append(n)
	p.debug_suicide()
	await _wait(2)
	var fresh: Array[Corpse] = []
	for n in get_tree().get_nodes_in_group("wreck"):
		if not pre.has(n) and n is Corpse:
			fresh.append(n as Corpse)
	_check("S5 玩家死亡 → 地上多一具尸体（wreck 组 +1，§5-①）", fresh.size() == 1,
		"%d 具" % fresh.size())
	var c0: Corpse = fresh[0] if not fresh.is_empty() else null
	_check("S5 尸体上的快照 = 死前背包 + 装备槽（一格一条）",
		c0 != null and expect > 0 and c0.items.size() == expect,
		"快照 %d 条 / 死前 %d 格" % [c0.items.size() if c0 != null else -1, expect])
	if c0 != null:
		trash.append(c0)
	p.queue_free()

	# (3) 拆解耗时 = 队友抢回装备的窗口（§12.2 最重要的单点数值）
	var t_corpse := _corpse_time(RustWreck.Kind.CORPSE)
	var t_wreck := _corpse_time(RustWreck.Kind.WRECK)
	_check("S5 拆解耗时 尸体 45 s / 残骸 30 s（§12.2 的抢回窗口）",
		absf(t_corpse - 45.0) < 0.001 and absf(t_wreck - 30.0) < 0.001,
		"尸体 %.1f s / 残骸 %.1f s" % [t_corpse, t_wreck])

	# (4)(10)(12) 啃食者把尸体拆掉：靠近 → 拆解 → 装备进它体内 → 卸载时代数 +1
	var dead := _spawn_corpse(Vector3(0.0, 0.0, -240.0), Corpse.Source.PLAYER, _snap_pair())
	# 直接摆在够得着的距离（reach 2.2 m），省掉走过去那几秒
	var g := _spawn_gnawer(dead.global_position + Vector3(2.0, 0.5, 0.0), 60.0)
	# 产线落点摆在它脚边：省掉搬回去那一段路，本项只看代数有没有 +1
	g.depot = g.global_position
	await _wait(30)
	var locked := g.state == Gnawer.St.DISMANTLE
	var recycled_before := Corpse.recycled.size()
	var prog: Array[float] = []
	# 400 帧 × 8 倍速 ≈ 53 s 模拟，超过尸体的 45 s
	Engine.time_scale = 8.0
	for _i in 7:
		await _wait(60)
		prog.append(dead.dismantle_progress)
	# 拆完还要搬到产线卸下来，代数 +1 发生在卸载那一刻
	for _i in 12:
		if Corpse.recycled.size() > recycled_before:
			break
		await _wait(10)
	Engine.time_scale = 1.0
	_check("S5 啃食者拆完 → 装备转手（§4.4 状态 3）",
		locked and dead.taken and absf(dead.dismantle_progress - 1.0) < 0.001,
		"%s 进度=%.2f taken=%s" % [g.state_name(), dead.dismantle_progress, str(dead.taken)])
	var mono := true
	var in_range := true
	for v in prog:
		if v < -0.0001 or v > 1.0001:
			in_range = false
	for i in range(1, prog.size()):
		if prog[i] < prog[i - 1] - 0.0001:
			mono = false
	_check("S5 拆解进度单调落在 0~1（头顶读数不往回跳）",
		in_range and mono and prog[-1] >= 0.999,
		"采样 %s" % str(prog))
	# (5) 转手之后就抢不回来了
	_check("S5 被拆过的尸体搜不回来（§4.4 状态 3 之后）",
		dead.loot().is_empty() and not dead.is_lootable(), "loot=%d 条" % dead.items.size())
	# (12) 卸载 = 装到新单位身上，代数 +1
	var gen := -1
	if Corpse.recycled.size() > recycled_before:
		gen = int(Corpse.recycled[-1].get("generation", -1))
	_check("S5 转手出去的装备代数 +1（§4.4 状态 4）",
		Corpse.recycled.size() - recycled_before == 2 and gen == 1,
		"回收 %d 条，末条代数=%d" % [Corpse.recycled.size() - recycled_before, gen])
	g.queue_free()
	trash.append(dead)

	# (6) 还没被拆的时候，队友能把它搜回来
	var keep := _spawn_corpse(Vector3(0.0, 0.0, -260.0), Corpse.Source.PLAYER, _snap_pair())
	var lootable := keep.is_lootable()
	var got := keep.loot()
	var stacks := Corpse.stacks_of(got)
	var same := stacks.size() == got.size()
	for i in got.size():
		if i >= stacks.size() or stacks[i].count != int(got[i].get("count", 0)):
			same = false
	_check("S5 未拆时能搜回，重建后一格一条数量不变（§4.4 状态 2 → 1）",
		lootable and got.size() == 2 and same and keep.items.is_empty()
		and not keep.is_lootable(),
		"搜回 %d 条 → %d 堆" % [got.size(), stacks.size()])
	trash.append(keep)

	# (7) 掉落物不是残骸：混进 wreck 组会让啃食者去啃一盒子弹
	var scrap := ItemRegistry.item_by_id("mat_scrap")
	var wi := WorldItem.spawn(ItemStack.new(scrap, 5), Vector3(0.0, 0.0, -280.0)) if scrap != null else null
	_check("S5 掉落物不在 wreck 组（啃食者不吃它，§4.3 目标类型表）",
		wi != null and wi.is_in_group(WorldItem.GROUP) and not wi.is_in_group("wreck"),
		"组=%s" % str(wi.get_groups() if wi != null else []))
	if wi != null:
		wi.queue_free()

	# (8) 锈潮单位死了也留一堆废铁给同类吃（§3.2 它们开始吃自己）
	var b := _spawn_butcher(Vector3(0.0, 0.5, -300.0), 60.0)
	t.by_key["corpse"] = {"rust_unit_drop_chance": 1.0}
	RustTuning.apply()
	pre = []
	for n in get_tree().get_nodes_in_group("wreck"):
		pre.append(n)
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	b.hurt(info)
	var added: Array[Corpse] = []
	for n in get_tree().get_nodes_in_group("wreck"):
		if not pre.has(n) and n is Corpse:
			added.append(n as Corpse)
	var cheap := false
	if added.size() == 1:
		var it := added[0].items
		var dur := 0.0
		var cnt := 0
		for e in it:
			cnt += int((e as Dictionary).get("count", 0))
			dur = float((e as Dictionary).get("durability", 0.0))
		cheap = cnt >= 1 and cnt <= 2 and dur <= (scrap.max_durability if scrap != null else 0.0) * 0.3 + 0.001
	_check("S5 锈潮单位死亡留残骸，且只掉 1~2 件三成耐久的便宜货（约束 A）",
		added.size() == 1 and added[0].source == Corpse.Source.RUST_UNIT
		and added[0].kind == RustWreck.Kind.WRECK and cheap,
		"落 %d 堆，source=%s kind=%s" % [added.size(),
			str(added[0].source) if added.size() == 1 else "-",
			str(added[0].kind) if added.size() == 1 else "-"])
	for c in added:
		trash.append(c)
	b.queue_free()

	# (9) 没人吃也没人搜的尸体躺够 TTL 自己消失，别在地上无限堆
	t.by_key["corpse"] = {"drop_corpse_ttl": 0.5}
	RustTuning.apply()
	var doomed := _spawn_corpse(Vector3(0.0, 0.0, -320.0), Corpse.Source.PLAYER, _snap_pair())
	await _wait(60)
	_check("S5 无人问津的尸体躺够 TTL 自己消失", not is_instance_valid(doomed),
		"TTL=0.5 s，等了 1 s")

	# (11) 拆解耗时归 corpse 数值组管：盖住立刻生效，清掉回到基线
	t.by_key["corpse"] = {"dismantle_corpse": 10.0, "dismantle_wreck": 5.0}
	RustTuning.apply()
	var v_corpse := _corpse_time(RustWreck.Kind.CORPSE)
	var v_wreck := _corpse_time(RustWreck.Kind.WRECK)
	t.by_key["corpse"] = {}
	RustTuning.apply()
	var r_corpse := _corpse_time(RustWreck.Kind.CORPSE)
	var r_wreck := _corpse_time(RustWreck.Kind.WRECK)
	_check("S5 拆解耗时归 corpse 数值组（改了生效 / 清掉回基线）",
		absf(v_corpse - 10.0) < 0.001 and absf(v_wreck - 5.0) < 0.001
		and absf(r_corpse - 45.0) < 0.001 and absf(r_wreck - 30.0) < 0.001,
		"%.0f/%.0f s → %.0f/%.0f s" % [v_corpse, v_wreck, r_corpse, r_wreck])
	t.by_key["corpse"] = saved
	RustTuning.apply()
	for n in trash:
		if is_instance_valid(n):
			(n as Node).queue_free()


# ---------------------------------------------------------------- 容器搜索（S6）
## 尸体是一种特殊的容器（移植说明 §3.1 / §8.2 的表现层留给美术），
## 世界里摆的箱子和它共用同一套 `SearchState`：按 E 不是"啪"地摊开所有东西，
## 而是蹲下来一格一格摸 —— 没摸到的是 "?"，摸过才显形，摸完记 `searched`。
## 这里把那条链路整段跑一遍：
##   1 尸体 / 箱子都进 search_states 组，站旁边找得到、走远了不提示
##   2 按 E 进搜索：全是未显形的 ?      3 摸一半只显形一半
##   4 摸完 = searched，下次直接全开    5 取走一件：容器少一条、背包多一堆
##   6 没摸完就收手 = 白摸              7 被啃光 → 作废并通知收摊
##   8 啃食者只啃掉"还没摸到"的尾部      9 箱子格数 = 容器类 ItemData 的容量
func _test_s6() -> void:
	print("[rust] --- 容器搜索（S6） ---")
	NoiseBus.clear()
	# 别的测试留在场上的可搜目标先搬走：`nearest` 只认最近的那一个
	var far := Vector3(0.0, 0.0, -6000.0)
	var trash: Array[Node] = []
	for n in get_tree().get_nodes_in_group(SearchState.GROUP):
		var s := n as SearchState
		if s != null and s.host != null and is_instance_valid(s.host):
			s.host.global_position = far

	# 一个真人：拿东西要有背包（`InventoryComponent` 挂在它身上）
	var p := (_scene("player") as PackedScene).instantiate() as Player
	add_child(p)
	p.global_position = Vector3(0.0, 0.0, -420.0)
	await _wait(3)
	var inv := p.get_inventory()

	# (1) 尸体 = 一种容器：站旁边找得到
	var c := _spawn_corpse(p.global_position + Vector3(1.0, 0.0, 0.0),
		Corpse.Source.PLAYER, _snap_pair())
	var found := SearchState.nearest(p.global_position)
	_check("S6 尸体是可搜容器（进 search_states 组，站旁边找得到）",
		# 进 search_states 组的是尸体内部那颗 SearchState（宿主协议，箱子和尸体共用一套）
		found != null and found.host == c and c.search != null
		and c.search.is_in_group(SearchState.GROUP) and c.can_search(),
		"找到=%s" % (str(found.label) if found != null else "null"))
	# (1b) 远处的目标不该抢提示：提示只给脚下这一个
	var far_c := _spawn_corpse(p.global_position + Vector3(0.0, 0.0, 9.0),
		Corpse.Source.PLAYER, _snap_pair())
	var again := SearchState.nearest(p.global_position)
	_check("S6 超出 %.1f m 不给搜索提示（提示不会在两个目标之间乱跳）"
		% SearchState.RANGE,
		again != null and again.host == c, str(again.host.name) if again != null else "null")
	trash.append(far_c)

	# (2)(3)(4) 一格一格摸：全 ? → 摸一半 → 摸完并记住
	var s := c.search
	s.begin()
	_check("S6 按下 E 进入搜索：两格都还是未显形的 ?",
		s.active and s.slot_count() == 2 and s.revealed_count() == 0 and not s.is_done(),
		"%d 格 / 显形 %d" % [s.slot_count(), s.revealed_count()])
	s.tick(s.total_time() * 0.5)
	_check("S6 摸一半只显形一半（EFT 的一格一格摸，不是一键全摊）",
		s.revealed_count() == 1 and not s.is_done(), "显形 %d / %d" % [s.revealed_count(), s.slot_count()])
	s.tick(s.total_time())
	_check("S6 摸完 = searched（之后同一目标再按 E 直接全开）",
		s.is_done() and s.revealed_count() == s.slot_count() and absf(s.progress - 1.0) < 0.001,
		"显形 %d / %d" % [s.revealed_count(), s.slot_count()])

	# (5) 取走一件：容器里少一条，背包里多一堆
	var pack0 := _pack_items(inv)
	var took := s.take(0, inv)
	_check("S6 取走一件：容器少一条、背包多一堆（搜回链路真的通）",
		took and c.items.size() == 1 and _pack_items(inv) == pack0 + 1,
		"容器剩 %d 条 / 背包 %d → %d 堆" % [c.items.size(), pack0, _pack_items(inv)])
	# 剩下的那件"全部拿走"
	var rest := s.take_all(inv)
	_check("S6 全部拿走：翻空之后这个目标就搜不动了",
		rest == 1 and c.items.is_empty() and not c.can_search() and c.search_invalidated(),
		"拿走 %d 件 / 容器剩 %d 条" % [rest, c.items.size()])
	trash.append(c)

	# (6) 没摸完就收手 = 白摸，下次重头摸
	var c2 := _spawn_corpse(p.global_position + Vector3(1.0, 0.0, -6.0),
		Corpse.Source.PLAYER, _snap_pair())
	var s2 := c2.search
	s2.begin()
	s2.tick(s2.total_time() * 0.5)
	s2.cancel()
	_check("S6 没摸完就收手 = 白摸（进度归零，下次重头摸）",
		not s2.active and not s2.searched and s2.progress == 0.0 and s2.slot_count() == 0,
		"progress=%.2f 格=%d" % [s2.progress, s2.slot_count()])

	# (7) 摸到一半目标被啃光 → 搜索作废，面板与玩家收摊
	# 用数组接信号：GDScript 的闭包按值捕获局部变量，直接写 bool 拿不回来
	var closed := [false]
	s2.begin()
	s2.closed.connect(func() -> void: closed[0] = true)
	c2.consume()
	_check("S6 摸到一半目标被啃光 → 搜索作废并通知收摊（东西转手了）",
		closed[0] and not s2.active and s2.slot_count() == 0, "closed=%s" % str(closed[0]))
	trash.append(c2)

	# (8) 啃食者推进拆解：晚一分钟能抢回来的就少一件（§3.3 抢回窗口要看得见）
	var c3 := _spawn_corpse(p.global_position + Vector3(1.0, 0.0, -12.0),
		Corpse.Source.PLAYER, _snap_quad())
	c3.set_dismantle_progress(0.5)
	var s3 := c3.search
	s3.begin()
	_check("S6 啃掉一半再搜：只剩一半抢得回来（§12.2 的窗口是逐件流失的）",
		s3.slot_count() == 2 and s3.revealed_count() == 0,
		"四格尸体 → %d 格可搜" % s3.slot_count())
	trash.append(c3)

	# (8b) 反过来：已经看见的东西不会被啃食者凭空啃掉
	var c4 := _spawn_corpse(p.global_position + Vector3(1.0, 0.0, -16.0),
		Corpse.Source.PLAYER, _snap_quad())
	var s4 := c4.search
	s4.begin()
	s4.tick(s4.total_time())
	var seen := s4.revealed_count()
	c4.set_dismantle_progress(0.5)
	var kept := s4.slot_count()
	var took_seen := s4.take(0, inv)
	_check("S6 已经看见的东西不会被凭空啃掉（摸到的就能拿走）",
		seen == 4 and kept == 4 and took_seen and c4.items.size() == 3,
		"显形 %d → 拆到一半还剩 %d 格，取走=%s" % [seen, kept, str(took_seen)])
	trash.append(c4)

	# (9) 世界里的箱子：格数就是容器类 ItemData 的容量，小箱子装得少
	var box := ItemRegistry.item_by_id("container_s")
	var lc := LootContainer.spawn(p.global_position + Vector3(-2.0, 0.0, -18.0),
		box, LootContainer.roll_contents(box)) if box != null else null
	_check("S6 世界箱子能搜，格数 = 容器类 ItemData 的容量",
		lc != null and lc.is_in_group(LootContainer.GROUP) and lc.search != null
		and lc.contents.cells.size() == box.container_capacity and lc.can_search(),
		"%d 格" % (lc.contents.cells.size() if lc != null else -1))
	if lc != null:
		var s5 := lc.search
		s5.begin()
		s5.tick(s5.total_time())
		var n4 := s5.slot_count()
		var pack1 := _pack_items(inv)
		var got4 := s5.take_all(inv)
		_check("S6 箱子里的东西能全部拿走（和尸体共用一套规则）",
			got4 == n4 and n4 > 0 and _pack_items(inv) == pack1 + n4
			and not lc.can_search(),
			"拿走 %d / %d 件" % [got4, n4])
		trash.append(lc)

	p.queue_free()
	for n in trash:
		if is_instance_valid(n):
			(n as Node).queue_free()


## 背包里占了几个格子（S6：拿东西前前后后数它）。
func _pack_items(inv: InventoryComponent) -> int:
	var n := 0
	if inv == null or inv.backpack == null:
		return n
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s != null and not s.is_empty():
			n += 1
	return n


## 一具尸体上的四格东西（S6：测"啃掉一半"要有得丢）。
func _snap_quad() -> Array[Dictionary]:
	return [
		{"item_id": "mat_scrap", "count": 5, "durability": 10.0, "generation": 0, "serial": 0},
		{"item_id": "mat_scrap", "count": 3, "durability": 6.0, "generation": 0, "serial": 0},
		{"item_id": "mat_cloth", "count": 2, "durability": 8.0, "generation": 0, "serial": 0},
		{"item_id": "med_bandage", "count": 1, "durability": 5.0, "generation": 0, "serial": 0},
	]


## 尸体落点（S5 自检用）。`Corpse.spawn` 自己挂到当前场景上，
## 这里只兜一下底：万一拿不到场景就挂到测试节点下。
func _spawn_corpse(pos: Vector3, src: int, items: Array[Dictionary]) -> Corpse:
	var c := Corpse.spawn(pos, src, items)
	if c.get_parent() == null:
		add_child(c)
		c.global_position = pos
	return c


## 一具尸体上的两格东西：5 个 + 3 个废料。
func _snap_pair() -> Array[Dictionary]:
	return [
		{"item_id": "mat_scrap", "count": 5, "durability": 10.0, "generation": 0, "serial": 0},
		{"item_id": "mat_scrap", "count": 3, "durability": 6.0, "generation": 0, "serial": 0},
	]


## 某种尸体的拆解耗时（不进场景树，只问数值）。
func _corpse_time(k: int) -> float:
	var c := Corpse.new()
	c.kind = k
	var v := c.dismantle_time()
	c.free()
	return v



# ---------------------------------------------------------------- 分区（S1）

## 分区自检（设定 §6.2 / 策划案 §5.4-1 · §7.3）。十项：
##   1 三个分区都注册、layer 互不相同  2 出生点在野外（三层之外）3 推进链单调递增
##   4 zone_id 有值时圆心取分区中心    5 屠夫不响应别的分区的声音
##   6 被仇恨拉出分区仍然追、仇恨断了走 RETURN 回本分区（v4 §3）
##   7 zone_id 为空时行为与旧版一致（兼容线）
##   8 威胁预算开始有账                9 预算随密度系数缩放     10 布局中心落在关卡矩形内
##   （3 / 10 已按同心环改口径：见各自注释）
## 第 7 项是硬要求：下面这些单位（含前面 36 项）走的是 `place_at()` + `home_zone_radius`，
## 没有 zone_id，所以空 zone_id 必须完整退回旧行为。
func _test_zones() -> void:
	# (1) 结构
	ZoneMap.load_from(ZONE_LAYOUT)
	var ids := ZoneMap.ids()
	var layers: Array[int] = []
	for z in ZoneMap.all():
		layers.append(int(z.get("layer", -1)))
	var uniq: Array[int] = []
	for l in layers:
		if not uniq.has(l):
			uniq.append(l)
	_check("分区 三个分区都注册了，layer 互不相同（§6.2 / v4）",
		ids.size() == 3 and uniq.size() == 3, "%s / layer %s" % [str(ids), str(uniq)])

	# (2) v4：三层不罩全图，出生点**必须**落在三层之外（野外 WILD）—— 敌人只在三层
	#     里刷新，不该逛到玩家家门口。这条就是"三层没罩住出生点"的守门断言。
	var spawn := ZoneMap.spawn()
	var sp := Vector3(spawn.x, 0.0, spawn.y)
	_check("分区 出生点落在三层之外的野外（v4 §3）",
		ZoneMap.is_wild(sp) and ZoneMap.layer_at(sp) == ZoneMap.WILD,
		"%s → %s" % [str(spawn), ZoneMap.layer_name(ZoneMap.layer_at(sp))])

	# (3) 推进链（同心**椭圆**版，§6.2-1 的自检形式）：
	#     半长轴严格递减 + 里层内半径 = 外一层半长轴 + 椭圆环带里取一点 zone_at 取回本层。
	#     老版的"中心到出生点距离单调递增"在同心嵌套下没有意义 —— 三层本来就共圆心；
	#     椭圆下"圆心 ± 半径 × 系数"也会失真（各方向尺度不同），所以取点一律走 sample_at()
	var sorted := ZoneMap.all()
	sorted.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((a as Dictionary).get("layer", 0)) < int((b as Dictionary).get("layer", 0)))
	var prev := INF
	var mono := true
	var nested := true
	var chain := PackedStringArray()
	for z in sorted:
		var zid := str(z.get("id", ""))
		var r := float(z.get("radius", 0.0))
		var inner := float(z.get("inner", 0.0))
		var ax := ZoneMap.axes_of(zid)
		chain.append("%s %.0f~%.0f (%.0f×%.0f)" % [zid, inner, r, ax.x, ax.y])
		if r >= prev or absf(ax.x - r) > 0.01:
			mono = false
		prev = r
		# 椭圆环带中点：按归一化半径取（t = 1 在外边界，t = inner/A 在内边界），
		# 45° 斜着取而不是沿 +X —— 椭圆各方向尺度不同，只测一个轴测不出配错
		var mid := ZoneMap.sample_at(zid, PI * 0.25, lerpf(inner / ax.x, 1.0, 0.5))
		if str(ZoneMap.zone_at(mid).get("id", "")) != zid:
			nested = false
	for i in sorted.size() - 1:
		if absf(float((sorted[i] as Dictionary).get("inner", -1.0))
				- float((sorted[i + 1] as Dictionary).get("radius", 0.0))) > 0.01:
			mono = false
	_check("分区 半长轴严格递减 + 环带首尾相接 + 椭圆环内取点取回本层（§6.2-1）",
		mono and nested, "；".join(chain))

	# (3b) 同心相似椭圆：三层长短轴比必须一致（不一致就不是"一张图等比缩放"了）
	var ratio := -1.0
	var similar := true
	for z in ZoneMap.all():
		var a2 := ZoneMap.axes_of(str(z.get("id", "")))
		if a2.x <= 0.0 or a2.y <= 0.0:
			similar = false
			continue
		var k := a2.x / a2.y
		if ratio < 0.0:
			ratio = k
		elif absf(k - ratio) > 1e-3:
			similar = false
	_check("分区 三层同心相似椭圆：长短轴比一致（v2 / v4）", similar,
		"轴比 %.5f" % ratio)

	# (9) 威胁预算 = 分区预算 × 密度系数（§7.3）。预算基数沿用 threat 组的 zone_*
	var base_budget := RustDefs.threat("zone_resource")
	var lo := RustDefs.threat("density_min")
	var hi := RustDefs.threat("density_max")
	var b0 := ZoneMap.budget_of("resource", 0.0)
	var b50 := ZoneMap.budget_of("resource", 50.0)
	var b100 := ZoneMap.budget_of("resource", 100.0)
	_check("分区 预算随密度系数在 %.1f~%.1f 之间缩放（§7.3）" % [lo, hi],
		absf(b0 - base_budget * lo) < 0.001 and absf(b100 - base_budget * hi) < 0.001
		and b0 < b50 and b50 < b100,
		"%.0f → %.0f → %.0f" % [b0, b50, b100])

	# (10) 布局：三个分区共圆心、圆心落在关卡矩形里，半径是正数。
	#      "中心站不站得住"要进真实关卡打射线，headless 自检做不了 —— 看 rust_zone_scan.gd
	var map := load(LEVEL_MAP) as LevelMap
	var inside := 0
	var same_center := true
	var c0 := ZoneMap.center_of(str(sorted[0].get("id", ""))) if not sorted.is_empty() else Vector3.ZERO
	for z in sorted:
		var c := ZoneMap.center_of(str(z.get("id", "")))
		if c.distance_to(c0) > 0.01:
			same_center = false
		if map != null and map.contains(c) and float(z.get("radius", 0.0)) > 0.0:
			inside += 1
	_check("分区 三层共圆心且圆心落在关卡矩形内（地形部分看 rust_zone_scan）",
		map != null and inside == sorted.size() and same_center,
		"%d/%d 圆心 %s" % [inside, sorted.size(), str(c0)])

	# 下面几项跑行为，换一组贴地的小分区
	ZoneMap.clear()
	ZoneMap.register(TEST_ZONE_A, int(ZoneMap.Layer.RESOURCE), Vector2.ZERO, 60.0)
	ZoneMap.register(TEST_ZONE_B, int(ZoneMap.Layer.CITY), Vector2(200.0, 0.0), 60.0)

	# (4) 圆心来自分区表，不是落点
	var g := _spawn_zoned("rust_gnawer", Vector3(10.0, 0.5, 10.0), TEST_ZONE_A)
	await _wait(2)
	var center_ok := g.zone_center() == ZoneMap.center_of(TEST_ZONE_A) \
		and g.zone_center() != g.home and absf(g.zone_radius() - 60.0) < 0.001
	_check("分区 zone_id 有值时圆心是分区中心，不是落点", center_ok,
		"落点 (10,10) 圆心 %s r=%.0f" % [str(g.zone_center()), g.zone_radius()])
	var wp := g.wander_point()
	# 同心环下不再断言"离圆心多远"：游走是在当前位置附近晃、再夹回本层环带，
	# 所以唯一该成立的断言是"游走点仍在本分区内"
	_check("分区 游走点仍落在本分区内（同心环环带口径）",
		str(ZoneMap.zone_at(wp).get("id", "")) == TEST_ZONE_A,
		"游走点 %s 在[%s]" % [str(Vector2(wp.x, wp.z)),
			ZoneMap.layer_name(ZoneMap.layer_at(wp))])

	# (7) 兼容线：没有 zone_id 的单位必须和 S1 之前一模一样
	var g2 := _spawn_gnawer(Vector3(-20.0, 0.5, 0.0), 50.0)
	await _wait(2)
	var legacy := g2.zone().is_empty() and g2.zone_center() == g2.home \
		and absf(g2.zone_radius() - 50.0) < 0.001 and g2.zone_layer() == -1
	_check("分区 zone_id 为空时退回旧行为（36 项兼容线）", legacy,
		"圆心=落点 r=%.0f 层=%s" % [g2.zone_radius(), g2.zone_label()])

	# (5) 屠夫的 zone_bound 走 ZoneMap：别的分区里的声音它不认（§5.4-1）
	NoiseBus.clear()
	var b := _spawn_zoned("rust_butcher", Vector3(0.0, 0.5, 0.0), TEST_ZONE_A) as Butcher
	await _wait(4)
	NoiseBus.emit("explosion", ZoneMap.center_of(TEST_ZONE_B), "other_zone")
	await _wait(30)
	_check("分区 屠夫不响应别的分区里的声音（§5.4-1）",
		b.state == Butcher.St.PATROL, "%s poi=%.1f" % [b.state_name(), b.poi_score()])

	# (6) v4 §3：被仇恨（POI）拉出本分区**不放弃** —— 老断言是"挪出分区就放弃"，
	#     现在反过来：POI 还在就得继续追，收口改由"仇恨断没断"负责
	#     （POI 过期 → LOSE → 人还在外面走 RETURN 回本分区，见 s9_zone_home_smoke）。
	NoiseBus.clear()
	NoiseBus.emit("explosion", Vector3(30.0, 0.0, 0.0), "own_zone")
	await _wait(30)
	var chased := b.state == Butcher.St.CHASE
	# 挪到分区外：POI 还在分区里、也还听得见（爆炸 250 m），所以"继续追"才是对的
	b.place_at(Vector3(0.0, 0.5, 120.0))
	var kept := true
	for _i in 10:
		await _wait(1)
		if b.state != Butcher.St.CHASE:
			kept = false
			break
	_check("分区 被仇恨拉出本分区后继续追击（v4 §3：出界 ≠ 放弃）",
		chased and kept and b.out_of_zone(),
		"追上了=%s → %s 越界=%s" % [str(chased), b.state_name(), str(b.out_of_zone())])

	# (8) 威胁预算开始有账（§7.3）：两簇蜂群记两笔，打掉一簇退一笔
	var cost := RustDefs.threat("swarm")
	ZoneMap.add_threat(TEST_ZONE_A, cost)
	ZoneMap.add_threat(TEST_ZONE_A, cost)
	var booked := absf(ZoneMap.threat_used(TEST_ZONE_A) - cost * 2.0) < 0.001
	ZoneMap.sub_threat(TEST_ZONE_A, cost)
	booked = booked and absf(ZoneMap.threat_used(TEST_ZONE_A) - cost) < 0.001
	_check("分区 注册 2 簇蜂群后威胁账上 %.0f，退一簇剩 %.0f（§7.3）" % [cost * 2.0, cost],
		booked, "%.1f" % ZoneMap.threat_used(TEST_ZONE_A))

	g.queue_free()
	g2.queue_free()
	b.queue_free()
	# 还回真实布局，别把后面（或别的模块）加进来的自检留在小分区上
	ZoneMap.load_from(ZONE_LAYOUT)


# ---------------------------------------------------------------- 产出设备与断供（S4）
## 移植说明 §7 的 11 条。为了不让自检等上几千帧，这里把 `respawn_base` 
## 用数值表覆盖到 0.4 s 级（第 11 条顺带验“覆盖生效 / 清掉回基线”）；
## 预算基数照旧说 `threat.zone_resource`（自检里压到 40，两簇就顶到上限），
## 所以“永远不超过预算”这条依然是真实的数。
const S4_FAST_BASE := 0.4
const S4_FAST_MIN := 0.01
## 自检里资源区的预算基数（真实是 140，两簇就顶到上限，省下 9 簇 90 只虫）
const S4_BUDGET_BASE := 40.0


func _test_s4() -> void:
	# 只要“资源区”一层：圆心压到原点，落点全在自检那块 800×800 的平地上
	ZoneMap.clear()
	ZoneMap.register("resource", int(ZoneMap.Layer.RESOURCE), Vector2.ZERO, 120.0)
	var t := RustTuning.table()
	t.by_key["threat"] = {"zone_resource": S4_BUDGET_BASE}
	
	# (11) 数值表接线：改 respawn_base 立刻生效，清掉回基线
	t.by_key["producer"] = {"respawn_base": S4_FAST_BASE, "respawn_min": S4_FAST_MIN}
	RustTuning.apply()
	var spawner := RustSpawner.new()
	spawner.name = "S4Spawner"
	add_child(spawner)
	var fast := spawner.respawn_interval("resource")
	t.by_key["producer"] = {}
	RustTuning.apply()
	var slow := spawner.respawn_interval("resource")
	t.by_key["producer"] = {"respawn_base": S4_FAST_BASE, "respawn_min": S4_FAST_MIN}
	RustTuning.apply()
	_check("S4-11 配置 respawn_base 改了立刻生效、清掉回基线（§6 数值表接线）",
		fast < 0.1 and absf(slow - 8.0) < 0.001,
		"覆盖 %.3f s / 基线 %.3f s" % [fast, slow])
	
	# 三台设备，彼此拉开 28 m —— NoiseBus 会合并 12 m 内的同类声源，挤一堆就试不出“拆设备很吵”
	var prods: Array[RustProducer] = []
	for i in RustDefs.int_num("producer", "initial_producers", 3):
		var p := (_scene("rust_producer") as PackedScene).instantiate() as RustProducer
		p.zone_id = "resource"
		p.kind = "resource"
		p.name = "S4Producer%d" % i
		add_child(p)
		p.global_position = Vector3(20.0 + float(i) * 28.0, 0.0, 0.0)
		prods.append(p)
	await _wait(2)
	
	# (4) 未断供：打死一簇会补回来，且总威胁不超过分区预算（约束 A 的数量侧防线）
	var budget := ZoneMap.budget_of("resource", 100.0)
	var s1 := spawner.spawn_in("resource", "swarm")
	await _wait(4)
	var had := s1 != null and spawner.alive_count("resource") >= 1
	await _wipe_cluster(s1)
	
	# (5) 分区越空补得越快（§14-9 密度调制）。空 = 刚打完，满 = 把预算填满
	var i_empty := spawner.respawn_interval("resource")
	ZoneMap.add_threat("resource", budget)
	var i_full := spawner.respawn_interval("resource")
	ZoneMap.sub_threat("resource", budget)
	_check("S4-5 分区越空补得越快（§14-9 密度调制）", i_empty < i_full * 0.5,
		"空 %.3f s vs 满 %.3f s" % [i_empty, i_full])
	
	await _tick_for(spawner, 1.0)
	var back := spawner.alive_count("resource")
	var used := ZoneMap.threat_used("resource")
	_check("S4-4 未断供打死一簇会补回来，且不超过预算（约束 A）",
		had and back >= 1 and used <= budget + 0.001,
		"补回 %d 簇，威胁 %.0f/%.0f" % [back, used, budget])
	
	# (10) add / sub 配平：单位死了预算要退回去
	var used0 := ZoneMap.threat_used("resource")
	var s2 := spawner.spawn_in("resource", "swarm")
	await _wait(4)
	var used1 := ZoneMap.threat_used("resource")
	await _wipe_cluster(s2)
	var used2 := ZoneMap.threat_used("resource")
	_check("S4-10 add/sub_threat 配平：单位死后预算被释放",
		absf(used1 - used0 - RustDefs.threat("swarm")) < 0.001
		and absf(used2 - used0) < 0.001,
		"%.0f → %.0f → %.0f" % [used0, used1, used2])
	
	# (7) 啃食者的 depot 归位（§3.4）：指向设备，不是分区中心
	var target := prods[1]
	var g := (_scene("rust_gnawer") as PackedScene).instantiate() as Gnawer
	g.zone_id = "resource"
	add_child(g)
	g.place_at(target.global_position + Vector3(0.0, 0.5, 16.0))
	g.home_zone_radius = 120.0
	# place_at 在 add_child 之后，落点得按新位置重算一次（真实链路里是进 CARRY 时算）
	g._refresh_depot()
	await _wait(3)
	var center := ZoneMap.center_of("resource")
	_check("S4-7 啃食者 depot 指向本分区设备，不再是分区中心（§3.4）",
		g._depot_producer == target
		and g.depot.distance_to(target.global_position) < 0.5
		and g.depot.distance_to(center) > 1.0,
		"depot %s / 设备 %s" % [str(g.depot), str(target.global_position)])
	
	# (8) 把货卸到设备上：产线造出新的自己。
	#    状态机可能被游荡扫描拉走，所以每帧把它按回 CARRY，直到卸完。
	g.global_position = target.global_position + Vector3(0.0, 0.0, 2.0)
	var d0 := target.delivered
	for _i in 240:
		if g.state != Gnawer.St.CARRY and g.state != Gnawer.St.UNLOAD:
			g.state = Gnawer.St.CARRY
			g._carried = ["s4_cargo"]
		await get_tree().physics_frame
		if target.delivered > d0:
			break
	_check("S4-8 啃食者把货卸到设备上（UNLOAD 触发）", target.delivered > d0,
		"delivered %d → %d，状态 %s" % [d0, target.delivered, g.state_name()])
	g.queue_free()
	
	# (9) 拆设备每次发 dismantle 噪音（§6：干活必然招怪）
	NoiseBus.clear()
	var n0 := NoiseBus.total_emitted()
	_s4_hit(prods[0])
	# 当场读一次：场上还有别的发声体（车 / 单位巡逻），等几帧 last_behavior 就被顶掉了
	var bh_hit := NoiseBus.last_behavior()
	await _wait(3)
	var n1 := NoiseBus.total_emitted()
	_check("S4-9 拆设备每次发 dismantle 噪音（§6 干活必然招怪）",
		n1 > n0 and bh_hit == "dismantle",
		"累计发声 %d → %d，拆的当时=%s" % [n0, n1, bh_hit])
	
	# (2) 拆 2 台（还剩 1 台）→ 不断供（§6.2-1：顺序是收益给的，必须拆光）
	_s4_hit(prods[1])
	await _wait(3)
	_check("S4-2 拆 2 台还剩 1 台 → 不断供（必须拆光，§6.2-1）",
		not ZoneMap.supply_cut("resource") and RustProducer.alive_in("resource") == 1,
		"存活 %d 台" % RustProducer.alive_in("resource"))
	
	# (6) 断供前后场上存量一只不少（§7.2：不替玩家做决定）
	var stock_before := spawner.alive_count("resource")
	# (1) 拆光最后一台 → 断供
	_s4_destroyed = false
	prods[2].producer_destroyed.connect(_on_s4_destroyed)
	_s4_hit(prods[2])
	await _wait(3)
	_check("S4-1 拆光 3 台 → supply_cut(resource) == true（断供判定）",
		ZoneMap.supply_cut("resource") and _s4_destroyed
		and RustProducer.alive_in("resource") == 0,
		"断供=%s 信号=%s 存活 %d 台" % [str(ZoneMap.supply_cut("resource")),
			str(_s4_destroyed), RustProducer.alive_in("resource")])
	await _tick_for(spawner, 2.0)
	_check("S4-6 断供前后存量一只不少（没有自动消失计时器，§7.2）",
		spawner.alive_count("resource") == stock_before,
		"%d → %d 簇" % [stock_before, spawner.alive_count("resource")])
	
	# (3) 断供后打死一簇，等 4× 间隔簇数不回来（§3.2 断供唯一的可感知表现）
	var victim := spawner.alive_count("resource")
	await _wipe_one(spawner)
	await _tick_for(spawner, S4_FAST_BASE * 4.0)
	_check("S4-3 断供后打死一簇，等待后簇数不回来（§14-9 核心表现）",
		spawner.alive_count("resource") == victim - 1,
		"%d → %d 簇" % [victim, spawner.alive_count("resource")])
	
	# 收尾：清场 + 还回真实布局与基线，别将小分区留给后面的自检
	for u in spawner._tracked.duplicate():
		await _wipe_cluster(u)
	await _wait(6)
	# 打死的单位要 1.6 s 才 queue_free 完；清不干净就会变成后面锈雾那条的自检视野里的活口
	await _wait(150)
	for u2 in spawner._tracked.duplicate():
		if is_instance_valid(u2):
			u2.queue_free()
	await _wait(60)
	for p in prods:
		if is_instance_valid(p):
			p.queue_free()
	spawner.queue_free()
	await _wait(4)
	t.by_key["producer"] = {}
	t.by_key["threat"] = {}
	RustTuning.apply()
	ZoneMap.load_from(ZONE_LAYOUT)


# ---------------------------------------------------------------- S7 能源区 / 主城实体

func _test_s7() -> void:
	print("[S7] 能源区设施 / 主城防御设备 / 主城核心")
# 真实三个分区的中心离出生点 400 m，这块 800×800 的平地装不下，
	# 于是照 S4 的办法自己搭两层小分区：能源区在 +X，主城在 -X
	ZoneMap.clear()
	ZoneMap.register("s7_energy", int(ZoneMap.Layer.ENERGY), Vector2(300.0, 0.0), 100.0)
	ZoneMap.register("s7_city", int(ZoneMap.Layer.CITY), Vector2(-300.0, 0.0), 100.0)
	# 替身得是场上唯一的 "player"，否则炮塔 / 核心会扑到上一个自检留下的节点上
	for old in get_tree().get_nodes_in_group("player"):
		if is_instance_valid(old):
			old.remove_from_group("player")

	# 能源区：两台能源设施。拆光它们 = 全场防御断电（设定 §6.2-3）
	var eprod: Array[RustProducer] = []
	for i in 2:
		var p := (_scene("rust_producer") as PackedScene).instantiate() as RustProducer
		p.zone_id = "s7_energy"
		p.kind = "energy"
		p.name = "S7Energy%d" % i
		add_child(p)
		p.global_position = Vector3(276.0 + float(i) * 48.0, 0.0, 0.0)
		eprod.append(p)

	# 主城：炮塔 / 护盾发生器 / 电磁干扰器 + 一台核心
	# 朝向故意不是 0：炮塔转向那段曾经把「角差」当成「目标角」，只有目标正好在
	# base_yaw = 0 的方向上才碰巧瞄得准 —— 真机里炮塔永远锁不上人
	var turret := _s7_defense("turret", Vector3(-300.0, 0.0, 24.0), 40.0)
	var shield := _s7_defense("shield", Vector3(-300.0, 0.0, 0.0), 0.0)
	var jammer := _s7_defense("jammer", Vector3(-300.0, 0.0, -24.0), 0.0)
	var core := (_scene("rust_core") as PackedScene).instantiate() as RustCore
	core.zone_id = "s7_city"
	core.name = "S7Core"
	add_child(core)
	core.global_position = Vector3(-326.0, 0.0, 0.0)

	# 替身：既是炮塔射界里的目标，也是后面背核心的人
	var runner := StubRunner.new()
	runner.name = "S7Runner"
	runner.body = StubBody.new()
	runner.body.name = "Attributes"
	runner.add_child(runner.body)
	add_child(runner)
	runner.add_to_group("player")
	var t_yaw := deg_to_rad(turret.base_yaw)
	runner.global_position = turret.global_position + Vector3(sin(t_yaw), 0.0, cos(t_yaw)) * 12.0
	await _wait(4)

	var sm := RustDefs.num("defense", "shield_mult", 0.5)

	# (1) 通电：三种设备共用能源区这一个开关
	_check("S7-1 能源设施在 → 全场防御通电：护盾减伤生效、干扰器生效（§6.2-3）",
		RustDefense.powered()
		and absf(RustDefense.shield_mult(core.global_position) - sm) < 0.001
		and RustDefense.jamming_at(jammer.global_position),
		"通电=%s 护盾倍率=%.2f 干扰=%s" % [str(RustDefense.powered()),
			RustDefense.shield_mult(core.global_position),
			str(RustDefense.jamming_at(jammer.global_position))])

	# (2) 拆光能源区 → 全场断电（不是难度微调，是一整类敌人同时消失）
	_s4_hit(eprod[0])
	await _wait(3)
	var half_on := RustDefense.powered()
	_s4_hit(eprod[1])
	await _wait(3)
	_check("S7-2 拆光能源区设施 → 全场防御断电（设定 §6.2-3 拆能源区=卸甲）",
		half_on and not RustDefense.powered() and ZoneMap.energy_cut("s7_energy")
		and absf(RustDefense.shield_mult(core.global_position) - 1.0) < 0.001
		and not RustDefense.jamming_at(jammer.global_position),
		"拆一台仍通电=%s，拆光后 护盾=%.2f 干扰=%s" % [str(half_on),
			RustDefense.shield_mult(core.global_position),
			str(RustDefense.jamming_at(jammer.global_position))])

	# (3) 断电的炮塔：连锁都不锁
	NoiseBus.clear()
	var hits_off := runner.body.hits
	await _wait(90)
	_check("S7-3 断电后炮塔不锁不开火（一整类敌人同时消失）",
		turret.lock_time <= 0.001 and runner.body.hits == hits_off
		and NoiseBus.last_behavior() != "turret_fire",
		"锁定 %.2f s，开火 %d 次，上次=%s" % [turret.lock_time,
			runner.body.hits - hits_off, NoiseBus.last_behavior()])

	# (4) 修回一台 → 立刻复电（断电是开关，不是血量）
	eprod[0].gm_repair()
	await _wait(3)
	_check("S7-4 修回一台能源设施 → 立刻复电（断电是开关不是血量）",
		RustDefense.powered() and not ZoneMap.energy_cut("s7_energy"),
		"通电=%s energy_cut=%s" % [str(RustDefense.powered()),
			str(ZoneMap.energy_cut("s7_energy"))])

	# (5) 通电的炮塔：射界内锁定 → 开火，伤害走和锈潮同一条结算链
	NoiseBus.clear()
	var hits_on := runner.body.hits
	var fired := false
	for _i in 150:
		await get_tree().physics_frame
		if NoiseBus.last_behavior() == "turret_fire":
			fired = true
		if runner.body.hits > hits_on:
			break
	_check("S7-5 通电后炮塔在射界内锁定并开火，伤害走同一条结算链（§6.2 区域拒止）",
		fired and runner.body.hits > hits_on and turret.lock_time > 0.0,
		"开火=%s 命中 %d 次（每发 %.0f）" % [str(fired), runner.body.hits - hits_on,
			RustDefs.num("defense", "turret_damage", 12.0)])

	# (6) 护盾：罩内伤害 ×shield_mult，拆掉护盾后恢复
	var d_covered := DamageInfo.new()
	d_covered.damage_value = 100.0
	core.hurt(d_covered)
	var in_shield := d_covered.final_damage
	_s7_hit_defense(shield)
	await _wait(3)
	var d_bare := DamageInfo.new()
	d_bare.damage_value = 100.0
	core.hurt(d_bare)
	var no_shield := d_bare.final_damage
	_check("S7-6 护盾罩内伤害 ×shield_mult，拆掉护盾后恢复（§6.2 拆设备变慢）",
		absf(in_shield - 100.0 * sm) < 0.5 and absf(no_shield - 100.0) < 0.5
		and absf(RustDefense.shield_mult(core.global_position) - 1.0) < 0.001,
		"罩内 %.1f → 拆掉后 %.1f（裸伤 100）" % [in_shield, no_shield])

	# (7) 核心被拆：掉多个核心级战利品，核心本体不消失、全程留在广播里
	var loot_before: Array = []
	for w in get_tree().get_nodes_in_group("world_items"):
		loot_before.append(w)
	var loot0 := loot_before.size()
	_s7_core_down = false
	core.core_destroyed.connect(_on_s7_core_destroyed)
	_s7_hit_core(core)
	await _wait(4)
	var loot1 := get_tree().get_nodes_in_group("world_items").size()
	var want_loot := RustDefs.int_num("core", "loot_count", 3)
	_check("S7-7 核心被拆：掉多个核心级战利品，核心仍在核心组/广播里（§7.4 / §6.5-1）",
		core.destroyed and _s7_core_down and loot1 - loot0 >= want_loot
		and core.is_in_group("core") and core.is_in_group("map_marker"),
		"战利品 %d → %d（要 ≥%d），仍在广播=%s" % [loot0, loot1, want_loot,
			str(core.is_in_group("map_marker"))])

	# (8) 走近自动背上 → 徒步变慢
	runner.global_position = core.global_position + Vector3(1.0, 0.0, 1.0)
	await _wait(4)
	var fm := RustDefs.num("core", "foot_mult", 0.6)
	_check("S7-8 走近自动背上核心，携带者徒步变慢（§6.5-2 核心会拖慢你）",
		RustCore.carried_by(runner) and core.carrier == runner
		and absf(RustCore.carrier_speed_mult(runner) - fm) < 0.001,
		"背着=%s 徒步倍率=%.2f" % [str(RustCore.carried_by(runner)),
			RustCore.carrier_speed_mult(runner)])

	# (9) 携带者被杀 → 核心掉在他脚边，谁先到谁拿
	var died_at := runner.global_position
	var kill := DamageInfo.new()
	kill.damage_value = 9999.0
	runner.body.take_damage(kill)
	await _wait(4)
	var drop_d := Vector2(core.global_position.x - died_at.x,
		core.global_position.z - died_at.z).length()
	_check("S7-9 携带者被杀 → 核心掉在他脚边，可被截胡（§6.5-3）",
		core.carrier == null and not RustCore.carried_by(runner) and drop_d < 3.0
		and core.is_in_group("map_marker"),
		"离死者 %.1f m，仍在广播=%s" % [drop_d, str(core.is_in_group("map_marker"))])

	# 收尾：清干净，还回真实分区布局，别把小分区留给后面的锈雾自检
	for n in [runner, core, turret, shield, jammer]:
		if is_instance_valid(n):
			n.queue_free()
	for p in eprod:
		if is_instance_valid(p):
			p.queue_free()
	for w in get_tree().get_nodes_in_group("world_items"):
		if is_instance_valid(w) and not loot_before.has(w):
			w.queue_free()
	await _wait(60)
	ZoneMap.load_from(ZONE_LAYOUT)
	await _wait(2)


func _on_s7_core_destroyed(_zone_id: String) -> void:
	_s7_core_down = true


## S7 用：在主城摆一台防御设备
func _s7_defense(kind: String, at: Vector3, yaw: float) -> RustDefense:
	var d := (_scene("rust_defense") as PackedScene).instantiate() as RustDefense
	d.zone_id = "s7_city"
	d.kind = kind
	d.base_yaw = yaw
	d.name = "S7%s" % kind.capitalize()
	add_child(d)
	d.global_position = at
	return d


## S7 用：一下把防御设备 / 核心打掉
func _s7_hit_defense(d: RustDefense) -> void:
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	d.hurt(info)


func _s7_hit_core(c: RustCore) -> void:
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	c.hurt(info)


func _on_s4_destroyed(_zone_id: String, _kind: String) -> void:
	_s4_destroyed = true


## 一下把一台设备打掉（工程域的快拆还没来，今天只能挨枪）
func _s4_hit(p: RustProducer) -> void:
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	p.hurt(info)


## 把一簇蜂群打光（个体是独立实体，要一只一只打）
func _wipe_cluster(s: RustUnit) -> void:
	if s == null or not is_instance_valid(s):
		return
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	var sw := s as Swarm
	if sw != null:
		for u in sw.units().duplicate():
			if is_instance_valid(u):
				(u as SwarmUnit).hurt(info)
	await _wait(6)


## 打光补簇管线里存活的一簇
func _wipe_one(sp: RustSpawner) -> void:
	for u in sp._tracked.duplicate():
		if is_instance_valid(u) and u.alive:
			await _wipe_cluster(u)
			return


## 手工驱动补簇：自检里没人调 `tick()`，所以自己按固定步长跑
func _tick_for(sp: RustSpawner, seconds: float) -> void:
	var step := 0.05
	for _i in int(seconds / step):
		sp.tick(step)
		await get_tree().physics_frame


# ---------------------------------------------------------------- 工具

## 摆一只绑分区的单位（S1）。`place_at()` 之后才给 zone_id：圆心半径去查表，
## `home` 只是旧行为的兜底。
func _spawn_zoned(scene_name: String, pos: Vector3, zone: String) -> RustUnit:
	var u := (_scene(scene_name) as PackedScene).instantiate() as RustUnit
	add_child(u)
	u.place_at(pos)
	u.zone_id = zone
	return u


func _spawn_swarm(pos: Vector3, zone: float) -> Swarm:
	var s := (_scene("rust_swarm") as PackedScene).instantiate() as Swarm
	add_child(s)
	s.place_at(pos)
	s.home_zone_radius = zone
	return s


func _spawn_gnawer(pos: Vector3, zone: float) -> Gnawer:
	var g := (_scene("rust_gnawer") as PackedScene).instantiate() as Gnawer
	add_child(g)
	g.place_at(pos)
	g.home_zone_radius = zone
	return g


func _spawn_butcher(pos: Vector3, zone: float) -> Butcher:
	var b := (_scene("rust_butcher") as PackedScene).instantiate() as Butcher
	add_child(b)
	b.place_at(pos)
	b.home_zone_radius = zone
	return b


func _spawn_wreck(pos: Vector3) -> RustWreck:
	var w := (_scene("rust_wreck") as PackedScene).instantiate() as RustWreck
	add_child(w)
	w.global_position = pos
	return w


func _spawn_husk(pos: Vector3, zone: float) -> Husk:
	var h := (_scene("rust_husk") as PackedScene).instantiate() as Husk
	add_child(h)
	h.place_at(pos)
	h.home_zone_radius = zone
	return h


func _spawn_car(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


func _new_driver() -> TestDriver:
	var d := TestDriver.new()
	add_child(d)
	return d


func _scene(name: String) -> PackedScene:
	return load("res://games/duckov/scenes/%s.tscn" % name) as PackedScene


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame


func _check(what: String, ok: bool, detail := "") -> void:
	if not ok:
		_bad += 1
	var line := "  %-42s %s  %s" % [what, "OK " if ok else "BAD", detail]
	_lines.append(line)
	print(line)


func _finish() -> void:
	print("[rust] %s  失败项=%d" % ["全部通过" if _bad == 0 else "有失败项", _bad])
	get_tree().quit(0 if _bad == 0 else 1)
