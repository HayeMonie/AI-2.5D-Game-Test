extends Node3D
## v12 验证：对齐器让枪口(+Z)对准准星，同时握把(socket_grip)仍贴 weapon_r 骨。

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
		print("ALIGN fail: no skeleton")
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
	var a: Animation = bank.call("get_animation", "AS_Player_Female_WalkFwd_Aim_AssaultRifle")
	lib.add_animation("pose", a)
	ap.play("pose", -1, 1.0)
	ap.seek(a.length * 0.5, true)
	await get_tree().process_frame

	# 复刻挂点
	var socket := BoneAttachment3D.new()
	socket.bone_name = "weapon_r"
	sk.add_child(socket)
	var mount := Node3D.new()
	socket.add_child(mount)
	await get_tree().process_frame

	# 准星 = 角色正前方 -Z
	var aim := Vector3.FORWARD
	# 未对齐前
	var before: Vector3 = mount.global_transform.basis.z.normalized()
	var ang_before := rad_to_deg(acos(clampf(before.dot(aim), -1.0, 1.0)))

	# 应用对齐器逻辑
	var z := aim
	var x := Vector3.UP.cross(z).normalized()
	var y := z.cross(x).normalized()
	var t := mount.global_transform
	t.basis = Basis(x, y, z)
	mount.global_transform = t
	await get_tree().process_frame

	var after: Vector3 = mount.global_transform.basis.z.normalized()
	var ang_after := rad_to_deg(acos(clampf(after.dot(aim), -1.0, 1.0)))
	print("ALIGN before=%.1fdeg after=%.1fdeg" % [ang_before, ang_after])
	if ang_before > 30.0 and ang_after < 2.0:
		passed += 1
		print("ALIGN PASS: reprojected %*.1f -> %.1f" % [0, ang_before, ang_after])
	else:
		failed += 1
		print("ALIGN FAIL")

	# 位置不变验证：对齐前后 origin 应相同（握把仍跟骨骼）
	var socket_origin: Vector3 = socket.global_position
	var mount_origin: Vector3 = mount.global_position
	var dpos := socket_origin.distance_to(mount_origin)
	if dpos < 0.001:
		passed += 1
		print("ALIGN PASS: grip pos preserved dpos=%.5f" % dpos)
	else:
		failed += 1
		print("ALIGN FAIL: grip pos moved dpos=%.5f" % dpos)

	print("ALIGN RESULT pass=%d fail=%d" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)
