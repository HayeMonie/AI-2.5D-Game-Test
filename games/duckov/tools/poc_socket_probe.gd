extends SceneTree
## 探测 weapon_r 骨在持枪动画下的世界基底，方案 A 补偿旋转用。

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(16):
		await process_frame

	var pl := scene.get_node_or_null("Player")
	var sk := _find_sk(pl)
	var weapon := pl.get_node_or_null("ModelPivot/Weapon")
	if sk == null or weapon == null:
		print("SOCKETPROBE FAIL missing nodes")
		quit(1)
		return
	var wr := sk.find_bone("weapon_r")
	var hr := sk.find_bone("hand_r")
	var piv := pl.get_node("ModelPivot") as Node3D

	print("SOCKETPROBE piv basis x=%s y=%s z=%s" % [
		str(piv.global_transform.basis.x.normalized()),
		str(piv.global_transform.basis.y.normalized()),
		str(piv.global_transform.basis.z.normalized())])
	var bone_pose := sk.get_bone_global_pose(wr)
	var bone_world := sk.global_transform * bone_pose
	print("SOCKETPROBE wr idx=%d local_origin=%s" % [wr, str(bone_pose.origin)])
	print("SOCKETPROBE wr world_origin=%s" % str(sk.to_global(bone_pose.origin)))
	print("SOCKETPROBE wr world basis x=%s y=%s z=%s" % [
		str(bone_world.basis.x.normalized()),
		str(bone_world.basis.y.normalized()),
		str(bone_world.basis.z.normalized())])
	print("SOCKETPROBE hand_r world=%s" % str(sk.to_global(sk.get_bone_global_pose(hr).origin)))
	var sk2 := _find_sk(pl)
	if sk2 != null:
		var socket := sk2.get_node_or_null("WeaponSocket") as BoneAttachment3D
		print("SOCKETPROBE socket exists=%s" % str(socket != null))
		if socket != null:
			var model2 := socket.get_node_or_null("WeaponMount/Model") as Node3D
			if model2 != null:
				print("SOCKETPROBE model world=%s" % str(model2.global_position))
				var mz := model2.get_node_or_null("Muzzle") as Node3D
				if mz != null:
					print("SOCKETPROBE muzzle world=%s" % str(mz.global_position))
				var gun := model2.get_node_or_null("Gun") as MeshInstance3D
				if gun != null:
					print("SOCKETPROBE gun world=%s mesh=%s" % [str(gun.global_position), str(gun.mesh != null)])
				var target: Vector3 = sk2.to_global(sk2.get_bone_global_pose(sk2.find_bone("weapon_r")).origin)
				print("SOCKETPROBE model->hand dist=%.4f" % model2.global_position.distance_to(target))
	quit(0)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null
