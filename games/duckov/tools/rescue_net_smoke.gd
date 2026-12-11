extends Node3D
## 医疗救助三进程联机自检：1 个专用服务器 + 受害者 / 施救者两个纯客户端。
##
## 服务器只认网络输入：客户端按 E / X，服务器替身启动读条并结算；客户端观察
## 倒地快照、救助进度、复活血量和 REVIVE 事件。场景只搭地面和两名玩家，不加载
## 主图，避免联机断言被关卡加载时间淹没。

const WAIT_AVATAR := 30.0
const WAIT_DOWNED := 8.0
const WAIT_RESCUE := 10.0
const WAIT_EVENT := 6.0

var _net: NetService = null
var _asserts := 0
var _fails := 0
var _events := 0
var _is_helper := false
var _is_victim := false
var _tag := "?"


func _ready() -> void:
	_is_helper = _has_arg("--rescue-helper")
	_is_victim = _has_arg("--rescue-victim")
	_tag = "helper" if _is_helper else ("victim" if _is_victim else "server")
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_floor()
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.event_received.connect(_on_event)
	_net.boot(self, Vector3(0.0, 1.0, 0.0), null)
	await get_tree().process_frame
	if _net.role == NetDefs.Role.SERVER:
		await _run_server()
	elif _net.role == NetDefs.Role.CLIENT:
		await _run_client()
	else:
		_check("联机角色正确", false, NetDefs.Role.keys()[_net.role])
	print("[rescue-net] %s 断言=%d 失败=%d" % [_tag, _asserts, _fails])
	_mark_done()
	get_tree().quit(0 if _fails == 0 else 1)


func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20.0, 0.5, 20.0)
	shape.shape = box
	shape.position.y = -0.25
	body.add_child(shape)
	add_child(body)


func _run_server() -> void:
	var pair := await _wait_pair()
	if pair.is_empty():
		return
	var victim := pair[0] as Player
	var helper := pair[1] as Player
	# 专用服务器会把第二个人自动分到另一队；救助只发生在己方，测试在这里把
	# 两个人都钉到同一阵营，专门验证服务端 `_same_team` 与救助事务。
	FactionDefs.assign(victim, NetDefs.TEAM_BLUE)
	FactionDefs.assign(helper, NetDefs.TEAM_BLUE)
	_net._teams[victim.net_id] = NetDefs.TEAM_BLUE
	_net._teams[helper.net_id] = NetDefs.TEAM_BLUE
	await _sec(0.5)

	await _server_round(victim, helper, PlayerMedicalState.RescueMode.HANDS, 0.30, false)
	await _sec(1.5)
	await _server_round(victim, helper, PlayerMedicalState.RescueMode.AED, 0.50, true)
	_check("服务器只广播两次 REVIVE 事件", _events == 2, "events=%d" % _events)
	await _wait_peer_marks()


func _server_round(victim: Player, helper: Player, mode: PlayerMedicalState.RescueMode,
		ratio: float, aed: bool) -> void:
	if victim == null or helper == null or not is_instance_valid(victim) \
			or not is_instance_valid(helper):
		_check("服务器两替身仍有效", false)
		return
	_place_pair(victim, helper)
	victim.get_attributes().health.set_downed(false)
	victim.get_attributes().revive()
	victim.get_medical_state().reset_after_respawn()
	if aed:
		helper.get_inventory().pickup(ItemRegistry.item_by_id("med_aed"), 1)
	await get_tree().physics_frame
	victim.get_attributes().hit(9999.0)
	_check("服务器进入倒地态", victim.is_downed(),
		"left=%.1f" % victim.get_medical_state().remaining())

	var started := await _wait_until(
		_rescue_started.bind(victim, helper.net_id, mode, 0.1), WAIT_RESCUE)
	_check("服务器的救助由客户端输入启动", started,
		_medical_detail(victim))
	var done := await _wait_until(_revived.bind(victim, ratio), WAIT_RESCUE)
	_check("服务器完成%s救助" % ("除颤" if aed else "空手"), done,
		"hp=%.2f" % (_health_ratio(victim)))
	if aed:
		_check("服务器只扣一台除颤仪",
			helper != null and is_instance_valid(helper) and not helper.has_aed())


func _run_client() -> void:
	var mine := await _wait_local()
	if mine == null:
		return
	var other := await _wait_other(mine)
	if other == null:
		return
	if _is_helper:
		await _helper_flow(mine, other)
	else:
		await _victim_flow(mine)
	var got_events := await _wait_until(_events_at_least.bind(2), WAIT_EVENT)
	_check("客户端收到两次 REVIVE 事件", got_events, "events=%d" % _events)


func _helper_flow(mine: Player, victim: Player) -> void:
	var downed := await _wait_until(_downed.bind(victim), WAIT_DOWNED)
	_check("施救者客户端看到倒地快照", downed)
	if not downed:
		return
	_check("远端队友倒地不锁施救者面板", not PlayerMedicalLock.is_locked())
	await _tap("interact")
	var progressing := await _wait_until(
		_rescue_started.bind(victim, mine.net_id,
			PlayerMedicalState.RescueMode.HANDS, 0.1), WAIT_RESCUE)
	_check("客户端 E 输入由服务器受理并回传进度", progressing,
		_medical_detail(victim))
	var hands_done := await _wait_until(_revived.bind(victim, 0.30), WAIT_RESCUE)
	_check("客户端看到空手复苏后的 30% 生命", hands_done,
		"hp=%.2f" % _health_ratio(victim))

	downed = await _wait_until(_downed.bind(victim), WAIT_DOWNED)
	_check("施救者客户端看到第二次倒地", downed)
	if not downed:
		return
	await _tap("rescue_aed")
	var aed_progress := await _wait_until(
		_rescue_started.bind(victim, mine.net_id,
			PlayerMedicalState.RescueMode.AED, 0.1), WAIT_RESCUE)
	_check("客户端 X 输入由服务器受理并回传除颤进度", aed_progress,
		_medical_detail(victim))
	var aed_done := await _wait_until(_revived.bind(victim, 0.50), WAIT_RESCUE)
	_check("客户端看到除颤复苏后的 50% 生命", aed_done,
		"hp=%.2f" % _health_ratio(victim))


func _victim_flow(mine: Player) -> void:
	var downed := await _wait_until(_downed.bind(mine), WAIT_DOWNED)
	_check("受害者客户端同步进入倒地态", downed,
		"hp=%.2f" % _health_ratio(mine))
	if not downed:
		return
	_check("受害者客户端倒地时锁住站立面板", PlayerMedicalLock.is_locked())
	_check("倒地期间仍可被 AI 锁定（不是死亡）", not mine.is_dead())
	var revived := await _wait_until(_revived.bind(mine, 0.30), WAIT_RESCUE)
	_check("受害者客户端看到空手复苏", revived, "hp=%.2f" % _health_ratio(mine))
	_check("拉起后客户端立即恢复可受伤状态",
		not mine.get_attributes().health.invincible)
	downed = await _wait_until(_downed.bind(mine), WAIT_DOWNED)
	_check("受害者客户端看到第二次倒地", downed)
	if not downed:
		return
	revived = await _wait_until(_revived.bind(mine, 0.50), WAIT_RESCUE)
	_check("受害者客户端看到除颤复苏", revived, "hp=%.2f" % _health_ratio(mine))


func _place_pair(victim: Player, helper: Player) -> void:
	victim.global_position = Vector3(0.0, 1.0, 0.0)
	helper.global_position = Vector3(1.2, 1.0, 0.0)
	victim.velocity = Vector3.ZERO
	helper.velocity = Vector3.ZERO


func _wait_pair() -> Array:
	var end := Time.get_ticks_msec() + int(WAIT_AVATAR * 1000.0)
	while Time.get_ticks_msec() < end:
		var victim := _find_named("victim")
		var helper := _find_named("helper")
		if victim != null and helper != null:
			_check("服务器拿到两个客户端替身", true,
				"victim=%d helper=%d" % [victim.net_id, helper.net_id])
			return [victim, helper]
		await get_tree().process_frame
	_check("服务器拿到两个客户端替身", false,
		"avatars=%d" % _net.avatar_count())
	return []


func _find_named(who: String) -> Player:
	for node in _net.avatar_list():
		var p := node as Player
		if p != null and NetSession.player_name(p.net_id).to_lower() == who:
			return p
	return null


func _wait_local() -> Player:
	var end := Time.get_ticks_msec() + int(WAIT_AVATAR * 1000.0)
	while Time.get_ticks_msec() < end:
		var p := _net.local_player()
		if p != null:
			_check("客户端拿到本机替身", true, "id=%d" % p.net_id)
			return p
		await get_tree().process_frame
	_check("客户端拿到本机替身", false)
	return null


func _wait_other(mine: Player) -> Player:
	var end := Time.get_ticks_msec() + int(WAIT_AVATAR * 1000.0)
	while Time.get_ticks_msec() < end:
		for node in _net.avatar_list():
			var p := node as Player
			if p != null and p != mine:
				return p
		await get_tree().process_frame
	_check("客户端看到另一名玩家", false)
	return null


func _tap(action: String) -> void:
	var press := InputEventKey.new()
	press.keycode = KEY_E if action == "interact" else KEY_X
	press.physical_keycode = press.keycode
	press.pressed = true
	var release := InputEventKey.new()
	release.keycode = press.keycode
	release.physical_keycode = press.physical_keycode
	release.pressed = false
	Input.parse_input_event(press)
	# 至少留一个物理帧，让 NetService 把这帧 held 发给权威 PROXY。
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.parse_input_event(release)
	await get_tree().physics_frame


func _on_event(kind: int, _args: Array) -> void:
	if kind == NetDefs.WorldEvent.REVIVE:
		_events += 1


func _downed(p: Variant) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	var pl := p as Player
	return pl != null and pl.is_downed()


func _revived(p: Variant, ratio: float) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	var pl := p as Player
	return pl != null and not pl.is_downed() \
		and absf(_health_ratio(pl) - ratio) < 0.02


func _rescue_started(p: Variant, rescuer_id: int,
		mode: PlayerMedicalState.RescueMode, minimum: float) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	var pl := p as Player
	if pl == null:
		return false
	var med := pl.get_medical_state()
	return med != null and med.rescuer_id() == rescuer_id \
		and med.rescue_mode == mode and med.rescue_progress > minimum


func _health_ratio(p: Variant) -> float:
	if p == null or not is_instance_valid(p):
		return 0.0
	var pl := p as Player
	return 0.0 if pl == null else pl.health_ratio()


func _medical_detail(p: Variant) -> String:
	if p == null or not is_instance_valid(p):
		return "player=freed"
	var pl := p as Player
	if pl == null:
		return "player=invalid"
	var med := pl.get_medical_state()
	if med == null:
		return "medical=null"
	return "rescuer=%d p=%.2f mode=%d" % [
		med.rescuer_id(), float(med.rescue_progress), int(med.rescue_mode)]


func _events_at_least(n: int) -> bool:
	return _events >= n


func _wait_until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[rescue-net] %-44s %s %s" % [title, "PASS" if ok else "FAIL", detail])


func _has_arg(flag: String) -> bool:
	for src in [OS.get_cmdline_args(), OS.get_cmdline_user_args()]:
		for a in src:
			if a as String == flag:
				return true
	return false


func _mark_done() -> void:
	var dir := OS.get_environment("NET_RESCUE_DIR")
	if dir == "":
		return
	var f := FileAccess.open("%s/%s.done" % [dir, _tag], FileAccess.WRITE)
	if f != null:
		f.close()


func _wait_peer_marks() -> void:
	var dir := OS.get_environment("NET_RESCUE_DIR")
	if dir == "":
		await _sec(1.0)
		return
	var end := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists("%s/victim.done" % dir) \
				and FileAccess.file_exists("%s/helper.done" % dir):
			return
		await _sec(0.1)
