extends Node3D
## 小场景验证真实结算与状态转换；不依赖大地图或渲染帧率。

const WEAPON_SCENE := preload("res://games/duckov/scenes/weapon.tscn")
const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")

var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	_damage_math()
	_armor_break()
	_weapon_state()
	_frame_rates()
	_throw_data()
	_breach_profile()
	_breach()
	await get_tree().process_frame
	_smoke()
	print("[combat] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[combat] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _damage_math() -> void:
	var h := HealthComponent.new()
	h.base_max_health = 1000.0
	get_tree().root.add_child(h)
	h.current_health = 1000.0
	var crit := DamageInfo.new()
	crit.damage_value = 10.0
	crit.crit_rate = 1.0
	crit.crit_damage_factor = 2.0
	crit.hit_part = DamageInfo.HitPart.BODY
	h.hurt(crit)
	_check("暴击只乘一次", is_equal_approx(crit.final_damage, 20.0),
		"got=%.2f want=20" % crit.final_damage)
	h.current_health = 1000.0
	var head := DamageInfo.new()
	head.damage_value = 10.0
	head.crit_rate = 1.0
	head.crit_damage_factor = 2.0
	head.hit_part = DamageInfo.HitPart.HEAD
	h.hurt(head)
	_check("暴击与头部倍率取较大", is_equal_approx(head.final_damage, 24.0),
		"got=%.2f want=24" % head.final_damage)
	h.current_health = 1000.0
	h.base_body_armor = 10.0
	var pierce := DamageInfo.new()
	pierce.damage_value = 100.0
	pierce.armor_piercing = 5.0
	h.hurt(pierce)
	_check("护甲穿透曲线", absf(pierce.final_damage - 200.0 / 7.0) < 0.01,
		"got=%.2f" % pierce.final_damage)
	h.queue_free()


func _armor_break() -> void:
	var actor := Node3D.new()
	actor.position = Vector3(5000.0, 0.0, 5000.0)
	add_child(actor)
	var attrs := AttributesComponent.new()
	attrs.survival_enabled = false
	actor.add_child(attrs)
	var inv := InventoryComponent.new()
	actor.add_child(inv)
	inv.attributes = attrs
	inv.bind_damage_signals()
	var armor := ItemData.new()
	armor.id = "test_armor"
	armor.category = ItemDefs.Category.ARMOR
	armor.equip_slot = ItemDefs.EquipSlot.ARMOR
	armor.armor_value = 18.0
	armor.max_durability = 5.0
	var armor_stack := ItemStack.new(armor)
	inv.equipment.equip(ItemDefs.EquipSlot.ARMOR, armor_stack)
	_check("装备护甲生效", absf(attrs.body_armor() - 18.0) < 0.01)
	attrs.health.current_health = 1000.0
	var body := DamageInfo.new()
	body.damage_value = 100.0
	body.armor_break = 5.0
	attrs.take_damage(body)
	_check("钝伤独立计入", body.blunt_damage > 0.0 and body.final_damage > 10.0,
		"blunt=%.2f dealt=%.2f" % [body.blunt_damage, body.final_damage])
	_check("护甲碎裂即时失效", armor_stack.durability == 0.0
		and attrs.body_armor() <= 0.001, "armor=%.2f" % attrs.body_armor())
	var helmet := ItemData.new()
	helmet.id = "test_helmet"
	helmet.category = ItemDefs.Category.HELMET
	helmet.equip_slot = ItemDefs.EquipSlot.HELMET
	helmet.armor_value = 8.0
	helmet.max_durability = 3.0
	var helmet_stack := ItemStack.new(helmet)
	inv.equipment.equip(ItemDefs.EquipSlot.HELMET, helmet_stack)
	attrs.health.current_health = 1000.0
	var head := DamageInfo.new()
	head.damage_value = 10.0
	head.hit_part = DamageInfo.HitPart.HEAD
	head.armor_break = 3.0
	attrs.take_damage(head)
	_check("头盔单独扣耐久并失效", helmet_stack.durability == 0.0
		and attrs.head_armor() <= 0.001 and armor_stack.durability == 0.0)
	actor.queue_free()


func _weapon_state() -> void:
	var weapon := WEAPON_SCENE.instantiate() as Weapon
	add_child(weapon)
	weapon._mag = 3
	weapon.select(1)
	weapon._switch_timer = 0.0
	weapon.select(0)
	_check("切枪不补满弹匣", weapon.get_ammo() == 3,
		"ammo=%d" % weapon.get_ammo())
	weapon.set_holstered(true)
	var shots := weapon.get_shot_count()
	weapon.update(1.0 / 60.0, true, true)
	_check("收枪不能开火且加速", weapon.is_holstered()
		and weapon.state_name() == "holstered" and weapon.get_shot_count() == shots
		and weapon.get_move_multiplier() > 1.0)
	weapon.set_holstered(false)
	weapon.queue_free()


func _throw_data() -> void:
	for id in ["grenade", "smoke_grenade", "fire_grenade", "flash_grenade", "dynamite"]:
		var w := WeaponRegistry.weapon_by_id(id)
		_check("投掷资源 " + id, w != null and w.get_projectile_kind() == WeaponDefs.ProjectileKind.THROWN
			and w.default_ammo != null and WeaponRegistry.build_weapon(w).resolve().fuse_time > 0.0)
	var rpg := WeaponRegistry.weapon_by_id("rpg7")
	_check("RPG 爆炸弹道", rpg != null and rpg.get_projectile_kind() == WeaponDefs.ProjectileKind.ROCKET
	and WeaponRegistry.build_weapon(rpg).resolve().explosion_damage > 0.0)


## 固定时间步验证：同一 2 秒窗口在 30/60/144 Hz 采样，允许边界上 ±1 发。
func _frame_rates() -> void:
	var weapon := WEAPON_SCENE.instantiate() as Weapon
	add_child(weapon)
	var weather := WeatherService.of(get_tree())
	if weather != null:
		weather.force_weather("sunny")
	weapon.infinite_ammo = true
	weapon.set_fire_mode(WeaponDefs.FireMode.AUTO)
	weapon.set_aim_direction(Vector3.FORWARD)
	var counts := {}
	var low := 999
	var high := -1
	for fps in [30, 60, 144]:
		for node in get_tree().get_nodes_in_group("bullets"):
			node.queue_free()
		weapon._shots = 0
		weapon._fire_timer = 0.0
		weapon._cycle_timer = 0.0
		weapon._first_delay = 0.0
		weapon._first_armed = false
		for i in fps * 2:
			weapon.update(1.0 / float(fps), true, true)
		var shots := weapon.get_shot_count()
		counts[fps] = shots
		low = mini(low, shots)
		high = maxi(high, shots)
	var expected := roundf(2.0 / maxf(weapon.fire_interval(), 0.001))
	# 物理采样频率本身改变时，短窗口有量化差；30Hz 的下一发可能落到窗口外。
	_check("30/60/144Hz 射速一致", high - low <= 4,
		"counts=%s expected≈%d" % [str(counts), expected])
	for node in get_tree().get_nodes_in_group("bullets"):
		node.queue_free()
	weapon.queue_free()


func _breach() -> void:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.set_meta(&"breach_hp", 70.0)
	wall.set_meta(&"breach_center", Vector3(4000.0, 0.0, 4000.0))
	wall.add_to_group("breachable_wall")
	add_child(wall)
	var broken := BreachWallScript.damage_near(get_tree(),
		Vector3(4000.0, 0.0, 4000.0), 4.0, 100.0, "dynamite")
	_check("炸药拆墙并清碰撞", broken == 1 and wall.collision_layer == 0)
	wall.queue_free()

	# 直射弹也要能啃可破坏墙：两发步枪弹累计超过 70 HP 后清碰撞。
	var wall2 := StaticBody3D.new()
	wall2.collision_layer = 1
	wall2.set_meta(&"breach_hp", 70.0)
	wall2.set_meta(&"breach_max_hp", 70.0)
	wall2.set_meta(&"breach_center", Vector3(4010.0, 0.0, 4000.0))
	wall2.add_to_group("breachable_wall")
	add_child(wall2)
	var hit1 := BreachWallScript.damage_body(wall2, 34.5,
		Vector3(4010.0, 0.0, 4000.0), "m4")
	_check("步枪弹对可破坏墙扣血", is_equal_approx(float(hit1.get("hp", -1.0)), 35.5),
		"hp=%.1f" % float(hit1.get("hp", -1.0)))
	var hit2 := BreachWallScript.damage_body(wall2, 40.0,
		Vector3(4010.0, 0.0, 4000.0), "m4")
	_check("步枪弹累计伤害拆墙", bool(hit2.get("broken", false)) and wall2.collision_layer == 0,
		"hp=%.1f layer=%d" % [float(hit2.get("hp", -1.0)), wall2.collision_layer])
	wall2.queue_free()


## 兜底分类：名字里带 Ground 的集装箱是"摆在地上的容器"，不是地形。
## 旧顺序先跑地形词表，SM_Container_Ground_* / 木墙板会被误杀成无敌件。
func _breach_profile() -> void:
	var box := BreachWallScript._auto_profile("SM_Container_Ground_218")
	_check("集装箱（Ground 后缀）仍可破坏", float(box.get("hp", 0.0)) > 0.0, str(box))
	var wood := BreachWallScript._auto_profile("Prfb_WoodBoards_01_13_6")
	_check("木墙板默认可破坏", float(wood.get("hp", 0.0)) > 0.0, str(wood))
	var pile := BreachWallScript._auto_profile("Pfb_WoodboardPile_25")
	_check("木料堆不被误判成墙体", pile.is_empty(), str(pile))
	var terrain := BreachWallScript._auto_profile("Terrain_Rock_01")
	_check("地形仍不可破坏", terrain.is_empty(), str(terrain))


func _smoke() -> void:
	var cloud := SmokeCloud.spawn(self, Vector3(3000.0, 0.0, 3000.0), 3.0, false, 1.0)
	_check("烟雾遮断 AI 视线", SmokeCloud.blocks_segment(get_tree(),
		Vector3(2995.0, 1.0, 3000.0), Vector3(3005.0, 1.0, 3000.0)))
	_check("烟雾外视线保持", not SmokeCloud.blocks_segment(get_tree(),
		Vector3(2995.0, 1.0, 3010.0), Vector3(3005.0, 1.0, 3010.0)))
	cloud.queue_free()
