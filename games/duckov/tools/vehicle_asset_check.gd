extends Node3D
## 资产闸门：按真实代码路径（`vehicle.tscn` + `vehicle_body.gd`）建出第八档直升机，
## 量比例 / 旋翼轴心 / LOD 面数，并出两张截图（侧视 + 俯视）。改资产后跑一次。
##
##   godot --path . res://games/duckov/tools/vehicle_asset_check.tscn

var _n := 0
var _vp: SubViewport
var _cam: Camera3D
var _v: Node3D
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(1100, 720)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	var world := Node3D.new()
	_vp.add_child(world)

	var ground := MeshInstance3D.new()
	var gm := PlaneMesh.new()
	gm.size = Vector2(60.0, 60.0)
	ground.mesh = gm
	world.add_child(ground)

	# 真实路径：档位表第八档，外观由 vehicle_body.gd 里新接的 FBX 资产构建
	var vs := load("res://games/duckov/scenes/vehicle.tscn") as PackedScene
	_v = vs.instantiate() as Node3D
	_v.set("def_id", "vehicle_heli_transport")
	world.add_child(_v)

	# 碰撞盒（档位表 2.6 x 3.0 x 8.0，中心 y=1.5）与 1.7 m 人形、1 m 量块
	world.add_child(_wire_box(Vector3(2.6, 3.0, 8.0), Vector3(0.0, 1.5, 0.0),
		Color(1.0, 0.35, 0.0, 0.30)))
	world.add_child(_wire_box(Vector3(0.6, 1.7, 0.35), Vector3(6.5, 0.85, 0.0),
		Color(0.2, 0.9, 0.4, 0.55)))
	world.add_child(_wire_box(Vector3(1.0, 1.0, 1.0), Vector3(6.5, 0.5, 3.0),
		Color(0.4, 0.7, 1.0, 0.55)))

	var sun := DirectionalLight3D.new()
	world.add_child(sun)
	sun.look_at_from_position(Vector3(12.0, 18.0, 10.0), Vector3(0.0, 1.5, 0.0), Vector3.UP)
	sun.light_energy = 2.4
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	fill.look_at_from_position(Vector3(-10.0, 8.0, -8.0), Vector3(0.0, 1.5, 0.0), Vector3.UP)
	fill.light_energy = 0.7

	_cam = Camera3D.new()
	_vp.add_child(_cam)
	_cam.position = Vector3(9.0, 4.2, 10.5)
	_cam.look_at_from_position(_cam.position, Vector3(0.0, 1.5, 0.0), Vector3.UP)


func _process(_d: float) -> void:
	_n += 1
	if _n == 8 and not _done:
		_done = true
		_report()
		_shot("res://_heli_check_side.png")
		_cam.position = Vector3(0.0, 13.0, 0.5)
		_cam.look_at_from_position(_cam.position, Vector3(0.0, 1.0, 0.0), Vector3.UP)
	if _n == 16:
		_shot("res://_heli_check_top.png")
		get_tree().quit(0)


func _wire_box(size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	return mi


func _report() -> void:
	var body := _v.get_node_or_null("Body") as Node3D
	print("[heli] vehicle children: %s" % str(_child_names(_v)))
	if body == null:
		printerr("[heli] Body node missing")
		return
	print("[heli] body children: %s" % str(_child_names(body)))
	var box := _world_aabb(body)
	print("[heli] aabb size = %s" % _fmt(box.size))
	print("[heli] aabb min  = %s  max = %s" % [_fmt(box.position), _fmt(box.end)])
	print("[heli] tris      = %d" % _tris(body))
	for c in body.get_children():
		if (c as Node3D) != null and str(c.name).begins_with("Rotor"):
			var pivot := c as Node3D
			var rb := _world_aabb(pivot)
			print("[heli] %s: pos=%s  aabb min %s max %s  tris=%d"
				% [pivot.name, _fmt(pivot.position), _fmt(rb.position), _fmt(rb.end), _tris(pivot)])
		elif c is MeshInstance3D:
			var mi := c as MeshInstance3D
			print("[heli] %s: range begin=%s end=%s tris=%d"
				% [mi.name, str(mi.visibility_range_begin), str(mi.visibility_range_end), _tris(mi)])


func _child_names(node: Node) -> Array:
	var out: Array = []
	for c in node.get_children():
		out.append("%s:%s" % [c.name, c.get_class()])
	return out


func _meshes(node: Node) -> Array:
	var out: Array = []
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		out.append_array(_meshes(c))
	return out


func _world_aabb(node: Node) -> AABB:
	var acc := AABB()
	var started := false
	for m in _meshes(node):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var local: AABB = mi.mesh.get_aabb()
		var t: Transform3D = mi.global_transform
		for corner in [
			Vector3(local.position.x, local.position.y, local.position.z),
			Vector3(local.end.x, local.position.y, local.position.z),
			Vector3(local.position.x, local.end.y, local.position.z),
			Vector3(local.end.x, local.end.y, local.position.z),
			Vector3(local.position.x, local.position.y, local.end.z),
			Vector3(local.end.x, local.position.y, local.end.z),
			Vector3(local.position.x, local.end.y, local.end.z),
			Vector3(local.end.x, local.end.y, local.end.z),
		]:
			var p: Vector3 = t * corner
			if not started:
				acc = AABB(p, Vector3.ZERO)
				started = true
			else:
				acc = acc.expand(p)
	return acc


func _tris(node: Node) -> int:
	var total := 0
	for m in _meshes(node):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var arr: Array = mi.mesh.surface_get_arrays(s)
			var idx := arr[Mesh.ARRAY_INDEX] as PackedInt32Array
			if idx == null:
				var verts := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
				total += verts.size() / 3
			else:
				total += idx.size() / 3
	return total


func _fmt(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]


func _shot(res_path: String) -> void:
	var img := _vp.get_texture().get_image()
	if img == null:
		printerr("[heli] no image from viewport")
		return
	var out := ProjectSettings.globalize_path(res_path)
	var err := img.save_png(out)
	print("[heli] shot -> %s (err=%d) size=%s" % [out, err, str(img.get_size())])
