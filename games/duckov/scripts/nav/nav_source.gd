extends RefCounted
## AID.1 导航源几何：把碰撞层三角面 + 地形高度场按 128 m 块归集，喂给 Recast。
##
## 离线烘焙（tools/nav_bake.gd）与运行时重烘（nav_service.gd 的 A-04 动态障碍）共用。
##
## 实测规模（world_collision.scn）：19120 个 ConcavePolygonShape3D、1029 万三角；
## 81% 的形状只落在一个块里，跨块的形状最大 3.3 万三角 —— 所以按"形状整份入块，
## 跨块的才逐三角筛"归集，不需要全量逐三角循环。
##
## 缠绕：Recast 只把"朝上"的三角当可走面（探针：反向缠绕的地板烘出来是空的）。
## Unity 导出的碰撞面朝向不统一，于是每块的碰撞面正反各喂一份：地板总有一份朝上，
## 墙体正反都是竖直面，照样是障碍。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")


## 把 root 下所有 ConcavePolygonShape3D 的世界三角面按块归集。
## 返回 { Vector2i: Array[PackedVector3Array] }（分片存放：Packed 数组是值类型，
## 往字典里的数组上 append 会触发整份拷贝，分片挂在普通 Array 上就没这个问题）。
## `only` 非空时只收这些块（键为 Vector2i）。
static func bucket_shapes(root: Node, only: Dictionary = {}) -> Dictionary:
	var buckets := {}
	var pad := NavDefs.BORDER + NavDefs.GEOM_MARGIN
	for n in root.find_children("*", "CollisionShape3D", true, false):
		var cs := n as CollisionShape3D
		if cs.disabled or not (cs.shape is ConcavePolygonShape3D):
			continue
		var f: PackedVector3Array = cs.global_transform * (cs.shape as ConcavePolygonShape3D).get_faces()
		if f.is_empty():
			continue
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for v in f:
			if v.x < mn.x: mn.x = v.x
			if v.z < mn.y: mn.y = v.z
			if v.x > mx.x: mx.x = v.x
			if v.z > mx.y: mx.y = v.z
		var c0 := NavDefs.chunk_of(Vector3(mn.x - pad, 0.0, mn.y - pad))
		var c1 := NavDefs.chunk_of(Vector3(mx.x + pad, 0.0, mx.y + pad))
		for cz in range(c0.y, c1.y + 1):
			for cx in range(c0.x, c1.x + 1):
				var c := Vector2i(cx, cz)
				if not NavDefs.valid(c):
					continue
				if not only.is_empty() and not only.has(c):
					continue
				var piece := f
				if c0 != c1:
					piece = _clip_to(f, NavDefs.geom_rect(c))
					if piece.is_empty():
						continue
				if not buckets.has(c):
					buckets[c] = []
				(buckets[c] as Array).append(piece)
	return buckets


## 只留与 rect 有交叠的三角（按三角的 XZ 包围盒判定，整三角保留，不裁剪）
static func _clip_to(f: PackedVector3Array, r: Rect2) -> PackedVector3Array:
	var out := PackedVector3Array()
	var x0 := r.position.x
	var z0 := r.position.y
	var x1 := r.end.x
	var z1 := r.end.y
	for i in range(0, f.size(), 3):
		var a := f[i]
		var b := f[i + 1]
		var c := f[i + 2]
		if maxf(a.x, maxf(b.x, c.x)) < x0 or minf(a.x, minf(b.x, c.x)) > x1:
			continue
		if maxf(a.z, maxf(b.z, c.z)) < z0 or minf(a.z, minf(b.z, c.z)) > z1:
			continue
		out.append(a)
		out.append(b)
		out.append(c)
	return out


static func tri_count(pieces: Array) -> int:
	var n := 0
	for p in pieces:
		n += (p as PackedVector3Array).size() / 3
	return n


## 同一组三角的反向缠绕副本
static func reversed(f: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(f.size())
	for i in range(0, f.size(), 3):
		out[i] = f[i]
		out[i + 1] = f[i + 2]
		out[i + 2] = f[i + 1]
	return out


## 地形高度场在 rect 内的三角面（缠绕与探针里能烘出多边形的那种一致：朝上）
static func terrain_faces(th: Resource, r: Rect2) -> PackedVector3Array:
	var out := PackedVector3Array()
	if th == null:
		return out
	var w: int = th.width
	var d: int = th.depth
	var cell: float = th.cell_size
	var org: Vector2 = (th.world_rect as Rect2).position
	var hs: PackedFloat32Array = th.heights
	var anti := bool(th.get("anti_diagonal"))
	if w < 2 or d < 2 or hs.size() < w * d:
		return out
	var i0 := clampi(int(floor((r.position.x - org.x) / cell)), 0, w - 2)
	var i1 := clampi(int(ceil((r.end.x - org.x) / cell)), 0, w - 2)
	var j0 := clampi(int(floor((r.position.y - org.y) / cell)), 0, d - 2)
	var j1 := clampi(int(ceil((r.end.y - org.y) / cell)), 0, d - 2)
	if i1 < i0 or j1 < j0:
		return out
	out.resize((i1 - i0 + 1) * (j1 - j0 + 1) * 6)
	var k := 0
	for j in range(j0, j1 + 1):
		var z0 := org.y + float(j) * cell
		var z1 := z0 + cell
		for i in range(i0, i1 + 1):
			var x0 := org.x + float(i) * cell
			var x1 := x0 + cell
			var a := Vector3(x0, hs[i + j * w], z0)
			var b := Vector3(x1, hs[i + 1 + j * w], z0)
			var c := Vector3(x1, hs[i + 1 + (j + 1) * w], z1)
			var e := Vector3(x0, hs[i + (j + 1) * w], z1)
			if anti:
				out[k] = a; out[k + 1] = b; out[k + 2] = e
				out[k + 3] = b; out[k + 4] = c; out[k + 5] = e
			else:
				out[k] = a; out[k + 1] = b; out[k + 2] = c
				out[k + 3] = a; out[k + 4] = c; out[k + 5] = e
			k += 6
	return out


## 组一块的源几何：碰撞面正反两份 + 地形 + 投影阻挡（A-04 的可破坏墙 / 关门用）
static func build_source(pieces: Array, th: Resource, c: Vector2i,
		blockers: Array = []) -> NavigationMeshSourceGeometryData3D:
	var sg := NavigationMeshSourceGeometryData3D.new()
	for p in pieces:
		var f := p as PackedVector3Array
		sg.add_faces(f, Transform3D())
		sg.add_faces(reversed(f), Transform3D())
	sg.add_faces(terrain_faces(th, NavDefs.geom_rect(c)), Transform3D())
	# blockers: [{ "aabb": AABB }]，按 AABB 底面四点投影成竖直阻挡体
	for b in blockers:
		var box: AABB = (b as Dictionary).get("aabb", AABB())
		if not box.has_volume():
			continue
		var p0 := box.position
		var p1 := box.end
		sg.add_projected_obstruction(PackedVector3Array([
			Vector3(p0.x, p0.y, p0.z), Vector3(p1.x, p0.y, p0.z),
			Vector3(p1.x, p0.y, p1.z), Vector3(p0.x, p0.y, p1.z)]), p0.y, box.size.y, true)
	return sg
