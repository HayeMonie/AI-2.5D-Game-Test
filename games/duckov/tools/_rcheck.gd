extends SceneTree
## 核对烘焙出来的渲染层：每一组的世界 AABB、三角数、有没有材质。
##
##   RBOX="x0,z0,x1,z1"  只打印跟这个 XZ 盒子相交的组
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_rcheck.gd

const RENDER := "res://games/duckov/scenes/level34_render.scn"


func _initialize() -> void:
	var raw := OS.get_environment("RBOX")
	var lo := Vector2(-1e30, -1e30)
	var hi := Vector2(1e30, 1e30)
	if raw != "":
		var p := raw.split(",")
		lo = Vector2(float(p[0]), float(p[1]))
		hi = Vector2(float(p[2]), float(p[3]))
	var ps := load(RENDER) as PackedScene
	if ps == null:
		print("[rc] 读不到 " + RENDER)
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	var lr := inst as LevelRender
	if lr != null:
		lr.apply_instance_data()
	var n := 0
	for c in inst.get_children():
		var mmi := c as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		var mm := mmi.multimesh
		var mesh: Mesh = mm.mesh
		var ab := mmi.global_transform * mesh.get_aabb() if mesh != null else AABB()
		if not mesh.get_aabb().size.is_zero_approx():
			ab = AABB()
			for i in range(mm.instance_count):
				var b: AABB = mmi.global_transform * (mm.get_instance_transform(i) * mesh.get_aabb())
				ab = b if ab.size == Vector3.ZERO else ab.merge(b)
		if ab.position.x > hi.x or ab.end.x < lo.x or ab.position.z > hi.y or ab.end.z < lo.y:
			continue
		n += 1
		var tris := 0
		for s in range(mesh.get_surface_count()):
			var arr: Array = mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
			if v != null:
				tris += v.size() / 3
		print("[rc] %-10s inst=%-4d tris=%-7d mat=%-5s key=%s" % [
			mmi.name, mm.instance_count, tris,
			str(mmi.material_override != null),
			str(mesh.get_meta("mat_key", "") if mesh.has_meta("mat_key") else "-")])
		print("       aabb x[%.1f..%.1f] y[%.1f..%.1f] z[%.1f..%.1f] path=%s" % [
			ab.position.x, ab.end.x, ab.position.y, ab.end.y, ab.position.z, ab.end.z,
			mesh.resource_path.get_file() if mesh.resource_path != "" else "(runtime)"])
	print("[rc] 命中 %d 组" % n)
	quit(0)
