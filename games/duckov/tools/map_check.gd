extends SceneTree
## 烘焙结果自检：读 data/level_map.tres + 那张 PNG，确认
##   1) 资源存得对、比例尺算得对
##   2) 图里没有调试用的纯红/纯绿标记残留
##   3) 打印一张 ASCII 缩略图，肉眼确认方向和范围
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/map_check.gd

const TRES := "res://games/duckov/data/level_map.tres"
const COLS := 76


func _initialize() -> void:
	var map: LevelMap = load(TRES) as LevelMap
	if map == null:
		print("[check] FAILED to load %s" % TRES)
		quit(1)
		return
	print("[check] rect=%s tex=%s spawn=%s name=%s" % [
		str(map.world_rect), str(map.texture_size), str(map.spawn), map.display_name])
	print("[check] pixels_per_meter=%.3f" % map.pixels_per_meter())
	var img := Image.new()
	if img.load(map.image_path) != OK:
		print("[check] FAILED to load image %s" % map.image_path)
		quit(1)
		return
	print("[check] image=%s" % str(img.get_size()))
	var red := 0
	var green := 0
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			var c: Color = img.get_pixel(x, y)
			if c.r > 0.85 and c.g < 0.15 and c.b < 0.15:
				red += 1
			elif c.g > 0.85 and c.r < 0.15 and c.b < 0.15:
				green += 1
	print("[check] marker pixels: red=%d green=%d (both must be 0)" % [red, green])

	var rows := int(round(float(COLS) * float(img.get_height()) / float(img.get_width()) * 0.5))
	var ramp := " .:-=+*#%@"
	for r in range(rows):
		var line := ""
		for c2 in range(COLS):
			var x0 := int(float(c2) * float(img.get_width()) / float(COLS))
			var x1 := int(float(c2 + 1) * float(img.get_width()) / float(COLS))
			var y0 := int(float(r) * float(img.get_height()) / float(rows))
			var y1 := int(float(r + 1) * float(img.get_height()) / float(rows))
			var sum := 0.0
			var n := 0
			for y in range(y0, maxi(y1, y0 + 1)):
				for x in range(x0, maxi(x1, x0 + 1)):
					var cc: Color = img.get_pixel(x, y)
					sum += (cc.r + cc.g + cc.b) / 3.0
					n += 1
			var lum: float = sum / float(maxi(n, 1))
			line += ramp[clampi(int(floor(lum * float(ramp.length()))), 0, ramp.length() - 1)]
		print("  " + line)
	var uv := map.world_to_uv(Vector3(227.7, 0.0, -451.6))
	print("[check] spawn uv=%s -> px=%s" % [str(uv),
		str(Vector2(uv.x * float(img.get_width()), uv.y * float(img.get_height())))])
	quit(0)
