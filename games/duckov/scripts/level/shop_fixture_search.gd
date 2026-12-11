extends "res://games/duckov/scripts/search_state.gd"
## Slots become visible only when the authority reaches the next reveal. The client
## interpolates the bar between acknowledgements, never the right to take a stack.

const InvComponent := preload("res://games/duckov/scripts/inventory_component.gd")
var mirror := false

func tick(delta: float) -> void:
	if not active or searched:
		return
	if mirror:
		progress = minf(0.99, progress + delta / total_time())
		return
	var before := revealed_count()
	super.tick(delta)
	if searched or before != revealed_count():
		host.checkpoint()

func take(i: int, comp: InvComponent) -> bool:
	if mirror or not active or not super.take(i, comp):
		return false
	host.stock_changed()
	return true
