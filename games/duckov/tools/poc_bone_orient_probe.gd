extends SceneTree
## 探测多个动画状态下 hand_r / weapon_r 骨的相对位置与 weapon_r 朝向，
## 判断 weapon_r 骨是否是可靠的"武器挂点"（手枪自然对齐）。

var _sk: Skeleton3D = null

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(16):
		await process_frame
	var pl := scene.get_node_or_null("Player")
	_sk = _find_sk(pl)
	var model := pl.get_node_or_null("ModelPivot/Duck") as Node3D
	var bank := pl.get_node_or_null("AnimBank")
	var ap := _find_player(model)
	var lib: AnimationLibrary = ap.get_animation_library("")
	var wr := _sk.find_bone("weapon_r")
	var hr := _sk.find_bone("hand_r")

	var clips := [
		"AS_Player_Female_Idle_AssaultRifle",
		"AS_Player_Female_Aim_AssaultRifle",
		"AS_Player_Female_Walk_AssaultRifle",
		"AS_Player_Female_JogFwd_Aim_AssaultRifle",
		"AS_Player_Female_Reload_AssaultRifle",
	]
	for cn in clips:
		var clip: Animation = bank.call("get_animation", cn)
		if clip == null:
			continue
		if not lib.has_animation(cn):
			lib.add_animation(cn, clip)
		# 暂停 AnimationTree，直接播 clip 采样骨骼
		var tree := pl.get_node_or_null("AnimationTree") as AnimationTree
		tree.active = false
		ap.play(cn)
		for _f in range(8):
			await process_frame
		var wr_pose: Transform3D = _sk.get_bone_global_pose(wr)
		var hr_pose: Transform3D = _sk.get_bone_global_pose(hr)
		var wr_w: Vector3 = _sk.to_global(wr_pose.origin)
		var hr_w: Vector3 = _sk.to_global(hr_pose.origin)
		var bz: Vector3 = (wr_pose.basis.z).normalized()
		# weapon_r 骨的本地 Z 与世界前方的夹角
		var front: Vector3 = -(pl.get_node("ModelPivot") as Node3D).global_transform.basis.z.normalized()
		var dotz: float = bz.dot(front)
		var muzzle := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Muzzle") as Node3D
		var gun := _sk.get_node_or_null("WeaponSocket/WeaponMount/Model/Gun") as Node3D
		var mdir: Vector3 = Vector3.ZERO
		var mdot := 0.0
		if muzzle != null and gun != null:
			mdir = (muzzle.global_position - gun.global_position).normalized()
			mdot = mdir.dot(front)
		print("ORIENT %-38s hand-wr=%.3f boneZfront=%.2f muzzleFront=%.2f muzzleDir=%s" % [
			cn.get_file().substr(17), hr_w.distance_to(wr_w), -dotz, mdot, _v(mdir)])
		tree.active = true
	quit(0)

func _v(v: Vector3) -> String:
	return "(%.2f,%.2f,%.2f)" % [v.x, v.y, v.z]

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
