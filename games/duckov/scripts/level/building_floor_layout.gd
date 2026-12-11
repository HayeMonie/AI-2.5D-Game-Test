extends Node3D
## Per-building walking surfaces and floor membership. Drawing never changes these surfaces.
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const OWNER := &"walk_surface_layout"
const SURFACE := &"walk_surface_id"
const STAIR_PART := &"walk_stair_part"
const GROUND_MASK := 1
const STABLE_TICKS := 2

var floors: Dictionary = {}
var stairs: Dictionary = {}
var _states: Dictionary = {}
var _watch_plan := Rect2()
var _lowest := INF
var _highest := -INF


func _ready() -> void:
	# Movement and net input run before this node.
	process_physics_priority = 100
	for floor: Dictionary in floors.values():
		var plan: Rect2 = floor.plan
		_watch_plan = _watch_plan.merge(plan) if _watch_plan.has_area() else plan
		_lowest = minf(_lowest, float(floor.height))
		_highest = maxf(_highest, float(floor.height))
	_watch_plan = _watch_plan.grow(3.5)


func tag_surface(body: StaticBody3D, surface: StringName, part: StringName = &"") -> void:
	body.set_meta(OWNER, get_instance_id())
	body.set_meta(SURFACE, surface)
	if part != &"":
		body.set_meta(STAIR_PART, part)


func forget(who: Node3D) -> void:
	_states.erase(who.get_instance_id())


func surface_of(who: Node3D) -> StringName:
	var state: Dictionary = _states.get(who.get_instance_id(), {})
	return state.get("surface", &"")


func floor_of(who: Node3D) -> StringName:
	var surface := surface_of(who)
	return surface if floors.has(surface) else &""


func from_floor(who: Node3D) -> StringName:
	var state: Dictionary = _states.get(who.get_instance_id(), {})
	return state.get("from", &"")


func stair_part_of(who: Node3D) -> StringName:
	var state: Dictionary = _states.get(who.get_instance_id(), {})
	return state.get("part", &"")


func can_use(who: Node3D, floor_id: StringName, exterior_entry := false) -> bool:
	if not floors.has(floor_id) or not (who is CharacterBody3D) or not who.is_on_floor():
		return false
	var support := _support(who)
	var committed := surface_of(who)
	if committed == floor_id and support == floor_id:
		return true
	if not exterior_entry or committed != &"" or support != &"":
		return false
	# A ground-floor exterior door can also be opened from its street landing.
	var local_feet := to_local(who.global_position)
	return absf(local_feet.y - float(floors[floor_id].height)) < 0.40


func _support(who: CharacterBody3D, check_stair_contact := false) -> StringName:
	var body := _support_body(who, check_stair_contact)
	return body.get_meta(SURFACE) if body != null else &""


func _support_body(who: CharacterBody3D, check_stair_contact: bool) -> CollisionObject3D:
	var feet := who.global_position
	# The capsule touches a slope ahead of its vertical foot ray. Ascending can
	# briefly clear is_on_floor() while the same stair is still just underneath.
	var depth := 0.40 if check_stair_contact else 0.22
	var ray := PhysicsRayQueryParameters3D.create(feet + Vector3.UP * 0.16,
		feet + Vector3.DOWN * depth, GROUND_MASK, [who.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	var body := hit.get("collider") as CollisionObject3D
	var id: StringName = &""
	if body != null and body.get_meta(OWNER, 0) == get_instance_id():
		id = body.get_meta(SURFACE, &"")
	if floors.has(id):
		var at := to_local(feet)
		var floor: Dictionary = floors[id]
		if absf(at.y - float(floor.height)) > 0.23:
			return null
		if not (floor.plan as Rect2).grow(0.04).has_point(Vector2(at.x, at.z)):
			return null
	return body if floors.has(id) or stairs.has(id) else null


func _physics_process(_dt: float) -> void:
	var active: Dictionary = {}
	for node in get_tree().get_nodes_in_group(Rules.GROUP_AVATAR):
		if not node is CharacterBody3D:
			continue
		var actor := node as CharacterBody3D
		var key := actor.get_instance_id()
		var state: Dictionary = _states.get(key,
			{"surface": &"", "part": &"", "pending": &"", "pending_part": &"", "ticks": 0, "from": &""})
		var at := to_local(actor.global_position)
		# Skip physics queries for distant actors; clear stale state on teleports.
		if not _watch_plan.has_point(Vector2(at.x, at.z)) or at.y < _lowest - 1.15 or at.y > _highest + 4.85:
			continue
		active[key] = true
		_states[key] = state
		var body := _support_body(actor, true)
		var next: StringName = body.get_meta(SURFACE) if body != null else &""
		var part: StringName = body.get_meta(STAIR_PART, &"") if stairs.has(next) else &""
		if not actor.is_on_floor() and not stairs.has(next):
			state.ticks = 0
			continue
		if next == state.surface and part == state.part:
			state.ticks = 0
			continue
		if next != state.pending or part != state.pending_part:
			state.pending = next
			state.pending_part = part
			state.ticks = 0
		state.ticks += 1
		if state.ticks < STABLE_TICKS:
			continue
		if next != state.surface:
			if stairs.has(next):
				var endpoints: Array = stairs[next]
				state.from = state.surface if endpoints.has(state.surface) else &""
			elif not stairs.has(state.surface) or next == &"":
				state.from = &""
		state.surface = next
		state.part = part
		state.ticks = 0
	for key in _states.keys():
		if not active.has(key):
			_states.erase(key)
