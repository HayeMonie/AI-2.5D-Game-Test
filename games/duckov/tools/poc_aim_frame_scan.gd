extends Node3D
## 扫描 Aim/Idle clip 全帧，找左手最贴 weapon_r（双手握枪）的帧。
## 数据驱动选择 ADS/idle 的定格帧，不再靠缩略图猜。

const CLIPS := [
	"AS_Player_Female_Aim_AssaultRifle",
	"AS_Player_Female_Idle_AssaultRifle",
	"AS_Player_Female_Idle_Rifle_Hip_AssaultRifle",
	"AS_Player_Female_WalkFwd_Aim_AssaultRifle",
]

func _ready() -> void:
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	add_child(model)
	var sk: Skeleton3D = null
	for c in model.get_children():
		if c is Skeleton3D:
			sk = c
			break
	if sk == null:
		print("SCAN no skeleton")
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
	for clip_name in CLIPS:
		var anim: Animation = bank.call("get_animation", clip_name)
		if anim == null:
			continue
		lib.add_animation("probe", anim)
		var step := 3.0 / 30.0
		var best_l := 999.0
		var best_l_t := 0.0
		var best_both := 999.0
		var best_both_t := 0.0
		var t := 0.0
		while t <= anim.length + 0.001:
			ap.play("probe", -1, 1.0)
			ap.seek(t, true)
			await get_tree().process_frame
			var wp: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
			var hp: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
			var lp: Vector3 = sk.to_global(sk.get_bone_global_pose(hl).origin)
			var dl := lp.distance_to(wp)
			var both := dl + hp.distance_to(wp) + hp.distance_to(lp)
			if dl < best_l:
				best_l = dl
				best_l_t = t
			if both < best_both:
				best_both = both
				best_both_t = t
			t += step
		print("SCAN %-34s len=%.2f bestL=%.3f@t=%.2f bestBoth=%.3f@t=%.2f" % [
			clip_name.substr(clip_name.find("_Female_") + 8), anim.length,
			best_l, best_l_t, best_both, best_both_t])
	print("SCAN DONE")
	get_tree().quit(0)
