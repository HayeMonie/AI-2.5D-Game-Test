extends Node3D
## v8 右手握持近景：无文字标签，只画实体小球，避免 Label3D 偏移造成误判。
## 红=hand_r 腕骨，橙=index_01_r，黄=middle_01_r，绿=weapon_r，紫=枪 socket_grip，蓝=Muzzle。
## Usage: godot --path D:/GodotProject/warducks res://games/duckov/tools/poc_hip_pose_shot.tscn

const OUT := "res://docs/ci/poc_腰射姿势_近景.png"
const SIZE := Vector2i(1400, 1000)

var _vp: SubViewport = null

func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var world := Node3D.new()
	_vp.add_child(world)
	_setup_env(world)

	var player := Node3D.new()
	world.add_child(player)
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	model.name = "Duck"
	player.add_child(model)
	var sk := _find_sk(model)
	if sk == null:
		push_error("GRIPSHOT skeleton missing")
		get_tree().quit(1)
		return

	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	player.add_child(bank)
	await RenderingServer.frame_post_draw
	var clip: Animation = bank.call("get_animation", "AS_Player_Female_Idle_Rifle_Hip_AssaultRifle")
	if clip != null:
		var ap := AnimationPlayer.new()
		model.add_child(ap)
		var lib := AnimationLibrary.new()
		lib.add_animation("Idle", clip)
		ap.add_animation_library("", lib)
		ap.play("Idle")
		for _i in range(12):
			await RenderingServer.frame_post_draw
		ap.speed_scale = 0.0

	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	player.add_child(weapon)
	var socket := BoneAttachment3D.new()
	socket.name = "WeaponSocket"
	socket.bone_name = "weapon_r"
	sk.add_child(socket)
	var mount := Node3D.new()
	mount.name = "WeaponMount"
	mount.rotation.y = PI
	socket.add_child(mount)

	var weapon_model := weapon.get_node_or_null("Model") as Node3D
	var grip_local := Vector3(0.0, -0.09, 0.02)
	if weapon_model != null:
		var build: Object = weapon.call("get_build") if weapon.has_method("get_build") else null
		var data: Object = build.get("data") if build != null else null
		if data != null and data.get("socket_grip") is Vector3:
			grip_local = data.get("socket_grip")
		var comp := -grip_local
		weapon_model.reparent(mount, true)
		weapon_model.position = comp
		weapon_model.rotation = Vector3.ZERO
		weapon.set("hip_position", comp)
		weapon.set("ads_position", comp)

	_attach_bone_sphere(sk, "hand_r", Color(1.0, 0.18, 0.15), 0.018)
	_attach_bone_sphere(sk, "index_01_r", Color(1.0, 0.55, 0.10), 0.014)
	_attach_bone_sphere(sk, "middle_01_r", Color(1.0, 0.90, 0.10), 0.014)
	_attach_bone_sphere(sk, "weapon_r", Color(0.15, 1.0, 0.35), 0.020)

	if weapon_model != null:
		var grip := Marker3D.new()
		grip.position = grip_local
		weapon_model.add_child(grip)
		_sphere(grip, Color(1.0, 0.20, 0.90), 0.022)
		var muzzle := weapon_model.get_node_or_null("Muzzle") as Node3D
		if muzzle != null:
			_sphere(muzzle, Color(0.20, 0.70, 1.0), 0.018)

	for _i in range(6):
		await RenderingServer.frame_post_draw
	var wr := sk.find_bone("weapon_r")
	var wr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
	var grip_w: Vector3 = weapon_model.to_global(grip_local) if weapon_model != null else wr_w
	var middle_w: Vector3 = sk.to_global(sk.get_bone_global_pose(sk.find_bone("middle_01_r")).origin)
	print("[gripshot] weapon_r=%s grip=%s middle=%s" % [str(wr_w), str(grip_w), str(middle_w)])
	print("[gripshot] grip->weapon_r=%.4f grip->middle=%.4f" % [
		grip_w.distance_to(wr_w), grip_w.distance_to(middle_w)])

	_setup_camera(world, (wr_w + middle_w) * 0.5)
	for _i in range(8):
		await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var err := img.save_png(OUT)
	print("[gripshot] saved %s err=%d" % [OUT, err])
	get_tree().quit(0)

func _setup_env(world: Node3D) -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.18, 0.21, 0.26)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.85, 0.87, 0.92)
	e.ambient_light_energy = 1.2
	env.environment = e
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35.0, 35.0, 0.0)
	key.light_energy = 2.6
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-25.0, -135.0, 0.0)
	rim.light_energy = 1.2
	world.add_child(rim)

func _setup_camera(world: Node3D, focus: Vector3) -> void:
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	cam.global_position = focus + Vector3(0.85, 0.28, 0.75).normalized() * 0.95
	cam.look_at(focus, Vector3.UP)

func _attach_bone_sphere(sk: Skeleton3D, bone: String, color: Color, radius: float) -> void:
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone
	sk.add_child(ba)
	_sphere(ba, color, radius)

func _sphere(parent: Node3D, color: Color, radius: float) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy = 3.0
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.no_depth_test = true
	mat.render_priority = 100
	mi.material_override = mat
	parent.add_child(mi)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null
