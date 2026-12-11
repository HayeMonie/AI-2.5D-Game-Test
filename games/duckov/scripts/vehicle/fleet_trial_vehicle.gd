extends "res://games/duckov/scripts/vehicle/vehicle.gd"
## Same vehicle, fitted assembly and animation binding as a raid; the trial has no combat.


func _spawn_definition() -> Dictionary:
	var data := super._spawn_definition().duplicate(true)
	data["hardpoint"] = {}
	return data


func release_for_reset(actor: Node) -> void:
	# Reset/swap is a pit command, not a jump from a moving vehicle.
	VehicleCrew.exit(self, actor, false)
