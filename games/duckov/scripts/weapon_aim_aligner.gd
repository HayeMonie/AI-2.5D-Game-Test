extends RefCounted
## 调用方须先推进 AnimationTree，恢复本帧动画姿势，再执行这两个求解步骤。

const LENGTH_EPSILON: float = 0.000001
const DIRECTION_EPSILON_SQUARED: float = 0.000000000001
const BASIS_EPSILON: float = 0.000000000001


func align_upper_body(sk: Skeleton3D, spine_idx: int, weapon_bone: int, model_in_bone: Transform3D, gun_basis: Basis, muzzle_local: Vector3, target: Vector3) -> void:
	if not _valid_bone(sk, spine_idx) or not _valid_bone(sk, weapon_bone):
		return
	if not _is_descendant(sk, weapon_bone, spine_idx):
		return
	if not model_in_bone.is_finite() or not gun_basis.is_finite() or not muzzle_local.is_finite() or not target.is_finite():
		return
	var skeleton_world: Transform3D = sk.global_transform
	if not _invertible_basis(skeleton_world.basis):
		return
	var world_to_skeleton: Basis = skeleton_world.basis.inverse()
	sk.force_update_all_bone_transforms()
	for iteration in range(5):
		var model_world: Transform3D = skeleton_world * sk.get_bone_global_pose(weapon_bone) * model_in_bone
		var barrel_world: Vector3 = model_world.basis * gun_basis.z
		var muzzle_world: Vector3 = model_world * muzzle_local
		var desired_world: Vector3 = target - muzzle_world
		var barrel: Vector3 = world_to_skeleton * barrel_world
		var desired: Vector3 = world_to_skeleton * desired_world
		if not _valid_direction(barrel) or not _valid_direction(desired):
			return
		var delta: Quaternion = _shortest_arc(barrel, desired)
		var spine_pose: Transform3D = sk.get_bone_global_pose(spine_idx)
		if not _set_global_basis(sk, spine_idx, Basis(delta) * spine_pose.basis):
			return
		sk.force_update_all_bone_transforms()


func solve_support_hand(sk: Skeleton3D, upper: int, lower: int, hand: int, finger: int, grip_world: Vector3) -> void:
	if not _valid_bone(sk, upper) or not _valid_bone(sk, lower) or not _valid_bone(sk, hand) or not _valid_bone(sk, finger):
		return
	if not _is_descendant(sk, lower, upper) or not _is_descendant(sk, hand, lower) or not _is_descendant(sk, finger, hand):
		return
	if not grip_world.is_finite():
		return
	var skeleton_world: Transform3D = sk.global_transform
	if not _invertible_basis(skeleton_world.basis):
		return
	sk.force_update_all_bone_transforms()
	var upper_pose: Transform3D = sk.get_bone_global_pose(upper)
	var lower_pose: Transform3D = sk.get_bone_global_pose(lower)
	var hand_pose: Transform3D = sk.get_bone_global_pose(hand)
	var finger_pose: Transform3D = sk.get_bone_global_pose(finger)
	if not _invertible_basis(hand_pose.basis):
		return
	var shoulder: Vector3 = upper_pose.origin
	var elbow: Vector3 = lower_pose.origin
	var wrist: Vector3 = hand_pose.origin
	var upper_vector: Vector3 = elbow - shoulder
	var lower_vector: Vector3 = wrist - elbow
	if not _valid_direction(upper_vector) or not _valid_direction(lower_vector):
		return
	var upper_length: float = upper_vector.length()
	var lower_length: float = lower_vector.length()
	# 指根在手骨中的偏移随保留的手腕朝向还原，不把指根误当作腕关节。
	var finger_in_hand: Vector3 = hand_pose.affine_inverse() * finger_pose.origin
	var grip_skeleton: Vector3 = skeleton_world.affine_inverse() * grip_world
	var target_wrist: Vector3 = grip_skeleton - hand_pose.basis * finger_in_hand
	var shoulder_to_target: Vector3 = target_wrist - shoulder
	if not shoulder_to_target.is_finite():
		return
	var target_distance: float = shoulder_to_target.length()
	var aim: Vector3
	if target_distance > LENGTH_EPSILON:
		aim = shoulder_to_target / target_distance
	elif _valid_direction(wrist - shoulder):
		aim = (wrist - shoulder).normalized()
	else:
		aim = upper_vector.normalized()
	# 保留动画的弯肘侧；共线时用确定的垂直轴，避免叉积零向量。
	var pole: Vector3 = upper_vector - aim * upper_vector.dot(aim)
	if not _valid_direction(pole):
		var old_normal: Vector3 = upper_vector.cross(lower_vector)
		pole = aim.cross(old_normal)
	if not _valid_direction(pole):
		pole = _perpendicular(aim)
	else:
		pole = pole.normalized()
	var min_distance: float = maxf(absf(upper_length - lower_length), LENGTH_EPSILON)
	var max_distance: float = upper_length + lower_length
	var distance: float = clampf(target_distance, min_distance, max_distance)
	var along: float = (upper_length * upper_length - lower_length * lower_length + distance * distance) / (2.0 * distance)
	var height: float = sqrt(maxf(upper_length * upper_length - along * along, 0.0))
	var solved_elbow: Vector3 = shoulder + aim * along + pole * height
	var solved_wrist: Vector3 = shoulder + aim * distance
	var upper_delta: Quaternion = _shortest_arc(upper_vector, solved_elbow - shoulder)
	if not _set_global_basis(sk, upper, Basis(upper_delta) * upper_pose.basis):
		return
	sk.force_update_all_bone_transforms()
	# 上臂旋转已移动整条子链，前臂必须使用刷新后的肘腕位置。
	lower_pose = sk.get_bone_global_pose(lower)
	var current_wrist: Vector3 = sk.get_bone_global_pose(hand).origin
	var lower_delta: Quaternion = _shortest_arc(current_wrist - lower_pose.origin, solved_wrist - lower_pose.origin)
	if _set_global_basis(sk, lower, Basis(lower_delta) * lower_pose.basis):
		sk.force_update_all_bone_transforms()
	# 骨骼空间全局旋转不变，因此骨架世界变换不变时世界旋转也不变。
	if _set_global_basis(sk, hand, hand_pose.basis):
		sk.force_update_all_bone_transforms()


func _valid_bone(sk: Skeleton3D, bone: int) -> bool:
	return is_instance_valid(sk) and bone >= 0 and bone < sk.get_bone_count()


func _is_descendant(sk: Skeleton3D, bone: int, ancestor: int) -> bool:
	var current: int = sk.get_bone_parent(bone)
	while current >= 0:
		if current == ancestor:
			return true
		current = sk.get_bone_parent(current)
	return false


func _valid_direction(direction: Vector3) -> bool:
	return direction.is_finite() and direction.length_squared() > DIRECTION_EPSILON_SQUARED


func _invertible_basis(value: Basis) -> bool:
	return value.is_finite() and absf(value.determinant()) > BASIS_EPSILON


func _perpendicular(direction: Vector3) -> Vector3:
	var axis: Vector3 = Vector3.RIGHT if absf(direction.x) < 0.9 else Vector3.UP
	return direction.cross(axis).normalized()


func _shortest_arc(from: Vector3, to: Vector3) -> Quaternion:
	if not _valid_direction(from) or not _valid_direction(to):
		return Quaternion.IDENTITY
	var source: Vector3 = from.normalized()
	var destination: Vector3 = to.normalized()
	var cosine: float = clampf(source.dot(destination), -1.0, 1.0)
	var axis: Vector3 = source.cross(destination)
	if not _valid_direction(axis):
		if cosine < 0.0:
			return Quaternion(_perpendicular(source), PI)
		return Quaternion.IDENTITY
	return Quaternion(axis.normalized(), atan2(axis.length(), cosine))


func _set_global_basis(sk: Skeleton3D, bone: int, global_basis: Basis) -> bool:
	if not _invertible_basis(global_basis):
		return false
	var global_pose: Transform3D = sk.get_bone_global_pose(bone)
	global_pose.basis = global_basis
	var parent: int = sk.get_bone_parent(bone)
	var local_pose: Transform3D = global_pose
	if parent >= 0:
		var parent_pose: Transform3D = sk.get_bone_global_pose(parent)
		if not _invertible_basis(parent_pose.basis):
			return false
		local_pose = parent_pose.affine_inverse() * global_pose
	if not _invertible_basis(local_pose.basis):
		return false
	sk.set_bone_pose_rotation(bone, local_pose.basis.get_rotation_quaternion().normalized())
	return true
