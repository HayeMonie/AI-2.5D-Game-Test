extends SceneTree
func _init() -> void:
	var m := StandardMaterial3D.new()
	for p in m.get_property_list():
		var n := str(p.get("name", ""))
		if n.contains("depth") or n.contains("render") or n.contains("priority") or n.contains("test"):
			print("MATPROP ", n, " = ", m.get(n))
	quit(0)
