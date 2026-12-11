extends SceneTree
## v8 换弹挂点验证：socket_grip 必须全程跟 weapon_r 手骨，手-枪不分离。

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
	for _i in range(18):
		await process_frame

	var pl := scene.get_node_or_null("Player")
	var sk := _find_sk(pl)
	var model := pl.get_node_or_null("ModelPivot/Duck") as Node3D
	var visual := pl.get_node_or_null("PalworldPoCVisual")
	var tree := pl.get_node_or_null("AnimationTree") as AnimationTree
	if sk == null or model == null or visual == null or tree == null:
		print("RELOADVERIFY FAIL missing nodes")
		quit(1)
		return

	var bank := pl.get_node_or_null("AnimBank")
	var clip: Animation = bank.call("get_animation", "AS_Player_Female_Reload_AssaultRifle")
	var ap := _find_player(model)
	var lib: AnimationLibrary = ap.get_animation_library("")
	if lib != null and not lib.has_animation("AS_Player_Female_Reload_AssaultRifle"):
		lib.add_animation("AS_Player_Female_Reload_AssaultRifle", clip)
	visual.call("_ensure_clip", "AS_Player_Female_Reload_AssaultRifle")
	tree.set("parameters/Reload/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)

	var wr := sk.find_bone("weapon_r")
	var gun := sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Gun") as Node3D
	var weapon_model := sk.get_node_or_null("WeaponSocket/WeaponMount/Model") as Node3D
	var mount := sk.get_node_or_null("WeaponSocket/WeaponMount") as Node3D
	var weapon := pl.get_node_or_null("ModelPivot/Weapon")
	var grip_local := Vector3(0.0, -0.09, 0.02)
	if weapon != null and weapon.has_method("get_build"):
		var build: Object = weapon.call("get_build")
		var data: Object = build.get("data") if build != null else null
		if data != null and data.get("socket_grip") is Vector3:
			grip_local = data.get("socket_grip")
	_check("model/gun under WeaponMount", gun != null and weapon_model != null and mount != null)
	_check("WeaponMount under BoneAttachment", sk.get_node_or_null("WeaponSocket/WeaponMount") != null)
	if gun == null or weapon_model == null or mount == null:
		quit(1)
		return

	var max_gap := 0.0
	# v8：socket_grip 随 weapon_r 完整变换 —— 验证换弹期间握持点不脱手。
	var wr0: Transform3D = sk.global_transform * sk.get_bone_global_pose(wr)
	var rel0: Vector3 = wr0.affine_inverse() * weapon_model.to_global(grip_local)
	var max_rel_drift := 0.0
	for frame in range(12):
		await process_frame
		var wr_pose: Transform3D = sk.global_transform * sk.get_bone_global_pose(wr)
		var wr_w: Vector3 = wr_pose.origin
		var grip_w: Vector3 = weapon_model.to_global(grip_local)
		var gap := grip_w.distance_to(wr_w)
		max_gap = maxf(max_gap, gap)
		var rel: Vector3 = wr_pose.affine_inverse() * grip_w
		max_rel_drift = maxf(max_rel_drift, rel.distance_to(rel0))
	_check("reload max socket_grip->weapon_r gap=%.4f" % max_gap, max_gap < 0.005)
	_check("reload rigid rel drift=%.4f" % max_rel_drift, max_rel_drift < 0.01)

	print("RELOADVERIFY RESULT pass=%d fail=%d" % [pass_count, fail_count])
	quit(0 if fail_count == 0 else 1)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null

func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_player(c)
		if found != null:
			return found
	return null
