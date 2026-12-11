extends Node3D
## Standalone static fleet showroom. Nothing here registers a drivable vehicle.

const Feel := preload("res://games/duckov/scripts/feel_tuning.gd")
const PlayerScript := preload("res://games/duckov/scripts/player.gd")
const FollowCamera := preload("res://games/duckov/scripts/top_down_camera.gd")
const InputFrame := preload("res://games/duckov/scripts/net/player_net_input.gd")
const NetRules := preload("res://games/duckov/scripts/net/net_defs.gd")
const LIBRARY := "res://games/duckov/art/vehicle/fleet_lightai/assemblies/"
const INDEX := "res://games/duckov/art/vehicle/fleet_lightai/showroom_index.json"
const REF_ART := "res://games/duckov/art/vehicle/fleet_lightai/references/"
const JetExterior := preload("res://games/duckov/scripts/vehicle/jet_r02_envelope.gd")
const IDS := ["moto", "sedan", "van", "pickup", "buggy", "apc", "multigunner", "tanker", "heli_transport", "jet"]
const NAMES := ["摩托", "轿车", "面包车", "皮卡", "黄色全地形车（ATV）", "装甲运兵车", "多功能战车", "油罐车", "运输直升机", "喷气式战斗机"]
const ANGLES := [Vector2(39, 22), Vector2(0, 0), Vector2(180, 0), Vector2(-90, 0), Vector2(90, 0), Vector2(0, 90)]
const VIEW_NAMES := ["三分之四", "正面", "背面", "左侧", "右侧", "俯视"]
const SEDAN := 1
const APC := 5

@onready var _player: PlayerScript = $Player
@onready var _follow: FollowCamera = $PlayCamera
@onready var _orbit: Camera3D = $OrbitCamera
@onready var _exhibits: Node3D = $Exhibits
var _stage: Array[StaticBody3D] = []
var _models: Array[Node3D] = []
var _index := {}
var _measured := {}
var _index_out := ""
var _last_stream_at := Vector3.INF
var _bounds: Array[AABB] = []
var _counts: Array[int] = []
var _wheels: Array[int] = []
var _meshes: Array[int] = []
var _issues: Array[String] = []
var _clip_count := 0
var _input_frame := InputFrame.new()
var _selection := -1
var _is_play := false
var _angle := ANGLES[0] as Vector2
var _zoom := 1.0
var _pan := Vector3.ZERO
var _scale_ref := false
var _unit_mesh := BoxMesh.new()
var _materials := {}
var _picker := OptionButton.new()
var _caption := Label.new()
var _hint := Label.new()
var _mode := Button.new()
var _trial_button := Button.new()
var _ruler := Button.new()
var _art_button := Button.new()
var _art_panel := PanelContainer.new()
var _art_texture := TextureRect.new()
var _art_title := Label.new()
var _art_id := -1
var _views: Array[Button] = []
var _capture_dir := ""
var _probe_world := Vector3.ZERO
var _probe_contact := false
var _shots: Array[Dictionary] = []


func _enter_tree() -> void:
	Feel.boot()
	process_physics_priority = -1010


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fleet-capture="):
			_capture_dir = arg.trim_prefix("--fleet-capture=").replace("\\", "/")
		elif arg.begins_with("--fleet-index="):
			_index_out = arg.trim_prefix("--fleet-index=").replace("\\", "/")
	if _index_out.is_empty() and FileAccess.file_exists(INDEX):
		var cached: Variant = JSON.parse_string(FileAccess.get_file_as_string(INDEX))
		if cached is Dictionary:
			_index = cached
	if not _capture_dir.is_empty():
		get_window().set_flag(Window.FLAG_NO_FOCUS, true)
	get_window().title = "Warducks · Light AI 载具展厅"
	get_viewport().msaa_3d = Viewport.MSAA_4X
	_player.add_to_group(NetRules.GROUP_LOCAL)
	_player.add_to_group(NetRules.GROUP_AVATAR)
	_player.net_id = 1
	_player.keep_equipment_on_death = true
	_player.set_net_input(_input_frame)
	_player.set_process_unhandled_input(false)
	_follow.target = _player
	_player.set_view_yaw(_follow.yaw_rad())
	for index in IDS.size():
		_build_stage(index)
	if not _index_out.is_empty():
		var out := FileAccess.open(_index_out, FileAccess.WRITE)
		if out == null:
			get_tree().quit(2)
			return
		out.store_string(JSON.stringify(_measured, "\t"))
		out.close()
		print("[fleet_index] measured=%d/%d modules=%d animations=%d" % [_loaded(),IDS.size(),_sum(_counts),_clip_count])
		get_tree().quit(0 if _loaded() == IDS.size() and _clip_count == 0 else 2)
		return
	_build_ui()
	var first := _initial_selection()
	var returning := str(get_tree().get_meta("fleet_trial_return",""))
	if IDS.has(returning):
		first = IDS.find(returning)
		get_tree().remove_meta("fleet_trial_return")
	if first >= 0:
		_select(first)
		var saved: Dictionary = get_tree().get_meta("fleet_trial_camera",{})
		if returning != "" and saved.get("id","") == returning:
			_angle = saved["angle"]
			_zoom = saved["zoom"]
			_pan = saved["pan"]
			_refit()
	else:
		_show_empty()
	get_viewport().size_changed.connect(_refit)
	print("[fleet_gallery] assemblies=%d/%d selected=%s modules=%d meshes=%d vehicle_animations=%d source=%s" % [_loaded(), IDS.size(), IDS[first] if first >= 0 else "none", _sum(_counts), _sum(_meshes), _clip_count, LIBRARY])
	if not _capture_dir.is_empty():
		_capture.call_deferred()


func _sum(values: Array[int]) -> int:
	var total := 0
	for v in values:
		total += v
	return total


func _loaded() -> int:
	var total := 0
	for count in _counts:
		if count > 0:
			total += 1
	return total


func _initial_selection() -> int:
	if _counts[APC] > 0:
		return APC
	if _counts[SEDAN] > 0:
		return SEDAN
	for i in _counts.size():
		if _counts[i] > 0:
			return i
	return -1


func _build_stage(index: int) -> void:
	var stage := StaticBody3D.new()
	stage.name = "Exhibit_" + str(IDS[index])
	stage.collision_layer = 1
	stage.collision_mask = 0
	_exhibits.add_child(stage)
	stage.position = Vector3(float(index % 5 - 2) * 32.0, 0.0, float(index / 5) * 31.0 - 15.5)
	_stage.append(stage)
	var path := LIBRARY + str(IDS[index]) + ".tscn"
	var overall := AABB()
	var fuselage := AABB()
	var count := 0
	var wheels := 0
	var mesh_count := 0
	var filed := ResourceLoader.exists(path, "PackedScene")
	var sig := _file_signature(path) if filed else ""
	var record: Dictionary = _index.get(str(IDS[index]), {})
	var old_clips := _clip_count
	if filed and not record.is_empty() and record.get("signature") == sig:
		overall = _decode_bounds(record["bounds"])
		fuselage = _decode_bounds(record["fuselage"])
		count = int(record["count"])
		wheels = int(record["wheels"])
		mesh_count = int(record["meshes"])
		_clip_count += int(record["clips"])
	elif filed:
		var scene := load(path) as PackedScene
		var instance := scene.instantiate() if scene != null else null
		var assembly := instance as Node3D
		if assembly == null and instance != null:
			instance.free()
		elif assembly != null:
			stage.add_child(assembly)
			# An imported asset can have its visible mesh on the scene root itself.
			var root_mesh := assembly as MeshInstance3D
			if _has_mesh(root_mesh):
				overall = assembly.transform * root_mesh.get_aabb()
				count = 1
				mesh_count = 1
			for entry in assembly.get_children():
				var module := entry as Node3D
				if module == null:
					continue
				var local := _measure(module)
				var module_box: AABB = local[0]
				if int(local[1]) == 0:
					continue
				mesh_count += int(local[1])
				var local_transform := stage.global_transform.affine_inverse() * module.global_transform
				var stage_box: AABB = local_transform * module_box
				overall = stage_box if count == 0 else overall.merge(stage_box)
				if String(module.name).begins_with("fuselage_") or (IDS[index] == "jet" and String(module.name).to_lower() == "fuselage"):
					fuselage = stage_box
				count += 1
				if "wheel" in String(module.name).to_lower() or "wheel" in module.scene_file_path.to_lower():
					wheels += 1
			for node in assembly.find_children("*", "AnimationPlayer", true, false):
				var animator := node as AnimationPlayer
				_clip_count += animator.get_animation_list().size()
				animator.stop()
				animator.active = false
			# A full-resolution PBR vehicle can own hundreds of MB in GPU textures.
			# Keep only the cars in view resident; the collider and placement stay here.
			assembly.free()
	if count > 0:
		_measured[str(IDS[index])] = {"signature":sig, "bounds":_encode_bounds(overall), "fuselage":_encode_bounds(fuselage), "count":count, "wheels":wheels, "meshes":mesh_count, "clips":_clip_count-old_clips}
	_models.append(null)
	_issues.append("" if count > 0 else ("总成无法显示" if filed else "未交付"))
	if count == 0:
		stage.hide()
		if filed:
			push_warning("[fleet_gallery] 总成中没有可显示的模型: " + path)
	else:
		# Closed, static exhibit: a single independent hull lets the visitor round off the corners.
		# Aircraft use the cabin envelope; raised wings and the rotor do not close the aisle below.
		var exterior := fuselage if fuselage.has_volume() else overall
		if IDS[index] == "jet":
			exterior = AABB(Vector3(-JetExterior.HULL_SIZE.x*.5,0,-JetExterior.HULL_SIZE.z*.5),JetExterior.HULL_SIZE)
			JetExterior.append_surfaces(stage)
		var w := exterior.size.x * .5
		var l := exterior.size.z * .5
		var shape := ConvexPolygonShape3D.new()
		var hull := PackedVector3Array()
		for y in [0.0, exterior.end.y]:
			for p in [Vector2(-.77,-1),Vector2(.77,-1),Vector2(1,-.81),Vector2(1,.81),Vector2(.77,1),Vector2(-.77,1),Vector2(-1,.81),Vector2(-1,-.81)]:
				hull.append(Vector3(exterior.get_center().x + p.x*w,y,exterior.get_center().z + p.y*l))
		shape.points = hull
		var collider := CollisionShape3D.new()
		collider.shape = shape
		stage.add_child(collider)
	_counts.append(count)
	_wheels.append(wheels)
	_meshes.append(mesh_count)
	_bounds.append(overall)
	if count > 0:
		_build_pad(stage, overall)


func _file_signature(path: String) -> String:
	var tokens := PackedStringArray([FileAccess.get_sha256(path)])
	for dep in ResourceLoader.get_dependencies(path):
		var s := String(dep)
		var file := s.get_slice("::",s.get_slice_count("::")-1)
		if file.begins_with("res://"):
			tokens.append(file + ":" + str(FileAccess.get_modified_time(file)))
	return "|".join(tokens)


func _encode_bounds(b: AABB) -> Array:
	return [b.position.x,b.position.y,b.position.z,b.size.x,b.size.y,b.size.z]


func _decode_bounds(v: Array) -> AABB:
	return AABB(Vector3(v[0],v[1],v[2]),Vector3(v[3],v[4],v[5]))


func _stream_models() -> void:
	_last_stream_at = _player.global_position
	var wanted: Array[bool] = []
	for i in _stage.size():
		var dist := _player.global_position.distance_to(_stage[i].global_position)
		var radius := 22.0 + .5 * maxf(_bounds[i].size.x, _bounds[i].size.z)
		wanted.append(_counts[i] > 0 and (dist < radius if _is_play else i == _selection))
		if not wanted[i] and is_instance_valid(_models[i]):
			_models[i].free()
			_models[i] = null
	for i in _stage.size():
		if wanted[i] and not is_instance_valid(_models[i]):
			var scene := load(LIBRARY + str(IDS[i]) + ".tscn") as PackedScene
			if scene:
				_models[i] = scene.instantiate() as Node3D
				_stage[i].add_child(_models[i])


func _has_mesh(visual: MeshInstance3D) -> bool:
	return visual != null and visual.is_visible_in_tree() and visual.mesh != null and visual.mesh.get_surface_count() > 0 and visual.get_aabb().has_surface()


func _measure(root: Node3D) -> Array:
	var out := AABB()
	var count := 0
	var inverse := root.global_transform.affine_inverse()
	var todo: Array[Node] = [root]
	while not todo.is_empty():
		var node: Node = todo.pop_back()
		var visual := node as MeshInstance3D
		if _has_mesh(visual):
			var b: AABB = (inverse * visual.global_transform) * visual.get_aabb()
			out = b if count == 0 else out.merge(b)
			count += 1
		todo.append_array(node.get_children())
	return [out, count]


func _mark(parent: Node3D, at: Vector3, dims: Vector3, color: String) -> void:
	if not _materials.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(color)
		mat.roughness = .96
		_materials[color] = mat
	var strip := MeshInstance3D.new()
	strip.mesh = _unit_mesh
	strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	strip.material_override = _materials[color]
	parent.add_child(strip)
	strip.position = at
	strip.scale = dims


func _build_pad(stage: Node3D, asset: AABB) -> void:
	var half_x := ceilf(asset.size.x * .5 + 1.2)
	var half_z := ceilf(asset.size.z * .5 + 1.2)
	_mark(stage, Vector3(0,-.013,0), Vector3(2 * half_x + .3,.018,2 * half_z + .3), "66726d")
	for x in range(-int(half_x), int(half_x) + 1):
		_mark(stage, Vector3(x,-.003,0), Vector3(.013,.002,half_z*2), "78827b")
	for z in range(-int(half_z), int(half_z) + 1):
		_mark(stage, Vector3(0,-.003,z), Vector3(half_x*2,.002,.013), "78827b")
	for s in [-1.0, 1.0]:
		for t in [-1.0, 1.0]:
			_mark(stage, Vector3(s*(half_x-.31),.001,t*half_z),Vector3(.63,.005,.036),"c6ac78")
			_mark(stage, Vector3(s*half_x,.001,t*(half_z-.31)),Vector3(.036,.005,.63),"c6ac78")
	# Keep the real character available for walking, and optional as a scale in orbit mode.


func _skin(back: Color, line: Color, spacing: float) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = back
	s.border_color = line
	s.set_border_width_all(1)
	s.set_corner_radius_all(6)
	s.content_margin_left = spacing
	s.content_margin_right = spacing
	s.content_margin_top = spacing * .57
	s.content_margin_bottom = spacing * .57
	return s


func _label(label: Label, value: String, px: int, color: Color) -> void:
	label.text = value
	label.add_theme_font_size_override("font_size", px)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 15)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_stylebox_override("normal", _skin(Color("293b3b"),Color("415654"),10))
	button.add_theme_stylebox_override("hover", _skin(Color("415652"),Color("86968a"),10))
	button.add_theme_stylebox_override("pressed", _skin(Color("665640"),Color("cfa973"),10))
	button.add_theme_color_override("font_color", Color("dedfd1"))
	button.add_theme_color_override("font_pressed_color", Color("ffdfad"))


func _build_ui() -> void:
	var margin := MarginContainer.new()
	$Interface.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(column)
	var top := PanelContainer.new()
	top.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	top.add_theme_stylebox_override("panel",_skin(Color("172929eb"),Color("62736c"),14))
	column.add_child(top)
	var top_column := VBoxContainer.new()
	top_column.add_theme_constant_override("separation",3)
	top.add_child(top_column)
	var title := Label.new()
	_label(title, "Light AI 载具展厅　·　可查看 %d / %d" % [_loaded(), IDS.size()], 14, Color("d4b585"))
	top_column.add_child(title)
	for i in IDS.size():
		_picker.add_item("%02d　%s%s" % [i+1, NAMES[i], "　· " + _issues[i] if _counts[i] == 0 else ""])
		_picker.set_item_disabled(i, _counts[i] == 0)
	_picker.custom_minimum_size.x = 182
	_button(_picker)
	_picker.item_selected.connect(_select)
	top_column.add_child(_picker)
	_label(_caption, "", 13, Color("d4d9cc"))
	top_column.add_child(_caption)
	_trial_button.text = "进入试驾场"
	_trial_button.hide()
	_button(_trial_button)
	_trial_button.pressed.connect(_enter_trial)
	top_column.add_child(_trial_button)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(gap)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _skin(Color("172929eb"), Color("62736c"), 10))
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_child(buttons)
	for i in VIEW_NAMES.size():
		var button := Button.new()
		button.text = str(VIEW_NAMES[i])
		button.toggle_mode = true
		_button(button)
		button.pressed.connect(_preset.bind(i))
		_views.append(button)
		buttons.add_child(button)
	_ruler.text = "人物比例"
	_ruler.toggle_mode = true
	_button(_ruler)
	_ruler.toggled.connect(_toggle_scale)
	buttons.add_child(_ruler)
	_art_button.text = "原画对照"
	_art_button.toggle_mode = true
	_button(_art_button)
	_art_button.toggled.connect(_toggle_art)
	buttons.add_child(_art_button)
	_mode.toggle_mode = true
	_button(_mode)
	_mode.pressed.connect(_switch_mode)
	buttons.add_child(_mode)
	_label(_hint,"",13,Color("c4cfc4"))
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(_hint)
	$Interface.add_child(_art_panel)
	_art_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_art_panel.anchor_left = .65
	_art_panel.anchor_top = .15
	_art_panel.anchor_right = .985
	_art_panel.anchor_bottom = .79
	_art_panel.add_theme_stylebox_override("panel", _skin(Color("edf0e9f5"),Color("657a70"),9))
	_art_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var art_column := VBoxContainer.new()
	art_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art_panel.add_child(art_column)
	_label(_art_title,"",14,Color("30443e"))
	art_column.add_child(_art_title)
	_art_texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art_texture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_art_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_column.add_child(_art_texture)
	_art_panel.hide()


func _toggle_art(_enabled: bool) -> void:
	_refresh_art()
	_refit()


func _refresh_art() -> void:
	_art_button.disabled = _selection < 0 or _is_play
	_art_panel.visible = _art_button.button_pressed and not _art_button.disabled
	if not _art_panel.visible or _art_id == _selection:
		return
	_art_id = _selection
	var file := REF_ART + str(IDS[_selection]) + ".webp"
	if IDS[_selection] == "jet":
		file = REF_ART + "jet_r02.res"
	var tex: Texture2D
	if ResourceLoader.exists(file, "Texture2D"):
		tex = load(file) as Texture2D
	elif FileAccess.file_exists(file):
		var img := Image.load_from_file(file)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	_art_texture.texture = tex
	_art_title.text = str(NAMES[_selection]) + ("  ·  整车原画" if tex else "  ·  原画未载入")


func _select(index: int) -> void:
	if index < 0 or index >= _counts.size() or _counts[index] == 0:
		return
	_selection = index
	_trial_button.visible = _capture_dir.is_empty()
	_picker.select(index)
	_pan = Vector3.ZERO
	_zoom = 1.0
	_angle = ANGLES[0]
	_place_player()
	_update_mode()


func _enter_trial() -> void:
	if _selection < 0: return
	var selected_id := str(IDS[_selection])
	get_tree().set_meta("fleet_trial_id",selected_id)
	get_tree().set_meta("fleet_trial_camera",{"id":selected_id,"angle":_angle,"zoom":_zoom,"pan":_pan})
	get_tree().change_scene_to_file("res://games/duckov/scenes/VehicleDrivePreview.tscn")


func _show_empty() -> void:
	_player.hide()
	_player.set_manual_lock(true)
	_follow.set_process(false)
	_orbit.make_current()
	$Floor.hide()
	_picker.select(-1)
	_picker.text = "查看车型交付状态"
	_caption.text = "尚无可查看的车辆"
	_hint.text = "可在车型菜单查看交付状态。"
	_mode.text = "F7  角色步行"
	_mode.disabled = true
	_art_button.disabled = true
	_ruler.disabled = true
	for button in _views:
		button.disabled = true


func _place_player() -> void:
	var b := _bounds[_selection]
	var at := _stage[_selection].position + Vector3(b.position.x - .8, .035, b.get_center().z + b.size.z*.18)
	_player.position = at
	_player.velocity = Vector3.ZERO
	_player.reset_physics_interpolation()
	_player.set_spawn(at)
	_player.set_aim_point(at + Vector3(.5, .95, -3.0))
	_follow.set_aim_point(_player.get_aim_point())


func _toggle_scale(enabled: bool) -> void:
	_scale_ref = enabled
	_player.visible = _is_play or _scale_ref


func _switch_mode() -> void:
	if _selection < 0:
		return
	_is_play = not _is_play
	if not _is_play:
		_place_player()
	_update_mode()


func _update_mode() -> void:
	_stream_models()
	_refresh_art()
	for i in _stage.size():
		_stage[i].visible = _counts[i] > 0 and (_is_play or i == _selection)
	_player.visible = _is_play or _scale_ref
	_input_frame.apply(Vector2.ZERO, _player.get_aim_point(), 0)
	_player.set_manual_lock(not _is_play)
	_follow.set_process(_is_play)
	if _is_play:
		_follow.make_current()
	else:
		_orbit.make_current()
		_refit()
	_mode.text = "F7  模型查看" if _is_play else "F7  角色步行"
	_mode.set_pressed_no_signal(_is_play)
	_ruler.disabled = _is_play
	_ruler.set_pressed_no_signal(_scale_ref)
	_hint.text = "WASD 走动  ·  选择车型可传送  ·  F7 返回模型" if _is_play else "拖动环绕  ·  右键拖动平移  ·  滚轮缩放  ·  地面每格 1 米"
	var b := _bounds[_selection].size
	_caption.text = "宽 %.2f  ×  高 %.2f  ×  长 %.2f m" % [b.x, b.y, b.z]
	_update_buttons()


func _update_buttons() -> void:
	for i in _views.size():
		_views[i].set_pressed_no_signal(not _is_play and _angle.is_equal_approx(ANGLES[i]))


func _preset(index: int) -> void:
	if _is_play:
		_is_play = false
		_place_player()
	_angle = ANGLES[index]
	_zoom = 1.0
	_pan = Vector3.ZERO
	_update_mode()


func _refit() -> void:
	if _is_play or _selection < 0:
		return
	var size_px := get_viewport().get_visible_rect().size
	var aspect := size_px.x / maxf(size_px.y,1)
	var yaw := deg_to_rad(_angle.x)
	var pitch := deg_to_rad(_angle.y)
	var v := Vector3(sin(yaw)*cos(pitch), sin(pitch), cos(yaw)*cos(pitch))
	var b := _bounds[_selection]
	var focus := _stage[_selection].global_position + b.get_center() + _pan
	var up := Vector3.FORWARD if _angle.y > 89.9 else Vector3.UP
	_orbit.look_at_from_position(focus + v * maxf(25.0, b.size.length()*3.0), focus, up)
	var basis := _orbit.global_transform.basis
	var dx := b.size.dot(basis.x.abs())
	var dy := b.size.dot(basis.y.abs())
	_orbit.keep_aspect = Camera3D.KEEP_HEIGHT
	var usable := .52 if _art_panel.visible else .77
	_orbit.size = maxf(.75, maxf(dx / maxf(aspect*usable,.3), dy / .68) * _zoom)
	_orbit.h_offset = _orbit.size*aspect*.15 if _art_panel.visible else 0.0


func _unhandled_input(event: InputEvent) -> void:
	if _selection < 0 or not _capture_dir.is_empty():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F7:
		_switch_mode()
		get_viewport().set_input_as_handled()
		return
	if _is_play:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = clampf(_zoom * (.87 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0/.87), .23, 3.0)
			_refit()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_angle.x = wrapf(_angle.x - event.relative.x*.33, -180, 180)
			_angle.y = clampf(_angle.y + event.relative.y*.27, -3.0, 89.0)
			_refit()
			_update_buttons()
		elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			var ratio := _orbit.size / maxf(get_viewport().get_visible_rect().size.y,1)
			var basis := _orbit.global_transform.basis
			_pan += (-basis.x*event.relative.x + basis.y*event.relative.y) * ratio
			_refit()


func _physics_process(_delta: float) -> void:
	if not _is_play:
		return
	if _player.global_position.distance_squared_to(_last_stream_at) > 9.0:
		_stream_models()
	if not _capture_dir.is_empty():
		for hit in _player.get_slide_collision_count():
			if _player.get_slide_collision(hit).get_collider() == _stage[_selection]:
				_probe_contact = true
		var in_view := _probe_world.rotated(Vector3.UP,-_follow.yaw_rad())
		_input_frame.apply(Vector2(in_view.x, in_view.z), _player.get_aim_point(), 0)
	else:
		# Movement uses the same input mapping and character body as the raid; this room has no combat.
		_input_frame.apply(NetRules.poll_move(), _player.get_aim_point(), 0)
		var mouse := get_viewport().get_mouse_position()
		var ray := _follow.project_ray_normal(mouse)
		if absf(ray.y) > .0001:
			var origin := _follow.project_ray_origin(mouse)
			var aim := origin + ray * ((_player.global_position.y + .95 - origin.y) / ray.y)
			_player.set_aim_point(aim)
			_follow.set_aim_point(aim)


func _snapshot(name_tag: String, camera: String) -> bool:
	# frame_post_draw guarantees that the image uses the new camera, even after a teleport.
	for frame in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		push_error("[fleet_gallery] 无法读取已渲染帧: " + name_tag)
		return false
	var check := image.duplicate() as Image
	check.resize(24,18,Image.INTERPOLATE_BILINEAR)
	var min_luma := 1.0
	var max_luma := 0.0
	for y in check.get_height():
		for x in check.get_width():
			var value := check.get_pixel(x,y).get_luminance()
			min_luma = minf(min_luma,value)
			max_luma = maxf(max_luma,value)
	if max_luma - min_luma < .065:
		push_error("[fleet_gallery] 渲染取证帧缺少有效画面对比: " + name_tag)
		return false
	var filename := name_tag + ".png"
	var path := _capture_dir.path_join(filename)
	if image.save_png(path) != OK:
		push_error("[fleet_gallery] 无法保存: " + path)
		return false
	_shots.append({"file":filename, "sha256": FileAccess.get_sha256(path), "vehicle":IDS[_selection], "camera":camera,
		"width":image.get_width(),"height":image.get_height(),"character":_player.visible})
	return true


func _capture() -> void:
	var delivered := _loaded()
	if delivered == 0:
		print("[fleet_capture] EMPTY assemblies=0/%d · 没有可取证的车辆" % IDS.size())
		get_tree().quit(2)
		return
	if not _capture_dir.is_absolute_path() or DisplayServer.get_name().to_lower() == "headless":
		push_error("[fleet_gallery] 取证需要有渲染设备并指定绝对输出路径。")
		get_tree().quit(2)
		return
	if DirAccess.make_dir_recursive_absolute(_capture_dir) != OK:
		push_error("[fleet_gallery] 输出目录不可写: " + _capture_dir)
		get_tree().quit(2)
		return
	var counts := {"three_quarter": 0, "orthographic": 0, "reference": 0, "walk": 0}
	var labels := ["front", "back", "left", "right", "top"]
	for i in IDS.size():
		if _counts[i] == 0:
			continue
		_select(i)
		if await _snapshot("%02d_%s" % [i+1,IDS[i]],"three_quarter"):
			counts["three_quarter"] += 1
		for j in labels.size():
			_preset(j+1)
			if await _snapshot(str(IDS[i])+"_"+str(labels[j]), str(labels[j])):
				counts["orthographic"] += 1
	var has_apc := _counts[APC] > 0
	var detail := APC if has_apc else _initial_selection()
	_select(detail)
	_preset(0)
	_art_button.set_pressed_no_signal(true)
	_toggle_art(true)
	if _art_texture.texture != null and await _snapshot(str(IDS[detail]) + "_reference", "art_comparison"):
		counts["reference"] = 1
	_art_button.set_pressed_no_signal(false)
	_toggle_art(false)
	_switch_mode()
	var moved := 0.0
	if has_apc:
		moved = await _capture_apc_walk(counts)
	elif await _snapshot(str(IDS[detail]) + "_walk_view", "play_view"):
		counts["walk"] += 1
	var expected_walk := 2 if has_apc else 1
	var complete := delivered == IDS.size()
	var ok: bool = counts["three_quarter"] == delivered and counts["orthographic"] == delivered * labels.size() and counts["reference"] == 1 and counts["walk"] == expected_walk and _clip_count == 0
	if has_apc:
		ok = ok and _wheels[APC] == 6 and moved >= 1.30 and _probe_contact
	var exhibits := []
	for i in IDS.size():
		var b := _bounds[i].size
		exhibits.append({"id": IDS[i], "available": _counts[i] > 0, "issue": _issues[i], "modules": _counts[i], "meshes": _meshes[i], "wheel_modules": _wheels[i], "size_m": [b.x,b.y,b.z] if _counts[i] > 0 else []})
	var manifest := {"passed": complete and ok, "capture_passed": ok, "scope": "full" if complete else "partial", "available": delivered, "catalog_size": IDS.size(),
		"source": LIBRARY, "detail_vehicle": IDS[detail], "counts": counts, "screenshots": _shots, "exhibits": exhibits, "vehicle_animation_clips": _clip_count,
		"character_scene": _player.scene_file_path, "follow_camera": _follow.get_script().resource_path, "apc_walk_tested": has_apc, "walk_m": moved if has_apc else null, "hit_apc": _probe_contact if has_apc else null}
	var report := FileAccess.open(_capture_dir.path_join("capture_manifest.json"), FileAccess.WRITE)
	if report == null:
		ok = false
	else:
		report.store_string(JSON.stringify(manifest, "  "))
		report.close()
	var outcome := ("PASS" if complete else "PARTIAL") if ok else "FAIL"
	print("[fleet_capture] %s assemblies=%d/%d detail=%s orthographic=%d/%d walk_photos=%d/%d images=%d vehicle_animations=%d" % [outcome, delivered, IDS.size(), IDS[detail], counts["orthographic"], delivered * labels.size(), counts["walk"], expected_walk, _shots.size(), _clip_count])
	get_tree().quit(0 if ok else 2)


func _capture_apc_walk(counts: Dictionary) -> float:
	for frame in 35:
		await get_tree().physics_frame
	var start := _player.global_position
	_probe_world = Vector3.FORWARD
	for frame in 150:
		await get_tree().physics_frame
		if start.z - _player.global_position.z > 1.35:
			break
	_probe_world = Vector3.ZERO
	for frame in 12:
		await get_tree().physics_frame
	var moved := start.z - _player.global_position.z
	if await _snapshot("apc_walk_side", "play_walk"):
		counts["walk"] += 1
	_probe_contact = false
	_probe_world = Vector3.RIGHT
	for frame in 150:
		await get_tree().physics_frame
		if _probe_contact:
			break
	_probe_world = Vector3.ZERO
	for frame in 18:
		await get_tree().physics_frame
	if await _snapshot("apc_walk_contact", "play_collision"):
		counts["walk"] += 1
	return moved
