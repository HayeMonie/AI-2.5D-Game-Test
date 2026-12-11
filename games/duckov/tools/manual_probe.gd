extends Node
## P 手册和真实主场景的集成探针：
##   godot --headless --path <repo> res://games/duckov/tools/manual_probe.tscn
## 检查 P 打开 / 单机暂停 / 玩家输入锁 / F1 关闭恢复。

const MAIN := preload("res://games/duckov/scenes/main.tscn")

var _fail := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var game := MAIN.instantiate()
	add_child(game)
	for _i in 120:
		await get_tree().physics_frame
	var mgr := game.get_node_or_null("TutorialManager") as TutorialManager
	var p := get_tree().get_first_node_in_group("player") as Player
	_check(mgr != null, "主场景创建 TutorialManager")
	_check(p != null, "主场景创建 Player")
	if mgr == null or p == null:
		_finish()
		return
	var help: TutorialHelp = mgr._help
	_check(help != null, "主场景创建 P 手册")
	var p_event := InputEventKey.new()
	p_event.pressed = true
	p_event.keycode = KEY_P
	p_event.physical_keycode = KEY_P
	get_viewport().push_input(p_event)
	for _i in 3:
		await get_tree().process_frame
	_check(help.is_open, "P 打开主场景手册")
	_check(get_tree().paused, "单机打开暂停 SceneTree")
	_check(p.is_manual_locked(), "P 手册锁住玩家输入")
	var f1_event := InputEventKey.new()
	f1_event.pressed = true
	f1_event.keycode = KEY_F1
	f1_event.physical_keycode = KEY_F1
	get_viewport().push_input(f1_event)
	for _i in 3:
		await get_tree().process_frame
	_check(not help.is_open, "F1 关闭主场景手册")
	_check(not get_tree().paused, "关闭后恢复 SceneTree")
	_check(not p.is_manual_locked(), "关闭后释放玩家输入")
	_finish()


func _check(cond: bool, what: String) -> void:
	if cond:
		print("[manual-probe] PASS %s" % what)
	else:
		_fail += 1
		print("[manual-probe] FAIL %s" % what)


func _finish() -> void:
	print("[manual-probe] FAIL=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)
