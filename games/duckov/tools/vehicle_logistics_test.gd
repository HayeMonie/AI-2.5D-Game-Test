extends Node3D
## 载具乙线后勤自检（V-41）：专属弹槽 / 装卸 / 载重 / 油料 / 加油换油 / 残骸回收 / HUD 文案。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_logistics_test.tscn
##
## 结构照 `vehicle_test.gd`：`_physics_process` 按 `_phase` 推进，带 await 的阶段用 `_busy` 挡重入；
## `_check()` 即时打印 OK/BAD，末尾只打一行汇总，然后 quit(0/1)。
## 替身驾驶员用 `tools/test_driver.gd`；需要背包 / 移动读数 / 按键的地方用下面的 `PackDriver`
## （只在测试里扩一层，不改 TestDriver 本身）。
## 本轮没做的乙线条目（V-36 油罐车 / V-37 / V-39 / V-40 / V-55 核心挂载）不在这里断言。

const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehicleDrive := preload("res://games/duckov/scripts/vehicle/vehicle_drive.gd")
const VehicleSalvage := preload("res://games/duckov/scripts/vehicle/vehicle_salvage.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")

## 带背包、移动读数和按键的替身：VehicleManager 的 G / X 流程要这几样
class PackDriver extends TestDriver:
	var inventory: Inventory = Inventory.new(12, 4)
	var pressed := ""

	func get_speed() -> float:
		return 0.0

	func just_pressed(action: String) -> bool:
		return action == pressed


var _phase := 0
var _busy := false
var _n := 0
var _bad := 0
var _mgr: VehicleManager = null


func _ready() -> void:
	_build_ground()
	_mgr = VehicleManager.new()
	add_child(_mgr)
	print("[logistics] start")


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
	if _busy:
		return
	match _phase:
		0: _run(_test_ammo_slots)
		1: _run(_test_transfer)
		2: _run(_test_load)
		3: _run(_test_octane)
		4: _run(_test_refuel)
		5: _run(_test_salvage)
		6: _run(_test_ui)
		_: _finish()


## 每个阶段都包一层闸：阶段函数里有 await，不挡的话每帧会再起一个协程
func _run(step: Callable) -> void:
	_busy = true
	await step.call()
	_phase += 1
	_busy = false


# ---------------------------------------------------------------- V-31 专属弹药槽

func _test_ammo_slots() -> void:
	var p := _make("vehicle_pickup", Vector3(0.0, 0.4, 0.0))
	var b := _make("vehicle_buggy", Vector3(10.0, 0.4, 0.0))
	var a := _make("vehicle_apc", Vector3(20.0, 0.4, 0.0))
	var s := _make("vehicle_sedan", Vector3(30.0, 0.4, 0.0))
	_check("弹槽 皮卡 2 / 越野 1 / 装甲 3 / 轿车无",
		VehicleCargo.ammo_slots(p) == 2 and VehicleCargo.ammo_slots(b) == 1
		and VehicleCargo.ammo_slots(a) == 3 and s.ammo_bay() == null
		and p.ammo_bay() != null and p.ammo_bay().capacity == 2)
	_check("弹槽 从后备箱划出（总格不变，战利品格 = 总 − 弹槽）",
		p.trunk_slots() == 12 and p.trunk().capacity == 10
		and b.trunk().capacity == 3 and a.trunk().capacity == 7 and s.trunk().capacity == 8)
	var who := _driver_near(p)
	var pack := who.inventory
	VehicleItems.add_to(pack, VehicleItems.jerrycan(), 1)
	_check("弹槽 只收弹药箱",
		VehicleCargo.begin_transfer(p, who, pack, 0, p.ammo_bay()) == "专属弹槽只放弹药箱")
	pack.cells[0] = null
	# 战利品格里的弹药箱是货：弹仓打空也不会被枪吃掉
	VehicleItems.add_to(p.trunk(), VehicleItems.ammo_box(), 2)
	p._hp_ammo = 1
	p._hp_timer = 0.0
	var fired := p.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0))
	p._hp_timer = 0.0
	var dry := not p.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0))
	_check("弹槽 挂点不从战利品格取弹（打空即哑火）", fired and dry and p.hardpoint_ammo() == 0
		and p.trunk().count_of_id(VehicleItems.ID_AMMO_BOX) == 2)
	VehicleItems.add_to(pack, VehicleItems.ammo_box(), 1)
	var moved := VehicleCargo.deposit_box(p, pack, 1)
	p._hp_timer = 0.0
	var fed_shot := p.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0))
	_check("弹槽 弹仓打空从弹槽续弹（这一下不出膛、有续弹耗时）",
		moved == 1 and not fed_shot and p.hardpoint_ammo() == 100
		and VehicleCargo.bay_boxes(p) == 0 and p.hardpoint_reserve() == 0 and p._hp_timer > 0.0)
	VehicleItems.add_to(pack, VehicleItems.ammo_box(), 1)
	VehicleCargo.deposit_box(b, pack, 1)
	b._hp_ammo = 0
	var fed := VehicleCargo.feed_hardpoint(b)
	_check("弹槽 越野 60 发弹仓：一箱续满，余 40 发留弹槽",
		fed == 60 and b.hardpoint_ammo() == 60 and b.hardpoint_reserve() == 40)
	# G 补弹：弹药箱先进弹槽，再续进弹仓；旧"按余量夹、不溢出"仍成立
	var p2 := _make("vehicle_pickup", Vector3(40.0, 0.4, 0.0))
	var g := _driver_near(p2)
	VehicleItems.add_to(g.inventory, VehicleItems.ammo_box(), 1)
	p2._hp_ammo = 99
	_mgr._start_supply(p2, g)
	var kind := _mgr._supply_kind
	await _tick_mgr(10)
	_check("弹槽 G 补弹：箱子进弹槽 → 弹仓续满 → 余量留弹槽",
		kind == "ammo" and p2.hardpoint_ammo() == 100 and p2.hardpoint_reserve() == 99
		and g.inventory.count_of_id(VehicleItems.ID_AMMO_BOX) == 0)
	p2._hp_ammo = 99
	_check("弹槽 reload_hardpoint 仍按余量夹（不溢出）", p2.reload_hardpoint(100) == 1
		and p2.hardpoint_ammo() == 100)
	for v in [p, b, a, s, p2]:
		(v as Node).queue_free()
	for d in [who, g]:
		(d as Node).queue_free()


# ---------------------------------------------------------------- V-32 装卸

func _test_transfer() -> void:
	var v := _make("vehicle_van", Vector3(0.0, 0.4, 40.0))
	await _frames(10)
	var who := _driver_near(v)
	var pack := who.inventory
	VehicleItems.add_to(pack, VehicleItems.jerrycan(), 3)
	v._speed = 3.0
	var refused := VehicleCargo.begin_transfer(v, who, pack, 0, v.trunk())
	v._speed = 0.0
	_check("装卸 行驶中不可装卸", refused.contains("行驶"))
	var ok0 := VehicleCargo.begin_transfer(v, who, pack, 0, v.trunk()) == ""
	await _frames(30)
	var mid := VehicleCargo.busy(v) and v.trunk().used_count() == 0
	var n := 30
	while VehicleCargo.busy(v) and n < 200:
		await _frames(1)
		n += 1
	_check("装卸 停车读条 1.5s 后才搬过去", ok0 and mid and n >= 80
		and v.trunk().count_of_id(VehicleItems.ID_JERRYCAN) == 3 and pack.used_count() == 0)
	VehicleCargo.begin_transfer(v, who, v.trunk(), 0, pack)
	await _frames(20)
	v.damage_part("hull", 5.0)
	await _frames(2)
	_check("装卸 车受击打断（东西没动）", not VehicleCargo.busy(v)
		and str(v._xfer_note).contains("受击") and v.trunk().used_count() == 1)
	VehicleCargo.begin_transfer(v, who, v.trunk(), 0, pack)
	await _frames(5)
	v._speed = 2.0
	await _frames(2)
	_check("装卸 读条中车动了就打断", not VehicleCargo.busy(v)
		and str(v._xfer_note).contains("行驶") and v.trunk().used_count() == 1)
	v._speed = 0.0
	await _frames(30)
	# 乘员也能装卸（旧限制"车上不能搬后备箱"已放开）
	var rider := PackDriver.new()
	add_child(rider)
	v.enter(rider, 0)
	var ok1 := VehicleCargo.begin_transfer(v, rider, v.trunk(), 0, rider.inventory) == ""
	await _frames(110)
	_check("装卸 乘员停车也能装卸", ok1 and not VehicleCargo.busy(v)
		and rider.inventory.count_of_id(VehicleItems.ID_JERRYCAN) == 3)
	# X 键：车上按 X 能开后备箱（停车）；车一动面板就收起
	var ui := VehicleUI.new()
	add_child(ui)
	_mgr.ui = ui
	rider.pressed = "vehicle_trunk"
	_mgr._handle_keys(rider, v, null)
	var opened := ui.is_trunk_open()
	v._speed = 2.0
	await _frames(3)
	var closed := not ui.is_trunk_open()
	v._speed = 0.0
	await _frames(30)
	ui.close_trunk()
	v._speed = 2.0
	_mgr._handle_keys(rider, v, null)
	var blocked := not ui.is_trunk_open() and _mgr._supply_text.contains("行驶")
	v._speed = 0.0
	rider.pressed = ""
	_check("装卸 车上按 X 停车可开后备箱，车动即收起，行驶中拒开", opened and closed and blocked)
	_mgr.ui = null
	ui.queue_free()
	v.exit(rider)
	rider.queue_free()
	who.queue_free()
	v.queue_free()


# ---------------------------------------------------------------- V-33 载重

func _test_load() -> void:
	var base_ok := true
	var x := 0.0
	for id in VehicleDefs.ORDER:
		var t := _make(String(id), Vector3(x, 0.4, 80.0))
		x += 8.0
		var d := VehicleDefs.get_def(String(id))
		if t.load_ratio() != 0.0 or t.accel_rate() != float(d.get("accel", -1.0)) \
				or VehicleDrive.turn_rate(t) != float(d.get("turn_rate", -1.0)) \
				or VehicleCargo.burn_mult(t) != 1.0:
			base_ok = false
			print("    ! %s 空载数值有偏差" % String(id))
		t.queue_free()
	_check("载重 六档空载 load=0，accel / turn_rate / 油耗逐字不变", base_ok)
	var v := _make("vehicle_van", Vector3(0.0, 0.4, 100.0))
	var acc0 := v.accel_rate()
	var turn0 := VehicleDrive.turn_rate(v)
	_fill(v.trunk(), 8)
	var half_acc := v.accel_rate()
	var half_turn := VehicleDrive.turn_rate(v)
	var half_burn := VehicleCargo.burn_mult(v)
	if not (is_equal_approx(v.load_ratio(), 0.5) and is_equal_approx(half_acc, acc0 * 0.875)
			and is_equal_approx(half_turn, turn0 * 1.15) and is_equal_approx(half_burn, 1.2)):
		print("    ! 半载 读数 load=%.4f accel=%.4f/%.4f turn=%.4f/%.4f burn=%.4f"
			% [v.load_ratio(), half_acc, acc0 * 0.875, half_turn, turn0 * 1.15, half_burn])
	_check("载重 半载 load=0.5：accel ×0.875 / turn_rate ×1.15 / 油耗 ×1.2",
		is_equal_approx(v.load_ratio(), 0.5) and is_equal_approx(half_acc, acc0 * 0.875)
		and is_equal_approx(half_turn, turn0 * 1.15)
		and is_equal_approx(half_burn, 1.2))
	_fill(v.trunk(), 16)
	var full_acc := v.accel_rate()
	var full_turn := VehicleDrive.turn_rate(v)
	var full_burn := VehicleCargo.burn_mult(v)
	if not (is_equal_approx(v.load_ratio(), 1.0) and is_equal_approx(full_acc, acc0 * 0.75)
			and is_equal_approx(full_turn, turn0 * 1.3) and is_equal_approx(full_burn, 1.4)):
		print("    ! 满载 读数 load=%.4f accel=%.4f/%.4f turn=%.4f/%.4f burn=%.4f"
			% [v.load_ratio(), full_acc, acc0 * 0.75, full_turn, turn0 * 1.3, full_burn])
	_check("载重 满载 load=1：accel ×0.75 / turn_rate ×1.3 / 油耗 ×1.4",
		is_equal_approx(v.load_ratio(), 1.0) and is_equal_approx(full_acc, acc0 * 0.75)
		and is_equal_approx(full_turn, turn0 * 1.3)
		and is_equal_approx(full_burn, 1.4))
	var p := _make("vehicle_pickup", Vector3(20.0, 0.4, 100.0))
	var pk := Inventory.new(4, 4)
	VehicleItems.add_to(pk, VehicleItems.ammo_box(), 1)
	VehicleCargo.deposit_box(p, pk, 1)
	_check("载重 专属弹槽也算占格（总格 = 档位 trunk）", is_equal_approx(p.load_ratio(), 1.0 / 12.0))
	p.queue_free()
	# 曲线：空载 / 满载两台面包车同时全油门 60 帧，满载的跑得更近
	var e := _make("vehicle_van", Vector3(40.0, 0.4, 100.0))
	await _frames(20)
	var de := _new_driver()
	var df := _new_driver()
	e.enter(de, 0)
	v.enter(df, 0)
	var e0 := e.global_position
	var f0 := v.global_position
	de.input = Vector2(0.0, 1.0)
	df.input = Vector2(0.0, 1.0)
	await _frames(60)
	var dist_e := e.global_position.distance_to(e0)
	var dist_f := v.global_position.distance_to(f0)
	print("    载重曲线 60 帧：空载 %.2f m / 满载 %.2f m" % [dist_e, dist_f])
	_check("载重 满载加速更慢（同样 60 帧跑得更近）", dist_f < dist_e * 0.95 and dist_f > 0.1)
	e.queue_free()
	v.queue_free()
	de.queue_free()
	df.queue_free()


# ---------------------------------------------------------------- V-34 油料类型

func _test_octane() -> void:
	var r := _make("vehicle_buggy", Vector3(0.0, 0.4, 140.0))
	var o := _make("vehicle_buggy", Vector3(10.0, 0.4, 140.0))
	var spd0 := r.max_speed()
	var acc0 := r.accel_rate()
	_check("油料 出厂普通燃油，乘区 = 1", r.fuel_type == VehicleFuel.REGULAR
		and VehicleFuel.speed_mult(r) == 1.0 and VehicleFuel.accel_mult(r) == 1.0
		and VehicleFuel.burn_mult(r) == 1.0)
	o.fuel_type = VehicleFuel.OCTANE
	_check("油料 高辛烷：极速 ×1.08 / 加速 ×1.15 / 油耗 ×1.25",
		is_equal_approx(o.max_speed(), spd0 * 1.08) and is_equal_approx(o.accel_rate(), acc0 * 1.15)
		and is_equal_approx(VehicleFuel.burn_mult(o), 1.25))
	await _frames(20)
	var dr := _new_driver()
	var dn := _new_driver()
	r.enter(dr, 0)
	o.enter(dn, 0)
	var r0 := r.global_position
	var o0 := o.global_position
	var fr := r.fuel
	var fo := o.fuel
	dr.input = Vector2(0.0, 1.0)
	dn.input = Vector2(0.0, 1.0)
	await _frames(90)
	var used_r := fr - r.fuel
	var used_o := fo - o.fuel
	var dist_r := r.global_position.distance_to(r0)
	var dist_o := o.global_position.distance_to(o0)
	print("    油料实跑：普通 %.2f m / %.2f 油；高辛烷 %.2f m / %.2f 油"
		% [dist_r, used_r, dist_o, used_o])
	_check("油料 实跑：高辛烷跑得更远、更费油",
		dist_o > dist_r and used_o > used_r * 1.2)
	r.queue_free()
	o.queue_free()
	dr.queue_free()
	dn.queue_free()


# ---------------------------------------------------------------- V-35 加油与换油

func _test_refuel() -> void:
	var s := _make("vehicle_sedan", Vector3(0.0, 0.4, 180.0))
	s.fuel = 50.0
	var a := s.refuel_with(50.0, VehicleFuel.REGULAR)
	var mix := s.refuel_with(50.0, VehicleFuel.OCTANE)
	_check("加油 同类可加，不同油不能混加", is_equal_approx(a, 50.0) and mix == 0.0
		and is_equal_approx(s.fuel, 100.0) and s.fuel_type == VehicleFuel.REGULAR)
	var drained := s.siphon()
	var b := s.refuel_with(50.0, VehicleFuel.OCTANE)
	_check("加油 抽干后可以换油", is_equal_approx(drained, 100.0)
		and is_equal_approx(b, 50.0) and s.fuel_type == VehicleFuel.OCTANE)
	# G 补给：普通油桶照旧 2s 读条
	var s3 := _make("vehicle_sedan", Vector3(10.0, 0.4, 180.0))
	var g := _driver_near(s3)
	s3.fuel = 60.0
	VehicleItems.add_to(g.inventory, VehicleItems.jerrycan(), 1)
	_mgr._start_supply(s3, g)
	var k1 := _mgr._supply_kind
	await _tick_mgr(3)
	var mid := is_equal_approx(s3.fuel, 60.0)
	await _tick_mgr(2)
	_check("加油 油桶注入保留 2s 读条", k1 == "fuel" and mid and is_equal_approx(s3.fuel, 110.0)
		and s3.fuel_type == VehicleFuel.REGULAR and _mgr._supply_kind == "")
	# 换油：手里只有高辛烷 → 先抽油（siphon_time）→ 自动接着换注
	var s2 := _make("vehicle_sedan", Vector3(20.0, 0.4, 180.0))
	var h := _driver_near(s2)
	s2.fuel = 60.0
	VehicleItems.add_to(h.inventory, VehicleItems.jerrycan_octane(), 1)
	_mgr._start_supply(s2, h)
	var k2 := _mgr._supply_kind
	var steps := int(ceilf(VehiclePartsX.num("siphon_time", s2.def_id) / 0.5))
	await _tick_mgr(steps)
	var after_siphon := _mgr._supply_kind == "fuel" and s2.fuel == 0.0 \
		and h.inventory.count_of_id(VehicleItems.ID_JERRYCAN) == 1
	_check("换油 先抽干旧油（抽出的油按整桶回背包）", k2 == "siphon" and after_siphon)
	await _tick_mgr(5)
	_check("换油 抽完接着注入高辛烷", is_equal_approx(s2.fuel, 50.0)
		and s2.fuel_type == VehicleFuel.OCTANE
		and h.inventory.count_of_id(VehicleItems.ID_JERRYCAN_OCTANE) == 0)
	for v in [s, s2, s3]:
		(v as Node).queue_free()
	g.queue_free()
	h.queue_free()


# ---------------------------------------------------------------- V-38 残骸回收

func _test_salvage() -> void:
	var w := _make("vehicle_pickup", Vector3(0.0, 0.4, 220.0))
	var pk := Inventory.new(4, 4)
	VehicleItems.add_to(pk, VehicleItems.ammo_box(), 1)
	VehicleCargo.deposit_box(w, pk, 1)
	var fuel0 := w.fuel
	var rounds0 := w.hardpoint_ammo() + w.hardpoint_reserve()
	w.apply_damage(99999.0)
	var host = VehicleSalvage.host_of(w)
	_check("回收 损毁后挂上可搜的回收点", w.destroyed and host != null and host.search != null)
	if host == null:
		w.queue_free()
		return
	var inv: Inventory = host.salvage_contents()
	var cans := inv.count_of_id(VehicleItems.ID_JERRYCAN)
	var boxes := inv.count_of_id(VehicleItems.ID_AMMO_BOX)
	var kits := inv.count_of_id(VehicleItems.ID_REPAIR_KIT)
	var scrap := inv.count_of_id("mat_scrap")
	var scrap_ok := scrap >= 2 and scrap <= 3
	if ItemRegistry.item_by_id("mat_scrap") == null:
		scrap_ok = scrap == 0
	_check("回收 产出符合掉落表（零件 2~3 / 维修包 0~1 / 残油 / 剩余弹药）",
		scrap_ok and kits >= 0 and kits <= 1
		and cans == VehicleSalvage.fuel_cans(w.def_id, fuel0) and cans == 1
		and boxes == VehicleSalvage.ammo_boxes(w.def_id, rounds0) and boxes == 1)
	print("    回收产出：零件 %d / 维修包 %d / 油桶 %d / 弹药箱 %d" % [scrap, kits, cans, boxes])
	_check("回收 走 SearchState 协议（能被就近搜到，条目 = 内容）",
		host.can_search() and host.search_entries().size() == inv.used_count()
		and SearchState.nearest(w.global_position) == host.search)
	var o := _make("vehicle_buggy", Vector3(20.0, 0.4, 220.0))
	o.fuel_type = VehicleFuel.OCTANE
	o.apply_damage(99999.0)
	var oh = VehicleSalvage.host_of(o)
	var oinv: Inventory = oh.salvage_contents() if oh != null else Inventory.new(1, 1)
	_check("回收 残油按油料类型回桶（高辛烷车回高辛烷油桶）",
		oinv.count_of_id(VehicleItems.ID_JERRYCAN_OCTANE) == 1
		and oinv.count_of_id(VehicleItems.ID_JERRYCAN) == 0)
	var m := _make("vehicle_moto", Vector3(30.0, 0.4, 220.0))
	m.fuel = 0.0
	m.apply_damage(99999.0)
	var mh = VehicleSalvage.host_of(m)
	var minv: Inventory = mh.salvage_contents() if mh != null else Inventory.new(1, 1)
	_check("回收 油箱空 / 没挂点就不出油桶和弹药箱", mh != null
		and minv.count_of_id(VehicleItems.ID_JERRYCAN) == 0
		and minv.count_of_id(VehicleItems.ID_AMMO_BOX) == 0)
	w.consume()
	_check("回收 被啃食者拆完后清空、不可再搜", not host.can_search()
		and host.salvage_contents().used_count() == 0 and host.search_invalidated())
	for v in [w, o, m]:
		(v as Node).queue_free()
	await _frames(2)


# ---------------------------------------------------------------- V-42 HUD 文案

func _test_ui() -> void:
	var s := _make("vehicle_sedan", Vector3(0.0, 0.4, 260.0))
	var p := _make("vehicle_pickup", Vector3(10.0, 0.4, 260.0))
	var t0 := VehicleUI.fuel_value(s)
	s.fuel_type = VehicleFuel.OCTANE
	var t1 := VehicleUI.fuel_value(s)
	s.fuel = 0.0
	var t2 := VehicleUI.fuel_value(s)
	_check("HUD 油量行带类型（普通 / 高辛烷 / 空）",
		t0.contains("普通燃油") and t1.contains("高辛烷") and t2.contains("空"))
	var pk := Inventory.new(4, 4)
	VehicleItems.add_to(pk, VehicleItems.ammo_box(), 1)
	VehicleCargo.deposit_box(p, pk, 1)
	var a := VehicleUI.ammo_value(p)
	_check("HUD 车炮行显示专属弹槽与备弹", a.contains("100/100") and a.contains("槽1")
		and a.contains("备100"))
	# 工程师席提示「V 车内维修」，司机席没有
	var apc := _make("vehicle_apc", Vector3(20.0, 0.4, 260.0))
	var dd := _new_driver()
	var de := _new_driver()
	apc.enter(dd, 0)
	apc.enter(de, 2)
	_mgr._update_prompt(de, apc, null)
	var eng_hint := _mgr._prompt.contains("V 车内维修")
	_mgr._update_prompt(dd, apc, null)
	_check("HUD 工程师席提示 V 车内维修（司机席不提示）",
		eng_hint and not _mgr._prompt.contains("V 车内维修"))
	apc.exit(dd)
	apc.exit(de)
	apc.queue_free()
	dd.queue_free()
	de.queue_free()
	s.queue_free()
	p.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 工具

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


## 站在车边（交互半径内）的带背包替身
func _driver_near(v: Vehicle) -> PackDriver:
	var d := PackDriver.new()
	add_child(d)
	d.global_position = v.global_position + Vector3(2.0, 0.0, 0.0)
	return d


## 塞满 n 格（每格一个非后勤杂物，单格不叠）
func _fill(inv: Inventory, n: int) -> void:
	# 用非后勤物资填格：维修包在 LOG.4 的整车载重层里也算 1 格货，
	# 会把 V-33 的 ×0.875 和后勤层 ×0.65 叠在一起，测不出单一层。
	var data := ItemRegistry.item_by_id("acc_grip_all_ads_1")
	if data == null:
		data = VehicleItems.repair_kit()
	for i in mini(n, inv.capacity):
		inv.cells[i] = ItemStack.new(data, 1)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## 手动推进 VehicleManager 的补给读条（每步 0.5s）
func _tick_mgr(steps: int) -> void:
	for i in steps:
		_mgr._tick_supply(0.5)
		await get_tree().physics_frame


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	if _bad == 0:
		print("[logistics] 全部通过  断言=%d  失败项=0" % _n)
	else:
		print("[logistics] 有失败项  断言=%d  失败项=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
