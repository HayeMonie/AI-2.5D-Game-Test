extends SceneTree
func _init(): call_deferred("_run")
func _run():
	var scene := (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame; await process_frame
	var player := _find(scene, "is_dodging")
	var sk := _find_sk(player)
	var wp := player.get_node_or_null("ModelPivot/Weapon")
	print("PROBE player=", player)
	print("PROBE sk path=", sk.get_path() if sk else "NULL")
	print("PROBE weapon global=", wp.global_position if wp else "NULL")
	if sk:
		for b in ["pelvis","spine_02","hand_r","weapon_r","hand_l"]:
			var i := sk.find_bone(b)
			if i >= 0:
				var gp: Transform3D = sk.get_bone_global_pose(i)
				var wp2: Vector3 = sk.to_global(gp.origin)
				print("PROBE bone ",b," local=",gp.origin," world=",wp2)
		var ik := sk.get_node_or_null("HandIK_r") as SkeletonIK3D
		print("PROBE ik=",ik," target_node=", ik.target_node if ik else "-")
		if ik:
			var tn := sk.get_node_or_null(ik.target_node)
			print("PROBE target node=",tn," global=",tn.global_position if tn else "-")
	quit(0)
func _find(n:Node,m:String)->Node:
	if n.has_method(m): return n
	for c in n.get_children():
		var r=_find(c,m)
		if r: return r
	return null
func _find_sk(n:Node)->Skeleton3D:
	if n is Skeleton3D: return n
	for c in n.get_children():
		var r=_find_sk(c)
		if r: return r
	return null
