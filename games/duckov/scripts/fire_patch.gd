class_name FirePatch
extends Node3D
## 燃烧弹落地后的持续火区：视觉、物理时间与周期火伤共用同一个寿命。

var radius := 4.0
var lifetime := 8.0
var damage_per_tick := 8.0
var source: Node = null
var _age := 0.0
var _tick := 0.0
var _mesh: MeshInstance3D = null
var _light: OmniLight3D = null


static func spawn(parent: Node, pos: Vector3, r: float, who: Node = null) -> FirePatch:
	if parent == null:
		return null
	var patch := FirePatch.new()
	patch.radius = maxf(r, 0.5)
	patch.source = who
	parent.add_child(patch)
	patch.global_position = pos + Vector3.UP * 0.08
	patch._build()
	return patch


func _build() -> void:
	add_to_group("fire_patch")
	_mesh = MeshInstance3D.new()
	var disk := CylinderMesh.new()
	disk.top_radius = radius
	disk.bottom_radius = radius
	disk.height = 0.12
	_mesh.mesh = disk
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.29, 0.055, 0.55)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.25, 0.03)
	mat.emission_energy = 2.0
	_mesh.material_override = mat
	add_child(_mesh)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.38, 0.12)
	_light.light_energy = 1.4
	_light.omni_range = radius * 2.0
	add_child(_light)


func _physics_process(delta: float) -> void:
	_age += delta
	var progress := clampf(_age / maxf(lifetime, 0.01), 0.0, 1.0)
	if _mesh != null:
		var mat := _mesh.material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color.a = 0.55 * (1.0 - smoothstep(0.70, 1.0, progress))
	if _light != null:
		_light.light_energy = 1.4 * (1.0 - progress)
	_tick -= delta
	if _tick <= 0.0:
		_tick += 0.5
		CombatFX.flame_puff(global_position + Vector3.UP * 0.25, Color(1.0, 0.4, 0.1))
		_damage_near()
	if _age >= lifetime:
		queue_free()


func _damage_near() -> void:
	if not NetService.simulates(get_tree()):
		return
	var visited := {}
	for group in ["player", "net_player", "ai_soldier", "rust_unit"]:
		for node in get_tree().get_nodes_in_group(group):
			var target := node as Node3D
			if target == null or visited.has(target) or not is_instance_valid(target):
				continue
			visited[target] = true
			var planar := Vector2(target.global_position.x - global_position.x,
				target.global_position.z - global_position.z).length()
			if planar > radius:
				continue
			if source != null and is_instance_valid(source) and target != source \
					and not FactionDefs.nodes_hostile(source, target):
				continue
			var info := DamageInfo.new()
			info.damage_value = damage_per_tick
			info.damage_point = target.global_position
			info.from_character = source if source != null and is_instance_valid(source) else null
			info.add_element(WeaponDefs.Element.FIRE, 1.0)
			if target is Player:
				var attrs := (target as Player).get_attributes()
				if attrs != null:
					attrs.take_damage(info)
			elif target.has_method("hurt"):
				target.call("hurt", info)
