extends SceneTree
## 验证：1) 循环动画 loop_mode=LOOP_LINEAR，一次性=LOOP_NONE
##       2) 冲刺时五点用 Jog 四向（不再是同一个无方向 clip）→ 支持八方向插值

var _fails: Array[String] = []
var _passes := 0

func _log(ok: bool, label: String, detail: String) -> void:
	if ok:
		_passes += 1
		print("LOOPVERIFY PASS %s :: %s" % [label, detail])
	else:
		_fails.append(label)
		print("LOOPVERIFY FAIL %s :: %s" % [label, detail])

func _run() -> void:
	var bank_script := load("res://games/duckov/scripts/palworld_anim_bank.gd")
	var bank = bank_script.new()
	root.add_child(bank)
	await process_frame

	var loop_cases := {
		"AS_Player_Female_Idle_AssaultRifle": true,
		"AS_Player_Female_WalkFwd_Aim_AssaultRifle": true,
		"AS_Player_Female_JogBwd_Aim_AssaultRifle": true,
		"AS_Player_Female_Sprint_AssaultRifle": true,
		"AS_Player_Female_Aim_Handgun": true,
		"AS_Player_Female_Damage": false,
		"AS_Player_Female_DodgeForward": false,
		"AS_Player_Female_Reload_AssaultRifle": false,
		"AS_Player_Female_Draw_AssaultRifle": false,
	}
	for name in loop_cases.keys():
		var anim := bank.call("get_animation", name) as Animation
		if anim == null:
			_log(false, "anim_" + name, "动画加载失败")
			continue
		var is_loop := anim.loop_mode == Animation.LOOP_LINEAR
		_log(is_loop == loop_cases[name], "loop_" + name.replace("AS_Player_Female_", ""),
			"loop_mode=%d expect=%s" % [anim.loop_mode, "LINEAR" if loop_cases[name] else "NONE"])

	# 冲刺四向：映射表在 sprint=true 时应返回 Jog 四向，五点不重复
	var map_script := load("res://games/duckov/scripts/palworld_anim_map.gd")
	var map = map_script.new()
	var names: Array = []
	for c in bank.call("get_clips"):
		names.append(String(c.get("name", "")))
	map.call("configure", names)
	var sprint_loco: Array = map.call("locomotion", 2, true, false, false)
	var unique: Dictionary = {}
	for c in sprint_loco:
		unique[String(c)] = true
	_log(unique.size() >= 4, "sprint_8dir",
		"冲刺五点去重=%d (需>=4才支持八向插值) clips=%s" % [unique.size(), str(sprint_loco)])
	var has_jog_fwd: bool = String(sprint_loco[1]).contains("JogFwd_Aim")
	var has_jog_left: bool = String(sprint_loco[3]).contains("JogLeft_Aim")
	_log(has_jog_fwd and has_jog_left, "sprint_directional",
		"fwd=%s left=%s" % [sprint_loco[1], sprint_loco[3]])

	# 走路四向：也应四向不同
	var walk_loco: Array = map.call("locomotion", 2, false, false, false)
	var wunique: Dictionary = {}
	for c in walk_loco:
		wunique[String(c)] = true
	_log(wunique.size() >= 4, "walk_8dir",
		"走路五点去重=%d clips=%s" % [wunique.size(), str(walk_loco)])

	print("LOOPVERIFY RESULT pass=%d fail=%d" % [_passes, _fails.size()])
	if _fails.size() > 0:
		for f in _fails:
			print("LOOPVERIFY FAILED_LIST " + f)
		quit(1)
	else:
		quit(0)

func _init() -> void:
	call_deferred("_run")
