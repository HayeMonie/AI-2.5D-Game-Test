extends Node3D
## v11 验证：静止 HYBRIDF 动画的双手握枪质量必须等同 WalkFwd_Aim（用户认可的正确姿势），
## 且下半身必须来自 Idle_None（站立不摆臂）。

const OK_WALK_BOTH: float = 0.442   # WalkFwd_Aim 的 bestBoth（左手+右手+双手间距）
const TOL: float = 0.06

func _ready() -> void:
	var passed := 0
	var failed := 0
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	add_child(model)
	var sk: Skeleton3D = null
	for c in model.get_children():
		if c is Skeleton3D:
			sk = c
			break
	if sk == null:
		print("HYIDLE fail: no skeleton")
		get_tree().quit(1)
		return
	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	add_child(bank)
	await get_tree().process_frame

	var ap := AnimationPlayer.new()
	model.add_child(ap)
	var lib := AnimationLibrary.new()
	ap.add_animation_library("", lib)
	var wr := sk.find_bone("weapon_r")
	var hr := sk.find_bone("hand_r")
	var hl := sk.find_bone("hand_l")

	# 合成 HYBRIDF：上半身 WalkFwd_Aim（冻结握枪帧），下半身 Idle_None
	var hybrid_name := "HYBRIDF:AS_Player_Female_WalkFwd_Aim_AssaultRifle|AS_Player_Female_Idle_None"
	var anim: Animation = bank.call("get_hybrid_animation",
		"AS_Player_Female_WalkFwd_Aim_AssaultRifle", "AS_Player_Female_Idle_None", hybrid_name, true) as Animation
	if anim == null:
		print("HYIDLE fail: hybrid null")
		get_tree().quit(1)
		return
	lib.add_animation("hy", anim)

	# 测多个时间点，双手应始终贴枪（冻结）
	var worst := 0.0
	for t in [0.0, 0.3, 0.6, 0.9]:
		ap.play("hy", -1, 1.0)
		ap.seek(t, true)
		await get_tree().process_frame
		var wp: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
		var hp: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
		var lp: Vector3 = sk.to_global(sk.get_bone_global_pose(hl).origin)
		var both := lp.distance_to(wp) + hp.distance_to(wp) + hp.distance_to(lp)
		worst = maxf(worst, both)
		print("HYIDLE t=%.2f both=%.3f (walk ref %.3f)" % [t, both, OK_WALK_BOTH])
	if worst <= OK_WALK_BOTH + TOL:
		passed += 1
		print("HYIDLE PASS grip both=%.3f <= %.3f" % [worst, OK_WALK_BOTH + TOL])
	else:
		failed += 1
		print("HYIDLE FAIL grip both=%.3f > %.3f" % [worst, OK_WALK_BOTH + TOL])

	# 冻结验证：不同时间点双手位置应几乎不变（上半身没有摆臂）
	ap.seek(0.0, true)
	await get_tree().process_frame
	var wp0: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
	var hp0: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
	ap.seek(0.6, true)
	await get_tree().process_frame
	var wp1: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
	var hp1: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
	var drift := wp0.distance_to(wp1) + hp0.distance_to(hp1)
	if drift < 0.02:
		passed += 1
		print("HYIDLE PASS frozen drift=%.4f" % drift)
	else:
		failed += 1
		print("HYIDLE FAIL frozen drift=%.4f" % drift)

	print("HYIDLE RESULT pass=%d fail=%d" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)
