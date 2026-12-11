extends Node3D
## F-23 / F-33 截图工具：士兵与玩家部位命中盒可视化 / 部位伤害数字实拍。
## 用法（真窗口，不要 headless）：
##   godot --path <proj> res://games/duckov/tools/f23_shot.tscn          （部位盒总览）
##   godot --path <proj> res://games/duckov/tools/f23_damage_shot.tscn   （伤害数字）
##   godot --path <proj> res://games/duckov/tools/f33_player_boxes_shot.tscn （玩家盒）
## 运行 ~0.4 s 后把画面存到 tools/f23_boxes.png / f23_damage.png 再退出。

@export var mode := 0  ## 0 = 士兵部位盒，1 = 伤害数字，2 = 玩家部位盒（F-33）

const SOLDIER := preload("res://games/duckov/scripts/ai/ai_soldier.gd")
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")

var _frames := 0
var _saved := false


func _ready() -> void:
	_env()
	if mode == 2:
		_player_boxes()
	else:
		var s = SOLDIER.new()
		add_child(s)
		s.set_physics_process(false)
		_hide_fake_ao(s)
		if mode == 0:
			_part_meshes()
			_part_labels()
		else:
			_damage_numbers()
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(Vector3(2.3, 1.4, 2.7), Vector3(0.0, 0.78, 0.0))
	cam.fov = 38.0
	cam.current = true


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 8 and not _saved:
		_saved = true
		var img := get_viewport().get_texture().get_image()
		var path := "res://games/duckov/tools/f23_boxes.png"
		if mode == 1:
			path = "res://games/duckov/tools/f23_damage.png"
		elif mode == 2:
			path = "res://games/duckov/tools/f33_player_boxes.png"
		img.save_png(ProjectSettings.globalize_path(path))
		print("[f23-shot] saved %s" % path)
	if _frames >= 12:
		get_tree().quit()


## 从真实 player.tscn 读出五块命中盒，按各自形状画半透明网格，
## 让"命中盒和鸭子模型对齐"这件事能直接肉眼看出来。
func _player_boxes() -> void:
	var p := PLAYER_SCENE.instantiate() as Node3D
	add_child(p)
	p.set_physics_process(false)
	p.set_process(false)
	var sil := p.get_node_or_null("Silhouette")
	if sil != null:
		sil.set("enabled", false)
	var root := p.get_node_or_null("HitBoxRoot") as Node3D
	if root == null:
		return
	var colors := {
		"head": Color(1.0, 0.3, 0.3), "chest": Color(1.0, 0.6, 0.2),
		"abdomen": Color(1.0, 0.9, 0.3), "wing": Color(0.3, 0.85, 1.0),
	}
	var part := ""
	for hb in root.get_children():
		var body := hb as StaticBody3D
		if body == null or body.get_child_count() == 0:
			continue
		part = String(body.get_meta(&"part", ""))
		var cs := body.get_child(0) as CollisionShape3D
		if cs == null or cs.shape == null:
			continue
		var mesh: Mesh = null
		if cs.shape is CapsuleShape3D:
			var cm := CapsuleMesh.new()
			cm.radius = (cs.shape as CapsuleShape3D).radius
			cm.height = (cs.shape as CapsuleShape3D).height
			mesh = cm
		elif cs.shape is BoxShape3D:
			var bm := BoxMesh.new()
			bm.size = (cs.shape as BoxShape3D).size
			mesh = bm
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.transform = root.global_transform * cs.transform
		var alpha := 0.22 if part == "wing" else 0.42
		mi.material_override = _mat(colors.get(part, Color.WHITE), alpha, true)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	_player_labels()


## 标签挪到模型两侧，避免压在鸭子身上看不清部位边界。
func _player_labels() -> void:
	_tag("头部 ×2.4", Vector3(-1.25, 1.62, 0.0), Color(1.0, 0.45, 0.4))
	_tag("胸腔 ×1.25", Vector3(-1.25, 1.05, 0.0), Color(1.0, 0.7, 0.3))
	_tag("腹部 ×1.0", Vector3(-1.25, 0.48, 0.0), Color(1.0, 0.95, 0.4))
	_tag("翅膀 ×0.6", Vector3(1.25, 1.05, 0.0), Color(0.45, 0.9, 1.0))
	_tag("玩家 F-33 分部位命中盒", Vector3(0.0, 1.88, 0.0), Color(1.0, 1.0, 1.0))


## 鸭子 FBX 自带一捆 FakeAO_* 假阴影面片，正式场景贴着地表当接触阴影；
## 截图工具是纯色地台，留着它们会糊成一地黑斑，这里整组隐藏。
func _hide_fake_ao(n: Node) -> void:
	for c in n.get_children():
		if c.name.begins_with("FakeAO"):
			c.visible = false
		_hide_fake_ao(c)


func _env() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	sun.light_energy = 1.2
	sun.shadow_enabled = false
	add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	# 纯色背景：项目默认环境带体积云（贴图缺失会往地面投黑斑），这里整段绕开
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.62, 0.7)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.72, 0.75)
	env.ambient_light_energy = 0.9
	we.environment = env
	add_child(we)
	var ground := MeshInstance3D.new()
	var gm := PlaneMesh.new()
	gm.size = Vector2(14.0, 14.0)
	ground.mesh = gm
	ground.material_override = _mat(Color(0.4, 0.44, 0.38), 1.0, false)
	add_child(ground)


func _part_meshes() -> void:
	_zone(_capsule_mesh(0.25, 0.5), Vector3(0.0, 1.27, 0.0), Color(1.0, 0.3, 0.3))
	_zone(_capsule_mesh(0.4, 0.5), Vector3(0.0, 0.77, 0.0), Color(1.0, 0.6, 0.2))
	_zone(_capsule_mesh(0.38, 0.5), Vector3(0.0, 0.27, 0.0), Color(1.0, 0.9, 0.3))
	var wing := BoxMesh.new()
	wing.size = Vector3(0.1, 0.4, 0.6)
	_zone(wing, Vector3(-0.45, 0.77, 0.0), Color(0.3, 0.85, 1.0))
	_zone(wing, Vector3(0.45, 0.77, 0.0), Color(0.3, 0.85, 1.0))


func _capsule_mesh(radius: float, height: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = radius
	c.height = height
	return c


func _zone(mesh: Mesh, pos: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = _mat(color, 0.42, true)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _part_labels() -> void:
	_tag("头部 ×2.4", Vector3(0.0, 1.68, 0.0), Color(1.0, 0.45, 0.4))
	_tag("胸腔 ×1.25", Vector3(0.78, 1.02, 0.3), Color(1.0, 0.7, 0.3))
	_tag("腹部 ×1.0", Vector3(0.76, 0.42, 0.3), Color(1.0, 0.95, 0.4))
	_tag("翅膀 ×0.6", Vector3(0.84, 1.14, -0.2), Color(0.45, 0.9, 1.0))


func _tag(text: String, pos: Vector3, color: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = 40
	l.pixel_size = 0.0035
	l.modulate = color
	l.outline_size = 10
	add_child(l)


func _damage_numbers() -> void:
	# 真实结算值：基础 20 × PART_MULT（取整数免得飘字四舍五入），游戏同款 CombatFX 飘字
	CombatFX.damage_number(Vector3(0.0, 1.28, 0.0), 48.0, false, true)
	CombatFX.damage_number(Vector3(0.42, 0.6, 0.2), 25.0, false, false)
	CombatFX.damage_number(Vector3(-0.42, 0.5, 0.1), 20.0, false, false)
	CombatFX.damage_number(Vector3(0.6, 1.05, -0.1), 12.0, false, false)
	_tag("头 48 / 胸 25 / 躯干 20 / 翅 12（基础 20）",
		Vector3(0.0, 1.82, 0.0), Color(1.0, 1.0, 1.0))


func _mat(color: Color, alpha: float, unshaded: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m
