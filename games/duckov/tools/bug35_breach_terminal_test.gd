extends Node3D

## BUG.35 破坏终态回归：直射 / 爆炸 / 多类构件 / 遮挡淡入 / 重进快照 /
## 重复破坏 / 相机远近往返，统一检查"视觉零缩放 + 碰撞禁用 + 源数据终态"。

const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")
const RENDER_SCRIPT := preload("res://games/duckov/scripts/level_render.gd")
const OCCLUSION_SCRIPT := preload("res://games/duckov/scripts/level_occlusion.gd")
const FAMILIES := ["Pfb_MetalBoard_墙", "Prfb_WoodBoards_棚板",
	"SM_Container_Ground_罐体", "SM_Pipe_管道", "SM_Fence_栏杆"]

var _checks := 0
var _fails := 0
## headless 用 dummy RenderingServer：MultiMesh.set/get_instance_transform 是空操作，
## live 变换读回恒为 identity，不能拿它判定视觉终态。此时改判权威源数据 +
## 遮挡缓存 + 碰撞 + 快照（都不依赖 GPU）；windowed 才追加 live 视觉断言。
var _visual := true
var _render: Node3D = null
var _occ: Node3D = null
var _level := Node3D.new()


func _ready() -> void:
	_visual = DisplayServer.get_name() != "headless"
	_setup_world()
	for i in FAMILIES.size():
		await _case(i, i % 2 == 0)
	await _state_snapshot_case()
	await _late_occlusion_case()
	print("[bug35] 断言=%d 失败=%d mode=%s" % [
		_checks, _fails, "visual" if _visual else "logic-only"])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug35] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _setup_world() -> void:
	add_child(_level)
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
	var xs: PackedFloat32Array = PackedFloat32Array()
	var names := PackedStringArray()
	var counts := PackedInt32Array()
	var aabbs := PackedFloat32Array()
	for i in FAMILIES.size():
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "G%d" % i
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		var box := BoxMesh.new()
		box.size = Vector3(0.6, 3.0, 3.0)
		mm.mesh = box
		mm.instance_count = 1
		mm.set_instance_transform(0, Transform3D(Basis.IDENTITY,
			Vector3(i * 10.0, 1.5, 0.0)))
		mmi.multimesh = mm
		_render.add_child(mmi)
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
	_occ.set("level_render", _render)
	# 遮挡索引需要实例数据就绪；手动触一次，避免测试依赖 headless 的 _ready 开关。
	_occ.call("force_build")
	await get_tree().process_frame
	print("[bug35-diag] groups=%d children=%d occ_meshes=%d occ_built=%s" % [
		_render.group_names.size(), _render.get_child_count(),
		int((_occ.get("_meshes") as Array).size()), str(_occ.get("_built"))])
	_check("5 类构件索引就绪", int(_occ.get("_instance_total")) == FAMILIES.size()
		and bool(_occ.get("_built")),
		"instances=%d" % int(_occ.get("_instance_total")))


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
	body.set_meta(&"breach_id", "bug35:%d" % i)
	body.set_meta(&"breach_render", _render)
	body.set_meta(&"breach_occlusion", _occ)
	body.set_meta(&"breach_tol", 2.0)
	var cs := CollisionShape3D.new()
	cs.name = "S"
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 3.0, 3.0)
	cs.shape = box
	body.add_child(cs)
	body.add_to_group("breachable_wall")
	_level.add_child(body)
	BreachWallScript.register_known(body)
	return body


func _case(i: int, direct: bool) -> void:
	var body := _make_body(i)
	var mmi := _render.get_node("G%d" % i) as MultiMeshInstance3D
	var mm := mmi.multimesh
	var shape := body.get_node("S") as CollisionShape3D
	_occ.set_view(body.global_position + Vector3(-8.0, 10.0, 10.0),
		body.global_position + Vector3(0.0, 1.0, 0.0))
	_occ.call("_start_occlude", i * 1048576, 1)
	var before := mm.get_instance_transform(0)
	var res: Dictionary = {}
	if direct:
		res = BreachWallScript.damage_body(body, 80.0, body.global_position, "m4")
	else:
		var broken := BreachWallScript.damage_near(get_tree(),
			body.global_position, 4.0, 100.0, "dynamite")
		res = {"broken": broken == 1}
	var after := mm.get_instance_transform(0)
	print("[bug35-diag] %s after_origin=%s basis=%.3f zero_instances=%d" % [
		FAMILIES[i], str(after.origin), after.basis.x.length(),
		_zero_instance_count()])
	var src_at := i * 12
	var source_zero := true
	for k in range(9):
		if absf(_render.instance_transforms[src_at + k]) > 0.0001:
			source_zero = false
	var occ_orig: PackedFloat32Array = _occ.get("_orig")[i]
	var occ_zero := true
	for k in range(9):
		if absf(occ_orig[k]) > 0.0001:
			occ_zero = false
	_check("%s %s 破坏成功" % [FAMILIES[i], "直射" if direct else "爆炸"],
		bool(res.get("broken", false)), str(res))
	_check("%s 碰撞形状禁用" % FAMILIES[i], shape.disabled and body.collision_layer == 0,
		"disabled=%s layer=%d" % [str(shape.disabled), body.collision_layer])
	_check("%s 渲染源数据为终态" % FAMILIES[i], source_zero)
	_check("%s 遮挡缓存为终态" % FAMILIES[i], occ_zero
		and bool(_occ.is_destroyed(mm, 0)))
	_check("%s 幽灵副本已清" % FAMILIES[i], not bool(_occ.get("_states").has(i * 1048576)))
	if _visual:
		var xf_zero := after.basis.x.length() < 0.0001 \
			and after.basis.y.length() < 0.0001 and after.basis.z.length() < 0.0001
		_check("%s 可视实例零缩放" % FAMILIES[i], xf_zero,
			"before=%.2f after=%.2f" % [before.basis.x.length(), after.basis.x.length()])
	# 玩家走近再走远：旧代码就是这里用 _orig 把模型写回。
	_occ.set_view(body.global_position + Vector3(-2.0, 8.0, 4.0),
		body.global_position + Vector3(0.0, 1.0, 0.0))
	_occ.call("_recompute")
	_occ.call("_tick_fade", 1.0)
	_occ.call("restore_all")
	_occ.set_view(body.global_position + Vector3(-80.0, 40.0, 40.0),
		body.global_position + Vector3(0.0, 1.0, 0.0))
	_occ.call("_recompute")
	_occ.call("_tick_fade", 1.0)
	var far := mm.get_instance_transform(0)
	if _visual:
		_check("%s 远近往返不复现模型" % FAMILIES[i],
			far.basis.x.length() < 0.0001 and far.basis.y.length() < 0.0001,
			"far=%.2f" % far.basis.x.length())
		_check("%s 视觉与碰撞终态一致" % FAMILIES[i],
			far.basis.x.length() < 0.0001 and body.collision_layer == 0)
	else:
		var far_src_zero := true
		for k in range(9):
			if absf(_render.instance_transforms[src_at + k]) > 0.0001:
				far_src_zero = false
		var far_occ: PackedFloat32Array = _occ.get("_orig")[i]
		var far_occ_zero := true
		for k in range(9):
			if absf(far_occ[k]) > 0.0001:
				far_occ_zero = false
		_check("%s 远近往返后源数据与缓存仍为终态" % FAMILIES[i],
			far_src_zero and far_occ_zero and bool(_occ.is_destroyed(mm, 0)),
			"src=%s occ=%s" % [str(far_src_zero), str(far_occ_zero)])


func _state_snapshot_case() -> void:
	var states := BreachWallScript.collect_states(get_tree())
	var terminal := 0
	for raw in states:
		var row := raw as Array
		if bool(row[2]) and float(row[1]) <= 0.0:
			terminal += 1
	_check("权威快照只下发破坏终态", terminal == FAMILIES.size(),
		"states=%d terminal=%d" % [states.size(), terminal])
	var ok := BreachWallScript.apply_state(get_tree(), "bug35:0", 0.0, true)
	var body := _level.get_node("B0") as StaticBody3D
	var mmi := _render.get_node("G0") as MultiMeshInstance3D
	# 重复 apply / 重连快照：不得复位碰撞，也不得产生第二套模型。
	var layer := body.collision_layer
	var scale := mmi.multimesh.get_instance_transform(0).basis.x.length()
	var scale_ok := not _visual or scale < 0.0001
	_check("重复进场快照保持终态", ok and layer == 0 and scale_ok,
		"layer=%d scale=%.3f" % [layer, scale])


func _late_occlusion_case() -> void:
	# 进场快照早于遮挡索引：pending 会在下一帧补写终态，不能残留中间模型。
	var extra := Node3D.new()
	add_child(extra)
	var late_render := Node3D.new()
	late_render.set_script(RENDER_SCRIPT)
	late_render.name = "LevelRender"
	extra.add_child(late_render)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "G0"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 3.0, 3.0)
	mm.mesh = box
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D(Basis.IDENTITY, Vector3(90.0, 1.5, 0.0)))
	mmi.multimesh = mm
	late_render.add_child(mmi)
	var xs := PackedFloat32Array()
	_push_xf(xs, mm.get_instance_transform(0))
	late_render.group_names = PackedStringArray(["G0"])
	late_render.group_counts = PackedInt32Array([1])
	late_render.instance_transforms = xs
	late_render.apply_instance_data()
	var body := StaticBody3D.new()
	body.name = "LateBody"
	body.position = Vector3(90.0, 1.5, 0.0)
	body.collision_layer = 1
	body.set_meta(&"breach_hp", 0.0)
	body.set_meta(&"breach_max_hp", 60.0)
	body.set_meta(&"breach_id", "bug35:late")
	body.set_meta(&"breach_center", Vector3(90.0, 1.5, 0.0))
	body.set_meta(&"breach_render", late_render)
	body.set_meta(&"breach_tol", 2.0)
	var cs := CollisionShape3D.new()
	cs.name = "S"
	cs.shape = BoxShape3D.new()
	body.add_child(cs)
	extra.add_child(body)
	BreachWallScript.register_known(body)
	var ok := BreachWallScript.apply_state(get_tree(), "bug35:late", 0.0, true)
	BreachWallScript.flush_pending_broken()
	var scale := mm.get_instance_transform(0).basis.x.length()
	var scale_ok := not _visual or scale < 0.0001
	_check("晚加入渲染层也能落到破坏终态", ok and scale_ok
		and body.collision_layer == 0 and bool(body.get_meta(&"breach_terminal", false)),
		"scale=%.3f layer=%d" % [scale, body.collision_layer])


func _push_xf(out: PackedFloat32Array, xf: Transform3D) -> void:
	out.append_array([
		xf.basis.x.x, xf.basis.x.y, xf.basis.x.z,
		xf.basis.y.x, xf.basis.y.y, xf.basis.y.z,
		xf.basis.z.x, xf.basis.z.y, xf.basis.z.z,
		xf.origin.x, xf.origin.y, xf.origin.z])


func _zero_instance_count() -> int:
	var n := 0
	for name in _render.group_names:
		var mmi := _render.get_node_or_null(name) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		for k in mmi.multimesh.instance_count:
			if mmi.multimesh.get_instance_transform(k).basis.x.length() < 0.0001:
				n += 1
	return n
