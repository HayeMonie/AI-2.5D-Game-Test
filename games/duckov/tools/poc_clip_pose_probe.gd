extends SceneTree
## 对比多段动画下右手与 weapon_r 的世界位置，判断 clips 是否真的摆出持枪姿势。
## Usage: godot --headless --path <proj> --script res://games/duckov/tools/poc_clip_pose_probe.gd

func _init() -> void:
	call_deferred("_run")

func _fmt(v: Vector3) -> String:
	return "(%.3f,%.3f,%.3f)" % [v.x, v.y, v.z]

func _bone_world(sk: Skeleton3D, bone: String) -> Vector3:
	var idx := sk.find_bone(bone)
	if idx < 0:
		return Vector3.INF
	return sk.global_transform * sk.get_bone_global_pose(idx).origin

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	for _i in range(20):
		await process_frame
	var pl := scene.get_node_or_null("Player")
	var sk := _find_sk(pl)
	var model := pl.get_node_or_null("ModelPivot/Duck") as Node3D
	var bank := pl.get_node_or_null("AnimBank")
	var ap := _find_player(model)
	var tree := pl.get_node_or_null("AnimationTree") as AnimationTree
	if sk == null or model == null or bank == null or ap == null:
		print("CLIPPOSE FAIL missing nodes")
		quit(1)
		return
	var lib: AnimationLibrary = ap.get_animation_library("")
	tree.active = false
	var clips := [
		"AS_Player_Female_Idle_None",
		"AS_Player_Female_Idle_AssaultRifle",
		"AS_Player_Female_Idle_Rifle_Hip_AssaultRifle",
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
		ap.play(cn)
		for _f in range(10):
			await process_frame
		var hand := _bone_world(sk, "hand_r")
		var wr := _bone_world(sk, "weapon_r")
		var index := _bone_world(sk, "index_01_r")
		var middle := _bone_world(sk, "middle_01_r")
		print("CLIPPOSE %s" % cn.get_file())
		print("  hand=%s wr=%s index=%s middle=%s" % [_fmt(hand), _fmt(wr), _fmt(index), _fmt(middle)])
		print("  hand->wr=%.4f index->wr=%.4f middle->wr=%.4f" % [
			hand.distance_to(wr), index.distance_to(wr), middle.distance_to(wr)])
	tree.active = true
	quit(0)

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
