extends Node3D
## 实测完整挂点链路下，枪口(+Z)的世界朝向 vs 角色(ModelPivot)前方。
## 复刻 visual 的挂点：BoneAttachment(weapon_r) -> mount(rotY=PI) -> weapon Model。

func _ready() -> void:
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	model.name = "Duck"
	add_child(model)
	var sk: Skeleton3D = null
	for c in model.get_children():
		if c is Skeleton3D:
			sk = c
			break
	if sk == null:
		print("WDIR no skeleton")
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
	var anim: Animation = bank.call("get_animation", "AS_Player_Female_WalkFwd_Aim_AssaultRifle")
	lib.add_animation("probe", anim)
	ap.play("probe", -1, 1.0)
	ap.seek(anim.length * 0.5, true)
	await get_tree().process_frame

	# 角色前方 = ModelPivot -Z（未旋转时 = world -Z）
	var char_fwd := -global_transform.basis.z.normalized()
	var socket := BoneAttachment3D.new()
	socket.bone_name = "weapon_r"
	sk.add_child(socket)
	var mount := Node3D.new()
	mount.rotation.y = PI
	socket.add_child(mount)
	await get_tree().process_frame
	# 枪模型局部 +Z 是枪口
	for roty in [0.0, PI]:
		mount.rotation.y = roty
		await get_tree().process_frame
		var gun_fwd: Vector3 = mount.global_transform.basis.z.normalized()
		var dot := gun_fwd.dot(char_fwd)
		var ang := rad_to_deg(acos(clampf(dot, -1.0, 1.0)))
		print("WDIR mountRotY=%.2f gunFwd=%s dot(charFwd)=%.3f angle=%.1fdeg" % [
			roty, str(Vector3(roundf(gun_fwd.x*100)/100.0, roundf(gun_fwd.y*100)/100.0, roundf(gun_fwd.z*100)/100.0)), dot, ang])
	print("WDIR charFwd=%s" % str(Vector3(roundf(char_fwd.x*100)/100.0, roundf(char_fwd.y*100)/100.0, roundf(char_fwd.z*100)/100.0)))
	print("WDIR DONE")
	get_tree().quit(0)
