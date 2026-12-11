extends Node3D
## 双进程回归：专用服务器上的核心护送判胜（NET-19）。
##
## 服务器没有本机玩家，客户端选橙队并把核心带回橙队安全区。两端都跑
## 真实主场景，走 RaidService._check_delivery() → resolve() → 世界事件
## RAID_RESOLVED → 客户端结算面板这条路，不直接调 GM 判胜钩子。
##
## 用法（无头）：
##   godot --headless --path <repo> res://games/duckov/tools/net/core_delivery_net.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/core_delivery_net.tscn"
const PORT := 7961
const CLIENT_WAIT := 60.0
const RESOLVE_WAIT := 12.0
const DELIVER_FACTION := NetDefs.TEAM_ORANGE

var _main: Node = null
var _net: NetService = null
var _raid: RaidService = null
var _core: RustCore = null
var _is_client := false
var _checks := 0
var _fails := 0
var _client_ready := false
var _client_winner := ""
var _client_title := ""
var _client_resolved := false
var _client_reset_ok := false
var _client_done := false
var _client_checks := 0
var _client_fails := 0
var _deliver_at := Vector3.ZERO


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		if str(a) == "--core-delivery-client":
			_is_client = true
	if not _is_client:
		sess.call("force_role", NetDefs.Role.SERVER, PORT)
		sess.set("nickname", "DeliveryHost")
		_spawn_client()
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_run()


func _spawn_client() -> void:
	var args := ["--path", ProjectSettings.globalize_path("res://"), SELF_SCENE,
		"--", "--core-delivery-client", "--client=127.0.0.1", "--port=%d" % PORT,
		"--name=DeliveryClient", "--team=%s" % DELIVER_FACTION, "--auto-team"]
	if "--headless" in OS.get_cmdline_args() or DisplayServer.get_name() == "headless":
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[core-delivery-net] 客户端子进程 pid=%d" % pid)


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	var line := "[core-delivery-net] %s %s %s" % [what, "PASS" if ok else "FAIL", extra]
	print(line)
	if _is_client:
		_srv_log.rpc_id(1, line)


func _run() -> void:
	await _settle(0.5)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[core-delivery-net] 联机服务没起来")
		get_tree().quit(1)
		return
	_raid = RaidService.of(get_tree())
	_check("两端都挂了 RaidService（含专用服务器）", _raid != null,
		"role=%s" % NetDefs.Role.keys()[_net.role])
	if _raid == null:
		get_tree().quit(1)
		return
	_raid.auto_round_reset = true
	_raid.round_reset_delay = 1.0
	if _is_client:
		await _client_run()
	else:
		await _host_run()


# ---------------------------------------------------------------- 客户端

func _client_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	var p: Player = null
	while Time.get_ticks_msec() < end:
		p = _net.local_player()
		if p != null and is_instance_valid(p):
			break
		await _settle(0.2)
	_check("客户端：橙队替身进场", p != null
		and FactionDefs.faction_of(p) == DELIVER_FACTION,
		"" if p == null else FactionDefs.faction_of(p))
	if p == null:
		_finish_client()
		return
	var client_core := RustCore.first()
	_check("客户端：主城核心已生成", client_core != null
		and client_core.global_position.distance_to(
			Vector3(980.0, client_core.global_position.y, -400.0)) < 3.0,
		"" if client_core == null else str(client_core.global_position))
	_srv_ready.rpc_id(1)
	while Time.get_ticks_msec() < end and _deliver_at == Vector3.ZERO:
		await _settle(0.2)
	_check("客户端：收到服务器的核心交付位置", _deliver_at != Vector3.ZERO,
		str(_deliver_at))
	if _deliver_at == Vector3.ZERO:
		_finish_client()
		return
	# 输入上报 + 权威状态回传走正常联机链；不直接改服务器替身。
	p.global_position = _deliver_at
	p.velocity = Vector3.ZERO
	if p.has_method("set_spawn"):
		p.call("set_spawn", _deliver_at)
	_srv_placed.rpc_id(1)
	# 判胜本身仍由服务器上的 RaidService 自己扫描，客户端只等待广播。
	while Time.get_ticks_msec() < end + int(RESOLVE_WAIT * 1000.0) and not _raid.resolved:
		await _settle(0.2)
	_check("客户端：收到服务器判胜广播", _raid.resolved
		and _raid.winner == DELIVER_FACTION,
		"resolved=%s winner=%s" % [str(_raid.resolved), _raid.winner])
	_client_resolved = _raid.resolved
	_client_winner = _raid.winner
	var panel := RaidPanel.current
	if panel != null:
		var label := panel.get("_title") as Label
		_client_title = "" if label == null else label.text
	_check("客户端：橙队看到自己的胜利结算面板",
		panel != null and panel.visible and _client_title.contains(FactionDefs.display_name(DELIVER_FACTION))
		and not _client_title.contains("本局失败"), "标题='%s'" % _client_title)
	# 服务器在新一局里会把核心放回主城；客户端靠摘要同步恢复核心和面板。
	var reset_end := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < reset_end and not _client_reset_ok:
		var c := RustCore.first()
		_client_reset_ok = not _raid.resolved and c != null and not c.destroyed \
			and c.carrier == null and c.global_position.distance_to(
				Vector3(980.0, c.global_position.y, -400.0)) < 3.0
		await _settle(0.2)
	_check("客户端：新一局核心回到主城装置", _client_reset_ok,
		"core=%s resolved=%s" % [str(RustCore.first() != null), str(_raid.resolved)])
	_check("客户端：结算面板随新局收起", panel != null and not panel.visible,
		"visible=%s" % ("" if panel == null else str(panel.visible)))
	_srv_done.rpc_id(1, _checks, _fails, _client_resolved,
		_client_winner, _client_title, _client_reset_ok)
	_finish_client()


func _finish_client() -> void:
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 专用服务器

func _host_run() -> void:
	var end := Time.get_ticks_msec() + int(CLIENT_WAIT * 1000.0)
	while Time.get_ticks_msec() < end and (_net.avatar_count() < 1 or not _client_ready):
		await _settle(0.2)
	_check("服务器：橙队替身已建且已报到", _net.avatar_count() >= 1
		and _client_ready, "avatars=%d ready=%s" % [
			_net.avatar_count(), str(_client_ready)])
	if _net.avatar_count() < 1:
		_finish_host()
		return
	var p: Player = null
	for a in _net.avatar_list():
		if a is Player and FactionDefs.faction_of(a) == DELIVER_FACTION:
			p = a as Player
			break
	_check("服务器：远端替身带橙队阵营", p != null,
		"" if p == null else FactionDefs.faction_of(p))
	_core = RustCore.first()
	_check("服务器：主场景摆了能源核心", _core != null)
	if p == null or _core == null:
		_finish_host()
		return
	_raid.call("_scan_world")
	_check("服务器：判胜服务认到了同一颗核心", _raid.get("_core") == _core)
	var blue := FactionDefs.safe_circle(FactionDefs.ALLY)
	var orange := FactionDefs.safe_circle(DELIVER_FACTION)
	var wrong := Vector3(float(blue.get("x", 0.0)), p.global_position.y,
		float(blue.get("z", 0.0)))
	var home := Vector3(float(orange.get("x", 0.0)), p.global_position.y,
		float(orange.get("z", 0.0)))
	# 橙队出生点就在己方安全区里；先在两区之外的野外让核心自动上背，
	# 护送路线才是"野外 → 对方安全区（不算）→ 己方安全区（判胜）"。
	var field := Vector3(980.0, p.global_position.y, -400.0)
	p.global_position = field
	_core.gm_drop(field + Vector3(1.0, 0.0, 0.0))
	var pickup_end := Time.get_ticks_msec() + int(RESOLVE_WAIT * 1000.0)
	while Time.get_ticks_msec() < pickup_end and _core.carrier == null:
		await _settle(0.2)
	_check("服务器：橙队替身自动背上核心", _core.carrier == p,
		"carrier=%s" % str(_core.carrier))
	# 送错蓝队安全区：不该判胜，之后进橙队安全区仍要能正常裁决。
	p.global_position = wrong
	_core.call("_follow_carrier")
	await _settle(0.6)
	_check("服务器：送进对方安全区不判胜", not _raid.resolved,
		"resolved=%s pos=(%.0f,%.0f)" % [str(_raid.resolved), p.global_position.x,
			p.global_position.z])
	# 客户端已在橙队安全区，服务器把权威替身和核心一起送回同一位置，
	# 下一帧由 RaidService._check_delivery() 自动裁决。
	_deliver_at = home
	_cli_place.rpc(_deliver_at)
	await _settle(0.8)
	p.global_position = home
	_core.global_position = home
	while Time.get_ticks_msec() < end + int(RESOLVE_WAIT * 1000.0) and not _raid.resolved:
		await _settle(0.2)
	_check("服务器：核心进己方安全区自动判胜", _raid.resolved
		and _raid.winner == DELIVER_FACTION,
		"resolved=%s winner=%s core_owner=%s" % [str(_raid.resolved), _raid.winner,
			RaidZone.safe_owner_at(_core.global_position)])
	_check("服务器：一局只结算一次", not _raid.resolve(FactionDefs.ALLY)
		and _raid.winner == DELIVER_FACTION)
	while Time.get_ticks_msec() < end + int(RESOLVE_WAIT * 1000.0) and not _client_done:
		await _settle(0.2)
	_check("服务器：客户端收到同一胜者", _client_done and _client_resolved
		and _client_winner == DELIVER_FACTION,
		"client=%s done=%s" % [_client_winner, str(_client_done)])
	_check("服务器：客户端结算显示胜利", not _client_title.is_empty()
		and not _client_title.contains("本局失败"),
		"标题='%s'" % _client_title)
	var reset_end := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < reset_end and _raid.resolved:
		await _settle(0.2)
	_check("服务器：一局结束后自动开新局", not _raid.resolved)
	_check("服务器：核心已放回主城装置", _core != null and not _core.destroyed
		and _core.carrier == null and _core.global_position.distance_to(
			Vector3(980.0, _core.global_position.y, -400.0)) < 3.0,
		"destroyed=%s carrier=%s pos=%s" % [str(_core.destroyed),
			str(_core.carrier), str(_core.global_position)])
	_check("服务器：新一局风暴归零", WeatherService.of(get_tree()) != null
		and WeatherService.of(get_tree()).storm_stage() == 0)
	_check("服务器：客户端看到核心复位", _client_reset_ok,
		"client_reset=%s" % str(_client_reset_ok))
	_finish_host()


func _finish_host() -> void:
	_checks += _client_checks
	_fails += _client_fails
	print("[core-delivery-net] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- RPC

@rpc("any_peer", "call_remote", "reliable")
func _srv_ready() -> void:
	_client_ready = true
	print("[core-delivery-net] 客户端已进场")


@rpc("any_peer", "call_remote", "reliable")
func _srv_placed() -> void:
	print("[core-delivery-net] 客户端已走到交付点")


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(asserts: int, fails: int, resolved: bool,
		winner: String, title: String, reset_ok: bool) -> void:
	_client_done = true
	_client_checks = asserts
	_client_fails = fails
	_client_resolved = resolved
	_client_winner = winner
	_client_title = title
	_client_reset_ok = reset_ok


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	print(line)


@rpc("authority", "call_remote", "reliable")
func _cli_place(pos: Vector3) -> void:
	if not _is_client:
		return
	# 客户端副本把核心摆在橙区圆心旁：结算广播到达后要能看到它属于本队。
	var core := RustCore.first()
	if core != null:
		core.gm_drop(pos + Vector3(1.0, 0.0, 0.0))
	_deliver_at = pos
