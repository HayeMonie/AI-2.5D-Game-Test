extends Node3D
## 诊断：弹道方向(_aim_dir=准星-player) 与 枪口实际世界方向 的夹角。
## 复刻 v12 挂点 + 对齐器，检查不同准星方向(左/右/前)下枪口是否真的对准弹道方向。

const AIMS := {
	"前": Vector3(0, 0, -10),
	"左": Vector3(-10, 0, 0),
	"右": Vector3(10, 0, 0),
	"后": Vector3(0, 0, 10),
}

func _ready() -> void:
	var root := Node3D.new()
	add_child(root)
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	model.name = "Duck"
	root.add_child(model)
	var sk: Skeleton3D = null
	for c in model.get_children():
		if c is Skeleton3D:
			sk = c
			break
	if sk == null:
		print("AIMDIR no skeleton")
		get_tree().quit(1)
		return
	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	root.add_child(bank)
	await get_tree().process_frame
	var ap := AnimationPlayer.new()
	model.add_child(ap)
	var lib := AnimationLibrary.new()
	ap.add_animation_library("", lib)
	# 用静止 HYBRIDF（冻结握枪帧）
	var anim: Animation = bank.call("get_hybrid_animation",
		"AS_Player_Female_WalkFwd_Aim_AssaultRifle", "AS_Player_Female_Idle_None", "TESTHY", true)
	lib.add_animation("pose", anim)
	ap.play("pose", -1, 1.0)
	ap.seek(0.3, true)
	await get_tree().process_frame

	var socket := BoneAttachment3D.new()
	socket.bone_name = "weapon_r"
	sk.add_child(socket)
	var mount := Node3D.new()
	socket.add_child(mount)
	# 枪模型：Model 原点的 +Z 当作枪口轴（对齐器假定的轴）
	await get_tree().process_frame

	for label in AIMS.keys():
		var aim_point: Vector3 = AIMS[label]
		var aim_dir := (aim_point - root.global_position)
		aim_dir.y = 0.0
		aim_dir = aim_dir.normalized()
		# 应用 v12 对齐器逻辑
		var z := aim_dir
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x).normalized()
		var t := mount.global_transform
		t.basis = Basis(x, y, z)
		mount.global_transform = t
		await get_tree().process_frame
		var gun_fwd: Vector3 = mount.global_transform.basis.z.normalized()
		var ang := rad_to_deg(acos(clampf(gun_fwd.dot(aim_dir), -1.0, 1.0)))
		print("AIMDIR aim=%s dir=%s gunFwd=%s angle=%.1fdeg" % [
			label, str(Vector3(roundf(aim_dir.x*100)/100,0,roundf(aim_dir.z*100)/100)),
			str(Vector3(roundf(gun_fwd.x*100)/100,0,roundf(gun_fwd.z*100)/100)), ang])
	print("AIMDIR DONE")
	get_tree().quit(0)
