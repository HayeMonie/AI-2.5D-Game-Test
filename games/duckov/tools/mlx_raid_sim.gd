extends Node3D
## MLX 单角色试玩：真跑一局，量每段耗时。
##
## 不是传送跳段（那是 s9_raid_smoke 的活）：这里开着真实主场景，用真实 WASD
## 输入把角色一步步走到目标点，真实读条搜刮、真实卸货、真实捡核心、真实护送，
## 只在两处动用 GM：① 锁血（无敌 + 无限耐力 + 关饥渴）② 核心掉落（一个人的
## 攻坚推不动主城，用 gm_drop 顶掉这段）。
##
## 计时口径：累计 Engine.time_scale 缩放后的游戏内秒数，不是墙钟。
## 用法：godot --headless --path D:\GodotProject\warducks res://games/duckov/tools/mlx_raid_sim.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"

## 时间倍率：物理照 60 Hz 跑，每帧推进 N 倍游戏时间，墙钟省下来
const TIME_SCALE := 6.0
## 保险丝：墙钟超过这个秒数就把手上的数据打出来退出
const WALL_LIMIT := 540.0
const SEARCH_TIMEOUT := 20.0
const ARRIVE := 6.0

## 出生点（ally 安全区圆心）
const SPAWN := Vector2(220.0, -620.0)
## 野外：家门口到资源区之间的缓冲带
const WILD_A := Vector2(400.0, -700.0)
## 主战场圆心（核心在这附近）
const CITY := Vector2(980.0, -400.0)

enum Step { GATHER_A, LOOT, HOME, UNLOAD, ASSAULT, CORE, ESCORT, DONE }

var _p: Player = null
var _raid: RaidService = null
var _core: RustCore = null
var _attrs: Node = null

var _step := Step.GATHER_A
var _target := Vector2.ZERO
var _leg_t := 0.0
var _game_t := 0.0
var _wall0 := 0
var _dist := 0.0
var _last_pos := Vector3.ZERO
var _stuck := 0.0
var _prev_far := 1e9
var _sidestep := 0.0
var _side_dir := 1.0
var _search_wait := 0.0
var _searching := false
var _loot_n := 0
var _loot_goal := 2
var _interact_cd := 0.0
var _press_frames := 0
var _money_before := 0
var _resolved := false
var _result := ""

## WASD -> 世界方向的补偿角：相机 yaw 会跟着角色走，固定基会失效，
## 所以每帧拿真实速度方向和期望方向比一次，闭环纠偏。
var _yaw_est := 0.0
var _vel_dir := Vector2.ZERO
var _trace := 0.0

var _legs: Array[Dictionary] = []


func _ready() -> void:
	Engine.time_scale = TIME_SCALE
	_wall0 = Time.get_ticks_msec()
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _wait(3.0)
	if not _gather():
		print("[mlx-raid] 主场景没起来，跑不了")
		get_tree().quit(1)
		return
	_last_pos = _p.global_position
	_gm_on()
	_step_start("① 出生 · 安全区", Step.GATHER_A)
	_target = WILD_A


func _wait(sec: float) -> void:
	var n := int(sec * 60.0 / TIME_SCALE)
	for i in n:
		await get_tree().physics_frame


func _gather() -> bool:
	_p = get_tree().get_first_node_in_group("player") as Player
	_raid = RaidService.of(get_tree())
	_core = RustCore.first()
	if _p != null and _p.has_method("get_attributes"):
		_attrs = _p.call("get_attributes") as Node
	if _raid != null and not _raid.is_connected("raid_resolved", _on_resolved):
		_raid.raid_resolved.connect(_on_resolved)
	print("[mlx-raid] 玩家=%s 核心=%s 循环服务=%s 属性=%s"
		% [str(_p != null), str(_core != null), str(_raid != null), str(_attrs != null)])
	return _p != null and _raid != null and _core != null


## GM 辅助：锁血 / 无限耐力 / 关饥渴 / 无视负重。
func _gm_on() -> void:
	if _attrs == null:
		return
	var h: Node = _attrs.get("health")
	if h != null:
		h.set("invincible", true)
	_attrs.set("survival_enabled", false)
	_attrs.set("weight_effects_enabled", false)
	if _attrs.has_method("revive"):
		_attrs.call("revive")
	print("[mlx-raid] GM：无敌 开 / 饥渴 关 / 负重 关 / 耐力每帧回满")


func _on_resolved(winner: String, stats: Dictionary) -> void:
	if _resolved:
		return
	_resolved = true
	_result = "胜者=%s 统计=%s" % [winner, str(stats)]
	print("[mlx-raid] 一局结束：%s" % _result)


# ---------------------------------------------------------------- 主循环

func _physics_process(delta: float) -> void:
	if _p == null:
		return
	var pos := _p.global_position
	_dist += Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z).length()
	_last_pos = pos
	_game_t += delta
	_leg_t += delta
	if _interact_cd > 0.0:
		_interact_cd -= delta
	if _press_frames > 0:
		_press_frames -= 1
		if _press_frames == 0:
			Input.action_release("interact")
	# GM：耐力每帧回满 + 无敌续住
	if _attrs != null:
		var st: Node = _attrs.get("stamina")
		if st != null and st.has_method("refill"):
			st.call("refill")
		var h: Node = _attrs.get("health")
		if h != null:
			h.set("invincible", true)
	if _resolved or _step == Step.DONE:
		_release_all()
		return
	if (Time.get_ticks_msec() - _wall0) * 0.001 > WALL_LIMIT:
		print("[mlx-raid] 墙钟超 %.0f s，提前收工" % WALL_LIMIT)
		_finish()
		return

	match _step:
		Step.GATHER_A, Step.HOME, Step.ASSAULT, Step.ESCORT, Step.CORE:
			_walk(delta)
		Step.LOOT:
			_loot(delta)
		Step.UNLOAD:
			_unload(delta)


# ---------------------------------------------------------------- 闭环纠偏

## 每帧按真实速度方向修一次偏航估计
func _feedback(want: Vector2) -> void:
	var v := Vector2(_p.velocity.x, _p.velocity.z)
	if v.length() > 0.8:
		_vel_dir = _vel_dir.lerp(v.normalized(), 0.25).normalized()
		var err := clampf(_vel_dir.angle_to(want), -0.6, 0.6)
		_yaw_est -= err * 0.18


func _trace_tick(delta: float) -> void:
	_trace += delta
	if _trace < 10.0:
		return
	_trace = 0.0
	var here := Vector2(_p.global_position.x, _p.global_position.z)
	print("[mlx-raid] 走｜位置 %s → 目标 %s 还差 %.0f m｜速度 %.1f m/s｜yaw %.2f"
		% [_fmt(here), _fmt(_target), (_target - here).length(),
			Vector2(_p.velocity.x, _p.velocity.z).length(), _yaw_est])


func _norm(v: Vector2) -> Vector2:
	return Vector2.ZERO if v.length() < 0.001 else v.normalized()


func _fmt(v: Vector2) -> String:
	return "(%.0f, %.0f)" % [v.x, v.y]


# ---------------------------------------------------------------- 走路

func _walk(delta: float) -> void:
	var here := Vector2(_p.global_position.x, _p.global_position.z)
	var far := (_target - here).length()
	if far < ARRIVE:
		_release_all()
		_arrive()
		return
	_approach(_target - here, far, delta)
	if _leg_t > 300.0:
		print("[mlx-raid] 单段走不动，GM 落到目标点")
		GmPanel.teleport_to(_p, _target)
		_release_all()
		_arrive()


## 朝一个世界方向按键走过去
func _approach(d: Vector2, far: float, delta: float) -> void:
	_stuck_check(delta, far)
	var want := d.normalized()
	if _sidestep > 0.0:
		_sidestep -= delta
		want = Vector2(-want.y, want.x) * _side_dir
	_steer(want)
	Input.action_press("sprint")
	_feedback(d.normalized())
	_trace_tick(delta)


func _stuck_check(delta: float, far: float) -> void:
	if _sidestep > 0.0:
		return
	if far > _prev_far - 0.02:
		_stuck += delta
	else:
		_stuck = 0.0
	_prev_far = far
	if _stuck > 1.5:
		_stuck = 0.0
		_sidestep = 1.2
		_side_dir = -_side_dir


## 世界方向 -> WASD：用标定出来的两个基做分解，再按阈值压键
func _steer(want: Vector2) -> void:
	var inp := want.rotated(-_yaw_est)
	# inp.y = 前后（move_forward 为正），inp.x = 左右（move_right 为正）
	_key_axis("move_right", "move_left", inp.x)
	_key_axis("move_forward", "move_back", inp.y)


func _key_axis(pos_action: String, neg_action: String, v: float) -> void:
	if v > 0.30:
		Input.action_release(neg_action)
		Input.action_press(pos_action)
	elif v < -0.30:
		Input.action_release(pos_action)
		Input.action_press(neg_action)
	else:
		Input.action_release(pos_action)
		Input.action_release(neg_action)


func _release_all() -> void:
	for a in ["move_forward", "move_back", "move_left", "move_right", "sprint", "interact"]:
		Input.action_release(a)


# ---------------------------------------------------------------- 段间推进

func _arrive() -> void:
	match _step:
		Step.GATHER_A:
			print("[mlx-raid] 到野外 %s｜直线 %.0f m｜阶段=%s"
				% [_fmt(WILD_A), (WILD_A - SPAWN).length(), _raid.phase_label()])
			_step_start("② 搜刮", Step.LOOT)
			_search_wait = 0.0
		Step.HOME:
			_money_before = _money()
			print("[mlx-raid] 回到安全区｜阶段=%s" % _raid.phase_label())
			_step_start("③ 卸货", Step.UNLOAD)
			_search_wait = 0.0
		Step.ASSAULT:
			print("[mlx-raid] 摸到主战场｜核心 destroyed=%s"
				% str(_core.destroyed))
			if not _core.destroyed:
				# GM 顶掉攻坚：一个人推不动主城
				_core.gm_drop(_core.global_position)
				print("[mlx-raid] GM：主城已破，核心掉在 %s"
					% _fmt(Vector2(_core.global_position.x, _core.global_position.z)))
			_step_start("⑤ 核心争夺", Step.CORE)
			_target = Vector2(_core.global_position.x, _core.global_position.z)
		Step.CORE:
			if _core.carrier == _p:
				print("[mlx-raid] 核心到手｜阶段=%s" % _raid.phase_label())
				_step_start("⑥ 护送回安全区", Step.ESCORT)
				_target = SPAWN
			else:
				_leg_t = 0.0
		Step.ESCORT:
			_finish()


func _loot(delta: float) -> void:
	_search_wait += delta
	if _searching:
		if not _is_searching():
			Input.action_release("interact")
			_searching = false
			_interact_cd = 0.5
			_loot_n += 1
			print("[mlx-raid] 搜完第 %d 个箱子（这段 %.1f s）" % [_loot_n, _search_wait])
			if _loot_n >= _loot_goal:
				_step_start("③ 回安全区卸货", Step.HOME)
				_target = SPAWN
				_release_all()
			else:
				_search_wait = 0.0
		elif _search_wait > 30.0:
			print("[mlx-raid] 读条卡住，往下走")
			_searching = false
			_release_all()
			_step_start("③ 回安全区卸货", Step.HOME)
			_target = SPAWN
		return
	if _interact_cd > 0.0:
		return
	var c := _nearest_container(80.0)
	if c == null:
		print("[mlx-raid] 周围没有可搜的箱子，跳过搜刮")
		_step_start("③ 回安全区卸货", Step.HOME)
		_target = SPAWN
		return
	var cp := Vector2(c.global_position.x, c.global_position.z)
	var here := Vector2(_p.global_position.x, _p.global_position.z)
	var far := (cp - here).length()
	if far > 2.5:
		_approach(cp - here, far, delta)
		if _search_wait > 40.0:
			print("[mlx-raid] 箱子走不到，GM 挪过去")
			GmPanel.teleport_to(_p, cp)
		return
	_release_all()
	Input.action_press("interact")
	_searching = true


func _unload(delta: float) -> void:
	_search_wait += delta
	var site := _nearest_site(150.0)
	if site == null:
		print("[mlx-raid] 安全区里没有后勤交互点，跳过卸货")
		_step_start("④ 主城攻坚", Step.ASSAULT)
		_target = CITY
		return
	var sp := Vector2(site.global_position.x, site.global_position.z)
	var here := Vector2(_p.global_position.x, _p.global_position.z)
	var far := (sp - here).length()
	if far > 2.5:
		_approach(sp - here, far, delta)
		if _search_wait > 40.0:
			print("[mlx-raid] 后勤点走不到，GM 挪过去")
			GmPanel.teleport_to(_p, sp)
		return
	_release_all()
	if _interact_cd <= 0.0:
		Input.action_press("interact")
		_press_frames = 10
		_interact_cd = 0.8
	if _money() > _money_before or _search_wait > 10.0:
		print("[mlx-raid] 卸货完成｜金币 %d → %d" % [_money_before, _money()])
		_step_start("④ 主城攻坚", Step.ASSAULT)
		_target = CITY


func _finish() -> void:
	_release_all()
	_step = Step.DONE
	print("=== [mlx-raid] 一局跑完 ===")
	for l in _legs:
		print("[mlx-raid] %-16s %6.0f s" % [str(l["name"]), float(l["t"])])
	print("[mlx-raid] 合计：局内 %.0f 秒 = %.1f 分钟｜走了 %.0f m｜平均 %.2f m/s"
		% [_game_t, _game_t / 60.0, _dist, _dist / maxf(_game_t, 0.001)])
	print("[mlx-raid] 搜刮 %d 次｜结算：%s" % [_loot_n, _result])
	print("[mlx-raid] %s" % _raid.dump())
	get_tree().quit(0)


# ---------------------------------------------------------------- 小工具

func _step_start(name: String, step: Step) -> void:
	if _legs.size() > 0:
		_legs[_legs.size() - 1]["t"] = _leg_t
	_step = step
	_leg_t = 0.0
	_prev_far = 1e9
	_stuck = 0.0
	_search_wait = 0.0
	_legs.append({"name": name, "t": 0.0})
	print("[mlx-raid] --- %s ---" % name)


func _nearest_container(radius: float) -> Node:
	var best: Node = null
	var bd := radius
	for n in get_tree().get_nodes_in_group("loot_containers"):
		var d := _p.global_position.distance_to((n as Node3D).global_position)
		if d < bd:
			bd = d
			best = n
	return best


func _nearest_site(radius: float) -> Node:
	var best: Node = null
	var bd := radius
	for n in get_tree().get_nodes_in_group("logi_site"):
		var d := _p.global_position.distance_to((n as Node3D).global_position)
		if d < bd:
			bd = d
			best = n
	return best


func _is_searching() -> bool:
	return bool(_p.get("_search_lock"))


func _money() -> int:
	var inv := _p.get_inventory()
	return int(inv.get("money")) if inv != null else 0
