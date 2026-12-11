extends Node3D
## V-67 ｜ 飞行器耐久与受击部位自检。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_air_durability_test.tscn
##
## 守住三条：
##   1. 飞行器部件集是飞机自己的（机身 / 主旋翼 / 尾桨 / 机翼 / 尾翼），
##      地面六档部件集一个字不变（V-49 0 偏差）；
##   2. 车体耐久 v.hp 同时被「正常使用磨损」和「受击」影响，但量级不同；
##   3. 受击按「来源 × 部位」分权重，耐久归零与部件崩塌收口到同一个损毁。

const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const Damage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const UiX := preload("res://games/duckov/scripts/vehicle/vehicle_ui.gd")
const Flight := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
const Jet := preload("res://games/duckov/scripts/vehicle/vehicle_jet.gd")

var _n := 0
var _bad := 0
var _x := 0.0


func _ready() -> void:
	if OS.get_cmdline_user_args().has("--air-crash-only"):
		await _test_actual_air_impacts()
		_report()
		return
	print("[veh-air] 飞行器耐久与部位自检（V-67）")
	_test_part_set()
	_test_zone()
	_test_labels()
	_test_hp_damage()
	_test_wear()
	_test_destroy()
	_report()


func _report() -> void:
	print("[veh-air] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ---------------------------------------------------------------- 实际碰撞：控制积分→move_and_slide→共享撞击入口

func _crash_box(pos: Vector3, size: Vector3) -> StaticBody3D:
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


func _crash_aircraft(id: String, pos: Vector3, sink: float) -> Vehicle:
	var v := _fresh(id)
	v.set_physics_process(false)
	var pilot := CrashDriver.new()
	v.add_child(pilot)
	v.enter(pilot, 0)
	v.global_position = pos
	v._heading = 0.0
	v.rotation.y = 0.0
	v._flight["phase"] = Flight.Phase.DESCEND
	v._flight["spool"] = 4.0
	v._flight["vario"] = -sink
	if id == "vehicle_jet":
		v._speed = 30.0
		var gamma := -asin(clampf(sink / 30.0, 0.0, 0.99))
		v._flight["gamma"] = gamma
		pilot.lift = gamma / deg_to_rad(Jet.cfg(v, "dive_angle", 28.0))
	else:
		pilot.lift = -1.0
	return v


func _crash_ticks(v: Vehicle, frames: int) -> bool:
	var touched_ground := false
	for i in frames:
		await get_tree().physics_frame
		if v.destroyed:
			return touched_ground
		if bool(v.def.get("fixed_wing", false)):
			Jet.drive(v, 1.0 / 60.0)
		else:
			Flight.drive(v, 1.0 / 60.0)
		for j in v.get_slide_collision_count():
			if v.get_slide_collision(j).get_normal().y >= 0.65:
				touched_ground = true
	return touched_ground


func _test_actual_air_impacts() -> void:
	print("[air-crash] 实际安全落地/硬落地/致命垂降/撞楼/顶棚/无人下坠")
	_crash_box(Vector3(0.0, -1.0, 0.0), Vector3(1200.0, 2.0, 1200.0))
	for id in ["vehicle_heli_transport", "vehicle_jet"]:
		var v := _crash_aircraft(id, Vector3(-100.0, 0.12, 0.0), 0.6)
		var hp0 := v.hp
		var touched := await _crash_ticks(v, 90)
		_check("%s 温和真实着陆免伤免炸" % id, touched and not v.destroyed and is_equal_approx(v.hp, hp0),
			"contact=%s y=%.4f hp=%.2f/%.2f" % [touched, v.global_position.y, v.hp, hp0])
		v.free()

		v = _crash_aircraft(id, Vector3(-100.0, 0.08, 0.0), 5.0)
		hp0 = v.hp
		var part_hits := [0]
		v.part_hit.connect(func(_v, _part, _raw, _spill): part_hits[0] += 1)
		await _crash_ticks(v, 30)
		_check("%s 中度硬落地整体和接触部件受损" % id, not v.destroyed and v.hp < hp0 and part_hits[0] > 0,
			"hp=%.2f/%.2f part_hits=%d" % [v.hp, hp0, part_hits[0]])
		var hp_after := v.hp
		await _crash_ticks(v, 60)
		_check("%s 触地持续接触不连刷伤害" % id, not v.destroyed and is_equal_approx(v.hp, hp_after))
		v.free()

		v = _crash_aircraft(id, Vector3(-100.0, 0.08, 0.0), 12.0)
		var pilot := v._seats[0] as CrashDriver
		var deaths := [0]
		v.vehicle_destroyed.connect(func(_v): deaths[0] += 1)
		await _crash_ticks(v, 10)
		_check("%s 致命真实垂降炸机且耐久归零" % id, v.destroyed and is_zero_approx(v.hp))
		_check("%s 坠毁乘员走真实Health伤害链" % id, pilot.attrs.health.is_dead and pilot.attrs.health.current_health <= 0.0)
		Damage.air_collision(v, Vector3(0.0, -12.0, 0.0), 1.0 / 60.0)
		_check("%s 坠毁爆炸只触发一次" % id, deaths[0] == 1 and v.rider_count() == 0)
		v.free()

		v = _crash_aircraft(id, Vector3(-100.0, 10.0, 0.0), 0.0)
		var wall_z := float(v.def.get("length", 8.0)) * 0.5 + 0.25
		var wall := _crash_box(Vector3(-100.0, 10.0, wall_z), Vector3(30.0, 20.0, 0.2))
		if id == "vehicle_jet":
			v._flight["gamma"] = 0.0
		else:
			v._speed = 14.0
			v._flight["vel_h"] = Vector2(0.0, 14.0)
			v._flight["tilt"] = Vector2(0.0, 1.0)
			(v._seats[0] as CrashDriver).input = Vector2(0.0, -1.0)
		await _crash_ticks(v, 10)
		_check("%s 高速真实正撞楼炸机" % id, v.destroyed and is_zero_approx(v.hp))
		v.free()
		wall.free()

	# 正常拉升6m/s顶棚为分级损伤，不直接全炸；持续顶住不重复扣。
	var ceiling := _crash_box(Vector3(-100.0, 13.3, 0.0), Vector3(30.0, 0.2, 30.0))
	var h := _crash_aircraft("vehicle_heli_transport", Vector3(-100.0, 10.0, 0.0), 0.0)
	(h._seats[0] as CrashDriver).lift = 1.0
	h._flight["vario"] = 6.0
	var hp0 := h.hp
	await _crash_ticks(h, 30)
	_check("直升机正常拉升顶棚分级受损不全炸", not h.destroyed and h.hp < hp0)
	var hp_after := h.hp
	await _crash_ticks(h, 60)
	_check("持续顶棚不连刷伤害", not h.destroyed and is_equal_approx(h.hp, hp_after))
	h.free()
	ceiling.free()

	# 小撞顶棚刚扣血、冷却尚未结束时，另一面墙的致命冲击仍必须炸机。
	ceiling = _crash_box(Vector3(-100.0, 13.3, 0.0), Vector3(30.0, 0.2, 30.0))
	h = _crash_aircraft("vehicle_heli_transport", Vector3(-100.0, 10.0, 0.0), 0.0)
	(h._seats[0] as CrashDriver).lift = 1.0
	h._flight["vario"] = 6.0
	await _crash_ticks(h, 3)
	var cooling := float(h._flight.get("air_cooldown", 0.0)) > 0.0
	var second_wall := _crash_box(Vector3(-100.0, 10.0, 4.25), Vector3(30.0, 20.0, 0.2))
	h._flight["vel_h"] = Vector2(0.0, 14.0)
	h._flight["tilt"] = Vector2(0.0, 1.0)
	h._speed = 14.0
	(h._seats[0] as CrashDriver).input = Vector2(0.0, -1.0)
	await _crash_ticks(h, 3)
	_check("非致命冷却中另一面墙致命冲击仍炸机", cooling and h.destroyed)
	h.free()
	ceiling.free()
	second_wall.free()

	h = _crash_aircraft("vehicle_heli_transport", Vector3(-100.0, 10.0, 0.0), 0.0)
	h._seats[0] = null
	var start_y := h.global_position.y
	await _crash_ticks(h, 1)
	_check("无人直升机渐进下坠非瞬移", h.global_position.y < start_y and h.global_position.y > start_y - 0.1)
	await _crash_ticks(h, 180)
	_check("无人直升机不永久悬停且落地可炸", h.destroyed and is_zero_approx(h.hp))
	h.free()


## 使用真实HealthComponent验证既有伤害/死亡信号，不以假计数替代健康结算。
class CrashDriver:
	extends TestDriver
	var attrs := CrashAttributes.new()
	func _ready() -> void:
		attrs.health = HealthComponent.new()
		add_child(attrs.health)
	func get_attributes() -> CrashAttributes:
		return attrs


class CrashAttributes:
	extends RefCounted
	var health: HealthComponent = null


func _check(what: String, ok: bool, detail := "") -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-44s %s  %s" % [what, "OK " if ok else "BAD", detail])


func _fresh(id: String) -> Vehicle:
	_x += 25.0
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = Vector3(_x, 0.4, 0.0)
	return v


# ---------------------------------------------------------------- 一、部件集

func _test_part_set() -> void:
	var heli := VehiclePartsX.part_set("vehicle_heli_transport")
	var jet := VehiclePartsX.part_set("vehicle_jet")
	var sedan := VehiclePartsX.part_set("vehicle_sedan")
	_check("直升机部件集没有轮子 / tire 镜像",
		not heli.has("wheel_fl") and not heli.has("tire"))
	_check("直升机有主旋翼 + 尾桨",
		heli.has("rotor") and heli.has("tail_rotor"))
	_check("固定翼有机翼 + 尾翼",
		jet.has("wing") and jet.has("tail"))
	_check("固定翼没有旋翼 / 尾桨",
		not jet.has("rotor") and not jet.has("tail_rotor"))
	_check("地面六档部件集不变（8 个含四轮）",
		sedan.size() == 8 and sedan.has("wheel_fl") and sedan.has("hull"))
	var v := _fresh("vehicle_heli_transport")
	_check("直升机实例 6 个部件、无轮子镜像",
		v.parts.size() == 6 and not v.parts.has("tire"))
	_check("飞行器档位判定", VehiclePartsX.is_air_tier("vehicle_heli_transport")
		and VehiclePartsX.is_air_tier("vehicle_jet")
		and not VehiclePartsX.is_air_tier("vehicle_sedan"))


# ---------------------------------------------------------------- 二、命中分区

func _test_zone() -> void:
	var h := _fresh("vehicle_heli_transport")
	# L8.0 W2.6 H3.0
	_check("机顶 → 主旋翼",
		Damage.zone_at(h, h.to_global(Vector3(0.0, 2.2, 0.0))) == "rotor")
	_check("机尾 → 尾桨",
		Damage.zone_at(h, h.to_global(Vector3(0.0, 0.8, -4.0))) == "tail_rotor")
	_check("机头 → 发动机",
		Damage.zone_at(h, h.to_global(Vector3(0.0, 0.8, 3.0))) == "engine")
	_check("车体中心（爆炸落点）→ 油箱",
		Damage.zone_at(h, h.to_global(Vector3(0.0, 0.0, 0.0))) == "fuel_tank")
	_check("侧上 → 装甲板",
		Damage.zone_at(h, h.to_global(Vector3(1.2, 1.5, 1.8))) == "armor")
	var j := _fresh("vehicle_jet")
	# L12.0 W9.0 H3.2
	_check("固定翼侧翼 → 机翼",
		Damage.zone_at(j, j.to_global(Vector3(4.0, 0.8, 0.0))) == "wing")
	_check("固定翼尾部 → 尾翼",
		Damage.zone_at(j, j.to_global(Vector3(0.0, 0.8, -5.0))) == "tail")
	var s := _fresh("vehicle_sedan")
	_check("地面车分区不变（左前轮）",
		Damage.zone_at(s, s.to_global(Vector3(0.85, 0.3, 1.1))) == "wheel_fl")


# ---------------------------------------------------------------- 三、HUD 文案

func _test_labels() -> void:
	_check("HUD 有主旋翼 / 尾桨 / 机翼 / 尾翼",
		str(UiX.PART_CN.get("rotor", "")) == "主旋翼"
		and str(UiX.PART_CN.get("tail_rotor", "")) == "尾桨"
		and str(UiX.PART_CN.get("wing", "")) == "机翼"
		and str(UiX.PART_CN.get("tail", "")) == "尾翼")
	_check("飞行器 hull 叫「机身」、engine 叫「发动机」",
		str(UiX.AIR_PART_CN.get("hull", "")) == "机身"
		and str(UiX.AIR_PART_CN.get("engine", "")) == "发动机")


# ---------------------------------------------------------------- 四、耐久：受击与磨损同池、权重不同

func _test_hp_damage() -> void:
	# BUG.43 复修：六档原先 damage_hp_mult=0，受击一个字不写 hp，
	# 真机表现就是「打车时 HUD 耐久纹丝不动」。默认值改成 0.25 后，
	# 受击必须真实扣耐久，且量级小于原始伤害（部件为主、车体为辅）。
	var s := _fresh("vehicle_sedan")
	var s0 := float(s.hp)
	Damage.hit_at(s, s.to_global(Vector3(0.0, 0.4, 0.0)), 50.0)
	var lost := s0 - float(s.hp)
	_check("六档受击 hp 会下降（耐久不再冻结）", lost > 0.0 and lost < 50.0,
		"hp %.1f → %.1f / -%.1f" % [s0, float(s.hp), lost])

	# 直升机：子弹 50 点打油箱 → 50 × 0.6 × 1.0 × 1.0 = 30
	var h := _fresh("vehicle_heli_transport")
	var h0 := float(h.hp)
	Damage.hit_at(h, h.to_global(Vector3(0.0, 0.4, 0.0)), 50.0)
	var bullet := h0 - float(h.hp)
	_check("直升机受击会掉车体耐久", bullet > 0.0, "-%.1f" % bullet)
	_check("子弹权重 0.6 × 来源 1.0 × 部位 1.0 = 30",
		absf(bullet - 30.0) < 0.001, "-%.1f" % bullet)

	# 爆炸来源权重 1.15 > 子弹 1.0
	var e := _fresh("vehicle_heli_transport")
	var e0 := float(e.hp)
	Damage.hit_at(e, e.to_global(Vector3(0.0, 0.4, 0.0)), 50.0, true)
	var boom := e0 - float(e.hp)
	_check("爆炸比子弹更伤耐久", boom > bullet + 0.001,
		"子弹 -%.1f / 爆炸 -%.1f" % [bullet, boom])

	# 部位权重：打机身比打装甲更伤整体
	var a := _fresh("vehicle_heli_transport")
	var b := _fresh("vehicle_heli_transport")
	Damage.apply_hp_damage(a, 50.0, "bullet", "hull")
	Damage.apply_hp_damage(b, 50.0, "bullet", "armor")
	_check("部位权重 机身 > 装甲", float(a.hp) < float(b.hp),
		"机身 %.1f / 装甲 %.1f" % [float(a.hp), float(b.hp)])

	# 掀车也磨耐久，但权重 0.45 明显低于子弹
	var f := _fresh("vehicle_heli_transport")
	var f0 := float(f.hp)
	Damage.damage_random_part(f, 30.0)
	var flip := f0 - float(f.hp)
	_check("掀车也影响耐久", flip > 0.0, "-%.1f" % flip)
	_check("掀车权重低于子弹", flip < 30.0 * 0.6, "-%.1f" % flip)

	# GM 面板走同一套入口
	var g := _fresh("vehicle_heli_transport")
	var g0 := float(g.hp)
	Damage.apply_hp_damage(g, 50.0, "gm", "hull")
	_check("GM 打部件也扣耐久", float(g.hp) < g0,
		"-%.1f" % (g0 - float(g.hp)))


# ---------------------------------------------------------------- 五、正常使用（磨损）仍写同一个 hp

func _test_wear() -> void:
	var w := _fresh("vehicle_heli_transport")
	w._speed = 14.0  # 满速 → ratio = 1
	var w0 := float(w.hp)
	w._consume(1.0)
	var worn := w0 - float(w.hp)
	_check("正常飞行磨损扣同一条耐久", worn > 0.0, "-%.3f" % worn)
	_check("磨损 1 秒 = wear 0.2（与受击量级不同）",
		absf(worn - 0.2) < 0.001, "-%.3f" % worn)
	_check("磨损明显轻于一发子弹", worn < 30.0 * 0.6)


# ---------------------------------------------------------------- 六、损毁收口

func _test_destroy() -> void:
	var d := _fresh("vehicle_heli_transport")
	for i in 30:
		if d.destroyed:
			break
		Damage.apply_hp_damage(d, 50.0, "bullet", "hull")
	_check("耐久归零 → 损毁", d.destroyed and float(d.hp) <= 0.0,
		"hp=%.1f destroyed=%s" % [float(d.hp), str(d.destroyed)])
	var c := _fresh("vehicle_heli_transport")
	Damage.damage_part(c, "hull", 1.0e9)
	_check("机身结构崩 → 耐久同步归零（HUD 不自相矛盾）",
		c.destroyed and absf(float(c.hp)) < 0.001,
		"hp=%.1f destroyed=%s" % [float(c.hp), str(c.destroyed)])
	# GM / 啃食者传 1e9 这种"打废"哨兵值时，不能拿它当真实伤害扣耐久，
	# 否则点一下「随机打坏一部件」飞行器就整架炸掉。随机挑中 hull 仍按既有语义炸。
	var s := _fresh("vehicle_heli_transport")
	var s0 := float(s.hp)
	var hit := Damage.damage_random_part(s, 1.0e9)
	_check("掀车 1e9 哨兵值不会必然炸机",
		not s.destroyed or hit == "hull", "打到 %s" % hit)
	if not s.destroyed:
		_check("哨兵值只按部件实际血量扣耐久",
			s0 - float(s.hp) < 100.0, "-%.1f" % (s0 - float(s.hp)))
