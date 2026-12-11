extends RefCounted
## Local view only. Sample the animated body against the original opaque building,
## including projecting artwork that has no physics collider and groups already hidden.

const JOINTS := [&"eyes_l", &"head", &"upperarm_l", &"upperarm_r", &"spine_03",
		&"spine_01", &"pelvis", &"thigh_l", &"thigh_r", &"calf_l", &"calf_r", &"foot_l", &"foot_r"]

var _skeleton: Skeleton3D
var _bones := PackedInt32Array()
var _height := 1.75
var points := PackedVector3Array()


func bind(actor: Node3D) -> void:
	var collider := actor.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if collider != null and collider.shape is CapsuleShape3D:
		_height = (collider.shape as CapsuleShape3D).height
	var model := actor.get_node_or_null("ModelPivot/Duck")
	_bones.clear()
	var skeletons := model.find_children("*", "Skeleton3D", true, false) if model != null else []
	_skeleton = skeletons.front() as Skeleton3D if not skeletons.is_empty() else null
	if _skeleton != null:
		for joint in JOINTS:
			var index := _skeleton.find_bone(joint)
			if index >= 0:
				_bones.append(index)


func sample(feet: Vector3) -> void:
	points.clear()
	# The central waist and upper torso also catch the abrupt edge of an eave
	# during a fast stride, when the animated pelvis may be forward of both feet.
	points.append(feet + Vector3.UP * (_height * 0.55))
	points.append(feet + Vector3.UP * (_height * 0.75))
	if _bones.size() >= 6:
		var world := _skeleton.global_transform
		for i in _bones:
			points.append(world * _skeleton.get_bone_global_pose(i).origin)
	else:
		for portion in [0.12, 0.30, 0.45, 0.65, 0.90, 0.98]:
			points.append(feet + Vector3.UP * (_height * float(portion)))


class Surface:
	var visual: MeshInstance3D
	var triangles: TriangleMesh
	var bounds: AABB

	func _init(mesh: MeshInstance3D) -> void:
		visual = mesh
		triangles = mesh.mesh.generate_triangle_mesh()
		bounds = mesh.get_aabb()

	func blocked_mask(samples: PackedVector3Array, camera: Camera3D) -> int:
		var inverse := visual.global_transform.affine_inverse()
		var view := camera.get_camera_transform()
		var eye := inverse * view.origin
		var parallel := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
		var direction := inverse.basis * view.basis.z
		var middle := inverse * samples[0]
		var middle_origin := middle + direction * camera.far if parallel else eye
		if bounds.grow(2.0).intersects_segment(middle_origin, middle) == null:
			return 0
		var mask := 0
		for i in samples.size():
			var at := inverse * samples[i]
			var origin := at + direction * camera.far if parallel else eye
			if bounds.intersects_segment(origin, at) != null and not triangles.intersect_segment(origin, at).is_empty():
				mask |= 1 << i
		return mask


static func fraction(mask: int, count: int) -> float:
	var bits := mask
	var hits := 0
	while bits != 0:
		bits &= bits - 1
		hits += 1
	return float(hits) / count
