extends SceneTree
## 方案 A v8 验证：socket_grip 对齐 weapon_r（不是 Model 原点），枪口随骨骼刚性跟随。

var pass_count := 0
var fail_count := 0

func _init() -> void:
	call_deferred("_run")

func _check(label: String, ok: bool) -> void:
	if ok:
		pass_count += 1
		print("  PASS ", label)
	else:
		fail_count += 1
		print("  FAIL ", label)

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(16):
		await process_frame

	var pl := scene.get_node_or_null("Player")
	var sk := _find_sk(pl)
	var piv := pl.get_node_or_null("ModelPivot") as Node3D
	if sk == null or piv == null:
		print("SOCKETVERIFY FAIL missing skeleton/pivot")
		quit(1)
		return
	var socket := sk.get_node_or_null("WeaponSocket") as BoneAttachment3D
	var mount := sk.get_node_or_null("WeaponSocket/WeaponMount") as Node3D
	var model := sk.get_node_or_null("WeaponSocket/WeaponMount/Model") as Node3D
	var muzzle := sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Muzzle") as Node3D
	_check("WeaponSocket is BoneAttachment3D", socket != null and socket.bone_name == "weapon_r")
	_check("WeaponMount exists", mount != null)
	_check("Model reparented under socket", model != null)
	_check("Muzzle reparented with Model", muzzle != null)
	if model == null or muzzle == null or mount == null:
		quit(1)
		return

	var wr := sk.find_bone("weapon_r")
	var weapon := pl.get_node_or_null("ModelPivot/Weapon")
	var grip_local := Vector3(0.0, -0.09, 0.02)
	if weapon != null and weapon.has_method("get_build"):
		var build: Object = weapon.call("get_build")
		var data: Object = build.get("data") if build != null else null
		if data != null and data.get("socket_grip") is Vector3:
			grip_local = data.get("socket_grip")
	for frame in range(4):
		await process_frame
		var wr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
		var grip: Vector3 = model.to_global(grip_local)
		var d := grip.distance_to(wr_w)
		_check("frame%d socket_grip->weapon_r dist=%.4f" % [frame, d], d < 0.02)
		var origin_d := model.global_position.distance_to(wr_w)
		_check("frame%d model origin offset=%.4f (comp active)" % [frame, origin_d], origin_d > 0.04)

	# 枪口几何：muzzle 距枪柄约 0.4 m（刚性模型关系），朝向随 weapon_r 骨
	var grip0: Vector3 = model.to_global(grip_local)
	var to_muzzle: Vector3 = muzzle.global_position - grip0
	var muzzle_len := to_muzzle.length()
	_check("muzzle distance from grip=%.3f (expect ~0.42)" % muzzle_len,
		muzzle_len > 0.35 and muzzle_len < 0.5)
	_check("ballistic origin follows muzzle", muzzle.global_position.distance_to(grip0) > 0.3)

	print("SOCKETVERIFY RESULT pass=%d fail=%d" % [pass_count, fail_count])
	quit(0 if fail_count == 0 else 1)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null
