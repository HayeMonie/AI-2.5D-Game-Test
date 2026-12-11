extends SceneTree


func _initialize() -> void:
	var ps := load("res://games/duckov/art/character/DuckV2_2.fbx") as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	for n in _walk(inst):
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var mats := PackedStringArray()
			var m := mi.mesh
			if m != null:
				for s in m.get_surface_count():
					var ov := mi.get_surface_override_material(s)
					var sm := m.surface_get_material(s)
					mats.append("%s->%s" % [
						sm.resource_name if sm != null else "(none)",
						ov.resource_path.get_file() if ov != null else "(none)"])
			print("[mesh] %-34s surfaces=%d mats=%s" % [
				_path(inst, n), m.get_surface_count() if m != null else -1, str(mats)])
	quit(0)


func _path(root_node: Node, n: Node) -> String:
	var out := n.name
	var cur := n.get_parent()
	while cur != null and cur != root_node:
		out = cur.name + "/" + out
		cur = cur.get_parent()
	return out


func _walk(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_walk(c))
	return out
