extends SceneTree
## 要求验证：腰射和 ADS 必须使用不同上半身，四向腿部及收枪混合仍可用。
## 此测试只覆盖动画映射，不代表枪与手的视觉接触通过。

var pass_count := 0
var fail_count := 0

func _init() -> void:
	call_deferred("_run")

func _check(label: String, ok: bool) -> void:
	if ok:
		pass_count += 1
		print("  PASS ", label)
	else:
		fail_count += 1
		print("  FAIL ", label)

func _run() -> void:
	var map_script: GDScript = load("res://games/duckov/scripts/palworld_anim_map.gd") as GDScript
	var map: RefCounted = map_script.new()
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(4):
		await process_frame
	var bank := scene.get_node_or_null("Player/AnimBank")
	var names: Array = []
	for c in bank.call("get_clips"):
		names.append(String(c.get("name", "")))
	map.call("configure", names)

	for sprint in [false, true]:
		var stride := "Jog" if sprint else "Walk"
		var hip: Array = map.call("locomotion", 2, sprint, false, false)
		var ads: Array = map.call("locomotion", 2, sprint, true, false)
		_check("%s hip center uses original Idle" % stride,
			String(hip[0]) == "AS_Player_Female_Idle_AssaultRifle")
		_check("%s ads center uses original Aim" % stride,
			String(ads[0]) == "AS_Player_Female_Aim_AssaultRifle")
		for i in range(1, 5):
			var hc: String = String(hip[i])
			var ac: String = String(ads[i])
			_check("%s dir%d hip keeps directional legs" % [stride, i], hc.contains("Aim_AssaultRifle"))
			_check("%s dir%d ads uses aim upper plus directional legs" % [stride, i], ac.begins_with("HYBRID:AS_Player_Female_Aim_AssaultRifle|") and ac.contains(stride))
			_check("%s dir%d hip/ads upper differs" % [stride, i], hc != ac and not hc.begins_with("HYBRID:"))
	# 收枪态不受影响：仍是 HYBRID + Walk_None
	var hol: Array = map.call("locomotion", 2, false, false, true)
	_check("holstered 4dirs hybrid", hol.size() == 5 and String(hol[1]).begins_with("HYBRID:")
		and String(hol[1]).contains("Walk_None"))

	print("HIPVERIFY RESULT pass=%d fail=%d" % [pass_count, fail_count])
	quit(0 if fail_count == 0 else 1)
