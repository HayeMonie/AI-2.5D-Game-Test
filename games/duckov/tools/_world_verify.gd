extends SceneTree
## 拼接世界验收：加载烘焙好的碰撞层，打印出生点 / 额外出生点 / 高度范围。
## 用法：godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_world_verify.gd
const COLLISION := "res://games/duckov/scenes/world_collision.scn"
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")


func _initialize() -> void:
	var inst := (load(COLLISION) as PackedScene).instantiate()
	root.add_child(inst)
	var spawn: Vector3 = inst.spawn_position
	var extra: Array = inst.extra_spawns
	print("[world_verify] spawn_position = ", spawn)
	print("[world_verify] extra_spawns(%d) = " % extra.size(), extra)
	print("[world_verify] level_min_y = ", inst.level_min_y, " level_max_y = ", inst.level_max_y)
	print("[world_verify] bodies = ", inst.collision_bodies, " chunks = ", inst.collision_chunks,
		" tris = ", inst.collision_triangles, " coverage = ", inst.collision_coverage_triangles)

	var n := WORLD_TILES.count()
	print("[world_verify] world_rect = ", WORLD_TILES.world_rect())
	var ok := true
	for i in n:
		var p: Vector3 = spawn if i == 0 else (extra[i - 1] if extra.size() >= i else Vector3.ZERO)
		var lr: Rect2 = (WORLD_TILES.tile(i) as Dictionary)["rect"] as Rect2
		var off: Vector2 = (WORLD_TILES.tile(i) as Dictionary)["offset"] as Vector2
		var inside := lr.has_point(Vector2(p.x, p.z) - off)
		print("  tile %d '%s' spawn %s inside_local_rect=%s" % [i, WORLD_TILES.name_of(i), p, inside])
		if not inside:
			ok = false
	print("[world_verify] result: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
