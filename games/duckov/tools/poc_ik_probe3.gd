extends SceneTree
func _init(): call_deferred("_run")
func _run():
	var scene := (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame; await process_frame
	var hits := _find_all(scene, "GripIKTarget")
	print("PROBE grips found=",hits.size())
	for g in hits: print("   grip path=",g.get_path()," parent=",g.get_parent().get_path()," global=",g.global_position)
	quit(0)
func _find_all(n:Node,name:String)->Array:
	var out:Array=[]
	if n.name==name: out.append(n)
	for c in n.get_children(): out.append_array(_find_all(c,name))
	return out
