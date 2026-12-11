class_name Husk
extends RustUnit
## 锈行者（docs/01_策划设计/WorldX_敌人系统_锈行者_策划案_v1）：上游约束 B 里那个
## 「不追活人（**一个例外**）」的例外 —— 全场只有它会朝活人走过来。
##
## 但它追的仍然是信号不是人：只读 NoiseBus 的 POI，外加两条过滤器
## （§4.1 热源上限 / §4.2 连续刷新次数）。于是"蹲着不动"安全、"跑过去"甩得掉，
## 只有"停下来拆东西 / 换弹 / 打架"才会被它贴上 —— 它占的是玩家的操作节奏。
##
## 状态机：游荡 → 察觉 → 跟随 →（够得着）扑击 →（命中）纠缠 → 跟随；
## POI 断供 6 s → 失去 → 游荡。血线掉到 35% 首次断腿，转爬行。

## 分组名。所有数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "husk"

enum St { WANDER, NOTICE, FOLLOW, LUNGE, GRAB, LOSE }

const STATE_NAME := {
	St.WANDER: "游荡", St.NOTICE: "察觉", St.FOLLOW: "跟随",
	St.LUNGE: "扑击", St.GRAB: "纠缠", St.LOSE: "失去",
}

## 扑击命中判定：比扑击距离短一截，扑过去还得真够得着
const CONTACT := 1.8
## 失去目标后在原地转多久才回游荡（策划案 §3.2：搜索 8 s）
const SEARCH_TIME := 8.0

var state: int = St.WANDER
## 调试计数：扑了几次、抓了几次
var lunge_count := 0
var grab_count := 0

var _goal := Vector3.ZERO
var _lose_left := 0.0
var _lunge_left := 0.0
var _lunge_cd := 0.0
var _grab_left := 0.0
var _grab_tick := 0.0
var _stun := 0.0
var _crawling := false
var _slowed := false
var _slow_stats: CharacterStats = null
var _body: Node3D = null


func _ready() -> void:
	weights = RustDefs.weights_of("husk")
	max_hp = RustDefs.num(GROUP, "hp")
	weak_point_mult = RustDefs.num(GROUP, "weak_mult")
	perception_range = RustDefs.num(GROUP, "perception_range")
	super._ready()
	_goal = roam_point()
	_build_mesh()
	_build_weak_point()


func hit_radius() -> float:
	return 0.45


func hit_height() -> float:
	return 1.80


# ---------------------------------------------------------------- 外观

## 优先用美术模型（assets/fbx/Husk-bone.fbx）；载不进来才退回占位方块。
func _build_mesh() -> void:
	_body = attach_model("Husk", hit_height())
	if _body != null:
		return
	_build_box_body()


func _build_box_body() -> void:
	var root := Node3D.new()
	add_child(root)
	_body = root
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.46, 0.42, 0.34)
	mat.roughness = 0.9
	mat.metallic = 0.2
	var torso := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.52, 0.78, 0.30)
	torso.mesh = b
	torso.material_override = mat
	torso.position = Vector3(0.0, 1.12, 0.0)
	root.add_child(torso)
	var head := MeshInstance3D.new()
	var h := BoxMesh.new()
	h.size = Vector3(0.26, 0.28, 0.26)
	head.mesh = h
	head.material_override = mat
	head.position = Vector3(0.0, 1.66, 0.06)
	root.add_child(head)
	for sx in [-1.0, 1.0]:
		var arm := MeshInstance3D.new()
		var a := BoxMesh.new()
		a.size = Vector3(0.16, 0.72, 0.16)
		arm.mesh = a
		arm.material_override = mat
		arm.position = Vector3(sx * 0.34, 1.10, 0.22)
		arm.rotation.x = -0.5
		root.add_child(arm)
		var leg := MeshInstance3D.new()
		var l := BoxMesh.new()
		l.size = Vector3(0.20, 0.76, 0.20)
		leg.mesh = l
		leg.material_override = mat
		leg.position = Vector3(sx * 0.15, 0.38, 0.0)
		root.add_child(leg)


## 弱点：拼装的接缝（颈 / 腰），bullet.gd 认 weak_point 组（策划案 §6）
func _build_weak_point() -> void:
	var area := Area3D.new()
	area.name = "WeakSeam"
	area.collision_layer = 8
	area.collision_mask = 0
	area.monitorable = true
	area.add_to_group("weak_point")
	var shape := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = 0.30
	shape.shape = sp
	shape.position = Vector3(0.0, 1.52, 0.0)
	area.add_child(shape)
	add_child(area)


# ---------------------------------------------------------------- 感知

## 在基类的"取最高分 POI"之前加两条过滤器（策划案 §4）：
##   1) 热源超上限的直接丢 —— 车（10）/ 爆炸（12）都不在人形量级上，
##      于是"车"和"爆炸"天然只属于屠夫，两类单位不会抢同一个目标；
##   2) 同一个位置要连续刷新够 hits_needed 次才认，蹲行 / 路过刷不出来。
func _sense() -> void:
	_poi = {}
	_poi_score = 0.0
	var ceiling := RustDefs.num(GROUP, "heat_ceiling", 6.0)
	var need := RustDefs.int_num(GROUP, "hits_needed", 3)
	for p in NoiseBus.collect(global_position, weights, perception_range,
			zone_center(), zone_radius() if zone_bound else INF):
		var poi := p as Dictionary
		var pp := poi.get("pos", Vector3.ZERO) as Vector3
		if RaidZone.in_safe(pp):
			continue
		if float(poi.get("heat", 0.0)) > ceiling:
			continue
		if int(poi.get("hits", 1)) < need:
			continue
		_poi = poi
		_poi_score = float(poi.get("score", 0.0))
		return


# ---------------------------------------------------------------- 行为

func _physics_process(delta: float) -> void:
	if not alive:
		return
	if _tick_lod(delta):
		return
	if _lunge_cd > 0.0:
		_lunge_cd -= delta
	_check_legs()
	if _stun > 0.0:
		# 扑空的硬直：这是玩家的输出窗口（§3.2）
		_stun -= delta
		_idle(delta)
		return
	_sense()
	match state:
		St.WANDER:
			_st_wander(delta)
		St.NOTICE:
			_st_notice(delta)
		St.FOLLOW:
			_st_follow(delta)
		St.LUNGE:
			_st_lunge(delta)
		St.GRAB:
			_st_grab(delta)
		St.LOSE:
			_st_lose(delta)


func _st_wander(delta: float) -> void:
	if has_poi():
		state = St.NOTICE
		_lose_left = RustDefs.num(GROUP, "lose_time")
		return
	if flat_dist(_goal) < 2.0 or is_stuck():
		clear_stuck()
		_goal = roam_point()
	_move_to(_goal, _speed(), delta)


func _st_notice(delta: float) -> void:
	if _drop_safe_target():
		return
	if not has_poi():
		_to_lose(delta)
		return
	_lose_left = RustDefs.num(GROUP, "lose_time")
	_goal = poi_position()
	if flat_dist(_goal) <= RustDefs.num(GROUP, "follow_max") * 2.0:
		state = St.FOLLOW
		return
	_move_to(_goal, _speed(), delta)


## 跟随：吊在 3~6 m 不贴上来（§3.2）。真正的压迫来自"它一直在"，不是"它一直在咬"。
func _st_follow(delta: float) -> void:
	if _drop_safe_target():
		return
	if not has_poi():
		_to_lose(delta)
		return
	_lose_left = RustDefs.num(GROUP, "lose_time")
	_goal = poi_position()
	# 导航只认 POI 的坐标（约束 C）；要不要扑、扑没扑到才看接触——那是摸到的，不是看见的
	var p := _player()
	if p != null and flat_dist(p.global_position) <= RustDefs.num(GROUP, "lunge_range") \
			and _lunge_cd <= 0.0:
		state = St.LUNGE
		_lunge_left = RustDefs.num(GROUP, "lunge_time")
		lunge_count += 1
		return
	var d := flat_dist(_goal)
	if d > RustDefs.num(GROUP, "follow_max"):
		_move_to(_goal, _speed(), delta)
	elif d < RustDefs.num(GROUP, "follow_min"):
		# 太近了就退开一点：它不急于贴身
		_move_to(global_position + (global_position - _goal), _speed() * 0.6, delta)
		_face_dir(_flat_dir(_goal), delta)
	else:
		_face_dir(_flat_dir(_goal), delta)
		_idle(delta)


func _st_lunge(delta: float) -> void:
	_lunge_left -= delta
	var p := _player()
	if p == null:
		state = St.FOLLOW
		return
	if RaidZone.in_safe(p.global_position):
		_drop_safe_target()
		return
	var dir := _flat_dir(p.global_position)
	_face_dir(dir, delta)
	var vel := velocity
	vel.x = dir.x * RustDefs.num(GROUP, "lunge_range") / RustDefs.num(GROUP, "lunge_time")
	vel.z = dir.z * RustDefs.num(GROUP, "lunge_range") / RustDefs.num(GROUP, "lunge_time")
	vel.y -= GRAVITY * delta
	velocity = vel
	move_and_slide()
	if _keep_out_of_safe():
		# 扑到边界外被安全区弹回：按扑空处理，给玩家输出窗口。
		_lunge_left = 0.0
		_lunge_cd = RustDefs.num(GROUP, "lunge_cooldown")
		_stun = RustDefs.num(GROUP, "lunge_whiff")
		state = St.FOLLOW
		return
	_prev_pos = global_position
	if _lunge_left > 0.0:
		return
	_lunge_cd = RustDefs.num(GROUP, "lunge_cooldown")
	if flat_dist(p.global_position) <= CONTACT:
		state = St.GRAB
		_grab_left = RustDefs.num(GROUP, "grab_time")
		_grab_tick = 0.0
		grab_count += 1
		_set_slow(true)
	else:
		# 扑空 = 硬直 0.8 s，玩家的输出窗口
		_stun = RustDefs.num(GROUP, "lunge_whiff")
		state = St.FOLLOW


func _st_grab(delta: float) -> void:
	_grab_left -= delta
	_grab_tick -= delta
	var p := _player()
	if p == null:
		_release()
		state = St.FOLLOW
		return
	if RaidZone.in_safe(p.global_position):
		_drop_safe_target()
		return
	_face_dir(_flat_dir(p.global_position), delta)
	_idle(delta)
	# 挣脱：闪避 / 走远 / 队友把它打死（不设 QTE，§5）
	# 垂直差过大也算够不着（玩家进直升机高悬时 XZ 仍可能重叠），一并松手避免隔空纠缠伤害
	if flat_dist(p.global_position) > CONTACT * 1.8 \
			or absf(p.global_position.y - global_position.y) > CONTACT:
		_release()
		state = St.FOLLOW
		return
	if _grab_tick <= 0.0:
		_grab_tick = RustDefs.num(GROUP, "grab_interval")
		_hit_player(RustDefs.num(GROUP, "grab_damage"))
		if p.has_method("add_rust"):
			p.call("add_rust", RustDefs.num(GROUP, "grab_rust"))
		_interrupt(p)
	if _grab_left <= 0.0:
		_release()
		state = St.FOLLOW


func _st_lose(delta: float) -> void:
	if _poi_position_safe():
		_drop_safe_target()
		return
	if has_poi():
		state = St.NOTICE
		_lose_left = RustDefs.num(GROUP, "lose_time")
		return
	_lose_left -= delta
	_idle(delta)
	# 原地慢慢转一圈找（视觉上就是"它还在听"）
	rotation.y += delta * 0.9
	if _lose_left <= 0.0:
		state = St.WANDER
		_goal = roam_point()


func _to_lose(delta: float) -> void:
	_lose_left -= delta
	_idle(delta)
	if _lose_left <= 0.0:
		state = St.LOSE
		_lose_left = SEARCH_TIME


## 目标点 / 当前玩家在安全区里：清 POI、松手、进入 LOSE；LOSE 结束后
## 由 `roam_point()` 把单位带回自己的分区。
func _drop_safe_target() -> bool:
	var p := _player()
	var player_safe := p != null and RaidZone.in_safe(p.global_position)
	if not player_safe and not _poi_position_safe():
		return false
	_poi = {}
	_poi_score = 0.0
	_release()
	state = St.LOSE
	_lose_left = 0.0
	_goal = global_position
	return true


func _poi_position_safe() -> bool:
	return not _poi.is_empty() and RaidZone.in_safe(poi_position())


func _speed() -> float:
	if _crawling:
		return RustDefs.num(GROUP, "speed_crawl")
	match state:
		St.WANDER:
			return RustDefs.num(GROUP, "speed_patrol")
		St.NOTICE:
			return RustDefs.num(GROUP, "speed_notice")
		_:
			return RustDefs.num(GROUP, "speed")


## HP 首次掉到 35% 以下 → 断腿爬行，速度 0.9，但照样会抓（§3.2）
func _check_legs() -> void:
	if _crawling or max_hp <= 0.0:
		return
	if hp > max_hp * RustDefs.num(GROUP, "crawl_hp_ratio", 0.35):
		return
	_crawling = true
	CombatFX.feathers(global_position + Vector3(0.0, 0.4, 0.0), Vector3.UP,
		Color(0.55, 0.32, 0.18), 6)


# ---------------------------------------------------------------- 纠缠

## 打断：换弹首当其冲（§5）。拆解 / 救人等玩家侧动作实装时再往这里挂。
func _interrupt(p: Node) -> void:
	if p == null or not p.has_method("get_weapon"):
		return
	var w := p.call("get_weapon") as Node
	if w == null or not bool(w.call("is_reloading")):
		return
	if w.has_method("cancel_reload"):
		w.call("cancel_reload")
		# 打断没有伤害数字可飘，给一下"崩出火花"的反馈，玩家才知道手上这梭子没了
		CombatFX.impact(p.global_position + Vector3(0.0, 1.1, 0.0), Vector3.UP,
			Color(0.95, 0.55, 0.20))


## 抓住 = 移速 × 0.55，挂在角色属性表的修饰层上，松手按 source 整批撤掉。
func _set_slow(on: bool) -> void:
	if on == _slowed:
		return
	_slowed = on
	if not on:
		# 走存下来的 stats：松手可能发生在"玩家已经不在树里"的时刻
		if _slow_stats != null:
			_slow_stats.remove_modifiers_from(self)
			_slow_stats = null
		return
	var p := _player()
	if p == null or not p.has_method("get_attributes"):
		return
	var attrs := p.call("get_attributes") as Node
	if attrs == null:
		return
	var stats := attrs.get("stats") as CharacterStats
	if stats == null:
		return
	_slow_stats = stats
	var cut := RustDefs.num(GROUP, "grab_move_mult", 0.55) - 1.0
	stats.add_modifier(CharStatMod.new(CharacterStats.K_WALK_SPEED,
		CharStatMod.ModType.PERCENTAGE_ADD, cut, self))
	stats.add_modifier(CharStatMod.new(CharacterStats.K_RUN_SPEED,
		CharStatMod.ModType.PERCENTAGE_ADD, cut, self))


func _release() -> void:
	_set_slow(false)


func _player() -> Node3D:
	# 退出树的时候还会调一次 _set_slow()（松手），那时 get_tree() 已经空了
	if not is_inside_tree():
		return null
	return super._player()


func _die() -> void:
	_release()
	super._die()


func _exit_tree() -> void:
	# 松手要兜住：单位被打死 / 场景卸载时也不能把减速留在玩家身上
	_set_slow(false)


func state_name() -> String:
	return str(STATE_NAME.get(state, "游荡"))


## 断腿了吗（自检 / 面板用）
func is_crawling() -> bool:
	return _crawling


func debug_line() -> String:
	return "锈行者 %s%s poi=%.1f 刷新=%d 扑%d次 抓%d次" % [
		"爬行·" if _crawling else "", state_name(), poi_score(),
		int(_poi.get("hits", 0)), lunge_count, grab_count]
