extends RefCounted
## Static library exhibit furnishings. Coordinates are floor-local; +Z on each asset faces its reader.
## Rendering and visibility are per room. Geometry hidden by the camera still blocks movement.
const CATALOG := preload("res://games/duckov/data/visuals/uni01_library/furnishings/FurnitureCatalog.tres")
static var _shape_cache: Dictionary = {}


static func make_floor_root(parent: Node3D) -> Node3D:
	var rooms := Node3D.new()
	rooms.name = &"FixtureRooms"
	parent.add_child(rooms)
	return rooms


static func fixtures_by_room(floor: Dictionary) -> Dictionary:
	var by_room: Dictionary = {}
	for fixture: Dictionary in floor.get("fixtures", []):
		var key := String(fixture.room)
		if not by_room.has(key):
			by_room[key] = []
		by_room[key].append(fixture)
	return by_room


static func build_floor(parent: Node3D, floor: Dictionary) -> Node3D:
	var previous := parent.get_node_or_null("FixtureRooms") as Node3D
	if previous != null:
		return previous
	var rooms := make_floor_root(parent)
	var groups := fixtures_by_room(floor)
	for room_id: String in groups:
		build_room(rooms, room_id, groups[room_id])
	return rooms


static func build_room(rooms: Node3D, room_id: String, members: Array, local_catalog: Resource = null) -> void:
	var meshes: Dictionary = CATALOG.get_meta(&"native_meshes")
	var profiles: Dictionary = CATALOG.get_meta(&"geometry")
	# Local IDs are scoped to a signed building kit. Keep the common library
	# reference immutable: two loaded buildings must not overwrite one another.
	if local_catalog != null:
		meshes = meshes.merged(local_catalog.get_meta(&"native_meshes", {}), false)
		profiles = profiles.merged(local_catalog.get_meta(&"geometry", {}), false)
	var room := Node3D.new()
	room.name = room_id
	room.set_meta(&"qijuan_room_id", room_id)
	rooms.add_child(room)
	var solid := StaticBody3D.new()
	solid.name = &"FixtureSolids"
	solid.collision_layer = 1
	solid.collision_mask = 0
	room.add_child(solid)
	var batches: Dictionary = {}
	for fixture: Dictionary in members:
		var id := String(fixture.asset)
		if not meshes.has(id) or not profiles.has(id):
			push_error("Missing furniture mesh or collision profile: " + id)
			continue
		var transform := Transform3D(
			Basis(Vector3.UP, deg_to_rad(float(fixture.yaw))),
			Vector3(float(fixture.x), float(fixture.get("y", 0.0)), float(fixture.z)))
		var geometry: Dictionary = profiles[id]
		if not String(fixture.get("search_pool", "")).is_empty():
			_searchable(room, fixture, transform, meshes[id], geometry)
		else:
			if not batches.has(id):
				batches[id] = []
			batches[id].append(transform)
			_colliders(solid, mesh_cache_key(meshes[id], id), geometry, transform)
	for id: String in batches:
		_draw_batch(room, id, meshes[id], batches[id])


static func _draw_batch(room: Node3D, id: String, mesh: ArrayMesh, transforms: Array) -> void:
	if transforms.size() == 1:
		var single := MeshInstance3D.new()
		single.name = id
		single.mesh = mesh
		single.transform = transforms[0]
		single.set_meta(&"placed_count", 1)
		room.add_child(single)
		return
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = transforms.size()
	# Explicit bounds work with the headless server, native culling and the visibility inspector.
	var bound := AABB()
	for i: int in transforms.size():
		var tf: Transform3D = transforms[i]
		batch.set_instance_transform(i, tf)
		var one: AABB = tf * mesh.get_aabb()
		bound = one if i == 0 else bound.merge(one)
	batch.custom_aabb = bound
	var instance := MultiMeshInstance3D.new()
	instance.name = id
	instance.multimesh = batch
	instance.set_meta(&"placed_count", transforms.size())
	room.add_child(instance)


static func _searchable(room: Node3D, fixture: Dictionary, tf: Transform3D, mesh: ArrayMesh, geometry: Dictionary) -> void:
	var id := String(fixture.asset)
	var object := StaticBody3D.new()
	object.name = String(fixture.id)
	object.transform = tf
	object.collision_layer = 1
	object.collision_mask = 0
	object.set_meta(&"fixture_id", String(fixture.id))
	object.set_meta(&"asset_id", id)
	object.set_meta(&"search_pool", String(fixture.search_pool))
	object.set_meta(&"placed_count", 1)
	var lo := _vec(geometry.bounds[0])
	var hi := _vec(geometry.bounds[1])
	object.set_meta(&"fixture_bounds_local", AABB(lo, hi-lo))
	var face := Vector3((lo.x+hi.x)*0.5, lo.y+(hi.y-lo.y)*0.57, hi.z)
	if id == "A08":
		var pin := _vec(geometry.hinge)
		face = Vector3(pin.x - 0.17, pin.y, hi.z)
	object.set_meta(&"fixture_front_local", face)
	# Search targeting may use the solid RID to distinguish the container from a wall in front of it.
	room.add_child(object)
	var visual := MeshInstance3D.new()
	visual.name = &"Body"
	visual.mesh = mesh
	object.add_child(visual)
	if id == "A08":
		var hinge := Node3D.new()
		hinge.name = &"A08_Door_004_Hinge"
		hinge.position = _vec(geometry.hinge)
		object.add_child(hinge)
		var door := MeshInstance3D.new()
		door.name = &"Number004"
		door.mesh = CATALOG.get_meta(&"search_door") as ArrayMesh
		hinge.add_child(door)
	_colliders(object, mesh_cache_key(mesh, id), geometry, Transform3D.IDENTITY)


static func mesh_cache_key(mesh: Mesh, id: String) -> String:
	return "%s:%s" % [id, mesh.get_instance_id()]


static func _colliders(parent: StaticBody3D, id: String, geometry: Dictionary, tf: Transform3D) -> void:
	# Reviewed static assemblies can supply one shared, pre-baked collision mesh
	# when a table's lower shelf, rails and actual openings matter to gameplay.
	var signed_shape := geometry.get("signed_shape") as Shape3D
	if signed_shape != null:
		var solid := CollisionShape3D.new()
		solid.shape = signed_shape
		solid.transform = tf
		parent.add_child(solid)
		return
	if not _shape_cache.has(id):
		var archetype: Array[BoxShape3D] = []
		for box: Array in geometry.boxes:
			var shape := BoxShape3D.new()
			shape.size = Vector3(float(box[3]), float(box[4]), float(box[5]))
			archetype.append(shape)
		_shape_cache[id] = archetype
	var shapes: Array = _shape_cache[id]
	for i: int in shapes.size():
		var box: Array = geometry.boxes[i]
		var piece := CollisionShape3D.new()
		piece.shape = shapes[i] as BoxShape3D
		piece.transform = tf * Transform3D(Basis.IDENTITY, Vector3(float(box[0]), float(box[1]), float(box[2])))
		parent.add_child(piece)


static func _vec(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
