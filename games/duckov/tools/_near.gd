extends SceneTree
## 列出世界 AABB 跟给定盒子相交的 MeshInstance3D。
##
##   NEAR_BOX="259,0,-525.2,266,3,-523.4"
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_near.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"


func _initialize() -> void:
	var raw := OS.get_environment("NEAR_BOX")
	var p := raw.split(",")
	if p.size() < 6:
		print("NEAR_BOX=x0,y0,z0,x1,y1,z1")
		quit(1)
		return
	var lo := Vector3(float(p[0]), float(p[1]), float(p[2]))
	var hi := Vector3(float(p[3]), float(p[4]), float(p[5]))
	var box := AABB(lo, hi - lo)
	var ps := load(LEVEL) as PackedScene
	if ps == null:
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	for m in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var ab: AABB = (base * mi.transform) * mi.mesh.get_aabb()
		if not ab.intersects(box):
			continue
		print("[near] %-42s tris=%-6d x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % [
			mi.name, _tris(mi.mesh), ab.position.x, ab.end.x, ab.position.y, ab.end.y, ab.position.z, ab.end.z])
	quit(0)


func _tris(mesh: Mesh) -> int:
	var n := 0
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if idx != null:
			n += idx.size() / 3
		elif verts != null:
			n += verts.size() / 3
	return n
