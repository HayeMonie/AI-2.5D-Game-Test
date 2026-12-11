extends SceneTree
func _process(_d) -> bool:
	var m = load("res://games/duckov/art/level/terrain_mask_world.res")
	var img = m.get("image") as Image
	var W := img.get_width(); var H := img.get_height()
	var n_grass := 0; var n_road := 0; var n_built := 0; var n_mud := 0; var n_dirt := 0; var tot := 0
	for y in range(0, H, 4):
		for x in range(0, W, 4):
			var c := img.get_pixel(x, y)
			tot += 1
			var rest: float = maxf(1.0 - c.r - c.g, 0.001)
			var wg: float = clampf(c.b / rest, 0.0, 1.0)
			var wm: float = clampf(c.a / rest, 0.0, 1.0)
			if c.r > 0.5: n_road += 1
			elif c.g > 0.5: n_built += 1
			elif wg > 0.5: n_grass += 1
			elif wm > 0.5: n_mud += 1
			else: n_dirt += 1
	print("[mask] 采样 %d 点（每 4 m）" % tot)
	print("[mask] 路 %.1f%%  建筑夯实土 %.1f%%  草 %.1f%%  泥 %.1f%%  其余裸土/过渡 %.1f%%" % [
		100.0 * n_road / tot, 100.0 * n_built / tot, 100.0 * n_grass / tot, 100.0 * n_mud / tot, 100.0 * n_dirt / tot])
	quit(0)
	return true
