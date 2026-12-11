class_name RustDefense
extends Node3D
## 静态防御设备（S7 / 策划案 §6 · 设定 §6.2）：炮塔 / 护盾发生器 / 电磁干扰器。
##
## 三种设备共用**一个开关** —— `ZoneMap.energy_cut`（能源区被拆光 → 全部失效）。
## 这是设定 §6.2-3"拆能源区 = 卸甲"的字面实现：不是难度系数微调，
## 是一整类敌人同时消失。所以这里不做"每台设备自己带电池"，那种设计会让
## "花两分钟拆能源区"这件事失去意义。
##
##   | kind     | 通电时的行为                     | 玩家感受到的
##   |----------|----------------------------------|------------------
##   | turret   | 固定射界内视线/震动锁定后开火      | 区域拒止，逼你绕或拆
##   | shield   | 给半径内的设备加护盾层             | 拆设备变慢（伤害 ×shield_mult）
##   | jammer   | 屏蔽半径内的通讯与小地图           | 局部失联
##
## 继承关系照 `RustProducer`：**不继承 Shootable**（那个脚本要 $Duck/$Body/$Head
## 三个具名子节点），自己搭 CharacterStats + HealthComponent，于是子弹打设备和
## 打玩家走同一条结算链。外观也照它：代码拼几何体，不预置 .tscn 资源。
##
## 电磁干扰**不影响**核心广播（策划案 §6 的"待定（重要）"给了明确建议）：
## 若干扰能压掉全图广播，就出现"关掉信号源"的解法，直接废掉设定 §6.4。
## 所以 `map_ui._markers()` 被干扰时仍然保留 `core` 组（`RustCore`）。

## 分组名。数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "defense"
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")
## 命中体碰撞层。子弹的射线只认 1|8（bullet.gd 的 HIT_MASK）
const HIT_LAYER := 8
const BODY_HEIGHT := 2.6
const BODY_RADIUS := 1.5
## BUG.17：炮塔开火取证最多留 8 发，兼顾线上归因和日志量。
const TURRET_AUDIT_LIMIT := 8

## 本设备被拆。参数是分区与类型，战地分（S9）将来接这个信号
signal defense_destroyed(zone_id: String, kind: String)

@export var zone_id := ""
## "turret" | "shield" | "jammer"
@export var kind := "turret"
## 炮塔初始朝向（度，世界 yaw）。固定射界是以它为中心的 `turret_arc` 度扇区
@export var base_yaw := 0.0
## 0 = 按 `kind` 去 defense 组读（`hp_turret` / `hp_shield` / `hp_jammer`）
@export var max_hp := 0.0

var hp := 0.0
var destroyed := false
## 炮塔：当前锁了多久 / 距离下一发还有多久 / 正在追的目标坐标
var lock_time := 0.0
var cooldown := 0.0
var has_target := false
var target_pos := Vector3.ZERO
var target_is_player := false
## BUG.17：锁定的是具体节点；开火不再重新取"当前第一个玩家"。
var target_node: Node = null
var turret_audit_shots := 0
var _yaw := 0.0
var _turret: Node3D = null
var _dome: MeshInstance3D = null
var _lamp: MeshInstance3D = null
var _body: Node3D = null
var _bar: RustHealthBar = null
var _stats: CharacterStats = null
var _health: HealthComponent = null
var _bob := 0.0


func _ready() -> void:
	_yaw = deg_to_rad(base_yaw)
	if max_hp <= 0.0:
		max_hp = RustDefs.num(GROUP, "hp_" + kind, 200.0)
	_stats = CharacterStats.new()
	_stats.set_base(CharacterStats.K_MAX_HEALTH, max_hp)
	_health = HealthComponent.new()
	_health.name = "Health"
	_health.stats = _stats
	add_child(_health)
	_health.died.connect(_on_died)
	hp = _health.current_health if _health.current_health > 0.0 else max_hp
	add_to_group("defense")
	# BUG.17：炮塔属于锈潮，DamageInfo 的来源要能通过阵营敌对判定。
	FactionDefs.assign(self, FactionDefs.RUST)
	# NET-25：炮塔 / 护盾 / 干扰器同样是"世界目标"，血量与拆毁状态单独同步。
	add_to_group("world_hp")
	add_to_group("map_marker")
	_build_mesh()
	_build_hit_box()
	_build_bar()


func _physics_process(delta: float) -> void:
	if destroyed:
		return
	match kind:
		"turret":
			_tick_turret(delta)
		"shield":
			_tick_shield(delta)
		"jammer":
			_tick_jammer(delta)


# ---------------------------------------------------------------- 供能（三类共用的开关）

## 全场防御设备还有电吗。**只要有一层分区的能源设施被拆光就全场断电** ——
## 这是策划案 §6"三种设备共用能源区供能这一个开关"的直接写法。
## 一座设备自己被拆 ≠ 断电；只有能源区那两台设施都没了才断电。
static func powered() -> bool:
	for zid in ZoneMap.ids():
		if ZoneMap.energy_cut(str(zid)):
			return false
	return true


## 护盾层：在 `at` 处受到的伤害倍率。1.0 = 没被护盾盖住（或被拆了 / 断电了）。
## 只取最强的一层 —— 两台护盾叠在一起不该变成无敌。
static func shield_mult(at: Vector3) -> float:
	if not powered():
		return 1.0
	var best := 1.0
	for n in _all():
		var d := n as RustDefense
		if d == null or d.destroyed or d.kind != "shield":
			continue
		var r := RustDefs.num(GROUP, "shield_radius", 34.0)
		if Vector2(d.global_position.x - at.x, d.global_position.z - at.z).length() > r:
			continue
		best = minf(best, RustDefs.num(GROUP, "shield_mult", 0.5))
	return best


## 这个坐标被电磁干扰罩住了吗（小地图 / 通讯失联）。
## **核心广播不受它影响** —— 见文件头的"待定（重要）"。
static func jamming_at(at: Vector3) -> bool:
	if not powered():
		return false
	var r := RustDefs.num(GROUP, "jammer_radius", 70.0)
	for n in _all():
		var d := n as RustDefense
		if d == null or d.destroyed or d.kind != "jammer":
			continue
		if Vector2(d.global_position.x - at.x, d.global_position.z - at.z).length() <= r:
			return true
	return false


## 面板 / 自检用：这个分区还剩几个这种设备
static func alive_in(zone_id2: String, kind2: String) -> int:
	var n := 0
	for x in _all():
		var d := x as RustDefense
		if d != null and d.zone_id == zone_id2 and d.kind == kind2 and not d.destroyed:
			n += 1
	return n


static func _all() -> Array[Node]:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return []
	return tree.get_nodes_in_group("defense")


# ---------------------------------------------------------------- 挨打 / 被拆

## 受伤。护甲 / 暴击 / 元素抗性在 `HealthComponent.hurt()` 里算完。
## 护盾层在这里叠：先临时改 `damage_value`，算完还原（DamageInfo 是调用方的对象，
## 随手改了不还回去，调用方后面再读一次就会读到被削过的数）。
## 返回 true 表示真的吃到了伤害（bullet.gd 认 `hurt` 这个方法名）。
func hurt(info: DamageInfo) -> bool:
	if destroyed or _health == null or info == null:
		return false
	var keep := info.damage_value
	var mult := shield_mult(global_position)
	if mult != 1.0:
		info.damage_value = keep * mult
	var ok := _health.hurt(info)
	info.damage_value = keep
	if not ok:
		return false
	hp = _health.current_health
	_refresh_bar()
	CombatFX.damage_number(global_position + Vector3(0.0, BODY_HEIGHT * 0.7, 0.0),
		info.final_damage, info.crit > 0, false)
	Sfx.play_impact()
	_noise()
	return true


## GM / 自检用：修回来。断电判定看的是能源区设施，不在这里重算。
func gm_repair() -> void:
	if not destroyed and hp >= max_hp:
		return
	if not destroyed and _health != null:
		_health.add_health(max_hp)
		hp = _health.current_health
		_refresh_bar()
		return
	destroyed = false
	if _health != null:
		_health.revive(1.0)
		hp = _health.current_health
	_refresh_bar()
	if _body != null:
		_body.scale = Vector3.ONE
	if _bar != null:
		_bar.visible = true
	if _dome != null:
		_dome.visible = true


func _on_died(_info: DamageInfo) -> void:
	_destroy()


func _destroy() -> void:
	if destroyed:
		return
	_apply_visual_destroyed()
	_noise()
	CombatFX.feathers(global_position + Vector3(0.0, BODY_HEIGHT * 0.5, 0.0),
		Vector3.UP, Color(0.72, 0.42, 0.16), 12)
	defense_destroyed.emit(zone_id, kind)


# ---------------------------------------------------------------- 联机血量（NET-25）

func net_hp_state() -> Dictionary:
	return {"hp": hp, "max_hp": max_hp, "destroyed": destroyed}


## 客户端应用权威血量 / 拆毁状态。只改外观，不跑噪声 / 信号 / 记账。
func net_apply_hp(new_hp: float, new_max: float, is_destroyed: bool) -> void:
	if NetService.simulates(get_tree()):
		return
	if new_max > 0.0:
		max_hp = new_max
	hp = clampf(new_hp, 0.0, maxf(max_hp, 1.0))
	if is_destroyed and not destroyed:
		_apply_visual_destroyed()
	elif not is_destroyed and destroyed:
		destroyed = false
		if _body != null:
			_body.scale = Vector3.ONE
		if _bar != null:
			_bar.visible = true
		if _dome != null:
			_dome.visible = kind == "shield"
	_refresh_bar()


func _apply_visual_destroyed() -> void:
	destroyed = true
	hp = 0.0
	lock_time = 0.0
	has_target = false
	target_is_player = false
	target_node = null
	if _body != null:
		_body.scale = Vector3(1.15, 0.3, 1.15)
	if _bar != null:
		_bar.visible = false
	if _dome != null:
		_dome.visible = false
	if _turret != null:
		_turret.rotation.y = deg_to_rad(72.0)


## 干活必然招怪（§6）：挨打 / 被拆每次都发 `dismantle`
func _noise() -> void:
	NoiseBus.emit("dismantle", global_position, name,
		RustDefs.num(GROUP, "dismantle_noise", 15.0))


# ---------------------------------------------------------------- 炮塔

## 固定射界 + 视线 / 震动锁定。顺序：先找目标 → 转向（受射界限制）→ 锁定 → 开火。
## 断电之后炮塔**连转都不转**：那是"一整类敌人同时消失"最直观的读数。
func _tick_turret(delta: float) -> void:
	cooldown = maxf(cooldown - delta, 0.0)
	if not powered():
		has_target = false
		lock_time = 0.0
		target_node = null
		_set_lamp(false)
		return
	_pick_target()
	if not has_target:
		lock_time = maxf(lock_time - delta, 0.0)
		_set_lamp(false)
		_apply_yaw()
		return
	# 转向：目标角度先被射界夹住，转不过去就是转不过去
	var want := _yaw_of(target_pos)
	var arc := deg_to_rad(RustDefs.num(GROUP, "turret_arc", 120.0)) * 0.5
	var base := deg_to_rad(base_yaw)
	want = clampf(want, base - arc, base + arc)
	var turn := deg_to_rad(RustDefs.num(GROUP, "turret_turn", 90.0)) * delta
	# `_shortest` 返回的是**角差**不是目标角：拿它当 move_toward 的目标，炮塔会在原地
	# 来回摆、永远瞄不准（真机表现：有目标、有射界，但锁定时间永远是 0）
	_yaw += clampf(_shortest(_yaw, want), -turn, turn)
	_apply_yaw()
	var off := absf(_shortest(_yaw, _yaw_of(target_pos)))
	var aimed := off <= deg_to_rad(RustDefs.num(GROUP, "turret_aim_tol", 12.0))
	if aimed:
		lock_time += delta
	else:
		lock_time = maxf(lock_time - delta, 0.0)
	_set_lamp(lock_time > 0.0)
	if aimed and lock_time >= RustDefs.num(GROUP, "turret_lock", 0.6) and cooldown <= 0.0:
		_fire()


## 找目标：优先视线内的玩家（视线锁定），其次射程内够响的 POI（震动锁定）。
## 追 POI 时不打人 —— 锈潮是瞎的（约束 C），炮塔也一样，它朝声音转过去而已。
func _pick_target() -> void:
	var range_m := RustDefs.num(GROUP, "turret_range", 45.0)
	# 已经锁到人时继续追这个节点：场上多一个更近的人，不该让这一发打到别人身上。
	if target_is_player and _locked_target_valid(target_node, range_m):
		has_target = true
		target_pos = (target_node as Node3D).global_position
		return
	target_node = null
	var candidates := NetService.players(get_tree())
	if candidates.is_empty():
		var only := _player()
		if only != null:
			candidates.append(only)
	var best: Node3D = null
	var best_d := INF
	for n in candidates:
		var p := n as Node3D
		if p == null or not is_instance_valid(p) or p.is_queued_for_deletion():
			continue
		var d := Vector2(p.global_position.x - global_position.x,
			p.global_position.z - global_position.z).length()
		if d > range_m or d >= best_d or not _can_see(p.global_position + Vector3(0.0, 1.0, 0.0)):
			continue
		best = p
		best_d = d
	if best != null:
		has_target = true
		target_is_player = true
		target_node = best
		target_pos = best.global_position
		return
	var w := RustDefs.weights_of("swarm")
	var need := RustDefs.num(GROUP, "turret_score", 3.0)
	for poi in NoiseBus.collect(global_position, w, range_m):
		var d2 := poi as Dictionary
		var pos := d2.get("pos", Vector3.ZERO) as Vector3
		var score := RustDefs.score(d2, w) * float(d2.get("confidence", 1.0))
		if score < need:
			continue
		has_target = true
		target_is_player = false
		target_node = null
		target_pos = pos
		return
	has_target = false
	target_is_player = false
	target_node = null


func _locked_target_valid(who: Node, range_m: float) -> bool:
	var p := who as Node3D
	if p == null or not is_instance_valid(p) or p.is_queued_for_deletion():
		return false
	var d := Vector2(p.global_position.x - global_position.x,
		p.global_position.z - global_position.z).length()
	if d > range_m or not _can_see(p.global_position + Vector3(0.0, 1.0, 0.0)):
		return false
	if not p.has_method("get_attributes"):
		return false
	var attrs := p.call("get_attributes") as Node
	if attrs == null:
		return false
	if attrs.has_method("health_ratio") and float(attrs.call("health_ratio")) <= 0.0:
		return false
	return true


## 开火：伤害走和锈潮单位同一条结算链（`_hit_player` 那条），噪音发 `turret_fire`。
## 炮塔打的是"人"不是"位置" —— 它已经转过来对准了，这一步只是结算。
func _fire() -> void:
	cooldown = RustDefs.num(GROUP, "turret_interval", 0.9)
	var muzzle := _muzzle()
	var aim := target_pos + Vector3(0.0, 1.1, 0.0)
	CombatFX.flame_puff(muzzle, Color(1.0, 0.72, 0.32))
	CombatFX.impact(aim, Vector3.UP, Color(1.0, 0.55, 0.25))
	NoiseBus.emit("turret_fire", muzzle, name)
	if not BattleTestRulesScript.player_damage_enabled:
		return
	if not target_is_player or target_node == null or not is_instance_valid(target_node):
		return
	var p := target_node
	if p == null or not p.has_method("get_attributes"):
		return
	var attrs := p.call("get_attributes") as Node
	if attrs == null or not attrs.has_method("take_damage"):
		return
	var info := turret_damage_info(target_pos)
	if turret_audit_shots < TURRET_AUDIT_LIMIT:
		turret_audit_shots += 1
		print("[core-hazard] turret=%s target=%s frame=%d source=rust_defense damage=%.1f point=(%.1f, %.1f, %.1f)" % [
			name, str(p.name), Engine.get_physics_frames(), info.damage_value,
			info.damage_point.x, info.damage_point.y, info.damage_point.z])
	attrs.call("take_damage", info)


## BUG.17：炮塔伤害统一在这里造。缺了来源的 DamageInfo 看起来像"无来源暴毙"，
## 也会绕过锈潮与玩家之间的阵营敌对规则。
func turret_damage_info(at: Vector3) -> DamageInfo:
	var info := DamageInfo.new()
	info.damage_value = RustDefs.num(GROUP, "turret_damage", 12.0)
	info.damage_type = DamageInfo.DamageType.NORMAL
	info.is_explosion = false
	info.damage_point = at
	info.from_character = self
	return info


func _muzzle() -> Vector3:
	if _turret == null:
		return global_position + Vector3(0.0, BODY_HEIGHT, 0.0)
	var m := _turret.get_node_or_null("Muzzle") as Node3D
	if m == null:
		return _turret.global_position
	return m.global_position


## 视线：从枪口到目标胸口打一条只认世界的射线（mask 1）。
## 中间被墙 / 车厢挡住就看不见 —— 炮塔是"区域拒止"，隔着半个工厂打人不算区域拒止。
func _can_see(at: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	var from := _muzzle()
	var q := PhysicsRayQueryParameters3D.create(from, at, 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	var hp2 := hit["position"] as Vector3
	return hp2.distance_to(at) < 2.0


func _yaw_of(at: Vector3) -> float:
	return atan2(at.x - global_position.x, at.z - global_position.z)


## a → b 的最短角差（弧度），避免绕远路转一整圈
static func _shortest(a: float, b: float) -> float:
	return wrapf(b - a, -PI, PI)


func _apply_yaw() -> void:
	if _turret != null:
		_turret.rotation.y = _yaw


func _set_lamp(on: bool) -> void:
	if _lamp == null:
		return
	var m := _lamp.get_active_material(0) as StandardMaterial3D
	if m == null:
		return
	m.emission_energy = 1.6 if on else 0.15


# ---------------------------------------------------------------- 护盾 / 干扰器

## 护盾发生器：通电 = 罩子亮着，断电 / 被拆 = 罩子消失。
## 罩子本身不拦子弹，它只改别人的受伤倍率（见 `shield_mult`）。
func _tick_shield(_delta: float) -> void:
	if _dome == null:
		return
	var on := powered()
	_dome.visible = on
	if not on:
		return
	_bob += 0.02
	var m := _dome.get_active_material(0) as StandardMaterial3D
	if m != null:
		m.albedo_color = Color(0.30, 0.62, 0.95, 0.10 + 0.03 * sin(_bob))


## 干扰器：只有一盏会闪的灯。真正的效果在 `jamming_at()`，由 `map_ui` 读。
func _tick_jammer(_delta: float) -> void:
	_bob += 0.06
	if _lamp != null:
		var m := _lamp.get_active_material(0) as StandardMaterial3D
		if m != null:
			m.emission_energy = 0.4 + 0.9 * absf(sin(_bob)) if powered() else 0.05


func _player() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.get_first_node_in_group("player") as Node3D


# ---------------------------------------------------------------- 外观（占位几何体）

## 三种设备各拼一份极简几何体：炮塔 = 底座 + 转塔 + 枪管；
## 护盾 = 柱子 + 半透明罩子；干扰器 = 杆子 + 旋转的碟形天线。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var dark := _mat(Color(0.24, 0.24, 0.26))
	var rust := _mat(Color(0.48, 0.30, 0.18))
	match kind:
		"turret":
			_build_turret_mesh(dark, rust)
		"shield":
			_build_shield_mesh(dark, rust)
		_:
			_build_jammer_mesh(dark, rust)


func _build_turret_mesh(dark: StandardMaterial3D, rust: StandardMaterial3D) -> void:
	_body.add_child(_box(Vector3(2.6, 0.30, 2.6), dark, Vector3(0.0, 0.15, 0.0)))
	_body.add_child(_box(Vector3(1.8, 0.90, 1.8), dark, Vector3(0.0, 0.75, 0.0)))
	_turret = Node3D.new()
	_turret.name = "Turret"
	_turret.position = Vector3(0.0, 1.35, 0.0)
	_body.add_child(_turret)
	_turret.add_child(_box(Vector3(1.5, 0.85, 1.7), rust, Vector3(0.0, 0.0, 0.0)))
	_turret.add_child(_box(Vector3(0.28, 0.28, 2.0), dark, Vector3(0.0, 0.10, 1.30)))
	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0.0, 0.10, 2.35)
	_turret.add_child(muzzle)
	_lamp = _box(Vector3(0.22, 0.22, 0.22), _glow(Color(1.0, 0.30, 0.18)),
		Vector3(0.0, 0.52, -0.62))
	_turret.add_child(_lamp)


func _build_shield_mesh(dark: StandardMaterial3D, rust: StandardMaterial3D) -> void:
	_body.add_child(_box(Vector3(2.4, 0.30, 2.4), dark, Vector3(0.0, 0.15, 0.0)))
	_body.add_child(_box(Vector3(1.1, 2.60, 1.1), dark, Vector3(0.0, 1.45, 0.0)))
	_body.add_child(_box(Vector3(1.6, 0.40, 1.6), rust, Vector3(0.0, 2.90, 0.0)))
	_lamp = _box(Vector3(0.30, 0.30, 0.30), _glow(Color(0.30, 0.70, 1.0)),
		Vector3(0.0, 3.20, 0.0))
	_body.add_child(_lamp)
	# 罩子：一个半透明球，半径跟着 shield_radius 走，看得见"覆盖到哪儿"
	var r := RustDefs.num(GROUP, "shield_radius", 34.0)
	_dome = MeshInstance3D.new()
	_dome.name = "Dome"
	var sph := SphereMesh.new()
	sph.radius = r
	sph.height = r * 0.9
	_dome.mesh = sph
	_dome.material_override = _dome_mat()
	_dome.position = Vector3(0.0, r * 0.28, 0.0)
	add_child(_dome)


func _build_jammer_mesh(dark: StandardMaterial3D, rust: StandardMaterial3D) -> void:
	_body.add_child(_box(Vector3(2.2, 0.30, 2.2), dark, Vector3(0.0, 0.15, 0.0)))
	_body.add_child(_box(Vector3(0.5, 3.20, 0.5), dark, Vector3(0.0, 1.75, 0.0)))
	var dish := _box(Vector3(1.9, 0.18, 1.9), rust, Vector3(0.0, 3.45, 0.0))
	dish.rotation.x = deg_to_rad(-28.0)
	_body.add_child(dish)
	_lamp = _box(Vector3(0.26, 0.26, 0.26), _glow(Color(0.85, 0.35, 1.0)),
		Vector3(0.0, 3.05, 0.0))
	_body.add_child(_lamp)


func _build_hit_box() -> void:
	if has_node("HitBox"):
		return
	var box := StaticBody3D.new()
	box.name = "HitBox"
	box.collision_layer = HIT_LAYER
	box.collision_mask = 0
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = BODY_RADIUS
	cyl.height = BODY_HEIGHT
	shape.shape = cyl
	shape.position = Vector3(0.0, BODY_HEIGHT * 0.5, 0.0)
	box.add_child(shape)
	add_child(box)


func _build_bar() -> void:
	if has_node("HealthBar"):
		return
	_bar = RustHealthBar.new()
	_bar.name = "HealthBar"
	_bar.position = Vector3(0.0, BODY_HEIGHT + 0.9, 0.0)
	add_child(_bar)
	_bar.setup(2.6, true)
	_refresh_bar()


func _refresh_bar() -> void:
	if _bar != null:
		_bar.set_ratio(hp / maxf(max_hp, 1.0))


func _dome_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.30, 0.62, 0.95, 0.10)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_BACK
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.emission_enabled = true
	m.emission = Color(0.25, 0.55, 0.95)
	m.emission_energy = 0.35
	return m


func _glow(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy = 1.6
	return m


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	m.metallic = 0.30
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
