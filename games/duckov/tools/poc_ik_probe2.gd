extends SceneTree
func _init(): call_deferred("_run")
func _run():
	var scene := (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame; await process_frame
	var player := _find(scene, "is_dodging")
	var wp := player.get_node_or_null("ModelPivot/Weapon")
	print("PROBE weapon children:")
	for c in wp.get_children(): print("   ",c.name," path=",c.get_path())
	var sk := _find_sk(player)
	var ik := sk.get_node_or_null("HandIK_r")
	print("PROBE ik.target_node raw=", ik.target_node)
	print("PROBE from sk ../../Weapon=", sk.get_node_or_null("../../Weapon"))
	print("PROBE from sk ../../../Weapon=", sk.get_node_or_null("../../../Weapon"))
	print("PROBE sk.get_path_to(weapon)=", sk.get_path_to(wp))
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
