extends "res://games/duckov/scripts/level/shop_search_fixture.gd"
## Presentation of the one independently hinged A08 compartment. Stock, leases,
## inventory previews and the occlusion ray remain the standard shop implementation.
var _locker_hinge: Node3D
var _closed_rotation := 0.0
var _door_tween: Tween

func building_focus_roots()->Array:
	return [_locker_hinge] if is_instance_valid(_locker_hinge) else super.building_focus_roots()


func bind_locker_hinge(hinge: Node3D) -> void:
	if is_instance_valid(hinge):
		_locker_hinge = hinge
		_closed_rotation = hinge.rotation.y


func _animate(previous: int) -> void:
	super._animate(previous)
	if not is_instance_valid(_locker_hinge):
		return
	if _door_tween != null and _door_tween.is_valid():
		_door_tween.kill()
	_door_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	var opening := deg_to_rad(75.0) if user_id != 0 else 0.0
	_door_tween.tween_property(_locker_hinge, "rotation:y", _closed_rotation+opening, .27)
