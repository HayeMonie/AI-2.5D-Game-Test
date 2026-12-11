extends SceneTree
## 沿一条线打穿墙射线，把每个命中点的 z 打出来：这堵墙的立面到底在哪个 z。
##
##   ZP_X0/ZP_X1/ZP_Y/ZP_Z0/ZP_Z1
##
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_zprobe.gd

const COLL := "res://games/duckov/scenes/level34_collision.scn"


func _initialize() -> void:
	var x0 := _fenv("ZP_X0", 256.5)
	var x1 := _fenv("ZP_X1", 268.5)
	var y := _fenv("ZP_Y", 1.0)
	var z0 := _fenv("ZP_Z0", -515.0)
	var z1 := _fenv("ZP_Z1", -540.0)
	var cps := load(COLL) as PackedScene
	if cps == null:
		print("[zp] read fail")
		quit(1)
		return
	root.add_child(cps.instantiate())
	await process_frame
	await process_frame
	var st: PhysicsDirectSpaceState3D = root.world_3d.direct_space_state
	var x := x0
	while x <= x1 + 1e-6:
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, y, z0), Vector3(x, y, z1))
		q.hit_from_inside = true
		var hits := st.intersect_ray(q)
		var txt := ""
		if not hits.is_empty():
			var p := hits["position"] as Vector3
			var nm := "?"
			if hits.has("collider") and hits["collider"] is Node:
				nm = (hits["collider"] as Node).name
			txt = "  hit z=%.2f  %s" % [p.z, nm]
		print("[zp] x=%.1f y=%.1f%s" % [x, y, txt])
		x += 0.25
	quit(0)


func _fenv(k: String, d: float) -> float:
	var raw := OS.get_environment(k)
	return float(raw) if raw != "" else d
