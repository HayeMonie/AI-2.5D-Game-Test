extends Node3D
## 双进程联机 PvP 伤害回归：主机（蓝队）与客户端（橙队）各一名真实玩家，
## 把两人放到安全区外的空地上互射，断言两边的血量都在权威侧掉下来。
##
## 这条覆盖 `mp_smoke` 没碰的那段：玩家胶囊的碰撞层、客户端输入里的 `fire`
## 位能否让服务器替身真的开枪、以及选队后注册表能不能同步到客户端。
##
## 用法（headless）：
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_pvp.tscn -- --port=7941

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_pvp.tscn"
const WAIT_PEERS := 60.0
const WARMUP_SEC := 25.0
const SHOT_WAIT := 2.5
const CLIENT_TIMEOUT := 150.0
const SHOT_DIR := "res://docs/04_开发报告/联机PvP截图"

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _port := 7941
var _shot := false
var _host_p: Player = null
var _peer_p: Player = null

var _client_id := 0
var _client_ready := false
var _client_faction := ""

var _fire_requested := false
var _report_requested := false

var _host_fire_ack := false
var _client_hp := -1.0
var _client_max_hp := 0.0
var _peer_shots := 0
var _peer_hold_seen := 0
var _client_checks := 0
var _client_fails := 0
var _client_done := false

var _checks := 0
var _fails := 0


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s.begins_with("--port="):
			_port = int(s.split("=", false, 1)[1])
		elif s == "--mp-client":
			_is_client = true
		elif s == "--mp-shot":
			_shot = true
	if not _is_client:
		# 先钉角色再实例化主场景：主场景里的 NetService 在 _ready 里按会话角色起服。
		sess.call("force_role", NetDefs.Role.LISTEN, _port)
		sess.set("nickname", "HostBlue")
		_spawn_client()
	if _shot and not _is_client:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_run()


func _spawn_client() -> void:
	var args := ["--path", ProjectSettings.globalize_path("res://"), SELF_SCENE,
		"--", "--mp-client", "--client=127.0.0.1", "--port=%d" % _port,
		"--team=enemy", "--auto-team", "--name=PvPClient"]
	if _shot:
		# 截图模式：客户端只打一发，主机不会直接倒地，画面能同时看到
		# "双方满员站位 + 一方血量下降"。
		args.append("--mp-shot")
	# 截图跑时主机开窗口，客户端仍然无头：只要一台机器渲染，避免两个窗口抢焦点。
	if DisplayServer.get_name() == "headless" or _shot:
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[mp-pvp] 客户端子进程 pid=%d port=%d" % [pid, _port])


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _run() -> void:
	await _settle(0.5)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[mp-pvp] 联机服务没起来，测不了")
		get_tree().quit(1)
		return
	if _is_client:
		await _client_run()
	else:
		await _host_run()


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	var line := "[mp-pvp] %s %s %s" % [what, "PASS" if ok else "FAIL", extra]
	print(line)
	if _is_client:
		_srv_log.rpc_id(1, line)


func _disable_rust() -> void:
	var rf := _main.get_node_or_null("RustField")
	if rf != null:
		rf.process_mode = Node.PROCESS_MODE_DISABLED


# ---------------------------------------------------------------- 客户端

func _client_run() -> void:
	var sess := get_node("/root/NetSession")
	var end := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < end:
		if int(sess.get("local_id")) > 0 and _net.local_player() != null \
				and _net.avatar_count() >= 2:
			break
		await _settle(0.2)
	var p := _net.local_player()
	var ok := p != null and _net.avatar_count() >= 2
	_check("客户端：入会并拿到场上两名玩家", ok, "avatar=%d" % _net.avatar_count())
	if not ok:
		get_tree().quit(1)
		return
	var roster := sess.get("roster") as Dictionary
	var mine := roster.get(p.net_id, {}) as Dictionary
	_client_faction = str(mine.get("faction", ""))
	_check("客户端：注册表带着自己的阵营（HUD 不再显示无阵营）",
		_client_faction != "", _client_faction)
	_disable_rust()
	await _settle(WARMUP_SEC)
	_srv_ready.rpc_id(1, p.net_id, _client_faction)

	end = Time.get_ticks_msec() + int(CLIENT_TIMEOUT * 1000.0)
	while not _fire_requested and Time.get_ticks_msec() < end:
		await _settle(0.2)
	while not _report_requested and Time.get_ticks_msec() < end:
		await _settle(0.2)
	if _report_requested:
		# 服务器回执要跨一轮网络：等真实伤害数字与远端弹道都落地再断言。
		var wait_end := Time.get_ticks_msec() + 2500
		while (CombatFX.last_damage_number <= 0.0 or CombatFX.tracer_count <= 0) \
				and Time.get_ticks_msec() < wait_end:
			await _settle(0.05)
		_check("客户端：伤害飘字使用服务器结算值", CombatFX.last_damage_number > 0.0,
			"last=%.1f" % CombatFX.last_damage_number)
		_check("客户端：能看到主机开火的弹道", CombatFX.tracer_count > 0,
			"tracers=%d" % CombatFX.tracer_count)
		var h := p.get_attributes().health
		_srv_hp.rpc_id(1, h.current_health, h.max_health())
	_srv_done.rpc_id(1, _checks, _fails)
	await _settle(0.5)
	get_tree().quit(0 if _report_requested and _fails == 0 else 1)


## 主机把目标点发过来：把准星压在主机替身胸口，再按住 fire。
@rpc("authority", "call_remote", "reliable")
func _cli_aim_host(target: Vector3) -> void:
	if not _is_client or _net == null:
		return
	var p := _net.local_player()
	if p == null:
		return
	# main.gd 每帧会用真实光标覆盖瞄准点；headless 下光标恒在屏幕中心，
	# 不锁的话服务器收到的是"朝屏幕中心地面"而不是主机身上。
	ReplayLock.active = true
	p.set_aim_point(target)
	var w := p.get_weapon()
	if w != null:
		w.set_aim_point(target)
		w.set_aim_direction(target - p.global_position)
	if _shot and w != null:
		# 单发：避免按住触发的连发把主机直接打成倒地，截图里看不到血量数字。
		w.call("_fire")
		_fire_requested = true
		_srv_fired.rpc_id(1)
		return
	Input.action_press("fire")
	_fire_requested = true
	_srv_fired.rpc_id(1)


@rpc("authority", "call_remote", "reliable")
func _cli_release_fire() -> void:
	Input.action_release("fire")
	ReplayLock.active = false


@rpc("authority", "call_remote", "reliable")
func _cli_report_hp() -> void:
	_report_requested = true


# ---------------------------------------------------------------- 主机

func _host_run() -> void:
	var end := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < end and not _client_ready:
		await _settle(0.2)
	_check("主机：客户端报到", _client_ready, "peer=%d" % _client_id)
	if not _client_ready:
		_finish_host()
		return
	_host_p = _net.local_player()
	_peer_p = _net.avatar(_client_id)
	var ok := _host_p != null and _peer_p != null
	_check("主机：双方替身可用", ok,
		"host=%s peer=%s" % [str(_host_p != null), str(_peer_p != null)])
	if not ok:
		_finish_host()
		return
	_check("主机：客户端选到不同阵营", _net.team_of(1) != _net.team_of(_client_id),
		"%s vs %s" % [_net.team_of(1), _net.team_of(_client_id)])
	_check("主机：双方玩家都有五块部位盒（F-33）",
		_part_boxes(_host_p) == 5 and _part_boxes(_peer_p) == 5,
		"host=%d peer=%d" % [_part_boxes(_host_p), _part_boxes(_peer_p)])
	var pw := _peer_p.get_weapon()
	if pw != null:
		pw.fired.connect(func(_s: WeaponStats) -> void: _peer_shots += 1)
	_disable_rust()
	var arena := _pick_arena()
	_check("主机：找到安全区外的空旷对枪点", not arena.is_empty(), str(arena))
	if arena.is_empty():
		_finish_host()
		return
	var a: Vector3 = arena[0]
	var b: Vector3 = arena[1]
	_host_p.global_position = a
	_host_p.velocity = Vector3.ZERO
	_peer_p.global_position = b
	_peer_p.velocity = Vector3.ZERO
	await _settle(3.0)
	_check("主机：对枪点不在安全区里", RaidZone.safe_owner_at(_host_p.global_position) == ""
		and RaidZone.safe_owner_at(_peer_p.global_position) == "",
		"%s / %s" % [RaidZone.safe_owner_at(_host_p.global_position),
			RaidZone.safe_owner_at(_peer_p.global_position)])
	if _shot:
		await _settle(0.8)
		await _save("01_对枪前_双方阵营.png")

	# ① 客户端开枪：客户端输入 → 服务器替身开火 → 打主机本体。
	var host_hp0 := _host_p.get_attributes().health.current_health
	_cli_aim_host.rpc_id(_client_id, _host_p.global_position + Vector3(0.0, 0.9, 0.0))
	var ack_end := Time.get_ticks_msec() + 15000
	while not _host_fire_ack and Time.get_ticks_msec() < ack_end:
		await _settle(0.2)
	_check("主机：客户端已按下 fire", _host_fire_ack)
	# 截图跑只让客户端打 1~2 发：主机要活着，下一段才能拍主机视角。
	# 只让客户端打 1 发：主机的 40 血挨 2 发就会死，死了会立刻复活到出生点，
	# 下一段主机视角就变成 60 m 外的空枪。这里验的是"有伤害"，不是"能打死"。
	var burst := 0.08
	var shot_end := Time.get_ticks_msec() + int(burst * 1000.0)
	while Time.get_ticks_msec() < shot_end:
		var inp := _peer_p.get_net_input()
		if inp != null:
			_peer_hold_seen |= inp.held
		await _settle(0.1)
	_cli_release_fire.rpc_id(_client_id)
	var host_hp1 := _host_p.get_attributes().health.current_health
	if not _shot:
		# 截图模式走单发直射，不经过"按住开火"的输入位，这条断言不适用。
		_check("主机：服务器替身收到 fire 输入并开枪", (_peer_hold_seen & 1) != 0 and _peer_shots > 0,
			"held=%d shots=%d" % [_peer_hold_seen, _peer_shots])
	_check("主机：客户端联机射击造成伤害", host_hp1 < host_hp0,
		"%.1f -> %.1f" % [host_hp0, host_hp1])
	_check("主机：能看到客户端开火的弹道", CombatFX.tracer_count > 0,
		"tracers=%d" % CombatFX.tracer_count)
	if _shot:
		await _settle(1.0)
		await _save("02_客户端射击后_主机掉血.png")

	# ② 主机开枪：本地子弹打客户端替身，权威血量下降。
	var peer_hp0 := _peer_p.get_attributes().health.current_health
	if _shot:
		await _fire_at(_peer_p, 1)
		await _settle(0.5)
		await _save("03_主机命中_敌方掉血.png")
		await _fire_at(_peer_p, 3)
		await _settle(1.2)
		await _save("04_连续命中_敌方0血.png")
	else:
		await _fire_at(_peer_p)
		await _settle(SHOT_WAIT)
	var peer_hp1 := _peer_p.get_attributes().health.current_health
	_check("主机：敌方客户端替身被命中并掉血", peer_hp1 < peer_hp0,
		"%.1f -> %.1f" % [peer_hp0, peer_hp1])

	# ③ 客户端也收到自己掉血的权威比例（端到端闭环）。
	_cli_report_hp.rpc_id(_client_id)
	var hp_end := Time.get_ticks_msec() + 10000
	while (not _client_done or _client_hp < 0.0) and Time.get_ticks_msec() < hp_end:
		await _settle(0.2)
	_checks += _client_checks
	_fails += _client_fails
	_check("主机：客户端收到自己掉血的权威状态",
		_client_hp >= 0.0 and _client_max_hp > 0.0 and _client_hp < _client_max_hp,
		"client_hp=%.1f/%.1f peer_hp=%.1f" % [_client_hp, _client_max_hp, peer_hp1])
	_check("主机：客户端侧断言已回传", _client_done,
		"client=%d/%d" % [_client_checks - _client_fails, _client_checks])
	await _test_server_wall_damage()
	_finish_host()


## 选一块不在任何安全区、两人之间无遮挡、地面高差小的空地。
func _pick_arena() -> Array:
	var c := FactionDefs.safe_circle(FactionDefs.ALLY)
	if c.is_empty():
		return []
	var cx := float(c.get("x", 0.0))
	var cz := float(c.get("z", 0.0))
	for r in [130.0, 160.0, 190.0, 220.0]:
		for deg in range(0, 360, 30):
			var a := deg_to_rad(float(deg))
			var p0 := Vector3(cx + cos(a) * float(r), 0.0, cz + sin(a) * float(r))
			var p1 := p0 + Vector3(8.0, 0.0, 0.0)
			if RaidZone.safe_owner_at(p0) != "" or RaidZone.safe_owner_at(p1) != "":
				continue
			var y0 := float(_main.call("_ground_height", p0))
			var y1 := float(_main.call("_ground_height", p1))
			if absf(y0 - y1) > 0.3:
				continue
			p0.y = y0 + 0.05
			p1.y = y1 + 0.05
			if not bool(_main.call("_clear_line",
					p0 + Vector3(0.0, 1.0, 0.0), p1 + Vector3(0.0, 1.0, 0.0))):
				continue
			return [p0, p1]
	return []


func _fire_at(target: Player, shots := 3) -> void:
	var aim := target.global_position + Vector3(0.0, 0.9, 0.0)
	_host_p.set_aim_point(aim)
	var w := _host_p.get_weapon()
	if w == null:
		return
	w.set_aim_point(aim)
	w.set_aim_direction(aim - _host_p.global_position)
	if OS.has_environment("DUCKOV_PVP_DBG"):
		print("[pvp-dbg] host fire ammo=%d shots=%d target=%s aim=%s host=%s" % [
			w.get_ammo(), w.get_shot_count(), str(target.global_position), str(aim),
			str(_host_p.global_position)])
	for i in shots:
		w.call("_fire")
		await _settle(0.15)
	if OS.has_environment("DUCKOV_PVP_DBG"):
		print("[pvp-dbg] host fire done ammo=%d shots=%d" % [w.get_ammo(), w.get_shot_count()])


## 远端客户端射击走 `_srv_shot` 的同一段世界射线：这里直接调用它，
## 证明可破坏墙不是只在本地表现，而是服务器 authoritative 扣血。
func _test_server_wall_damage() -> void:
	var forward := _peer_p.global_position - _host_p.global_position
	forward.y = 0.0
	if forward.length_squared() < 0.01:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.0, 2.0, 0.5)
	shape.shape = box
	wall.add_child(shape)
	wall.set_meta(&"breach_hp", 70.0)
	wall.set_meta(&"breach_max_hp", 70.0)
	wall.set_meta(&"breach_surface", "wood")
	wall.set_meta(&"breach_id", "mp_test_wall")
	wall.add_to_group("breachable_wall")
	_main.add_child(wall)
	wall.global_position = _host_p.global_position + forward * 4.0 + Vector3.UP * 1.0
	wall.set_meta(&"breach_center", wall.global_position)
	# 物理服务器要到下一帧才注册新形状，立刻 raycast 会得到空结果。
	await _settle(0.3)
	var from := _host_p.global_position + Vector3.UP * 1.0
	var dir := (wall.global_position - from).normalized()
	_net.call("_apply_shot_world_damage", _host_p, from,
		PackedVector3Array([dir]), 40.0, "m4", 20.0)
	var hp := float(wall.get_meta(&"breach_hp", 70.0))
	_check("服务器射线对可破坏墙扣血", hp < 70.0, "hp=%.1f" % hp)
	wall.queue_free()


func _save(name: String) -> void:
	if not _shot:
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(SHOT_DIR + "/" + name)
	var err := img.save_png(path)
	print("[mp-pvp] shot %s err=%d" % [path, err])


@rpc("any_peer", "call_remote", "reliable")
func _srv_ready(id: int, faction: String) -> void:
	_client_id = id
	_client_faction = faction
	_client_ready = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_fired() -> void:
	_host_fire_ack = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_hp(hp: float, max_hp: float) -> void:
	_client_hp = hp
	_client_max_hp = max_hp


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(checks: int, fails: int) -> void:
	_client_checks = checks
	_client_fails = fails
	_client_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	print("[mp-pvp/client] %s" % line)


func _finish_host() -> void:
	print("[mp-pvp] result: %d/%d passed" % [_checks - _fails, _checks])
	if _client_id > 0:
		_cli_release_fire.rpc_id(_client_id)
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


## F-33：玩家胶囊退出命中层后，子弹靠这五块 layer 8 部位盒认人。
func _part_boxes(p: Player) -> int:
	if p == null or not is_instance_valid(p):
		return 0
	var root := p.get_node_or_null("HitBoxRoot") as Node3D
	if root == null:
		return 0
	var n := 0
	for c in root.get_children():
		if c is StaticBody3D and (c as StaticBody3D).collision_layer == 8:
			n += 1
	return n
