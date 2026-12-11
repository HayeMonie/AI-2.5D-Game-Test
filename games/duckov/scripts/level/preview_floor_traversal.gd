extends "res://games/duckov/scripts/player.gd"
## Use the game's normal locomotion and step height. Only the art preview tags low
## furnishings as non-walkable; the tiny stools and cots must not become stairs.

func review_interaction_node() -> Node:
	if not is_instance_valid(_hud) or is_manual_locked() or UiGuard.fire_blocked() or _search!=null:
		return null
	return _hud.selected_interaction_node()


func travel_to_entrance(at: Vector3) -> void:
	global_position = at
	velocity = Vector3.ZERO
	_last_speed = 0.0
	_fall_apex = at.y
	_was_on_floor = false
	reset_physics_interpolation()


func _try_step(before: Vector3, want: Vector2) -> void:
	if want.length_squared() < 0.000001:
		return
	var got := Vector2(global_position.x - before.x, global_position.z - before.z)
	if got.length() <= want.length() * 0.7 and is_on_floor():
		var dir3 := Vector3(want.x, 0.0, want.y).normalized()
		var probe := global_position + dir3 * FeelTuning.STEP_REACH
		var ray := PhysicsRayQueryParameters3D.create(probe + Vector3.UP * (FeelTuning.STEP_HEIGHT + 0.1), probe + Vector3.DOWN * 0.1)
		ray.exclude = [get_rid()]
		var result := get_world_3d().direct_space_state.intersect_ray(ray)
		var surface := result.get("collider") as CollisionObject3D
		if surface != null and surface.is_in_group(&"no_auto_step"):
			return
	super._try_step(before, want)
