extends SceneTree

const RENDER := "res://games/duckov/scenes/level34_render.scn"

var _frame := 0


func _initialize() -> void:
	root.add_child((load(RENDER) as PackedScene).instantiate())


func _physics_process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	var lr := root.get_node("Level34Render")
	var mmi := lr.get_node("G321") as MultiMeshInstance3D
	var tfs: PackedFloat32Array = lr.get("instance_transforms")
	var counts: PackedInt32Array = lr.get("group_counts")
	var names: PackedStringArray = lr.get("group_names")
	var cur := 0
	for gi in range(names.size()):
		if int(counts[gi]) == 0:
			continue
		if names[gi] != "G321":
			cur += int(counts[gi]) * 12
			continue
		var t := Transform3D(
			Vector3(tfs[cur + 119*12], tfs[cur + 119*12+1], tfs[cur + 119*12+2]),
			Vector3(tfs[cur + 119*12+3], tfs[cur + 119*12+4], tfs[cur + 119*12+5]),
			Vector3(tfs[cur + 119*12+6], tfs[cur + 119*12+7], tfs[cur + 119*12+8]),
			Vector3(tfs[cur + 119*12+9], tfs[cur + 119*12+10], tfs[cur + 119*12+11]))
		var mesh := mmi.multimesh.mesh
		var la := mesh.get_aabb()
		print("[dbg] group G321 idx119 mesh=%s" % mesh.resource_path.get_file())
		print("[dbg] origin=%s" % str(t.origin))
		print("[dbg] local AABB=%s size=%s" % [str(la.position), str(la.size)])
		print("[dbg] 世界 AABB=%s size=%s" % [str((t * la).position), str(la.size)])
		var verts := PackedVector3Array()
		for s in range(mesh.get_surface_count()):
			var vv := (mesh.surface_get_arrays(s))[Mesh.ARRAY_VERTEX] as PackedVector3Array
			for p in vv:
				verts.append(t * p)
		var ab := AABB()
		for p in verts:
			ab = ab.expand(p)
		print("[dbg] 实际顶点世界 AABB=%s size=%s (%d 点)" % [str(ab.position), str(ab.size), verts.size()])
		break
	quit(0)
	return true