extends Node3D
# Dev tool: renders the dodge-roll clip from the side with a 1 m reference pole,
# so the roll direction and ground contact can be checked by eye.
#   red pole    = 1.00 m tall
#   green block = 0.50 m
#   blue box    = the travel direction (+Z) of the dodge
# Usage: godot --path <proj> --resolution 960x600 res://games/duckov/tools/roll_view.tscn

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const LIB := "res://games/duckov/anim/duck_anim_lib.tres"
const CLIP := "DodgeRoll_Forward"
const CHAR_SCALE := 108.79469
const SHOTS := 8
# 可视地面在模型空间的真实高度（见 roll_measure 的标定）
const GROUND_Y := 0.424

var _frames := 0
var _shot := 0
var _ap: AnimationPlayer = null
var _cam: Camera3D = null
var _duck: Node3D = null


func _ready() -> void:
	_duck = (load(MODEL) as PackedScene).instantiate() as Node3D
	_duck.name = "Duck"
	_duck.scale = Vector3(CHAR_SCALE, CHAR_SCALE, CHAR_SCALE)
	add_child(_duck)
	_hide_ao(_duck)

	_ap = AnimationPlayer.new()
	add_child(_ap)
	_ap.add_animation_library("duck", load(LIB) as AnimationLibrary)

	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.12, 0.14, 0.18)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_color = Color(0.5, 0.55, 0.65)
	env.ambient_light_energy = 3.0
	world.environment = env
	add_child(world)

	var sun := DirectionalLight3D.new()
	sun.position = Vector3(3.0, 6.0, 4.0)
	sun.light_energy = 3.0
	add_child(sun)
	sun.look_at(Vector3.ZERO)
	var rim := DirectionalLight3D.new()
	rim.position = Vector3(-2.0, 2.0, -5.0)
	rim.light_energy = 2.0
	add_child(rim)
	rim.look_at(Vector3.ZERO)

	_add_ground()
	# 可视地面在模型空间 y=0.424（碰撞地面在 0，差 0.42 是关卡烘焙的历史差异），
	# 参考杆和地板都要抬到这个高度，画面里才是"贴着地面滚"。
	_add_pole(Vector3(-0.95, GROUND_Y, 0.6), 1.0, Color(1.0, 0.15, 0.15), 0.08)
	_add_pole(Vector3(-0.75, GROUND_Y, 0.6), 0.5, Color(0.2, 0.9, 0.3), 0.08)
	_add_pole(Vector3(-0.55, GROUND_Y, 0.6), 0.25, Color(0.9, 0.8, 0.2), 0.08)
	# travel direction marker: sits ahead of the duck in +Z
	_add_pole(Vector3(0.0, GROUND_Y, 1.6), 0.12, Color(0.3, 0.5, 1.0), 0.25)

	_cam = Camera3D.new()
	_cam.fov = 45.0
	_cam.near = 0.01
	_cam.far = 100.0
	add_child(_cam)
	_cam.make_current()


func _add_ground() -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(8.0, 8.0)
	mi.mesh = pm
	mi.position = Vector3(0.0, GROUND_Y, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.28, 0.3, 0.34)
	mat.roughness = 1.0
	mi.material_override = mat
	add_child(mi)
	for i in 9:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.02, 0.005, 8.0)
		bar.mesh = bm
		bar.position = Vector3(-0.6 + float(i) * 0.15, GROUND_Y + 0.003, 0.0)
		var bm2 := StandardMaterial3D.new()
		bm2.albedo_color = Color(0.45, 0.48, 0.52)
		bar.material_override = bm2
		add_child(bar)


func _add_pole(at: Vector3, height: float, color: Color, thick: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(thick, height, thick)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.7
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy = 0.6
	mi.material_override = mat
	mi.position = at + Vector3(0.0, height * 0.5, 0.0)
	add_child(mi)
	return mi


func _hide_ao(n: Node) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).name.begins_with("FakeAO"):
		(n as MeshInstance3D).visible = false
	# 游戏里翻滚会收起模型自带枪（否则它甩到地面以下）；Sphere/Capsule 是没绑骨骼
	# 的静态辅助体，两边都不该出现在画面里。
	if n is MeshInstance3D and (n as MeshInstance3D).name.begins_with("MachineGun"):
		(n as MeshInstance3D).visible = false
	if n is MeshInstance3D and ((n as MeshInstance3D).name.begins_with("Sphere")
			or (n as MeshInstance3D).name.begins_with("Capsule")):
		(n as MeshInstance3D).visible = false
	for c in n.get_children():
		_hide_ao(c)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < 3:
		return
	if _shot > SHOTS:
		print("[roll_view] done")
		get_tree().quit(0)
		return
	var anim: Animation = _ap.get_animation("duck/" + CLIP)
	var t: float = float(_shot) / float(SHOTS) * anim.length
	_ap.play("duck/" + CLIP)
	_ap.pause()
	_ap.seek(t, true)
	# 真正的侧视：相机沿 -X 看向原点，画面右 = +Z = 翻滚前进方向。
	# 翻滚是绕 X 轴旋转，只有侧视才能看到头是向前(+Z)还是向后(-Z)钻。
	# 取景要能同时装下地面(0.42)和翻滚中最高约 1.9 m 的轮廓顶。
	_cam.global_position = Vector3(-3.6, 0.95, 0.0)
	_cam.look_at(Vector3(0.0, 0.85, 0.0), Vector3.UP)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://games/duckov/tools/_roll_%02d.png" % _shot
	print("[roll_view] t=%.3f -> %s err=%d" % [t, path, img.save_png(path)])
	_shot += 1
