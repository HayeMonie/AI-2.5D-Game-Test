extends "res://games/duckov/scripts/net/player_net_input.gd"
## An offline move order is just another input source for the same CharacterBody.
var direction := Vector2.ZERO

func poll(at: Vector3, _ui := false, _drive := false, downed := false) -> void:
	apply(direction, at, 0, downed)
