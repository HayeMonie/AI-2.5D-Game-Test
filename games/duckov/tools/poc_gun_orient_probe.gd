extends Node3D
## 测量各 clip 下 weapon_r 骨朝向 vs 角色前方，以及挂点后枪口实际指向。
## 用于判断"枪口朝向不对"是骨骼问题还是 mount 补偿问题。

const CLIPS := [
	"AS_Player_Female_Idle_AssaultRifle",
	"AS_Player_Female_Aim_AssaultRifle",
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
		print("ORIENT no skeleton")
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
	var fwd_ref := Vector3.FORWARD
	for clip_name in CLIPS:
		var anim: Animation = bank.call("get_animation", clip_name)
		if anim == null:
			continue
		lib.add_animation("probe", anim)
		ap.play("probe", -1, 1.0)
		ap.seek(anim.length * 0.5, true)
		await get_tree().process_frame
		var pose: Transform3D = sk.get_bone_global_pose(wr)
		var bone_fwd: Vector3 = -pose.basis.z.normalized()  # 骨 -Z 作为前
		var dot := bone_fwd.dot(fwd_ref)
		var ang := rad_to_deg(acos(clampf(dot, -1.0, 1.0)))
		print("ORIENT %-34s boneFwd=%s dot(角色前)=%.3f angle=%.1fdeg" % [
			clip_name.substr(clip_name.find("_Female_") + 8),
			str(Vector3(roundf(bone_fwd.x*100)/100.0, roundf(bone_fwd.y*100)/100.0, roundf(bone_fwd.z*100)/100.0)),
			dot, ang])
	print("ORIENT DONE")
	get_tree().quit(0)
