extends Node3D
## 琥珀标命中：原画只供形状，落点、纵深、光照和消散在场景中完成。
const Fx := preload("res://games/duckov/scripts/fx/fx_lib.gd")
const Plume := preload("res://games/duckov/scripts/fx/amber_plume.gdshader")
const Brushes := preload("res://games/duckov/data/visuals/amber_impact/brushes.res")
const LIFETIME := 1.32
const ENDS := [0.125, 0.39, LIFETIME, 0.92, 0.67, 0.70, 0.44]
const LABELS := ["Ignition", "Fire", "Smoke", "GroundDust", "Cinders", "Contact", "Jets"]
const ORDER := [2, 1, -1, 0, 2, -2, -1]
static var _meshes: Dictionary = {}
var age := 0.0
var rate := 1.0
var ground := false
var _layers: Array[MultiMeshInstance3D] = []
var _light: OmniLight3D

static func _batch(count: int) -> MultiMesh:
	if _meshes.has(count):
		return _meshes[count]
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	mm.instance_count = count
	for i in count:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
	# The shader displaces individual cards from the hit in world space.
	mm.custom_aabb = AABB(Vector3(-7,-5,-7),Vector3(14,12,14))
	_meshes[count] = mm
	return mm

func setup(on_ground: bool, span: float) -> void:
	ground = on_ground
	name = "AmberGround" if ground else "AmberAir"
	add_to_group(&"amber_impact")
	var low := Fx.quality() == "low"
	var smoke := bool(Fx.param("smoke",true))
	var sparks := clampi(int(Fx.param("sparks",6)),2,10)
	var counts := [1, (3 if low else 5), (5 if smoke else 0),
		((3 if low else 6) if ground else 0), (mini(sparks,3) if low else sparks),
		(1 if ground else 0), (4 if smoke else 0)]
	var variant := Fx.randf_range(1.0,40.0)
	_layers.resize(LABELS.size())
	for i in LABELS.size():
		var count: int = counts[i]
		if count == 0: continue
		var mat := ShaderMaterial.new()
		mat.shader = Plume
		mat.render_priority = ORDER[i]
		mat.set_shader_parameter("brushes",Brushes)
		mat.set_shader_parameter("family",i)
		mat.set_shader_parameter("grounded",ground)
		mat.set_shader_parameter("span",span)
		mat.set_shader_parameter("variant",variant)
		mat.set_shader_parameter("amount",float(count))
		var layer := MultiMeshInstance3D.new()
		layer.name = LABELS[i]
		layer.multimesh = _batch(count)
		layer.material_override = mat
		layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(layer)
		_layers[i] = layer
	if Fx.param("light",true):
		_light = OmniLight3D.new()
		_light.position.y = 0.65 if ground else 0.0
		_light.light_color = Color("ffc57c")
		_light.omni_range = span * 0.84
		_light.light_energy = 2.7
		_light.shadow_enabled = false
		add_child(_light)

func _process(dt: float) -> void:
	age += dt * rate
	if age >= LIFETIME:
		queue_free()
		return
	for i in _layers.size():
		var layer := _layers[i]
		if layer == null or not layer.visible: continue
		if age >= float(ENDS[i]):
			layer.hide()
		else:
			(layer.material_override as ShaderMaterial).set_shader_parameter("clock",age)
	if _light != null and _light.visible:
		_light.light_energy = 2.7 * pow(maxf(0.0,1.0-age/0.22),2.0)
		if age >= 0.22: _light.hide()

