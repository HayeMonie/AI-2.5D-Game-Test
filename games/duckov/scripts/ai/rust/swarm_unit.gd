class_name SwarmUnit
extends CharacterBody3D
## 蜂群个体：一只 = 一个独立实体（文档 §11.1 的簇脑模型）。
##
## 它不做决策——不听声音、不算 POI，全部听簇脑的（脑只发"槽位在世界哪里"这一句话）。
## 但它是完整的单位：自己的胶囊碰撞体（会撞墙、会自己落地）、自己的命中盒、
## 自己的血条、自己掉血自己死。所以打蜂群是"一只一只清"，不是打一个整体血量。

const GRAVITY := 24.0
const FOLLOW_SPEED := 9.0
const SETTLE := 0.35
## 离槽位超过这个距离就直接落位，不慢慢爬：簇脑被 place_at 挪走、或者刚生成时
## 脑还没摆到位，个体都该"到了就是到了"，不该在地图上横穿。
const SNAP_DIST := 4.0
## 单只的高度：比簇脑矮一半多，一簇十几只散在 1 m 出头的槽位圈里还放得下
const UNIT_HEIGHT := 0.40
const UNIT_RADIUS := 0.18
## 命中盒高度：按模型本体包（虫伏在地上 0.40 m，立起来咬人时抬到这个高度）。
## 之前撑到 0.85 是为了迁就"水平弹道 + 枪口 0.78 m"那套压平的枪线；现在枪线
## 是真 3D 的（weapon._snap_aim_point 会把瞄准点拉到命中盒表面），命中盒就
## 该多高就多高，不用再作弊。
const HIT_HEIGHT := 0.42

var hp := 12.0
var max_hp := 12.0
var alive := true
var bite_damage := 4.0
var bite_interval := 0.8
var bite_rust := 6.0
var contact := 1.5
## 客户端上的影子：位姿由簇脑按槽位摆，自己不跑移动也不咬人
var net_puppet := false

var _cluster: Swarm = null
var _slot := Vector3.ZERO
var _bite_timer := 0.0
var _bob := 0.0
var _mesh: Node3D = null
var _pose: RustPose = null
var _bar: RustHealthBar = null
var _net_target := Vector3.ZERO
var _net_yaw := 0.0
var _net_has_target := false


## 影子只做插值/姿态；决策、重力、攻击和生死全部来自服务器。
func net_apply(pos: Vector3, yaw: float, ratio: float) -> void:
	if not net_puppet:
		return
	_net_target = pos
	_net_yaw = yaw
	_net_has_target = true
	hp = clampf(ratio, 0.0, 1.0) * max_hp
	if hp < max_hp:
		_build_bar()
	if _bar != null:
		_bar.set_ratio(hp / maxf(max_hp, 1.0))
	set_physics_process(false)
	set_process(true)


func _process(delta: float) -> void:
	if not net_puppet or not _net_has_target:
		return
	var prev := global_position
	global_position = global_position.lerp(_net_target, clampf(delta * 18.0, 0.0, 1.0))
	rotation.y = lerp_angle(rotation.y, _net_yaw, clampf(delta * 14.0, 0.0, 1.0))
	velocity = (global_position - prev) / maxf(delta, 0.001)


func setup(cluster: Swarm, slot: Vector3) -> void:
	_cluster = cluster
	_slot = slot
	# 和大单位同一套层：本体 16（跟地形/玩家碰撞），命中盒 8（子弹认这一层）
	collision_layer = 16
	collision_mask = 1 | 2
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.12
	_build_mesh()
	_build_hit_box()
	_build_body_shape()
	# 血条挨打才建：满血的虫不该顶着一条血条晃，更不该为它先垫四个节点 + 两份材质
	# （一簇十几只、场上一二十簇，这一项是节点数和 draw call 的大头）


## 个体血条：挨打才建、才亮（常亮的话一簇十几条会糊住画面）
func _build_bar() -> void:
	if _bar != null:
		return
	_bar = RustHealthBar.new()
	_bar.name = "HealthBar"
	_bar.position = Vector3(0.0, 0.58, 0.0)
	add_child(_bar)
	_bar.setup(0.50, false)


func _build_mesh() -> void:
	# 优先用美术模型（assets/fbx/Swarm-bone.fbx）；载不进来才退回占位方块。
	# 个体不是 RustUnit，所以调基类的静态版本挂在自己身上。
	_mesh = RustUnit.attach_model_to(self, "Swarm", UNIT_HEIGHT)
	if _mesh != null:
		_pose = RustUnit.install_pose(self, _mesh)
		return
	_build_box_mesh()


func _build_box_mesh() -> void:
	var root := Node3D.new()
	add_child(root)
	_mesh = root
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.52, 0.29, 0.15)
	mat.roughness = 0.85
	mat.metallic = 0.35
	var body := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.34, 0.24, 0.46)
	body.mesh = b
	body.material_override = mat
	root.add_child(body)
	# 两片颚：让"撕咬"在视觉上有个朝向
	for sx in [-1.0, 1.0]:
		var jaw := MeshInstance3D.new()
		var j := BoxMesh.new()
		j.size = Vector3(0.08, 0.07, 0.22)
		jaw.mesh = j
		jaw.material_override = mat
		jaw.position = Vector3(sx * 0.11, -0.02, 0.30)
		root.add_child(jaw)
	# 锈迹高光条
	var stripe := MeshInstance3D.new()
	var s := BoxMesh.new()
	s.size = Vector3(0.36, 0.05, 0.10)
	stripe.mesh = s
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(0.78, 0.42, 0.16)
	sm.emission_enabled = true
	sm.emission = Color(0.42, 0.18, 0.05)
	stripe.material_override = sm
	stripe.position = Vector3(0.0, 0.14, 0.0)
	root.add_child(stripe)


func _build_hit_box() -> void:
	var b := StaticBody3D.new()
	b.name = "HitBox"
	b.collision_layer = 8
	b.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.55, HIT_HEIGHT, 0.68)
	shape.shape = box
	shape.position = Vector3(0.0, HIT_HEIGHT * 0.5, 0.0)
	b.add_child(shape)
	add_child(b)


## 自己的胶囊：move_and_slide 靠它贴地、也靠它撞墙（撞墙就顺着墙滑，不会穿过去）
func _build_body_shape() -> void:
	if has_node("BodyShape"):
		return
	var shape := CollisionShape3D.new()
	shape.name = "BodyShape"
	var cap := CapsuleShape3D.new()
	cap.radius = UNIT_RADIUS
	cap.height = UNIT_HEIGHT
	shape.shape = cap
	shape.position = Vector3(0.0, UNIT_HEIGHT * 0.5, 0.0)
	add_child(shape)


## 面板用的一行：逐只列出时看得见"这只还剩多少血"
func debug_line() -> String:
	return "蜂群·个体 血%.0f/%.0f" % [hp, max_hp]


func _physics_process(delta: float) -> void:
	if not alive:
		return
	# 脑没了（被打光 / 测试图重摆）就跟着撤，别留在场上当静止的靶子
	if _cluster == null or not is_instance_valid(_cluster):
		queue_free()
		return
	# 簇脑在远处休眠了：个体跟着停。一簇十几只，各自的 move_and_slide 是开销大头。
	# 醒来时 _follow 会按 SNAP_DIST 直接落位，不会从老地方一路爬过来。
	if _cluster.dormant:
		var safe_pos := RaidZone.keep_out(global_position, UNIT_RADIUS)
		if safe_pos.distance_squared_to(global_position) > 0.000001:
			global_position = safe_pos
		return
	_follow(delta)
	_try_bite(delta)


func _follow(delta: float) -> void:
	var want := RaidZone.keep_out(_cluster.slot_global(_slot), UNIT_RADIUS)
	var d := want - global_position
	var flat := Vector3(d.x, 0.0, d.z)
	var dist := flat.length()
	if dist > SNAP_DIST:
		# 直接落位：刚生成 / 脑被挪走时会差出几十米，慢慢爬就成了横跨地图
		global_position = want
		velocity = Vector3.ZERO
	else:
		# 快到槽位就减速，否则会绕着槽位抖
		var speed := FOLLOW_SPEED * clampf(dist / SETTLE, 0.12, 1.0)
		velocity.x = flat.normalized().x * speed if dist > 0.02 else 0.0
		velocity.z = flat.normalized().z * speed if dist > 0.02 else 0.0
	velocity.y -= GRAVITY * delta
	move_and_slide()
	var safe_pos := RaidZone.keep_out(global_position, UNIT_RADIUS)
	if safe_pos.distance_squared_to(global_position) > 0.000001:
		global_position = safe_pos
		velocity.x = 0.0
		velocity.z = 0.0
	_bob += delta * 9.0
	if _mesh != null:
		_mesh.position.y = 0.04 + sin(_bob) * 0.03
		_mesh.rotation.z = sin(_bob * 0.5) * 0.12
		if dist > SETTLE:
			# 朝向在世界空间里算：整簇一起转过去的时候，每只虫的正面要各自对准
			# 自己要去的方向，不然会集体偏一个角度。
			var want_yaw: float = atan2(d.x, d.z)
			_mesh.global_rotation.y = lerp_angle(_mesh.global_rotation.y, want_yaw, 0.2)


func _try_bite(delta: float) -> void:
	_bite_timer -= delta
	if _bite_timer > 0.0:
		return
	var p := NetService.nearest_player(get_tree(), global_position)
	if p == null:
		return
	var d := p.global_position - global_position
	if Vector2(d.x, d.z).length() > contact:
		return
	# 垂直够不着就不咬：XZ 重叠但玩家在直升机里高悬时不能隔空咬人（bug2）
	# 阈值取接触距离与虫身高的较大者：站立/小跳(<1.5 m)仍算够得着，地面玩法零回归
	if absf(d.y) > maxf(contact, HIT_HEIGHT):
		return
	_bite_timer = bite_interval
	# 咬中：伤害很小，但附加锈蚀（§3.4）——痛点在钱包不在血条
	if _cluster != null:
		_cluster.on_bite(p, bite_damage, bite_rust)


func hurt(info: DamageInfo, _weak := false) -> bool:
	if not alive or info == null:
		return false
	info.final_damage = info.damage_value
	info.crit = 0 if info.crit < 0 else info.crit
	hp -= info.damage_value
	_build_bar()
	_bar.set_ratio(hp / maxf(max_hp, 1.0))
	CombatFX.damage_number(global_position + Vector3(0.0, 0.5, 0.0), info.damage_value, info.crit > 0, false)
	Sfx.play_impact()
	if hp <= 0.0:
		# 影子不死在本地：生死由服务器定，客户端先清掉的话这一簇就对不上了
		if net_puppet:
			hp = maxf(hp, 1.0)
		else:
			_die()
	return true


func _die() -> void:
	if not alive:
		return
	alive = false
	if _pose != null:
		_pose.play_death()
	CombatFX.feathers(global_position + Vector3(0.0, 0.25, 0.0), Vector3.UP,
		Color(0.55, 0.30, 0.14), 5)
	if _cluster != null and is_instance_valid(_cluster):
		_cluster.on_unit_died(self)
	# 留 0.35 s 让倒地演完；集群那边已经把个体摘掉了，晚删不影响逻辑
	set_physics_process(false)
	await get_tree().create_timer(0.35).timeout
	if is_instance_valid(self):
		queue_free()
