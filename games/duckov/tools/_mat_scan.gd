extends SceneTree
## 体检关卡渲染层：每一组 MultiMesh 用的是什么材质。没有材质的组在引擎里
## 会按默认白模渲染，关卡里那些"白色长方体"就是这么来的。顺便统计每组有多少
## 实例是"房间尺寸的大盒"（三边都 >= 2 m 且最大边 <= 24 m，正好落在遮挡系统的
## shell_max_extent 之内，也就是会被外壳规则整体淡出的那些）。
## 用法（无渲染，headless 即可）:
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_mat_scan.gd

var _frames := 0
var _main: Node = null


func _initialize() -> void:
	_main = (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 20:
		return false
	_scan()
	return true


func _scan() -> void:
	var lr := _main.get_node_or_null("LevelRender")
	if lr == null:
		print("[mat] 找不到 LevelRender")
		return
	if lr.has_method("apply_instance_data"):
		lr.call("apply_instance_data")
	var total_groups := 0
	var white_groups := 0
	for child in lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		total_groups += 1
		var mesh := mm.mesh
		var mat0 := mesh.surface_get_material(0) if mesh.get_surface_count() > 0 else null
		var ovr := mmi.material_override
		var is_white := (mat0 == null and ovr == null)
		if is_white:
			white_groups += 1
		var la := mesh.get_aabb().size
		var n := mini(mm.instance_count, 6000)
		var big := 0
		var sample := ""
		for i in range(n):
			var t := mm.get_instance_transform(i)
			var sz := Vector3(
				absf(t.basis.x.x) * la.x + absf(t.basis.y.x) * la.y + absf(t.basis.z.x) * la.z,
				absf(t.basis.x.y) * la.x + absf(t.basis.y.y) * la.y + absf(t.basis.z.y) * la.z,
				absf(t.basis.x.z) * la.x + absf(t.basis.y.z) * la.y + absf(t.basis.z.z) * la.z)
			var mn := minf(sz.x, minf(sz.y, sz.z))
			var mx := maxf(sz.x, maxf(sz.y, sz.z))
			if mn >= 2.0 and mx <= 24.0:
				big += 1
				if sample == "":
					sample = "中心=(%.1f,%.1f,%.1f) 尺寸=(%.1f,%.1f,%.1f)" % [
						t.origin.x, t.origin.y, t.origin.z, sz.x, sz.y, sz.z]
		print("[mat] %-22s mesh=%-14s 实例=%-5d 本地=(%.2f,%.2f,%.2f) 无材质=%s 房间盒=%d/%d %s" % [
			mmi.name,
			mesh.resource_name if mesh.resource_name != "" else "(无名)",
			mm.instance_count, la.x, la.y, la.z,
			"是" if is_white else "否", big, n, sample])
	print("[mat] 组数=%d  无材质(默认白模)组=%d" % [total_groups, white_groups])
