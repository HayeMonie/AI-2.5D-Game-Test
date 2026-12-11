extends Node3D
## 骨骼挂点引擎截图：在 Godot 内用 SubViewport 渲染 player.tscn，
## 把 hand_r / weapon_r / GripIKTarget / Muzzle 四个挂点画成彩色标记并截图。
## Usage: godot --headless --path <proj> res://games/duckov/tools/poc_rig_shot.tscn

const OUT := "res://docs/ci/poc_武器挂点_引擎截图.png"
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

	# 轻量场景：只加载旅人模型 + weapon 场景，避开 560 段动画库初始化（内存/耗时）。
	var player := Node3D.new()
	player.name = "Player"
	world.add_child(player)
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
	var clip: Animation = bank.call("get_animation", "AS_Player_Female_Idle_AssaultRifle")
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

	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	weapon.name = "Weapon"
	player.add_child(weapon)

	var wr := sk.find_bone("weapon_r")
	var hr := sk.find_bone("hand_r")
	print("[rigshot] weapon_r idx=%d hand_r idx=%d" % [wr, hr])
	if wr >= 0:
		var wr_local: Vector3 = sk.get_bone_global_pose(wr).origin
		weapon.position = player.to_local(sk.to_global(wr_local))
	var grip := Marker3D.new()
	grip.name = "GripIKTarget"
	weapon.add_child(grip)

	# 骨骼挂点用 BoneAttachment3D —— 引擎原生、随动画自动跟随。
	_attach_bone_marker(sk, "hand_r", Color(1.0, 0.22, 0.18), "hand_r", Vector3(-0.52, 0.30, 0.0))
	_attach_bone_marker(sk, "weapon_r", Color(0.20, 1.0, 0.38), "weapon_r", Vector3(-0.46, -0.30, 0.0))

	# 枪侧挂点：GripIKTarget（Weapon 根）与 Muzzle（枪口）。
	_marker(grip, Color(1.0, 0.85, 0.15), "GripIKTarget", Vector3(0.34, 0.30, 0.0))
	var muzzle := weapon.get_node_or_null("Model/Muzzle") as Node3D
	if muzzle != null:
		_marker(muzzle, Color(0.25, 0.65, 1.0), "Muzzle", Vector3(0.0, 0.48, 0.0))

	for _i in range(4):
		await RenderingServer.frame_post_draw

	var wr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(wr).origin)
	var hr_w: Vector3 = sk.to_global(sk.get_bone_global_pose(hr).origin)
	print("[rigshot] hand_r world=%s" % str(hr_w))
	print("[rigshot] weapon_r world=%s" % str(wr_w))
	print("[rigshot] weapon world=%s" % str(weapon.global_position))
	print("[rigshot] grip world=%s" % str(grip.global_position if grip else null))
	print("[rigshot] hand->weapon_r dist=%.4f weapon->weapon_r dist=%.4f" % [
		hr_w.distance_to(wr_w), weapon.global_position.distance_to(wr_w)])

	_setup_camera(world, wr_w)
	for _i in range(6):
		await RenderingServer.frame_post_draw

	var img := _vp.get_texture().get_image()
	var err := img.save_png(OUT)
	print("[rigshot] saved %s err=%d size=%s" % [OUT, err, str(img.get_size())])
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
	lbl.font_size = 34
	lbl.pixel_size = 0.0022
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
