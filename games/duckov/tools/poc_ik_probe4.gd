extends SceneTree
func _init(): call_deferred("_run")
func _run():
	var scene := (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame; await process_frame
	var sk := _find_sk(scene)
	var ik := sk.get_node_or_null("HandIK_r") as SkeletonIK3D
	var tn := ik.get_node_or_null(ik.target_node)
	print("PROBE from IK node: target=",tn," global=",tn.global_position if tn else "-")
	print("PROBE weapon global=",scene.get_node("Player/ModelPivot/Weapon").global_position)
	print("PROBE ik active=",ik.is_active() if ik.has_method("is_active") else "?")
	quit(0)
func _find_sk(n:Node)->Skeleton3D:
	if n is Skeleton3D: return n
	for c in n.get_children():
		var r=_find_sk(c)
		if r: return r
	return null
