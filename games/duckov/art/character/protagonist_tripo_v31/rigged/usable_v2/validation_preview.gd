extends Node3D

var animation_player: AnimationPlayer
var camera: Camera3D
var title: Label
var yaw := 0.3
var pitch := 0.12
var distance := 3.7

func _ready() -> void:
	var character := get_node_or_null("Character")
	if character == null:
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		var model_path: String = get_script().resource_path.get_base_dir().path_join("protagonist_usable.glb")
		var err := document.append_from_file(model_path, state)
		if err != OK:
			push_error("角色加载失败：" + error_string(err))
			return
		character = document.generate_scene(state)
		if character == null:
			push_error("角色场景生成失败")
			return
		character.name = "Character"
		add_child(character)
	animation_player = _find_animation_player(character)
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.72, 0.74, 0.76)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.55
	world.environment = env
	add_child(world)
	for point in [Vector3(3, 5, 4), Vector3(-3, 3, -4)]:
		var light := DirectionalLight3D.new()
		add_child(light)
		light.position = point
		light.look_at(Vector3(0, 0.9, 0))
		light.light_energy = 0.7 if point.z > 0 else 0.35
	var ground := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(5, 5)
	ground.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.46, 0.49, 0.51)
	ground.material_override = material
	add_child(ground)
	camera = Camera3D.new()
	add_child(camera)
	camera.make_current()
	camera.fov = 38
	_update_camera()
	var canvas := CanvasLayer.new()
	add_child(canvas)
	title = Label.new()
	title.position = Vector2(18, 14)
	title.add_theme_color_override("font_color", Color(0.10, 0.12, 0.14))
	title.add_theme_font_size_override("font_size", 18)
	canvas.add_child(title)
	if animation_player == null:
		title.text = "未找到 AnimationPlayer，无法播放。"
		push_error(title.text)
		return
	for name in animation_player.get_animation_list():
		animation_player.get_animation(name).loop_mode = Animation.LOOP_LINEAR
	_play_clip("Idle")

func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null

func _play_clip(clip: String) -> void:
	if animation_player == null:
		return
	for name in animation_player.get_animation_list():
		if String(name).to_lower().trim_suffix("-loop") == clip.to_lower():
			animation_player.play(name)
			title.text = "当前：%s\n1 待机 / 2 行走 / 3 跑动 / 4 挥手\n右键拖动旋转 / 滚轮缩放" % clip
			return
	push_warning("未找到动画：" + clip)

func _update_camera() -> void:
	var center := Vector3(0, 0.88, 0)
	camera.position = center + Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	camera.look_at(center)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: _play_clip("Idle")
			KEY_2: _play_clip("Walk")
			KEY_3: _play_clip("Run")
			KEY_4: _play_clip("Wave")
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		yaw -= event.relative.x * 0.007
		pitch = clampf(pitch + event.relative.y * 0.005, -0.3, 0.65)
		_update_camera()
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(1.8, distance - 0.25)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(7, distance + 0.25)
		_update_camera()
