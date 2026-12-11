extends SceneTree

var _inst: Node = null
var _frames := 0


func _initialize() -> void:
	var ps := load("res://games/duckov/scenes/world_collision.scn") as PackedScene
	_inst = ps.instantiate()
	root.add_child(_inst)


func _physics_process(_d: float) -> bool:
	_frames += 1
	if _frames < 10:
		return false
	var ss: PhysicsDirectSpaceState3D = _inst.get_world_3d().direct_space_state
	var pts := [Vector2(180.0, -620.0), Vector2(227.7, -451.6), Vector2(980.0, -400.0)]
	for p in pts:
		for span in [[5.0, -10.0], [60.0, -60.0], [400.0, -300.0]]:
			var q := PhysicsRayQueryParameters3D.create(
				Vector3(p.x, float(span[0]), p.y), Vector3(p.x, float(span[1]), p.y))
			q.collide_with_bodies = true
			q.collide_with_areas = false
			var hit: Dictionary = ss.intersect_ray(q)
			var s := "MISS"
			if not hit.is_empty():
				var hp: Vector3 = hit["position"]
				s = "y=%.3f %s" % [hp.y, str(hit["collider"]).substr(0, 40)]
			print("[p2] (%.1f,%.1f) span=%.0f..%.0f -> %s" % [p.x, p.y, float(span[0]), float(span[1]), s])
	return true
