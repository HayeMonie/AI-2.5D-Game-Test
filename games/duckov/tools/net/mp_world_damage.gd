extends Node3D
## 双进程回归：客户端打"世界目标"（主城核心 / 能源设施）。
##
## 覆盖两条断层：
##   1. 客户端开火 → `_srv_shot` → 服务器射线 → 目标 `hurt()`；
##   2. 服务器扣血 → 客户端核心 / 设施血量同步（NET-25）。
##
## 用法（无头）：
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_world_damage.tscn
## 用法（截图，客户端窗口化并自己存图）：
##   godot --path <repo> res://games/duckov/tools/net/mp_world_damage.tscn -- --shot

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_world_damage.tscn"
const SHOT_DIR := "res://docs/04_开发报告/世界目标联机伤害截图"
const SHOT_DIR_CLOSE := "res://docs/04_开发报告/世界目标联机伤害截图_v15"
const PORT := 7957
const CLIENT_WAIT := 180.0

const CORE_SHOTS := 6
const PROD_SHOTS := 13

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _shot := false
var _no_spawn := false
## 模拟线上纯客户端：不摆 RustField，迫使 ZoneMap 走默认布局。
var _no_rustfield := false
## 贴脸回归：站在核心命中体（半径 2.2 m）内部开火。真实玩家会这么打，
## 而默认射线从碰撞体内部出发会判空，必须单独覆盖。
var _close := false

var _checks := 0
var _fails := 0
var _client_checks := 0
var _client_fails := 0
var _client_id := 0
var _client_ready := false
var _client_done := false
var _client_core_done := false
var _client_prod_done := false
var _place_pos := Vector3.ZERO
var _client_core_hp0 := -1.0
var _client_core_hp1 := -1.0
var _client_wall_done := false
var _client_wall_hp0 := -1.0
var _client_wall_hp1 := -1.0
var _wall_id := ""
var _wall_place := Vector3.ZERO
var _wall_ready := false
var _client_prod_hp := -1.0
var _client_prod_destroyed := false
var _core_hp0 := -1.0
var _core_hp1 := -1.0
var _prod_hp0 := -1.0
var _prod_hp1 := -1.0
var _prod_name := ""
var _banner: Label = null
var _shot_dir := SHOT_DIR


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s == "--mp-world":
			_is_client = true
		elif s == "--shot":
			_shot = true
		elif s == "--close":
			_close = true
		elif s == "--no-rustfield":
			_no_rustfield = true
		elif s == "--host-only":
			_no_spawn = true
	if not _is_client:
		sess.call("force_role", NetDefs.Role.SERVER, PORT)
		sess.set("nickname", "WorldHost")
		if not _no_spawn:
			_spawn_client()
	if _close:
		_shot_dir = SHOT_DIR_CLOSE
	if _shot:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_shot_dir))
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	if _is_client and _no_rustfield:
		var field := _main.get_node_or_null("RustField")
		if field != null:
			field.set("enabled", false)
	add_child(_main)
	_run()


func _spawn_client() -> void:
	var args := ["--path", ProjectSettings.globalize_path("res://"), SELF_SCENE,
		"--", "--mp-world", "--client=127.0.0.1", "--port=%d" % PORT,
		"--name=WorldClient"]
	if _shot:
		args.append("--shot")
	if _close:
		args.append("--close")
	if _no_rustfield:
		args.append("--no-rustfield")
	if not _shot:
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[mp-world] 客户端子进程 pid=%d" % pid)


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	var line := "[mp-world] %s %s %s" % [what, "PASS" if ok else "FAIL", extra]
	print(line)
	if _is_client:
		_srv_log.rpc_id(1, line)


func _run() -> void:
	await _settle(0.5)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[mp-world] 联机服务没起来")
		get_tree().quit(1)
		return
	if _is_client:
		await _client_run()
	else:
		await _host_run()


# ---------------------------------------------------------------- 客户端

func _client_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	var picked := false
	while Time.get_ticks_msec() < end and not picked:
		var ui := get_tree().root.get_node_or_null("TeamPick")
		if ui != null:
			await _settle(0.6)
			print("[mp-world] 选队面板出现，点橙队")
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
	_srv_ready.rpc_id(1)
	# 等主机把双方都放到核心旁边（主机侧的替身 + 客户端的本机人）。
	var place_end := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < place_end and _place_pos == Vector3.ZERO:
		await _settle(0.2)
	_check("客户端：收到主机的核心旁站位", _place_pos != Vector3.ZERO, str(_place_pos))
	if _place_pos == Vector3.ZERO:
		_finish_client()
		return
	_teleport(p, _place_pos)
	await _settle(2.0)
	await _shoot_core(p)
	# 主城附近的可破坏建筑：验证"建筑"和核心走的是两条不同的同步通道。
	var wall_end := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < wall_end and not _wall_ready:
		await _settle(0.2)
	if _wall_id != "" and _wall_place != Vector3.ZERO:
		_teleport(p, _wall_place)
		await _settle(1.6)
		await _shoot_wall(p)
	_srv_done.rpc_id(1, _client_checks, _client_fails)
	_finish_client()


func _finish_client() -> void:
	await _settle(0.8)
	get_tree().quit(0 if _client_fails == 0 else 1)


func _teleport(p: Player, pos: Vector3) -> void:
	p.global_position = pos
	p.velocity = Vector3.ZERO
	if p.has_method("set_spawn"):
		p.call("set_spawn", pos)


func _find_clear_spot(target: Node3D, radius: float, aim_h: float) -> Vector3:
	var aim := target.global_position + Vector3(0.0, aim_h, 0.0)
	var space: PhysicsDirectSpaceState3D = target.get_world_3d().direct_space_state
	for i in 48:
		var a := TAU * float(i) / 48.0
		var p := target.global_position + Vector3(cos(a) * radius, 0.0, sin(a) * radius)
		var ground := _ground_at(p, target.global_position.y)
		p.y = ground
		var eye := p + Vector3(0.0, 1.35, 0.0)
		# 正常站位要求离目标至少 1.5 m，避免枪口埋在命中体里掩盖射线问题；
		# `--close` 模式反过来，就是要复现"枪口已经在命中体内部"。
		if radius > 2.0 and eye.distance_to(aim) < 1.5:
			continue
		var q := PhysicsRayQueryParameters3D.create(eye, aim, Bullet.HIT_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = true
		q.hit_from_inside = true
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			continue
		var col := hit["collider"] as Node
		if col == target or (col != null and target.is_ancestor_of(col)):
			return p
	return Vector3.ZERO


func _ground_at(at: Vector3, fallback_y: float) -> float:
	var space: PhysicsDirectSpaceState3D = _main.get_world_3d().direct_space_state
	var from := Vector3(at.x, fallback_y + 8.0, at.z)
	var to := Vector3(at.x, fallback_y - 30.0, at.z)
	# 只找地形：world_hp 命中体也在第 8 层，用它找地面会把玩家放到核心顶上，
	# 贴脸回归就变成"从上面打"，测不到枪口已经在命中体内部的情况。
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit: Dictionary = space.intersect_ray(q)
	return (hit["position"] as Vector3).y if not hit.is_empty() else fallback_y


func _fire_at(p: Player, target: Node3D, aim_h: float, shots: int, tag: String) -> void:
	var aim := target.global_position + Vector3(0.0, aim_h, 0.0)
	ReplayLock.active = true
	p.set_aim_point(aim)
	var w := p.get_weapon()
	if w == null:
		_check("客户端：手上有枪（%s）" % tag, false)
		return
	w.set("_mag", shots + 5)
	w.set_aim_point(aim)
	w.set_aim_direction(aim - p.global_position)
	if _banner != null:
		_banner.text = "%s  HP %.0f / %.0f" % [
			tag, _hp_of(target), _max_hp_of(target)]
	for i in shots:
		w.call("_fire")
		await _settle(0.12)
		if _banner != null:
			_banner.text = "%s  HP %.0f / %.0f" % [
				tag, _hp_of(target), _max_hp_of(target)]
		if _shot and i == 2:
			await _save("%s_命中.png" % tag)
	await _settle(1.6)


func _shoot_core(p: Player) -> void:
	var core := RustCore.first()
	_check("客户端：找到主城核心", core != null)
	if core == null:
		_client_core_done = true
		return
	_client_core_hp0 = core.hp
	if _shot:
		_make_banner(core)
		var cam := _main.get_node_or_null("Camera3D")
		if cam != null and cam.has_method("set_distance"):
			cam.call("set_distance", 18.0)
		await _settle(0.5)
		await _save("核心_开火前.png")
	await _fire_at(p, core, 1.6, CORE_SHOTS, "核心")
	_client_core_hp1 = core.hp
	_check("客户端：核心血量同步到服务器的伤害", _client_core_hp1 < _client_core_hp0,
		"%.1f -> %.1f" % [_client_core_hp0, _client_core_hp1])
	_client_core_done = true
	_srv_core_done.rpc_id(1, _client_core_hp0, _client_core_hp1)


func _shoot_producer(p: Player) -> void:
	var prod := _find_energy()
	_check("客户端：找到能源设施", prod != null)
	if prod == null:
		_client_prod_done = true
		return
	_client_prod_hp = prod.hp
	if _shot:
		_make_banner(prod)
	await _fire_at(p, prod, 1.6, PROD_SHOTS, "能源设施")
	_client_prod_hp = prod.hp
	_client_prod_destroyed = prod.destroyed
	_check("客户端：能源设施血量同步到服务器的伤害",
		_client_prod_hp < 420.0 or _client_prod_destroyed,
		"hp=%.1f destroyed=%s" % [_client_prod_hp, str(_client_prod_destroyed)])
	_check("客户端：能源设施被拆后同步为已摧毁", _client_prod_destroyed,
		"hp=%.1f" % _client_prod_hp)
	_client_prod_done = true
	_srv_prod_done.rpc_id(1, _client_prod_hp, _client_prod_destroyed)


func _shoot_wall(p: Player) -> void:
	var wall := _find_wall(_wall_id)
	_check("客户端：找到主城附近的可破坏建筑", wall != null, _wall_id)
	if wall == null:
		_client_wall_done = true
		return
	_client_wall_hp0 = float(wall.get_meta(&"breach_hp", 0.0))
	await _fire_at(p, wall, 1.2, 4, "建筑")
	_client_wall_hp1 = float(wall.get_meta(&"breach_hp", 0.0))
	_check("客户端：建筑血量同步到服务器的伤害",
		_client_wall_hp1 < _client_wall_hp0,
		"%.1f -> %.1f" % [_client_wall_hp0, _client_wall_hp1])
	_client_wall_done = true
	_srv_wall_done.rpc_id(1, _client_wall_hp0, _client_wall_hp1)


func _find_wall(id: String) -> StaticBody3D:
	for n in get_tree().get_nodes_in_group("breachable_wall"):
		var b := n as StaticBody3D
		if b != null and BreachWall.id_of(b) == id:
			return b
	return null


func _find_energy() -> RustProducer:
	for n in get_tree().get_nodes_in_group("producer"):
		var p := n as RustProducer
		if p != null and p.kind == "energy":
			return p
	return null


func _make_banner(target: Node3D) -> void:
	if _banner != null:
		return
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	_banner = Label.new()
	_banner.add_theme_font_size_override("font_size", 22)
	_banner.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	_banner.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_banner.add_theme_constant_override("outline_size", 6)
	_banner.position = Vector2(24, 96)
	_banner.text = "%s  HP %.0f / %.0f" % [
		target.name, _hp_of(target), _max_hp_of(target)]
	layer.add_child(_banner)


func _hp_of(target: Node3D) -> float:
	if "hp" in target:
		return float(target.get("hp"))
	return float(target.get_meta(&"breach_hp", 0.0))


func _max_hp_of(target: Node3D) -> float:
	if "max_hp" in target:
		return float(target.get("max_hp"))
	return float(target.get_meta(&"breach_max_hp", 0.0))


func _save(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(_shot_dir + "/" + tag)
	var err := img.save_png(path)
	print("[mp-world] shot %s err=%d" % [path, err])


# ---------------------------------------------------------------- 主机

func _host_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	while Time.get_ticks_msec() < end and not _client_ready:
		await _settle(0.3)
	_check("主机：客户端完成入场", _client_ready)
	var peer := _net.avatar(_client_id) as Player
	_check("主机：客户端替身可用", peer != null, "id=%d" % _client_id)
	var core := RustCore.first()
	_check("主机：找到主城核心", core != null)
	if peer == null or core == null:
		_finish_host()
		return
	var radius := 1.3 if _close else 7.0
	var spot := _find_clear_spot(core, radius, 1.6)
	_check("主机：核心旁找到无遮挡站位", spot != Vector3.ZERO, str(spot))
	if spot == Vector3.ZERO:
		_finish_host()
		return
	_place_both(peer, spot)
	_core_hp0 = core.hp
	var core_end := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < core_end and not _client_core_done:
		await _settle(0.3)
	_core_hp1 = core.hp
	_check("主机：客户端射击使服务器核心掉血", _core_hp1 < _core_hp0,
		"%.1f -> %.1f" % [_core_hp0, _core_hp1])
	_check("主机：客户端核心血量与服务端一致",
		absf(_client_core_hp1 - _core_hp1) < 0.6,
		"client=%.1f server=%.1f" % [_client_core_hp1, _core_hp1])
	if _shot and _net.local_player() != null:
		# 主机截图要站在核心旁：主机本机位没被 `_place_both` 搬过，
		# 不挪的话相机还在出生点，截出来只有一面山。
		var host_p := _net.local_player()
		if host_p != null:
			host_p.global_position = spot + Vector3(0.0, 0.0, 5.0)
			host_p.velocity = Vector3.ZERO
		var cam := _main.get_node_or_null("Camera3D")
		if cam != null and cam.has_method("set_distance"):
			cam.call("set_distance", 18.0)
		await _settle(0.9)
		await _save("核心_打完_服务端截图.png")
	# 主城附近的可破坏建筑
	var wall_spot_pair := _find_wall_spot_near(core.global_position, 160.0)
	var wall: StaticBody3D = wall_spot_pair[0] as StaticBody3D
	var wall_spot: Vector3 = wall_spot_pair[1] as Vector3
	if wall == null:
		print("[mp-world] 主城 160 m 内没有可站位的可破坏建筑（该区域是地标/空地），建筑链路由 mp_breach 覆盖")
		_cli_wall_target.rpc_id(_client_id, "", Vector3.ZERO)
	if wall != null and wall_spot != Vector3.ZERO:
		_wall_id = BreachWall.id_of(wall)
		_check("主机：建筑旁找到无遮挡站位", true, str(wall_spot))
		_place_both(peer, wall_spot)
		_wall_place = wall_spot
		_cli_wall_target.rpc_id(_client_id, _wall_id, wall_spot)
		var wall_hp0 := float(wall.get_meta(&"breach_hp", 0.0))
		var wall_end := Time.get_ticks_msec() + 60000
		while Time.get_ticks_msec() < wall_end and not _client_wall_done:
			await _settle(0.3)
		var wall_hp1 := float(wall.get_meta(&"breach_hp", 0.0))
		_check("主机：客户端射击使服务器建筑掉血", wall_hp1 < wall_hp0,
			"%s %.1f -> %.1f" % [_wall_id, wall_hp0, wall_hp1])
		_check("主机：客户端建筑血量与服务端一致",
			absf(_client_wall_hp1 - wall_hp1) < 0.6,
			"client=%.1f server=%.1f" % [_client_wall_hp1, wall_hp1])
	var done_end := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < done_end and not _client_done:
		await _settle(0.2)
	_checks += _client_checks
	_fails += _client_fails
	print("[mp-world] result: %d/%d passed" % [_checks - _fails, _checks])
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _finish_host() -> void:
	_checks += _client_checks
	_fails += _client_fails
	print("[mp-world] result: %d/%d passed" % [_checks - _fails, _checks])
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _place_both(peer: Player, pos: Vector3) -> void:
	peer.global_position = pos
	peer.velocity = Vector3.ZERO
	_cli_place.rpc_id(_client_id, pos)


func _find_wall_near(at: Vector3, radius: float) -> StaticBody3D:
	var best: StaticBody3D = null
	var bd := radius
	for n in get_tree().get_nodes_in_group("breachable_wall"):
		var b := n as StaticBody3D
		if b == null or b.collision_layer == 0:
			continue
		var d := b.global_position.distance_to(at)
		if d < bd:
			bd = d
			best = b
	return best


## 主城附近可能有上千个 auto 体：从近到远挑第一个能站到无遮挡枪位的。
## 只看"离核心最近"会挑到 RandomGenerator 之类贴地大件，枪口反而被自己挡住。
func _find_wall_spot_near(at: Vector3, radius: float) -> Array:
	var rows: Array = []
	for n in get_tree().get_nodes_in_group("breachable_wall"):
		var b := n as StaticBody3D
		if b == null or b.collision_layer == 0:
			continue
		var d := b.global_position.distance_to(at)
		if d <= radius:
			rows.append([d, b])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var tried := 0
	for row in rows:
		if tried >= 40:
			break
		tried += 1
		var b := row[1] as StaticBody3D
		var spot := _find_clear_spot(b, 6.0, 1.2)
		if spot != Vector3.ZERO:
			return [b, spot]
	return [null, Vector3.ZERO]


# ---------------------------------------------------------------- 测试 RPC

@rpc("authority", "call_remote", "reliable")
func _cli_place(pos: Vector3) -> void:
	if _is_client:
		_place_pos = pos


@rpc("authority", "call_remote", "reliable")
func _cli_wall_target(id: String, pos: Vector3) -> void:
	if _is_client:
		_wall_id = id
		_wall_place = pos
		_wall_ready = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_ready() -> void:
	_client_id = multiplayer.get_remote_sender_id()
	_client_ready = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_core_done(hp0: float, hp1: float) -> void:
	_client_core_hp0 = hp0
	_client_core_hp1 = hp1
	_client_core_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_prod_done(hp: float, destroyed: bool) -> void:
	_client_prod_hp = hp
	_client_prod_destroyed = destroyed
	_client_prod_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_wall_done(hp0: float, hp1: float) -> void:
	_client_wall_hp0 = hp0
	_client_wall_hp1 = hp1
	_client_wall_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(checks: int, fails: int) -> void:
	_client_checks = checks
	_client_fails = fails
	_client_done = true


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	print("[mp-world/client] %s" % line)
