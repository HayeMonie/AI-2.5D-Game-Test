extends SceneTree
## 把某个实例的世界三角打成一个 x(横) x y(高) 的命中网格，用来看墙上到底有没有洞。
##
##   FAC_NODE=SM_Shop_01_Wall
##   FAC_X="259.5,268.5,0.25"   FAC_Y="0.3,2.4,0.3"
##   FAC_Z="-518,-534"          射线沿 Z 从 FAC_Z 第一个值走到第二个值
##   FAC_ZW="-524.6,-523.8"     只统计落在这个 z 区间里的命中（挑出某一层墙面）
##   FAC_N=SM_Shop_01_Wall,SM_Restraunt_02_Door_1_2_6   多个节点用逗号分隔，不填就用 FAC_NODE
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_fac.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"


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


func _seg_hit_tri(o: Vector3, d: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var e1 := b - a
	var e2 := c - a
	var h := d.cross(e2)
	var det := e1.dot(h)
	if absf(det) < 1e-9:
		return -1.0
	var inv := 1.0 / det
	var s := o - a
	var u := inv * s.dot(h)
	if u < 0.0 or u > 1.0:
		return -1.0
	var q := s.cross(e1)
	var v := inv * d.dot(q)
	if v < 0.0 or u + v > 1.0:
		return -1.0
	var t := inv * e2.dot(q)
	if t <= 0.0 or t > 1.0:
		return -1.0
	return t


func _f(env: String, def: String) -> String:
	var v := OS.get_environment(env)
	return v if v != "" else def


func _initialize() -> void:
	var xp := _f("FAC_X", "259.5,268.5,0.25").split(",")
	var yp := _f("FAC_Y", "0.3,2.4,0.3").split(",")
	var zp := _f("FAC_Z", "-518,-534").split(",")
	var zwp := _f("FAC_ZW", "").split(",")
	var x0 := float(xp[0])
	var x1 := float(xp[1])
	var dx := float(xp[2])
	var y0 := float(yp[0])
	var y1 := float(yp[1])
	var dy := float(yp[2])
	var z0 := float(zp[0])
	var z1 := float(zp[1])
	var zw_lo := -1e30
	var zw_hi := 1e30
	if zwp.size() >= 2 and zwp[0] != "":
		zw_lo = minf(float(zwp[0]), float(zwp[1]))
		zw_hi = maxf(float(zwp[0]), float(zwp[1]))
	var want: Array[String] = []
	var raw := _f("FAC_N", OS.get_environment("FAC_NODE"))
	for part in raw.split(","):
		if part.strip_edges() != "":
			want.append(part.strip_edges())
	var ps := load(LEVEL) as PackedScene
	if ps == null:
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var tris := PackedVector3Array()
	for m in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if not want.has(mi.name):
			continue
		var f := _faces(mi.mesh, base * mi.transform)
		print("[fac] %s tris=%d" % [mi.name, f.size() / 3])
		tris.append_array(f)
	var nx := int((x1 - x0) / dx + 0.5) + 1
	var ny := int((y1 - y0) / dy + 0.5) + 1
	var head := "       "
	for i in range(nx):
		head += "%4.1f" % (x0 + dx * float(i))
	print(head)
	for j in range(ny - 1, -1, -1):
		var y := y0 + dy * float(j)
		var row := "y=%4.1f " % y
		for i in range(nx):
			var x := x0 + dx * float(i)
			var o := Vector3(x, y, z0)
			var d := Vector3(0.0, 0.0, z1 - z0)
			var hits := 0
			var k := 0
			while k + 2 < tris.size():
				var t := _seg_hit_tri(o, d, tris[k], tris[k + 1], tris[k + 2])
				if t > 0.0:
					var hz := o.z + d.z * t
					if hz >= zw_lo and hz <= zw_hi:
						hits += 1
				k += 3
			row += "%4d" % hits
		print(row)
	quit(0)
