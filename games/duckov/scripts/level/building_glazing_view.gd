extends RefCounted
## Render only authored clear panes; leave leaf, sill, frame and physical collision alone.
const Optics := preload("res://games/duckov/scripts/level/building_glazing.gd")
const Sight := preload("res://games/duckov/scripts/level/building_facing_sight.gd")
const PANE := preload("res://games/duckov/scripts/level/building_glazing_view.gdshader")

class Pane:
	var node: MeshInstance3D
	var index: int
	var original: Material
	var optical := ShaderMaterial.new()

	func _init(visual: MeshInstance3D, surface: int, src: BaseMaterial3D) -> void:
		node=visual
		index=surface
		original=node.get_surface_override_material(index)
		optical.shader=PANE
		optical.set_shader_parameter("albedo_map",src.albedo_texture)
		optical.set_shader_parameter("tint",src.albedo_color)
		optical.set_shader_parameter("vertex_color",src.vertex_color_use_as_albedo)
		optical.set_shader_parameter("uv_scale",Vector2(src.uv1_scale.x,src.uv1_scale.y))
		optical.set_shader_parameter("uv_offset",Vector2(src.uv1_offset.x,src.uv1_offset.y))
		optical.set_shader_parameter("rough",src.roughness)
		optical.set_shader_parameter("metal",src.metallic)

	func restore() -> void:
		if node.get_surface_override_material(index)==optical:
			node.set_surface_override_material(index,original)

var _panes := {}
var _active: Node3D

func register(site: Node3D, roots: Array) -> void:
	var panes: Array[Pane] = []
	for branch: Node in roots:
		if branch == null: continue
		for visual: MeshInstance3D in branch.find_children("*","MeshInstance3D",true,false):
			if visual.mesh == null: continue
			for i in visual.mesh.get_surface_count():
				if not Optics.is_clear(visual,i): continue
				var src := visual.get_active_material(i) as BaseMaterial3D
				if src != null: panes.append(Pane.new(visual,i,src))
	_panes[site]=panes

func update(site: Node3D, sight: Sight) -> void:
	if sight == null: site=null
	if _active!=site:
		if _active!=null:
			for pane: Pane in _panes.get(_active,[]): pane.restore()
		_active=site
	if _active==null: return
	for pane: Pane in _panes.get(_active,[]):
		var current:=pane.node.get_surface_override_material(pane.index)
		# A fading wall/roof owns its override until restored. Do not reinstate someone
		# else's transient material when returning to the street or inspection mode.
		if current!=pane.original and current!=pane.optical: continue
		if current!=pane.optical: pane.node.set_surface_override_material(pane.index,pane.optical)
		pane.optical.set_shader_parameter("reach_map",sight.texture)
		pane.optical.set_shader_parameter("half_angle",Sight.HALF_ANGLE)
		pane.optical.set_shader_parameter("site_inverse",site.global_transform.affine_inverse())
		pane.optical.set_shader_parameter("eye_xz",sight.eye)
		pane.optical.set_shader_parameter("facing",sight.forward)
		pane.optical.set_shader_parameter("body_y",sight.floor_y+.88)
