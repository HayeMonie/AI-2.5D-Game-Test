extends CanvasLayer
## Forkland offline: a persistent lead avatar alternates keyboard / move-order input.
## The wing member is local to the raid and never enters the network avatar registry.
const OrderInput := preload("res://games/duckov/scripts/ai/field_order_input.gd")
const PlayerScene := preload("res://games/duckov/scenes/player.tscn")
const Net := preload("res://games/duckov/scripts/net/net_defs.gd")
const Guard := preload("res://games/duckov/scripts/ui_guard.gd")
const MapHudX := preload("res://games/duckov/scripts/map_ui.gd")
const Factions := preload("res://games/duckov/scripts/raid/faction_defs.gd")
const LEAD_COLOR := Color("#96e9f0")
const WING_COLOR := Color("#ffd493")
var commanding := false
var selected := 0
var units: Array = []
var inputs := [OrderInput.new(), OrderInput.new()]
var targets := {}
var states := ["待命", "待命"]
var markers: Array[Node3D] = []
var names_3d: Array[Label3D] = []
var physical_input
var terrain: Node3D
var cam: Camera3D
var detail_cam: Camera3D
var foot_size := 12.0
var bar: VBoxContainer
var buttons: Array[Button] = []
var note: Label
var mode: Button
var inspect: Button
var close_view := false
var last_dist := [INF, INF]
var stalled := [0.0, 0.0]

func bind(lead, view: Camera3D, land: Node3D) -> void:
	units = [lead]
	physical_input = lead.get_net_input()
	cam = view
	terrain = land
	foot_size = cam.ortho_size
	layer = 89
	process_physics_priority = -1100
	var wrap := CenterContainer.new()
	add_child(wrap)
	wrap.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	wrap.anchor_left = 0.0
	wrap.anchor_right = 1.0
	wrap.offset_top = 8
	wrap.offset_bottom = 89
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar = VBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(bar)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_child(row)
	for i in 2:
		var b := Button.new()
		b.name = "Select" + ("A" if i == 0 else "B")
		b.custom_minimum_size = Vector2(108,40)
		b.pressed.connect(_select.bind(i))
		row.add_child(b)
		buttons.append(b)
	mode = Button.new()
	mode.name = "SwitchControl"
	mode.custom_minimum_size = Vector2(160,40)
	mode.pressed.connect(_toggle)
	row.add_child(mode)
	inspect = Button.new()
	inspect.name = "Inspect"
	inspect.text = "近看装备"
	inspect.custom_minimum_size = Vector2(110,40)
	inspect.pressed.connect(_inspect)
	row.add_child(inspect)
	note = Label.new()
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_constant_override("outline_size",4)
	note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(note)
	_publish_markers()

func _create_wing() -> void:
	var lead = units[0]
	var wing = PlayerScene.instantiate()
	wing.name = "FieldWingB"
	wing.net_role = Net.Avatar.PROXY
	wing.net_id = -2
	wing.set_cosmetic(true)
	wing.set_net_input(inputs[1])
	var side := Vector3.RIGHT.rotated(Vector3.UP, cam.yaw_rad()) * 2.4
	var p: Vector3 = lead.global_position + side
	wing.position = terrain.ground.at(Vector2(p.x, p.z), 0.22)
	get_parent().add_child(wing)
	wing.set_spawn(wing.global_position)
	wing.set_view_yaw(cam.yaw_rad())
	Factions.assign(wing,Factions.faction_of(lead))
	units.append(wing)
	for i in 2:
		var color := LEAD_COLOR if i == 0 else WING_COLOR
		var label := Label3D.new()
		label.text = "A" if i == 0 else "B"
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.modulate = color
		label.pixel_size = 0.007
		label.font_size = 48
		label.outline_size = 8
		label.position.y = 2.15
		units[i].add_child(label)
		names_3d.append(label)
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.37
		torus.outer_radius = 0.47
		torus.rings = 24
		torus.ring_segments = 6
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = color
		ring.material_override = mat
		ring.hide()
		get_parent().add_child(ring)
		markers.append(ring)

func _toggle() -> void:
	if _blocked() or units[0].is_downed() or units[0].is_dead() or units[0].is_riding():
		return
	if units.size() == 1:
		_create_wing()
	commanding = not commanding
	close_view = false
	cam.make_current()
	if commanding:
		stalled[0] = 0.0
		last_dist[0] = INF
	physical_input.apply(Vector2.ZERO,units[0].get_aim_point(),0)
	inputs[0].apply(Vector2.ZERO,units[0].get_aim_point(),0)
	units[0].set_net_input(inputs[0] if commanding else physical_input)
	cam.ortho_size = maxf(foot_size, 23.0) if commanding else foot_size
	cam.set_distance(cam.distance)
	_publish_markers()

func _inspect() -> void:
	if commanding or _blocked():
		return
	close_view = not close_view
	if close_view:
		if detail_cam == null:
			detail_cam = Camera3D.new()
			detail_cam.name = "FieldInspectionCamera"
			detail_cam.set_meta(&"inspect_unit", units[0].get_instance_id())
			detail_cam.set_cull_mask_value(16,false)
			detail_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			detail_cam.size = 1.4
			detail_cam.near = 0.035
			get_parent().add_child(detail_cam)
		_frame_equipment()
		detail_cam.make_current()
	else:
		cam.make_current()
	_publish_markers()

func _frame_equipment() -> void:
	var a = units[0]
	var visual = a.get_node_or_null("FieldM4Visual")
	var target: Vector3 = a.global_position + Vector3.UP * 1.2
	if visual != null and visual.pose != null and visual.pose.is_visible_in_tree():
		target = visual.pose.get_node("Gun").to_global(Vector3(0,0.025,0.09)) - Vector3.UP * 0.12
	elif a.get_weapon() != null:
		target = a.get_weapon().inspection_center() - Vector3.UP * 0.12
	var dir := Vector3(2.8,0.7,1.1).normalized().rotated(Vector3.UP,a.get_facing_yaw())
	var end := target + dir * 2.4
	var query := PhysicsRayQueryParameters3D.create(target,end,1)
	var hit := terrain.get_world_3d().direct_space_state.intersect_ray(query)
	detail_cam.global_position = end if hit.is_empty() else target + dir * maxf(0.12, target.distance_to(hit.position) - 0.09)
	detail_cam.look_at(target,Vector3.UP)

func _select(i: int) -> void:
	if commanding:
		selected = i
		_refresh()

func _blocked() -> bool:
	return Guard.fullscreen_panel_open() or Guard.fire_blocked()

func _input(event: InputEvent) -> void:
	if units.is_empty() or _blocked():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_BRACKETLEFT:
			_toggle()
			get_viewport().set_input_as_handled()
		elif commanding and event.keycode == KEY_BRACKETRIGHT:
			_select(1-selected)
			get_viewport().set_input_as_handled()
		elif commanding and (event.is_action("gunsmith") or event.is_action("inventory") or event.is_action("weapon_sidearm")):
			get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if not commanding or _blocked():
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		var ray: Vector3 = cam.project_ray_origin(event.position)
		var end := ray + cam.project_ray_normal(event.position)*3000.0
		var query := PhysicsRayQueryParameters3D.create(ray, end, 1)
		var hit := terrain.get_world_3d().direct_space_state.intersect_ray(query)
		if hit.get("collider") == terrain.body_col.get_parent():
			targets[selected] = hit.position
			markers[selected].global_position = hit.position + Vector3.UP * 0.09
			markers[selected].show()
			states[selected] = "前往标记"
			last_dist[selected] = INF
			stalled[selected] = 0.0
		else:
			states[selected] = "请选择露天地面" if not targets.has(selected) else "原指令继续"
		_refresh()
		get_viewport().set_input_as_handled()

func _physics_process(delta: float) -> void:
	if units.size() < 2:
		return
	for i in 2:
		if i == 0 and not commanding:
			continue
		var unit = units[i]
		var move := Vector2.ZERO
		if targets.has(i) and not unit.is_dead() and not unit.is_downed():
			var v: Vector3 = targets[i] - unit.global_position
			v.y = 0.0
			var dist := v.length()
			if dist < float(last_dist[i]) - 0.08:
				last_dist[i] = dist
				stalled[i] = 0.0
			else:
				stalled[i] += delta
			if dist < 0.42 or stalled[i] > 2.5:
				states[i] = "已抵达" if dist < 0.42 else "受阻 · 请重新下令"
				targets.erase(i)
				markers[i].hide()
				_refresh()
			else:
				var dir := v.normalized().rotated(Vector3.UP, -unit.get_view_yaw())
				move = Vector2(dir.x, dir.z)
				unit.set_aim_point(targets[i])
		inputs[i].direction = move
		inputs[i].poll(unit.get_aim_point())

func _process(_delta: float) -> void:
	# 单位行绑活节点：地图逐帧读取最新位置；目标行随下令 / 抵达即时发布。
	_publish_markers()
	if bar != null:
		bar.visible = not _blocked()
	if close_view and detail_cam != null:
		if units[0].is_dead() or units[0].is_downed() or units[0].is_riding():
			close_view = false
			cam.make_current()
			_publish_markers()
		else:
			_frame_equipment()

func _refresh() -> void:
	for label in names_3d:
		label.visible = not close_view
	get_tree().call_group(&"equipment_view_hints", &"set_equipment_view", close_view)
	mode.text = "接管 A" if commanding else ("交还指挥" if units.size() == 2 else "小队指挥  [")
	inspect.visible = units.size() == 2 and not commanding
	inspect.text = "恢复视野" if close_view else "近看装备"
	for i in 2:
		buttons[i].visible = commanding
		buttons[i].text = ("%s · %s" % ["A" if i == 0 else "B", "已选" if selected == i else "选择"])
	mode.tooltip_text = "左方括号键切换指挥与接管"
	note.visible = units.size() == 2
	if commanding:
		note.text = "右键地面下令  ·  ] 切换队员     A：%s    B：%s" % states
	elif units.size() == 2:
		note.text = "正在操控 A     B：%s" % states[1]
func _publish_markers() -> void:
	var rows: Array[Dictionary] = []
	for i in units.size():
		var unit := units[i] as Node3D
		if unit == null or not is_instance_valid(unit):
			continue
		var selected_unit := commanding and i == selected
		rows.append({
			"key": "A" if i == 0 else "B",
			"node": unit,
			"style": "selected_unit" if selected_unit else "unit",
			"col": LEAD_COLOR if i == 0 else WING_COLOR,
			"visible": true,
		})
		if targets.has(i):
			var t3: Vector3 = targets[i]
			rows.append({
				"key": "→",
				"pos": Vector2(t3.x, t3.z),
				"style": "selected_target" if selected_unit else "target",
				"col": LEAD_COLOR if i == 0 else WING_COLOR,
				"visible": true,
			})
	MapHudX.set_command_markers(rows)


func _exit_tree() -> void:
	MapHudX.clear_command_markers()
