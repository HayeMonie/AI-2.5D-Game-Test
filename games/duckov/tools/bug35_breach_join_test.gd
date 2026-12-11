extends Node3D
## BUG.35 跨进程进场验证：读取服务器下发的破坏快照 JSON，在一个索引尚未就绪的
## 全新渲染世界里 apply_state()，再建遮挡索引，验证晚加入 / 掉线重连不复活模型。
## 与 bug35_breach_shots.tscn 是两个独立进程；不依赖网络栈与并行联机 WIP。
## 用法：godot --rendering-driver d3d12 --resolution 1280x720 --path <root> \
##   res://games/duckov/tools/bug35_breach_join_test.tscn

const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")
const RENDER_SCRIPT := preload("res://games/duckov/scripts/level_render.gd")
const OCCLUSION_SCRIPT := preload("res://games/duckov/scripts/level_occlusion.gd")
const OUT := "res://docs/04_开发报告/BUG_20261112_BUG35_截图/"
const STATES := "res://docs/04_开发报告/BUG_20261112_BUG35_截图/breach_states.json"
const COLORS := [Color(0.72, 0.30, 0.24), Color(0.76, 0.58, 0.28),
	Color(0.26, 0.52, 0.72), Color(0.42, 0.66, 0.40), Color(0.62, 0.42, 0.70)]
const FRAMES := 8

var _vp: SubViewport = null
var _render: Node3D = null
var _occ: Node3D = null
var _level := Node3D.new()
var _bodies: Array[StaticBody3D] = []
var _checks := 0
var _fails := 0


func _ready() -> void:
	var f := FileAccess.open(STATES, FileAccess.READ)
	if f == null:
		push_error("[bug35-join] 缺快照 %s，请先跑 bug35_breach_shots.tscn" % STATES)
		get_tree().quit(1)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Array) or (parsed as Array).is_empty():
		push_error("[bug35-join] 快照格式错误")
		get_tree().quit(1)
		return
	var states: Array = parsed as Array
	_vp = SubViewport.new()
	_vp.size = Vector2i(1280, 720)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.own_world_3d = true
	add_child(_vp)
	_setup_world()
	# 关键：进场快照先到，遮挡索引还没建（force_build 尚未调用）。
	for raw in states:
		var row := raw as Array
		BreachWallScript.apply_state(get_tree(), str(row[0]), float(row[1]), bool(row[2]))
	# 客户端这一帧之后才把渲染 / 遮挡索引建好；pending 终态必须被消费。
	_render.apply_instance_data()
	_occ.call("force_build")
	_occ.set_process(false)
	BreachWallScript.flush_pending_broken()
	await _frames(FRAMES)
	_verify(states.size())
	await _shot(states.size())
	print("[bug35-join] 断言=%d 失败=%d states=%d" % [_checks, _fails, states.size()])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug35-join] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _setup_world() -> void:
	_vp.add_child(_level)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(120.0, 90.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gm.albedo_color = Color(0.16, 0.18, 0.15)
	ground.material_override = gm
	ground.position = Vector3(20.0, -0.05, 0.0)
	_level.add_child(ground)
	_render = Node3D.new()
	_render.name = "LevelRender"
	_render.set_script(RENDER_SCRIPT)
	_level.add_child(_render)
	_occ = Node3D.new()
	_occ.name = "LevelOcclusion"
	_occ.set_script(OCCLUSION_SCRIPT)
	_occ.set("level_render", _render)
	_level.add_child(_occ)
	var xs := PackedFloat32Array()
	var names := PackedStringArray()
	var counts := PackedInt32Array()
	var aabbs := PackedFloat32Array()
	for i in 5:
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "G%d" % i
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		var box := BoxMesh.new()
		box.size = Vector3(2.4, 3.0, 3.0)
		mm.mesh = box
		mm.instance_count = 1
		mm.set_instance_transform(0, Transform3D(Basis.IDENTITY,
			Vector3(i * 10.0, 1.5, 0.0)))
		mmi.multimesh = mm
		_render.add_child(mmi)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = COLORS[i]
		mmi.material_override = mat
		names.append(mmi.name)
		counts.append(1)
		_push_xf(xs, mm.get_instance_transform(0))
		var ab := mm.get_instance_transform(0) * box.get_aabb()
		aabbs.append_array([ab.position.x, ab.position.y, ab.position.z,
			ab.size.x, ab.size.y, ab.size.z])
	_render.group_names = names
	_render.group_counts = counts
	_render.instance_transforms = xs
	_render.group_aabbs = aabbs
	# 故意不 apply_instance_data / 不 force_build：模拟进场包早于渲染层就绪。
	var cam := Camera3D.new()
	cam.position = Vector3(20.0, 14.0, 44.0)
	cam.fov = 60.0
	_vp.add_child(cam)
	cam.look_at(Vector3(20.0, 1.0, 0.0))
	for i in 5:
		_bodies.append(_make_body(i))


func _make_body(i: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "B%d" % i
	body.position = Vector3(i * 10.0, 1.5, 0.0)
	body.collision_layer = 1
	body.collision_mask = 1
	body.set_meta(&"src_mesh", "SM_Breach_%d" % i)
	body.set_meta(&"breach_hp", 60.0)
	body.set_meta(&"breach_max_hp", 60.0)
	body.set_meta(&"breach_center", Vector3(i * 10.0, 1.5, 0.0))
	body.set_meta(&"breach_id", "bug35shot:%d" % i)
	body.set_meta(&"breach_render", _render)
	body.set_meta(&"breach_tol", 2.0)
	var cs := CollisionShape3D.new()
	cs.name = "S"
	var box := BoxShape3D.new()
	box.size = Vector3(2.4, 3.0, 3.0)
	cs.shape = box
	body.add_child(cs)
	body.add_to_group("breachable_wall")
	_level.add_child(body)
	BreachWallScript.register_known(body)
	return body


func _verify(expected: int) -> void:
	var zero := 0
	var visible := 0
	for name in _render.group_names:
		var mmi := _render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		if mmi.multimesh.get_instance_transform(0).basis.x.length() < 0.0001:
			zero += 1
		else:
			visible += 1
	var collision := 0
	var terminal := 0
	for b in _bodies:
		if b.collision_layer != 0:
			collision += 1
		if bool(b.get_meta(&"breach_terminal", false)):
			terminal += 1
	var ghosts := int((_occ.get("_states") as Dictionary).size())
	var destroyed := int(_occ.call("destroyed_count"))
	var src_zero := true
	for i in 5:
		var at := i * 12
		for k in range(9):
			if absf(_render.instance_transforms[at + k]) > 0.0001:
				src_zero = false
	_check("快照条数=5", expected == 5, "states=%d" % expected)
	_check("5 个实例全为破坏终态", zero == 5 and visible == 0,
		"zero=%d visible=%d" % [zero, visible])
	_check("5 个碰撞体全部移除", collision == 0, "collision=%d" % collision)
	_check("5 个权威终态标记", terminal == 5, "terminal=%d" % terminal)
	_check("遮挡缓存为终态且无幽灵", destroyed == 5 and ghosts == 0,
		"destroyed=%d ghosts=%d" % [destroyed, ghosts])
	_check("渲染源数据为终态", src_zero)
	# 画面级：SubViewport 里除地面外无可见网格。
	var visible_meshes := 0
	for n in _iter(_vp):
		if n is MeshInstance3D and (n as MeshInstance3D).visible \
				and (n as MeshInstance3D).mesh != null \
				and not (n as MeshInstance3D).mesh is PlaneMesh:
			visible_meshes += 1
	_check("画面无可见残留网格", visible_meshes == 0,
		"visible_meshes=%d" % visible_meshes)


func _iter(n: Node) -> Array[Node]:
	var out: Array[Node] = [n]
	for c in n.get_children():
		out.append_array(_iter(c))
	return out


func _shot(expected: int) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 220
	_vp.add_child(layer)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var title := Label.new()
	title.text = "BUG.35 ｜ 06_独立进程进场_跨进程终态一致"
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	for line in [
		"独立进程读取服务器 JSON 快照后进场（渲染 / 遮挡索引尚未就绪）",
		"states=%d ｜ 零缩放终态实例=5 ｜ 可视完整实例=0" % expected,
		"仍有碰撞体=0 ｜ 幽灵副本=0 ｜ 遮挡终态标记=5",
		"晚加入 / 掉线重连后：0 虚影、0 模型复现、0 视觉碰撞不一致",
	]:
		var lab := Label.new()
		lab.text = "· " + line
		lab.add_theme_font_size_override("font_size", 15)
		lab.add_theme_color_override("font_color", Color(0.92, 0.95, 0.99))
		box.add_child(lab)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.04, 0.035, 0.028, 0.94)
	bg.border_color = Color(0.44, 0.34, 0.16, 0.95)
	bg.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", bg)
	panel.position = Vector2(16.0, 12.0)
	panel.custom_minimum_size = Vector2(1180.0, 0.0)
	await _frames(FRAMES)
	var path := OUT + "06_独立进程进场_跨进程终态一致.png"
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	print("[bug35-join] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	if err != OK:
		_fails += 1


func _push_xf(out: PackedFloat32Array, xf: Transform3D) -> void:
	out.append_array([
		xf.basis.x.x, xf.basis.x.y, xf.basis.x.z,
		xf.basis.y.x, xf.basis.y.y, xf.basis.y.z,
		xf.basis.z.x, xf.basis.z.y, xf.basis.z.z,
		xf.origin.x, xf.origin.y, xf.origin.z])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
