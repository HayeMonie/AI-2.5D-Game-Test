extends SceneTree
## 验收一堵墙：碰撞挡不挡得住、画面上有没有真的开出洞。
##
## 碰撞用穿墙射线（不受门坎内外高差影响）。渲染层不看三角重心 —— 一整片墙
## 常常就两个大三角，重心离洞口八丈远 —— 而是做"立面矩形 × 竖直三角"的相交，
## 再按 z 分桶，这样既能确认洞里没东西，也能看出墙画在哪个 z 上。
##
##   WC_X0/WC_X1   沿墙扫描起止（默认 255..270）
##   WC_Z          墙所在世界 z（默认 -526.5）
##   WC_DX0/DX1    门洞横向范围（默认 261.63..263.65）
##   WC_WANT       渲染层要查的网格名片段（默认 Shop_01_Wall）
##
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_wcheck.gd

const COLL := "res://games/duckov/scenes/level34_collision.scn"
const RENDER := "res://games/duckov/scenes/level34_render.scn"


func _initialize() -> void:
	var x0 := _fenv("WC_X0", 255.0)
	var x1 := _fenv("WC_X1", 270.0)
	var wz := _fenv("WC_Z", -526.5)
	var dx0 := _fenv("WC_DX0", 261.63)
	var dx1 := _fenv("WC_DX1", 263.65)
	var want := OS.get_environment("WC_WANT")
	if want == "":
		want = "Shop_01_Wall"

	var cps := load(COLL) as PackedScene
	if cps == null:
		print("[wc] read fail " + COLL)
		quit(1)
		return
	root.add_child(cps.instantiate())
	await process_frame
	await process_frame

	var st: PhysicsDirectSpaceState3D = root.world_3d.direct_space_state
	for h in [0.5, 1.0, 1.6]:
		var prof := ""
		var x := x0
		while x <= x1 + 1e-6:
			var rq := PhysicsRayQueryParameters3D.create(
				Vector3(x, h, wz + 4.0), Vector3(x, h, wz - 4.0))
			rq.hit_from_inside = true
			prof += "#" if not st.intersect_ray(rq).is_empty() else "."
			x += 0.1
		print("[wc] ray y=%.1f x[%.1f..%.1f] step 0.1" % [h, x0, x1])
		print("[wc]   %s" % prof)
		_runs(prof, x0)

	var rps := load(RENDER) as PackedScene
	if rps == null:
		print("[wc] read fail " + RENDER)
		quit(1)
		return
	var rinst := rps.instantiate()
	root.add_child(rinst)
	if rinst is LevelRender:
		(rinst as LevelRender).apply_instance_data()

	var rects: Array = []
	rects.append([Rect2(dx0, 0.05, dx1 - dx0, 2.2), "door    x[%.2f..%.2f]" % [dx0, dx1]])
	rects.append([Rect2(258.5, 0.05, 2.6, 2.2), "left    x[258.5..261.1]"])
	rects.append([Rect2(264.2, 0.05, 2.6, 2.2), "right   x[264.2..266.8]"])
	var buckets: Array = []
	for i in range(rects.size()):
		buckets.append({})
	for ch in rinst.get_children():
		var mmi := ch as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mesh: Mesh = mmi.multimesh.mesh
		var key := mesh.resource_path
		if key == "":
			key = mesh.get_meta("mat_key") as String if mesh.has_meta("mat_key") else "?"
		if want != "*" and not key.contains(want):
			continue
		# 网格基本都带索引，必须照索引把三角展开；直接三个一组读顶点缓冲
		# 读出来的是假三角
		var tris := PackedVector3Array()
		for s in range(mesh.get_surface_count()):
			var arr: Array = mesh.surface_get_arrays(s)
			var v := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
			if v == null:
				continue
			var idx := arr[Mesh.ARRAY_INDEX] as PackedInt32Array
			if idx != null and idx.size() >= 3:
				for q in range(0, idx.size() - 2, 3):
					tris.append(v[idx[q]])
					tris.append(v[idx[q + 1]])
					tris.append(v[idx[q + 2]])
			else:
				tris.append_array(v)
		var carved := mesh.has_meta("mat_key")
		var mm := mmi.multimesh
		var n_inst := 1 if carved else mm.instance_count
		for ii in range(n_inst):
			var xf := Transform3D.IDENTITY
			if not carved:
				xf = mmi.global_transform * mm.get_instance_transform(ii)
			var i := 0
			while i + 2 < tris.size():
				var pa := xf * tris[i]
				var pb := xf * tris[i + 1]
				var pc := xf * tris[i + 2]
				i += 3
				var nrm := (pb - pa).cross(pc - pa)
				if absf(nrm.y) > 0.5 * nrm.length():
					continue
				var ta := Vector2(pa.x, pa.y)
				var tb := Vector2(pb.x, pb.y)
				var tc := Vector2(pc.x, pc.y)
				for ri in range(rects.size()):
					var r: Rect2 = (rects[ri] as Array)[0] as Rect2
					if not _overlap(ta, tb, tc, r):
						continue
					var zk := int(floor((pa.z + pb.z + pc.z) / 1.5))
					var d: Dictionary = buckets[ri] as Dictionary
					var bk := "%d|%s" % [zk, key.get_file()]
					d[bk] = (d[bk] as int if d.has(bk) else 0) + 1
	for ri in range(rects.size()):
		var d: Dictionary = buckets[ri] as Dictionary
		var keys: Array = d.keys()
		keys.sort()
		var txt := ""
		for k in keys:
			var parts := (k as String).split("|")
			txt += "  z~%.1f:%d(%s)" % [(parts[0] as int) * 0.5, d[k] as int, parts[1] as String]
		print("[wc] %s ->%s" % [(rects[ri] as Array)[1] as String, txt if txt != "" else "  (none)"])
	quit(0)


## 沿墙扫一遍，把通着的区段报出来
func _runs(prof: String, x0: float) -> void:
	var lo := -1
	for i in range(prof.length() + 1):
		var open_here := i < prof.length() and prof[i] == "."
		if open_here and lo < 0:
			lo = i
		if lo < 0 or open_here:
			continue
		print("[wc]   open x %.2f .. %.2f  (%.2f m)" % [
			x0 + 0.1 * float(lo), x0 + 0.1 * float(i - 1), 0.1 * float(i - lo)])
		lo = -1


## 2D 三角 / 矩形相交（分离轴）
func _overlap(a: Vector2, b: Vector2, c: Vector2, r: Rect2) -> bool:
	var box := [Vector2(r.position.x, r.position.y), Vector2(r.end.x, r.position.y),
		Vector2(r.end.x, r.end.y), Vector2(r.position.x, r.end.y)]
	var tri := [a, b, c]
	var axes := [Vector2(1.0, 0.0), Vector2(0.0, 1.0),
		(b - a).orthogonal(), (c - b).orthogonal(), (a - c).orthogonal()]
	for ax in axes:
		var axv := ax as Vector2
		if axv.length_squared() < 1e-12:
			continue
		var tlo := 1e30
		var thi := -1e30
		var blo := 1e30
		var bhi := -1e30
		for p in tri:
			var d := (p as Vector2).dot(axv)
			tlo = minf(tlo, d)
			thi = maxf(thi, d)
		for p in box:
			var d := (p as Vector2).dot(axv)
			blo = minf(blo, d)
			bhi = maxf(bhi, d)
		if thi < blo or bhi < tlo:
			return false
	return true


func _fenv(k: String, d: float) -> float:
	var raw := OS.get_environment(k)
	return float(raw) if raw != "" else d
