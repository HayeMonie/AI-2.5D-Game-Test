extends Node3D
## 多功能战车专项：真模型车体 / 回转导弹舱 / 两席权限 / ROCKET 火力。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/vehicle_multigunner_test.tscn

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const BODY_MODEL := "res://games/duckov/art/vehicle/multigunner_ifv/multigunner_ifv_body.glb"
const TURRET_MODEL := "res://games/duckov/art/vehicle/multigunner_ifv/multigunner_ifv_turret.glb"
const TurretVisual := preload("res://games/duckov/scripts/vehicle/vehicle_turret_visual.gd")
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")

var _v: Vehicle = null
var _n: int = 0
var _bad: int = 0


func _ready() -> void:
	_build_ground()
	_v = _make()
	await get_tree().physics_frame
	await get_tree().physics_frame

	_test_def()
	_test_seats()
	_test_model()
	_test_hardpoint()
	await _test_fire()
	await _test_turret()
	await _test_live_drive()
	_test_wreck()
	_finish()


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


func _make(live := false) -> Vehicle:
	var scn := load(VEHICLE_SCENE) as PackedScene
	var v := scn.instantiate() as Vehicle
	v.def_id = "vehicle_multigunner"
	add_child(v)
	v.global_position = Vector3(0.0, 0.4, 0.0)
	# 逻辑断言不需要重力 / 驾驶积分；炮塔视觉自己的 _physics_process 仍然会跑。
	v.set_physics_process(live)
	return v


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-46s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	print("[ifv] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ---------------------------------------------------------------- 1. 档位 / 席位

func _test_def() -> void:
	print("[ifv] --- 档位 / 席位 ---")
	var d := VehicleDefs.get_def("vehicle_multigunner")
	_check("档位在 DEFS 里", not d.is_empty())
	_check("显示名是 多功能战车", str(d.get("name", "")) == "多功能战车")
	_check("DEFS 与全集档数一致", VehicleDefs.DEFS.size() == VehicleDefs.ORDER_ALL.size())
	_check("ORDER_ALL 至少九档", VehicleDefs.ORDER_ALL.size() >= 9)
	_check("ORDER_ALL 含多功能战车", VehicleDefs.ORDER_ALL.has("vehicle_multigunner"))
	_check("油罐车仍在 ORDER_ALL", VehicleDefs.ORDER_ALL.has("vehicle_tanker"))
	_check("直升机仍在 ORDER_ALL", VehicleDefs.ORDER_ALL.has("vehicle_heli_transport"))
	_check("两座", _v.seat_count() == 2)
	_check("0 号是司机", _v.seat_role(0) == VehicleDefs.ROLE_DRIVER)
	_check("1 号是炮手", _v.seat_role(1) == VehicleDefs.ROLE_GUNNER)
	_check("司机可驾驶、不可操挂点",
		_v.seat_can(0, VehicleDefs.CAP_DRIVE)
		and not _v.seat_can(0, VehicleDefs.CAP_HARDPOINT))
	_check("炮手可操挂点、不可驾驶",
		_v.seat_can(1, VehicleDefs.CAP_HARDPOINT)
		and not _v.seat_can(1, VehicleDefs.CAP_DRIVE))
	_check("司机席锚点在前舱左侧",
		VehicleDefs.seat_anchor(d, 0).is_equal_approx(Vector3(-0.42, 0.95, 0.65)))
	_check("炮手席锚点在前舱右侧",
		VehicleDefs.seat_anchor(d, 1).is_equal_approx(Vector3(0.42, 0.95, 0.65)))


func _test_seats() -> void:
	var d0 := TestDriver.new()
	var d1 := TestDriver.new()
	add_child(d0)
	add_child(d1)
	_check("替身司机上 0 号席", _v.enter(d0, 0) == 0)
	_check("替身炮手上 1 号席", _v.enter(d1, 1) == 1)
	_check("司机不能操挂点", not _v.can_operate_hardpoint(d0))
	_check("炮手能操挂点", _v.can_operate_hardpoint(d1))
	_check("司机禁火", not _v.can_fire(d0))
	_check("炮手可开火", _v.can_fire(d1))
	_v.exit(d0)
	_v.exit(d1)
	d0.queue_free()
	d1.queue_free()


# ---------------------------------------------------------------- 2. 真模型

func _test_model() -> void:
	print("[ifv] --- 真模型 / 包围盒 ---")
	_check("车体 GLB 可加载", load(BODY_MODEL) is PackedScene)
	_check("炮塔 GLB 可加载", load(TURRET_MODEL) is PackedScene)
	var body_root := _v.get_node_or_null("Body") as Node3D
	_check("Body 节点在", body_root != null)
	var body_mesh: MeshInstance3D = null
	if body_root != null:
		body_mesh = body_root.find_child("Body", true, false) as MeshInstance3D
	_check("车体网格实例在", body_mesh != null)
	if body_mesh != null:
		var bm := body_mesh.mesh.surface_get_material(0) as ShaderMaterial
		_check("车体贴图已绑定", bm != null and bm.get_shader_parameter("albedo_tex") != null)
	var tv := _v.get_node_or_null("Muzzle/TurretVisual") as Node3D
	_check("炮塔视觉实例在", tv != null)
	var pods: MeshInstance3D = null
	if tv != null:
		pods = tv.find_child("MissilePods", true, false) as MeshInstance3D
	_check("导弹舱网格实例在", pods != null)
	if pods != null:
		var pm := pods.mesh.surface_get_material(0) as ShaderMaterial
		_check("导弹舱贴图已绑定", pm != null and pm.get_shader_parameter("albedo_tex") != null)
	var got := _visual_aabb(_v).size
	var want := Vector3(2.4425, 1.72, 3.55)
	_check("总视觉包围盒 3.55×2.44×1.72",
		absf(got.x - want.x) < 0.03 and absf(got.y - want.y) < 0.03
		and absf(got.z - want.z) < 0.03)
	_check("模型玻璃声明为无", not bool(_v.def.get("glass", true)) and _v._glass == null)


func _test_hardpoint() -> void:
	print("[ifv] --- 挂点配置 ---")
	var hpd := VehicleDefs.hardpoint_of("vehicle_multigunner")
	_check("武器是 RPG-7 火箭", str(hpd.get("weapon", "")) == "rpg7")
	_check("弹仓 8 发", _v.hardpoint_mag_size() == 8 and _v.hardpoint_ammo() == 8)
	_check("全回转射界 180°", is_equal_approx(_v.hardpoint_arc_deg(), 180.0))
	var m := _v.get_node_or_null("Muzzle") as Node3D
	_check("Muzzle 在", m != null)
	if m != null:
		_check("Muzzle 按档位枢轴摆放",
			m.position.is_equal_approx(hpd.get("muzzle", Vector3.ZERO) as Vector3))
	var tip := _v.get_node_or_null("Muzzle/MuzzleTip") as Node3D
	_check("MuzzleTip 在", tip != null)
	if tip != null:
		_check("MuzzleTip 按档位偏移摆放",
			tip.position.is_equal_approx(hpd.get("tip", Vector3.ZERO) as Vector3))
		_check("出弹点在车体碰撞盒上方",
			tip.global_position.y > _v.global_position.y + float(_v.def.get("height", 1.72)))
	_check("部件集含 weapon_mount 与四轮",
		_v.parts.has("weapon_mount") and _v.parts.has("wheel_fl"))
	_check("专属弹槽 2 格", VehicleCargo.bay(_v) != null
		and VehicleCargo.bay(_v).capacity == 2)


# ---------------------------------------------------------------- 3. 火箭

func _test_fire() -> void:
	print("[ifv] --- 火箭弹道 ---")
	var before := _v.hardpoint_ammo()
	var fired := _v.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0))
	_check("炮塔能发射", fired and _v.hardpoint_ammo() == before - 1)
	await get_tree().physics_frame
	var bullets := get_tree().get_nodes_in_group("bullets")
	_check("生成一发弹丸", bullets.size() == 1)
	if not bullets.is_empty():
		var b := bullets[0] as Bullet
		_check("弹丸是 ROCKET", b != null
			and int(b._kind) == WeaponDefs.ProjectileKind.ROCKET)
		_check("火箭带爆炸伤害", b != null and b._stats != null
			and b._stats.explosion_damage > 0.0)
	_check("射速冷却挡住立即第二发", not _v.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0)))
	# 不等 1.43 秒真实冷却：把计时归零，只验空仓分支与补弹。
	_v._hp_timer = 0.0
	_v._hp_ammo = 0
	_check("空仓不出弹", not _v.try_fire_hardpoint(Vector3(0.0, 0.0, 1.0)))
	_check("弹药箱补满 8 发", _v.reload_hardpoint(8) == 8
		and _v.hardpoint_ammo() == 8)


# ---------------------------------------------------------------- 4. 炮塔

func _test_turret() -> void:
	print("[ifv] --- 全回转炮塔 ---")
	var tv := TurretVisual.turret_of(_v)
	_check("识别为全回转炮塔", tv != null)
	if tv == null:
		return
	TurretVisual.aim_turret(_v, Vector3(1.0, 0.0, 0.0))
	# 90°/s，1.2 秒足够从车头转到 +X。
	await get_tree().create_timer(1.2).timeout
	var dir := TurretVisual.fire_dir(_v, Vector3(1.0, 0.0, 0.0))
	_check("炮塔跟上 +X 目标", dir.dot(Vector3(1.0, 0.0, 0.0)) > 0.996)
	_check("炮塔误差 < 5°", tv.aim_error_deg() < 5.0)


# ---------------------------------------------------------------- 5. 实车

func _test_live_drive() -> void:
	print("[ifv] --- 实车驾驶 ---")
	var live := _make(true)
	live.global_position = Vector3(20.0, 0.4, 0.0)
	var d := TestDriver.new()
	add_child(d)
	live.enter(d, 0)
	await get_tree().physics_frame
	var start := live.global_position
	var fuel0 := live.fuel
	d.input = Vector2(0.0, 1.0)
	for i in 60:
		await get_tree().physics_frame
	var moved := start.distance_to(live.global_position)
	_check("实车能起步（模型碰撞不卡地）", live.speed() > 0.5 and moved > 0.2)
	_check("实车按里程耗油", live.fuel < fuel0 - 0.01)
	d.input = Vector2.ZERO
	live.queue_free()
	d.queue_free()
	await get_tree().physics_frame


# ---------------------------------------------------------------- 6. 残骸

func _test_wreck() -> void:
	print("[ifv] --- 残骸 ---")
	_v.apply_wreck()
	var pods := _v.find_child("MissilePods", true, false) as MeshInstance3D
	_check("导弹舱网格仍在", pods != null)
	if pods != null:
		var pm := pods.material_override as StandardMaterial3D
		_check("导弹舱也刷成焦灰", pm != null
			and pm.albedo_color.is_equal_approx(Color(0.35, 0.35, 0.37)))
	_check("炮塔随车身一起下沉/倾斜",
		_v._muzzle != null and is_equal_approx(_v._muzzle.rotation.z, 0.10))


# ---------------------------------------------------------------- 小工具

func _visual_aabb(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var inv := node.global_transform.affine_inverse()
	for c in node.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var box: AABB = (inv * mi.global_transform) * mi.mesh.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out
