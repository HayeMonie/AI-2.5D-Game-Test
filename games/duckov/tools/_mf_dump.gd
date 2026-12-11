extends SceneTree
## 把一个实例的世界三角摊出来，核对 Python 侧 OBJ 解析跟引擎是否一致。
##
##   MF_NODE=SM_Shop_01_Wall  MF_N=8
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_mf_dump.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
## MF_RAY="x,y,z0,z1"：再打一条世界射线，列出命中的所有三角


func _faces(mesh: Mesh, xf: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null or verts.is_empty():
			continue
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx != null and idx.size() >= 3:
			var i := 0
			while i + 2 < idx.size():
				out.append(xf * verts[idx[i]])
				out.append(xf * verts[idx[i + 1]])
				out.append(xf * verts[idx[i + 2]])
				i += 3
	return out


func _initialize() -> void:
	var want := OS.get_environment("MF_NODE")
	var top := int(OS.get_environment("MF_N") if OS.get_environment("MF_N") != "" else "8")
	var ray_raw := OS.get_environment("MF_RAY")
	var ps := load(LEVEL) as PackedScene
	if ps == null:
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	for m in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.name != want:
			continue
		var faces := _faces(mi.mesh, base * mi.transform)
		print("[mf] %s surfaces=%d tris=%d" % [mi.name, mi.mesh.get_surface_count(), faces.size() / 3])
		if ray_raw != "":
			var r := ray_raw.split(",")
			var o := Vector3(float(r[0]), float(r[1]), float(r[2]))
			var dst := Vector3(float(r[0]), float(r[1]), float(r[3]))
			var d := dst - o
			var hits := 0
			var i2 := 0
			while i2 + 2 < faces.size():
				if _seg_hit_tri(o, d, faces[i2], faces[i2 + 1], faces[i2 + 2]):
					hits += 1
					print("   命中 (%.2f,%.2f,%.2f) (%.2f,%.2f,%.2f) (%.2f,%.2f,%.2f)" % [
						faces[i2].x, faces[i2].y, faces[i2].z,
						faces[i2 + 1].x, faces[i2 + 1].y, faces[i2 + 1].z,
						faces[i2 + 2].x, faces[i2 + 2].y, faces[i2 + 2].z])
				i2 += 3
			print("  [mf] 射线 x=%.2f y=%.2f z %.2f->%.2f 命中 %d 个三角" % [
				o.x, o.y, o.z, dst.z, hits])
		var arrays0: Array = mi.mesh.surface_get_arrays(0)
		var vs: PackedVector3Array = arrays0[Mesh.ARRAY_VERTEX] as PackedVector3Array
		print("[mf] 局部顶点 %d 个，前 5 个: %s" % [vs.size(), str(vs.slice(0, 5))])
		print("[mf] 局部 AABB %s" % str(mi.mesh.get_aabb()))
		var idxs: PackedInt32Array = arrays0[Mesh.ARRAY_INDEX] as PackedInt32Array
		print("[mf] 索引 %d 个，前 12 个: %s" % [idxs.size(), str(idxs.slice(0, 12))])
		var rows: Array = []
		var i := 0
		while i + 2 < faces.size():
			var a: Vector3 = faces[i]
			var b: Vector3 = faces[i + 1]
			var c: Vector3 = faces[i + 2]
			i += 3
			var span := maxf(a.x, maxf(b.x, c.x)) - minf(a.x, minf(b.x, c.x))
			var area := 0.5 * ((b - a).cross(c - a)).length()
			rows.append({"span": span, "area": area, "a": a, "b": b, "c": c})
		rows.sort_custom(_cmp)
		for k in range(mini(top, rows.size())):
			var r: Dictionary = rows[k] as Dictionary
			print("  x跨度 %.2f 面积 %.3f  (%.2f,%.2f,%.2f) (%.2f,%.2f,%.2f) (%.2f,%.2f,%.2f)" % [
				r["span"] as float, r["area"] as float,
				(r["a"] as Vector3).x, (r["a"] as Vector3).y, (r["a"] as Vector3).z,
				(r["b"] as Vector3).x, (r["b"] as Vector3).y, (r["b"] as Vector3).z,
				(r["c"] as Vector3).x, (r["c"] as Vector3).y, (r["c"] as Vector3).z])
	quit(0)


func _cmp(a: Dictionary, b: Dictionary) -> bool:
	return (a["span"] as float) > (b["span"] as float)


func _seg_hit_tri(o: Vector3, d: Vector3, a: Vector3, b: Vector3, c: Vector3) -> bool:
	var e1 := b - a
	var e2 := c - a
	var h := d.cross(e2)
	var det := e1.dot(h)
	if absf(det) < 1e-9:
		return false
	var inv := 1.0 / det
	var s := o - a
	var u := inv * s.dot(h)
	if u < 0.0 or u > 1.0:
		return false
	var q := s.cross(e1)
	var v := inv * d.dot(q)
	if v < 0.0 or u + v > 1.0:
		return false
	var t := inv * e2.dot(q)
	return t > 0.0 and t <= 1.0
