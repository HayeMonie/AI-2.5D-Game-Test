extends Node3D
## 用 Skeleton3D 全局姿态测量各 clip 双手相对 weapon_r 的真实距离（世界空间）。
## 之前的测量直接用 .tracks 局部位移，不可靠 —— 本工具走 Godot 骨骼层级，得到真实世界位置。
## Usage: godot --headless --path <proj> res://games/duckov/tools/poc_global_hand_probe.tscn

const CLIPS := [
	"AS_Player_Female_Idle_AssaultRifle",
	"AS_Player_Female_Aim_AssaultRifle",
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
		for c in model.get_children():
			for g in c.get_children():
				if g is Skeleton3D:
					sk = g
					break
	if sk == null:
		print("PROBE no skeleton")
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
	for clip_name in CLIPS:
		var anim: Animation = bank.call("get_animation", clip_name)
		if anim == null:
			print("PROBE missing ", clip_name)
			continue
		lib.add_animation("probe", anim)
		var mid := anim.length * 0.5
		for t in [0.0, mid]:
			ap.play("probe", -1, 1.0)
			ap.seek(t, true)
			await get_tree().process_frame
			var wr := sk.find_bone("weapon_r")
			var hr := sk.find_bone("hand_r")
			var hl := sk.find_bone("hand_l")
			var midr := sk.find_bone("middle_01_r")
			var wp: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
			var hp: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
			var lp: Vector3 = sk.to_global(sk.get_bone_global_pose(hl).origin)
			var mp: Vector3 = sk.to_global(sk.get_bone_global_pose(midr).origin)
			print("PROBE %-38s t=%.2f handR->wr=%.3f handL->wr=%.3f handR->handL=%.3f middle->wr=%.3f" % [
				clip_name.substr(clip_name.find("_Female_") + 8), t,
				hp.distance_to(wp), lp.distance_to(wp), hp.distance_to(lp), mp.distance_to(wp)])
	print("PROBE DONE")
	get_tree().quit(0)
