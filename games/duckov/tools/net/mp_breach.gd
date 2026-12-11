extends Node3D
## 双进程回归：客户端从选队面板挑橙队 → 出生在橙队安全区 →
## 对着出生点旁边的关卡建筑墙体开火 → 服务器结算扣血 / 拆墙 → 状态回传客户端。
##
## 用法（无头）：
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_breach.tscn
## 用法（截图，客户端窗口化并自己存图）：
##   godot --path <repo> res://games/duckov/tools/net/mp_breach.tscn -- --shot

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_breach.tscn"
const SHOT_DIR := "res://docs/04_开发报告/建筑伤害截图"
const PORT := 7953
const CLIENT_WAIT := 150.0
const SHOTS := 26

const ENEMY_BASE := Vector3(1740.0, 0.0, -84.0)
const ALLY_BASE := Vector3(220.0, 0.0, -620.0)

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _shot := false
var _no_spawn := false

var _checks := 0
var _fails := 0

var _client_faction := ""
var _client_pos := Vector3.ZERO
var _client_wall := ""
var _client_hp0 := 0.0
var _client_hp1 := 0.0
var _client_ready := false
var _client_done := false
var _client_checks := 0
var _client_fails := 0
var _client_id := 0
var _extra_done := false
var _extra_hp0 := -1.0
var _extra_hp1 := -1.0
var _extra_name := ""
var _banner: Label = null


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s == "--mp-breach":
			_is_client = true
		elif s == "--shot":
			_shot = true
		elif s == "--host-only":
			_no_spawn = true
	if not _is_client:
		# 专用服务器（本机没有玩家）才能凑出 0:0，让新客户端真的走选队面板。
		sess.call("force_role", NetDefs.Role.SERVER, PORT)
		sess.set("nickname", "BreachHost")
		if not _no_spawn:
			_spawn_client()
		if _shot:
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_run()


func _spawn_client() -> void:
	var args := ["--path", ProjectSettings.globalize_path("res://"), SELF_SCENE,
		"--", "--mp-breach", "--client=127.0.0.1", "--port=%d" % PORT,
		"--name=BreachClient"]
	if _shot:
		args.append("--shot")
	if not _shot:
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[mp-breach] 客户端子进程 pid=%d" % pid)


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	var line := "[mp-breach] %s %s %s" % [what, "PASS" if ok else "FAIL", extra]
	print(line)
	if _is_client:
		_srv_log.rpc_id(1, line)


func _run() -> void:
	await _settle(0.5)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[mp-breach] 联机服务没起来")
		get_tree().quit(1)
		return
	if _is_client:
		await _client_run()
	else:
		await _host_run()


# ---------------------------------------------------------------- 客户端

func _client_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	# 服务器在握手后会发选队包；这里等面板出现，再用按钮回调同一条路径选橙队。
	var picked := false
	while Time.get_ticks_msec() < end and not picked:
		var ui := get_tree().root.get_node_or_null("TeamPick")
		if ui != null:
			await _settle(0.6)
			print("[mp-breach] 选队面板出现，点橙队")
			ui.call("_choose", "enemy")
			picked = true
			break
		await _settle(0.2)
	_check("客户端：等到了选队面板", picked)
	var p := _net.local_player()
	var wait_end := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < wait_end:
		p = _net.local_player()
		if p != null and _net.avatar_count() >= 1:
			break
		await _settle(0.2)
	_check("客户端：替身落地", p != null and _net.avatar_count() >= 1,
		"avatar=%d" % _net.avatar_count())
	if p == null:
		get_tree().quit(1)
		return
	_client_faction = str(get_node("/root/NetSession").call("faction_of", p.net_id))
	_client_pos = p.global_position
	_srv_ready.rpc_id(1, _client_faction, _client_pos)
	_check("客户端：自己被分到橙队", _client_faction == NetDefs.TEAM_ORANGE, _client_faction)
	_check("客户端：出生在橙队安全区", _client_pos.distance_to(ENEMY_BASE) < 45.0,
		"pos=%s" % str(_client_pos))
	await _settle(4.0)
	await _shoot_building(p)
	# 等主机打"旧名单外建筑件"，确认广播把权威血量同步过来。
	var wait_extra := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < wait_extra and not _extra_done:
		await _settle(0.3)
	if _extra_done and _extra_hp0 >= 0.0:
		_check("客户端：旧名单外建筑件同步到服务器血量", _extra_hp1 < _extra_hp0,
			"%s %.1f -> %.1f" % [_extra_name, _extra_hp0, _extra_hp1])
	_srv_done.rpc_id(1, _client_checks, _client_fails, _client_wall,
		_client_hp0, _client_hp1)
	await _settle(0.5)
	get_tree().quit(0 if _client_fails == 0 else 1)


func _pick_wall(p: Player) -> Node3D:
	var eye := p.global_position + Vector3(0.0, 1.4, 0.0)
	var space := p.get_world_3d().direct_space_state
	var cand: Array = []
	for n in get_tree().get_nodes_in_group("breachable_wall"):
		var b := n as Node3D
		if b == null or b.collision_layer == 0:
			continue
		var d := b.global_position.distance_to(p.global_position)
		if d < 3.0 or d > 30.0:
			continue
		# 站在构件顶上时枪口在碰撞体里，射线打不中——挑水平距离够远的。
		var flat := Vector2(b.global_position.x - p.global_position.x,
			b.global_position.z - p.global_position.z)
		if flat.length() < 3.0:
			continue
		cand.append([d, b])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for row in cand:
		var b := row[1] as Node3D
		var aim := b.global_position + Vector3(0.0, 1.2, 0.0)
		var q := PhysicsRayQueryParameters3D.create(eye, aim, Bullet.HIT_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = true
		q.exclude = [p.get_rid()]
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var col := hit["collider"] as Node
		if col == b or (col != null and b.is_ancestor_of(col)):
			return b
	return null


func _shoot_building(p: Player) -> void:
	var wall := _pick_wall(p)
	_check("客户端：找到出生点旁的可破坏建筑", wall != null)
	if wall == null:
		return
	_client_wall = str(wall.get_meta(&"breach_id", ""))
	_client_hp0 = float(wall.get_meta(&"breach_hp", 0.0))
	if _shot:
		_make_banner(wall)
		var cam := _main.get_node_or_null("Camera3D")
		if cam != null and cam.has_method("set_distance"):
			cam.call("set_distance", 20.0)
		await _settle(0.8)
		await _save("01_开火前_建筑满血.png")
	var aim := wall.global_position + Vector3(0.0, 1.2, 0.0)
	ReplayLock.active = true
	p.set_aim_point(aim)
	var w := p.get_weapon()
	if w == null:
		_check("客户端：手上有枪", false)
		return
	w.set("_mag", SHOTS + 5)
	w.set_aim_point(aim)
	w.set_aim_direction(aim - p.global_position)
	var shots0 := int(w.get_shot_count())
	for i in SHOTS:
		w.call("_fire")
		await _settle(0.12)
		if _banner != null:
			_banner.text = "目标建筑 %s  HP %.0f / %.0f" % [
				str(wall.get_meta(&"src_mesh", wall.name)),
				float(wall.get_meta(&"breach_hp", 0.0)), _client_hp0]
		if _shot and i == 7:
			await _save("02_命中_伤害数字.png")
	await _settle(1.6)
	_srv_log.rpc_id(1, "[debug] shots=%d ammo=%d wall=%s p=%s aim=%s" % [
		int(w.get_shot_count()) - shots0, int(w.get_ammo()), str(wall.global_position),
		str(p.global_position), str(aim)])
	_client_hp1 = float(wall.get_meta(&"breach_hp", 0.0))
	if _banner != null:
		_banner.text = "目标建筑  HP %.0f → %.0f   碰撞层 %d" % [
			_client_hp0, _client_hp1, wall.collision_layer]
	_check("客户端：收到建筑掉血的服务器状态", _client_hp1 < _client_hp0,
		"%.1f -> %.1f" % [_client_hp0, _client_hp1])
	_check("客户端：建筑被打掉", _client_hp1 <= 0.0 and wall.collision_layer == 0,
		"hp=%.1f layer=%d" % [_client_hp1, wall.collision_layer])
	if _shot:
		await _save("03_打完_建筑被拆除.png")


func _make_banner(wall: Node3D) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	_banner = Label.new()
	_banner.add_theme_font_size_override("font_size", 22)
	_banner.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	_banner.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_banner.add_theme_constant_override("outline_size", 6)
	_banner.position = Vector2(24, 96)
	_banner.text = "目标建筑 %s  HP %.0f" % [
		str(wall.get_meta(&"src_mesh", wall.name)), float(wall.get_meta(&"breach_hp", 0.0))]
	layer.add_child(_banner)


func _save(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(SHOT_DIR + "/" + tag)
	var err := img.save_png(path)
	print("[mp-breach] shot %s err=%d" % [path, err])


# ---------------------------------------------------------------- 主机

func _host_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	while Time.get_ticks_msec() < end and not _client_done:
		await _settle(0.3)
	_check("主机：客户端选队完成", _client_faction == NetDefs.TEAM_ORANGE, _client_faction)
	_check("主机：客户端出生在橙队安全区", _client_pos.distance_to(ENEMY_BASE) < 45.0
		and _client_pos.distance_to(ALLY_BASE) > 400.0, "pos=%s" % str(_client_pos))
	var body := _find_body(_client_wall)
	_check("主机：找到客户端打的那面墙", body != null, _client_wall)
	if body != null:
		var hp := float(body.get_meta(&"breach_hp", -1.0))
		_check("主机：服务器侧墙体血量归零", hp <= 0.0, "hp=%.1f" % hp)
		_check("主机：墙体碰撞已关闭", body.collision_layer == 0,
			"layer=%d" % body.collision_layer)
	_checks += _client_checks
	_fails += _client_fails
	await _test_extra_family()
	print("[mp-breach] result: %d/%d passed" % [_checks - _fails, _checks])
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _find_body(id: String) -> StaticBody3D:
	if id == "":
		return null
	var pending: Array[Node] = [_main]
	while not pending.is_empty():
		var n := pending.pop_back() as Node
		if n is StaticBody3D and str(n.get_meta(&"breach_id", "")) == id:
			return n as StaticBody3D
		for c in n.get_children():
			pending.append(c)
	return null


## 旧名单（wall/woodboard/roadblock/container/fence）之外的建筑件——
## 也就是 v10 兜底新覆盖的罐体 / 管道 / 棚板之类——也要吃服务器伤害。
## 直接在主机上从构件旁边 6 m 处打一发世界射线，绕过 _srv_shot 校验。
func _test_extra_family() -> void:
	var old_kw := ["wall", "woodboard", "roadblock", "container", "fence"]
	var shooter := _net.avatar(_client_id)
	if shooter == null:
		_check("主机：旧名单外建筑件（缺客户端替身）", false)
		return
	var cand: Array = []
	var pending: Array[Node] = [_main]
	while not pending.is_empty():
		var n := pending.pop_back() as Node
		if n is StaticBody3D and n.has_meta(&"src_mesh") \
				and n.is_in_group("breachable_wall") \
				and (n as StaticBody3D).collision_layer != 0:
			var nm := str(n.get_meta(&"src_mesh", "")).to_lower()
			var old := false
			for kw in old_kw:
				if nm.contains(kw):
					old = true
					break
			if not old:
				cand.append([nm, n as StaticBody3D])
		for c in n.get_children():
			pending.append(c)
	_check("主机：找到旧名单外的可破坏建筑件", not cand.is_empty(),
		"count=%d" % cand.size())
	if cand.is_empty():
		return
	var row := cand[0] as Array
	var body := row[1] as StaticBody3D
	_extra_name = str(row[0])
	var aim := body.global_position + Vector3(0.0, 1.2, 0.0)
	var origin := Vector3.ZERO
	var found := false
	for offset: Vector3 in [Vector3(6, 0, 0), Vector3(-6, 0, 0),
			Vector3(0, 0, 6), Vector3(0, 0, -6)]:
		var from := aim + offset
		var space := shooter.get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(from, aim, Bullet.HIT_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = true
		q.exclude = [shooter.get_rid()]
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var col := hit["collider"] as Node
		if col == body or (col != null and body.is_ancestor_of(col)):
			origin = from
			found = true
			break
	_check("主机：旧名单外建筑件射线可达", found, _extra_name)
	if not found:
		return
	_extra_hp0 = float(body.get_meta(&"breach_hp", 0.0))
	var dir := (aim - origin).normalized()
	_net.call("_apply_shot_world_damage", shooter, origin,
		PackedVector3Array([dir]), 40.0, "m4", 30.0)
	_extra_hp1 = float(body.get_meta(&"breach_hp", 0.0))
	_check("主机：旧名单外建筑件被服务器结算", _extra_hp1 < _extra_hp0,
		"%s %.1f -> %.1f" % [_extra_name, _extra_hp0, _extra_hp1])
	_extra_done = true
	_cli_extra.rpc_id(_client_id, _extra_name, _extra_hp0, _extra_hp1)


@rpc("authority", "call_remote", "reliable")
func _cli_extra(body_name: String, hp0: float, hp1: float) -> void:
	if not _is_client:
		return
	_extra_done = true
	_extra_name = body_name
	_extra_hp0 = hp0
	_extra_hp1 = hp1


@rpc("any_peer", "call_remote", "reliable")
func _srv_ready(faction: String, pos: Vector3) -> void:
	_client_id = multiplayer.get_remote_sender_id()
	_client_faction = faction
	_client_pos = pos
	_client_ready = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(checks: int, fails: int, wall: String, hp0: float, hp1: float) -> void:
	_client_checks = checks
	_client_fails = fails
	_client_wall = wall
	_client_hp0 = hp0
	_client_hp1 = hp1
	_client_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	print("[mp-breach/client] %s" % line)
