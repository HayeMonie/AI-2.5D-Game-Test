extends SceneTree
## 在渲染层（MultiMesh 实例）里找"盒子状的大外壳"：三边都够长、最大边不超过
## 遮挡系统的 24 m 上限（超过的永远不会被遮挡）。站在它们里面触发外壳规则，
## 幽灵副本就会变成一个罩住建筑的白色长方体。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_bigshell_scan.gd

const RENDER := "res://games/duckov/scenes/level34_render.scn"
const MIN_EDGE := 4.0
const MAX_EXTENT := 24.0


func _initialize() -> void:
	var rd := (load(RENDER) as PackedScene).instantiate()
	root.add_child(rd)
	if rd.has_method("apply_instance_data"):
		rd.call("apply_instance_data")
	var out: Array = []
	for child in rd.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		if mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mm := mmi.multimesh
		var local := mm.mesh.get_aabb()
		var cl := local.get_center()
		var hl := local.size * 0.5
		for i in range(mm.instance_count):
			# _initialize 里还没进树，global_transform 拿不到；父节点就是 root，直接用 transform
			var t := mmi.transform * mm.get_instance_transform(i)
			var c := t * cl
			var half := t.basis.x.abs() * hl.x + t.basis.y.abs() * hl.y + t.basis.z.abs() * hl.z
			if half.x * 2.0 < MIN_EDGE or half.y * 2.0 < MIN_EDGE or half.z * 2.0 < MIN_EDGE:
				continue
			var ex := maxf(half.x, maxf(half.y, half.z)) * 2.0
			if ex > MAX_EXTENT:
				continue
			out.append({"g": mmi.name, "c": c, "h": half, "e": ex, "m": mm.mesh.resource_name})
	out.sort_custom(func(a, b): return (a["e"] as float) < (b["e"] as float))
	for e in out.slice(0, mini(30, out.size())):
		var c: Vector3 = e["c"] as Vector3
		var h: Vector3 = e["h"] as Vector3
		print("[shell] 组=%-28s 中心=(%.1f, %.1f, %.1f) 半尺寸=(%.1f, %.1f, %.1f) 最大边=%.1f mesh=%s" % [
			e["g"] as String, c.x, c.y, c.z, h.x, h.y, h.z,
			e["e"] as float, e["m"] as String])
	print("[shell] 合计 %d 个" % out.size())
	quit(0)
