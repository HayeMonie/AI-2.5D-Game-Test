extends RefCounted
## Authored left-hand poses in prop-local coordinates for the Warducks character.
## Order per profile: index, middle, ring, pinky, thumb; proximal to distal.
## Pose data is fitted to the skinned hand and each visible prop mesh.
const REACH_BEGIN := .06
const REACH_END := .82
const FIELD_ORIGIN := Vector3(0.06779069, -0.05928211, -0.03678684)
const FIELD_ROTATION := Quaternion(0.70886206, 0.09937791, 0.69677702, 0.04626450)
const FIELD_FINGERS := [
	Quaternion(0.03629045, 0.58739706, 0.02510375, 0.80809498),
	Quaternion(-0.00966048, 0.45885790, -0.01343339, 0.88835559),
	Quaternion(-0.00207516, 0.09856672, -0.00288561, 0.99512410),
	Quaternion(0.04157512, 0.46994575, 0.04653078, 0.88048702),
	Quaternion(0.00301488, 0.57393305, -0.02783111, 0.81842360),
	Quaternion(-0.04138556, 0.22939405, -0.00681857, 0.97242949),
	Quaternion(0.02176585, 0.53471255, 0.00596342, 0.84473260),
	Quaternion(-0.00482866, 0.41629846, -0.01447159, 0.90910002),
	Quaternion(-0.00028435, 0.01350176, -0.00052797, 0.99990867),
	Quaternion(0.01201633, 0.54208929, -0.00894425, 0.84018737),
	Quaternion(0.00722108, 0.14609863, -0.00589154, 0.98922613),
	Quaternion(-0.00262017, 0.12434775, -0.00631152, 0.99221517),
	Quaternion(-0.66410929, 0.69415245, 0.24133383, -0.13736525),
	Quaternion(-0.02068576, -0.65729173, -0.30781169, 0.68759846),
	Quaternion(0.20498071, -0.52803531, -0.05470368, 0.82229504),
]
const PATROL_ORIGIN := Vector3(0.06375925, -0.04601177, -0.03580446)
const PATROL_ROTATION := Quaternion(0.74386323, 0.03569353, 0.66718130, 0.01620425)
const PATROL_FINGERS := [
	Quaternion(0.04544339, 0.67925822, 0.02754305, 0.73197305),
	Quaternion(-0.00804117, 0.38194298, -0.01118165, 0.92408326),
	Quaternion(-0.00118457, 0.05626499, -0.00164720, 0.99841381),
	Quaternion(0.03146940, 0.57231074, 0.01915503, 0.81920887),
	Quaternion(0.00423628, 0.53805705, -0.02609141, 0.84249386),
	Quaternion(-0.04051698, 0.16669028, -0.00495476, 0.98516403),
	Quaternion(0.01417771, 0.57023224, -0.00624531, 0.82133743),
	Quaternion(-0.00551305, 0.44588688, -0.01550016, 0.89493812),
	Quaternion(-0.00458110, 0.21752125, -0.00850504, 0.97600778),
	Quaternion(-0.00896017, 0.66535677, -0.03246357, 0.74576551),
	Quaternion(0.00766891, 0.12618969, -0.00508869, 0.99196343),
	Quaternion(-0.00133323, 0.06327229, -0.00321148, 0.99799024),
	Quaternion(0.76846319, -0.58705553, -0.20931513, -0.14497347),
	Quaternion(-0.02424202, -0.63408783, -0.02735894, 0.77239655),
	Quaternion(0.07817807, -0.52053244, -0.03771848, 0.84941832),
]

var _digits: Array[int] = []

func bind(sk: Skeleton3D) -> void:
	_digits.clear()
	if sk == null:
		return
	for finger in ["index", "middle", "ring", "pinky", "thumb"]:
		for joint in ["01", "02", "03"]:
			var id := sk.find_bone("%s_%s_l" % [finger, joint])
			if id < 0:
				_digits.clear()
				return
			_digits.append(id)

func apply(sk: Skeleton3D, arm: Array[int], solver: Object, prop: Node3D, short_style: bool, phase: float) -> void:
	if _digits.size() != 15 or arm.size() != 4 or arm.has(-1):
		return
	var reach := smoothstep(REACH_BEGIN, 0.26, phase) * (1.0 - smoothstep(0.71, REACH_END, phase))
	if reach <= 0.0:
		return
	var close := smoothstep(0.17, 0.28, phase) * (1.0 - smoothstep(0.70, 0.79, phase))
	var wrist := arm[2]
	var desired := prop.global_transform * Transform3D(Basis(PATROL_ROTATION if short_style else FIELD_ROTATION), PATROL_ORIGIN if short_style else FIELD_ORIGIN)
	var before := sk.get_bone_global_pose(wrist)
	var target := sk.global_transform.affine_inverse() * desired
	var rot := before.basis.orthonormalized().get_rotation_quaternion().slerp(target.basis.orthonormalized().get_rotation_quaternion(), reach)
	# Solve the wrist itself: the art frame already includes the offset from wrist to palm.
	var ref_offset := sk.get_bone_global_pose(arm[3]).origin - before.origin
	solver.call("solve_support_hand", sk, arm[0], arm[1], wrist, arm[3], sk.to_global(before.origin.lerp(target.origin, reach) + ref_offset))
	var parent := sk.get_bone_parent(wrist)
	var parent_q := sk.get_bone_global_pose(parent).basis.orthonormalized().get_rotation_quaternion()
	sk.set_bone_pose_rotation(wrist, (parent_q.inverse() * rot).normalized())
	var values: Array = PATROL_FINGERS if short_style else FIELD_FINGERS
	for j in _digits.size():
		var id := _digits[j]
		sk.set_bone_pose_rotation(id, sk.get_bone_pose_rotation(id).slerp(values[j], close).normalized())
