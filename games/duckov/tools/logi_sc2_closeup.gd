extends Node3D
## 单个后勤模型的近景检查。改 scene 的 role / zone / kind 即可逐件看。

const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var role := "base"
@export var zone := "safe"
@export var kind := ""


func _ready() -> void:
	_build_environment()
	var root := Node3D.new()
	add_child(root)
	var ok := LogiVisual.attach(root, role, zone, kind)
	print("[logi-closeup] role=%s zone=%s kind=%s ok=%s" % [role, zone, kind, str(ok)])
	var label := Label3D.new()
	label.text = "%s / %s" % [role, kind]
	label.font_size = 48
	label.pixel_size = 0.006
	label.outline_size = 8
	label.position = Vector3(0.0, 0.3, 3.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
	var cam := Camera3D.new()
	cam.position = Vector3(7.5, 5.0, 9.0)
	cam.fov = 45.0
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.2, 0.0))


func _build_environment() -> void:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(24.0, 24.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.12, 0.13, 0.14)
	gm.roughness = 0.95
	ground.material_override = gm
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.055, 0.065, 0.075)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.40, 0.44, 0.49)
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
