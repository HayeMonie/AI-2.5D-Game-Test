extends RefCounted
## Fit an orthographic architectural view, using the real panel bounds and viewport
## aspect. World units per pixel must be identical along both screen axes.

static func append_box(points: PackedVector3Array, origin: Vector3, size: Vector3) -> void:
	for dx in [-0.5, 0.5]:
		for dy in [0.0, 1.0]:
			for dz in [-0.5, 0.5]:
				points.append(origin + Vector3(size.x * dx, size.y * dy, size.z * dz))


static func fit(points: PackedVector3Array, basis: Basis, viewport_size: Vector2,
		panel_rect: Rect2, zoom: float) -> Dictionary:
	var anchor := points[0]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var min_z := INF
	var max_z := -INF
	for point in points:
		var local := point - anchor
		var image := Vector2(local.dot(basis.x), local.dot(basis.y))
		lo = lo.min(image)
		hi = hi.max(image)
		var z := local.dot(basis.z)
		min_z = minf(min_z, z)
		max_z = maxf(max_z, z)
	var span := (hi - lo).max(Vector2.ONE)
	var mid := (hi + lo) * 0.5
	var pixels := Rect2(Vector2.ZERO, viewport_size.max(Vector2.ONE))
	var inner := pixels.grow(-minf(18.0, minf(pixels.size.x, pixels.size.y) * 0.03))
	var safe := inner
	var covered := pixels.intersection(panel_rect.grow(10.0))
	if covered.has_area():
		var left := Rect2(inner.position, Vector2(maxf(0.0, covered.position.x - inner.position.x), inner.size.y))
		var below := Rect2(Vector2(inner.position.x, covered.end.y), Vector2(inner.size.x, maxf(0.0, inner.end.y - covered.end.y)))
		var left_scale := _scaled_pixels(left, span)
		var below_scale := _scaled_pixels(below, span)
		if maxf(left_scale, below_scale) > 0.0:
			safe = left if left_scale >= below_scale else below
	var px_per_m := maxf(0.01, _scaled_pixels(safe, span) * 0.94 / zoom)
	var shift := (safe.get_center() - pixels.get_center()) / px_per_m
	var center := anchor + basis.x * (mid.x - shift.x) + basis.y * (mid.y + shift.y)
	# Follow the depth centroid, not the arbitrary first corner used as the origin.
	center += basis.z * ((min_z + max_z) * 0.5)
	return {"center": center, "height": pixels.size.y / px_per_m, "distance": maxf(80.0, (max_z - min_z) * 0.5 + 48.0)}


static func _scaled_pixels(rect: Rect2, extents: Vector2) -> float:
	return minf(rect.size.x / extents.x, rect.size.y / extents.y)
