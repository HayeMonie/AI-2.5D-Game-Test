extends RefCounted
## Bake an optical cross section at eye height for a stationary glazed wall.
## Only bridge adjacent panes of the same wall; an opaque door or another wall
## has its own collider for sight and can still block the entire opening.
const JOIN_GAP := 0.16 # maximum width of a mullion between two clear panes, metres
const FRAME_DEPTH := 0.14 # accounts for the frame projecting in front of the glass

class Pane:
	var start: Vector2
	var axis: Vector2
	var span: float
	func _init(a: Vector2, b: Vector2) -> void:
		start = a
		span = a.distance_to(b)
		axis = (b - a) / span

	func join(other: Pane) -> bool:
		var end := other.start + other.axis * other.span
		if absf(axis.dot(other.axis)) < 0.999 or maxf(absf(axis.cross(other.start - start)), absf(axis.cross(end - start))) > 0.08:
			return false
		var lo := axis.dot(other.start - start)
		var hi := axis.dot(end - start)
		if minf(lo, hi) > span + JOIN_GAP or maxf(lo, hi) < -JOIN_GAP:
			return false
		var begin := minf(0., minf(lo, hi))
		span = maxf(span, maxf(lo, hi)) - begin
		start += axis * begin
		return true

	## Return the parametric interval where this opaque edge is inside the window.
	func clip(a: Vector2, b: Vector2) -> Vector2:
		var step := b - a
		var offset := a - start
		var t := Vector2(0., 1.)
		for slab: Vector4 in [Vector4(axis.dot(offset), axis.dot(step), 0., span),
				Vector4(axis.cross(offset), axis.cross(step), -FRAME_DEPTH, FRAME_DEPTH)]:
			if absf(slab.y) < 0.00001:
				if slab.x < slab.z or slab.x > slab.w: return Vector2(1., 0.)
			else:
				var first := (slab.z - slab.x) / slab.y
				var last := (slab.w - slab.x) / slab.y
				t = Vector2(maxf(t.x, minf(first, last)), minf(t.y, maxf(first, last)))
		return t

static func _slice(mesh: Mesh, surface: int, xf: Transform3D, height: float) -> PackedVector2Array:
	var edges := PackedVector2Array()
	var arrays := mesh.surface_get_arrays(surface)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	# Transform shared vertices once, regardless of their triangle count.
	for i in verts.size(): verts[i] = xf * verts[i]
	for base in range(0, indices.size() if not indices.is_empty() else verts.size(), 3):
		var hits := PackedVector2Array()
		for k in 3:
			var j := base + k
			var next := base + (k + 1) % 3
			var a := verts[indices[j] if not indices.is_empty() else j]
			var b := verts[indices[next] if not indices.is_empty() else next]
			if (a.y > height) == (b.y > height): continue
			var p := a.lerp(b, (height - a.y) / (b.y - a.y))
			hits.append(Vector2(p.x, p.z))
		if hits.size() == 2 and hits[0].distance_squared_to(hits[1]) > 0.0000001:
			edges.append_array(hits)
	return edges

static func bake(mesh: Mesh, xf: Transform3D, height: float, clear: Array[int]) -> TriangleMesh:
	var panes: Array[Pane] = []
	var walls := PackedVector2Array()
	for i in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
		var edges := _slice(mesh, i, xf, height)
		if i not in clear:
			walls.append_array(edges)
			continue
		for j in range(0, edges.size(), 2):
			var pane := Pane.new(edges[j], edges[j + 1])
			# Merge until stable: triangle order need not follow window order.
			var k := 0
			while k < panes.size():
				if pane.join(panes[k]):
					panes.remove_at(k)
					k = 0
				else: k += 1
			panes.append(pane)
	var faces := PackedVector3Array()
	var inverse := xf.affine_inverse()
	for j in range(0, walls.size(), 2):
		var a := walls[j]
		var b := walls[j + 1]
		var keep: Array[Vector2] = [Vector2(0., 1.)]
		for pane in panes:
			if pane.span < .20: continue # end cap across the thickness of a pane
			var cut := pane.clip(a, b)
			if cut.x >= cut.y: continue
			var next: Array[Vector2] = []
			for run in keep:
				if cut.x > run.x: next.append(Vector2(run.x, minf(run.y, cut.x)))
				if cut.y < run.y: next.append(Vector2(maxf(run.x, cut.y), run.y))
			keep = next
		for run in keep:
			var p := a.lerp(b, run.x)
			var q := a.lerp(b, run.y)
			if p.distance_squared_to(q) < 0.0000001: continue
			var l := inverse * Vector3(p.x, height - .05, p.y)
			var h := inverse * Vector3(p.x, height + .05, p.y)
			var r := inverse * Vector3(q.x, height - .05, q.y)
			var s := inverse * Vector3(q.x, height + .05, q.y)
			faces.append_array(PackedVector3Array([l, h, r, r, h, s]))
	if faces.is_empty(): return null
	var triangles := TriangleMesh.new()
	return triangles if triangles.create_from_faces(faces) else null
