extends "res://games/duckov/scripts/level/building_swing_door.gd"
## One dynamic call point participates in the player's existing nearest-door
## arbitration; it never reads a second E event or searches a different floor.
var _vertical: Object
var _caption := ""
var _status_only := false

# The selected landing owns its moving amber portal; the proxy has no visible mesh.
func building_focus_roots()->Array:return []


func bind_vertical(vertical: Object) -> void:
	_vertical = vertical
	var marker := Node3D.new()
	marker.name = "ActivePanel"
	add_child(marker)
	setup("UNI01_LIBRARY/lift_panel", marker, marker)
	set_physics_process(false)


func in_reach(who: Node3D) -> bool:
	if not is_instance_valid(_vertical) or not _vertical.has_method(&"lift_anchor"):
		return false
	if who.has_method(&"is_manual_locked") and bool(who.call(&"is_manual_locked")):
		return false
	var at: Vector3 = _vertical.call(&"lift_anchor",who)
	if not at.is_finite():
		return false
	var hand := who.global_position + Vector3.UP
	if hand.distance_squared_to(at) > .14*.14:
		var ray := PhysicsRayQueryParameters3D.create(hand, at + at.direction_to(hand)*.12, 1)
		if who is CollisionObject3D:
			ray.exclude = [(who as CollisionObject3D).get_rid()]
		ray.hit_from_inside = true
		if not get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
			return false
	var info:Dictionary=_vertical.call(&"lift_prompt_data",who)
	_caption = str(info.get("label",""))
	_status_only=bool(info.get("status_only",false))
	if _caption.is_empty():
		return false
	_left.global_position = at
	return true


func prompt() -> String:
	return _caption

func prompt_is_status() -> bool:
	return _status_only


func request_use(who: Node3D) -> void:
	if _authority() and in_reach(who):
		_vertical.call(&"interact_lift",who)
