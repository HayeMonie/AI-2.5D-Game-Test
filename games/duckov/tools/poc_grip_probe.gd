extends SceneTree
## v8 挂点诊断：打印枪柄语义点与右手各骨的世界关系。
## Usage: godot --headless --path <proj> --script res://games/duckov/tools/poc_grip_probe.gd

func _init() -> void:
	call_deferred("_run")

func _fmt(v: Vector3) -> String:
	return "(%.4f, %.4f, %.4f)" % [v.x, v.y, v.z]

func _bone_world(sk: Skeleton3D, bone: String) -> Vector3:
	var idx := sk.find_bone(bone)
	if idx < 0:
		return Vector3.INF
	return sk.global_transform * sk.get_bone_global_pose(idx).origin

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(30):
		await process_frame
	var pl := scene.get_node_or_null("Player")
	if pl == null:
		print("GRIPPROBE FAIL no player")
		quit(1)
		return
	var sk := _find_sk(pl)
	var weapon := pl.get_node_or_null("ModelPivot/Weapon")
	if sk == null or weapon == null:
		print("GRIPPROBE FAIL no skeleton/weapon")
		quit(1)
		return
	var model := sk.get_node_or_null("WeaponSocket/WeaponMount/Model") as Node3D
	if model == null:
		print("GRIPPROBE FAIL no mounted model")
		quit(1)
		return
	var build: Object = weapon.call("get_build") if weapon.has_method("get_build") else null
	var data: Object = build.get("data") if build != null else null
	var grip_local := Vector3(0.0, -0.09, 0.02)
	if data != null:
		grip_local = data.get("socket_grip")
	var muzzle_local := Vector3(0.0, 0.0, 0.42)
	if data != null:
		muzzle_local = data.get("socket_muzzle")

	var hand := _bone_world(sk, "hand_r")
	var wr := _bone_world(sk, "weapon_r")
	var index := _bone_world(sk, "index_01_r")
	var middle := _bone_world(sk, "middle_01_r")
	var grip := model.to_global(grip_local)
	var muzzle := model.to_global(muzzle_local)
	var gun := model.global_position

	print("GRIPPROBE hand_r=%s" % _fmt(hand))
	print("GRIPPROBE weapon_r=%s" % _fmt(wr))
	print("GRIPPROBE index_01_r=%s" % _fmt(index))
	print("GRIPPROBE middle_01_r=%s" % _fmt(middle))
	print("GRIPPROBE gun_model_origin=%s" % _fmt(gun))
	print("GRIPPROBE grip_socket=%s local=%s" % [_fmt(grip), _fmt(grip_local)])
	print("GRIPPROBE muzzle_socket=%s local=%s" % [_fmt(muzzle), _fmt(muzzle_local)])
	print("GRIPPROBE dist gun->wr=%.4f" % gun.distance_to(wr))
	print("GRIPPROBE dist grip->wr=%.4f" % grip.distance_to(wr))
	print("GRIPPROBE dist grip->hand=%.4f" % grip.distance_to(hand))
	print("GRIPPROBE dist grip->index=%.4f" % grip.distance_to(index))
	print("GRIPPROBE dist grip->middle=%.4f" % grip.distance_to(middle))
	print("GRIPPROBE dist hand->wr=%.4f" % hand.distance_to(wr))
	print("GRIPPROBE dist index->middle=%.4f" % index.distance_to(middle))
	quit(0)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null
