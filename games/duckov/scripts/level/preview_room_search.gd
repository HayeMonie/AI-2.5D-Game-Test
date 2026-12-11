extends RefCounted
## AssetsPreview adapter. It attaches search to the existing furniture without moving it.
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const Specs := preload("res://games/duckov/scripts/level/preview_room_search_specs.gd")

const FIRST_SEED := 20261127
const FORM_TIME := {"shelf":1.10, "island":1.10, "drawer":1.75, "bag":1.45, "cooler":1.60}

var _sites := {}
var _capsule: CapsuleShape3D
var _avatar: CollisionObject3D


func has_building(site_name: StringName) -> bool:
	return _sites.has(String(site_name))


func install(buildings: Node3D, actor: CollisionObject3D, seed_value: int) -> void:
	install_sites(buildings.get_children(), actor, seed_value)


## The gallery uses one instance per prototype; a level can place many copies.
func install_sites(buildings: Array[Node], actor: CollisionObject3D, seed_value: int) -> void:
	var capsule := (actor.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	install_geometry(buildings, capsule, actor)
	restock(seed_value)


## All raid peers install matching IDs. A dedicated server has no local avatar.
func install_geometry(buildings: Array[Node], capsule: CapsuleShape3D, actor: CollisionObject3D = null) -> void:
	_avatar = actor
	_capsule = capsule
	for building: Node3D in buildings:
		var prototype := String(building.name)
		var key := str(building.get_meta(&"forkland_site_id", prototype))
		if not Specs.SITES.has(prototype):
			continue
		var zones: Dictionary = building.get_meta(&"batch_interior_zones")
		var points: Array[Dictionary] = []
		for spec: Array in Specs.SITES[prototype]:
			var furniture := building.get_node_or_null(NodePath("Fixtures/" + spec[0])) as Node3D
			if furniture == null:
				push_warning("Search furniture missing: %s/%s" % [key, spec[0]])
				continue
			var zone_id := String(spec[5] if spec.size() > 5 else furniture.get_meta(&"batch_room_owner", ""))
			if not zones.has(zone_id):
				push_warning("Search furniture has no zone: %s/%s" % [key, spec[0]])
				continue
			var zone: Dictionary = zones[zone_id]
			var access := _find_mount(building, furniture, zone, spec[4], spec[3] == "island")
			if access.is_empty():
				push_warning("No legal search stance: %s/%s" % [key, spec[0]])
				continue
			var f := Fixture.new()
			f.name = "RoomSearch"
			furniture.add_child(f)
			f.transform = access.pose
			var point_id := "%s/F1/%s/%s" % [key, zone_id, spec[0]]
			var form: String = spec[3]
			access.open_stock = form in ["shelf", "island"]
			f.setup(point_id, "room_" + form, spec[1], FORM_TIME[form], [], building, Rect2(), access)
			points.append({
				"fixture": f, "zone": zone_id, "pool": spec[2],
				"closed": not access.open_stock, "stands": access.stands,
			})
		if not points.is_empty():
			_sites[key] = {"prototype": prototype, "points": points}


func restock(seed_value: int, raid := false) -> void:
	for key: String in _sites:
		var points: Array[Dictionary] = _sites[key].points
		var rng := RandomNumberGenerator.new()
		rng.seed = ("%d/%s/1" % [seed_value, key]).hash()
		var stock := _roll(points, _sites[key].prototype, rng)
		for i in points.size():
			if raid:
				points[i].fixture.replace_raid_stock(stock.rows[i], i == stock.empty)
			else:
				points[i].fixture.replace_preview_stock(stock.rows[i], i == stock.empty)


func _roll(points: Array[Dictionary], key: String, rng: RandomNumberGenerator) -> Dictionary:
	var budget: Array = Specs.BUDGETS.get(key, [1, 1, 1, 2])
	var rows: Array = []
	var available: Array[int] = []
	var active: Array[int] = []
	var used := {}
	for i in points.size():
		rows.append([])
		available.append(i)
	var min_points := mini(budget[0], points.size())
	var max_points := mini(budget[1], points.size())
	var n := rng.randi_range(min_points, max_points)
	if key == "MOTEL01":
		var guest: Array[int] = []
		for i in available:
			if points[i].zone != "R01":
				guest.append(i)
		if not guest.is_empty() and n > 0:
			_add_point(_pick(guest, rng), points, available, active, used)
		if n >= 3:
			for i in available:
				if points[i].zone == "R01":
					_add_point(i, points, available, active, used)
					break
	elif budget.size() > 4 and n > 0:
		var core: Array[int] = []
		for i in available:
			if points[i].pool == budget[4]:
				core.append(i)
		if not core.is_empty():
			_add_point(_pick(core, rng), points, available, active, used)
	while active.size() < n and not available.is_empty():
		var new_room: Array[int] = []
		for i in available:
			if not used.has(points[i].zone):
				new_room.append(i)
		_add_point(_pick(available if new_room.is_empty() else new_room, rng), points, available, active, used)
	if not active.is_empty():
		var max_stacks := mini(active.size() * 2, budget[3])
		var min_stacks := mini(max_stacks, maxi(active.size(), budget[2]))
		var total := rng.randi_range(min_stacks, max_stacks)
		for i in active:
			_append_stack(rows[i], points[i].pool, rng)
		var spare := active.duplicate()
		for j in range(active.size(), total):
			var index := _pick(spare, rng)
			spare.erase(index)
			_append_stack(rows[index], points[index].pool, rng)
	var empty := -1
	if key != "WC01" and not available.is_empty() and rng.randf() < 0.55:
		var closed: Array[int] = []
		for i in available:
			if points[i].closed:
				closed.append(i)
		if not closed.is_empty():
			empty = _pick(closed, rng)
	return {"rows": rows, "empty": empty}


func _pick(pool: Array[int], rng: RandomNumberGenerator) -> int:
	return pool[rng.randi_range(0, pool.size() - 1)]


func _add_point(index: int, points: Array[Dictionary], available: Array[int], active: Array[int], used: Dictionary) -> void:
	available.erase(index)
	active.append(index)
	used[points[index].zone] = true


func _append_stack(rows: Array, pool: String, rng: RandomNumberGenerator) -> void:
	var choices: Array = Specs.POOLS[pool]
	var weight := 0
	for row: Array in choices:
		weight += int(row[1])
	var roll := rng.randi_range(1, weight)
	for row: Array in choices:
		roll -= int(row[1])
		if roll > 0:
			continue
		var id: String = row[0]
		if Items.item_by_id(id) == null:
			push_error("Unknown room search item: " + id)
			return
		rows.append([rows.size()+1, id, rng.randi_range(15, 45) if id == "cash" else 1, pool])
		return


## Designer specifies face preference per fixture. Pick the first side with actual
## capsule clearance, a supporting floor and an unobstructed hand ray in its own zone.
func _find_mount(building: Node3D, furniture: Node3D, zone: Dictionary, yaws: Array, two_sided: bool) -> Dictionary:
	var inv := furniture.global_transform.affine_inverse()
	var bounds := AABB()
	for visual: MeshInstance3D in furniture.find_children("*", "MeshInstance3D", true, false):
		if visual.mesh == null:
			continue
		var box := inv * visual.global_transform * visual.get_aabb()
		bounds = bounds.merge(box) if bounds.has_volume() else box
	if not bounds.has_volume():
		return {}
	var floor_y: float = zone.floor_y
	var floor_global := building.to_global(Vector3.UP * floor_y).y
	var local_center := bounds.get_center()
	var world_center := furniture.to_global(local_center)
	world_center.y = floor_global
	var space := building.get_world_3d().direct_space_state
	for yaw: int in yaws:
		var basis := Basis(Vector3.UP, deg_to_rad(float(yaw)))
		var aligned := Transform3D(basis.inverse(), Vector3.ZERO) * bounds
		var pose := Transform3D(basis, furniture.to_local(world_center))
		var world := furniture.global_transform * pose
		var half_width := clampf(aligned.size.x * .5, .12, .78)
		var depth := aligned.size.z * .5
		var hand_y := clampf(furniture.to_global(local_center).y - floor_global + .035, .22, 1.23)
		var hint_y := clampf(hand_y + .09, .28, 1.32)
		var front := _stand(building, furniture, zone, space, world, half_width, depth, hand_y, 1)
		if not front.is_finite():
			continue
		var sides := [1]
		var stands := [building.to_local(front)]
		if two_sided:
			var back := _stand(building, furniture, zone, space, world, half_width, depth, hand_y, -1)
			if back.is_finite():
				sides.append(-1)
				stands.append(building.to_local(back))
		return {
			"pose": pose, "rects": zone.rects, "floor_y": floor_y, "sides": sides,
			"half_width": half_width, "depth": depth, "hand_y": hand_y, "hint_y": hint_y,
			"stands": stands,
		}
	return {}


func _stand(building: Node3D, furniture: Node3D, zone: Dictionary, space: PhysicsDirectSpaceState3D,
		world: Transform3D, half_width: float, depth: float, hand_y: float, side: int) -> Vector3:
	var ignored: Array[RID] = []
	if is_instance_valid(_avatar):
		ignored.append(_avatar.get_rid())
	for distance in [0.39, 0.52, 0.67, 0.84, 0.95]:
		for lateral in [0.0, -0.58 * half_width, 0.58 * half_width, -half_width, half_width]:
			var feet := world * Vector3(lateral, 0., side * (depth + distance))
			var point := building.to_local(feet)
			var on_plan := Vector2(point.x, point.z)
			if not zone.rects.any(func(r: Rect2) -> bool: return r.has_point(on_plan)):
				continue
			var ray := PhysicsRayQueryParameters3D.create(feet + Vector3.UP * .15, feet - Vector3.UP * .30, 1, ignored)
			var contact := space.intersect_ray(ray)
			if contact.is_empty() or contact.normal.y < 0.65:
				continue
			feet.y = float(contact.position.y) + 0.028
			var overlap := PhysicsShapeQueryParameters3D.new()
			overlap.shape = _capsule
			overlap.transform.origin = feet + Vector3.UP * _capsule.height * .5
			overlap.collision_mask = 1
			overlap.exclude = ignored
			if not space.intersect_shape(overlap, 1).is_empty():
				continue
			var hand := world * Vector3(lateral, hand_y, side * (depth + .025))
			ray = PhysicsRayQueryParameters3D.create(feet + Vector3.UP * .94, hand, 1, ignored)
			ray.hit_from_inside = true
			var hit := space.intersect_ray(ray)
			if hit.is_empty() or furniture.is_ancestor_of(hit.collider):
				return feet
	return Vector3.INF
