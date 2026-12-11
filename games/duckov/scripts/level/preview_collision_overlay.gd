extends Node3D
## Scene-local inspection wires. Keep them off the art hierarchy: hidden roofs still collide.

var _scene: Node
var _near_actor: Node3D
var _probe: PhysicsShapeQueryParameters3D
var _refresh_left := 0.0
var _drawings: Dictionary[CollisionShape3D, MeshInstance3D] = {}
var _meshes: Dictionary[Shape3D, ArrayMesh] = {}
var _solid := _line_material(Color("#00e5ee"))
var _actor := _line_material(Color("#ffb12e"))
var _sensor := _line_material(Color("#e17bff"))


func watch(scene: Node) -> void:
	_scene = scene
	process_priority = 10
	for node in scene.find_children("*", "CollisionShape3D", true, false):
		_track(node)
	get_tree().node_added.connect(_track)
	get_tree().node_removed.connect(_untrack)
	_process(0.0)


## On a streaming campus an all-scene wire overlay would allocate one mesh instance
## per collision shape across several storeys. Track just the local player-sized slice.
func watch_near(scene: Node, actor: Node3D) -> void:
	_scene = scene
	_near_actor = actor
	var volume := BoxShape3D.new()
	volume.size = Vector3(19.0, 3.1, 19.0)
	_probe = PhysicsShapeQueryParameters3D.new()
	_probe.shape = volume
	_probe.collide_with_areas = true
	_probe.collision_mask = 0xffffffff
	get_tree().node_removed.connect(_untrack)
	process_priority = 10


func _physics_process(delta: float) -> void:
	if _probe == null or not is_instance_valid(_near_actor):
		return
	_refresh_left -= delta
	if _refresh_left > 0.0:
		return
	_refresh_left = 0.12
	_probe.transform = Transform3D(Basis.IDENTITY, _near_actor.global_position + Vector3.UP * 1.12)
	var in_slice: Dictionary = {}
	for hit: Dictionary in get_world_3d().direct_space_state.intersect_shape(_probe, 1024):
		var body := hit.collider as CollisionObject3D
		if not is_instance_valid(body):
			continue
		var owner_id := body.shape_find_owner(int(hit.shape))
		var source := body.shape_owner_get_owner(owner_id) as CollisionShape3D
		if source == null:
			continue
		in_slice[source] = true
		if not _drawings.has(source):
			_track(source)
	for source: CollisionShape3D in _drawings.keys():
		if not in_slice.has(source):
			_untrack(source)


static func _line_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true
	material.render_priority = 100
	material.albedo_color = color
	return material


func _track(node: Node) -> void:
	if not node is CollisionShape3D or not _scene.is_ancestor_of(node):
		return
	var source := node as CollisionShape3D
	var body := source.get_parent() as CollisionObject3D
	if body == null:
		return
	var drawing := MeshInstance3D.new()
	drawing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	drawing.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	if body is Area3D or body.has_meta(&"part"):
		drawing.material_override = _sensor
	elif body is CharacterBody3D:
		drawing.material_override = _actor
	else:
		drawing.material_override = _solid
	add_child(drawing)
	_drawings[source] = drawing


func _untrack(node: Node) -> void:
	if node is CollisionShape3D:
		var shape := node as CollisionShape3D
		if _drawings.has(shape):
			_drawings[shape].queue_free()
			_drawings.erase(shape)


func _wire(shape: Shape3D) -> ArrayMesh:
	if not _meshes.has(shape):
		var debug := shape.get_debug_mesh()
		var lines := ArrayMesh.new()
		for s in debug.get_surface_count():
			if debug.surface_get_primitive_type(s) == Mesh.PRIMITIVE_LINES:
				lines.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, debug.surface_get_arrays(s))
		_meshes[shape] = lines
		shape.changed.connect(_invalidate.bind(shape), CONNECT_ONE_SHOT)
	return _meshes[shape]


func _invalidate(shape: Shape3D) -> void:
	_meshes.erase(shape)


func _process(_delta: float) -> void:
	for source: CollisionShape3D in _drawings:
		var drawing := _drawings[source]
		drawing.visible = source.shape != null and not source.disabled
		if drawing.visible:
			var lines := _wire(source.shape)
			if drawing.mesh != lines:
				drawing.mesh = lines
			drawing.global_transform = source.global_transform
