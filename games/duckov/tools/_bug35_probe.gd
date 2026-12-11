extends Node3D

const RENDER_SCENE := "res://games/duckov/scenes/world_render.scn"
const COLLISION_SCENE := "res://games/duckov/scenes/world_collision.scn"


func _ready() -> void:
	await get_tree().process_frame
	var render := (load(RENDER_SCENE) as PackedScene).instantiate() as LevelRender
	add_child(render)
	var collision := (load(COLLISION_SCENE) as PackedScene).instantiate()
	add_child(collision)
	await get_tree().process_frame
	render.apply_instance_data()
	print("[bug35-probe] render groups=%d transforms=%d" % [
		render.group_names.size(), render.instance_transforms.size()])
	var visible_instances := 0
	for g in range(mini(6, render.group_names.size())):
		var gi := render.get_node_or_null(render.group_names[g]) as MultiMeshInstance3D
		if gi == null or gi.multimesh == null:
			continue
		var xf0 := gi.multimesh.get_instance_transform(0) if gi.multimesh.instance_count > 0 else Transform3D.IDENTITY
		print("[bug35-probe] group[%d]=%s count=%d x0=%s basis=%.3f" % [
			g, render.group_names[g], gi.multimesh.instance_count,
			str(xf0.origin), xf0.basis.x.length()])
	for name in render.group_names:
		var mmi := render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi != null and mmi.multimesh != null:
			visible_instances += mmi.multimesh.instance_count
	print("[bug35-probe] visible instances=%d expected=%d" % [
		visible_instances, render.instance_transforms.size() / 12])
	var bodies := 0
	var samples: Array[String] = []
	var matched := 0
	var wanted := ["metalboard", "woodboard", "container", "waterbutt", "pipe", "fence"]
	var category_hits := {"metalboard": 0, "woodboard": 0, "container": 0,
		"waterbutt": 0, "pipe": 0, "fence": 0}
	var category_exact := {"metalboard": 0, "woodboard": 0, "container": 0,
		"waterbutt": 0, "pipe": 0, "fence": 0}
	for n in _walk(collision):
		if not (n is StaticBody3D) or not n.has_meta(&"src_mesh"):
			continue
		bodies += 1
		var src := str(n.get_meta(&"src_mesh", "")).to_lower()
		var category := ""
		for w in wanted:
			if src.contains(w):
				category = w
				break
		if category != "":
			category_hits[category] = int(category_hits[category]) + 1
		if category != "" and samples.size() < 12:
			var body := n as StaticBody3D
			var cs := body.get_node_or_null("S") as CollisionShape3D
			var ab := _shape_aabb(cs)
			var match := _best_match(render, ab.get_center(), ab)
			if float(match.get("score", 9999.0)) < 100.0:
				matched += 1
				category_exact[category] = int(category_exact[category]) + 1
			samples.append("%s box=%s center=%s match=%s" % [
				src, str(ab.size),
				str(ab.get_center()), str(match)])
	print("[bug35-probe] collision bodies=%d" % bodies)
	print("[bug35-probe] sampled exact matches=%d/%d" % [matched, samples.size()])
	for w in wanted:
		print("[bug35-probe] family %s exact_sample=%d total=%d" % [
			w, int(category_exact[w]), int(category_hits[w])])
	for s in samples:
		print("[bug35-probe] %s" % s)
	get_tree().quit(0)


func _walk(n: Node) -> Array[Node]:
	var out: Array[Node] = [n]
	for c in n.get_children():
		out.append_array(_walk(c))
	return out


func _shape_aabb(cs: CollisionShape3D) -> AABB:
	if cs == null or cs.shape == null:
		return AABB()
	if cs.shape is ConcavePolygonShape3D:
		var faces := (cs.shape as ConcavePolygonShape3D).get_faces()
		if not faces.is_empty():
			var ab := AABB(faces[0], Vector3.ZERO)
			for p in faces:
				ab = ab.expand(p)
			return cs.global_transform * ab
	var dbg := cs.shape.get_debug_mesh()
	return AABB() if dbg == null else cs.global_transform * dbg.get_aabb()


func _best_match(render: LevelRender, point: Vector3, want: AABB) -> Dictionary:
	var best := {"group": "", "index": -1, "score": 1e20, "distance": 0.0,
		"size": Vector3.ZERO,
		"center": Vector3.ZERO}
	var best_candidates: Array[Dictionary] = []
	var gi := 0
	var point_instances := 0
	var near_instances := 0
	var shape_instances := 0
	for name in render.group_names:
		var mmi := render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			gi += 1
			continue
		var mm := mmi.multimesh
		var local := mm.mesh.get_aabb()
		var root_xf := mmi.global_transform
		for i in mm.instance_count:
			var xf := mm.get_instance_transform(i)
			if xf.basis.x.length() < 0.0001:
				continue
			var ab := root_xf * (xf * local)
			if ab.grow(0.75).has_point(point):
				point_instances += 1
			if want.grow(0.75).has_point(ab.get_center()):
				near_instances += 1
			var shape_error := (ab.size - want.size).abs().length()
			if shape_error < 2.0:
				shape_instances += 1
			var score := shape_error * 2.0 + ab.get_center().distance_to(want.get_center())
			if not ab.grow(0.75).has_point(point) or not want.grow(0.75).has_point(ab.get_center()):
				continue
			if best_candidates.size() < 3:
				best_candidates.append({"group": str(name), "index": i,
					"score": score, "size": ab.size, "center": ab.get_center()})
			if score < float(best["score"]):
				best = {"group": str(name), "index": i, "score": score,
					"distance": ab.get_center().distance_to(want.get_center()),
					"size": ab.size, "center": ab.get_center()}
		gi += 1
	best["point_instances"] = point_instances
	best["near_instances"] = near_instances
	best["shape_instances"] = shape_instances
	if best["index"] == -1 and not best_candidates.is_empty():
		best_candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["score"]) < float(b["score"]))
		best = best_candidates[0]
	return best
