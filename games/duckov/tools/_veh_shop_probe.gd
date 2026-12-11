extends Node3D

const MAIN := "res://games/duckov/scenes/main.tscn"
const MASK := 11

var _game: Node = null
var _terr: Node = null


func _ready() -> void:
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	await get_tree().create_timer(3.0).timeout
	_terr = _game.get_node_or_null("Terrain")
	var found := 0
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(f)
		var cx := float(c.get("x", 0.0))
		var cz := float(c.get("z", 0.0))
		for dz in range(-12, 13, 2):
			for dx in range(4, 41, 2):
				var x := cx + float(dx)
				var z := cz + float(dz)
				if _fits(f, x, z):
					print("FIT %s anchor=(%.0f,%.0f) rel=(%d,%d)" % [f, x, z, dx, dz])
					found += 1
					if found >= 40:
						get_tree().quit(0)
						return
		for dz in range(-10, 25, 2):
			for dx in range(8, 49, 2):
				var x := cx + float(dx)
				var z := cz + float(dz)
				if _merchant_clear(f, x, z):
					print("MERCHANT %s (%.0f,%.0f) rel=(%d,%d)" % [f, x, z, dx, dz])
	print("done found=%d" % found)
	get_tree().quit(0)


func _fits(faction: String, ax: float, az: float) -> bool:
	for row in 2:
		for col in 3:
			var x := ax + 6.5 * float(col)
			var z := az + 7.5 * float(row)
			if not _clear(x, z):
				return false
	var c := FactionDefs.safe_circle(faction)
	var d := Vector2(ax + 6.5 - float(c.get("x", 0.0)),
		az + 3.75 - float(c.get("z", 0.0))).length()
	return d >= 12.0 and d <= 55.0


func _merchant_clear(faction: String, x: float, z: float) -> bool:
	var y := 0.0
	if _terr != null and _terr.has_method("height_at"):
		y = float(_terr.call("height_at", x, z))
	var shape := BoxShape3D.new()
	shape.size = Vector3(3.8, 3.2, 3.0)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), Vector3(x, y + 0.05 + 1.6, z))
	q.collision_mask = MASK
	q.collide_with_bodies = true
	q.collide_with_areas = false
	if not get_world_3d().direct_space_state.intersect_shape(q, 8).is_empty():
		return false
	for n in get_tree().get_nodes_in_group("shop_site") \
			+ get_tree().get_nodes_in_group("logi_site") \
			+ get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and s.global_position.distance_to(Vector3(x, s.global_position.y, z)) < 9.0:
			return false
	return true


func _clear(x: float, z: float) -> bool:
	var y := 0.0
	if _terr != null and _terr.has_method("height_at"):
		y = float(_terr.call("height_at", x, z))
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.65, 2.45, 5.15)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), Vector3(x, y + 0.05 + 2.45 * 0.5, z))
	q.collision_mask = MASK
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hits := get_world_3d().direct_space_state.intersect_shape(q, 8)
	return hits.is_empty()
