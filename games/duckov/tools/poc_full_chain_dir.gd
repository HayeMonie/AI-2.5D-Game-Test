extends Node3D
## 完整链路枪口方向：BoneAttachment → mount(对齐器设+Z=aim) → weapon_model(补偿) → Muzzle。
## 测 Muzzle 相对 Model 原点的世界方向，是否等于瞄准方向。

func _ready() -> void:
	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	weapon.name = "Weapon"
	add_child(weapon)
	await get_tree().process_frame
	var model := weapon.get_node_or_null("Model") as Node3D
	var muzzle := weapon.get_node_or_null("Model/Muzzle") as Node3D
	if model == null or muzzle == null:
		print("FCHAIN missing")
		get_tree().quit(1)
		return
	# 复刻挂点：外层的 mount 直接放在场景根，对齐器设 +Z = aim
	var mount := Node3D.new()
	add_child(mount)
	var grip_local := Vector3(0.0, -0.09, 0.02)
	var comp := -grip_local
	model.reparent(mount, true)
	model.position = comp
	model.rotation = Vector3.ZERO
	weapon.set("hip_position", comp)
	weapon.set("ads_position", comp)
	await get_tree().process_frame

	for label in ["前", "左", "右"]:
		var aim := {"前": Vector3.FORWARD, "左": Vector3.LEFT, "右": Vector3.RIGHT}[label] as Vector3
		var z := aim
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x).normalized()
		var t := mount.global_transform
		t.basis = Basis(x, y, z)
		mount.global_transform = t
		await get_tree().process_frame
		# 真实枪口方向 = Muzzle 世界位置 - Model 世界原点
		var mz_w: Vector3 = muzzle.global_position
		var md_w: Vector3 = model.global_position
		var muzzle_dir := (mz_w - md_w).normalized()
		var ang := rad_to_deg(acos(clampf(muzzle_dir.dot(aim), -1.0, 1.0)))
		print("FCHAIN aim=%s muzzleDir=%s angle=%.1fdeg" % [
			label, str(Vector3(roundf(muzzle_dir.x*100)/100, roundf(muzzle_dir.y*100)/100, roundf(muzzle_dir.z*100)/100)), ang])
	print("FCHAIN DONE")
	get_tree().quit(0)
