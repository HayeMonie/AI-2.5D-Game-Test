extends Node3D
## BUG.58 倒地后主动死亡 → 复活点复活：单机常驻断言。
##
## 与 rescue_test.gd（BUG.18 乱按越权）、bug45_finish_hit_probe.gd（BUG.45 补杀
## 收敛）分工：这里只验「DOWNED 期间长按 T」这一条新出口 ——
## 输入位放行、短按防误触、权威裁决、完整 DEAD 链、长按不连发、扶起打断。
##
## 用法：
##   godot...console.exe --headless --path <工程> \
##     res://games/duckov/tools/bug58_give_up_test.tscn
## 产物：stdout 的 [bug58] 断言=N 失败=M（run_ci 的 _scene_verdict 认这一行）

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const CHAOS_ACTIONS: Array[String] = [
	"fire", "ads", "reload", "interact", "rescue_aed", "dodge", "sprint",
	"vehicle_repair", "vehicle_core", "medevac_load", "vehicle_hitch",
	"holster", "team_logi", "quick_1",
]

var _checks := 0
var _fails: Array[String] = []
var _p: Player = null


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_world()
	_p = _spawn_player()
	_test_bit_and_lock()
	_test_input_channel()
	_test_short_press()
	_test_long_press_full_chain()
	_test_no_repeat_and_second_cycle()
	_test_revive_interruption()
	_test_network_intent_bit()
	_report()
	get_tree().quit(0 if _fails.is_empty() else 1)


func _build_world() -> void:
	var floor := StaticBody3D.new()
	floor.collision_layer = 1
	floor.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.5, 30.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.25, 0.0)
	floor.add_child(cs)
	add_child(floor)


func _spawn_player() -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.stock_vehicle_supplies = false
	# 不落尸体：本用例只验状态迁移与复活链，不让掉落物污染后续断言。
	p.keep_equipment_on_death = true
	p.downed_enabled = true
	p.net_id = 58
	p.position = Vector3.ZERO
	add_child(p)
	p.add_to_group(NetDefs.GROUP_LOCAL)
	p.add_to_group(NetDefs.GROUP_AVATAR)
	# 手动推进 _tick_give_up，避免帧循环把倒计时 / 长按计时一起带走。
	p.set_process(false)
	p.set_physics_process(false)
	var med := p.get_medical_state()
	if med != null:
		med.set_process(false)
	return p


func _down(p: Player) -> void:
	var attrs := p.get_attributes()
	if attrs != null and attrs.health != null:
		attrs.health.set_downed(false)
		attrs.revive()
	var med := p.get_medical_state()
	if med != null:
		med.begin_player_respawn()
		med.reset_after_respawn()
	p.set("_give_up_hold", 0.0)
	p.set("_give_up_fired", false)
	p.set("_give_up_need_release", false)
	p.set_net_input(null)
	p.global_position = Vector3.ZERO
	if attrs != null:
		attrs.hit(9999.0)


func _chaos() -> int:
	var bits := 0
	for action in CHAOS_ACTIONS:
		bits |= int(NetDefs.ACTION_BITS[action])
	return bits


func _check(ok: bool, label: String, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(label + (" | " + detail if detail != "" else ""))
	print("[bug58] %s %s%s" % ["PASS" if ok else "FAIL", label,
		"" if detail == "" else " | " + detail])


# ---------------------------------------------------------------- 1. 位与锁
func _test_bit_and_lock() -> void:
	_check(NetDefs.BTN_GIVE_UP == (1 << 29)
		and int(NetDefs.ACTION_BITS.get("give_up_death", -1)) == NetDefs.BTN_GIVE_UP,
		"BUG.58 主动死亡位独立且已登记")
	_check((int(NetDefs.BTN_LOCAL_ONLY) & NetDefs.BTN_GIVE_UP) != 0,
		"BUG.58 puppet 重放剥掉主动死亡位")
	_check(PlayerMedicalLock.DOWNED_ALLOWED_BUTTONS == NetDefs.BTN_GIVE_UP,
		"BUG.58 倒地唯一放行位")
	_down(_p)
	_check(PlayerMedicalLock.filter_buttons(_p, _chaos()) == 0,
		"BUG.18 不回归：倒地乱按动作位仍全清")
	_check(PlayerMedicalLock.filter_buttons(_p,
		_chaos() | NetDefs.BTN_GIVE_UP) == NetDefs.BTN_GIVE_UP,
		"BUG.58 只放行主动死亡意图位")


# ---------------------------------------------------------------- 2. 输入通道
func _test_input_channel() -> void:
	var inp := PlayerNetInput.new()
	for action in CHAOS_ACTIONS:
		Input.action_press(action)
	Input.action_press("give_up_death")
	inp.poll(Vector3.FORWARD, false, false, true)
	_check(inp.held == NetDefs.BTN_GIVE_UP,
		"BUG.58 本机轮询只上报主动死亡位", "held=%d" % inp.held)
	inp.apply(Vector2(1.0, -1.0), Vector3.FORWARD,
		_chaos() | NetDefs.BTN_GIVE_UP, true)
	_check(inp.held == NetDefs.BTN_GIVE_UP,
		"BUG.58 权威 apply 只保留主动死亡位", "held=%d" % inp.held)
	_check(is_zero_approx(inp.move.length()),
		"BUG.58 权威 apply 仍清零位移")
	for action in CHAOS_ACTIONS:
		Input.action_release(action)
	Input.action_release("give_up_death")


# ---------------------------------------------------------------- 3. 防误触
func _test_short_press() -> void:
	_down(_p)
	Input.action_press("give_up_death")
	for _i in 10:
		_p._tick_give_up(0.05)
	var med := _p.get_medical_state()
	_check(med.is_downed() and not med.is_dead(),
		"BUG.58 短按（0.5s）不触发死亡", "hold=%.2f" % float(_p.get("_give_up_hold")))
	_check(_p.give_up_progress() > 0.0 and _p.give_up_progress() < 1.0,
		"BUG.58 确认进度可读且未满", "p=%.2f" % _p.give_up_progress())
	Input.action_release("give_up_death")
	_p._tick_give_up(0.05)
	_check(is_zero_approx(_p.give_up_progress()),
		"BUG.58 松键立即清零确认进度")


# ---------------------------------------------------------------- 4. 完整死亡链
func _test_long_press_full_chain() -> void:
	_down(_p)
	Input.action_press("give_up_death")
	var guard := 0
	while _p.get_medical_state().is_downed() and guard < 80:
		_p._tick_give_up(0.05)
		guard += 1
	var med := _p.get_medical_state()
	_check(bool(_p.get("_give_up_fired")),
		"BUG.58 长按达到阈值触发权威裁决", "frames=%d" % guard)
	_check(med.is_active(),
		"BUG.58 走完整 DEAD 链并落地复活", "state=%d" % int(med.body_state))
	_check(_p.health_ratio() > 0.99,
		"BUG.58 复活后血量恢复", "hp=%.2f" % _p.health_ratio())
	_check(not _p.is_downed() and not _p.is_dead(),
		"BUG.58 复活后不再是 DOWNED / DEAD")
	_check(_p.global_position.is_finite(),
		"BUG.58 复活点为有限坐标", "pos=%s" % str(_p.global_position))


# ---------------------------------------------------------------- 5. 不连发 / 可复用
func _test_no_repeat_and_second_cycle() -> void:
	# 上一用例长按未松：need_release 闩必须挡住第二次死亡。
	for _i in 80:
		_p._tick_give_up(0.05)
	_check(bool(_p.get("_give_up_need_release"))
		and _p.get_medical_state().is_active()
		and is_zero_approx(_p.give_up_progress()),
		"BUG.58 长按不放 0 次重复死亡")
	Input.action_release("give_up_death")
	_p._tick_give_up(0.05)
	_down(_p)
	Input.action_press("give_up_death")
	var guard := 0
	while _p.get_medical_state().is_downed() and guard < 80:
		_p._tick_give_up(0.05)
		guard += 1
	_check(_p.get_medical_state().is_active() and bool(_p.get("_give_up_fired")),
		"BUG.58 松键再按可再次走完整链", "frames=%d" % guard)
	Input.action_release("give_up_death")
	_p._tick_give_up(0.05)


# ---------------------------------------------------------------- 6. 扶起打断
func _test_revive_interruption() -> void:
	_down(_p)
	Input.action_press("give_up_death")
	for _i in 16:
		_p._tick_give_up(0.05)
	var before := _p.give_up_progress()
	var med := _p.get_medical_state()
	med.begin_player_respawn()
	med.reset_after_respawn()
	_p._tick_give_up(0.05)
	_check(before > 0.0 and is_zero_approx(_p.give_up_progress())
		and med.is_active(),
		"BUG.58 扶起 / 复活打断确认进度", "before=%.2f" % before)
	Input.action_release("give_up_death")
	_p._tick_give_up(0.05)


# ---------------------------------------------------------------- 7. PROXY 网络位
func _test_network_intent_bit() -> void:
	_down(_p)
	var inp := PlayerNetInput.new()
	_p.set_net_input(inp)
	# 真实键盘已松开：PROXY 侧只能从服务器转发的输入位读到意图。
	inp.apply(Vector2.ZERO, Vector3.FORWARD,
		_chaos() | NetDefs.BTN_GIVE_UP, true)
	var guard := 0
	while _p.get_medical_state().is_downed() and guard < 80:
		_p._tick_give_up(0.05)
		guard += 1
	_check(_p.get_medical_state().is_active() and bool(_p.get("_give_up_fired")),
		"BUG.58 PROXY 网络输入位可独立裁决", "frames=%d" % guard)
	_p.set_net_input(null)


func _report() -> void:
	for f in _fails:
		print("[bug58] FAILED " + f)
	print("[bug58] 断言=%d 失败=%d" % [_checks, _fails.size()])
