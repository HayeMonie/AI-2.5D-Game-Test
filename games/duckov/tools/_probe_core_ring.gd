extends Node3D

const MAIN_SCENE := preload("res://games/duckov/scenes/main.tscn")


func _ready() -> void:
	var main := MAIN_SCENE.instantiate()
	add_child(main)
	await get_tree().create_timer(1.5).timeout
	var core := RustCore.first()
	if core == null:
		print("[ring] no core")
		get_tree().quit(1)
		return
	var space := core.get_world_3d().direct_space_state
	print("[ring] core=", core.global_position, " hp=", core.hp)
	for r in [2.5, 3.5, 5.0, 7.0]:
		var blockers := {}
		for i in 24:
			var a := TAU * float(i) / 24.0
			var origin := core.global_position + Vector3(cos(a) * float(r), 1.3, sin(a) * float(r))
			var aim := core.global_position + Vector3(0.0, 1.6, 0.0)
			var dir := (aim - origin).normalized()
			var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * 20.0, Bullet.HIT_MASK)
			q.collide_with_bodies = true
			q.collide_with_areas = true
			var hit := space.intersect_ray(q)
			var key := "-"
			if not hit.is_empty():
				var col := hit["collider"] as Node
				key = "%s  %s" % [str(col.name), str(col.get_path())] if col != null else "?"
			blockers[key] = int(blockers.get(key, 0)) + 1
		print("[ring] r=%.1f blockers=%s" % [float(r), str(blockers)])
	get_tree().quit(0)
