extends Node3D
## 验证正式 LogiVisualCatalog 的 OBJ 分支，而不是只测裸 Mesh。

const ROLES := [
	{"role": "field", "zone": "front", "kind": "ore", "label": "矿区-正式"},
	{"role": "refinery", "zone": "front", "kind": "", "label": "精炼-正式"},
	{"role": "factory", "zone": "safe", "kind": "", "label": "工厂-正式"},
	{"role": "depot", "zone": "safe", "kind": "", "label": "仓库-正式"},
	{"role": "base", "zone": "front", "kind": "", "label": "基地-正式"},
	{"role": "trader", "zone": "front", "kind": "", "label": "商人-正式"},
]


func _ready() -> void:
	_build_environment()
	var fails := 0
	for i in ROLES.size():
		var cfg := ROLES[i] as Dictionary
		var col := i % 3
		var row := i / 3
		var root := Node3D.new()
		root.name = "Role_%s" % str(cfg["role"])
		root.position = Vector3((float(col) - 1.0) * 10.0, 0.0, -float(row) * 12.0)
		add_child(root)
		var ok := LogiVisualCatalog.attach(
			root, str(cfg["role"]), str(cfg["zone"]), str(cfg["kind"]))
		if not ok:
			fails += 1
		var label := Label3D.new()
		label.text = "%s %s" % [str(cfg["label"]), "PASS" if ok else "FAIL"]
		label.font_size = 42
		label.pixel_size = 0.007
		label.outline_size = 8
		label.position = root.position + Vector3(0.0, 0.2, 5.0)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.render_priority = 10
		add_child(label)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 31.0
	cam.position = Vector3(0.0, 25.0, 23.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.0, -6.0))
	print("[cs2-catalog] total=%d fails=%d" % [ROLES.size(), fails])


func _build_environment() -> void:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(44.0, 34.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.10, 0.11, 0.12)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.position = Vector3(0.0, 0.0, -5.0)
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-54.0, -27.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.043, 0.053, 0.062)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.44, 0.48, 0.53)
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
