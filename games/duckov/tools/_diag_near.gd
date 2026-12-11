extends SceneTree
const RENDER := "res://games/duckov/scenes/world_render.scn"
const TERRAIN := "res://games/duckov/scenes/terrain.tscn"
var _done := false
func _process(_d) -> bool:
	if _done: return true
	_done = true
	var terr := (load(TERRAIN) as PackedScene).instantiate()
	root.add_child(terr)
	var level := (load(RENDER) as PackedScene).instantiate()
	root.add_child(level)
	var items := []
	_collect(level, items)
	for pt in [Vector2(481,-347), Vector2(155,-301), Vector2(315,-350)]:
		print("[near] ==== 点 (%.0f, %.0f) 地形 %.2f" % [pt.x, pt.y, terr.height_at(pt.x, pt.y)])
		var n := 0
		for it in items:
			var ab: AABB = it["aabb"]
			if pt.x < ab.position.x - 8 or pt.x > ab.end.x + 8: continue
			if pt.y < ab.position.z - 8 or pt.y > ab.end.z + 8: continue
			var s := ab.size
			if s.x < 2.0 or s.z < 2.0: continue
			n += 1
			if n <= 12:
				print("[near]   %-40s 底%.2f 顶%.2f 尺寸(%.0f,%.0f,%.0f)" % [
					(it["path"] as String).get_file().substr(0, 40), ab.position.y, ab.end.y, s.x, s.y, s.z])
		print("[near]   附近大件总数 %d" % n)
	quit(0)
	return true


func _collect(level, out):
	var names := level.get("group_names") as PackedStringArray
	var counts := level.get("group_counts") as PackedInt32Array
	var tf := level.get("instance_transforms") as PackedFloat32Array
	var k := 0
	for gi in range(names.size()):
		var mmi := level.get_node_or_null(names[gi]) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			k += int(counts[gi]); continue
		var base := mmi.multimesh.mesh.get_aabb()
		var path := mmi.multimesh.mesh.resource_path
		for _i in range(int(counts[gi])):
			var o := k * 12; k += 1
			if o + 11 >= tf.size(): continue
			var xf := Transform3D(Vector3(tf[o],tf[o+1],tf[o+2]),Vector3(tf[o+3],tf[o+4],tf[o+5]),Vector3(tf[o+6],tf[o+7],tf[o+8]),Vector3(tf[o+9],tf[o+10],tf[o+11]))
			out.append({"path": path, "aabb": xf * base})
