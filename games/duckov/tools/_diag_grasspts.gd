extends SceneTree
func _process(_d) -> bool:
	var m = load("res://games/duckov/art/level/terrain_mask_world.res")
	var img = m.get("image") as Image
	var orig: Vector2 = m.get("origin"); var sz: Vector2 = m.get("size")
	var terr = (load("res://games/duckov/scenes/terrain.tscn") as PackedScene).instantiate()
	root.add_child(terr)
	var out := []
	for wy in range(-900, 240, 30):
		for wx in range(-20, 2200, 30):
			var px := int(wx - orig.x); var py := int(wy - orig.y)
			if px < 0 or py < 0 or px >= img.get_width() or py >= img.get_height(): continue
			var c := img.get_pixel(px, py)
			var rest: float = maxf(1.0 - c.r - c.g, 0.001)
			var wg: float = clampf(c.b / rest, 0.0, 1.0)
			if wg > 0.75 and c.r < 0.15 and c.g < 0.15:
				out.append(Vector2(wx, wy))
	print("[grass] 草权重>0.75 的候选点 %d 个，抽样 12 个:" % out.size())
	var step: int = maxi(1, out.size() / 12)
	var i := 0
	while i < out.size() and i < 12 * step:
		var p: Vector2 = out[i]
		print("[grass]   (%.0f, %.0f) 地形高 %.2f" % [p.x, p.y, terr.height_at(p.x, p.y)])
		i += step
	quit(0)
	return true
