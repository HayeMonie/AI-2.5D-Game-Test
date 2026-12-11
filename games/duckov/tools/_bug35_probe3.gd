extends Node3D

const RENDER_SCENE := "res://games/duckov/scenes/world_render.scn"


func _ready() -> void:
	await get_tree().process_frame
	var render := (load(RENDER_SCENE) as PackedScene).instantiate() as LevelRender
	add_child(render)
	await get_tree().process_frame
	render.apply_instance_data()
	print("[probe3] first12=%s" % str(render.instance_transforms.slice(0, 12)))
	print("[probe3] groups=%d counts0=%d names0=%s" % [
		render.group_names.size(),
		int(render.group_counts[0]) if render.group_counts.size() > 0 else -1,
		render.group_names[0] if render.group_names.size() > 0 else ""])
	var centers: Array[Vector3] = []
	var sizes: Array[Vector3] = []
	var sample := Vector3.ZERO
	for name in render.group_names:
		var mmi := render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mm := mmi.multimesh
		var local := mm.mesh.get_aabb()
		var root_xf := mmi.global_transform
		for i in mm.instance_count:
			var xf := mm.get_instance_transform(i)
			if xf.basis.x.length() < 0.0001:
				continue
			var ab := root_xf * (xf * local)
			var c := ab.get_center()
			centers.append(c)
			sizes.append(ab.size)
			if centers.size() == 1000:
				sample = c
	print("[probe3] instances=%d first=%s x500=%s last=%s max_x=%.1f max_z=%.1f" % [
		centers.size(), str(centers[0]), str(sample), str(centers[-1]),
		_max_axis(centers, 0), _max_axis(centers, 2)])
	var point := Vector3(457.346, 1.49091, -100.748)
	var best := 1e20
	var best_at := Vector3.ZERO
	for c in centers:
		var d := c.distance_to(point)
		if d < best:
			best = d
			best_at = c
	print("[probe3] nearest_to_collision=%s d=%.2f" % [str(best_at), best])
	get_tree().quit(0)


func _max_axis(centers: Array[Vector3], axis: int) -> float:
	var m := -1e20
	for c in centers:
		m = maxf(m, c[axis])
	return m
