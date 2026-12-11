extends Node3D
## BUG.45 补杀后死亡收敛的三进程联机自检：1 专用服务器 + 受害者 / 旁观者两客户端。
##
## 服务器在权威替身上走「首次致死伤 → DOWNED → 补杀 → DEAD → 5 s 后复活」，
## 双端各自核对 body_state / is_dead() / 输入闸 / 血量真值，断言 0 次倒地开火。
## 与 rescue_net_smoke.gd 的救助读条链分开，不复用它的场景与断言口径。
##
## 用法（由 tools/ci/bug45_net_probe.py 拉起三进程）：
##   --server --port=N
##   --client=127.0.0.1 --port=N --name=bug45victim  --bug45-victim
##   --client=127.0.0.1 --port=N --name=bug45observer --bug45-observer
## 栅栏目录由 BUG45_NET_DIR 指定，避免任一进程提前退出把 ENet 会话带断。

const WAIT_AVATAR := 30.0
const WAIT_STATE := 14.0
const WAIT_MARK := 20.0

var _net: NetService = null
var _asserts := 0
var _fails := 0
var _tag := "?"
var _is_victim := false
var _is_observer := false


func _ready() -> void:
	_is_victim = _has_arg("--bug45-victim")
	_is_observer = _has_arg("--bug45-observer")
	_tag = "victim" if _is_victim else ("observer" if _is_observer else "server")
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_floor()
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.boot(self, Vector3(1100.0, 2.0, 0.0), null)
	await get_tree().process_frame
	if _net.role == NetDefs.Role.SERVER:
		await _run_server()
	elif _net.role == NetDefs.Role.CLIENT:
		await _run_client()
	else:
		_check("联机角色正确", false, NetDefs.Role.keys()[_net.role])
	print("[bug45-net] %s 断言=%d 失败=%d" % [_tag, _asserts, _fails])
	_write_done(_tag)
	get_tree().quit(0 if _fails == 0 else 1)


func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 0.5, 40.0)
	shape.shape = box
	shape.position = Vector3(1100.0, 1.75, 0.0)
	body.add_child(shape)
	add_child(body)


# ---------------------------------------------------------------- 权威侧

func _run_server() -> void:
	# 启动期 ENet 会话可能重连一次并换 net_id；等双端过完稳定窗口再取替身，
	# 否则权威侧持有的是重连前的旧 avatar，补杀会打在已释放对象上。
	await _wait_done("victim.ready")
	await _wait_done("observer.ready")
	# 客户端把「自己当前的 net_id」写进 ready 标记；服务器必须等权威侧出现
	# 同 id 的替身才动手。启动期重连会换 id，固定等待挡不住这个竞态。
	var want_id := int(_read_done("victim.ready"))
	var victim := await _wait_id(want_id, 10.0)
	var observer := _find_named("bug45observer") as Player
	_check("服务器与受害者对齐同一代替身", victim != null and observer != null,
		"want=%d got=%d" % [want_id, victim.net_id if victim != null else 0])
	if victim == null:
		return
	# ENG.7 实证：主城 / 安全区里的无来源 REAL 伤害会被 _raid_blocked() 整笔
	# 豁免，所以把权威替身放到野外，保证补杀链真的结算。
	victim.global_position = Vector3(1100.0, 2.0, 0.0)
	# 不改阵营：_cli_respawn 会拿客户端记录的队伍核对，强钉 TEAM_BLUE 会让
	# 复活包被「阵营不符」拒掉（真实联机里这套校验是对的，探针不该绕过）。
	var med = victim.get_medical_state()
	var h = victim.get_attributes().health
	h.set_downed(false)
	victim.get_attributes().revive()
	med.begin_player_respawn()
	med.reset_after_respawn()
	await _sec(0.8)

	victim.get_attributes().hit(9999.0)
	_check("服务器首次致死伤进入 DOWNED", victim.is_downed(),
		"state=%d hp=%.1f" % [int(med.body_state), h.current_health])
	if not victim.is_downed():
		return
	_snap("server/DOWNED", victim)
	# 栅栏：双端都确认看到 DOWNED 快照之后才补杀，避免晚加入的旁观者错过窗口。
	_write_done("server.downed")
	await _wait_done("victim.saw_downed")
	await _wait_done("observer.saw_downed")
	if not is_instance_valid(victim) or not is_instance_valid(med) \
			or not is_instance_valid(h) or victim.net_id != want_id:
		victim = await _wait_id(want_id, 3.0)
		if victim == null:
			_check("服务器权威替身在补杀前仍有效", false, "avatar=freed")
			return
		med = victim.get_medical_state()
		h = victim.get_attributes().health
	# 护甲 / 元素减免后 final_damage 远小于原始值，note_damage 按 0.2 s/点扣时；
	# 多发补杀直到倒计时归零，顺带覆盖「多次小伤害补杀」路径。
	var shots := 0
	for i in 8:
		if med.is_dead():
			break
		victim.get_attributes().hit(200.0)
		shots += 1
	_snap("server/补杀%d发后" % shots, victim)
	_check("服务器补杀后状态机收敛 DEAD", med.is_dead(),
		"state=%d" % int(med.body_state))
	_check("服务器补杀后 player.is_dead() 为真（_tick_respawn 门卫通过）",
		victim.is_dead(), "dead=%s" % str(victim.is_dead()))
	_check("服务器权威死亡真值：is_dead=true / downed=false",
		h.is_dead and not h.downed,
		"dead=%s downed=%s hp=%.1f" % [str(h.is_dead), str(h.downed), h.current_health])
	_check("服务器 DEAD 替身输入位被闸门清零",
		PlayerMedicalLock.filter_buttons(victim,
			int(NetDefs.ACTION_BITS.get("fire", 1))) == 0, "buttons=0")
	_check("服务器已排一次复活裁决", _net._respawn_at.has(victim.net_id),
		"pending=%s" % str(_net._respawn_at.has(victim.net_id)))
	var respawned := await _wait_state("bug45victim", 0, WAIT_STATE)
	var fresh := _find_named("bug45victim")
	_snap("server/复活后", fresh)
	_check("服务器 5 s 后由 _tick_respawn 落地复活", respawned,
		"state=%d" % (_state_of(fresh.get_medical_state()) if _alive(fresh) else -1))
	var fh = fresh.get_attributes().health if _alive(fresh) else null
	_check("复活后血量恢复 / downed=false / 输入解锁",
		_alive(fresh) and _alive(fh) and fh.current_health > 0.0 and not fh.downed \
			and PlayerMedicalLock.filter_buttons(fresh,
				int(NetDefs.ACTION_BITS.get("fire", 1))) != 0,
		"hp=%.1f" % _hp_of(fh))
	_check("复活队列已清空（不重复复活）",
		_net._respawn_at.is_empty(), "pending=%d" % _net._respawn_at.size())
	_write_done("server")
	await _wait_done("victim")
	await _wait_done("observer")


# ---------------------------------------------------------------- 客户端

func _run_client() -> void:
	var mine := await _wait_local()
	if mine == null:
		return
	# 启动期会话重连会换 net_id 并重建本机替身；等稳定窗口后重取，
	# 再放行服务器，避免双方持有不同代的 avatar。
	await _sec(2.0)
	mine = _net.local_player() as Player
	if mine == null or not is_instance_valid(mine):
		_check("启动期重连后本机替身稳定", false)
		return
	var other := await _wait_other(mine)
	_check("客户端看到另一名玩家", other != null)
	_write_done(_tag + ".ready", str(mine.net_id))
	if _is_victim:
		await _victim_flow(mine)
	else:
		var victim := await _wait_named("bug45victim")
		await _observer_flow(victim)
	await _wait_done("server")


func _victim_flow(mine: Player) -> void:
	var med := mine.get_medical_state()
	var h := mine.get_attributes().health
	var fire_bit := int(NetDefs.ACTION_BITS.get("fire", 1))
	var downed := await _wait_state("local", 1, WAIT_STATE)
	_check("受害者客户端收到 DOWNED 快照", downed,
		"state=%d" % _state_of(med))
	if not downed:
		return
	_check("DOWNED 期间输入锁生效", PlayerMedicalLock.is_locked(), "locked=true")
	_write_done("victim.saw_downed")
	var dead := await _wait_state("local", 2, WAIT_STATE)
	_check("受害者客户端收到权威 DEAD 快照", dead,
		"state=%d" % _state_of(med))
	if not dead:
		return
	_snap("victim/DEAD", mine)
	_check("DEAD 期间 player.is_dead() 与状态机一致", mine.is_dead(),
		"dead=%s" % str(mine.is_dead()))
	_check("DEAD 期间血量真值 is_dead=true / downed=false",
		h.is_dead and not h.downed,
		"dead=%s downed=%s hp=%.1f" % [str(h.is_dead), str(h.downed), h.current_health])
	_check("DEAD 期间输入仍被锁（0 次倒地开火 / 位移）",
		PlayerMedicalLock.is_locked() and mine._medical_locked() \
			and PlayerMedicalLock.filter_buttons(mine, fire_bit) == 0, "locked=true")
	_check("DEAD 期间不再显示可救援倒计时",
		is_equal_approx(med.remaining(), 0.0), "left=%.2f" % med.remaining())
	var revived := await _wait_state("local", 0, WAIT_STATE)
	var revived_p = _net.local_player()
	_snap("victim/复活后", revived_p)
	_check("受害者客户端 5 s 后恢复 ACTIVE", revived,
		"state=%d" % (_state_of(revived_p.get_medical_state()) if _alive(revived_p) else -1))
	var rh = revived_p.get_attributes().health if _alive(revived_p) else null
	_check("复活后输入锁解除且血量恢复",
		not PlayerMedicalLock.is_locked() and _alive(rh) and rh.current_health > 0.0,
		"hp=%.1f" % _hp_of(rh))


func _observer_flow(other: Player) -> void:
	if other == null:
		_check("旁观者拿到远端替身", false)
		return
	_check("旁观者拿到远端替身", true,
		"name=%s id=%d" % [NetSession.player_name(other.net_id), other.net_id])
	var med := other.get_medical_state()
	var downed := await _wait_state("bug45victim", 1, WAIT_STATE)
	_snap("observer/DOWNED观察", other)
	_check("旁观者看到远端替身 DOWNED", downed,
		"state=%d" % _state_of(med))
	_write_done("observer.saw_downed")
	var dead := await _wait_state("bug45victim", 2, WAIT_STATE)
	_check("旁观者看到远端替身收敛 DEAD", dead,
		"state=%d" % _state_of(med))
	if dead:
		_snap("observer/远端DEAD", other)
		_check("旁观者 DEAD 快照下 is_dead() 一致", other.is_dead(),
			"dead=%s" % str(other.is_dead()))
		_check("旁观者不被远端 DEAD 误锁",
			not PlayerMedicalLock.is_locked(), "locked=false")
	var revived := await _wait_state("bug45victim", 0, WAIT_STATE)
	_check("旁观者看到复活后的 ACTIVE", revived,
		"state=%d" % _state_of(med))


# ---------------------------------------------------------------- 公共

## BUG.45：复活会替换 avatar 对象。Godot lambda 捕获已释放对象会在调用点
## 直接报 "Lambda capture ... was freed"，内部 is_instance_valid 守卫拦不住；
## 所以所有状态等待都按名字每帧重查，绝不长期持有 Object 引用。
func _wait_state(who: String, wanted: int, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		var p: Player = null
		if who == "local":
			p = _net.local_player() as Player
		else:
			p = _find_named(who)
		if p != null and is_instance_valid(p):
			var m = p.get_medical_state()
			if m != null and is_instance_valid(m) and int(m.body_state) == wanted:
				return true
		await get_tree().process_frame
	return false


func _alive(o) -> bool:
	return o != null and is_instance_valid(o)


func _state_of(med) -> int:
	return int(med.body_state) if _alive(med) else -1


func _hp_of(h) -> float:
	return h.current_health if _alive(h) else -1.0


func _snap(tag: String, p) -> void:
	if not _alive(p):
		print("[bug45-net-state] frame=%d tag=%s avatar=freed" % [
			Engine.get_physics_frames(), tag])
		return
	var med = p.get_medical_state()
	var h = p.get_attributes().health
	if not _alive(med) or not _alive(h):
		print("[bug45-net-state] frame=%d tag=%s component=freed" % [
			Engine.get_physics_frames(), tag])
		return
	print("[bug45-net-state] frame=%d tag=%s state=%d left=%.2f hp=%.1f healthDead=%s downedHealth=%s playerDead=%s locked=%s" % [
		Engine.get_physics_frames(), tag, int(med.body_state), med.remaining(),
		h.current_health, str(h.is_dead), str(h.downed), str(p.is_dead()),
		str(PlayerMedicalLock.is_player_locked(p))])


func _find_named(who: String) -> Player:
	for node in _net.avatar_list():
		var p := node as Player
		if p != null and NetSession.player_name(p.net_id).to_lower() == who:
			return p
	return null


## 权威侧等到「客户端自报的那一代 net_id」出现在名册里才动手。
func _wait_id(want_id: int, limit: float) -> Player:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		var p := _find_named("bug45victim")
		if p != null and is_instance_valid(p) and p.net_id == want_id:
			return p
		await get_tree().process_frame
	return null


func _read_done(t: String) -> String:
	var dir := OS.get_environment("BUG45_NET_DIR")
	if dir == "":
		return ""
	var path := dir + "/" + t + ".done"
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_line().strip_edges()
	f.close()
	return s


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
	return null


func _wait_named(who: String) -> Player:
	var end := Time.get_ticks_msec() + int(WAIT_AVATAR * 1000.0)
	while Time.get_ticks_msec() < end:
		var p := _find_named(who)
		if p != null:
			return p
		await get_tree().process_frame
	return null


func _write_done(t: String, payload := "done") -> void:
	var dir := OS.get_environment("BUG45_NET_DIR")
	if dir == "":
		return
	var f := FileAccess.open(dir + "/" + t + ".done", FileAccess.WRITE)
	if f != null:
		f.store_line(payload)
		f.close()


func _wait_done(t: String) -> void:
	var dir := OS.get_environment("BUG45_NET_DIR")
	if dir == "":
		return
	var end := Time.get_ticks_msec() + int(WAIT_MARK * 1000.0)
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists(dir + "/" + t + ".done"):
			return
		await get_tree().process_frame


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug45-net] %-44s %s %s" % [title, "PASS" if ok else "FAIL", detail])


func _has_arg(flag: String) -> bool:
	for src in [OS.get_cmdline_args(), OS.get_cmdline_user_args()]:
		for a in src:
			if a as String == flag:
				return true
	return false
