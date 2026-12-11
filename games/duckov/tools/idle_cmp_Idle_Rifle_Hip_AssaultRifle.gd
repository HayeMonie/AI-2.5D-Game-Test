extends Node3D
## 方案 A v8 骨骼挂点引擎截图：在 Godot 内用轻量场景复刻挂点结构，
## 把 hand_r / weapon_r / GripSocket / Muzzle 四个挂点画成彩色标记并截图。
## Usage: godot --headless --path <proj> res://games/duckov/tools/idle_cmp_Idle_Rifle_Hip_AssaultRifle.tscn

const OUT := "res://docs/ci/idle_cmp_Idle_Rifle_Hip_AssaultRifle.png"
const SIZE := Vector2i(1400, 1000)

var _clip_name := "AS_Player_Female_Idle_Rifle_Hip_AssaultRifle"
var _out_path := OUT
var _game_camera := true
var _player_node: Node3D = null
var _vp: SubViewport = null

func _ready() -> void:
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--clip="):
			_clip_name = arg.substr(7)
		elif arg.begins_with("--out="):
			_out_path = arg.substr(6)
		elif arg == "--game-camera":
			_game_camera = true
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	var world := Node3D.new()
	_vp.add_child(world)
	_setup_env(world)

	# 轻量场景：只加载旅人模型 + weapon 场景，避开 560 段动画库初始化（内存/耗时）。
	var player := Node3D.new()
	player.name = "Player"
	world.add_child(player)
	_player_node = player
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	model.name = "Duck"
	player.add_child(model)
	var sk := _find_sk(player)
	if sk == null:
		push_error("RIGSHOT skeleton missing")
		get_tree().quit(1)
		return

	# 用 Godot 层已有的动画库摆出持枪待机姿势（T-pose 看不出枪是否握在手上）。
	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	player.add_child(bank)
	await RenderingServer.frame_post_draw
	var clip: Animation = bank.call("get_animation", _clip_name)
	if clip != null:
		var ap := AnimationPlayer.new()
		ap.name = "AnimationPlayer"
		model.add_child(ap)
		var lib := AnimationLibrary.new()
		lib.add_animation("Idle", clip)
		ap.add_animation_library("", lib)
		ap.play("Idle")
		for _i in range(10):
			await RenderingServer.frame_post_draw
		ap.speed_scale = 0.0   # 定格，便于精确对齐枪与标记

	var wr := sk.find_bone("weapon_r")
	var hr := sk.find_bone("hand_r")
	print("[socketshot] weapon_r idx=%d hand_r idx=%d" % [wr, hr])

	# ---- 方案 A v8：对齐 socket_grip 到 weapon_r，不是 Model 原点到 weapon_r ----
	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	weapon.name = "Weapon"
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

	_attach_bone_marker(sk, "hand_r", Color(1.0, 0.22, 0.18), "hand_r", Vector3(0.0, 0.10, 0.0))
	_attach_bone_marker(sk, "weapon_r", Color(0.20, 1.0, 0.38), "weapon_r", Vector3(0.0, -0.10, 0.0))

	if weapon_model != null:
		var grip_marker := Marker3D.new()
		grip_marker.name = "GripSocketMarker"
		grip_marker.position = grip_local
		weapon_model.add_child(grip_marker)
		_marker(grip_marker, Color(1.0, 0.25, 0.85), "GripSocket", Vector3(0.0, 0.12, 0.0))
	var muzzle := weapon_model.get_node_or_null("Muzzle") as Node3D if weapon_model != null else null
	if muzzle != null:
		_marker(muzzle, Color(0.25, 0.65, 1.0), "Muzzle", Vector3(0.0, 0.48, 0.0))

	for _i in range(4):
		await RenderingServer.frame_post_draw

	var wr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
	var hr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
	print("[socketshot] hand_r world=%s" % str(hr_w))
	print("[socketshot] weapon_r world=%s" % str(wr_w))
	if weapon_model != null:
		var grip_w: Vector3 = weapon_model.to_global(grip_local)
		print("[socketshot] gun model world=%s dist=%.4f" % [
			str(weapon_model.global_position), weapon_model.global_position.distance_to(wr_w)])
		print("[socketshot] grip socket world=%s dist_to_weapon_r=%.4f" % [
			str(grip_w), grip_w.distance_to(wr_w)])
	if muzzle != null and weapon_model != null:
		print("[socketshot] muzzle offset=%s" % str(muzzle.global_position - weapon_model.global_position))

	_setup_camera(world, wr_w + Vector3.UP * 0.20)
	for _i in range(6):
		await RenderingServer.frame_post_draw

	var img := _vp.get_texture().get_image()
	var err := img.save_png(_out_path)
	print("[socketshot] saved %s err=%d size=%s" % [_out_path, err, str(img.get_size())])
	get_tree().quit(0)

func _setup_env(world: Node3D) -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.19, 0.24)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.83, 0.9)
	e.ambient_light_energy = 1.1
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 35.0, 0.0)
	key.light_energy = 2.4
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20.0, -140.0, 0.0)
	rim.light_energy = 1.1
	world.add_child(rim)

func _setup_camera(world: Node3D, focus: Vector3) -> void:
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	if _game_camera:
		# 复刻主场景相机：相对玩家 (2.29,16.79,4.82)，rotation=(-62,30,0)
		cam.global_position = _player_node.global_position + Vector3(2.29, 16.79, 4.82)
		cam.rotation_degrees = Vector3(-62.0, 30.0, 0.0)
	else:
		var target := focus + Vector3(0.12, 0.34, 0.0)
		cam.global_position = target + Vector3(1.0, 0.16, 1.0).normalized() * 1.65
		cam.look_at(target, Vector3.UP)

func _attach_bone_marker(sk: Skeleton3D, bone: String, color: Color, label: String, offset: Vector3) -> void:
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone
	sk.add_child(ba)
	_marker(ba, color, label, offset)

func _marker(parent: Node3D, color: Color, label: String, offset: Vector3) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = 0.033
	mesh.height = 0.066
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy = 1.4
	mi.material_override = mat
	parent.add_child(mi)

	var lbl := Label3D.new()
	lbl.text = label
	lbl.font_size = 24
	lbl.pixel_size = 0.0015
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.modulate = color
	lbl.position = offset
	parent.add_child(lbl)

func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_sk(c)
		if found != null:
			return found
	return null
