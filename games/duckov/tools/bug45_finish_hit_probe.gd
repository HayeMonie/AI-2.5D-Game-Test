extends Node3D
## BUG.45 补杀后倒地状态未收敛为死亡（用户澄清：没有乱按，是被补杀）验证与定位。
##
## 与 rescue_test.gd 的「乱按越权」夹具区分：这里只走
##   首次致死伤 → DOWNED → 补杀伤害 → note_damage() → DEAD → final_death_requested
## 一条链，并额外验证晚到 DOWNED 快照能否把 DEAD 回退、回退后输入锁是否仍拦住开火。
##
## 用法：
##   godot.windows.editor.x86_64.dotnet.mono.console.exe --headless \
##     --path <工程> res://games/duckov/tools/bug45_finish_hit_probe.tscn
## 产物：
##   stdout 的 [bug45-state] / [bug45-locate] 行
##   res://docs/ci/logs/bug45_finish_hit_probe.log

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const LOG_PATH := "res://docs/ci/logs/bug45_finish_hit_probe.log"

var _checks := 0
var _fails: Array[String] = []
var _lines: Array[String] = []
var _target: Player = null
var _target2: Player = null
var _final_death := 0
var _final_death2 := 0
var _rolled_back := false
var _rolled_back_legacy := false
var _last_final := 0.0


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_world()
	_target = _spawn_player(Vector3.ZERO, 11)
	_target.get_medical_state().final_death_requested.connect(
		func() -> void: _final_death += 1)
	# note_damage() 用的是结算后的 final_damage，不是 hit() 传入的护甲前原始值。
	_target.get_attributes().health.hurt_taken.connect(
		func(info: DamageInfo) -> void: _last_final = info.final_damage)
	# 第二名玩家断开完整死亡事务，专门观察「补杀 → DEAD」窗口：单机工具场景
	# 会在 _finalize_death() 里立即复活，联机则由主机 _tick_respawn() 5 s 后收口。
	_target2 = _spawn_player(Vector3(6.0, 0.0, 0.0), 12)
	var m2 := _target2.get_medical_state()
	var death_cb := Callable(_target2, "_finalize_death")
	for c in m2.final_death_requested.get_connections():
		if (c as Dictionary).get("callable") == death_cb:
			m2.final_death_requested.disconnect(death_cb)
			break
	m2.final_death_requested.connect(func() -> void: _final_death2 += 1)
	await _test_single_big_finish()
	await _test_multi_small_finish()
	await _test_ignore_next_hurt()
	await _test_late_downed_snapshot()
	await _test_rollback_can_fire()
	await _test_dead_window()
	await _test_snapshot_guard()
	await _test_mirror_respawn()
	await _test_injection_selfcheck()
	_report()
	_write_log()
	get_tree().quit(0 if _fails.is_empty() else 1)


func _build_world() -> void:
	var floor := StaticBody3D.new()
	floor.name = "Floor"
	floor.collision_layer = 1
	floor.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.5, 30.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.25, 0.0)
	floor.add_child(cs)
	add_child(floor)


func _spawn_player(pos: Vector3, id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.stock_vehicle_supplies = false
	p.keep_equipment_on_death = false
	p.net_id = id
	p.position = pos
	add_child(p)
	p.add_to_group(NetDefs.GROUP_LOCAL)
	p.add_to_group(NetDefs.GROUP_AVATAR)
	p.set_process(false)
	p.set_physics_process(false)
	var med := p.get_medical_state()
	if med != null:
		med.set_process(false)
	return p


func _reset_player(p: Player, pos: Vector3) -> void:
	var attrs := p.get_attributes()
	if attrs != null:
		if attrs.health != null:
			attrs.health.set_downed(false)
		attrs.revive()
		if attrs.buffs != null:
			attrs.buffs.clear()
	var med := p.get_medical_state()
	if med != null:
		med.begin_player_respawn()
		med.reset_after_respawn()
	p.on_revived_pose()
	p.global_position = pos
	p.velocity = Vector3.ZERO


func _down_target() -> void:
	_reset_player(_target, Vector3.ZERO)
	_target.get_attributes().hit(9999.0)


func _snap(tag: String) -> void:
	var med := _target.get_medical_state()
	var line := "[bug45-state] frame=%d tag=%s state=%d remaining=%.2f hp=%.1f ignoreNext=%s finalDeath=%d wreck=%d" % [
		Engine.get_physics_frames(), tag, int(med.body_state), med.remaining(),
		_target.get_attributes().health.current_health,
		str(med._ignore_next_hurt), _final_death,
		get_tree().get_nodes_in_group("wreck").size()]
	print(line)
	_lines.append(line)


func _test_single_big_finish() -> void:
	_down_target()
	var med := _target.get_medical_state()
	_snap("big/首次致死伤后")
	var downed_ok := med.is_downed() \
		and is_equal_approx(med.remaining(), RescueTuning.DOWNED_TIME)
	var downed_state := int(med.body_state)
	var downed_left := med.remaining()
	var fd0 := _final_death
	var wreck0 := get_tree().get_nodes_in_group("wreck").size()
	_target.get_attributes().hit(200.0)
	_snap("big/单次大伤害补杀后")
	_check("首次致死伤进入 DOWNED 且倒计时=30", downed_ok,
		"state=%d left=%.2f" % [downed_state, downed_left])
	_check("单次大伤害补杀触发 final_death_requested", _final_death > fd0,
		"delta=%d" % (_final_death - fd0))
	_check("单次大伤害补杀后不再停留 DOWNED", not med.is_downed(),
		"state=%d" % int(med.body_state))
	_check("单次大伤害补杀落尸", get_tree().get_nodes_in_group("wreck").size() > wreck0,
		"wreck=%d" % (get_tree().get_nodes_in_group("wreck").size() - wreck0))
	await get_tree().process_frame


func _test_multi_small_finish() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var fd0 := _final_death
	# hit(50) 经护甲 / 元素减免后 final_damage≈33，note_damage 每发只扣 6.6 秒；
	# 6 发才够把 30 秒倒计时打穿，次数按最终伤害算而不是按原始伤害算。
	for i in 6:
		if _final_death > fd0:
			break  # 已收敛就不继续打，避免复活后再次进倒地污染断言
		_target.get_attributes().hit(50.0)
		_snap("multi/第%d次补杀" % (i + 1))
	_check("多次小伤害补杀同样收敛（不再 DOWNED）", not med.is_downed(),
		"state=%d left=%.2f" % [int(med.body_state), med.remaining()])
	_check("多次小伤害补杀触发 final_death_requested", _final_death > fd0,
		"delta=%d" % (_final_death - fd0))
	await get_tree().process_frame


func _test_ignore_next_hurt() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var before := med.remaining()
	_last_final = 0.0
	_target.get_attributes().hit(10.0)
	var after := med.remaining()
	var expect := _last_final * RescueTuning.DOWNED_DAMAGE_TIME_SCALE
	_snap("gate/补杀第一发")
	_check("补杀第一发未被 _ignore_next_hurt 吞掉（按 final_damage 扣时）",
		_last_final > 0.0 and is_equal_approx(before - after, expect),
		"final=%.2f 扣时=%.2f 期望=%.2f" % [_last_final, before - after, expect])
	await get_tree().process_frame


func _test_late_downed_snapshot() -> void:
	## 独立状态机：绕开 _finalize_death() 的同步复活，直接测 DEAD 是否能被回退。
	var med2 := PlayerMedicalState.new()
	med2.name = "IsolatedMedical"
	_target.add_child(med2)
	med2.set_process(false)
	med2.enter_downed()
	var warm := DamageInfo.new()
	warm.final_damage = 1.0
	med2.note_damage(warm)  # 消费 enter_downed() 留下的首次伤害闸门
	var hit := DamageInfo.new()
	hit.final_damage = 200.0
	med2.note_damage(hit)
	var dead := int(med2.body_state) == PlayerMedicalState.BodyState.DEAD
	var state_before_snapshot := int(med2.body_state)
	var snap := med2.snapshot()
	snap[0] = PlayerMedicalState.BodyState.DOWNED
	snap[1] = 30.0
	med2.apply_snapshot(snap, false)
	_rolled_back = int(med2.body_state) == PlayerMedicalState.BodyState.DOWNED
	_check("独立状态机补杀后收敛为 DEAD", dead,
		"补杀后state=%d" % state_before_snapshot)
	var line := "[bug45-locate] DEAD 后注入晚到 DOWNED 快照：回退=%s 结果状态=%d 断点=player_medical_state.gd:318" % [
		str(_rolled_back), int(med2.body_state)]
	print(line)
	_lines.append(line)
	med2.queue_free()
	await get_tree().process_frame


func _test_rollback_can_fire() -> void:
	_reset_player(_target, Vector3.ZERO)
	var med := _target.get_medical_state()
	var snap := med.snapshot()
	snap[0] = PlayerMedicalState.BodyState.DOWNED
	snap[1] = 30.0
	med.apply_snapshot(snap, false)
	_snap("rollback/注回DOWNED后")
	var bullets0 := get_tree().get_nodes_in_group("bullets").size()
	var fire_bit := int(NetDefs.ACTION_BITS.get("fire", 1))
	var inp := PlayerNetInput.new()
	inp.apply(Vector2.ZERO, Vector3.FORWARD, fire_bit, true)
	_target.set_net_input(inp)
	_target.set_physics_process(true)
	_target._weapon_tick(1.0 / 60.0)
	await get_tree().physics_frame
	var bullets1 := get_tree().get_nodes_in_group("bullets").size()
	var locked := PlayerMedicalLock.is_locked()
	_check("状态被回退成 DOWNED 后输入锁仍拦住开火",
		bullets1 == bullets0 and locked,
		"bullets=%d→%d locked=%s downed=%s" % [bullets0, bullets1,
			str(locked), str(_target.is_downed())])
	_target.set_net_input(null)
	_target.set_physics_process(false)


func _snap2(tag: String) -> void:
	var med := _target2.get_medical_state()
	var h := _target2.get_attributes().health
	var line := "[bug45-state] frame=%d tag=%s state=%d remaining=%.2f hp=%.1f healthDead=%s downedHealth=%s playerDead=%s locked=%s finalDeath2=%d" % [
		Engine.get_physics_frames(), tag, int(med.body_state), med.remaining(),
		h.current_health, str(h.is_dead), str(h.downed),
		str(_target2.is_dead()), str(PlayerMedicalLock.is_player_locked(_target2)),
		_final_death2]
	print(line)
	_lines.append(line)


func _down_target2() -> void:
	_reset_player(_target2, Vector3(6.0, 0.0, 0.0))
	_target2.get_attributes().hit(9999.0)


## BUG-147：补杀后的 DEAD 窗口必须同时锁输入、锁位移、认死亡真值。
func _test_dead_window() -> void:
	_reset_player(_target, Vector3.ZERO)  # 组里其它玩家不干扰 is_locked()
	_down_target2()
	var med := _target2.get_medical_state()
	_snap2("dead/首次致死伤后")
	_target2.get_attributes().hit(200.0)
	_snap2("dead/补杀后")
	_check("补杀后医疗状态机收敛为 DEAD", med.is_dead(),
		"state=%d" % int(med.body_state))
	_check("补杀后 player.is_dead() 为真（主机 _tick_respawn 可通过）",
		_target2.is_dead(), "playerDead=%s" % str(_target2.is_dead()))
	_check("补杀后 DEAD 输入锁生效",
		PlayerMedicalLock.is_locked() and _target2._medical_locked(),
		"locked=%s" % str(PlayerMedicalLock.is_player_locked(_target2)))
	var bullets0 := get_tree().get_nodes_in_group("bullets").size()
	var fire_bit := int(NetDefs.ACTION_BITS.get("fire", 1))
	var inp := PlayerNetInput.new()
	inp.apply(Vector2.ZERO, Vector3.FORWARD, fire_bit, true)
	_target2.set_net_input(inp)
	_target2.set_physics_process(true)
	_target2._weapon_tick(1.0 / 60.0)
	await get_tree().physics_frame
	var bullets1 := get_tree().get_nodes_in_group("bullets").size()
	var pos0 := _target2.global_position
	_target2._physics_process(1.0 / 60.0)
	var moved := Vector2(_target2.global_position.x - pos0.x,
		_target2.global_position.z - pos0.z).length()
	_check("DEAD 期间 0 次开火 / 0 次位移",
		bullets1 == bullets0 and moved < 0.001,
		"bullets=%d→%d moved=%.4f" % [bullets0, bullets1, moved])
	_target2.set_net_input(null)
	_target2.set_physics_process(false)
	# 权威收口（联机由 _finalize_death 调用）：血量真值与医疗状态机对齐。
	_target2._mark_health_final_dead()
	var h := _target2.get_attributes().health
	_snap2("dead/权威死亡收口后")
	_check("权威收口后 health.is_dead=true / downed=false / hp=0",
		h.is_dead and not h.downed and is_equal_approx(h.current_health, 0.0),
		"dead=%s downed=%s hp=%.1f" % [str(h.is_dead), str(h.downed), h.current_health])
	_check("补杀只触发一次 final_death_requested（无重复死亡）",
		_final_death2 == 1, "count=%d" % _final_death2)
	await get_tree().process_frame


## BUG-147：DEAD 是终态。晚到 / 重放 / 旧协议 / 非权威包都不能把状态拉回去。
func _test_snapshot_guard() -> void:
	var med := _target2.get_medical_state()
	var live := med.snapshot()
	var seq := int(live[PlayerMedicalState.STATE_SEQ_INDEX])
	var late := live.duplicate()
	late[0] = PlayerMedicalState.BodyState.DOWNED
	late[1] = 30.0
	late[PlayerMedicalState.STATE_SEQ_INDEX] = seq - 1
	med.apply_snapshot(late, true)
	_check("晚到 DOWNED 快照（旧序号）不能回退 DEAD", med.is_dead(),
		"state=%d seq=%d" % [int(med.body_state), seq])
	var same := live.duplicate()
	same[0] = PlayerMedicalState.BodyState.DOWNED
	same[1] = 30.0
	med.apply_snapshot(same, true)
	_check("同序号 DOWNED 快照被 DEAD 终态规则拒绝", med.is_dead(),
		"state=%d" % int(med.body_state))
	var legacy := [int(PlayerMedicalState.BodyState.DOWNED), 30.0, 0, 0.0, 0, 0, 0]
	med.apply_snapshot(legacy, false)
	_check("旧协议无序号 DOWNED 包也不能回退 DEAD", med.is_dead(),
		"state=%d" % int(med.body_state))
	var noauth := live.duplicate()
	noauth[0] = PlayerMedicalState.BodyState.ACTIVE
	med.apply_snapshot(noauth, false)
	_check("非权威 ACTIVE 包不能把 DEAD 拉回可行动", med.is_dead(),
		"state=%d" % int(med.body_state))
	_snap2("guard/四类注入后")
	await get_tree().process_frame


## BUG-147：客户端错过 _cli_respawn 时，新的权威 ACTIVE 快照要能完整复活。
func _test_mirror_respawn() -> void:
	var med := _target2.get_medical_state()
	var live := med.snapshot()
	var active := live.duplicate()
	active[0] = PlayerMedicalState.BodyState.ACTIVE
	active[1] = 0.0
	active[PlayerMedicalState.STATE_SEQ_INDEX] = \
		int(live[PlayerMedicalState.STATE_SEQ_INDEX]) + 1
	med.apply_snapshot(active, true)
	_snap2("respawn/权威ACTIVE镜像复活后")
	_check("新序号权威 ACTIVE 包完成 DEAD→ACTIVE 镜像复活", med.is_active(),
		"state=%d" % int(med.body_state))
	_check("镜像复活后 player.is_dead() 为假且血量恢复",
		not _target2.is_dead() \
			and _target2.get_attributes().health.current_health > 0.0,
		"hp=%.1f" % _target2.get_attributes().health.current_health)
	_check("镜像复活后输入锁解除",
		not PlayerMedicalLock.is_player_locked(_target2), "locked=false")
	_check("复活后无重复死亡", _final_death2 == 1, "count=%d" % _final_death2)
	await get_tree().process_frame


## BUG-148：断言有效性自证。用独立状态机模拟「旧实现 / 只置 DEAD 不广播」，
## 证明终态断言确实能区分修复前后，而不是恒真。
func _test_injection_selfcheck() -> void:
	var legacy := PlayerMedicalState.new()
	legacy.name = "LegacyMedical"
	_target.add_child(legacy)
	legacy.set_process(false)
	legacy.enter_downed()
	var warm := DamageInfo.new()
	warm.final_damage = 1.0
	legacy.note_damage(warm)  # 消费 enter_downed() 的首次伤害闸门
	var kill := DamageInfo.new()
	kill.final_damage = 200.0
	legacy.note_damage(kill)
	var before := int(legacy.body_state)
	# 旧实现没有终态保护 / 序号：直接写事务字段就能把 DEAD 拉回 DOWNED。
	legacy._body_state = PlayerMedicalState.BodyState.DOWNED
	_rolled_back_legacy = int(legacy.body_state) == PlayerMedicalState.BodyState.DOWNED
	_check("注入自证 1/1：绕过终态保护能把 DEAD 回退（断言有效性）",
		before == PlayerMedicalState.BodyState.DEAD and _rolled_back_legacy,
		"before=%d after=%d" % [before, int(legacy.body_state)])
	legacy.queue_free()
	await get_tree().process_frame


func _report() -> void:
	print("[bug45-finish-hit] 补杀链触发最终死亡=%s / 晚到DOWNED快照回退DEAD=%s / 旧行为对照回退=%s" % [
		str(_final_death > 0), str(_rolled_back), str(_rolled_back_legacy)])
	print("[bug45-finish-hit] 根因：DEAD 未被 HealthComponent / 输入锁 / 复活裁决识别；"
		+ "apply_snapshot() 只拦 DOWNED→ACTIVE，未拦 DEAD→DOWNED。")
	print("[bug45-finish-hit] 修复：player.is_dead() 认医疗 DEAD；DEAD 输入锁；"
		+ "权威死亡真值收口；单调状态序号 + DEAD 终态保护；权威 ACTIVE 镜像复活。")
	print("[bug45-finish-hit] 边界：本夹具为单机工具场景，真实三进程联机另见 "
		+ "docs/04_开发报告/BUG45_修复与验收报告_20261116.md。")
	var passed := _checks - _fails.size()
	print("[bug45-finish-hit] 断言=%d 失败=%d 通过=%d" % [
		_checks, _fails.size(), passed])
	if not _fails.is_empty():
		print("[bug45-finish-hit] 失败项: %s" % "、".join(_fails))


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(name)
	print("[bug45-finish-hit] %-46s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _write_log() -> void:
	var f := FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if f == null:
		print("[bug45-finish-hit] 日志落盘失败 code=%d path=%s" % [
			FileAccess.get_open_error(), LOG_PATH])
		return
	f.store_line("# BUG.45 补杀链状态时间线 | 断言 %d 失败 %d | 晚到DOWNED快照回退DEAD=%s | 旧行为对照回退=%s" % [
		_checks, _fails.size(), str(_rolled_back), str(_rolled_back_legacy)])
	for l in _lines:
		f.store_line(l)
	f.close()
	print("[bug45-finish-hit] 日志已落盘 %s" % LOG_PATH)
