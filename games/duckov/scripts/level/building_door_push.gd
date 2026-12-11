extends RefCounted
## Contacts between moving entrance panels and upright avatar capsules. Door motion is
## authored (including roll-up); the actor's own physics body tests every escape path.

const SKIN := 0.012
const SAMPLE_SPAN := 0.12
const Feel := preload("res://games/duckov/scripts/feel_tuning.gd")
var _panels: Array[Dictionary] = []
var _door_bodies: Array[RID] = []


func add_leaf(leaf: Node3D, index: int) -> void:
	for child in leaf.find_children("*", "CollisionShape3D", true, false):
		var shape := child as CollisionShape3D
		if shape.disabled or shape.shape == null:
			continue
		var bounds: AABB
		if shape.shape is BoxShape3D:
			var size := (shape.shape as BoxShape3D).size
			bounds = AABB(-size * 0.5, size)
		else:
			var mesh := shape.shape.get_debug_mesh()
			if mesh == null:
				continue
			bounds = mesh.get_aabb()
		var local := leaf.global_transform.affine_inverse() * shape.global_transform
		add_box(index, local, bounds)
		add_body(shape.get_parent() as PhysicsBody3D)


func add_box(index: int, local: Transform3D, bounds: AABB) -> void:
	_panels.append({"index":index, "local":local.translated_local(bounds.get_center()), "half":bounds.size * .5})


func add_body(body: PhysicsBody3D) -> void:
	if body != null and not _door_bodies.has(body.get_rid()):
		_door_bodies.append(body.get_rid())


func panel_body_rids() -> Array[RID]:
	return _door_bodies.duplicate()


func _boxes(poses: Array[Transform3D]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for panel in _panels:
		var t: Transform3D = poses[panel.index] * panel.local
		var half: Vector3 = t.basis.get_scale().abs() * panel.half
		var rot := t.basis.orthonormalized()
		result.append({"t":Transform3D(rot,t.origin), "h":half})
	return result


func steps(start: Array[Transform3D], finish: Array[Transform3D]) -> int:
	var span := 0.
	for panel in _panels:
		var a: Transform3D = start[panel.index] * panel.local
		var b: Transform3D = finish[panel.index] * panel.local
		var h: Vector3 = panel.half
		# Upper bound on the travel of any corner, including a retracting curtain.
		span = maxf(span, a.origin.distance_to(b.origin) + a.basis.x.distance_to(b.basis.x)*h.x + a.basis.y.distance_to(b.basis.y)*h.y + a.basis.z.distance_to(b.basis.z)*h.z)
	return maxi(1, ceili(span / SAMPLE_SPAN))


# Signed horizontal separation from an oriented box. The capsule rounds off at its
# head and feet: a shutter above eye height must not kick a player a full radius.
func _gap(box: Dictionary, center: Vector3, radius: float, height: float) -> float:
	var t: Transform3D = box.t
	var h: Vector3 = box.h
	var p := t.inverse() * center
	var dy := maxf(absf(p.y) - h.y - maxf(0, height*.5-radius), 0.)
	if dy >= radius + SKIN:
		return INF
	var r := sqrt(maxf(0., (radius+SKIN)**2 - dy*dy))
	var edge := Vector2(absf(p.x)-h.x, absf(p.z)-h.z)
	return edge.max(Vector2.ZERO).length() + minf(maxf(edge.x, edge.y), 0.) - r


func _free(boxes: Array[Dictionary], center: Vector3, r: float, h: float) -> bool:
	for box in boxes:
		if _gap(box, center, r, h) < -0.00005:
			return false
	return true


func _cast(actor: CharacterBody3D, origin: Vector3, delta: Vector3, hit: PhysicsTestMotionResult3D = null) -> bool:
	var params := PhysicsTestMotionParameters3D.new()
	params.from = actor.global_transform
	params.from.origin = origin
	params.motion = delta
	params.margin = .001
	params.exclude_bodies = _door_bodies
	return not PhysicsServer3D.body_test_motion(actor.get_rid(), params, hit)


func _try_move(actor: CharacterBody3D, motion: Vector3) -> bool:
	var at := actor.global_position
	var hit := PhysicsTestMotionResult3D.new()
	if _cast(actor, at, motion, hit):
		actor.global_position += motion
		return true
	# Thresholds and raised room floors can be a few centimetres higher on one side.
	# Check the entire capsule upwards, across, then down. Never step onto furniture.
	if hit.get_collision_normal().y < .18:
		return false
	var obstacle := hit.get_collider() as Node
	if obstacle != null and obstacle.is_in_group(&"no_auto_step"):
		return false
	var lift := clampf(hit.get_collision_point().y - at.y + .025, .025, minf(.26, Feel.STEP_HEIGHT))
	var up := Vector3.UP * lift
	if not _cast(actor, at, up) or not _cast(actor, at+up, motion):
		return false
	var finish := at + up + motion
	var landing := PhysicsTestMotionResult3D.new()
	if _cast(actor, finish, -up, landing):
		actor.global_position = at + motion
	elif landing.get_collision_normal().y >= .18:
		actor.global_position = finish + landing.get_travel()
	else:
		return false
	return true


func push(actors: Array[Node], poses: Array[Transform3D], previous: Array[Transform3D]) -> bool:
	var boxes := _boxes(poses)
	var prior := _boxes(previous)
	var moved: Dictionary = {}
	for node in actors:
		var actor := node as CharacterBody3D
		if actor == null:
			continue
		var collider := actor.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if collider == null or collider.disabled or not collider.shape is CapsuleShape3D:
			continue
		var capsule := collider.shape as CapsuleShape3D
		var s := collider.global_basis.get_scale().abs()
		var r := capsule.radius * maxf(s.x,s.z)
		var h := capsule.height * s.y
		var at := collider.global_position
		if _free(boxes, at, r, h):
			continue
		moved[actor] = actor.global_position
		if not _separate(actor, boxes, prior, at, r, h):
			# A substep is atomic for all avatars. One pinned actor must not leave a
			# second avatar displaced by a panel that did not actually advance.
			for body: CharacterBody3D in moved:
				body.global_position = moved[body]
			return false
	return true


func _separate(actor: CharacterBody3D, boxes: Array[Dictionary], prior: Array[Dictionary], at: Vector3, r: float, h: float) -> bool:
	var contact: Dictionary
	var gap := INF
	for box in boxes:
		var d := _gap(box, at, r, h)
		if d < gap:
			gap = d
			contact = box
	var t: Transform3D = contact.t
	var half: Vector3 = contact.h
	var p := t.inverse() * at
	var foot := Vector3(clampf(p.x,-half.x,half.x),p.y,clampf(p.z,-half.z,half.z))
	var normal := t.basis * (p - foot)
	if normal.length_squared() < 0.000001:
		normal = t.basis.x * (1 if p.x >= 0 else -1) if half.x-absf(p.x)<half.z-absf(p.z) else t.basis.z * (1 if p.z>=0 else -1)
	normal = normal.normalized()
	# The normal handles unconstrained contact immediately. At a jamb or between two
	# meeting leaves, try directions around the tip. Never jump through the old leaf.
	for turn in [0, 15, -15, 30, -30, 45, -45, 60, -60, 75, -75, 90, -90, 105, -105, 120, -120, 150, -150, 180]:
		var dir := normal.rotated(Vector3.UP, deg_to_rad(float(turn)))
		var lo := 0.
		var hi := maxf(.004, -gap+.001)
		while hi <= r*3.0+.25 and not _free(boxes, at + dir*hi, r, h):
			lo = hi
			hi = hi*1.55+.003
		if hi > r*3.0+.25:
			continue
		for j in 8:
			var mid := (lo+hi)*.5
			if _free(boxes,at+dir*mid,r,h):
				hi = mid
			else:
				lo = mid
		var motion := dir * (hi+.0005)
		# Large tangential escapes need intermediate checks against the previous pose.
		var safe := true
		var checks := maxi(1,ceili(motion.length()/.06))
		for box in prior:
			var old_gap := minf(0.,_gap(box,at,r,h)) - .002
			for j in range(1, checks+1):
				if _gap(box, at + motion*(float(j)/checks), r,h) < old_gap:
					safe = false
					break
			if not safe:
				break
		if safe and _try_move(actor,motion):
			return true
	return false
