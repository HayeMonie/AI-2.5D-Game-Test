extends SceneTree
## 诊断：BlendSpace2D 在不同 blend_position 下，实际输出的骨骼姿态是否变化。
## 若八个方向输出完全相同 → blend space 没生效（clip 被压成同一个或坐标错误）。

var _tree: AnimationTree
var _model_player: AnimationPlayer

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	var scene := packed.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var player := _find(scene, "is_dodging")
	if player == null:
		print("PROBE FAIL no player")
		quit(1)
		return
	_tree = player.get_node_or_null("AnimationTree") as AnimationTree
	var model := player.get_node_or_null("ModelPivot/Duck")
	if _tree == null or model == null:
		print("PROBE FAIL no tree/model")
		quit(1)
		return
	_model_player = _find_anim_player(model)
	if _model_player == null:
		print("PROBE FAIL no anim player")
		quit(1)
		return

	# 强制播放 Locomotion 的某个方向并采样骨骼旋转
	var dirs := {
		"center": Vector2(0, 0), "fwd": Vector2(0, 1), "bwd": Vector2(0, -1),
		"left": Vector2(-1, 0), "right": Vector2(1, 0),
		"fwdleft": Vector2(-0.7, 0.7), "fwdright": Vector2(0.7, 0.7),
		"bwdleft": Vector2(-0.7, -0.7), "bwdright": Vector2(0.7, -0.7),
	}
	var sigs := {}
	for d in dirs.keys():
		_tree.set("parameters/Locomotion/blend_position", dirs[d])
		_tree.advance(0.5)
		await process_frame
		var sk := _find_skeleton(model)
		if sk == null:
			print("PROBE FAIL no skeleton")
			quit(1)
			return
		# 采样 thigh_l / thigh_r / calf_l 旋转，构成一个方向签名
		var parts: Array[String] = []
		for b in ["thigh_l", "thigh_r", "calf_l", "calf_r", "foot_l"]:
			var idx := sk.find_bone(b)
			if idx >= 0:
				var q := sk.get_bone_pose_rotation(idx)
				parts.append("%s=%.3f,%.3f,%.3f" % [b, q.x, q.y, q.z])
		var sig := " | ".join(parts)
		sigs[d] = sig
		print("PROBE %s: %s" % [d, sig])

	# 比较：若所有方向签名相同 → blend 没生效
	var uniq := {}
	for d in sigs.keys():
		uniq[sigs[d]] = true
	print("PROBE RESULT unique_pose_count=%d / %d directions" % [uniq.size(), dirs.size()])
	if uniq.size() < 4:
		print("PROBE FAIL 方向姿态几乎不变化，BlendSpace2D 未生效或 clip 被压成同一个")
		quit(1)
	else:
		print("PROBE PASS 方向姿态随 blend_position 变化，八方向插值生效")
		quit(0)

func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null

func _find_anim_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r := _find_anim_player(c)
		if r != null:
			return r
	return null

func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r != null:
			return r
	return null

func _init() -> void:
	call_deferred("_run")
