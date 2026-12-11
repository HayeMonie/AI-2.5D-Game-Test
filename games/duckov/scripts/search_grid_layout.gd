extends RefCounted
## Stable storage coordinates, independent of the compact list of search entries.
var columns := 4
var rows := 3
var placements: Dictionary = {} # stable key -> [anchor, footprint, rotated]


func reset(width: int, height: int) -> void:
	columns = maxi(width, 1)
	rows = maxi(height, 1)
	placements.clear()


func place(key: int, size: Vector2i) -> Array:
	if placements.has(key):
		return placements[key]
	var fp := Vector2i(maxi(size.x, 1), maxi(size.y, 1))
	if mini(fp.x, fp.y) > columns:
		# Only variable-size hosts (e.g. corpse loot) can exceed their default width.
		# Widen without moving previously placed items to another row.
		_widen(mini(fp.x, fp.y))
	while true:
		for turned in [false, true]:
			var dims: Vector2i = Vector2i(fp.y, fp.x) if turned else fp
			if dims.x > columns or dims.y > rows:
				continue
			for y in range(rows - dims.y + 1):
				for x in range(columns - dims.x + 1):
					var area := Rect2i(Vector2i(x, y), dims)
					if not _overlaps(area):
						var value := [y * columns + x, dims, turned]
						placements[key] = value
						return value
		rows += 1
	return []


func _widen(width: int) -> void:
	for value: Array in placements.values():
		var cell: int = value[0]
		value[0] = (cell / columns) * width + cell % columns
	columns = width


func _overlaps(area: Rect2i) -> bool:
	for value: Array in placements.values():
		var cell: int = value[0]
		if area.intersects(Rect2i(Vector2i(cell % columns, cell / columns), value[1])):
			return true
	return false
