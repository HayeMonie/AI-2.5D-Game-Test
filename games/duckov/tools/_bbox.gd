extends SceneTree
## 打印渲染层里名字命中关键字的实例世界包围盒（按实例拆开，不合并）。
##
##   BB_WANT  网格名片段   BB_X0/BB_X1/BB_Z0/BB_Z1  只看落在这个 XZ 盒子里的
##
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_bbox.gd

const RENDER := "res://games/duckov/scenes/level34_render.scn"


func _initialize() -> void:
	var want := OS.get_environment("BB_WANT")
	if want == "":
		want = "Door"
	var x0 := _fenv("BB_X0", -1e9)
	var x1 := _fenv("BB_X1", 1e9)
	var z0 := _fenv("BB_Z0", -1e9)
	var z1 := _fenv("BB_Z1", 1e9)
	var src := OS.get_environment("BB_SRC")
	var path := RENDER
	if src != "":
		path = src
	var ps := load(path) as PackedScene
	if ps == null:
		print("[bb] read fail")
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	if src != "":
		_scan(inst)
		quit(0)
		return
	if inst is LevelRender:
		(inst as LevelRender).apply_instance_data()
	print("[bb] dbg root=%s inside=%s path=%s kids=%d" % [
		inst.name, str(inst.is_inside_tree()), inst.get_path(), inst.get_child_count()])
	var probe := inst.get_child(0) as MultiMeshInstance3D
	if probe != null and probe.multimesh != null:
		var lr := inst as LevelRender
		var head := ""
		for q in range(12):
			head += " %.1f" % lr.instance_transforms[q]
		print("[bb] dbg g0=%s count=%d t0=%s applied=%s ntrans=%d groups=%d counts0=%d head=%s" % [
			probe.name, probe.multimesh.instance_count,
			str(probe.multimesh.get_instance_transform(0).origin),
			str(lr._applied), lr.instance_transforms.size(),
			lr.group_names.size(), lr.group_counts[0] as int, head])
	for ch in inst.get_children():
		var mmi := ch as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mesh: Mesh = mmi.multimesh.mesh
		var key := mesh.resource_path
		if mesh.has_meta("mat_key"):
			key = mesh.get_meta("mat_key") as String
		if not key.contains(want):
			continue
		var carved := mesh.has_meta("mat_key")
		var mm := mmi.multimesh
		var n := 1 if carved else mm.instance_count
		for i in range(n):
			var xf := Transform3D.IDENTITY
			if not carved:
				xf = mmi.global_transform * mm.get_instance_transform(i)
			var ab := xf * mesh.get_aabb()
			var c := ab.get_center()
			if c.x < x0 or c.x > x1 or c.z < z0 or c.z > z1:
				continue
			print("[bb] %-40s x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]  (%.2f x %.2f x %.2f)" % [
				key.get_file(), ab.position.x, ab.end.x, ab.position.y, ab.end.y,
				ab.position.z, ab.end.z, ab.size.x, ab.size.y, ab.size.z])
	quit(0)


func _fenv(k: String, d: float) -> float:
	var raw := OS.get_environment(k)
	return float(raw) if raw != "" else d


## 原始美术场景：headless 下节点进不了树，global_transform 拿不到，
## 这里手工把父级变换一级级乘上去
func _scan(n: Node) -> void:
	var mi := n as MeshInstance3D
	if mi != null and mi.mesh != null and mi.name.contains(OS.get_environment("BB_WANT")):
		var t := Transform3D.IDENTITY
		var p: Node3D = mi
		while p != null:
			t = p.transform * t
			p = p.get_parent() as Node3D
		var ab := t * mi.mesh.get_aabb()
		var c := ab.get_center()
		if c.x >= _fenv("BB_X0", -1e9) and c.x <= _fenv("BB_X1", 1e9) \
				and c.z >= _fenv("BB_Z0", -1e9) and c.z <= _fenv("BB_Z1", 1e9):
			print("[bb] %-40s x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]  (%.2f x %.2f x %.2f)" % [
				mi.name, ab.position.x, ab.end.x, ab.position.y, ab.end.y,
				ab.position.z, ab.end.z, ab.size.x, ab.size.y, ab.size.z])
	for ch in n.get_children():
		_scan(ch)
