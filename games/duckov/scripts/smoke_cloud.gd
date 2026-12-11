extends Node3D
class_name SmokeCloud
## 烟雾 / 毒雾：一团会散的球体，挡视线，毒雾还会持续掉血。
##
## 手雷和榴弹的烟雾弹都会生成这个；AI 以后可以查 `smoke` 分组做视野判定。

const GROUP := "smoke"

var radius := 4.0
var toxic := false
var lifetime := 14.0
var _age := 0.0
var _tick := 0.0
var _mesh: MeshInstance3D = null
var _light: OmniLight3D = null


## 在 parent 下生成一团烟。
static func spawn(parent: Node, pos: Vector3, r: float, is_toxic: bool, life: float) -> SmokeCloud:
	if parent == null:
		return null
	var cloud := SmokeCloud.new()
	cloud.radius = maxf(r, 0.5)
	cloud.toxic = is_toxic
	cloud.lifetime = life
	parent.add_child(cloud)
	cloud.global_position = pos + Vector3(0.0, cloud.radius * 0.35, 0.0)
	cloud._build()
	return cloud


func _build() -> void:
	add_to_group(GROUP)
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 12
	sphere.rings = 8
	_mesh = MeshInstance3D.new()
	_mesh.mesh = sphere
	var mat := StandardMaterial3D.new()
	var color := Color(0.36, 0.86, 0.42, 0.5) if toxic else Color(0.72, 0.75, 0.78, 0.5)
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mat.roughness = 1.0
	_mesh.material_override = mat
	add_child(_mesh)
	if toxic:
		_light = OmniLight3D.new()
		_light.light_color = Color(0.4, 0.9, 0.4)
		_light.light_energy = 0.8
		_light.omni_range = radius * 1.5
		add_child(_light)


func _process(delta: float) -> void:
	_age += delta
	var t := clampf(_age / lifetime, 0.0, 1.0)
	if _mesh != null:
		var mat := _mesh.material_override as StandardMaterial3D
		if mat != null:
			# 先涨到最大再慢慢散掉
			var a := lerpf(0.0, 0.55, clampf(_age / 0.6, 0.0, 1.0)) * (1.0 - smoothstep(0.55, 1.0, t))
			mat.albedo_color = Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b, a)
		_mesh.scale = Vector3.ONE * lerpf(0.35, 1.15, clampf(_age / 1.2, 0.0, 1.0))
	if _light != null:
		_light.light_energy = 0.8 * (1.0 - t)
	if not toxic:
		if _age >= lifetime:
			queue_free()
		return

	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.5
		_poison_tick()
	if _age >= lifetime:
		queue_free()


func _poison_tick() -> void:
	var space := get_world_3d().direct_space_state
	var shape := SphereShape3D.new()
	shape.radius = radius
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), global_position)
	q.collision_mask = (1 << 0) | (1 << 3)
	q.collide_with_bodies = true
	q.collide_with_areas = true
	# F-33：玩家现在有五块 layer 8 命中盒，一次 intersect_shape 会把同一个人
	# 报五遍；按"第一个带 take_damage 的祖先"去重，毒雾每 tick 仍只打一次。
	var struck: Dictionary = {}
	for h in space.intersect_shape(q, 32):
		var node := h["collider"] as Node
		var n := node
		while n != null:
			if n.has_method("take_damage"):
				if struck.has(n):
					break
				struck[n] = true
				n.take_damage(6.0, global_position, Vector3.UP, false, false,
					int(WeaponDefs.Element.POISON))
				break
			n = n.get_parent()


func is_opaque() -> bool:
	return _age < lifetime * 0.92


## AI 视线与烟团相交时按遮挡处理；球体外的近距离目标仍可看见。
static func blocks_segment(tree: SceneTree, from: Vector3, to: Vector3) -> bool:
	if tree == null:
		return false
	var segment := to - from
	var length_sq := segment.length_squared()
	if length_sq < 0.0001:
		return false
	for node in tree.get_nodes_in_group(GROUP):
		var cloud := node as SmokeCloud
		if cloud == null or not cloud.is_opaque():
			continue
		var t := clampf((cloud.global_position - from).dot(segment) / length_sq, 0.0, 1.0)
		var closest := from + segment * t
		if closest.distance_to(cloud.global_position) < cloud.radius * 0.8:
			return true
	return false
