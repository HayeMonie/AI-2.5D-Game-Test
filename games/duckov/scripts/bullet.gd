extends Node3D
class_name Bullet
## 弹丸：可见飞行物，每个物理帧做线段射线检测。
##
## 枪线是真 3D 的：普通子弹沿"枪口 → 瞄准点"这条空间直线飞，俯仰角来自枪口比
## 瞄准平面高出来的那 0.28 m（对齐鸭科夫）；箭矢有 `bullet_drop` 下坠，手雷走
## 抛物线，火箭和榴弹是直线飞行 + 撞到就炸，喷火器喷的是短命火焰。
## 伤害 = 基础伤害 × 距离衰减 × 暴击 × 弱点，再按 `element_ratio` 拆成
## 物理伤害和元素伤害；`penetrate` 决定能连穿几个目标。

# 1 = 关卡静态碰撞，4 = 可击目标
const HIT_MASK := (1 << 0) | (1 << 3)
const GRENADE_GRAVITY := 18.0
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")
const FirePatchScript := preload("res://games/duckov/scripts/fire_patch.gd")
const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")
const Amber := preload("res://games/duckov/scripts/fx/amber_round.gd")
## Set by the firing mount; handheld launchers with the same GunBuild keep their own art.
var presentation_skin: StringName = &""
## 爆炸边缘伤害保留比例
const EXPLOSION_EDGE_KEEP := 0.35
## 枪弹长光带的最短 / 最长显示长度（米）。上限只防极端射程把整条光带拉出地图。
const BULLET_BEAM_MIN := 4.0
const BULLET_BEAM_MAX := 80.0
## 射程终点判定容差（米）。
const BULLET_RANGE_EPS := 0.001

var _build: GunBuild = null
var _stats: WeaponStats = null
var _shooter: Node = null
var _kind: int = WeaponDefs.ProjectileKind.BULLET
var _dir := Vector3(0.0, 0.0, 1.0)
var _velocity := Vector3.ZERO
var _drop := 0.0
var _life := 1.6
var _travel := 0.0
var _pierce_left := 0
## F-22 逐层衰减：每穿一个目标，后面的目标吃到的伤害按层递减
## （`FeelTuning.PIERCE_DAMAGE_MULT` × 材质系数）。
var _pierce_mult := 1.0
var _fuse := 0.0
var _landed := false
var _mesh: MeshInstance3D = null
## 曳光拖尾（枪弹 / 箭）：宽度与长度按弹种与初速定，飞行中不再改。
var _tracer: MeshInstance3D = null
var _tracer_width := 0.045
var _tracer_len := 1.5
## 满长拖尾的长度；实际渲染长度还要被"已飞行距离"夹住，见 `_place_tracer()`。
var _tracer_len_desired := 1.5
## 枪弹当前的视觉不透明度（1 = 全亮，0 = 全透明）。按伤害衰减曲线同步。
var _visual_alpha := 1.0
var _excluded: Array[RID] = []
## 直射射线忽略射手自己的碰撞体：玩家现在同时占第 8 层（命中层），
## 贴脸 / 背身开枪时枪口可能仍在自己的胶囊里，不排除就会自伤。
var _shooter_rid := RID()
## F-33：玩家胶囊退出命中层后，射手自己的五块部位盒仍在 layer 8，
## 枪口正贴着胸口那块，逐帧射线必须把它们一起排除。
var _shooter_hit_boxes: Array[RID] = []
## 已结算过的目标：按 _find_shootable 的根节点记（F-23 部位盒共用一个目标）
var _hit_nodes: Dictionary = {}


func launch(dir: Vector3, build: GunBuild, shooter: Node, spread_angle := 0.0,
		throw_power := 1.0) -> void:
	_build = build
	_stats = build.resolve()
	_shooter = shooter
	if shooter is CollisionObject3D:
		_shooter_rid = (shooter as CollisionObject3D).get_rid()
	if shooter is Player:
		_shooter_hit_boxes = (shooter as Player).hit_box_rids()
		# V-49：乘员在车上时，子弹不能打自己那台车。枪口在车舱内会先撞
		# 车体碰撞盒，既被挡住又把伤害算到载具头上；直接把车体 RID 排除。
		var ride: Variant = shooter.get("_vehicle")
		if ride is CollisionObject3D:
			_excluded.append((ride as CollisionObject3D).get_rid())
	add_to_group("bullets")
	_kind = build.data.get_projectile_kind()
	# 枪线是真 3D 的：weapon.gd 传进来的方向带俯仰，这里不再抹掉 y。
	# 散布只绕世界 Y 轴转（水平张开），和鸭科夫 ShootOneBullet 的
	# `Quaternion.Euler(0, y, 0)` 一样 —— 散布不改变俯仰角。
	var d3 := dir
	if d3.length_squared() < 0.000001:
		d3 = Vector3(0.0, 0.0, 1.0)
	d3 = d3.normalized()
	if spread_angle != 0.0:
		d3 = d3.rotated(Vector3.UP, spread_angle)
	_dir = d3
	# 手雷走的是抛物线，水平分量按投掷距离定、竖直分量单独给一份，不吃枪线俯仰
	var flat := Vector3(d3.x, 0.0, d3.z)
	if flat.length_squared() < 0.000001:
		flat = Vector3(0.0, 0.0, 1.0)
	flat = flat.normalized()

	var speed := _stats.bullet_speed
	match _kind:
		WeaponDefs.ProjectileKind.THROWN:
			# 投掷物走抛物线：水平速度按射程衰减，竖直分量固定一份
			var reach := clampf(_stats.bullet_distance, 6.0, 40.0)
			speed = maxf(speed, sqrt(maxf(reach * GRENADE_GRAVITY, 1.0)))
			var impulse := clampf(throw_power, FeelTuning.THROW_MIN_POWER,
				FeelTuning.THROW_MAX_POWER)
			_velocity = flat * speed * impulse + Vector3.UP * speed * 0.62 * impulse
			_drop = GRENADE_GRAVITY
			_fuse = _stats.fuse_time
			_life = maxf(_stats.bullet_life, _fuse + 3.0)
		WeaponDefs.ProjectileKind.ARROW:
			_velocity = d3 * speed
			_drop = _stats.bullet_drop
			_life = maxf(_stats.bullet_life, _stats.bullet_distance / maxf(speed, 1.0))
		_:
			_velocity = d3 * speed
			_drop = 0.0
			_life = maxf(_stats.bullet_life, _stats.bullet_distance / maxf(speed, 1.0))
			if _kind == WeaponDefs.ProjectileKind.BULLET:
				# 射程截止由 _physics_process 负责；寿命至少覆盖到射程终点，
				# 避免弹速很慢的枪先被寿命清掉，根本没机会走到射程。
				_life = maxf(_life, _stats.bullet_distance / maxf(speed, 1.0) + 0.25)
	_pierce_left = int(_stats.penetrate)
	_build_mesh()


## 出膛方向（含散布 / 后坐偏移后的最终方向），自检和调试用。
func get_direction() -> Vector3:
	return _dir


func _build_mesh() -> void:
	if presentation_skin == Amber.STYLE:
		var net := NetService.of(get_tree())
		if NetService.simulates(get_tree()):
			if net == null or net.role != Amber.NetRules.Role.SERVER:
				Amber.flight(self, global_position, _dir)
			Amber.publish(net, Amber.EVENT_LAUNCH, [get_instance_id(), global_position, _dir, _velocity.length(), _life])
		return
	_mesh = MeshInstance3D.new()
	var ammo := _build.ammo
	var scale_factor := 1.0
	var trail := 3.0
	if ammo != null:
		scale_factor = ammo.mesh_scale
		trail = ammo.mesh_trail
	if _kind == WeaponDefs.ProjectileKind.ROCKET:
		scale_factor *= 2.2
		trail = 1.6
	elif _kind == WeaponDefs.ProjectileKind.FLAME:
		scale_factor *= 1.8
		trail = 1.2
	elif _kind == WeaponDefs.ProjectileKind.THROWN:
		scale_factor *= 1.4
		trail = 1.0

	if _kind == WeaponDefs.ProjectileKind.FLAME:
		var blob := SphereMesh.new()
		blob.radius = 0.16
		blob.height = 0.32
		blob.radial_segments = 6
		blob.rings = 4
		_mesh.mesh = blob
	else:
		var cap := CapsuleMesh.new()
		cap.radius = 0.025
		cap.height = 0.12
		_mesh.mesh = cap
	_mesh.transform.basis = Basis(Quaternion(Vector3.UP, _dir))
	_mesh.scale = Vector3(scale_factor, scale_factor * trail, scale_factor)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = _trail_color()
	mat.emission_enabled = true
	mat.emission = mat.albedo_color
	mat.emission_energy = 2.5
	if _kind == WeaponDefs.ProjectileKind.BULLET:
		# 枪弹要在射程末端按透明度淡出；GeometryInstance3D.transparency 需要材质先开 ALPHA。
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if _kind == WeaponDefs.ProjectileKind.FLAME:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.albedo_color = Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b, 0.75)
	_mesh.material_override = mat
	add_child(_mesh)

	# 曳光：枪弹和箭才有。手雷 / 喷火靠自己的网格，不需要尾巴。
	if FeelTuning.FX_TRACER_ON and _kind != WeaponDefs.ProjectileKind.FLAME \
			and _kind != WeaponDefs.ProjectileKind.THROWN:
		_build_tracer(scale_factor, trail)


## 曳光拖尾：一个十字双面的拉伸网格（单位长 1 m，缩放成长度），
## 贴图是"头亮尾透明"的渐变，所以光靠 scale 就能做长短。
## 网格与材质都按颜色复用，连打时不会每发子弹新建几何体。
func _build_tracer(scale_factor: float, trail: float) -> void:
	# 长光带在大俯视角下容易被雨丝淹没，宽度比原来的短曳光略加一点。
	_tracer_width = clampf(0.075 * scale_factor * FeelTuning.FX_TRACER_WIDTH, 0.02, 0.20)
	if _kind == WeaponDefs.ProjectileKind.BULLET:
		# 枪弹：光带从枪口一路铺到弹头，满长取武器自己的射程；实际长度仍由
		# `_place_tracer()` 夹到已飞距离，所以尾巴不会退到枪口后方。
		_tracer_len_desired = clampf(_stats.bullet_distance, BULLET_BEAM_MIN, BULLET_BEAM_MAX) \
			* clampf(FeelTuning.FX_TRACER_LENGTH, 0.0, 1.0)
	else:
		var speed := _velocity.length()
		_tracer_len_desired = clampf(speed * 0.022, 1.2, 3.6) \
			* clampf(trail / 3.0, 0.35, 1.6) * FeelTuning.FX_TRACER_LENGTH
	_tracer_len = 0.0
	_tracer = MeshInstance3D.new()
	_tracer.mesh = FxLib.trail_mesh()
	_tracer.material_override = FxLib.trail_material(_trail_color())
	_place_tracer()
	add_child(_tracer)


## 拖尾从中段往后铺：网格的"头"永远压在子弹身上，尾巴最多退到枪口。
##
## 尾巴长度必须夹在"这颗子弹实际飞了多远"以内 —— 固定长度会让刚出膛的子弹
## 拖着一条伸到枪口后方的光带，俯视角下看起来就是"弹道从角色身后冒出来"。
func _place_tracer() -> void:
	if _tracer == null:
		return
	_tracer_len = minf(_tracer_len_desired, _travel)
	if _tracer_len < 0.05:
		_tracer.visible = false
		return
	_tracer.visible = true
	var basis := FxLib.basis_toward(_dir)
	_tracer.transform = Transform3D(
		basis * Basis.from_scale(Vector3(_tracer_width, _tracer_width, _tracer_len)),
		-_dir.normalized() * _tracer_len * 0.5)


func _trail_color() -> Color:
	if _build.ammo != null:
		return _build.ammo.trail_color()
	return Color(1.0, 0.86, 0.42)


func _physics_process(delta: float) -> void:
	if _stats == null:
		return
	if _landed or _kind == WeaponDefs.ProjectileKind.THROWN and _velocity.length_squared() < 0.01:
		_tick_fuse(delta)
		return
	if _drop != 0.0:
		_velocity.y -= _drop * delta
	var is_gun := _kind == WeaponDefs.ProjectileKind.BULLET
	var max_range := maxf(_stats.bullet_distance, 1.0)
	var step := _velocity * delta
	if is_gun:
		var remaining := max_range - _travel
		if remaining <= BULLET_RANGE_EPS:
			_expire()
			return
		var step_len := step.length()
		if step_len > remaining and step_len > 0.000001:
			# 只让子弹走到射程终点：否则一帧跨过射程后，射线会摸到射程外的目标。
			step = step / step_len * remaining
	var from := global_position
	var to := from + step
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, HIT_MASK)
	q.collide_with_bodies = true
	q.collide_with_areas = true
	# 贴脸开火时枪口可能已经在目标 / 墙体碰撞体内部。默认射线"从内部出发"
	# 直接判空，表现就是站在核心或墙面前打光一梭子只有枪火、没有伤害。
	# 建筑和世界目标都允许从内部命中；射手自己的 RID 仍在 exclude 里。
	q.hit_from_inside = true
	var ray_exclude: Array[RID] = _excluded.duplicate()
	if _shooter_rid.is_valid():
		ray_exclude.append(_shooter_rid)
	ray_exclude.append_array(_shooter_hit_boxes)
	q.exclude = ray_exclude
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		global_position = (hit["position"] as Vector3) - _velocity.normalized() * 0.01
		_travel += from.distance_to(global_position)
		_impact(hit)
		return
	global_position = to
	_travel += step.length()
	if _velocity.length_squared() > 0.000001:
		_dir = _velocity.normalized()
	if _dir.length_squared() > 0.000001:
		_dir = _dir.normalized()
		if _mesh != null:
			_mesh.transform.basis = Basis(Quaternion(Vector3.UP, _dir))
		# 下坠 / 抛射时方向每帧在变，拖尾得跟着转，否则会甩在弹道外面
		if _tracer != null:
			_place_tracer()
	if is_gun:
		_apply_visual_fade()
		if _travel >= max_range - BULLET_RANGE_EPS:
			_expire()
			return
	_life -= delta
	_tick_fuse(delta)
	if _life <= 0.0:
		if _stats.explosion_damage > 0.0:
			_detonate(global_position)
			return
		queue_free()


## 枪弹的视觉不透明度跟着伤害衰减走：70% 射程内全亮，之后线性变暗，
## 到 100% 射程正好透明。`GeometryInstance3D.transparency` 用 0 = 不透明。
func _apply_visual_fade() -> void:
	if _stats == null:
		return
	_visual_alpha = visual_fade(_travel, _stats)
	var t := 1.0 - _visual_alpha
	if _mesh != null:
		_mesh.transparency = t
	if _tracer != null:
		_tracer.transparency = t


## 射程终点：普通枪弹直接销毁；带爆炸伤害的弹种在终点引爆，保留原有结算。
func _expire() -> void:
	if _stats != null and _stats.explosion_damage > 0.0:
		_detonate(global_position)
		return
	queue_free()


func _tick_fuse(delta: float) -> void:
	if _fuse <= 0.0:
		return
	_fuse -= delta
	if _fuse <= 0.0:
		_detonate(global_position)


func _impact(hit: Dictionary) -> void:
	var pos := hit["position"] as Vector3
	var normal := hit["normal"] as Vector3
	var collider := hit["collider"] as Node

	# 投掷物落地后等引信
	if _kind == WeaponDefs.ProjectileKind.THROWN and _fuse > 0.0:
		_landed = true
		_velocity = Vector3.ZERO
		return

	if _stats.explosion_damage > 0.0:
		_detonate(pos, hit)
		return

	# 可破坏建筑：直射弹也要进同一套 breach_hp。客户端只播弹着表现，
	# 真正扣血由 `_srv_shot` 在服务器用同一方向做射线结算。
	var wall := BreachWallScript.find_body(collider)
	if wall != null:
		var net := NetService.of(get_tree())
		var wall_info := make_damage(_stats, _travel, false, false)
		# 服务器上的远端替身也会按输入开一颗真子弹；它只做表现，
		# 世界伤害统一由客户端上报的 `_srv_shot` 射线结算，否则一发扣两次。
		if NetService.simulates(get_tree()) and not _is_proxy_shooter():
			var res := BreachWallScript.damage_body(wall, wall_info.damage_value,
				pos, str(_build.data.id))
			if net != null and not res.is_empty():
				net.broadcast_breach_state(str(res.get("id", "")),
					float(res.get("hp", 0.0)), bool(res.get("broken", false)))
		var surface := str(wall.get_meta(&"breach_surface", "wood"))
		CombatFX.impact(pos, normal, _trail_color(), surface, collider)
		# 建筑血条平时不显示，不给数字的话玩家只会看到"打上去没反应"。
		# 数字是本地预估（服务器按同一条枪线再算一次），只影响观感。
		if DisplayServer.get_name() != "headless":
			CombatFX.damage_number(pos + normal * 0.25, wall_info.damage_value,
				false, false)
		queue_free()
		return

	var target := _find_shootable(collider)
	if target != null and target.is_in_group("world_hp") \
			and NetService.simulates(get_tree()) and _is_proxy_shooter():
		# 替身子弹只做表现；权威世界伤害走 `NetService._srv_shot`。
		CombatFX.impact(pos, normal, _trail_color(), _surface_kind(collider), collider)
		queue_free()
		return
	var weak := collider != null and collider.is_in_group("weak_point")
	# 有 hurt(DamageInfo) 的目标在伤害组件里摇一次暴击；老接口才在这里摇。
	var crit := target != null and not target.has_method("hurt") \
		and randf() < _stats.crit_rate
	# 护甲 / 暴击 / 元素抗性全部交给目标的 HealthComponent 结算（同本体 Health.Hurt）
	var info := make_damage(_stats, _travel, crit, weak)
	info.damage_point = pos
	info.damage_normal = normal
	# F-23 部位：命中盒上写 `meta "part"`（head / chest / abdomen / wing）
	var part := DamageInfo.part_of(collider)
	info.hit_part = part
	info.hit_head = part == DamageInfo.HitPart.HEAD
	# F-22 穿到第二个及以后的目标，伤害逐层打折
	if _pierce_mult < 1.0:
		info.damage_value *= _pierce_mult
	# NET-25：世界目标（核心 / 能源设施 / 防御设备）的伤害只在服务器结算。
	# 客户端这一发负责弹着与命中反馈，真实血量等 `_cli_world_hp` 下发；
	# 不先返回的话 `HealthComponent.hurt()` 会按联机总闸返回 false，
	# 表现就只剩"火花、没有数字、血条不动"。
	if target != null and target.is_in_group("world_hp") \
			and not NetService.simulates(get_tree()):
		CombatFX.impact(pos, normal, _trail_color(), _surface_kind(collider), collider)
		info.final_damage = info.damage_value
		_notify_shooter_hit(target, info)
		# 飘字等服务器回执（`_cli_pvp_hit_result`）：核心被护盾罩住时真实伤害
		# 是裸伤害的 ×0.5，本地估不出来；先播弹着，数字晚一个 RTT 但不会错。
		queue_free()
		return

	if target != null:
		# F-23 部位盒：同一个目标拆了好几块命中体，穿过胸腔又碰到腹部时
		# 目标已经吃过这一发了 —— 不重复结算、不重复消耗穿透，
		# 只把这块的 RID 排除掉继续飞；穿透用尽就停在这块上。
		if _hit_nodes.has(target):
			if _pierce_left > 0 and collider is CollisionObject3D:
				_excluded.append((collider as CollisionObject3D).get_rid())
				return
			queue_free()
			return
		var landed := _apply_to_target(target, info, pos, normal, crit, weak)
		if landed:
			CombatFX.feathers(pos, normal, Color(1.0, 0.87, 0.35), 7 if weak else 4)
			CombatFX.blood(pos, normal)
			CombatFX.hitstop(target, FeelTuning.HITSTOP_TIME)
			# 主机 / 服务器打掉世界目标也要把权威血量发给其它客户端；
			# 客户端不会走到这里（上面的分支已经返回）。
			if target.is_in_group("world_hp") and NetService.simulates(get_tree()):
				var world_net := NetService.of(get_tree())
				if world_net != null:
					world_net.broadcast_world_hp(target)
			# 这些 AI 自己负责飘字；靶子与玩家需要弹丸代播。
			if target is Shootable or target is AttributesComponent:
				CombatFX.damage_number(pos, info.final_damage, info.crit > 0, info.hit_head)
			_notify_shooter_hit(target, info)
		else:
			CombatFX.impact(pos, normal, _trail_color(), _surface_kind(collider), collider)
		if _pierce_left > 0 and collider != null:
			# 穿透：把目标（不是部位盒）记下来，继续往前飞
			_pierce_left -= 1
			_pierce_mult *= pierce_material_mult(collider)
			if collider is CollisionObject3D:
				_excluded.append((collider as CollisionObject3D).get_rid())
			_hit_nodes[target] = true
			return
		queue_free()
		return

	CombatFX.impact(pos, normal, _trail_color(), _surface_kind(collider), collider)
	if _kind == WeaponDefs.ProjectileKind.FLAME:
		CombatFX.flame_puff(pos, _trail_color())
	queue_free()


## 爆炸：范围内所有可击目标吃伤害，越靠边越轻。
func _detonate(pos: Vector3, contact: Dictionary = {}) -> void:
	if presentation_skin == Amber.STYLE and is_queued_for_deletion(): return
	var radius := maxf(_stats.explosion_range, 0.5)
	var base := _stats.explosion_damage
	var ammo := _build.ammo
	var tier := (ammo.tier as int) if ammo != null else int(WeaponDefs.AmmoTier.HE)
	var color := _trail_color()

	if tier == WeaponDefs.AmmoTier.SMOKE or tier == WeaponDefs.AmmoTier.GAS:
		SmokeCloud.spawn(_scene_root(), pos, radius * 1.6,
			tier == WeaponDefs.AmmoTier.GAS, 14.0)
		Sfx.play_explosion(0.25)
		queue_free()
		return
	if tier == WeaponDefs.AmmoTier.BURN and _kind == WeaponDefs.ProjectileKind.THROWN:
		CombatFX.explosion(pos, radius * 0.35, Color(1.0, 0.35, 0.08))
		Sfx.play_explosion(0.45)
		FirePatchScript.spawn(_scene_root(), pos, radius, _shooter)
		queue_free()
		return
	if tier == WeaponDefs.AmmoTier.FLASH:
		CombatFX.explosion(pos, radius * 0.45, Color(1.0, 1.0, 0.94))
		Sfx.play_explosion(0.35)
		_flash_near(pos, radius)
		queue_free()
		return

	if presentation_skin == Amber.STYLE:
		if NetService.simulates(get_tree()):
			var net := NetService.of(get_tree())
			var grounded := Amber.touches_floor(self, pos, contact)
			hide()
			if net == null or net.role != Amber.NetRules.Role.SERVER:
				Amber.burst(_scene_root(), pos, grounded)
			Amber.publish(net, Amber.EVENT_IMPACT, [get_instance_id(), pos, grounded])
	else:
		CombatFX.explosion(pos, radius, color)
	Sfx.play_explosion(clampf(base / 260.0, 0.3, 1.6))
	BreachWallScript.damage_near(get_tree(), pos, radius, base, _build.data.id)

	var space := get_world_3d().direct_space_state
	var shape := SphereShape3D.new()
	shape.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis(), pos)
	query.collision_mask = HIT_MASK
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.exclude = _excluded
	var hits := space.intersect_shape(query, 64)
	var element := int(_stats.element) if _stats.element_ratio > 0.0 else int(WeaponDefs.Element.NONE)
	var blasted := {}
	for h in hits:
		var node := h["collider"] as Node
		var target := _find_shootable(node)
		if target == null:
			continue
		# F-23 部位盒会让同一目标在形状查询里出现好几块，只结算一次
		if blasted.has(target):
			continue
		blasted[target] = true
		var body := target as Node3D
		var tp := body.global_position if body != null else pos
		var d := tp.distance_to(pos)
		var keep := lerpf(1.0, EXPLOSION_EDGE_KEEP, clampf(d / radius, 0.0, 1.0))
		var info := DamageInfo.new()
		info.damage_value = base * keep
		info.is_explosion = true
		info.armor_piercing = _stats.armor_piercing
		info.armor_break = _stats.armor_break
		info.damage_point = tp
		info.damage_normal = Vector3.UP
		if element != WeaponDefs.Element.NONE:
			info.add_element(element, 1.0)
		if _apply_to_target(target, info, tp, Vector3.UP, false, false):
			if target is Shootable or target is AttributesComponent:
				CombatFX.damage_number(tp + Vector3(0.0, 0.4, 0.0), info.final_damage,
					info.crit > 0, info.hit_head)
			_notify_shooter_hit(target, info)
	queue_free()


## 把伤害送到目标：优先走 HealthComponent 的完整结算，老接口 take_damage 兜底。
func _apply_to_target(target: Node, info: DamageInfo, pos: Vector3, normal: Vector3,
		crit: bool, weak: bool) -> bool:
	if not BattleTestRulesScript.player_damage_enabled \
			and _shooter != null and is_instance_valid(_shooter) \
			and FactionDefs.faction_of(_shooter) == FactionDefs.RUST:
		return false
	var target_player := _player_of(target)
	if target_player != null and _shooter is Player:
		var sp := _shooter as Player
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] bullet hit target=%d shooter=%d role=%d target_role=%d" % [
				target_player.net_id, sp.net_id, sp.net_role, target_player.net_role])
		if sp.net_role == NetDefs.Avatar.PROXY:
			# 服务器上的远端替身只负责 AI / 世界伤害；PvP 结算改由客户端
			# 本地命中的请求负责，避免替身子弹和请求各扣一次。
			return false
		if sp.net_role == NetDefs.Avatar.LOCAL \
				and target_player.net_role == NetDefs.Avatar.PUPPET:
			var net := NetService.of(get_tree())
			if net != null and net.role == NetDefs.Role.CLIENT:
				# 客户端本地看到"打中身体"才是玩家认可的命中；服务器按
				# 目标位置 / 阵营 / 视线校验后结算，不再要求它自己也打中。
				net.request_pvp_hit(target_player.net_id, info, _travel)
				return true
	# 报上开枪的人（S-35）：目标要按阵营判豁免。make_damage 是 static 拿不到
	# `_shooter`，所以在送出前的最后一刻补。
	if info.from_character == null and _shooter != null and is_instance_valid(_shooter):
		info.from_character = _shooter
	if target.has_method("hurt"):
		var accepted := bool(target.call("hurt", info))
		if accepted:
			TutorialBus.fire("bullet_hit", {"target": target, "pos": pos})
		return accepted
	if target is AttributesComponent:
		var accepted := (target as AttributesComponent).take_damage(info)
		if accepted:
			TutorialBus.fire("bullet_hit", {"target": target, "pos": pos})
		return accepted
	if target.has_method("take_damage"):
		var element := int(_stats.element) if _stats.element_ratio > 0.0 else int(WeaponDefs.Element.NONE)
		target.take_damage(info.damage_value, pos, normal, crit, weak, element)
		info.crit = 1 if crit or weak else 0
		info.final_damage = damage_of(_stats, _travel, crit, weak)
		TutorialBus.fire("bullet_hit", {"target": target, "pos": pos})
		return true
	return false


func _notify_shooter_hit(target: Node, info: DamageInfo) -> void:
	if _shooter == null or not is_instance_valid(_shooter) or not _shooter.has_method("on_attack_hit"):
		return
	var killed := false
	if target.has_method("is_dead"):
		killed = bool(target.call("is_dead"))
	elif target is AttributesComponent:
		killed = (target as AttributesComponent).health.is_dead
	elif "hp" in target:
		killed = float(target.get("hp")) <= 0.0
	_shooter.call("on_attack_hit", info, killed)


## 服务器上的远端玩家替身：它的枪会按网络输入开火，但世界伤害由客户端
## 上报的 `_srv_shot` 射线统一结算。只认 Player，AI / 载具 / 环境弹道不受影响。
func _is_proxy_shooter() -> bool:
	var p := _shooter as Player
	return p != null and p.net_role == NetDefs.Avatar.PROXY


static func _surface_kind(collider: Node) -> String:
	return str(collider.get_meta(&"material", "default")) if collider != null else "default"


func _flash_near(pos: Vector3, radius: float) -> void:
	var visited := {}
	var space := get_world_3d().direct_space_state
	for group in ["player", "net_player", "ai_soldier"]:
		for node in get_tree().get_nodes_in_group(group):
			var target := node as Node3D
			if target == null or visited.has(target) or not target.has_method("apply_flash"):
				continue
			visited[target] = true
			var d := target.global_position.distance_to(pos)
			if d >= radius:
				continue
			var from := pos + Vector3.UP * 0.3
			var to := target.global_position + Vector3.UP
			var q := PhysicsRayQueryParameters3D.create(from, to, 1)
			if not space.intersect_ray(q).is_empty():
				continue
			target.call("apply_flash", lerpf(2.5, 0.4, clampf(d / radius, 0.0, 1.0)))


## 把枪的结算结果打包成一次伤害请求。
##
## 只填"护甲之前"的部分：原始伤害 × 距离衰减，外加暴击率 / 爆伤倍率 / 穿甲 /
## 碎甲 / 元素占比。真正的减伤在 `HealthComponent.hurt()` 里做，顺序与本体的
## `Health.Hurt()` 一致。
## 打弱点 = 必定暴击，于是走头部护甲 + 爆伤倍率（本体的判定也是"暴击打头"）。
static func make_damage(s: WeaponStats, travel: float, crit := false, weak := false) -> DamageInfo:
	var info := DamageInfo.new()
	info.damage_value = s.damage * falloff_multiplier(travel, s)
	info.crit_rate = 1.0 if (crit or weak) else s.crit_rate
	info.crit_damage_factor = maxf(s.crit_damage_factor, 1.0)
	info.armor_piercing = s.armor_piercing
	info.armor_break = s.armor_break
	info.bleed_chance = s.bleed_chance
	info.buff_chance = s.buff_chance
	info.hit_head = weak
	var ratio := clampf(s.element_ratio, 0.0, 1.0)
	if ratio > 0.0:
		info.add_element(WeaponDefs.Element.PHYSICS, 1.0 - ratio)
		info.add_element(int(s.element), ratio * (1.0 + s.element_power))
	return info


## 距离衰减：射程的 70% 之内满伤，之后线性掉到超距系数，超出射程维持超距系数。
static func falloff_multiplier(travel: float, s: WeaponStats) -> float:
	var start := s.bullet_distance * 0.7
	var end := maxf(s.bullet_distance, start + 0.001)
	if travel <= start:
		return 1.0
	if travel >= end:
		return s.dmg_over_distance
	var t := (travel - start) / (end - start)
	return lerpf(1.0, s.dmg_over_distance, t)


## 枪弹曳光淡出：与 `falloff_multiplier()` 共用 70%→100% 射程这一段，
## 把伤害系数 [dmg_over_distance, 1] 归一化到 [0, 1]。
## 于是 M4 的 31.5m→45m 正好从全亮淡到透明，视觉和伤害同一条曲线。
static func visual_fade(travel: float, s: WeaponStats) -> float:
	if s == null:
		return 1.0
	var dmg_floor := clampf(s.dmg_over_distance, 0.0, 1.0)
	if dmg_floor >= 0.999:
		# 没有超距衰减的武器没有淡出区：射程内全亮，到终点直接透明。
		return 1.0 if travel < s.bullet_distance - BULLET_RANGE_EPS else 0.0
	var keep := falloff_multiplier(travel, s)
	return clampf((keep - dmg_floor) / (1.0 - dmg_floor), 0.0, 1.0)


## F-22 穿一层掉多少：层衰减 × 材质系数（命中盒上写 `meta "material"`）。
## 只影响"穿过去之后"的那几发，第一发照常全额。
static func pierce_material_mult(collider: Node) -> float:
	var mat := "default"
	if collider != null and collider.has_meta(&"material"):
		mat = String(collider.get_meta(&"material"))
	return clampf(FeelTuning.PIERCE_DAMAGE_MULT * FeelTuning.pierce_material_mult(mat),
		0.05, 1.0)


## 伤害结算：基础伤害 -> 距离衰减 -> 暴击 -> 弱点。单独抽出来方便测试。
static func damage_of(s: WeaponStats, travel: float, crit: bool, weak: bool) -> float:
	var dmg := s.damage * falloff_multiplier(travel, s)
	if crit:
		dmg *= s.crit_damage_factor
	if weak:
		dmg *= s.crit_damage_factor
	return dmg


## 把伤害拆成物理 / 元素两部分，给以后接护甲和抗性用。
static func split_element(s: WeaponStats, total: float) -> Dictionary:
	var ratio := clampf(s.element_ratio, 0.0, 1.0)
	var elemental := total * ratio * (1.0 + s.element_power)
	return {"physical": total * (1.0 - ratio), "elemental": elemental, "element": int(s.element)}


func _find_shootable(node: Node) -> Node:
	var n := node
	while n != null:
		if n is Player:
			return (n as Player).get_attributes()
		# 优先认 `hurt(DamageInfo)`：走 HealthComponent 的护甲 / 元素结算；
		# 老目标（探针场景里的简化靶）只有 take_damage，照样兜住。
		if n.has_method("hurt") or n.has_method("take_damage"):
			return n
		n = n.get_parent()
	return null


## 从命中组件向上找玩家本体（玩家用的是 AttributesComponent，不是自己的 hurt）。
func _player_of(node: Node) -> Player:
	var n := node
	while n != null:
		if n is Player:
			return n as Player
		n = n.get_parent()
	return null


func _scene_root() -> Node:
	var tree := get_tree()
	if tree != null and tree.current_scene != null:
		return tree.current_scene
	return get_parent()
