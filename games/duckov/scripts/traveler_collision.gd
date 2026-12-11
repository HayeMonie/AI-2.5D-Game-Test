extends RefCounted
## Traveler 的行走外壳和分区受击体。尺寸单位为米；头发、背包和枪不扩大通行宽度。

const WALK_RADIUS := 0.31

class Binding:
	var bone: int
	var offset: Transform3D
	var target: Node3D
	var body: StaticBody3D # 复合部位的后续形状要转回第一个形状所在的刚体空间。

var _root: Node3D
var _skeleton: Skeleton3D
var _bindings: Array[Binding] = []


func setup(actor: CharacterBody3D, root: Node3D, model: Node3D, pivot: Node3D, weapon: Node3D) -> void:
	_root = root
	_skeleton = model.get_node("Skeleton3D") as Skeleton3D
	# 旧鸭模型的父子补偿只在朝前时抵消。人形的脚底原点就是行走轴。
	for node: Node3D in [pivot, model, weapon]:
		node.position = Vector3(0, node.position.y, 0)
	var walking := actor.get_node("CollisionShape3D") as CollisionShape3D
	var capsule := walking.shape.duplicate() as CapsuleShape3D
	capsule.radius = WALK_RADIUS
	walking.shape = capsule

	# 头、胸、腰按蒙皮的实际边界定尺寸，偏移基于骨架休息姿态，不按世界竖直方向叠加。
	var head := _body("HitBox_Head", &"head")
	_at_bone(head, &"head", _capsule(0.102, 0.25), Vector3(0, 0.058, 0.004))
	var chest := _body("HitBox_Chest", &"chest")
	_at_bone(chest, &"spine_03", _box(Vector3(0.29, 0.25, 0.21)), Vector3(0, 0.018, 0.02))
	_at_bone(chest, &"neck_01", _capsule(0.052, 0.11), Vector3(0, 0.012, 0.005))
	var lower := _body("HitBox_Abdomen", &"abdomen")
	_at_bone(lower, &"pelvis", _box(Vector3(0.29, 0.27, 0.22)), Vector3(0, 0.043, -0.01))
	# 保留五个命中 RID 和旧伤害协议：腿归下半身（1.0 倍），左右臂各自沿用 wing。
	for side: String in ["l", "r"]:
		_segment(lower, "thigh_" + side, "calf_" + side, 0.083)
		_segment(lower, "calf_" + side, "foot_" + side, 0.061)
		_segment(lower, "foot_" + side, "ball_" + side, 0.050)
		var arm := _body("HitBox_Wing_" + side.to_upper(), &"wing")
		_segment(arm, "upperarm_" + side, "lowerarm_" + side, 0.058)
		_segment(arm, "lowerarm_" + side, "hand_" + side, 0.048)
		_segment(arm, "hand_" + side, "middle_01_" + side, 0.043)
	sync_pose()


func _body(id: String, part: StringName) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = id
	body.collision_layer = 8
	body.collision_mask = 0
	body.set_meta(&"part", part)
	_root.add_child(body)
	return body


func _at_bone(body: StaticBody3D, bone: StringName, shape: Shape3D, offset: Vector3) -> void:
	var index := _skeleton.find_bone(bone)
	var rest := _skeleton.get_bone_global_rest(index)
	_bind(body, index, rest, Transform3D(Basis.IDENTITY, rest.origin + offset), shape)


func _segment(body: StaticBody3D, start: StringName, finish: StringName, radius: float) -> void:
	var index := _skeleton.find_bone(start)
	var rest := _skeleton.get_bone_global_rest(index)
	var end := _skeleton.get_bone_global_rest(_skeleton.find_bone(finish)).origin
	var span := end - rest.origin
	var frame := Transform3D(Basis(Quaternion(Vector3.UP, span.normalized())), rest.origin + span * 0.5)
	_bind(body, index, rest, frame, _capsule(radius, maxf(2.0 * radius, span.length() + 0.65 * radius)))


func _bind(body: StaticBody3D, bone: int, rest: Transform3D, frame: Transform3D, shape: Shape3D) -> void:
	var first := body.get_child_count() == 0
	var collider := CollisionShape3D.new()
	collider.name = _skeleton.get_bone_name(bone)
	collider.shape = shape
	body.add_child(collider)
	var bind := Binding.new()
	bind.bone = bone
	bind.offset = rest.affine_inverse() * frame
	bind.target = body if first else collider
	bind.body = null if first else body
	_bindings.append(bind)


func sync_pose() -> void:
	# 在动画和双手 IK 最终求值后执行；无头服务器使用同一骨架。
	# 每组先更新刚体，后更新复合形状；不重建形状或逐帧查找节点。
	_root.global_transform = _skeleton.global_transform
	for bind in _bindings:
		var frame := _skeleton.get_bone_global_pose(bind.bone) * bind.offset
		frame.basis = frame.basis.orthonormalized()
		bind.target.transform = frame if bind.body == null else bind.body.transform.affine_inverse() * frame


static func _capsule(radius: float, height: float) -> CapsuleShape3D:
	var capsule := CapsuleShape3D.new()
	capsule.radius = radius
	capsule.height = height
	return capsule


static func _box(size: Vector3) -> BoxShape3D:
	var box := BoxShape3D.new()
	box.size = size
	return box
