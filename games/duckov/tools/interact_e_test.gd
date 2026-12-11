extends Node
## E 交互回归：P 手册无论用 P/F1/Esc 还是面板上的「关闭」按钮收起，
## 都必须恢复世界；之后物理 E 还要能打开商人面板、能上车。
##
## 用法：
##   godot --headless --path <repo> res://games/duckov/tools/interact_e_test.tscn

const MAIN := preload("res://games/duckov/scenes/main.tscn")

var _n := 0
var _bad := 0
var _stage := "boot"
var _elapsed := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var game := MAIN.instantiate()
	add_child(game)
	_stage = "等待主场景"
	for _i in 120:
		await get_tree().physics_frame
	_stage = "主场景就绪"
	var mgr := game.get_node_or_null("TutorialManager") as TutorialManager
	var p := get_tree().get_first_node_in_group("player") as Player
	var vm := game.get_node_or_null("VehicleManager") as VehicleManager
	_check(mgr != null and p != null and vm != null, "主场景就绪")
	if mgr == null or p == null or vm == null:
		_finish()
		return

	var help: TutorialHelp = mgr._help
	_check(help != null, "P 手册已创建")
	if help != null:
		# 面板上的「关闭 / 重看本页」按钮直接走 close_manual()，不经过
		# TutorialManager._close_manual()；这里复现那条路径。
		mgr._open_manual()
		_check(get_tree().paused, "单机打开手册暂停世界")
		help.close_manual()
		_check(not get_tree().paused, "面板关闭后恢复世界")
		_check(not p.is_manual_locked(), "面板关闭后释放玩家输入")

	# 商人：传送到柜台前，按物理 E 打开交易面板。
	var opened := false
	var merchants := get_tree().get_nodes_in_group("shop_site")
	for i in mini(merchants.size(), 6):
		_stage = "商人 %d" % i
		var m := merchants[i] as ShopMerchant
		if m == null:
			continue
		GmPanel.teleport_to(p, Vector2(m.global_position.x + 2.0,
			m.global_position.z + 2.0))
		await _sec(0.5)
		await _tap_e()
		if TraderPanel.is_open:
			opened = true
			break
	_check(opened, "按 E 打开商人面板")
	if TraderPanel.current != null:
		TraderPanel.current.close()
	# 面板 close() 会走一次 deferred 收尾；等它完全收起再发物理 E，
	# 否则这一下会被正在关闭的 UI 吃掉，误判成"上不了车"。
	await _sec(0.3)

	# 载具：挪到空地召一辆车，物理 E 应进司机位。
	_stage = "载具"
	GmPanel.teleport_to(p, Vector2(300.0, -100.0))
	await _sec(0.4)
	var v := vm.spawn("vehicle_sedan", p.global_position + Vector3(1.6, 0.0, 0.0))
	_check(v != null, "召出测试载具")
	await get_tree().physics_frame
	await get_tree().physics_frame
	await _tap_e()
	_check(p.is_riding(), "按 E 上车")
	vm.despawn_all()
	_finish()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed > 45.0:
		print("[interact-e] TIMEOUT stage=%s paused=%s elapsed=%.1f" % [
			_stage, str(get_tree().paused), _elapsed])
		_finish(2)


func _check(cond: bool, what: String) -> void:
	_n += 1
	if cond:
		print("[interact-e] PASS %s" % what)
	else:
		_bad += 1
		print("[interact-e] FAIL %s" % what)


func _sec(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## 物理按键 E 按下并保持两个物理帧，再松开：走 InputMap → NetService.poll →
## PlayerNetInput 的完整边沿，和玩家真实按键一致。
func _tap_e() -> void:
	var down := InputEventKey.new()
	down.pressed = true
	down.keycode = KEY_E
	down.physical_keycode = KEY_E
	Input.parse_input_event(down)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var up := InputEventKey.new()
	up.pressed = false
	up.keycode = KEY_E
	up.physical_keycode = KEY_E
	Input.parse_input_event(up)
	await get_tree().physics_frame


func _finish(code := -1) -> void:
	print("[interact-e] PASS=%d FAIL=%d" % [_n, _bad])
	get_tree().quit((0 if _bad == 0 else 1) if code < 0 else code)
