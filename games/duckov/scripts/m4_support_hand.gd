extends RefCounted
## Left hand follows the fitted visual piece; the right hand still drives the weapon.
const MagazinePose := preload("res://games/duckov/scripts/m4_mag_hand_pose.gd")
const CONTACT := "SupportContact_L"
const CRADLE := [
	Quaternion(.1247,.2733,.2286,.926), Quaternion(-.0003,.5603,0,.8283), Quaternion(0,.4284,0,.9036),
	Quaternion(.0166,.3863,.24,.8904), Quaternion(.0102,.6804,-.0125,.7327), Quaternion(-.0374,0,0,.9993),
	Quaternion(-.0618,.4754,.1828,.8583), Quaternion(.003,.6168,-.0027,.7871), Quaternion(0,-.0237,.0002,.9997),
	Quaternion(-.1527,.5289,.1119,.8273), Quaternion(.0089,.464,-.0048,.8858), Quaternion(0,.1134,-.0023,.9935),
	Quaternion(.7609,.0065,-.2378,.6037), Quaternion(.0239,-.0968,.0494,.9938), Quaternion(.0239,-.0968,.0494,.9938),
]
## The palm sits farther back on the angled low-profile grip.
const LOW_PROFILE := {"grip_all_rec_2": .50, "grip_all_rec_5": .50, "grip_all_sca_2": .35}
const BLEND_SECONDS := .14

var source := ""
var thumb_profile := ""
var weight := 0.0
var contact_world := Transform3D.IDENTITY
var palm_error := INF
var _target := Transform3D.IDENTITY
var _frame := Transform3D.IDENTITY
var _vertical := false
var _grip_mix := 0.0
var _thumb_goal: Array[Quaternion] = []
var _thumb_pose: Array[Quaternion] = []
var _finger_goal: Array[Quaternion] = []
var _finger_adjust: Array[Quaternion] = []
var _relief_goal := Vector3.ZERO
var _relief := Vector3.ZERO
var _wrist_goal := Quaternion.IDENTITY
var _wrist_turn := Quaternion.IDENTITY
var _neutral_goal := 0.0
var _neutral_mix := 0.0
var _field_instance := 0
var _clavicle := -1
var _digits: Array[int] = []
var _previous: Dictionary = {}
var _palm_in_hand := Vector3.ZERO
var _marker_goal := Vector3.ZERO
var _marker_shift := Vector3.ZERO
var _metacarpal_dir := Vector3.RIGHT


func bind(sk: Skeleton3D) -> void:
	_digits.clear()
	_previous.clear()
	_clavicle = sk.find_bone("clavicle_l")
	for finger in ["index", "middle", "ring", "pinky", "thumb"]:
		for joint in ["01", "02", "03"]:
			_digits.append(sk.find_bone("%s_%s_l" % [finger, joint]))
	if not _digits.has(-1):
		var knuckles := (sk.get_bone_rest(_digits[3]).origin + sk.get_bone_rest(_digits[6]).origin) * .5
		_metacarpal_dir = knuckles.normalized()
		# The Warducks hand points along local +X; local -Z faces the contact surface.
		_palm_in_hand = knuckles * .62 + Vector3.FORWARD * knuckles.length() * .16


func has_target() -> bool:
	return not source.is_empty()


func palm_marker() -> Vector3:
	return _palm_in_hand + _marker_shift


func configure(build: Variant, model: Node3D, field: Node3D) -> void:
	var old_source := source
	source = ""
	thumb_profile = ""
	if build == null or build.assembly == null or field == null or not field.has_meta(&"visual_support_grips"):
		weight = 0.0
		return
	var attach := model.get_node_or_null("Attach") as Node3D
	if attach == null:
		weight = 0.0
		return
	for key in ["foregrip", "handguard"]:
		var part: Variant = build.get_node_part(key)
		if part == null:
			continue
		var visual := attach.get_node_or_null(NodePath(part.id)) as MeshInstance3D
		if visual == null or visual.mesh == null:
			continue
		var mounted := attach.transform * visual.transform
		var vertical: bool = key == "foregrip" and part.id not in LOW_PROFILE
		var authored: Variant = part.child_sockets.get(CONTACT)
		if authored is Transform3D:
			_target = mounted * authored
		elif key == "foregrip":
			_target = accessory_contact(visual.mesh, mounted, vertical, float(LOW_PROFILE.get(part.id, .50)))
		else:
			continue
		_target.basis = _target.basis.orthonormalized()
		source = part.id
		_vertical = vertical
		var instance := field.get_instance_id()
		_select_thumb(build, field, part.id if key == "foregrip" else "")
		if old_source.is_empty() or _field_instance != instance:
			_frame = _target
			_grip_mix = float(_vertical)
			weight = 0.0
			_thumb_pose.assign(_thumb_goal)
			_finger_adjust.assign(_finger_goal)
			_relief = _relief_goal
			_wrist_turn = _wrist_goal
			_neutral_mix = _neutral_goal
			_marker_shift = _marker_goal
		_field_instance = instance
		return
	weight = 0.0


func _select_thumb(build: Variant, field: Node3D, grip: String) -> void:
	_thumb_goal.clear()
	_finger_goal.resize(12)
	_finger_goal.fill(Quaternion.IDENTITY)
	if _finger_adjust.is_empty():
		_finger_adjust.assign(_finger_goal)
	_relief_goal = Vector3.ZERO
	_wrist_goal = Quaternion.IDENTITY
	_neutral_goal = 0.0
	_marker_goal = Vector3.ZERO
	var guard: Variant = build.get_node_part("handguard")
	if guard == null or not field.has_meta(&"visual_thumb_poses"):
		_thumb_pose.clear()
		return
	var id := str(guard.id) + "|" + grip
	var table: Dictionary = field.get_meta(&"visual_thumb_poses")
	var record: Dictionary = table.get(id, {})
	var rows: Array = record.get("rotations", [])
	if rows.size() != 3:
		_thumb_pose.clear()
		return
	for c in rows:
		if not c is Array or c.size() != 4:
			_thumb_goal.clear()
			_thumb_pose.clear()
			return
		var q := Quaternion(float(c[0]),float(c[1]),float(c[2]),float(c[3]))
		if not q.is_finite() or q.length_squared() < .01:
			_thumb_goal.clear()
			_thumb_pose.clear()
			return
		_thumb_goal.append(q.normalized())
	thumb_profile = id
	var wrist: Array = record.get("wrist", [])
	if wrist.size() == 4:
		var q := Quaternion(float(wrist[0]),float(wrist[1]),float(wrist[2]),float(wrist[3]))
		if q.is_finite() and q.length_squared() > .01:
			_wrist_goal = q.normalized()
			_neutral_goal = 1.0 if record.get("neutral_wrist", false) == true else 0.0
	var marker: Array = record.get("palm_marker_shift", [])
	if _neutral_goal > 0.0 and marker.size() == 3:
		var point := Vector3(float(marker[0]),float(marker[1]),float(marker[2]))
		if point.is_finite():
			_marker_goal = point.limit_length(_palm_in_hand.length()*.35)
	var fingers: Array = record.get("finger_adjust", [])
	if _neutral_goal > 0.0 and fingers.size() == 12:
		for i in 12:
			var v: Variant = fingers[i]
			if v is Array and v.size() == 4:
				var q := Quaternion(float(v[0]),float(v[1]),float(v[2]),float(v[3]))
				if q.is_finite() and q.length_squared() > .01:
					_finger_goal[i] = q.normalized()
	var offset: Array = record.get("offset", [])
	if offset.size() == 3:
		var local_offset := Vector3(float(offset[0]),float(offset[1]),float(offset[2]))
		if local_offset.is_finite():
			_relief_goal = local_offset.limit_length(.026)
	if _thumb_pose.is_empty():
		_thumb_pose.assign(_thumb_goal)


static func guard_contact(mesh: Mesh, along: float) -> Transform3D:
	return _surface_frame(mesh, Transform3D.IDENTITY, 2, along, .020,
		Vector3(.46, -.886, 0).normalized(), Vector3(-.28, 0, .96).normalized())


static func accessory_contact(mesh: Mesh, fit: Transform3D, vertical: bool, station := .50) -> Transform3D:
	var bounds := fit * mesh.get_aabb()
	if vertical:
		return _surface_frame(mesh, fit, 1, bounds.position.y + bounds.size.y * .53, bounds.size.y * .11,
			Vector3(.96, 0, -.28).normalized(), Vector3(.28, 0, .96).normalized())
	return _surface_frame(mesh, fit, 2, lerpf(bounds.position.z, bounds.end.z, station), bounds.size.z * .14,
		Vector3(.40, -.916, 0).normalized(), Vector3(-.28, 0, .96).normalized())


static func _surface_frame(mesh: Mesh, fit: Transform3D, axis: int, at: float,
		band: float, outside: Vector3, along: Vector3) -> Transform3D:
	# Sample the visible surface, away from the attachment socket.
	var point := (fit * mesh.get_aabb()).get_center()
	var best := -INF
	for s in mesh.get_surface_count():
		for v: Vector3 in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			var p := fit * v
			if absf(p[axis] - at) > band:
				continue
			var score := p.dot(outside) - absf(p[axis] - at) * .24
			if score > best:
				point = p
				best = score
	if not is_finite(best):
		var bounds := fit * mesh.get_aabb()
		point.x = bounds.end.x
		point[axis] = at
	var x := along.slide(outside).normalized()
	return Transform3D(Basis(x, outside.cross(x).normalized(), outside), point)


func restore(sk: Skeleton3D) -> void:
	# Undo last frame's overlay before sampling the base animation.
	for id in _previous:
		sk.set_bone_pose_rotation(id, _previous[id])
	_previous.clear()


func sample(sk: Skeleton3D, arm: Array[int], solver: Object, model: Node3D,
		allowed: bool, reloading: bool, phase: float, dt: float) -> void:
	palm_error = INF
	if not has_target() or not allowed or arm.size() != 4 or arm.has(-1) or _digits.has(-1) or _digits.is_empty():
		weight = 0.0
		return
	var mix := minf(dt / .065, 1.0)
	_frame = _frame.interpolate_with(_target, mix)
	_grip_mix = move_toward(_grip_mix, float(_vertical), dt / BLEND_SECONDS)
	_relief = _relief.lerp(_relief_goal, mix)
	_wrist_turn = _wrist_turn.slerp(_wrist_goal, mix).normalized()
	_neutral_mix = move_toward(_neutral_mix, _neutral_goal, dt / BLEND_SECONDS)
	_marker_shift = _marker_shift.lerp(_marker_goal, mix)
	for i in _thumb_pose.size():
		_thumb_pose[i] = _thumb_pose[i].slerp(_thumb_goal[i], mix).normalized()
	for i in _finger_adjust.size():
		_finger_adjust[i] = _finger_adjust[i].slerp(_finger_goal[i], mix).normalized()
	var want := 1.0
	if reloading:
		want = (1.0 - smoothstep(0.0, MagazinePose.REACH_BEGIN, phase)
			+ smoothstep(MagazinePose.REACH_END, .98, phase))
	weight = minf(want, move_toward(weight, want, dt / BLEND_SECONDS))
	if weight <= 0.0:
		return
	for id in [arm[0], arm[1], arm[2], _clavicle]:
		if id >= 0:
			_previous[id] = sk.get_bone_pose_rotation(id)
	for id in _digits:
		_previous[id] = sk.get_bone_pose_rotation(id)

	var contact := _frame
	# Turn about the palm contact: the inverse palm-to-wrist offset below then
	# places the wrist. Rotating about the wrist would swing the whole hand off the grip.
	contact.basis = contact.basis * Basis(_wrist_turn)
	# Only profiles where the thumb web cannot clear by rotation need a small offset.
	contact.origin += _relief
	contact_world = model.global_transform * contact
	var desired := sk.global_transform.affine_inverse() * contact_world
	var wrist := arm[2]
	var before := sk.get_bone_global_pose(wrist)
	var want_basis := desired.basis.orthonormalized()
	var rotation := before.basis.orthonormalized().get_rotation_quaternion().slerp(want_basis.get_rotation_quaternion(), weight)
	# The calibrated marker is local to the palm; when the hand rolls, that
	# point follows the skin instead of translating the whole pose in gun space.
	var marker := palm_marker()
	var want_wrist := desired.origin - want_basis * marker
	var target_wrist := before.origin.lerp(want_wrist, weight)
	var neutral := _neutral_mix * weight
	var shoulder_hint := sk.get_bone_global_pose(arm[0]).origin
	var straight := Basis(rotation) * _metacarpal_dir
	if neutral < .99999 or not _solve_neutral_arm(sk, arm, target_wrist, straight, shoulder_hint):
		_extend_shoulder(sk, arm, target_wrist)
		before = sk.get_bone_global_pose(wrist)
		var finger_offset := sk.get_bone_global_pose(arm[3]).origin - before.origin
		solver.call("solve_support_hand", sk, arm[0], arm[1], wrist, arm[3], sk.to_global(target_wrist + finger_offset))
		if neutral > .00001 and neutral < .99999:
			var fore := sk.get_bone_global_pose(wrist).origin - sk.get_bone_global_pose(arm[1]).origin
			var hint := sk.get_bone_global_pose(arm[0]).origin.lerp(shoulder_hint, neutral)
			_solve_neutral_arm(sk, arm, sk.get_bone_global_pose(wrist).origin, fore.normalized().slerp(straight, neutral), hint)
	if neutral > .00001 and sk.get_bone_parent(wrist) == arm[1]:
		# Share axial roll with the forearm so a straight wrist does not wind up
		# all the skin at the hand seam. Rotation about this line keeps both joints fixed.
		var forearm := sk.get_bone_global_pose(arm[1])
		var axis := (sk.get_bone_global_pose(wrist).origin - forearm.origin).normalized()
		var rest_normal := (forearm.basis * sk.get_bone_rest(wrist).basis.z).slide(axis)
		var goal_normal := Basis(rotation).z.slide(axis)
		if rest_normal.length_squared() > .0001 and goal_normal.length_squared() > .0001:
			var roll := clampf(rest_normal.signed_angle_to(goal_normal, axis), -PI/3.0, PI/3.0)
			_set_global_rotation(sk, arm[1], Quaternion(axis, roll*neutral) * forearm.basis.orthonormalized().get_rotation_quaternion())
	_set_global_rotation(sk, wrist, rotation)
	for j in _digits.size():
		var q: Quaternion = CRADLE[j]
		if j >= 12 and _thumb_pose.size() == 3:
			q = _thumb_pose[j - 12]
		else:
			q = q.normalized().slerp(MagazinePose.FIELD_FINGERS[j], _grip_mix)
			if j < _finger_adjust.size():
				q = _finger_adjust[j] * q
		var id := _digits[j]
		sk.set_bone_pose_rotation(id, sk.get_bone_pose_rotation(id).slerp(q, weight).normalized())
	sk.force_update_all_bone_transforms()
	palm_error = sk.to_global(sk.get_bone_global_pose(wrist) * marker).distance_to(contact_world.origin)


func _solve_neutral_arm(sk: Skeleton3D, arm: Array[int], wrist: Vector3, forward: Vector3, shoulder_hint: Vector3) -> bool:
	# Work back from the wrist along the hand's actual metacarpals. First choose
	# the elbow; the clavicle and upper arm share the reach to that elbow.
	if _clavicle < 0 or sk.get_bone_parent(arm[0]) != _clavicle or forward.length_squared() < .0001:
		return false
	var root := sk.get_bone_global_pose(_clavicle).origin
	var shoulder := sk.get_bone_global_pose(arm[0]).origin
	var elbow := sk.get_bone_global_pose(arm[1]).origin
	var collar := root.distance_to(shoulder)
	var upper := shoulder.distance_to(elbow)
	var lower := elbow.distance_to(sk.get_bone_global_pose(arm[2]).origin)
	var dist := root.distance_to(wrist)
	if minf(minf(collar, upper), minf(lower, dist)) < .0001:
		return false
	var axis := (wrist-root)/dist
	dist = minf(dist, collar + upper + lower - .0001)
	wrist = root + axis * dist
	var dir := forward.normalized()
	var min_reach := absf(upper-collar) + .00005
	var max_reach := upper+collar - .00005
	var a := axis.angle_to(dir)
	var amin := acos(clampf((dist*dist+lower*lower-min_reach*min_reach)/(2.0*dist*lower), -1.0, 1.0))
	var amax := acos(clampf((dist*dist+lower*lower-max_reach*max_reach)/(2.0*dist*lower), -1.0, 1.0))
	var feasible := clampf(a, amin, amax)
	if absf(a - feasible) > .00001:
		var side := dir.slide(axis)
		if side.length_squared() < .000001:
			side = (wrist-elbow).slide(axis)
		if side.length_squared() < .000001:
			return false
		dir = axis*cos(feasible) + side.normalized()*sin(feasible)
	var elbow_goal := wrist - dir*lower
	var span := root.distance_to(elbow_goal)
	if span < .0001:
		return false
	var ray := (elbow_goal-root)/span
	var pole := (shoulder_hint-root).slide(ray)
	if pole.length_squared() < .000001:
		pole = (elbow-root).slide(ray)
	if pole.length_squared() < .000001:
		return false
	var along := clampf((collar*collar+span*span-upper*upper)/(2.0*span), -collar, collar)
	var shoulder_goal := root + ray*along + pole.normalized()*sqrt(maxf(0.0, collar*collar - along*along))
	_aim_link(sk, _clavicle, arm[0], shoulder_goal)
	_aim_link(sk, arm[0], arm[1], elbow_goal)
	_aim_link(sk, arm[1], arm[2], wrist)
	return true


func _aim_link(sk: Skeleton3D, joint: int, child: int, target: Vector3) -> void:
	var pose := sk.get_bone_global_pose(joint)
	var from := (sk.get_bone_global_pose(child).origin-pose.origin).normalized()
	var to := (target-pose.origin).normalized()
	_set_global_rotation(sk, joint, Quaternion(from, to) * pose.basis.orthonormalized().get_rotation_quaternion())
	sk.force_update_all_bone_transforms()


func _extend_shoulder(sk: Skeleton3D, arm: Array[int], target: Vector3) -> void:
	if _clavicle < 0 or sk.get_bone_parent(arm[0]) != _clavicle:
		return
	var shoulder := sk.get_bone_global_pose(arm[0]).origin
	var elbow := sk.get_bone_global_pose(arm[1]).origin
	var wrist := sk.get_bone_global_pose(arm[2]).origin
	var arm_length := shoulder.distance_to(elbow) + elbow.distance_to(wrist)
	var reach := arm_length - .012
	if target.distance_to(shoulder) <= reach:
		return
	var clavicle := sk.get_bone_global_pose(_clavicle)
	var ray := shoulder - clavicle.origin
	var desired := target - clavicle.origin
	var axis := ray.cross(desired)
	var denom := 2.0 * ray.length() * desired.length()
	if denom < .0001 or axis.length_squared() < .000001:
		return
	var reachable_angle := acos(clampf((ray.length_squared() + desired.length_squared() - reach * reach) / denom, -1.0, 1.0))
	var angle := ray.angle_to(desired)
	var correction := clampf(angle - reachable_angle, 0.0, deg_to_rad(48))
	# A turned wrist moves the wrist target even when the palm stays fixed.
	# If the arm still cannot reach in ADS, share the missing motion with the
	# clavicle. Only request the extra turn needed for contact, not the full
	# comfort margin. Unturned profiles keep their original shoulder limit.
	var turn_blend := smoothstep(0.0, deg_to_rad(30), Quaternion.IDENTITY.angle_to(_wrist_turn)) * weight
	if turn_blend > 0.0 and correction >= deg_to_rad(48) - .00001:
		var contact_reach := arm_length - .002
		var contact_angle := acos(clampf((ray.length_squared() + desired.length_squared() - contact_reach * contact_reach) / denom, -1.0, 1.0))
		correction = maxf(correction, clampf(angle - contact_angle, 0.0, deg_to_rad(48.0 + 12.0 * turn_blend)))
	var rotation := Quaternion(axis.normalized(), correction) * clavicle.basis.orthonormalized().get_rotation_quaternion()
	_set_global_rotation(sk, _clavicle, rotation)
	sk.force_update_all_bone_transforms()


func _set_global_rotation(sk: Skeleton3D, joint: int, rotation: Quaternion) -> void:
	var parent := sk.get_bone_parent(joint)
	var reference := sk.get_bone_global_pose(parent).basis.orthonormalized().get_rotation_quaternion()
	sk.set_bone_pose_rotation(joint, (reference.inverse() * rotation).normalized())
