extends Node
## TUT.7 验收与回归（TU-23）：headless 跑，
##   godot --headless --path <repo> res://games/duckov/tools/tutorial_test.tscn
## 覆盖：步骤表完整性 / 文案 key（zh+en）/ 存档读写 / 推进 / 跳过 / 重放 /
## 死亡不清档 / 触发器强制断言。全绿退出 0，任何断言失败退出 1。

const TAG := "[tutorial-test]"

var _pass := 0
var _fail := 0
var _mgr: TutorialManager = null


func _ready() -> void:
	# 手册暂停测试会把 SceneTree 暂停；测试节点必须继续跑才能断言并退出。
	process_mode = Node.PROCESS_MODE_ALWAYS
	_test_table()
	_test_text()
	_test_help_pages()
	_test_save()
	_test_flow()
	if _mgr != null:
		_mgr.free()
		_mgr = null
	print("%s PASS=%d FAIL=%d" % [TAG, _pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		push_error("%s FAIL: %s" % [TAG, what])
		print("%s FAIL: %s" % [TAG, what])


func _test_table() -> void:
	var t := load("res://games/duckov/data/tutorial/steps.tres") as TutorialSteps
	_check(t != null, "steps.tres 可加载")
	if t == null:
		return
	_check(t.count() >= 30, "步骤数量 >= 30（实际 %d）" % t.count())
	var ids: Dictionary = {}
	var phases: Dictionary = {}
	var est := 0.0
	for s in t.steps:
		var id := str(s.get("id", ""))
		_check(id != "" and not ids.has(id), "步骤 id 唯一且非空：%s" % id)
		ids[id] = true
		phases[str(s.get("phase", ""))] = true
		_check(str(s.get("text", "")).begins_with("TUT_"), "%s 文案走 Loc key" % id)
		var d: Dictionary = s.get("done", {})
		_check(d.has("kind"), "%s 有完成判定" % id)
		est += float(s.get("est_sec", 0))
	_check(phases.has("start") and phases.has("basics") and phases.has("combat")
		and phases.has("loot") and phases.has("items") and phases.has("loop")
		and phases.has("world") and phases.has("growth") and phases.has("finale"),
		"9 个教学阶段齐全")
	_check(est <= 900.0, "预计总时长 ≤15 分钟（实际 %.1f 分钟）" % (est / 60.0))


func _test_text() -> void:
	TutorialText.ensure()
	var keys := TutorialText.keys()
	_check(keys.size() >= 40, "教学 key 数量充足（实际 %d）" % keys.size())
	var missing := 0
	var no_en := 0
	for k in keys:
		if not Loc.has(str(k)):
			missing += 1
		if TutorialText.en(str(k)) == "":
			no_en += 1
	_check(missing == 0, "全部教学 key 并入 Loc（缺 %d）" % missing)
	_check(no_en == 0, "全部教学 key 有英文（缺 %d）" % no_en)


func _test_help_pages() -> void:
	ManualText.ensure()
	_check(ManualPages.count() == 10, "P 手册 10 页")
	var keys := ManualPages.all_text_keys()
	var missing := 0
	var no_en := 0
	for key in keys:
		var k := str(key)
		if not Loc.has(k):
			missing += 1
		if ManualText.en(k) == "":
			no_en += 1
	_check(missing == 0, "手册全部 key 并入 Loc（缺 %d）" % missing)
	_check(no_en == 0, "手册全部 key 有英文（缺 %d）" % no_en)
	_check(InputMap.has_action("manual"), "manual 输入动作存在")
	var has_p := false
	for ev in InputMap.action_get_events("manual"):
		if ev is InputEventKey and int((ev as InputEventKey).physical_keycode) == KEY_P:
			has_p = true
	_check(has_p, "manual 默认绑定 P")


func _test_save() -> void:
	var probe: Array[String] = ["tut_a", "tut_b"]
	TutorialSave.save_completed(probe)
	var back := TutorialSave.load_completed()
	_check(back.size() == 2 and back[0] == "tut_a" and back[1] == "tut_b",
		"教学进度存档往返一致")
	TutorialSave.mark_seen()
	_check(TutorialSave.is_seen(), "seen 标记可写可读")
	TutorialSave.reset()
	_check(TutorialSave.load_completed().is_empty() and not TutorialSave.is_seen(),
		"reset 清空进度与 seen")


func _test_flow() -> void:
	var mgr := TutorialManager.new()
	add_child(mgr)
	_mgr = mgr
	mgr.setup(null, true)
	_test_manual_panel(mgr)
	_check(mgr.is_running() and mgr.active_id() == "tut_welcome",
		"强制模式从第一步开始")
	# continue 两步：欢迎 → 目标
	mgr.continue_step()
	mgr.continue_step()
	_check(mgr.active_id() == "tut_move", "继续按钮推进到移动教学")
	# 事件判定：跳到射击步，命中 3 次完成
	mgr.force_step("tut_fire")
	for i in 3:
		TutorialBus.fire("bullet_hit", {"target": Node.new()})
	_check(mgr.active_id() == "tut_ads", "bullet_hit×3 完成射击步")
	# 玩家被弹不算命中：tut_ads 需要开镜 1 秒，事件打不进去
	TutorialBus.fire("bullet_hit", {"target": Player.new()})
	_check(mgr.active_id() == "tut_ads", "玩家被弹不推进 ADS 步")
	# 搜刮
	mgr.force_step("tut_loot")
	TutorialBus.fire("search", {"box": "container_paper_box"})
	_check(mgr.active_id() == "tut_doors", "search 事件完成搜刮步")
	# 购买
	mgr.force_step("tut_shop")
	TutorialBus.fire("shop_buy", {"item": "med_bandage", "n": 1})
	_check(mgr.active_id() == "tut_quest", "shop_buy 完成购买步")
	# 天气：见过两种完成
	mgr.force_step("tut_weather")
	mgr._on_weather_changed("rain")
	mgr._on_weather_changed("fog")
	_check(mgr.active_id() == "tut_drive", "weather_seen×2 完成天气步")
	# 死亡暂停：不清进度，继续后停留在原步骤
	var before := mgr.active_id()
	mgr._on_player_died(null)
	_check(mgr.is_running(), "死亡后教学仍在进行（进度不清）")
	mgr.continue_step()
	_check(mgr.active_id() == before, "死亡暂停从当前步骤继续")
	# 跳过
	mgr.skip_current()
	_check(mgr.active_id() != before or mgr.active_id() == "tut_refuel",
		"跳过后推进到下一步")
	# 核心送达：GM 强制事件
	mgr.force_step("tut_core")
	TutorialBus.fire("core_deliver", {})
	_check(mgr.active_id() != "tut_core", "core_deliver 完成核心循环步")
	# 重放
	mgr.reset_all()
	_check(mgr.active_id() == "tut_welcome" and mgr.is_running(), "重放回到第一步")
	_check(TutorialSave.load_completed().is_empty(), "重放清掉存档进度")
	mgr._finish()
	_check(not mgr.is_running(), "完成后教学停机")


func _test_manual_panel(mgr: TutorialManager) -> void:
	var help: TutorialHelp = mgr._help
	_check(help != null, "P 手册面板已创建")
	if help == null:
		return
	_check(help.page_count() == 10, "手册页数为 10")
	help.open("combat", false)
	_check(help.is_open and help.current_page_id() == "combat", "手册按 id 打开战斗页")
	_check(UiGuard.manual_open() and UiGuard.mouse_taken(), "手册占住 UI 与鼠标")
	help._select_page(7)
	_check(help.current_page_id() == "logistics", "手册可翻到后勤页")
	var right := InputEventKey.new()
	right.pressed = true
	right.keycode = KEY_RIGHT
	right.physical_keycode = KEY_RIGHT
	help._unhandled_key_input(right)
	_check(help.current_page_id() == "quests", "右方向键翻到下一页")
	help.close_manual()
	_check(not help.is_open and not UiGuard.manual_open(), "手册关闭后释放 UI")
	# P 键打开 / F1 关闭；单机暂停后测试节点仍能继续断言。
	var p_event := InputEventKey.new()
	p_event.pressed = true
	p_event.keycode = KEY_P
	p_event.physical_keycode = KEY_P
	mgr._unhandled_key_input(p_event)
	_check(help.is_open and get_tree().paused, "P 键打开手册并暂停世界")
	var f1_event := InputEventKey.new()
	f1_event.pressed = true
	f1_event.keycode = KEY_F1
	f1_event.physical_keycode = KEY_F1
	mgr._unhandled_key_input(f1_event)
	_check(not help.is_open and not get_tree().paused, "F1 关闭手册并恢复世界")
	# Esc 也能关闭，覆盖暂停状态下的输入路径。
	mgr._unhandled_key_input(p_event)
	var esc_event := InputEventKey.new()
	esc_event.pressed = true
	esc_event.keycode = KEY_ESCAPE
	esc_event.physical_keycode = KEY_ESCAPE
	mgr._unhandled_key_input(esc_event)
	_check(not help.is_open and not get_tree().paused, "Esc 关闭手册并恢复世界")
	# 面板自己的关闭按钮直接调 close_manual()，也要能恢复单机暂停。
	mgr._open_manual()
	help.close_manual()
	_check(not help.is_open and not get_tree().paused, "面板关闭按钮恢复单机世界")
	var sess := get_node_or_null("/root/NetSession")
	var old_state := int(sess.get("state")) if sess != null else 0
	if sess != null:
		sess.set("state", 1)  # HOSTING：联机分支
	mgr._open_manual()
	_check(help.is_open and not get_tree().paused, "联机打开手册不暂停世界")
	mgr._close_manual()
	if sess != null:
		sess.set("state", old_state)
	var p := Player.new()
	p.set_manual_lock(true)
	_check(p.is_manual_locked(), "玩家手册输入锁可开启")
	p.set_manual_lock(false)
	_check(not p.is_manual_locked(), "玩家手册输入锁可释放")
	p.free()
