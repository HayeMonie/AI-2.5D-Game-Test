extends Node3D
## 六个 SC2 临时后勤模型的离线合影与加载自检。
## 用带窗 capture 跑本场景；模型失败时打印 FAIL 并仍输出已有内容。

const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

const ITEMS := [
	{"role": "field", "kind": "scrap", "zone": "cache", "label": "资源田 · 锈料"},
	{"role": "field", "kind": "coal", "zone": "cache", "label": "资源田 · 煤炭"},
	{"role": "field", "kind": "ore", "zone": "cache", "label": "资源田 · 矿石"},
	{"role": "field", "kind": "cell", "zone": "cache", "label": "资源田 · 精核"},
	{"role": "refinery", "kind": "", "zone": "safe", "label": "精炼厂"},
	{"role": "factory", "kind": "", "zone": "safe", "label": "工厂"},
	{"role": "depot", "kind": "", "zone": "safe", "label": "仓库"},
	{"role": "base", "kind": "", "zone": "front", "label": "前线基地"},
	{"role": "trader", "kind": "", "zone": "safe", "label": "商人 / 回收站"},
]

var _fails := 0


func _ready() -> void:
	_build_environment()
	for i in ITEMS.size():
		var item := ITEMS[i] as Dictionary
		var root := Node3D.new()
		root.name = "%s_%s" % [str(item["role"]), str(item["kind"])]
		# 第一排收四块资源田与精炼厂，第二排收厂房 / 仓库 / 基地 / 商人。
		# 两排比三排更不容易让高塔挡住后排，也不依赖透视。
		root.position = Vector3(-14.4 + float(i) * 7.2, 0.05, 0.0) if i < 5 \
			else Vector3(-12.0 + float(i - 5) * 8.0, 0.05, -8.5)
		add_child(root)
		var ok := LogiVisual.attach(root, str(item["role"]),
			str(item["zone"]), str(item["kind"]))
		var meshes := root.find_children("*", "MeshInstance3D", true, false).size()
		print("[logi-probe] %-9s %-5s %s meshes=%d" % [
			str(item["role"]), str(item["kind"]), "PASS" if ok else "FAIL", meshes])
		if not ok or meshes <= 0:
			_fails += 1
		var label := Label3D.new()
		label.text = str(item["label"])
		label.font_size = 56
		label.pixel_size = 0.007
		label.outline_size = 10
		label.modulate = Color(0.94, 0.92, 0.84)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.position = root.position + Vector3(0.0, 0.35, 3.2)
		add_child(label)
	var cam := Camera3D.new()
	# 正交等距视角把三排九件一次收全，逐件比较时不会被透视遮住。
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 26.0
	cam.position = Vector3(0.0, 21.0, 19.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.0, -4.0))
	print("[logi-probe] total=%d fails=%d" % [ITEMS.size(), _fails])


func _build_environment() -> void:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(34.0, 32.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.12, 0.13, 0.14)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.position = Vector3(0.0, 0.0, -7.0)
	add_child(ground)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.055, 0.065, 0.075)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.38, 0.42, 0.47)
	e.ambient_light_energy = 0.85
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
