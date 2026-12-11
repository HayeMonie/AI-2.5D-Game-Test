extends Node3D
## 多功能战车最小展示场景：不加载主场景，避开天气环境未完成的依赖。
##
## 用法：
##   godot --path D:\GodotProject\warducks --display-driver windows \
##         --rendering-driver d3d12 --resolution 1600x900 \
##         res://games/duckov/tools/vehicle_multigunner_showroom.tscn

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const DUCK := "res://games/duckov/art/character/DuckV2_2.fbx"
const OUT_DIR := "res://docs/04_开发报告/VEH_多功能战车截图"
const SIZE := Vector2i(1600, 900)

var _vp: SubViewport = null
var _v: Vehicle = null
var _cam: Camera3D = null
var _wall: StaticBody3D = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_build_world()
	await _sec(1.0)
	_showroom()
	await _sec(0.4)
	_save("01_展示.png")
	await _gunner()
	get_tree().quit(0)


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.42, 0.49, 0.57)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.76, 0.82)
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -28.0, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	_vp.add_child(sun)

	var ground := StaticBody3D.new()
	ground.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.4, 30.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.2, 0.0)
	ground.add_child(shape)
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box.size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.28, 0.31, 0.28)
	mat.roughness = 0.95
	mi.material_override = mat
	mi.position = Vector3(0.0, -0.2, 0.0)
	ground.add_child(mi)
	_vp.add_child(ground)

	_v = (load(VEHICLE_SCENE) as PackedScene).instantiate() as Vehicle
	_v.def_id = "vehicle_multigunner"
	_v.start_heading_degrees = 180.0
	_vp.add_child(_v)
	_v.global_position = Vector3(0.0, 0.03, 0.0)
	_v.set_physics_process(false)


func _showroom() -> void:
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_vp.add_child(_cam)
	var focus := _v.global_position + Vector3(0.0, 0.9, 0.0)
	_cam.global_position = focus + Vector3(4.2, 3.2, -5.6)
	_cam.look_at(focus, Vector3.UP)
	_cam.make_current()


func _gunner() -> void:
	# 两个座位的鸭子用同一套角色模型，展示"司机 + 副驾"。
	_make_duck(0)
	_make_duck(1)
	var fwd := Vector3(sin(_v.heading()), 0.0, cos(_v.heading()))
	var aim_dir := fwd.rotated(Vector3.UP, deg_to_rad(42.0)).normalized()
	var aim := _v.global_position + aim_dir * 9.0 + Vector3(0.0, 1.0, 0.0)
	VehicleTurretVisual.aim_turret(_v, aim_dir)
	_wall = _make_wall(aim, aim_dir)
	await _sec(1.2)
	# 把镜头拉远一点，让车、墙、火箭同框。
	_cam.global_position = _v.global_position + Vector3(6.0, 5.2, -8.0)
	_cam.look_at(_v.global_position + aim_dir * 3.0 + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	await _sec(0.2)
	var ammo0 := _v.hardpoint_ammo()
	var fired := _v.try_fire_hardpoint(aim - _v.hardpoint_muzzle_position())
	print("[ifv-shot] fired=%s ammo %d -> %d" % [str(fired), ammo0, _v.hardpoint_ammo()])
	await _sec(0.06)
	_save("02_副驾开火.png")
	await _sec(0.12)
	_cam.global_position = _v.global_position + Vector3(8.0, 7.0, -11.0)
	_cam.look_at(_v.global_position + aim_dir * 5.0 + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	await _sec(0.12)
	_save("04_火箭命中.png")


func _make_duck(seat: int) -> void:
	var holder := Node3D.new()
	var pivot := Node3D.new()
	pivot.position = Vector3(0.027, 0.0, -0.180)
	var duck := (load(DUCK) as PackedScene).instantiate() as Node3D
	duck.scale = Vector3(84.0, 84.0, 84.0)
	duck.position = Vector3(-0.027, 0.0, 0.180)
	_hide_fake_ao(duck)
	pivot.add_child(duck)
	holder.add_child(pivot)
	_vp.add_child(holder)
	holder.global_position = _v.to_global(_v._seat_anchor(seat))
	holder.rotation.y = _v.heading()


func _hide_fake_ao(root: Node) -> void:
	for n in root.find_children("*FakeAO*", "", true, false):
		if n is GeometryInstance3D:
			(n as GeometryInstance3D).visible = false


func _make_wall(at: Vector3, dir: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 2.6, 0.45)
	shape.shape = box
	body.add_child(shape)
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box.size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.32, 0.35)
	mi.material_override = mat
	body.add_child(mi)
	_vp.add_child(body)
	body.global_position = Vector3(at.x, 1.3, at.z)
	body.rotation.y = atan2(dir.x, dir.z)
	return body


func _save(name: String) -> void:
	var path := OUT_DIR + "/" + name
	var img := _vp.get_texture().get_image()
	print("[ifv-shot] %s err=%d" % [path, img.save_png(path)])


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout
