extends SceneTree
## 找"把建筑包起来的白色长方体"：关卡里那些本身就是长方体、体量又大、
## 名字又不像结构件的网格。打印它们的世界 AABB 和三角形数。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_whitebox_scan.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
## 名字里带这些的多半是 Unity 的遮挡代理 / 房间盒 / 水块
const NAME_RE := "(?i)box|room|zone|water|glass|cover|block|bound|occ|fow|shell|trigger|col_"
const MIN_EDGE := 4.0


func _initialize() -> void:
	var lv := (load(LEVEL) as PackedScene).instantiate()
	root.add_child(lv)
	var re := RegEx.create_from_string(NAME_RE)
	var out: Array = []
	for n in _all(lv):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var ab := _world_xf(mi) * mi.mesh.get_aabb()
		if minf(ab.size.x, minf(ab.size.y, ab.size.z)) < MIN_EDGE:
			continue
		var tris := _tri_count(mi.mesh)
		if re.search(mi.name) == null and tris > 24:
			continue
		out.append({"n": mi.name, "ab": ab, "t": tris})
	out.sort_custom(func(a, b): return _vol((a["ab"] as AABB)) < _vol((b["ab"] as AABB)))
	for e in out:
		var ab: AABB = e["ab"] as AABB
		var c := ab.get_center()
		print("[box] %-34s tris=%3d 中心=(%.1f, %.1f, %.1f) 尺寸=(%.1f, %.1f, %.1f)" % [
			e["n"] as String, e["t"] as int, c.x, c.y, c.z,
			ab.size.x, ab.size.y, ab.size.z])
	print("[box] 合计 %d 个" % out.size())
	quit(0)


func _vol(ab: AABB) -> float:
	return ab.size.x * ab.size.y * ab.size.z


func _tri_count(m: Mesh) -> int:
	var n := 0
	for i in m.get_surface_count():
		var a := m.surface_get_arrays(i)
		var idx := a[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx.is_empty():
			var v := a[Mesh.ARRAY_VERTEX] as PackedVector3Array
			n += v.size() / 3
		else:
			n += idx.size() / 3
	return n


func _world_xf(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = n
	while cur != null:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
