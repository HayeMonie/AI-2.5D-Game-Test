extends Node3D
## 六把模块枪的整枪展示：直接从 GunBuild 出厂件拼出机匣 + 全部部件，
## 用正交相机拍一张侧视图，用来肉眼检查“枪身是不是残的”。
## 用法:
##   godot --path . --resolution 1600x900 res://games/duckov/tools/modular_arsenal.tscn

const OUT := "res://games/duckov/tools/_out_modular_arsenal.png"
const GUNS := ["m4", "m16", "adar", "ak47", "ak103", "ak74u"]
const WARMUP := 24

var _frames := 0
var _camera: Camera3D = null
var _root: Node3D = null
var _guns: Array[Node3D] = []


func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.115, 0.125, 0.145)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.80, 0.85, 0.92)
	e.ambient_light_energy = 1.85
	env.environment = e
	add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-26.0, 62.0, 0.0)
	key.light_energy = 2.6
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-16.0, -118.0, 0.0)
	fill.light_energy = 1.4
	fill.light_color = Color(0.72, 0.82, 1.0)
	add_child(fill)
	_root = Node3D.new()
	add_child(_root)
	_build_guns()
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 1.95
	_camera.near = 0.01
	_camera.far = 20.0
	_camera.position = Vector3(3.0, 0.0, 0.0)
	add_child(_camera)
	_camera.look_at(Vector3.ZERO, Vector3.UP)
	_camera.current = true


func _build_guns() -> void:
	WeaponRegistry.ensure_loaded()
	var y := 0.0
	for id in GUNS:
		var data := WeaponRegistry.weapon_by_id(id)
		if data == null:
			continue
		var holder := Node3D.new()
		holder.name = id
		holder.position = Vector3(0.0, y, 0.0)
		_root.add_child(holder)
		_guns.append(holder)
		var build := GunBuild.new(data)
		var receiver := MeshInstance3D.new()
		receiver.name = "Receiver"
		receiver.mesh = data.weapon_mesh
		receiver.material_override = _metal(Color(0.20, 0.21, 0.24))
		holder.add_child(receiver)
		for node in build.assembly.ordered_nodes():
			var att := build.get_node_part(node.id)
			if att == null or att.mesh == null:
				continue
			var mi := MeshInstance3D.new()
			mi.name = "%s_%s" % [node.id, att.id]
			mi.mesh = att.mesh
			mi.transform = build.get_part_transform(node.id)
			mi.material_override = _metal(att.icon_color)
			holder.add_child(mi)
		y -= 0.315
	_root.position.y = 0.78


func _metal(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c.lightened(0.42)
	var warm := c.r > c.g + 0.05
	m.metallic = 0.12 if warm else 0.6
	m.roughness = 0.72 if warm else 0.42
	# 对照图只关心轮廓和部件分界，用无光照材质保证侧视时不会一边黑掉。
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == WARMUP:
		var img := get_viewport().get_texture().get_image()
		print("[arsenal] save=%d path=%s" % [img.save_png(OUT), OUT])
		print("[arsenal] guns=%d" % _guns.size())
		get_tree().quit(0)
