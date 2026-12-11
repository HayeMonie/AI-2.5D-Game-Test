extends SceneTree
func _process(_d) -> bool:
	var m = load("res://games/duckov/art/level/terrain_mask_world.res")
	print("mask res: ", m)
	print("  origin=", m.get("origin"), " size=", m.get("size"))
	var img = m.get("image")
	if img == null:
		print("  no image prop; props=", m.get_property_list().size())
	else:
		print("  img ", img.get_width(), "x", img.get_height())
	var h = load("res://games/duckov/data/terrain_height_world.res")
	print("height size=", h.get("size"), " world_rect=", h.get("world_rect"))
	quit(0)
	return true
