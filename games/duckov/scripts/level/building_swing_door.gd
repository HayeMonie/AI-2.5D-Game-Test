extends Node3D
## A paired inward-swinging entrance. Hinges carry both the visual and its collision.
## Input is selected by Player's existing interact list; only the simulation changes the target.

const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const GROUP := &"building_swing_doors"
const SPEED := 2.25 # full travel per second
const HAND_HEIGHT := 0.94
const WORLD_SOLIDS := 1
const DoorPush := preload("res://games/duckov/scripts/level/building_door_push.gd")

var entrance_id: String
var door_open := false
var door_fraction := 0.0
var _left: Node3D
var _right: Node3D
var _operating_key := "E"
var _pusher := DoorPush.new()


func setup(id: String, left: Node3D, right: Node3D) -> void:
	entrance_id = id
	_left = left
	_right = right
	if left != right:
		_pusher.add_leaf(left, 0)
		_pusher.add_leaf(right, 1)
	add_to_group(GROUP)


func _ready() -> void:
	for event in InputMap.action_get_events(&"interact"):
		if event is InputEventKey:
			var code: Key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
			if code != KEY_NONE:
				_operating_key = OS.get_keycode_string(code)
				break


func in_reach(who: Node3D) -> bool:
	var anchor := _middle()
	if not _within_operating_area(to_local(who.global_position) - anchor):
		return false
	# Check the physical path even when the camera has faded or cut the wall.
	# Only this door's panels and the operator may lie along the reach ray.
	var ignored := _pusher.panel_body_rids()
	if who is CollisionObject3D:
		ignored.append((who as CollisionObject3D).get_rid())
	var hand := who.global_position + Vector3.UP * HAND_HEIGHT
	var target := to_global(anchor) + Vector3.UP * HAND_HEIGHT
	if hand.is_equal_approx(target):
		return true
	var query := PhysicsRayQueryParameters3D.create(hand, target, WORLD_SOLIDS, ignored)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _within_operating_area(p: Vector3) -> bool:
	return absf(p.y) < 1.1 and absf(p.x) <= 1.20 and Vector2(p.x, p.z).length() <= 2.0


func _middle() -> Vector3:
	return to_local((_left.global_position + _right.global_position) * 0.5)

func building_focus_roots()->Array:
	return [_left] if _left==_right else [_left,_right]

func building_focus_anchor()->Vector3:
	return to_global(_middle())

func building_focus_key() -> String:
	return _operating_key


func prompt() -> String:
	if not is_equal_approx(door_fraction, float(door_open)):
		return "正在开门" if door_open else "正在关门"
	return "%s · %s" % [_operating_key, "关门" if door_open else "开门"]


func prompt_is_status() -> bool:
	# request_use will ignore E until the moving panel reaches its stop.
	return not is_equal_approx(door_fraction, float(door_open))

static func append_nearest(who: Node3D, options: Array) -> void:
	var best: Node = null
	var distance := INF
	for door in who.get_tree().get_nodes_in_group(GROUP):
		if door.in_reach(who):
			var d := who.global_position.distance_squared_to(door._left.global_position.lerp(door._right.global_position, 0.5))
			if d < distance:
				best = door
				distance = d
	if best != null:
		# The candidate HUD already supplies the bound input icon; its text is the action.
		var action: String = best.prompt().trim_prefix("%s · " % best.building_focus_key())
		options.append({"kind": "building_door", "node": best, "label": action, "priority": 9,
			"status_only": best.prompt_is_status()})


func request_use(who: Node3D) -> void:
	if not _authority() or not in_reach(who) or not is_equal_approx(door_fraction, float(door_open)):
		return
	door_open = not door_open
	_publish()


func _physics_process(delta: float) -> void:
	var destination := float(door_open)
	if is_equal_approx(door_fraction, destination):
		return
	var next := move_toward(door_fraction, destination, SPEED * delta)
	if not _authority():
		_set_fraction(next)
		return
	var actors := get_tree().get_nodes_in_group(Rules.GROUP_AVATAR)
	var start := door_fraction
	var previous := _panel_poses(start)
	var steps := _pusher.steps(previous, _panel_poses(next))
	for step in range(1, steps + 1):
		var f := lerpf(start, next, float(step) / steps)
		var poses := _panel_poses(f)
		if not _pusher.push(actors, poses, previous):
			# An immovable obstacle leaves no legal escape: return to the safe side
			# instead of crushing a capsule or leaving an obstructed door wedged.
			door_open = not door_open
			_publish()
			return
		_set_fraction(f)
		previous = poses


func _panel_poses(fraction: float) -> Array[Transform3D]:
	var angle := smoothstep(0., 1., fraction) * PI * .5
	var result: Array[Transform3D] = []
	for leaf: Node3D in [_left, _right]:
		var pose := leaf.global_transform
		var swing := angle if leaf == _left else -angle
		pose.basis = leaf.get_parent_node_3d().global_basis * Basis(Vector3.UP, swing)
		result.append(pose)
	return result


func _set_fraction(value: float) -> void:
	door_fraction = clampf(value, 0.0, 1.0)
	var angle := smoothstep(0.0, 1.0, door_fraction) * PI * 0.5
	_left.rotation.y = angle
	_right.rotation.y = -angle


func _authority() -> bool:
	var service := get_tree().get_first_node_in_group(Rules.GROUP_SERVICE)
	return service == null or Rules.simulates(int(service.get("role")))


func snapshot() -> Array:
	return [entrance_id, door_open, door_fraction, false] # Stable four-field network packet.


func _publish() -> void:
	var service := get_tree().get_first_node_in_group(Rules.GROUP_SERVICE)
	if service != null:
		service.call("broadcast_building_door", snapshot())


static func collect_states(tree: SceneTree) -> Array:
	var rows: Array = []
	for door in tree.get_nodes_in_group(GROUP):
		rows.append(door.snapshot())
	return rows


static func apply_states(tree: SceneTree, rows: Array) -> void:
	for door in tree.get_nodes_in_group(GROUP):
		for row in rows:
			if row is Array and row.size() == 4 and row[0] == door.entrance_id:
				door.door_open = bool(row[1])
				door._set_fraction(float(row[2]))
				break
