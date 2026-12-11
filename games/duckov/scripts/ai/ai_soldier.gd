extends CharacterBody3D
## AID.2 通用敌人（原作人形敌人：Scav / USEC / Raider …）：视觉 + 听觉 + 状态机 + 导航 + 掩体战斗。
##
## 参数全读 enemies.json 预设（`preset`），武器复用玩家同款 weapon.tscn（开火 / 枪声 / 噪声 / 弹道
## 表现一致）。命中结算走 A-13 瞄准误差模型：子弹本身只打关卡与可击层（玩家胶囊在第 2 层，
## 子弹打不到），伤害由模型判定后送进玩家 AttributesComponent —— 与锈潮炮塔同一条结算链。
##
## 状态（A-10 / A-11 / A-12 / A-16）：
##   PATROL 巡逻   GUARD 驻守   ALERT 警觉   SEARCH 搜查   CHASE 追击
##   LOST 失去目标 RETURN 回归  COMBAT 战斗  DOWN 倒地     DEAD 死亡
## 感知驱动的转移在 `ai_think()`（由 AiWorld 按预算调度），状态内计时 / 移动每帧在 `_physics_process()`。

const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")
const AiPerception := preload("res://games/duckov/scripts/ai/ai_perception.gd")
const AiFsm := preload("res://games/duckov/scripts/ai/ai_fsm.gd")
const AiAim := preload("res://games/duckov/scripts/ai/ai_aim.gd")
const AiCover := preload("res://games/duckov/scripts/ai/ai_cover.gd")
const AiWorld := preload("res://games/duckov/scripts/ai/ai_world.gd")
const AiGrenade := preload("res://games/duckov/scripts/ai/ai_grenade.gd")
const NavAgent := preload("res://games/duckov/scripts/nav/nav_agent.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")
const BattleTestRulesScript := preload("res://games/duckov/scripts/battle_test_rules.gd")
const WEAPON_SCENE := preload("res://games/duckov/scenes/weapon.tscn")
const DUCK_SCENE := "res://games/duckov/art/character/DuckV2_2.fbx"

const GRAVITY := 24.0
const WALK_SPEED := 2.2
const RUN_SPEED := 4.0
const STAGGER := 0.12
const DOWN_TIME := 0.7
## 追击拴绳：离家超过这么远就放弃（A-25 的跨区规则在 AID.3 细化）
const LEASH := 70.0
const LOST_SIGHT_TO_CHASE := 2.5
const SUPPRESS_HIT := 1.5
const GRENADE_CD := 18.0
## 找掩体的半径 = combatMoveRange × 它。原作 combatMoveRange 是战斗走位幅度（Scav 8 m），
## 掩体允许稍远一点（多跑两步躲进去）[待调：对拍录像里的掩体距离]
const COVER_SEARCH_MULT := 1.5
## 人形 AI 的胶囊半径；安全区硬边界按它再加余量
const BODY_RADIUS := 0.35

const STATE_COLOR := {
	"PATROL": Color(0.55, 0.85, 0.55), "GUARD": Color(0.45, 0.7, 0.95),
	"ALERT": Color(1.0, 0.85, 0.2), "SEARCH": Color(1.0, 0.6, 0.15),
	"CHASE": Color(1.0, 0.35, 0.2), "COMBAT": Color(1.0, 0.15, 0.15),
	"LOST": Color(0.75, 0.55, 0.95), "RETURN": Color(0.6, 0.75, 0.75),
	"DOWN": Color(0.4, 0.4, 0.4), "DEAD": Color(0.25, 0.25, 0.25),
}
const STATE_LABEL := {
	"PATROL": "巡逻", "GUARD": "驻守", "ALERT": "警觉", "SEARCH": "搜查", "CHASE": "追击",
	"COMBAT": "战斗", "LOST": "失去目标", "RETURN": "回归", "DOWN": "倒地", "DEAD": "死亡",
}

signal died(unit: Node3D)

@export var preset := "EnemyPreset_Scav"
@export var loadout: Array[String] = ["vector9"]
@export var guard := false
@export var guard_yaw_deg := 0.0
@export var nav_size := "duck"
@export var grenades := 1
@export var display_name := ""

var faction := FactionDefs.ENEMY
var cfg: Dictionary = {}
var alive := true
var hp := 45.0
var max_hp := 45.0
var home := Vector3.ZERO
var perception: AiPerception = null
var fsm: AiFsm = null
var aim: AiAim = null
var nav: NavAgent = null
var squad: RefCounted = null
var weapon: Node3D = null

var _goal := Vector3.INF
var _speed := WALK_SPEED
var _face_point := Vector3.INF
var _wait := 0.0
var _stimulus := Vector3.INF
var _stim_conf := 1.0
var _search_center := Vector3.INF
var _search_radius := 6.0
var _search_points := 0
var _react_left := 0.0
var _firing := false
var _shot_plan: Dictionary = {}
var _cover: Dictionary = {}
var _cover_phase := ""
var _phase_left := 0.0
var _cover_left := 0.0
var _flank_done := false
var _strafe_left := 0.0
var _burst_left := 0.0
var _pause_left := 0.0
var _stagger_left := 0.0
var _suppressed_until := 0.0
var _grenade_cd := 4.0
var _grenade_check := 0.0
var _offscreen := false
var _last_scatter := 0.0
var _down_t := 0.0
var _pivot: Node3D = null
var _label: Label3D = null
var _ring: MeshInstance3D = null
var _muzzle: Node3D = null
var _world: Node = null


func _ready() -> void:
	cfg = EnemyDefs.preset(preset)
	max_hp = EnemyDefs.f(cfg, "health")
	hp = max_hp
	if home == Vector3.ZERO:
		home = global_position
	var safe_pos := RaidZone.keep_out(global_position, BODY_RADIUS)
	if safe_pos.distance_squared_to(global_position) > 0.000001:
		global_position = safe_pos
	home = global_position
	collision_layer = 16
	collision_mask = 1 | 2 | 16
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.3
	FactionDefs.assign(self, FactionDefs.ENEMY)
	add_to_group("ai_soldier")
	add_to_group("nav_debug_agent")
	_build_body()
	_build_weapon()
	perception = AiPerception.new(cfg, self)
	if weapon != null:
		perception.ignore_sources = [str(weapon.get_instance_id())]
	_world = AiWorld.of()
	aim = AiAim.new(cfg, float(_world.call("difficulty_mult")) if _world != null else 1.0)
	nav = NavAgent.new(nav_size, 0.6)
	_build_fsm()
	if _world != null:
		_world.call("register", self)
	fsm.start("GUARD" if guard else "PATROL")


func _exit_tree() -> void:
	if _world != null and is_instance_valid(_world):
		_world.call("unregister", self)
	AiCover.release(self)
	if squad != null:
		squad.call("remove", self)


func place_at(p: Vector3) -> void:
	global_position = RaidZone.keep_out(p, BODY_RADIUS)
	home = global_position


func join_squad(s: RefCounted) -> void:
	squad = s
	s.call("add", self)


func get_faction() -> String:
	return faction


func is_dead() -> bool:
	return not alive


# ---------------------------------------------------------------- 造型

func _build_body() -> void:
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.5
	shape.shape = cap
	shape.position = Vector3(0.0, 0.75, 0.0)
	add_child(shape)
	# 子弹的掩码是 1|8：可击层单独一组命中体，bullet._find_shootable 往上找到本节点的 hurt()。
	# F-23 部位命中盒：meta 是 CollisionObject3D 级的，一个体带多个形状没法区分部位，
	# 所以每个部位一个 StaticBody3D。竖向贴模型剪影切：头 1.02~1.52 / 胸 0.52~1.02 / 腹 0.02~0.52，
	# 翅膀是鸭形轮廓左右各一小块、贴在胸腔两侧；打中哪块，DamageInfo.part_of() 就读出哪块。
	_add_part_box("HitBox_Head", "head", _part_capsule(0.25, 0.5), Vector3(0.0, 1.27, 0.0))
	_add_part_box("HitBox_Chest", "chest", _part_capsule(0.4, 0.5), Vector3(0.0, 0.77, 0.0))
	_add_part_box("HitBox_Abdomen", "abdomen", _part_capsule(0.38, 0.5), Vector3(0.0, 0.27, 0.0))
	var wing := BoxShape3D.new()
	wing.size = Vector3(0.1, 0.4, 0.6)
	_add_part_box("HitBox_Wing_L", "wing", wing, Vector3(-0.45, 0.77, 0.0))
	_add_part_box("HitBox_Wing_R", "wing", wing, Vector3(0.45, 0.77, 0.0))
	_pivot = Node3D.new()
	_pivot.name = "ModelPivot"
	_pivot.position = Vector3(0.027, 0.0, -0.18)
	add_child(_pivot)
	var ps := load(DUCK_SCENE) as PackedScene
	if ps != null:
		var duck := ps.instantiate() as Node3D
		duck.scale = Vector3.ONE * 84.0
		duck.position = Vector3(-0.027, 0.0, 0.18)
		_pivot.add_child(duck)
		# 鸭子 FBX 自带一捆 FakeAO_* 假阴影面片（玩家那边会整组隐藏）；
		# 这里不藏的话，它们跟着模型 84 倍缩放糊在地上，就是"敌人显示不对"的黑块。
		_hide_fake_ao(duck)
	else:
		var mi := MeshInstance3D.new()
		var cm := CapsuleMesh.new()
		cm.radius = 0.35
		cm.height = 1.4
		mi.mesh = cm
		mi.position = Vector3(0, 0.7, 0)
		_pivot.add_child(mi)
	# 敌方标识：红头巾 + 脚下阵营环（美术阶段换成预设外观）
	var band := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.5, 0.12, 0.5)
	band.mesh = bm
	band.position = Vector3(-0.027, 1.12, 0.12)
	band.material_override = _flat_mat(Color(0.85, 0.12, 0.1))
	_pivot.add_child(band)
	_ring = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.48
	tm.outer_radius = 0.6
	_ring.mesh = tm
	_ring.position = Vector3(0, 0.04, 0)
	_ring.scale = Vector3(1.0, 0.15, 1.0)
	_ring.material_override = _flat_mat(Color(0.9, 0.15, 0.1))
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0009
	_label.font_size = 22
	_label.outline_size = 7
	_label.position = Vector3(0, 2.15, 0)
	_label.visible = false
	add_child(_label)


## 藏掉鸭子 FBX 自带的 FakeAO_* 假阴影面片（递归整组隐藏，同 player.gd）。
func _hide_fake_ao(n: Node) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).name.begins_with("FakeAO"):
		(n as MeshInstance3D).visible = false
	for c in n.get_children():
		_hide_fake_ao(c)


## F-23 部位命中盒公共件：layer 8（子弹掩码 1|8 里的可击层），
## meta "part" 由 DamageInfo.part_of() 读取，读不出就按躯干结算。
func _add_part_box(id: String, part: String, shape: Shape3D, pos: Vector3) -> void:
	var hb := StaticBody3D.new()
	hb.name = id
	hb.collision_layer = 8
	hb.collision_mask = 0
	hb.set_meta(&"part", part)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = pos
	hb.add_child(cs)
	add_child(hb)


func _part_capsule(radius: float, height: float) -> CapsuleShape3D:
	var c := CapsuleShape3D.new()
	c.radius = radius
	c.height = height
	return c


func _build_weapon() -> void:
	weapon = WEAPON_SCENE.instantiate() as Node3D
	weapon.set("loadout_ids", loadout)
	weapon.position = Vector3(-0.027, 0.733, 0.18)
	_pivot.add_child(weapon)
	weapon.set("infinite_ammo", true)
	if weapon.has_signal("fired"):
		weapon.connect("fired", _on_fired)
	_muzzle = weapon.get_node_or_null("Model/Muzzle") as Node3D


static func _flat_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m


# ---------------------------------------------------------------- 状态机

func _build_fsm() -> void:
	fsm = AiFsm.new(self)
	fsm.add("PATROL", _patrol_tick, _patrol_enter)
	fsm.add("GUARD", _guard_tick, _guard_enter)
	fsm.add("ALERT", _alert_tick, _alert_enter)
	fsm.add("SEARCH", _search_tick, _search_enter)
	fsm.add("CHASE", _chase_tick, _chase_enter)
	fsm.add("COMBAT", _combat_tick, _combat_enter, _combat_exit)
	fsm.add("LOST", _lost_tick, _lost_enter)
	fsm.add("RETURN", _return_tick, _return_enter)
	fsm.add("DOWN", _down_tick, _down_enter)
	fsm.add("DEAD", Callable(), _dead_enter)


func _calm() -> bool:
	return fsm.is_in(["PATROL", "GUARD", "RETURN"])


## --- 巡逻：家附近 patrolRange 内挑能走到的点，到点停 1.5~3.5 s 四处看
func _patrol_enter() -> void:
	_speed = WALK_SPEED
	_pick_patrol()


func _pick_patrol() -> void:
	var r := EnemyDefs.f(cfg, "patrolRange")
	var svc := NavServiceScript.of()
	var p := home
	# 巡逻点可能擦进安全区（家就在基地边），重挑几次；仍不行就夹回边界外。
	for _i in 8:
		if svc != null and svc.call("is_ready", nav_size):
			p = svc.call("random_point_near", home, r, nav_size)
		else:
			var a := randf() * TAU
			p = home + Vector3(cos(a), 0.0, sin(a)) * sqrt(randf()) * r
		if RaidZone.is_clear(p, BODY_RADIUS):
			break
	_goal = RaidZone.keep_out(p, BODY_RADIUS)
	_wait = randf_range(1.5, 3.5)
	_face_point = Vector3.INF


func _patrol_tick(dt: float) -> void:
	if _goal == Vector3.INF or _arrived():
		_goal = Vector3.INF
		_wait -= dt
		if fmod(fsm.since, 1.6) < dt:
			_face_point = global_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)) * 5.0
		if _wait <= 0.0:
			_pick_patrol()


## --- 驻守：站在岗位，朝 guard_yaw 左右各扫 50°
func _guard_enter() -> void:
	_speed = WALK_SPEED
	_goal = home if flat_dist(home) > 1.0 else Vector3.INF


func _guard_tick(_dt: float) -> void:
	if _goal != Vector3.INF and _arrived():
		_goal = Vector3.INF
	if _goal == Vector3.INF:
		var yaw := deg_to_rad(guard_yaw_deg) + sin(fsm.since * 0.6) * deg_to_rad(50.0)
		_face_point = global_position + Vector3(sin(yaw), 0.0, cos(yaw)) * 5.0


## --- 警觉：停下转向刺激源，0.8~1.4 s 后去搜查（期间看清了就进战斗）
func _alert_enter() -> void:
	_goal = Vector3.INF
	_face_point = _stimulus
	_wait = randf_range(0.8, 1.4)


func _alert_tick(dt: float) -> void:
	_face_point = perception.last_seen_pos if perception.seeing else _stimulus
	_wait -= dt
	if _wait <= 0.0:
		fsm.go("SEARCH", "investigate")


## --- 搜查：先到刺激点，再在半径 4 + 8 × (1 - 置信度) 内连搜 4 个点；超时回归
func _search_enter() -> void:
	_speed = (WALK_SPEED + RUN_SPEED) * 0.5
	_search_center = _stimulus if _stimulus != Vector3.INF else global_position
	_search_radius = 4.0 + 8.0 * (1.0 - clampf(_stim_conf, 0.0, 1.0))
	_search_points = 0
	_goal = _search_center
	_face_point = Vector3.INF
	_wait = 0.0


func _search_tick(dt: float) -> void:
	if fsm.since > EnemyDefs.f(cfg, "forgetTime") * 1.5 or _search_points >= 4:
		fsm.go("RETURN", "search_timeout")
		return
	if _goal == Vector3.INF or _arrived():
		_goal = Vector3.INF
		_wait -= dt
		if _wait <= 0.0:
			_search_points += 1
			_wait = randf_range(0.6, 1.4)
			_goal = _nav_point_near(_search_center, _search_radius)


## --- 追击：跑向最后看见的位置（按当时速度外推 0.8 s）；到了还没看见 = 失去目标
func _chase_enter() -> void:
	_speed = RUN_SPEED
	var p := perception.last_seen_pos
	if p == Vector3.INF:
		p = _stimulus
	_goal = p + perception.last_seen_vel * 0.8 if p != Vector3.INF else Vector3.INF
	_face_point = Vector3.INF


func _chase_tick(dt: float) -> void:
	if flat_dist(home) > LEASH:
		fsm.go("LOST", "leash")
		return
	_try_grenade(dt)
	if _goal == Vector3.INF or _arrived() or nav.status in ["stuck", "partial"] and nav.path.is_empty():
		fsm.go("LOST", "reached_last_seen")


## --- 失去目标：在最后已知点附近小范围看 forgetTime 秒，然后回归
func _lost_enter() -> void:
	_speed = WALK_SPEED
	_search_center = perception.last_seen_pos if perception.last_seen_pos != Vector3.INF else global_position
	_goal = Vector3.INF
	_wait = 0.5


func _lost_tick(dt: float) -> void:
	if fsm.since > EnemyDefs.f(cfg, "forgetTime"):
		fsm.go("RETURN", "forget")
		return
	if _goal == Vector3.INF or _arrived():
		_goal = Vector3.INF
		_wait -= dt
		if _wait <= 0.0:
			_wait = randf_range(1.0, 2.0)
			_goal = _nav_point_near(_search_center, 5.0)


## --- 回归：走回家，到了恢复巡逻 / 驻守
func _return_enter() -> void:
	_speed = WALK_SPEED
	home = RaidZone.keep_out(home, BODY_RADIUS)
	_goal = home
	_face_point = Vector3.INF
	AiCover.release(self)


func _return_tick(_dt: float) -> void:
	if _arrived() or flat_dist(home) < 1.2:
		fsm.go("GUARD" if guard else "PATROL", "home")


# ---------------------------------------------------------------- 战斗（A-12）

func _combat_enter() -> void:
	_speed = RUN_SPEED
	_cover = {}
	_cover_phase = ""
	_cover_left = 0.0
	_flank_done = false
	_burst_left = 0.0
	_pause_left = 0.0
	if fsm.prev != "CHASE" or perception.seen_ago() > 1.0:
		_react_left = aim.reaction_delay(perception.night_reaction(_light()))
	if squad != null and perception.target != null:
		squad.call("share_target", perception.target, perception.last_seen_pos, self)
	if _world != null:
		_world.call("raise_alert", global_position, self, 1.0)


func _combat_exit() -> void:
	_firing = false
	_pivot.position.y = 0.0


func _combat_tick(dt: float) -> void:
	var t := perception.target
	if t == null or not is_instance_valid(t) or AiPerception._is_dead(t):
		fsm.go("RETURN", "target_down")
		return
	if not perception.seeing and perception.seen_ago() > LOST_SIGHT_TO_CHASE:
		fsm.go("CHASE", "lost_sight")
		return
	var tp := t.global_position if perception.seeing else perception.last_seen_pos
	_face_point = tp
	_react_left -= dt
	_try_grenade(dt)
	var move_range := EnemyDefs.f(cfg, "combatMoveRange")
	var suppressed := _now() < _suppressed_until
	# 小队侧翼：先绕过去，到了再找掩体
	if squad != null and not _flank_done:
		var fp: Vector3 = squad.call("flank_point", self, tp, move_range, dt)
		if fp != Vector3.INF:
			_goal = _nav_point_near(fp, 2.0)
			_speed = RUN_SPEED
			_set_burst(dt, true)
			if _arrived() or nav.status in ["stuck", "no_path"]:
				_flank_done = true
				_cover = {}
			return
	_cover_left -= dt
	var ex: Array[RID] = [get_rid()]
	if _cover.is_empty() or _cover_left <= 0.0 \
			or not AiCover.still_covers(self, _cover["pos"] as Vector3, tp, ex):
		_cover_left = 3.0
		_cover = AiCover.best(self, tp, move_range * COVER_SEARCH_MULT, ex)
		_cover_phase = "move" if not _cover.is_empty() else "strafe"
		_phase_left = 0.0
	match _cover_phase:
		"move":
			_goal = _cover["pos"]
			_speed = RUN_SPEED
			_pivot.position.y = 0.0
			_set_burst(dt, bool(cfg.get("shootCanMove", true)))
			if _arrived():
				_cover_phase = "hide"
				_phase_left = EnemyDefs.range_sample(cfg, "shootTimeSpaceRange")
		"hide":
			_goal = Vector3.INF
			_firing = false
			_pivot.position.y = -0.35
			# 被压制时躲得更久（计时只走 40%）
			_phase_left -= dt * (0.4 if suppressed else 1.0)
			if _phase_left <= 0.0:
				if (_cover["peek"] as Vector3) != Vector3.INF:
					_cover_phase = "peek"
					_phase_left = EnemyDefs.range_sample(cfg, "shootTimeRange") + EnemyDefs.f(cfg, "shootDelay")
					_react_left = maxf(_react_left, EnemyDefs.f(cfg, "shootDelay"))
				else:
					_cover = {}
		"peek":
			var pk: Vector3 = _cover["peek"]
			_goal = pk if flat_dist(pk) > 0.4 else Vector3.INF
			_pivot.position.y = 0.0
			_firing = perception.seeing and _react_left <= 0.0
			_phase_left -= dt
			if _phase_left <= 0.0 or suppressed:
				_cover_phase = "hide"
				_firing = false
				_phase_left = EnemyDefs.range_sample(cfg, "shootTimeSpaceRange")
		_:
			# 没掩体：在 combatMoveRange 一半里横移，边走边点射
			_pivot.position.y = 0.0
			_strafe_left -= dt
			if _strafe_left <= 0.0 or _goal == Vector3.INF:
				_strafe_left = EnemyDefs.range_sample(cfg, "combatMoveTimeRange")
				var side := Vector3(tp.z - global_position.z, 0.0, global_position.x - tp.x).normalized()
				_goal = _nav_point_near(global_position + side * randf_range(-1.0, 1.0) * move_range * 0.5, 1.5)
				_speed = WALK_SPEED
			_set_burst(dt, true)


## 点射节奏：开火 shootTimeRange 秒，停 shootTimeSpaceRange 秒（首发前等反应时间）
func _set_burst(dt: float, allowed: bool) -> void:
	if not allowed or not perception.seeing or _react_left > 0.0:
		_firing = false
		return
	if _burst_left > 0.0:
		_burst_left -= dt
		_firing = true
		if _burst_left <= 0.0:
			_pause_left = EnemyDefs.range_sample(cfg, "shootTimeSpaceRange")
		return
	_firing = false
	_pause_left -= dt
	if _pause_left <= 0.0:
		_burst_left = EnemyDefs.range_sample(cfg, "shootTimeRange")


## 投掷：目标躲起来 ≥ 3 s、最后位置在 6~18 m、冷却好了，每秒 50% 概率扔一颗
func _try_grenade(dt: float) -> void:
	_grenade_cd -= dt
	_grenade_check -= dt
	if grenades <= 0 or _grenade_cd > 0.0 or _grenade_check > 0.0:
		return
	_grenade_check = 1.0
	if perception.seeing or perception.seen_ago() < 3.0 or perception.last_seen_pos == Vector3.INF:
		return
	var d := flat_dist(perception.last_seen_pos)
	if d < 6.0 or d > 18.0 or randf() > 0.5:
		return
	request_throw(perception.last_seen_pos)


func request_throw(at: Vector3) -> void:
	if grenades <= 0:
		return
	grenades -= 1
	_grenade_cd = GRENADE_CD
	var from := global_position + Vector3(0.0, 1.4, 0.0)
	AiGrenade.throw_at(get_parent(), from, at, self)
	if _world != null:
		_world.call("note_transition", self, fsm.state, fsm.state, "throw")


# ---------------------------------------------------------------- 感知驱动的转移

## AiWorld 按预算调度；没有 AiWorld 时每帧自己调
func ai_think(dt: float) -> void:
	if not alive:
		return
	var light := _light()
	perception.update(dt, light, _candidates(perception.base_sight(light) + 2.0))
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	_offscreen = cam != null and not cam.is_position_in_frustum(global_position + Vector3(0, 1, 0))
	if fsm.is_in(["DOWN", "DEAD"]):
		return
	if perception.seeing:
		if perception.awareness >= 1.0:
			if fsm.state != "COMBAT":
				fsm.go("COMBAT", "sight")
			elif squad != null:
				squad.call("share_target", perception.target, perception.last_seen_pos, self)
			return
		if (_calm() or fsm.state == "SEARCH") and perception.awareness > 0.25:
			_stimulus = perception.last_seen_pos
			_stim_conf = 1.0
			fsm.go("ALERT", "glimpse")
		return
	var h := perception.heard
	if not h.is_empty() and fsm.is_in(["PATROL", "GUARD", "RETURN", "LOST", "SEARCH"]):
		var p: Vector3 = h["pos"]
		if fsm.state == "SEARCH" or fsm.state == "LOST":
			# 新声音比当前搜查点更新 → 改去新点
			if _search_center == Vector3.INF or p.distance_to(_search_center) > 6.0:
				_stimulus = p
				_stim_conf = float(h["confidence"])
				fsm.go("ALERT", "noise")
		else:
			_stimulus = p
			_stim_conf = float(h["confidence"])
			fsm.go("ALERT", "noise")


func _candidates(radius: float) -> Array:
	var out: Array = []
	for g in ["player", "net_player"]:
		for n in get_tree().get_nodes_in_group(g):
			if n is Node3D and not out.has(n) and FactionDefs.nodes_hostile(self, n):
				out.append(n)
	if _world != null:
		for n in _world.call("neighbors", global_position, radius) as Array:
			if n != self and not out.has(n) and FactionDefs.nodes_hostile(self, n):
				out.append(n)
	return out


## A-15：队友（AiWorld 半径内同阵营）发现目标 / 挨打 / 开火
func on_ally_alert(pos: Vector3, strength: float, from: Node3D) -> void:
	if not alive or not fsm.is_in(["PATROL", "GUARD", "RETURN", "SEARCH", "LOST", "ALERT"]):
		return
	if RaidZone.in_safe(pos):
		return
	var ft: Node3D = from.get("perception").target if from != null and from.get("perception") != null else null
	if ft != null and is_instance_valid(ft) and RaidZone.in_safe(ft.global_position):
		return
	perception.awareness = maxf(perception.awareness, 0.5 * strength)
	_stimulus = (from.get("perception").last_seen_pos as Vector3) if ft != null else pos
	_stim_conf = clampf(strength, 0.2, 1.0)
	if strength >= 0.5 and ft != null:
		perception.notify(_stimulus, ft, 0.6)
		fsm.go("CHASE", "ally")
	elif fsm.state != "ALERT":
		fsm.go("ALERT", "ally")


## A-14：小队共享目标
func on_squad_target(t: Node3D, pos: Vector3) -> void:
	if not alive or fsm.is_in(["COMBAT", "CHASE", "DOWN", "DEAD"]):
		return
	if RaidZone.in_safe(pos) or (t != null and is_instance_valid(t) \
			and RaidZone.in_safe(t.global_position)):
		return
	perception.notify(pos, t, 0.6)
	fsm.go("CHASE", "squad")


# ---------------------------------------------------------------- 每帧

func _physics_process(delta: float) -> void:
	if _world == null or not is_instance_valid(_world):
		_world = AiWorld.of()
		if _world != null:
			_world.call("register", self)
		else:
			ai_think(delta)
	_safe_zone_break()
	fsm.tick(delta)
	if not alive:
		_apply_gravity_only(delta)
		return
	_stagger_left -= delta
	if _goal != Vector3.INF:
		_goal = RaidZone.keep_out(_goal, BODY_RADIUS)
	var dir := Vector3.ZERO
	if _goal != Vector3.INF and _stagger_left <= 0.0:
		nav.set_target(_goal)
		dir = nav.next_direction(NavServiceScript.of(), global_position, delta)
	elif _goal == Vector3.INF:
		nav.clear()
	var vel := velocity
	var spd := _speed * EnemyDefs.f(cfg, "moveSpeedFactor") * (0.55 if _firing else 1.0)
	vel.x = move_toward(vel.x, dir.x * spd, 30.0 * delta)
	vel.z = move_toward(vel.z, dir.z * spd, 30.0 * delta)
	vel.y = 0.0 if is_on_floor() else vel.y - GRAVITY * delta
	velocity = vel
	move_and_slide()
	_keep_out_of_safe()
	_turn(dir, delta)
	_tick_weapon(delta)
	_update_label()


## 目标 / 最后已知点 / 路径点进安全区：立刻断感知、停火、松掩体，切回 RETURN。
## 只清安全区内的路径点而不清目标，让正常野外战斗仍能在边界外继续。
func _safe_zone_break() -> bool:
	var t := perception.target
	if t != null and is_instance_valid(t) and RaidZone.in_safe(t.global_position):
		perception.forget()
		_goal = Vector3.INF
		_stimulus = Vector3.INF
		_search_center = Vector3.INF
		_face_point = Vector3.INF
		_firing = false
		AiCover.release(self)
		if not fsm.is_in(["RETURN", "DOWN", "DEAD"]):
			fsm.go("RETURN", "safe_zone")
		return true
	if _goal != Vector3.INF and RaidZone.in_safe(_goal):
		_goal = Vector3.INF
		AiCover.release(self)
	return false


func _keep_out_of_safe() -> bool:
	var safe_pos := RaidZone.keep_out(global_position, BODY_RADIUS)
	if safe_pos.distance_squared_to(global_position) <= 0.000001:
		return false
	global_position = safe_pos
	velocity.x = 0.0
	velocity.z = 0.0
	return true


func _turn(move_dir: Vector3, delta: float) -> void:
	var want := Vector3.ZERO
	if _face_point != Vector3.INF:
		want = Vector3(_face_point.x - global_position.x, 0.0, _face_point.z - global_position.z)
	elif move_dir.length_squared() > 0.01:
		want = move_dir
	if want.length_squared() < 0.0004:
		return
	var rate_deg := EnemyDefs.f(cfg, "combatTurnSpeed") if fsm.is_in(["COMBAT", "CHASE"]) else EnemyDefs.f(cfg, "patrolTurnSpeed")
	var target_yaw := atan2(want.x, want.z)
	var step := deg_to_rad(rate_deg) * delta
	var d := wrapf(target_yaw - rotation.y, -PI, PI)
	rotation.y = target_yaw if absf(d) <= step else rotation.y + signf(d) * step


func _tick_weapon(delta: float) -> void:
	if weapon == null:
		return
	var t := perception.target
	var fire := _firing and t != null and is_instance_valid(t)
	if fire:
		var chest := t.global_position + Vector3(0.0, 1.0, 0.0)
		var mz := _muzzle.global_position if _muzzle != null else global_position + Vector3(0, 1.2, 0)
		# 枪口到目标被挡就不开（掩体后面不浪费子弹）
		if not perception.has_los(mz, chest, t):
			fire = false
		else:
			if _shot_plan.is_empty():
				var scatter := aim.scatter_deg(float(weapon.call("get_spread_degrees")), _offscreen, AiAim.is_running(t))
				_last_scatter = scatter
				_shot_plan = aim.resolve(scatter, mz.distance_to(chest))
			var side := Vector3(chest.z - mz.z, 0.0, mz.x - chest.x).normalized()
			weapon.call("set_aim_point", chest + side * float(_shot_plan["miss"]))
	weapon.call("set_aim_direction", Vector3(sin(rotation.y), 0.0, cos(rotation.y)))
	# 自身移动散布：和玩家一样按水平速度 / 跑速喂给武器（边走边打明显更散）
	weapon.call("set_move_ratio", clampf(Vector2(velocity.x, velocity.z).length() / RUN_SPEED, 0.0, 1.0))
	weapon.call("update", delta, fire, fire)


## 枪真的响了：按预先抽好的误差结算这一发（A-13）
func _on_fired(_stats: Resource) -> void:
	var t := perception.target
	var plan := _shot_plan
	_shot_plan = {}
	if not BattleTestRulesScript.player_damage_enabled:
		return
	if plan.is_empty() or t == null or not is_instance_valid(t) or not bool(plan["hit"]):
		return
	var mz := _muzzle.global_position if _muzzle != null else global_position
	var info: DamageInfo = Bullet.make_damage(weapon.call("get_stats"), mz.distance_to(t.global_position))
	info.damage_value *= EnemyDefs.f(cfg, "damageMultiplier")
	info.from_character = self
	if t.has_method("get_attributes"):
		var attrs := t.call("get_attributes") as Node
		if attrs != null and attrs.has_method("take_damage"):
			attrs.call("take_damage", info)
	elif t.has_method("hurt"):
		t.call("hurt", info)


# ---------------------------------------------------------------- 挨打 / 倒地 / 死亡（A-16）

func hurt(info: DamageInfo, _weak := false) -> bool:
	if not alive or info == null:
		return false
	var from := info.from_character as Node3D
	if from != null and is_instance_valid(from) and not FactionDefs.nodes_hostile(from, self):
		return false
	var dmg := info.damage_value
	var crit := randf() < info.crit_rate
	# F-23 部位倍率：与 HealthComponent 同款语义 —— 部位倍率与暴伤取大，不叠乘。
	dmg *= maxf(DamageInfo.part_multiplier(info.hit_part),
		info.crit_damage_factor if crit else 0.0)
	info.crit = 1 if crit else 0
	info.final_damage = dmg
	hp -= dmg
	CombatFX.damage_number(global_position + Vector3(0.0, 1.6, 0.0), dmg, crit, info.hit_head)
	CombatFX.feathers(global_position + Vector3(0.0, 0.9, 0.0), Vector3.UP, Color(0.9, 0.85, 0.7), 6)
	Sfx.play_impact()
	_stagger_left = STAGGER
	_suppressed_until = _now() + SUPPRESS_HIT
	if from != null and is_instance_valid(from):
		perception.notify(from.global_position, from, 1.0)
		if squad != null:
			squad.call("share_target", from, from.global_position, self)
	if hp <= 0.0:
		fsm.go("DOWN", "killed")
		return true
	if not fsm.is_in(["COMBAT"]):
		fsm.go("COMBAT", "hit")
	if _world != null:
		_world.call("raise_alert", global_position, self, 0.8)
	return true


## 闪光弹使士兵短时失去视觉锁定并停步；时长由距离与遮挡结算。
func apply_flash(duration: float) -> void:
	_stagger_left = maxf(_stagger_left, duration)
	if perception != null:
		perception.forget()


func _down_enter() -> void:
	alive = false
	_firing = false
	_goal = Vector3.INF
	velocity = Vector3.ZERO
	_down_t = 0.0
	collision_layer = 0
	# F-23：部位命中盒是一组 HitBox_ 前缀的体，倒地时全部关掉不再挡弹
	for c in get_children():
		var hb := c as StaticBody3D
		if hb != null and String(hb.name).begins_with("HitBox"):
			hb.collision_layer = 0
	if weapon != null:
		weapon.call("update", 0.0, false, false)


func _down_tick(dt: float) -> void:
	_down_t += dt
	_pivot.rotation.x = lerpf(0.0, -PI * 0.5, clampf(_down_t / 0.35, 0.0, 1.0))
	_pivot.position.y = lerpf(0.0, 0.25, clampf(_down_t / 0.35, 0.0, 1.0))
	if _down_t >= DOWN_TIME:
		fsm.go("DEAD", "down_timeout")


func _dead_enter() -> void:
	died.emit(self)
	if bool(cfg.get("dropBoxOnDead", true)):
		var c := Corpse.spawn(global_position + Vector3(0.0, 0.1, 0.0), Corpse.Source.PLAYER, _loot())
		if c != null:
			c.label = "%s的尸体" % (display_name if display_name != "" else "敌人")
	if _world != null and is_instance_valid(_world):
		_world.call("unregister", self)
	queue_free()


## 掉落：手上那把枪 + 1 件普通杂物（AID.3 / A-17 按 enemies.json 的 loot_box_pid 全量落地）
func _loot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not loadout.is_empty():
		var w := WeaponRegistry.weapon_by_id(loadout[0])
		var wi := ItemRegistry.item_for_weapon(w) if w != null else null
		if wi != null:
			out.append({"item_id": wi.id, "count": 1, "durability": wi.max_durability * randf_range(0.3, 0.7),
				"generation": 0, "serial": Corpse.next_serial()})
	var commons: Array = []
	for it in ItemRegistry.items():
		if it.quality == ItemDefs.Quality.COMMON and it.value <= 200 and it.max_stack > 1:
			commons.append(it)
	if not commons.is_empty():
		var pick: ItemData = commons[randi() % commons.size()]
		out.append({"item_id": pick.id, "count": 1 + randi() % 2, "durability": pick.max_durability,
			"generation": 0, "serial": 0})
	return out


func _apply_gravity_only(delta: float) -> void:
	velocity = Vector3(0.0, velocity.y - GRAVITY * delta if not is_on_floor() else 0.0, 0.0)
	move_and_slide()


# ---------------------------------------------------------------- 工具 / 调试

func _arrived() -> bool:
	if _goal == Vector3.INF:
		return true
	return flat_dist(_goal) <= 0.7 or nav.status in ["arrived", "partial", "stuck"] and nav.path.size() > 0 \
		and flat_dist(nav.path[nav.path.size() - 1]) <= 0.8


func _nav_point_near(p: Vector3, r: float) -> Vector3:
	var svc := NavServiceScript.of()
	if svc != null and svc.call("is_ready", nav_size):
		return svc.call("random_point_near", p, r, nav_size)
	var a := randf() * TAU
	return p + Vector3(cos(a), 0.0, sin(a)) * sqrt(randf()) * r


func _light() -> float:
	return float(_world.get("light_level")) if _world != null and is_instance_valid(_world) else 1.0


func flat_dist(p: Vector3) -> float:
	return Vector2(p.x - global_position.x, p.z - global_position.z).length()


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001


func debug_info() -> Dictionary:
	return {
		"kind": "soldier", "name": display_name if display_name != "" else str(name),
		"state": fsm.state if fsm != null else "", "cause": fsm.cause if fsm != null else "",
		"since": fsm.since if fsm != null else 0.0,
		"awareness": perception.awareness if perception != null else 0.0,
		"seeing": perception.seeing if perception != null else false,
		"eff_dist": perception.eff_dist if perception != null else 0.0,
		"half_angle": perception.half_angle if perception != null else PI,
		"last_seen": perception.last_seen_pos if perception != null else Vector3.INF,
		"heard": perception.heard.get("pos", Vector3.INF) if perception != null else Vector3.INF,
		"cover": _cover.get("pos", Vector3.INF), "cover_phase": _cover_phase,
		"nav": nav.status if nav != null else "", "role": squad.call("role_of", self) if squad != null else "",
		"hp": hp, "max_hp": max_hp, "firing": _firing,
		"aim": "%d/%d@%.1f°" % [aim.hits, aim.shots, _last_scatter] if aim != null else "",
		"color": STATE_COLOR.get(fsm.state if fsm != null else "", Color.WHITE),
	}


func debug_path() -> PackedVector3Array:
	if nav == null or _goal == Vector3.INF or nav.path.is_empty():
		return PackedVector3Array()
	return nav.remaining(global_position)


func debug_color() -> Color:
	return STATE_COLOR.get(fsm.state, Color.WHITE) as Color


func _update_label() -> void:
	var show := _world != null and is_instance_valid(_world) and bool(_world.get("debug_draw"))
	_label.visible = show
	if not show:
		return
	var st := fsm.state
	var extra := ""
	if st == "COMBAT":
		extra = " · %s" % {"move": "转移", "hide": "掩体", "peek": "探头", "strafe": "横移", "": ""}.get(_cover_phase, _cover_phase)
	var role := str(squad.call("role_of", self)) if squad != null else ""
	if role != "" and role != "anchor":
		extra += " · " + {"flank_l": "左翼", "flank_r": "右翼"}.get(role, role)
	_label.text = "%s\n%s%s  %d%%" % [display_name if display_name != "" else preset.replace("EnemyPreset_", ""),
		STATE_LABEL.get(st, st), extra, int(round(perception.awareness * 100.0))]
	_label.modulate = STATE_COLOR.get(st, Color.WHITE)
	(_ring.material_override as StandardMaterial3D).albedo_color = STATE_COLOR.get(st, Color(0.9, 0.15, 0.1)) as Color
