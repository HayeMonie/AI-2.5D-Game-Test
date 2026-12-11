extends Node3D
## BUG.38 ｜ 联机角色身上出现三把武器：1 个服务器 + 用户 + 晚加入旁观者。
##
## 断言口径：装备栈最多 3 个武器槽（这是正常配装），但每个角色只有 1 个
## Weapon 节点、1 份当前生效构建；1/2/3 切枪后服务器与双端读数一致，
## 迟到者 / 复活 / 掉线重连都不出现历史累计或默认三件套残留。

const WAIT_PEER := 90.0
const WAIT_STEP := 30.0
const EXPECTED := ["wpn_m4", "wpn_toz66", "wpn_butcher_knife"]

var _net: NetService = null
var _tag := "server"
var _is_user := false
var _is_late := false
var _asserts := 0
var _fails := 0
var _reports: Dictionary = {}
var _snapshot_done := false
var _tuned: Dictionary = {}


func _ready() -> void:
	var guard := Timer.new()
	guard.wait_time = 200.0
	guard.one_shot = true
	guard.timeout.connect(func() -> void:
		print("[bug38] watchdog timeout tag=%s" % _tag)
		_write_marker("%s.timeout" % _tag)
		get_tree().quit(1))
	add_child(guard)
	guard.start()
	_is_user = _has_arg("--bug38-user")
	_is_late = _has_arg("--bug38-late")
	_tag = "user" if _is_user else ("late" if _is_late else "server")
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_floor()
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.boot(self, Vector3(0.0, 1.0, 0.0), null)
	await get_tree().process_frame
	if _net.role == NetDefs.Role.SERVER:
		await _run_server()
	elif _net.role == NetDefs.Role.CLIENT:
		await _run_client()
	else:
		_check("联机角色正确", false, NetDefs.Role.keys()[_net.role])
	_check("有牙：三把武器同时可见 / 三个 Weapon 节点必须判 FAIL",
		not _accept_shape(3, 3, 3, 3))
	print("[bug38] %s 断言=%d 失败=%d" % [_tag, _asserts, _fails])
	_write_marker("%s.done" % _tag)
	await _sec(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _run_server() -> void:
	var user := await _wait_named("user", WAIT_PEER)
	_check("服务器拿到用户替身", user != null, "user=%s" % _pid(user))
	if user == null:
		return
	_check("开局权威装备栈 = 主 / 副 / 近战三槽", _weapon_ids(user) == EXPECTED,
		str(_weapon_ids(user)))
	_check("开局只有一个生效构建", _shape_ok(user, 3), _shape_text(user))
	_check("开局生效槽是主武器", _slot_of(user) == ItemDefs.EquipSlot.PRIMARY,
		"active=%d" % _slot_of(user))
	_write_marker("server_ready")
	var seq := await _wait_report("user_seq_done", 120.0)
	_check("用户完成 1/2/3 切枪往返并回传", not seq.is_empty(), str(seq))
	if not seq.is_empty():
		_check("用户最终回到主武器且仍在 3 槽配装内",
			int(seq.get("active", -1)) == ItemDefs.EquipSlot.PRIMARY
			and int(seq.get("builds", -1)) == 3
			and int(seq.get("visible_guns", -1)) <= 1
			and int(seq.get("weapon_nodes", -1)) == 1, str(seq))
	# 复活：装备不叠加，生效槽保持。
	user.keep_equipment_on_death = true
	var old_id := user.net_id
	user.debug_suicide()
	var downed := await _wait_true(func() -> bool: return user.is_downed(), 8.0)
	if downed:
		# 缩短倒地倒计时，只验证最终死亡 → 权威复活这一段的装备栈重建。
		user.get_medical_state().downed_remaining = 0.0
	await _wait_true(func() -> bool: return user.is_dead(), 3.0)
	var back := await _wait_true(func() -> bool:
		return is_instance_valid(user) and not user.is_dead() and user.health_ratio() > 0.9,
		20.0)
	_check("死亡后正常走完权威复活", back, "id=%d hp=%.2f" % [old_id, user.health_ratio()])
	_check("复活后仍只有一个生效构建、三槽不叠加", _shape_ok(user, 3)
		and _slot_of(user) == ItemDefs.EquipSlot.PRIMARY, _shape_text(user))
	var late_rep := await _wait_report("late_done", 120.0)
	_check("晚加入客户端读到权威装备与生效槽", not late_rep.is_empty(),
		str(late_rep))
	# 掉线快照重放：真实传输重连由 mp_smoke 覆盖；这里直接走 NetService 的
	# _stash_left → 新替身 → _restore_avatar_snapshot → _cli_restore 同一链路。
	_net.call("_stash_left", old_id)
	var left := _net.get("_left") as Dictionary
	var snap := left.get(old_id, {}) as Dictionary
	_check("掉线快照含装备行与生效枪号",
		not snap.is_empty() and (snap.get("worn", []) as Array).size() >= 6
		and int(snap.get("active", -1)) == ItemDefs.EquipSlot.PRIMARY, str(snap))
	var team := str((_net.get("_teams") as Dictionary).get(old_id, NetDefs.TEAM_BLUE))
	var new_id := old_id + 77777
	var clone := _net.call("_spawn_avatar", new_id, team, user.global_position) as Player
	_net.call("_restore_avatar_snapshot", new_id, snap)
	_check("重连快照恢复三槽装备且无默认三件套叠加",
		clone != null and _weapon_ids(clone) == EXPECTED,
		"new=%s ids=%s" % [_pid(clone), str(_weapon_ids(clone))])
	_check("重连后生效槽仍为主武器、仅一个 Weapon 节点",
		clone != null and _shape_ok(clone, 3)
		and _slot_of(clone) == ItemDefs.EquipSlot.PRIMARY, _shape_text(clone))
	_net.rpc_id(user.net_id, "_cli_restore", snap)
	_cli_bug38_snapshot_done.rpc_id(user.net_id)
	# 克隆替身只做快照断言，不是真 peer；当帧移出 _avatars，避免背包广播把它当客户端。
	_net.call("_despawn_avatar", new_id)
	var user_done := await _wait_report("user_reconnect_done", 30.0)
	_check("重连用户侧断言回传", not user_done.is_empty(), str(user_done))
	_check("客户端快照重放后仍是三槽 / 单 Weapon 节点",
		not user_done.is_empty() and int(user_done.get("builds", -1)) == 3
		and int(user_done.get("weapon_nodes", -1)) == 1
		and int(user_done.get("visible_guns", -1)) <= 1
		and int(user_done.get("active", -1)) == ItemDefs.EquipSlot.PRIMARY, str(user_done))


func _run_client() -> void:
	var mine := await _wait_local(WAIT_PEER)
	var ready := await _wait_self_ready(mine, WAIT_STEP)
	_check("客户端拿到本机替身", mine != null, "mine=%s" % _pid(mine))
	_check("本机权威装备镜像到三槽", ready and _weapon_ids(mine) == EXPECTED,
		str(_weapon_ids(mine)))
	_check("本机开局只有一个生效构建", _shape_ok(mine, 3), _shape_text(mine))
	if _is_late:
		await _late_flow(mine)
	else:
		await _user_flow(mine)


## 三进程测试里每个 Player 都带完整动画树；这里只保留用户本机的物理帧
## （真实按键切枪需要），其余替身停掉渲染/物理更新，避免把 ENet 心跳挤超时。
func _process(_delta: float) -> void:
	if _net == null:
		return
	for node in _net.avatar_list():
		var p := node as Player
		if p == null or not is_instance_valid(p):
			continue
		var key := p.get_instance_id()
		if _tuned.has(key):
			continue
		_tuned[key] = true
		var tree := p.get_node_or_null("AnimationTree") as AnimationTree
		if tree != null:
			tree.active = false
		var keep_physics := _net.role == NetDefs.Role.CLIENT and _is_user \
			and p.net_role == NetDefs.Avatar.LOCAL
		p.set_process(false)
		if not keep_physics:
			p.set_physics_process(false)


func _user_flow(mine: Player) -> void:
	# 首帧输入有时会和 Player 入树的物理帧抢拍；先等一拍再用真实按键。
	await _sec(0.8)
	await _press_key("weapon_1")
	await _press_key("weapon_2")
	var first_ok := await _wait_slot(mine, ItemDefs.EquipSlot.SECONDARY, 8.0)
	_check("晚加入前用户已切到副武器", first_ok, "active=%d" % _slot_of(mine))
	_srv_report.rpc_id(1, "user_phase1", _shape_report(mine))
	_write_marker("user_phase1")
	var late_ok := await _wait_true(func() -> bool: return _marker_exists("late.done"), 150.0)
	_check("晚加入完成旁观检查后用户继续切枪", late_ok)
	var sequence := await _run_key_sequence(mine)
	_check("按 1/2/3 的键盘序列只切换生效构建",
		sequence.get("visible_guns", 9) <= 1
		and int(sequence.get("weapon_nodes", 9)) == 1
		and int(sequence.get("max_builds", 99)) == 3,
		str(sequence))
	_srv_report.rpc_id(1, "user_seq_done", sequence)
	_write_marker("user_seq_done")
	var snap_done := await _wait_true(func() -> bool: return _snapshot_done, 180.0)
	_check("用户端收到掉落 / 重连快照重放", snap_done)
	_check("用户端快照重放后恢复三槽装备",
		_snapshot_done and _weapon_ids(mine) == EXPECTED, str(_weapon_ids(mine)))
	_check("用户端快照重放后只有一个 Weapon 节点且生效主武器",
		_snapshot_done and _shape_ok(mine, 3)
		and _slot_of(mine) == ItemDefs.EquipSlot.PRIMARY, _shape_text(mine))
	_srv_report.rpc_id(1, "user_reconnect_done", _shape_report(mine))


func _late_flow(mine: Player) -> void:
	var user := _find_named("user")
	var ready := await _wait_weapon_ready(user, WAIT_STEP, 3)
	_check("晚加入客户端读到用户权威三槽装备", ready
		and _weapon_ids(user) == EXPECTED, str([] if user == null else _weapon_ids(user)))
	_check("晚加入客户端看到用户仅一个 Weapon 节点",
		user != null and _shape_ok(user, 3)
		and _slot_of(user) == ItemDefs.EquipSlot.SECONDARY, _shape_text(user))
	_check("晚加入客户端自己的生效槽来自权威快照",
		_shape_ok(mine, 3) and _slot_of(mine) == ItemDefs.EquipSlot.PRIMARY,
		_shape_text(mine))
	_srv_report.rpc_id(1, "late_done", _shape_report(user))


func _run_key_sequence(mine: Player) -> Dictionary:
	var max_builds := 0
	var max_nodes := 0
	var max_visible := 0
	var steps := [
		["weapon_3", ItemDefs.EquipSlot.MELEE],
		["weapon_1", ItemDefs.EquipSlot.PRIMARY],
		["weapon_2", ItemDefs.EquipSlot.SECONDARY],
		["weapon_3", ItemDefs.EquipSlot.MELEE],
		["weapon_1", ItemDefs.EquipSlot.PRIMARY],
		["weapon_3", ItemDefs.EquipSlot.MELEE],
		["weapon_1", ItemDefs.EquipSlot.PRIMARY],
	]
	for raw in steps:
		var step := raw as Array
		await _press_key(str(step[0]))
		var ok := await _wait_slot(mine, int(step[1]), 8.0)
		var shape := _shape_report(mine)
		max_builds = maxi(max_builds, int(shape.get("builds", 0)))
		max_nodes = maxi(max_nodes, int(shape.get("weapon_nodes", 0)))
		max_visible = maxi(max_visible, int(shape.get("visible_guns", 0)))
		_check("按键 %s → 本机生效槽 %d" % [str(step[0]), int(step[1])],
			ok, "active=%d" % _slot_of(mine))
	return {
		"active": _slot_of(mine), "builds": mine.get_weapon().get_builds().size(),
		"weapon_nodes": _shape_report(mine).get("weapon_nodes", -1),
		"visible_guns": _shape_report(mine).get("visible_guns", -1),
		"max_builds": max_builds, "max_nodes": max_nodes,
		"max_visible": max_visible,
	}


func _accept_shape(visible_guns: int, weapon_nodes: int, active_builds: int,
		builds: int) -> bool:
	return visible_guns <= 1 and weapon_nodes == 1 and active_builds <= 1 \
		and builds <= 3


func _shape_report(p: Variant) -> Dictionary:
	if p == null or not is_instance_valid(p):
		return {"visible_guns": 0, "weapon_nodes": 0, "active_builds": 0,
			"builds": 0, "active": -1}
	if not (p is Player):
		return {"visible_guns": 0, "weapon_nodes": 0, "active_builds": 0,
			"builds": 0, "active": -1}
	var pl := p as Player
	var w := pl.get_weapon()
	if w == null:
		return {"visible_guns": 0, "weapon_nodes": 0, "active_builds": 0,
			"builds": 0, "active": -1}
	var gun := w.get_node_or_null("Model/Gun") as MeshInstance3D
	var visible := 0
	if gun != null and gun.is_visible_in_tree() and gun.mesh != null:
		visible = 1
	var fixed := 0
	for node in pl.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi != null and str(mi.name).begins_with("MachineGun") \
				and mi.is_visible_in_tree() and mi.mesh != null:
			fixed += 1
	visible += fixed
	var nodes := pl.find_children("Weapon", "Node3D", true, false).size()
	return {
		"visible_guns": visible, "fixed_guns": fixed, "weapon_nodes": nodes,
		"active_builds": 1 if w.get_build() != null else 0,
		"builds": w.get_builds().size(), "active": w.current_slot(),
		"name": w.get_weapon_name(),
	}


func _shape_ok(p: Variant, expected_builds: int) -> bool:
	var r := _shape_report(p)
	return _accept_shape(int(r["visible_guns"]), int(r["weapon_nodes"]),
		int(r["active_builds"]), int(r["builds"])) \
		and int(r["builds"]) == expected_builds


func _shape_text(p: Variant) -> String:
	return str(_shape_report(p))


func _slot_of(p: Variant) -> int:
	if p == null or not is_instance_valid(p) or not (p is Player):
		return -1
	var pl := p as Player
	if pl.get_weapon() == null:
		return -1
	return pl.get_weapon().current_slot()


func _weapon_ids(p: Variant) -> Array:
	var out: Array = []
	if p == null or not is_instance_valid(p) or not (p is Player):
		return out
	var pl := p as Player
	var inv := pl.get_inventory()
	if inv == null:
		return out
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
			ItemDefs.EquipSlot.MELEE]:
		var s := inv.equipment.get_stack(int(slot))
		out.append("" if s == null or s.data == null else s.data.id)
	return out


func _wait_self_ready(p: Variant, limit: float) -> bool:
	var got := await _wait_weapon_ready(p, limit, 3)
	if not got:
		return false
	# 等权威生效槽到一次主武器，避免把 player.tscn 的本地默认构建当成已完成。
	return await _wait_slot(p, ItemDefs.EquipSlot.PRIMARY, 8.0)


func _wait_weapon_ready(p: Variant, limit: float, builds: int) -> bool:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		if p != null and is_instance_valid(p) and p is Player \
				and (p as Player).get_weapon() != null \
				and (p as Player).get_weapon().get_builds().size() == builds \
				and _weapon_ids(p) == EXPECTED:
			return true
		await get_tree().process_frame
	return false


func _wait_slot(p: Variant, slot: int, limit: float) -> bool:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		if _slot_of(p) == slot:
			return true
		await get_tree().process_frame
	return false


func _press_key(action: String) -> void:
	Input.action_press(action)
	for _i in 3:
		await get_tree().physics_frame
	await _sec(0.08)
	Input.action_release(action)
	for _i in 3:
		await get_tree().physics_frame
	await _sec(0.18)


func _wait_named(who: String, limit: float) -> Player:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		if who == "user" and _has_arg("--bug38-user"):
			var mine := _net.local_player()
			if mine != null and NetSession.player_name(mine.net_id).to_lower() == who:
				return mine
		var hit := _find_named(who)
		if hit != null and is_instance_valid(hit):
			return hit
		await get_tree().process_frame
	return null


func _find_named(who: String) -> Player:
	for node in _net.avatar_list():
		var p := node as Player
		if p != null and is_instance_valid(p) \
				and NetSession.player_name(p.net_id).to_lower() == who:
			return p
	return null


func _wait_local(limit: float) -> Player:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		var p := _net.local_player()
		if p != null:
			return p
		await get_tree().process_frame
	return null


func _wait_report(tag: String, limit: float) -> Dictionary:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		if _reports.has(tag):
			return _reports[tag] as Dictionary
		await get_tree().process_frame
	return {}


func _wait_true(cond: Callable, limit: float) -> bool:
	var end := _deadline(limit)
	while Time.get_ticks_msec() < end:
		if bool(cond.call()):
			return true
		await get_tree().process_frame
	return false


@rpc("any_peer", "call_remote", "reliable")
func _srv_report(tag: String, data: Dictionary) -> void:
	_reports[tag] = data
	print("[bug38] report tag=%s data=%s" % [tag, str(data)])


@rpc("authority", "call_remote", "reliable")
func _cli_bug38_snapshot_done(_unused := 0) -> void:
	_snapshot_done = true


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug38] %-52s %s %s" % [title, "PASS" if ok else "FAIL", detail])


func _pid(p: Variant) -> int:
	return -1 if p == null or not is_instance_valid(p) or not (p is Player) \
		else (p as Player).net_id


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


func _deadline(sec: float) -> int:
	return Time.get_ticks_msec() + int(maxf(sec, 0.0) * 1000.0)


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout


func _dir() -> String:
	return OS.get_environment("NET_BUG38_DIR")


func _write_marker(name: String) -> void:
	var d := _dir()
	if d == "":
		return
	var f := FileAccess.open(d.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(name)
		f.close()


func _marker_exists(name: String) -> bool:
	var d := _dir()
	return d != "" and FileAccess.file_exists(d.path_join(name))


func _has_arg(flag: String) -> bool:
	for src in [OS.get_cmdline_args(), OS.get_cmdline_user_args()]:
		for a in src:
			if str(a) == flag:
				return true
	return false
