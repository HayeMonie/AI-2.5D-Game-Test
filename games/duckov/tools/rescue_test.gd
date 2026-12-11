extends Node3D
## 医疗救助核心闭环及 BUG.18 倒地越权自检（S-76 / S-77 / S-78 / S-79 / S-81）。
##
## 只搭两三个 Player，不跑主场景：倒地、连续扣时、空手扶人、AED、并发救助和
## 最终落尸、乱按输入锁、权威快照与 puppet 重放都能在 headless 下跑完。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const CHAOS_ACTIONS: Array[String] = [
	"fire", "reload", "weapon_1", "interact", "quick_1",
	"weapon_2", "switch_ammo", "vehicle_trunk", "vehicle_repair",
	"vehicle_interact", "rescue_aed", "dodge",
]

var _results: Array[bool] = []
var _failed: Array[String] = []
var _target: Player = null
var _rescuer: Player = null
var _rescuer2: Player = null


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_world()
	_target = _spawn_player(Vector3(0.0, 0.0, 0.0), 11)
	_rescuer = _spawn_player(Vector3(1.0, 0.0, 0.0), 12)
	_rescuer2 = _spawn_player(Vector3(-1.0, 0.0, 0.0), 13)
	_test_downed_state()
	_test_damage_and_interrupt()
	_test_basic_revive()
	_test_aed_revive()
	_test_concurrent_rescue()
	_test_final_death()
	await _test_downed_zero_move()
	_test_medical_input_gate()
	_test_medical_snapshot_authority()
	_test_authoritative_revive()
	_test_authoritative_revive_full_chain()
	_test_puppet_replay_lock()
	await _test_local_input_events()
	_test_external_state_assignment()
	_test_state_view_compatibility()
	_test_downed_timeout()
	await _test_online_chaos_sequence()
	_test_old_snapshot_injection()
	var passed := 0
	for ok in _results:
		if ok:
			passed += 1
	var total := _results.size()
	var failed := total - passed
	print("[rescue] 断言=%d 失败=%d" % [total, failed])
	print("[medical-lock] 断言=%d 失败=%d" % [total, failed])
	if not _failed.is_empty():
		print("[rescue] 失败项: %s" % "、".join(_failed))
	print("[medical-lock] 失败项: %s" % "、".join(_failed))
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_results.append(ok)
	if not ok:
		_failed.append(name)
	print("[rescue] %-42s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _build_world() -> void:
	var floor := StaticBody3D.new()
	floor.name = "Floor"
	floor.collision_layer = 1
	floor.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.5, 30.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.25, 0.0)
	floor.add_child(shape)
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


func _clear_transactions(p: Player) -> void:
	p._cancel_rescue("test_reset")
	if p._inventory != null:
		p._inventory.cancel_use()
	p._end_search()
	p._stop_drag()
	p.set_net_input(null)
	var inp := PlayerNetInput.new()
	inp.apply(Vector2.ZERO, Vector3.ZERO, 0)
	p.set_net_input(inp)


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
		# BUG.18R 之后 reset_after_respawn 只允许完整复活事务调用。
		# 测试夹具也走同一条产品路径，否则后面的倒地断言会在 ACTIVE 上跑。
		med.begin_player_respawn()
		med.reset_after_respawn()
	p.on_revived_pose()
	p.global_position = pos
	p.velocity = Vector3.ZERO


func _down_target() -> void:
	_reset_player(_target, Vector3.ZERO)
	_reset_player(_rescuer, Vector3(1.0, 0.0, 0.0))
	_target.get_attributes().hit(9999.0)


func _tick_rescue(total: float) -> void:
	var dt := 1.0 / 60.0
	var steps := int(ceil(total / dt)) + 2
	for _i in steps:
		var med := _target.get_medical_state()
		if not med.is_downed():
			break
		med.tick_rescue(_rescuer, dt)


func _test_downed_timeout() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var corpse_before := get_tree().get_nodes_in_group("wreck").size()
	var finalized := [false]
	med.final_death_requested.connect(func() -> void: finalized[0] = true,
		CONNECT_ONE_SHOT)
	med.set_stabilized(false)
	med.downed_remaining = 0.01
	med._process(0.02)
	_check("BUG.18 倒计时归零触发 DEAD 结算并落尸",
		bool(finalized[0]) and get_tree().get_nodes_in_group("wreck").size() > corpse_before,
		"finalized=%s corpse=%d" % [str(finalized[0]),
			get_tree().get_nodes_in_group("wreck").size() - corpse_before])
	_reset_player(_target, Vector3.ZERO)


func _test_downed_state() -> void:
	var start := _target.global_position
	_down_target()
	var med := _target.get_medical_state()
	_check("S-76 致命伤进入倒地而非立即回出生点",
		med.is_downed() and _target.global_position.distance_to(start) < 0.01,
		"state=%d hp=%.1f" % [int(med.body_state), _target.health_ratio()])
	_check("S-76 初始倒地窗口 30 秒",
		is_equal_approx(med.remaining(), RescueTuning.DOWNED_TIME),
		"left=%.2f" % med.remaining())
	_check("S-76 首次致死伤不重复扣倒地时间",
		med.remaining() >= RescueTuning.DOWNED_TIME - 0.01,
		"left=%.2f" % med.remaining())
	_check("S-76 倒地态仍可被 AI 锁定（is_dead=false）", not _target.is_dead())
	var bounds := _model_bounds(_target)
	_check("S-76 倒地模型留在地面以上且能被看见",
		not bounds.is_empty() and float(bounds.get("max_y", -99.0)) > 0.08
			and float(bounds.get("min_y", -99.0)) > -0.12,
		"y=%.2f..%.2f" % [float(bounds.get("min_y", 0.0)),
			float(bounds.get("max_y", 0.0))])


func _test_damage_and_interrupt() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var before := med.remaining()
	var ok_begin := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
	med.tick_rescue(_rescuer, 0.5)
	_check("S-77 近距离可发起空手救助",
		ok_begin and _rescuer.is_rescuing() and med.rescue_progress > 0.0,
		"p=%.3f" % med.rescue_progress)
	_target.get_attributes().hit(10.0)
	_check("S-77 倒地受击按 0.2 秒/点扣时",
		is_equal_approx(med.remaining(), before - 2.0),
		"left=%.2f" % med.remaining())
	_check("S-77 目标受伤打断救助并清零进度",
		not _rescuer.is_rescuing() and is_zero_approx(med.rescue_progress),
		"p=%.3f" % med.rescue_progress)


func _test_basic_revive() -> void:
	_down_target()
	var ok := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
	_tick_rescue(RescueTuning.REVIVE_TIME + 0.2)
	var attrs := _target.get_attributes()
	var pose := _model_bounds(_target)
	_check("S-77 空手扶人成功后恢复 30% 生命",
		ok and not _target.is_downed() and is_equal_approx(_target.health_ratio(), 0.30),
		"hp=%.3f" % _target.health_ratio())
	_check("S-77 拉起后模型恢复站立姿态",
		float(pose.get("max_y", 0.0)) > 1.0
			and absf((_target.get_node("ModelPivot") as Node3D).rotation.x) < 0.001,
		"top=%.2f" % float(pose.get("max_y", 0.0)))
	_check("S-79 拉起后不设置免伤保护",
		attrs.health != null and not attrs.health.invincible,
		"invincible=%s" % str(attrs.health.invincible))
	_check("S-77 完成救助后施救者事务清空", not _rescuer.is_rescuing())


func _test_aed_revive() -> void:
	_reset_player(_target, Vector3.ZERO)
	_reset_player(_rescuer, Vector3(1.0, 0.0, 0.0))
	var aed := ItemRegistry.item_by_id("med_aed")
	_check("S-81 AED 资源存在", aed != null)
	if aed == null:
		return
	_rescuer.get_inventory().pickup(aed, 1)
	var aed_index := _rescuer.get_inventory().backpack.first_index_of(aed)
	var before_hp := _rescuer.health_ratio()
	var self_ok := _rescuer.get_inventory().begin_use(aed_index)
	_check("S-81 除颤仪不能自我回血",
		not self_ok and is_equal_approx(_rescuer.health_ratio(), before_hp),
		"ok=%s hp=%.2f" % [str(self_ok), _rescuer.health_ratio()])
	_down_target()
	_target.get_attributes().buffs.add(BuffData.bleeding())
	var ok := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.AED)
	_tick_rescue(RescueTuning.AED_TIME + 0.2)
	_check("S-81 AED 救起后恢复 50% 生命并清除流血",
		ok and is_equal_approx(_target.health_ratio(), 0.50)
			and not _target.get_attributes().buffs.has(BuffData.ID_BLEED),
		"hp=%.2f bleed=%s" % [_target.health_ratio(),
			str(_target.get_attributes().buffs.has(BuffData.ID_BLEED))])
	_check("S-78 AED 成功才扣除 1 台", not _rescuer.has_aed())


func _test_concurrent_rescue() -> void:
	_down_target()
	var first := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
	var second := _rescuer2.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
	var med := _target.get_medical_state()
	_check("S-77 并发救助只接受一个施救者",
		first and second and med.rescuer_id() == _rescuer.net_id
			and not _rescuer2.is_rescuing(),
		"rescuer=%d" % med.rescuer_id())


func _test_final_death() -> void:
	_reset_player(_target, Vector3.ZERO)
	_reset_player(_rescuer, Vector3(1.0, 0.0, 0.0))
	_target.get_attributes().hit(9999.0)
	var med := _target.get_medical_state()
	var corpses_before := get_tree().get_nodes_in_group("wreck").size()
	med.downed_remaining = 0.01
	med._process(0.02)
	var corpses_after := get_tree().get_nodes_in_group("wreck").size()
	_check("S-76 倒计时归零才落尸并回出生点",
		med.is_active() and is_equal_approx(_target.health_ratio(), 1.0)
			and corpses_after > corpses_before,
		"state=%d corpse=%d hp=%.2f" % [int(med.body_state),
			corpses_after - corpses_before, _target.health_ratio()])


func _test_downed_zero_move() -> void:
	_down_target()
	var start := _target.global_position
	_target.set_physics_process(true)
	Input.action_press("move_forward")
	Input.action_press("move_right")
	for _i in 30:
		await get_tree().physics_frame
	Input.action_release("move_forward")
	Input.action_release("move_right")
	_target.set_physics_process(false)
	var moved := Vector2(_target.global_position.x - start.x,
		_target.global_position.z - start.z).length()
	_check("BUG.18 倒地移动与斜向乱按均零位移",
		is_zero_approx(moved),
		"moved=%.3f" % moved)
	var velocity_flat := Vector2(_target.velocity.x, _target.velocity.z).length()
	_check("BUG.18 倒地物理速度收敛到零",
		velocity_flat < 0.01,
		"velocity=%.3f" % velocity_flat)


func _chaos_buttons() -> int:
	var bits := 0
	for action in CHAOS_ACTIONS:
		bits |= int(NetDefs.ACTION_BITS[action])
	return bits


func _test_medical_input_gate() -> void:
	_down_target()
	var inp := PlayerNetInput.new()
	_target.set_net_input(inp)
	for action in CHAOS_ACTIONS:
		Input.action_press(action)
	Input.action_press("move_forward")
	inp.poll(Vector3.FORWARD, false, false, _target.is_downed())
	var poll_bits := inp.held
	var poll_move := inp.move
	inp.apply(Vector2(1.0, -1.0), Vector3.FORWARD, _chaos_buttons(),
		_target.is_downed())
	var apply_bits := inp.held
	var apply_move := inp.move
	var lock_bits := PlayerMedicalLock.filter_buttons(_target, _chaos_buttons())
	_check("BUG.18 乱按序列本机轮询不产生按键位",
		poll_bits == 0, "buttons=%d" % poll_bits)
	_check("BUG.18 乱按序列本机轮询不产生移动",
		is_zero_approx(poll_move.length()), "move=%s" % str(poll_move))
	_check("BUG.18 乱按序列权威 apply 不产生按键位",
		apply_bits == 0, "buttons=%d" % apply_bits)
	_check("BUG.18 乱按序列权威 apply 不产生移动",
		is_zero_approx(apply_move.length()), "move=%s" % str(apply_move))
	_check("BUG.18 动作位闸门排除 V 呼救/维修",
		lock_bits == 0, "buttons=%d" % lock_bits)
	_check("BUG.18 倒地 _pressed/_just/_move_vec 全拒绝",
		not _target._pressed("fire") and not _target.just_pressed("reload")
			and is_zero_approx(_target._move_vec().length())
			and is_zero_approx(_target.get_drive_input().length())
			and is_zero_approx(_target.get_lift_input()),
		"held=%d" % inp.held)
	for action in CHAOS_ACTIONS:
		Input.action_release(action)
	Input.action_release("move_forward")
	_target.set_net_input(null)


func _test_medical_snapshot_authority() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var before := med.remaining()
	var fake := _target.get_medical_snapshot()
	fake[0] = PlayerMedicalState.BodyState.ACTIVE
	fake[1] = 1.0
	_target.net_apply_medical(fake)
	_check("BUG.18 非权威快照 DOWNED→ACTIVE 被拒",
		_target.is_downed() and med.is_downed()
			and int(med.body_state) == PlayerMedicalState.BodyState.DOWNED
			and is_equal_approx(med.remaining(), before)
			and not med.consume_authoritative_revive(),
		"state=%d left=%.2f" % [int(med.body_state), med.remaining()])
	med.apply_snapshot(fake, false)
	_check("BUG.18 状态机非权威 apply_snapshot 同样被拒",
		med.is_downed() and not med.consume_authoritative_revive(),
		"state=%d" % int(med.body_state))


func _test_authoritative_revive() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var revive := _target.get_medical_snapshot()
	revive[0] = PlayerMedicalState.BodyState.ACTIVE
	revive[1] = 0.0
	_target.net_apply_medical(revive, true)
	_check("BUG-119 权威快照不得自行 DOWNED→ACTIVE",
		med.is_downed() and _target.is_downed()
			and not _target.is_dead()
			and is_equal_approx(_target.health_ratio(), 0.0)
			and not med.consume_authoritative_revive(),
		"state=%d hp=%.2f" % [int(med.body_state), _target.health_ratio()])
	var pose := _model_bounds(_target)
	_check("BUG-119 越权权威包仍保持倒地姿态",
		not pose.is_empty()
			and absf((_target.get_node("ModelPivot") as Node3D).rotation.x) > 0.1,
		"top=%.2f" % float(pose.get("max_y", 0.0)))


func _test_authoritative_revive_full_chain() -> void:
	_down_target()
	var med := _target.get_medical_state()
	_clear_transactions(_rescuer)
	var aed := ItemRegistry.item_by_id("med_aed")
	var stocked := false
	if aed != null:
		stocked = _rescuer.get_inventory().pickup(aed, 1) == 0
	var ok := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.AED)
	var begin_progress := float(med.rescue_progress)
	var begin_rescuer := med.rescuer_id()
	_tick_rescue(RescueTuning.AED_TIME + 0.2)
	_check("BUG.18 AED 完整救起并恢复血量",
		aed != null and stocked and ok and begin_rescuer == _rescuer.net_id
			and not med.is_downed() and med.is_active()
			and _target.health_ratio() >= RescueTuning.AED_RATIO - 0.001
			and not _target.is_dead() and not _rescuer.has_aed(),
		"stocked=%s begin=%s p0=%.2f hp=%.2f state=%d" % [str(stocked), str(ok),
			begin_progress, _target.health_ratio(), int(med.body_state)])


func _test_puppet_replay_lock() -> void:
	_down_target()
	var inp := PlayerNetInput.new()
	_target.set_net_input(inp)
	_target.net_apply_state(Vector3.ZERO, 0.0, Vector3.FORWARD,
		0.0, 1.0, _chaos_buttons())
	var replay_bits := inp.held
	_check("BUG.18 puppet 权威状态重放被倒地锁过滤",
		replay_bits == 0 and not inp.pressed("fire")
			and not inp.just("vehicle_repair"),
		"buttons=%d" % replay_bits)
	inp.apply_replay(Vector2(1.0, 0.0), Vector3.FORWARD,
		_chaos_buttons(), _target.is_downed())
	_check("BUG.18 puppet apply_replay 位移与按键清零",
		inp.held == 0 and is_zero_approx(inp.move.length()),
		"buttons=%d move=%s" % [inp.held, str(inp.move)])
	_target.set_net_input(null)


func _test_local_input_events() -> void:
	_down_target()
	var key_codes := [KEY_E, KEY_R, KEY_1, KEY_2, KEY_3, KEY_4,
		KEY_5, KEY_6, KEY_7, KEY_G, KEY_Q, KEY_F, KEY_X, KEY_V, KEY_W]
	var direct_consumed := 0
	var vp_direct := get_viewport()
	for code in key_codes:
		var direct := InputEventKey.new()
		direct.keycode = code
		direct.physical_keycode = code
		direct.pressed = true
		vp_direct.set_input_as_handled()
		_target._input(direct)
		if vp_direct.is_input_handled():
			direct_consumed += 1
	_check("BUG.18 _input 吞掉全部动作/移动/V 键事件",
		direct_consumed == key_codes.size(),
		"consumed=%d/%d" % [direct_consumed, key_codes.size()])
	var key_codes_dispatched := [KEY_1, KEY_4, KEY_V]
	var consumed := 0
	var missed: Array[String] = []
	for code in key_codes_dispatched:
		var down := InputEventKey.new()
		down.keycode = code
		down.physical_keycode = code
		down.pressed = true
		Input.parse_input_event(down)
		await get_tree().process_frame
		if get_viewport().is_input_handled():
			consumed += 1
		else:
			missed.append(str(code))
		var up := InputEventKey.new()
		up.keycode = code
		up.physical_keycode = code
		up.pressed = false
		Input.parse_input_event(up)
		await get_tree().process_frame
	_check("BUG.18 parse_input_event 分发后仍吞掉动作键",
		consumed == key_codes_dispatched.size(),
		"consumed=%d/%d missed=%s" % [consumed, key_codes_dispatched.size(),
			",".join(missed)])
	var move := InputEventKey.new()
	move.keycode = KEY_W
	move.physical_keycode = KEY_W
	move.pressed = true
	_target._input(move)
	_check("BUG.18 _input 对移动动作键调用 viewport 消费",
		get_viewport().is_input_handled(),
		"move_action=%s" % str(move.is_action("move_forward")))
	var v_event := InputEventKey.new()
	v_event.keycode = KEY_V
	v_event.physical_keycode = KEY_V
	v_event.pressed = true
	_check("BUG.18 V 键与维修动作位绑定一致",
		v_event.is_action("vehicle_repair"),
		"v_bit=%d" % int(NetDefs.ACTION_BITS["vehicle_repair"]))
	Input.parse_input_event(move)
	await get_tree().process_frame
	var up_move := InputEventKey.new()
	up_move.keycode = KEY_W
	up_move.physical_keycode = KEY_W
	up_move.pressed = false
	Input.parse_input_event(up_move)
	await get_tree().process_frame
	_reset_player(_target, Vector3.ZERO)
	var active_consumed := 0
	for code in key_codes:
		var down := InputEventKey.new()
		down.keycode = code
		down.physical_keycode = code
		down.pressed = true
		Input.parse_input_event(down)
		await get_tree().process_frame
		if get_viewport().is_input_handled():
			active_consumed += 1
		var up := InputEventKey.new()
		up.keycode = code
		up.physical_keycode = code
		up.pressed = false
		Input.parse_input_event(up)
		await get_tree().process_frame
	_check("BUG.18 起身后输入事件恢复正常放行",
		active_consumed == 0, "consumed=%d" % active_consumed)


func _test_external_state_assignment() -> void:
	_down_target()
	var med := _target.get_medical_state()
	var hp_before := _target.health_ratio()
	med.set("body_state", PlayerMedicalState.BodyState.ACTIVE)
	med.set("rescue_progress", 1.0)
	med.set("rescue_mode", PlayerMedicalState.RescueMode.AED)
	med.set("stabilized", true)
	_check("BUG.18 外部直接赋值不能改写倒地事务状态",
		med.is_downed() and int(med.body_state) == PlayerMedicalState.BodyState.DOWNED
			and not _target.is_dead() and is_equal_approx(_target.health_ratio(), hp_before)
			and not med.is_stabilized() and not med.has_rescuer()
			and is_equal_approx(med.remaining(), RescueTuning.DOWNED_TIME),
		"state=%d stabilized=%s left=%.2f" % [int(med.body_state),
			str(med.is_stabilized()), med.remaining()])
	med.set("body_state", PlayerMedicalState.BodyState.ACTIVE)
	med.set("rescue_progress", 1.0)
	med.set("rescue_mode", PlayerMedicalState.RescueMode.AED)
	med.set("stabilized", true)
	_check("BUG.18 重复 Object.set 仍不能绕过状态机",
		med.is_downed() and _target.is_downed()
			and not med.is_stabilized() and not _target.is_dead(),
		"state=%d" % int(med.body_state))


func _test_state_view_compatibility() -> void:
	var med := _target.get_medical_state()
	med.downed_remaining = 12.5
	med.set_stabilized(true)
	var compat := int(med.body_state) == int(med.get("body_state")) \
		and is_equal_approx(float(med.rescue_progress), float(med.get("rescue_progress"))) \
		and int(med.rescue_mode) == int(med.get("rescue_mode")) \
		and bool(med.stabilized) == bool(med.get("stabilized")) \
		and is_equal_approx(med.remaining(), float(med.get("downed_remaining")))
	med.set_stabilized(false)
	_check("BUG.18 旧字段读写与 _get/_set 兼容",
		compat,
		"state=%d progress=%.2f left=%.2f" % [int(med.body_state),
			float(med.rescue_progress), med.remaining()])


## 线上复现序列：连按 / 快速切枪 / E / X / 翻滚 / 快捷栏 / ESC / 重连快照，
## 逐帧检查 0 开火、0 位移、状态与姿态一致；三组连续重复模拟按键抖动。
func _test_online_chaos_sequence() -> void:
	_down_target()
	var start := _target.global_position
	var bullets_before := get_tree().get_nodes_in_group("bullets").size()
	var max_bullets := bullets_before
	var moved := 0.0
	var state_ok := true
	var pose_ok := true
	var input_ok := true
	var panels_ok := true
	var snapshot_ok := true
	var keys := [KEY_E, KEY_X, KEY_R, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5,
		KEY_6, KEY_7, KEY_SPACE, KEY_V, KEY_ESCAPE, KEY_W]
	_target.set_physics_process(true)
	for round_i in 3:
		for code in keys:
			var down := InputEventKey.new()
			down.keycode = code
			down.physical_keycode = code
			down.pressed = true
			Input.parse_input_event(down)
			_target._input(down)
			await get_tree().physics_frame
			var up := InputEventKey.new()
			up.keycode = code
			up.physical_keycode = code
			up.pressed = false
			Input.parse_input_event(up)
			# 快速切枪 + E/X + 翻滚 + 快捷栏 + ESC：同时塞进权威按键位。
			var inp := PlayerNetInput.new()
			inp.apply(Vector2(1.0, -1.0), Vector3.FORWARD, _chaos_buttons(),
				_target.is_downed())
			_target.set_net_input(inp)
			_target._weapon_tick(1.0 / 60.0)
			max_bullets = maxi(max_bullets, get_tree().get_nodes_in_group("bullets").size())
			var flat := Vector2(_target.global_position.x - start.x,
				_target.global_position.z - start.z).length()
			moved = maxf(moved, flat)
			state_ok = state_ok and _target.is_downed() \
				and int(_target.get_medical_state().body_state) == PlayerMedicalState.BodyState.DOWNED
			pose_ok = pose_ok and absf((_target.get_node("ModelPivot") as Node3D).rotation.x) > 0.1
			input_ok = input_ok and inp.held == 0 and is_zero_approx(inp.move.length()) \
				and not _target._pressed("fire") and is_zero_approx(_target._move_vec().length())
			panels_ok = panels_ok and PlayerMedicalLock.is_locked()
			# 重连 / 权威快照与面板关闭都不能单独把 DOWNED 写成 ACTIVE。
			var fake := _target.get_medical_snapshot()
			fake[0] = PlayerMedicalState.BodyState.ACTIVE
			_target.net_apply_medical(fake, true)
			_target.on_revived_pose()
			_target.get_medical_state().reset_after_respawn()
			PlayerMedicalLock.close_standing_panels()
			snapshot_ok = snapshot_ok and _target.is_downed() \
				and _target.get_medical_state().is_downed()
			_target.set_net_input(null)
		_target.net_respawn(start)
		_target.get_attributes().hit(9999.0)
	_target.set_physics_process(false)
	_check("BUG-118/120 线上乱按序列 0 次倒地开火",
		max_bullets == bullets_before,
		"bullets=%d→%d" % [bullets_before, max_bullets])
	_check("BUG-118/120 线上乱按序列 0 次倒地位移",
		is_zero_approx(moved), "moved=%.3f" % moved)
	_check("BUG-118/120 连按/切枪/E/X/翻滚/快捷栏/ESC 后仍 DOWNED",
		state_ok and input_ok and snapshot_ok and panels_ok,
		"state=%s input=%s snapshot=%s panels=%s" % [str(state_ok),
			str(input_ok), str(snapshot_ok), str(panels_ok)])
	_check("BUG-118/120 状态与倒地姿态始终一致",
		pose_ok and absf((_target.get_node("ModelPivot") as Node3D).rotation.x) > 0.1,
		"pose=%s" % str(pose_ok))
	_reset_player(_target, Vector3.ZERO)


## 人为注回旧 apply_snapshot 越权：用纯函数算子把 DOWNED 写成 ACTIVE，
## 新断言必须能把这个结果判成 FAIL（负对照不写入产品状态机）。
func _test_old_snapshot_injection() -> void:
	_down_target()
	var before := _target.get_medical_snapshot()
	var clean_check := _assert_downed_mirror_still_closed(_target, before)
	# 纯函数模拟注回旧 apply_snapshot，并把越权结果写进临时镜像；这条新回归
	# 判据对修复版快照是 PASS、对旧越权结果必须 FAIL。真实状态机随后复原。
	var injected := _old_snapshot_apply_simulation(before, true)
	_target.net_apply_medical(injected, false)
	var injected_check := _assert_downed_mirror_still_closed(_target, injected)
	# 正式修复的权威路径也必须拒绝同一份伪造包。
	_target.net_apply_medical(injected, true)
	var authoritative_check := _assert_downed_mirror_still_closed(_target,
		_target.get_medical_snapshot())
	_check("BUG-120 旧 apply_snapshot 越权注回时新断言判 FAIL",
		clean_check and not injected_check and authoritative_check \
			and _target.is_downed() and int(injected[0]) == PlayerMedicalState.BodyState.ACTIVE,
		"clean=%s injected=%s authority=%s state=%d" % [str(clean_check),
			str(injected_check), str(authoritative_check),
			int(_target.get_medical_snapshot()[0])])
	_reset_player(_target, Vector3.ZERO)


func _old_snapshot_apply_simulation(snap: Array, authority: bool) -> Array:
	var out := snap.duplicate(true)
	if authority and int(out[0]) == PlayerMedicalState.BodyState.DOWNED:
		out[0] = PlayerMedicalState.BodyState.ACTIVE
	return out


func _assert_downed_mirror_still_closed(p: Player, snap: Array) -> bool:
	# 正式修复下真实 apply_snapshot 必须拒掉越权；负对照算子返回 ACTIVE 时，
	# 这条回归判据正是 FAIL，证明以后有人注回旧漏洞不会悄悄全绿。
	return int(snap[0]) == PlayerMedicalState.BodyState.DOWNED and p.is_downed()


## 倒地表现最容易犯的错就是把整只模型压进地形。这里直接收集可见网格的
## 世界包围盒，确保姿态旋转后仍有实体在地面以上，而不是只断言状态机字段。
func _model_bounds(p: Player) -> Dictionary:
	var top := -1e9
	var bottom := 1e9
	var found := false
	var pivot := p.get_node_or_null("ModelPivot") as Node3D
	if pivot == null:
		return {}
	var stack: Array[Node] = [pivot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null and mi.is_visible_in_tree():
				var box := mi.global_transform * mi.get_aabb()
				top = maxf(top, box.end.y)
				bottom = minf(bottom, box.position.y)
				found = true
		for c in n.get_children():
			stack.append(c)
	return {"max_y": top, "min_y": bottom} if found else {}
