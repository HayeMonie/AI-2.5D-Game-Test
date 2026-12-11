extends RefCounted
## Optical sight in building coordinates, independent of camera cutaways and collision.
## Trace the actual wall, frame, furniture and moving leaf triangles, even when the
## camera has hidden a mesh. Only glazing with an explicit optical identity transmits.
const Glazing := preload("res://games/duckov/scripts/level/building_glazing.gd")
const WindowOpenings := preload("res://games/duckov/scripts/level/preview_window_openings.gd")
const SAMPLES := 81
const HALF_ANGLE := 0.82
const REACH := 11.0
const EYE_HEIGHT := 1.50
const PERIOD := 1.0 / 24.0

var eye := Vector2.ZERO
var forward := Vector2.DOWN
var texture: ImageTexture
var lengths := PackedFloat32Array()
var floor_y := 0.0
var _site: Node3D
var _solids: Array[Solid] = []
var _elapsed := PERIOD
var _sampled := false
var _object_only := false

class Solid:
	var node: MeshInstance3D
	var triangles: TriangleMesh
	var inverse: Transform3D
	var box: AABB
	var moving := false
	var enabled := true
	var last_pose := Transform3D.IDENTITY

	func refresh(site_inverse: Transform3D, height: float) -> void:
		last_pose = node.global_transform
		var to_site := site_inverse * node.global_transform
		box = to_site * node.get_aabb()
		enabled = height >= box.position.y and height <= box.end.y
		if enabled:
			inverse = to_site.affine_inverse()

func setup(site: Node3D, geometry: Array[MeshInstance3D], floor_level: float, object_only := false) -> void:
	_site = site
	_object_only = object_only
	floor_y = floor_level
	var inv := site.global_transform.affine_inverse()
	var doors := site.get_node_or_null("Doors")
	if doors == null: doors = site.get_node_or_null("Door")
	for node in geometry:
		if node.mesh == null: continue
		var solid := Solid.new()
		solid.node = node
		solid.moving = (doors != null and doors.is_ancestor_of(node)) or node.has_meta(&"sight_moving")
		solid.refresh(inv, floor_y + EYE_HEIGHT)
		if not solid.enabled and not solid.moving: continue
		var opaque := ArrayMesh.new()
		var clear: Array[int] = []
		for i in node.mesh.get_surface_count():
			if Glazing.is_clear(node, i): clear.append(i)
		if _object_only and not solid.moving and not clear.is_empty():
			solid.triangles = WindowOpenings.bake(node.mesh, inv * node.global_transform, floor_y + EYE_HEIGHT, clear)
		elif not clear.is_empty():
			for i in node.mesh.get_surface_count():
				if not Glazing.is_clear(node, i) and node.mesh.surface_get_primitive_type(i) == Mesh.PRIMITIVE_TRIANGLES:
					opaque.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, node.mesh.surface_get_arrays(i))
			if not opaque.get_surface_count(): continue
			solid.triangles = opaque.generate_triangle_mesh()
		else:
			solid.triangles = node.mesh.generate_triangle_mesh()
		if solid.triangles != null: _solids.append(solid)
	if _object_only: return
	lengths.resize(SAMPLES)
	lengths.fill(0.0)
	texture = ImageTexture.create_from_image(_image())

func _image() -> Image:
	return Image.create_from_data(SAMPLES, 1, false, Image.FORMAT_RF, lengths.to_byte_array())

func sample(feet_local: Vector3, forward_local: Vector3, dt: float, snap: bool) -> void:
	_elapsed += dt
	if not _object_only and _elapsed < PERIOD and not snap: return
	_elapsed = 0.0
	var at := Vector2(feet_local.x, feet_local.z)
	var way := Vector2(forward_local.x, forward_local.z).normalized()
	if way.is_zero_approx(): way = Vector2.DOWN
	var changed := not _sampled or snap or eye.distance_squared_to(at) > .000004 or forward.dot(way) < .999996
	var inv := _site.global_transform.affine_inverse()
	for solid in _solids:
		if solid.moving and not solid.last_pose.is_equal_approx(solid.node.global_transform):
			solid.refresh(inv, floor_y + EYE_HEIGHT)
			changed = true
	if not changed: return
	_sampled = true
	eye = at
	forward = way
	if _object_only: return
	var origin := Vector3(eye.x, floor_y + EYE_HEIGHT, eye.y)
	for i in SAMPLES:
		var angle := lerpf(-HALF_ANGLE, HALF_ANGLE, float(i) / (SAMPLES - 1))
		var dir := forward.rotated(angle)
		var dir3 := Vector3(dir.x, 0, dir.y)
		var end := origin + dir3 * REACH
		var distance := REACH
		for solid in _solids:
			if not solid.enabled or solid.box.intersects_segment(origin, end) == null: continue
			var local_start := solid.inverse * origin
			var hit := solid.triangles.intersect_segment(local_start, solid.inverse * end)
			if hit.is_empty(): continue
			var hit_point: Vector3 = hit["position"]
			# Transform along this ray; also works for scaled windows and roll doors.
			var t := (hit_point - local_start).length() / maxf((solid.inverse.basis * dir3).length(), .00001)
			distance = minf(distance, t)
			end = origin + dir3 * distance
		lengths[i] = distance
	texture.update(_image())

func sees(at: Vector2) -> bool:
	var delta := at - eye
	if _object_only:
		if not in_cone(delta, forward): return false
		var start := Vector3(eye.x, floor_y + EYE_HEIGHT, eye.y)
		var end := Vector3(at.x, start.y, at.y)
		for solid in _solids:
			if not solid.enabled or solid.box.intersects_segment(start, end) == null: continue
			if not solid.triangles.intersect_segment(solid.inverse * start, solid.inverse * end).is_empty():
				return false
		return true
	var angle := forward.angle_to(delta)
	if absf(angle) >= HALF_ANGLE: return false
	var u := (angle / HALF_ANGLE * .5 + .5) * (SAMPLES - 1)
	var sample_index := clampi(int(u), 0, SAMPLES - 2)
	var a := lengths[sample_index]
	var b := lengths[sample_index + 1]
	var reach := lerpf(a, b, u - sample_index) if absf(a - b) < .45 else minf(a, b)
	return delta.length() <= reach + .025

static func in_cone(delta: Vector2, facing: Vector2) -> bool:
	return delta.length_squared() <= REACH * REACH and (delta.is_zero_approx() or facing.dot(delta.normalized()) >= cos(HALF_ANGLE))

func sees_bounds(bounds: Rect2) -> bool:
	# Props become visible as soon as the edge nearest the opening is observable.
	for u in [0.05, 0.5, 0.95]:
		for v in [0.05, 0.5, 0.95]:
			if sees(bounds.position + bounds.size * Vector2(u, v)): return true
	return false
