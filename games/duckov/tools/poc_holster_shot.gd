extends Node3D
## 收枪八方向混合姿势引擎截图：验证 pelvis 归属修正后身体不再侧歪。
## Usage: godot --path <proj> res://games/duckov/tools/poc_holster_shot.tscn

const OUT := "res://docs/ci/poc_收枪八方向_引擎截图.png"
const SIZE := Vector2i(900, 1300)
const UPPER := "AS_Player_Female_Walk_None"
const LOWER := "AS_Player_Female_WalkFwd_Aim_AssaultRifle"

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
	player.name = "Player"
	world.add_child(player)
	var model := (load("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn") as PackedScene).instantiate()
	model.name = "Duck"
	player.add_child(model)

	var bank := Node.new()
	bank.set_script(load("res://games/duckov/scripts/palworld_anim_bank.gd"))
	player.add_child(bank)
	await RenderingServer.frame_post_draw
	var name_hybrid := "HYBRID:" + UPPER + "|" + LOWER
	var clip: Animation = bank.call("get_hybrid_animation", UPPER, LOWER, name_hybrid)
	print("[holstershot] hybrid=%s tracks=%d" % [name_hybrid, clip.get_track_count() if clip else -1])
	if clip != null:
		var ap := AnimationPlayer.new()
		model.add_child(ap)
		var lib := AnimationLibrary.new()
		lib.add_animation("HolsterFwd", clip)
		ap.add_animation_library("", lib)
		ap.play("HolsterFwd")
		for _i in range(11):
			await RenderingServer.frame_post_draw
		ap.speed_scale = 0.0

	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	var center := Vector3(0.0, 0.92, 0.0)
	cam.global_position = center + Vector3(1.0, 0.12, 1.0).normalized() * 2.55
	cam.look_at(center, Vector3.UP)
	for _i in range(5):
		await RenderingServer.frame_post_draw

	var img := _vp.get_texture().get_image()
	print("[holstershot] saved err=%d size=%s" % [img.save_png(OUT), str(img.get_size())])
	get_tree().quit(0)

func _setup_env(world: Node3D) -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.19, 0.24)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.83, 0.9)
	e.ambient_light_energy = 1.1
	env.environment = e
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 35.0, 0.0)
	key.light_energy = 2.4
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20.0, -140.0, 0.0)
	rim.light_energy = 1.0
	world.add_child(rim)
