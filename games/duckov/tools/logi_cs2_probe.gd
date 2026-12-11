extends Node3D
## 临时检查 Cities: Skylines II 的静态 OBJ 轮廓。
## 这些资源没有骨骼和特效层，用来替掉碎裂的 SC2 预览建筑。

const ITEMS := [
	{"path": "res://games/duckov/art/logistics/cs2/field_storage.obj",
		"label": "矿区 · 矿石仓", "color": Color(0.48, 0.36, 0.25)},
	{"path": "res://games/duckov/art/logistics/cs2/refinery_tanks.obj",
		"label": "精炼厂 · 油罐组", "color": Color(0.63, 0.40, 0.20)},
	{"path": "res://games/duckov/art/logistics/cs2/factory.obj",
		"label": "兵工厂 · Manufacturing", "color": Color(0.43, 0.48, 0.36)},
	{"path": "res://games/duckov/art/logistics/cs2/depot.obj",
		"label": "仓库 · Harbor", "color": Color(0.32, 0.44, 0.56)},
	{"path": "res://games/duckov/art/logistics/cs2/base.obj",
		"label": "基地 · Office Low", "color": Color(0.36, 0.45, 0.54)},
	{"path": "res://games/duckov/art/logistics/cs2/trader.obj",
		"label": "商人 · Storefront", "color": Color(0.58, 0.45, 0.28)},
]


func _ready() -> void:
	_build_environment()
	var fails := 0
	for i in ITEMS.size():
		var item := ITEMS[i] as Dictionary
		var col := i % 3
		var row := i / 3
		var root := Node3D.new()
		root.name = "Candidate%d" % i
		root.position = Vector3(
			(float(col) - 1.0) * 11.0, 0.05, -float(row) * 13.0)
		add_child(root)
		var ok := _attach(root, str(item["path"]), item["color"] as Color)
		if not ok:
			fails += 1
		print("[cs2-probe] %-24s %s" % [str(item["label"]),
			"PASS" if ok else "FAIL"])
		var label := Label3D.new()
		label.text = str(item["label"])
		label.font_size = 48
		label.pixel_size = 0.008
		label.outline_size = 9
		label.position = root.position + Vector3(0.0, 0.25, 5.8)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.render_priority = 10
		add_child(label)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 29.0
	cam.position = Vector3(0.0, 23.0, 22.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.2, -6.5))
	print("[cs2-probe] total=%d fails=%d" % [ITEMS.size(), fails])


func _attach(root: Node3D, path: String, color: Color) -> bool:
	if not ResourceLoader.exists(path):
		push_warning("[cs2-probe] 缺失：%s" % path)
		return false
	var mesh := load(path) as Mesh
	if mesh == null:
		push_warning("[cs2-probe] 不是 Mesh：%s" % path)
		return false
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = 0.22
	mat.roughness = 0.78
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	var model := Node3D.new()
	model.add_child(mi)
	root.add_child(model)
	var box := mi.transform * mi.get_aabb()
	if box.size.x <= 0.001 or box.size.y <= 0.001 or box.size.z <= 0.001:
		return false
	var k := minf(6.5 / box.size.x, 5.2 / box.size.z)
	k = minf(k, 5.8 / box.size.y)
	var c := box.get_center()
	model.scale = Vector3.ONE * k
	model.position = Vector3(-c.x * k, -box.position.y * k, -c.z * k)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return true


func _build_environment() -> void:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40.0, 30.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.11, 0.12, 0.13)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.position = Vector3(0.0, 0.0, -5.0)
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.045, 0.055, 0.065)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.42, 0.46, 0.51)
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
