extends Node3D
## BUG.35 截图验证：真实 LevelRender / LevelOcclusion / BreachWall 驱动的受控世界，
## windowed（d3d12）下用 SubViewport 出图，覆盖 5 类可破坏件、直射/爆炸、
## 破坏前后、近远距离往返、新客户端进场快照。每张图带碰撞 / 实例 / 幽灵读数。
## 用法：godot --rendering-driver d3d12 --resolution 1280x720 --path <root> \
##   res://games/duckov/tools/bug35_breach_shots.tscn

const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")
const RENDER_SCRIPT := preload("res://games/duckov/scripts/level_render.gd")
const OCCLUSION_SCRIPT := preload("res://games/duckov/scripts/level_occlusion.gd")
const OUT := "res://docs/04_开发报告/BUG_20261112_BUG35_截图/"
const FAMILIES := ["Pfb_MetalBoard_墙", "Prfb_WoodBoards_棚板",
	"SM_Container_Ground_罐体", "SM_Pipe_管道", "SM_Fence_栏杆"]
const COLORS := [Color(0.72, 0.30, 0.24), Color(0.76, 0.58, 0.28),
	Color(0.26, 0.52, 0.72), Color(0.42, 0.66, 0.40), Color(0.62, 0.42, 0.70)]
const FRAMES := 8

var _vp: SubViewport = null
var _cam: Camera3D = null
var _banner: CanvasLayer = null
var _render: Node3D = null
var _occ: Node3D = null
var _level := Node3D.new()
var _bodies: Array[StaticBody3D] = []
var _checks := 0
var _fails := 0


func _ready() -> void:
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	if err != OK:
		push_error("[bug35-shots] 创建目录失败 err=%d" % err)
		get_tree().quit(1)
		return
	_vp = SubViewport.new()
	_vp.size = Vector2i(1280, 720)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# 独立 3D world：CombatFX 的弹着特效挂在 current_scene（主 world），
	# 共享 world 时会混进 SubViewport 取证画面。隔离后只拍受控的破坏世界。
	_vp.own_world_3d = true
	add_child(_vp)
	_setup_world()
	await _frames(FRAMES)
	# force_build 的 deferred 重试可能又打开 _process 并自动淡出 0 号墙；
	# 拍"破坏前"对照前统一复原，保证画面是 5 个完整可碰撞构件。
	_occ.call("restore_all")
	_occ.set_process(false)
	await _shot("01_破坏前_5类构件完好", _readings("破坏前：5 类构件可碰撞、可渲染"),
		Vector3(20.0, 14.0, 44.0))
	_dump_visible("破坏前")
	# 破坏前先让 0 号墙进入遮挡淡出（靠近会看到的"虚影"），再破坏它，
	# 复现企微单里的触发顺序：先虚影、再破坏。
	_occ.set_view(Vector3(-8.0, 10.0, 10.0), Vector3(0.0, 1.0, 0.0))
	_occ.call("_start_occlude", 0, 1)
	await _frames(3)
	_do_break()
	# 弹着特效（CombatFX）挂在 current_scene，SubViewport 与主窗口共享 3D world，
	# 星芒 / 火花 quad 会被一起渲染进来。它们是有寿命的合法反馈、不是虚影，
	# 取证画面只关心破坏终态，这里统一隐藏，避免把小色块误读成模型残留。
	for n in get_tree().get_nodes_in_group(&"vfx"):
		var ni := n as Node3D
		if ni != null:
			ni.visible = false
	BreachWallScript.flush_pending_broken()
	await _frames(FRAMES)
	_dump_visible("破坏后")
	await _shot("02_破坏后_近距离", _readings("破坏后近距离：0 虚影 / 0 复现 / 碰撞已移除"),
		Vector3(20.0, 8.0, 20.0))
	# 玩家走远：旧缺陷在这里用遮挡缓存写回完整模型（看得见摸不着）。
	_occ.set_view(Vector3(20.0, 60.0, 90.0), Vector3(20.0, 1.0, 0.0))
	_occ.call("_recompute")
	_occ.call("_tick_fade", 1.0)
	_occ.call("restore_all")
	await _frames(FRAMES)
	await _shot("03_破坏后_远距离", _readings("破坏后远距离：模型不重现、不出现虚影"),
		Vector3(20.0, 44.0, 92.0))
	# 再走近、再走远、再走近：同一物件不因相机距离反复显隐。
	for _k in 2:
		_occ.set_view(Vector3(20.0, 8.0, 20.0), Vector3(20.0, 1.0, 0.0))
		_occ.call("_recompute")
		_occ.call("_tick_fade", 1.0)
		await _frames(4)
		_occ.set_view(Vector3(20.0, 44.0, 92.0), Vector3(20.0, 1.0, 0.0))
		_occ.call("_recompute")
		_occ.call("_tick_fade", 1.0)
		_occ.call("restore_all")
		await _frames(4)
	_verify_terminal("远近往返")
	await _shot("04_往返3次_再次靠近", _readings("往返 3 次后：0 虚影 / 0 复现 / 0 视觉碰撞不一致"),
		Vector3(20.0, 8.0, 20.0))
	# 新客户端进场：用同一进程的下发快照包再 apply 一次（等价于晚加入 / 重连）。
	var states := BreachWallScript.collect_states(get_tree())
	# 把服务器快照落成 JSON，供独立进程 bug35_breach_join_test.tscn 读取，
	# 验证"全新客户端 / 掉线重连后进场"的跨进程状态一致性。
	var snap := FileAccess.open(OUT + "breach_states.json", FileAccess.WRITE)
	if snap != null:
		snap.store_string(JSON.stringify(states))
		snap.close()
	for raw in states:
		var row := raw as Array
		BreachWallScript.apply_state(get_tree(), str(row[0]), float(row[1]), bool(row[2]))
	BreachWallScript.flush_pending_broken()
	await _frames(FRAMES)
	_verify_terminal("新客户端进场")
	await _shot("05_新客户端进场_终态一致",
		_readings("新客户端进场 / 重连：快照只下发终态，视觉与碰撞一致 states=%d" % states.size()),
		Vector3(20.0, 14.0, 44.0))
	print("[bug35-shots] 截图=5 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug35-shots] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _setup_world() -> void:
	_vp.add_child(_level)
	# 地面参照：让近 / 远两张图的透视差异可见。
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
	_occ.set("_built", false)
	_level.add_child(_occ)
	var xs := PackedFloat32Array()
	var names := PackedStringArray()
	var counts := PackedInt32Array()
	var aabbs := PackedFloat32Array()
	for i in FAMILIES.size():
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
		var xf := mm.get_instance_transform(0)
		_push_xf(xs, xf)
		var ab := xf * box.get_aabb()
		aabbs.append_array([ab.position.x, ab.position.y, ab.position.z,
			ab.size.x, ab.size.y, ab.size.z])
	_render.group_names = names
	_render.group_counts = counts
	_render.instance_transforms = xs
	_render.group_aabbs = aabbs
	_render.apply_instance_data()
	_occ.call("force_build")
	# force_build 末尾会 set_process(true)；自动 _process 会拿原点视线段误判
	# 0 号墙被遮挡并在"破坏前"图里淡出它。夹具改为在指定时机手动驱动遮挡。
	_occ.set_process(false)
	# 相机
	_cam = Camera3D.new()
	_cam.position = Vector3(20.0, 14.0, 44.0)
	_cam.fov = 60.0
	_vp.add_child(_cam)
	# 只有入树后才能用 look_at；未入树调用会刷 ERROR（用户要求日志正常）。
	_cam.look_at(Vector3(20.0, 1.0, 0.0))
	# 5 个可破坏碰撞体
	for i in FAMILIES.size():
		_bodies.append(_make_body(i))


func _make_body(i: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "B%d" % i
	body.position = Vector3(i * 10.0, 1.5, 0.0)
	body.collision_layer = 1
	body.collision_mask = 1
	body.set_meta(&"src_mesh", FAMILIES[i])
	body.set_meta(&"breach_hp", 60.0)
	body.set_meta(&"breach_max_hp", 60.0)
	body.set_meta(&"breach_center", Vector3(i * 10.0, 1.5, 0.0))
	body.set_meta(&"breach_id", "bug35shot:%d" % i)
	body.set_meta(&"breach_render", _render)
	body.set_meta(&"breach_occlusion", _occ)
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


func _do_break() -> void:
	# 直射弹打 0/2/4，爆炸掀 1/3，覆盖两种破坏方式。
	for i in [0, 2, 4]:
		BreachWallScript.damage_body(_bodies[i], 80.0,
			_bodies[i].global_position, "m4")
	for i in [1, 3]:
		BreachWallScript.damage_near(get_tree(),
			_bodies[i].global_position, 3.0, 100.0, "dynamite")


func _readings(title: String) -> Array[String]:
	var visible := 0
	var zero := 0
	for name in _render.group_names:
		var mmi := _render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		for k in mmi.multimesh.instance_count:
			if mmi.multimesh.get_instance_transform(k).basis.x.length() < 0.0001:
				zero += 1
			else:
				visible += 1
	var collision := 0
	for b in _bodies:
		if b.collision_layer != 0:
			collision += 1
	var ghosts := int((_occ.get("_states") as Dictionary).size())
	var destroyed := int(_occ.call("destroyed_count"))
	return [
		title,
		"可破坏件=%d ｜ 可视完整实例=%d ｜ 零缩放终态实例=%d" % [
			FAMILIES.size(), visible, zero],
		"仍有碰撞体=%d ｜ 幽灵副本=%d ｜ 遮挡终态标记=%d" % [collision, ghosts, destroyed],
		"构件：金属墙 / 木板棚 / 地面罐体 / 管道 / 栏杆   破坏：直射 m4 ×3 + 爆炸 dynamite ×2",
	]


func _verify_terminal(stage: String) -> void:
	var visible := 0
	for name in _render.group_names:
		var mmi := _render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		for k in mmi.multimesh.instance_count:
			if mmi.multimesh.get_instance_transform(k).basis.x.length() >= 0.0001:
				visible += 1
	# 画面级证据：SubViewport 里除地面外不应有任何可见网格（完整模型 / 幽灵副本）。
	var visible_meshes := 0
	for n in _iter(_vp):
		if n is MeshInstance3D and (n as MeshInstance3D).visible \
				and (n as MeshInstance3D).mesh != null \
				and not (n as MeshInstance3D).mesh is PlaneMesh:
			visible_meshes += 1
	var collision := 0
	for b in _bodies:
		if b.collision_layer != 0:
			collision += 1
	var ghosts := int((_occ.get("_states") as Dictionary).size())
	_check("%s 0 次模型复现" % stage, visible == 0, "visible=%d" % visible)
	_check("%s 0 次虚影" % stage, ghosts == 0, "ghosts=%d" % ghosts)
	_check("%s 0 次视觉碰撞不一致" % stage, collision == 0,
		"collision=%d" % collision)
	_check("%s 画面无可见残留网格" % stage, visible_meshes == 0,
		"visible_meshes=%d" % visible_meshes)


## 诊断：列出当前会画进 SubViewport 的网格节点，用于确认截图里的色块属于
## 完整模型 / 幽灵副本 / 破坏特效中的哪一种，避免把可疑画面当作证据。
func _dump_visible(stage: String) -> void:
	var vfx := get_tree().get_nodes_in_group(&"vfx").size()
	var meshes := 0
	for n in _iter(_vp):
		if n is MeshInstance3D and (n as MeshInstance3D).visible \
				and (n as MeshInstance3D).mesh != null:
			meshes += 1
			print("[bug35-dump] %s mesh=%s pos=%s" % [stage, str(n.name),
				str((n as MeshInstance3D).global_position)])
	var ghost_visible := 0
	var slots: Array = _occ.get("_slots") as Array
	var slot_desc: Array[String] = []
	for s in slots:
		var d := s as Dictionary
		var mi := d.get("mi", null) as MeshInstance3D
		slot_desc.append("busy=%s vis=%s" % [str(d.get("busy", false)),
			str(mi.visible) if mi != null else "no-mi"])
		if mi != null and mi.visible:
			ghost_visible += 1
	print("[bug35-dump] %s visible_mesh_instances=%d ghost_visible=%d vfx_nodes=%d states=%d" % [
		stage, meshes, ghost_visible, vfx, int((_occ.get("_states") as Dictionary).size())])
	print("[bug35-dump] %s states_keys=%s destroyed_keys=%s slots=%s built=%s meshes=%d" % [
		stage, str((_occ.get("_states") as Dictionary).keys()),
		str((_occ.get("_destroyed") as Dictionary).keys()), str(slot_desc),
		str(_occ.get("_built")), int((_occ.get("_meshes") as Array).size())])


func _iter(n: Node) -> Array[Node]:
	var out: Array[Node] = [n]
	for c in n.get_children():
		out.append_array(_iter(c))
	return out


func _shot(key: String, lines: Array[String], cam_pos: Vector3) -> void:
	_cam.position = cam_pos
	_cam.look_at(Vector3(20.0, 1.0, 0.0))
	_make_banner(key, lines)
	await _frames(FRAMES)
	var path := OUT + key + ".png"
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	print("[bug35-shots] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	if err != OK:
		_fails += 1


func _make_banner(key: String, lines: Array[String]) -> void:
	if _banner != null:
		_banner.queue_free()
	_banner = CanvasLayer.new()
	_banner.layer = 220
	_vp.add_child(_banner)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var title := Label.new()
	title.text = "BUG.35 ｜ " + key
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	for line in lines:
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


func _push_xf(out: PackedFloat32Array, xf: Transform3D) -> void:
	out.append_array([
		xf.basis.x.x, xf.basis.x.y, xf.basis.x.z,
		xf.basis.y.x, xf.basis.y.y, xf.basis.y.z,
		xf.basis.z.x, xf.basis.z.y, xf.basis.z.z,
		xf.origin.x, xf.origin.y, xf.origin.z])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
