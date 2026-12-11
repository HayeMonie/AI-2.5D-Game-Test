extends Node3D
## 临时对比 Cities: Skylines II 的候选模型，挑更完整的占位件。

const ITEMS := [
	{"path": "res://games/duckov/art/logistics/candidates/field_warehouse.obj",
		"label": "矿区-矿石仓"}, {"path": "res://games/duckov/art/logistics/candidates/oil_storage.obj",
		"label": "精炼-油罐组"}, {"path": "res://games/duckov/art/logistics/candidates/oil_hub_small.obj",
		"label": "精炼-小型Hub"}, {"path": "res://games/duckov/art/logistics/candidates/factory_l5.obj",
		"label": "工厂-L5"}, {"path": "res://games/duckov/art/logistics/candidates/factory_signature.obj",
		"label": "工厂-Signature"}, {"path": "res://games/duckov/art/logistics/candidates/warehouse.obj",
		"label": "仓库-港口"}, {"path": "res://games/duckov/art/logistics/candidates/tram_depot.obj",
		"label": "基地-车库"}, {"path": "res://games/duckov/art/logistics/candidates/office_small.obj",
		"label": "基地-小办公"}, {"path": "res://games/duckov/art/logistics/candidates/storefront.obj",
		"label": "商人-EU"}, {"path": "res://games/duckov/art/logistics/candidates/storefront_na.obj",
		"label": "商人-NA"}, {"path": "res://games/duckov/art/logistics/cs2/field_mine.obj",
		"label": "旧矿区"}, {"path": "res://games/duckov/art/logistics/candidates/oil_hub.obj",
		"label": "旧精炼"}, {"path": "res://games/duckov/art/logistics/candidates/factory_low.obj",
		"label": "旧工厂"},
]


func _ready() -> void:
	_build_environment()
	var fails := 0
	for i in ITEMS.size():
		var item := ITEMS[i] as Dictionary
		var col := i % 4
		var row := i / 4
		var root := Node3D.new()
		root.position = Vector3((float(col) - 1.5) * 10.0, 0.05, -float(row) * 11.0)
		add_child(root)
		if not _attach(root, str(item["path"])):
			fails += 1
		var label := Label3D.new()
		label.text = str(item["label"])
		label.font_size = 42
		label.pixel_size = 0.007
		label.outline_size = 8
		label.position = root.position + Vector3(0.0, 1.4, 4.6)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.render_priority = 10
		add_child(label)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 47.0
	cam.position = Vector3(0.0, 34.0, 30.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 0.5, -16.0))
	print("[cs2-alt] total=%d fails=%d" % [ITEMS.size(), fails])


func _attach(root: Node3D, path: String) -> bool:
	var mesh := load(path) as Mesh
	if mesh == null:
		push_warning("[cs2-alt] 加载失败：%s" % path)
		return false
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	mi.material_override = _mat()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var model := Node3D.new()
	model.add_child(mi)
	root.add_child(model)
	var box := mi.transform * mi.get_aabb()
	if not _finite_box(box):
		return false
	var k := minf(minf(7.0 / box.size.x, 5.6 / box.size.z), 4.5 / box.size.y)
	model.scale = Vector3.ONE * k
	model.position = Vector3(-box.get_center().x * k, -box.position.y * k, -box.get_center().z * k)
	return true


func _mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.46, 0.48, 0.52)
	m.metallic = 0.16
	m.roughness = 0.82
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _finite_box(box: AABB) -> bool:
	return box.size.x > 0.001 and box.size.y > 0.001 and box.size.z > 0.001 \
		and is_finite(box.size.x) and is_finite(box.size.y) and is_finite(box.size.z)


func _build_environment() -> void:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(52.0, 52.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.10, 0.11, 0.12)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.position = Vector3(0.0, 0.0, -16.0)
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-54.0, -26.0, 0.0)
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
