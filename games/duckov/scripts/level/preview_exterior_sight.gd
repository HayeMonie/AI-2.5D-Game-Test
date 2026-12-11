extends RefCounted
## Outside only: a camera aperture through the actual building occluding the avatar.
## Meshes without collision (roof skins, trim, signs) must participate. Bodies stay live.

const WINDOW := preload("res://games/duckov/scripts/level/preview_exterior_window.gdshader")
const RADIUS := 2.25
const SAMPLE_PERIOD := .06
var exclusions: Array[RID] = []
var _sites: Array[Site] = []
var _triangles := {}
var _shaders := {}
var _timer := 0.0
var _last_sample := Vector3.INF

class Site:
	var root: Node3D
	var bounds: AABB
	var rooms: Array[Rect2] = []
	var meshes: Array[MeshInstance3D] = []
	var rows: Array[MultiMeshInstance3D] = []
	var bodies: Array[RID] = []
	var ready := false
	var blocked := false
	var radius := 0.0
	var slots: Array[Dictionary] = []
	var materials := {}
	var active_materials := {}
	var row_meshes := {}
	var active_rows: Array[Dictionary] = []
	var last_focus := Vector3.INF
	var last_eye := Vector3.INF
	var last_uniform := Vector4.INF
	var last_edge := Vector4.INF
	var last_camera := Vector3.INF

	func _init(building: Node3D) -> void:
		root = building
		var size: Vector3 = root.get_meta(&"preview_size", Vector3(8, 5, 8))
		bounds = root.global_transform * AABB(Vector3(-size.x*.5, 0, -size.z*.5), size).grow(.7)
		if root.has_meta(&"zone_rect"):
			rooms.append(root.get_meta(&"zone_rect"))
		for zone: Dictionary in root.get_meta(&"batch_interior_zones", {}).values():
			if zone.get("kind", "room") == "room":
				for rect: Rect2 in zone.rects:
					rooms.append(rect)
		if rooms.is_empty():
			rooms.append(Rect2(-Vector2(size.x,size.z)*.5, Vector2(size.x,size.z)))

	func build() -> void:
		if ready: return
		ready = true
		for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			if mesh.mesh != null:
				meshes.append(mesh)
		for row: MultiMeshInstance3D in root.find_children("*","MultiMeshInstance3D",true,false):
			rows.append(row)
		for body: PhysicsBody3D in root.find_children("*", "PhysicsBody3D", true, false):
			bodies.append(body.get_rid())

	func edge(feet: Vector3) -> Vector4:
		var local := root.to_local(feet)
		var p := Vector2(local.x, local.z)
		var nearest := Vector2.ZERO
		var best := INF
		for room in rooms:
			var q := p.clamp(room.position, room.end)
			var dist := p.distance_squared_to(q)
			if dist < best:
				best = dist
				nearest = q
		var q := root.to_global(Vector3(nearest.x,local.y,nearest.y))
		var n := Vector2(feet.x-q.x,feet.z-q.z).normalized()
		return Vector4(n.x,n.y,q.x,q.z)

	func restore() -> void:
		for slot in slots:
			var mesh: MeshInstance3D = slot.mesh
			if slot.i < 0:
				if mesh.material_override == slot.window:
					mesh.material_override = slot.prior
			elif mesh.get_surface_override_material(slot.i) == slot.window:
				mesh.set_surface_override_material(slot.i, slot.prior)
		slots.clear()
		for slot in active_rows:
			if slot.node.multimesh == slot.copy:
				slot.node.multimesh = slot.prior
		active_rows.clear()
		active_materials.clear()
		last_focus = Vector3.INF
		last_uniform = Vector4.INF
		last_edge = Vector4.INF
		last_camera = Vector3.INF

func register(building: Node3D) -> void:
	if building.has_meta(&"batch_interior_zones") or building.has_meta(&"zone_rect"):
		_sites.append(Site.new(building))

## Before a teleport, view change, or crossing a room boundary, hand original
## materials back to the indoor roof/wall system before it samples or copies them.
func prepare(feet: Vector3, playing: bool, snap: bool) -> void:
	for site in _sites:
		if site.radius <= 0: continue
		var p := site.root.to_local(feet)
		var inside := false
		for r in site.rooms:
			if r.has_point(Vector2(p.x,p.z)):
				inside = true
				break
		if inside or snap or not playing:
			site.restore()
			site.radius = 0
			site.blocked = false
			_timer = 0.0

func _hits(site: Site, camera: Camera3D, feet: Vector3) -> bool:
	var view := camera.get_camera_transform()
	var parallel := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var points := PackedVector3Array([feet + Vector3.UP*.88, feet + Vector3.UP*1.52, feet + Vector3.UP*.20])
	for mesh in site.meshes:
		if not mesh.is_visible_in_tree(): continue
		var inverse := mesh.global_transform.affine_inverse()
		var eye := inverse * view.origin
		var shape := mesh.get_aabb()
		for point in points:
			var end := inverse * point
			var start := end + inverse.basis * view.basis.z * camera.far if parallel else eye
			if shape.intersects_segment(start, end) == null: continue
			if not _triangles.has(mesh.mesh):
				_triangles[mesh.mesh] = mesh.mesh.generate_triangle_mesh()
			var triangles: TriangleMesh = _triangles[mesh.mesh]
			if triangles != null and not triangles.intersect_segment(start,end).is_empty():
				return true
	return false

func _window(site: Site, source: BaseMaterial3D) -> ShaderMaterial:
	if site.materials.has(source):
		site.active_materials[site.materials[source]] = true
		return site.materials[source]
	# Exterior GLBs use opaque/alpha-cut base colour with PBR roughness and metal.
	# Preserve sidedness and alpha cutouts on both sides of the aperture.
	var mode := Vector2i(source.cull_mode, source.transparency)
	if not _shaders.has(mode):
		var shader := Shader.new()
		var code := WINDOW.code.replace("cull_back", ["cull_back","cull_front","cull_disabled"][mode.x])
		if mode.y != BaseMaterial3D.TRANSPARENCY_DISABLED:
			code = code.replace("ROUGHNESS = rough;", "ALPHA = base.a;\n\tROUGHNESS = rough;")
			if mode.y == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
				code = code.replace("ALPHA = base.a;", "ALPHA = base.a; ALPHA_SCISSOR_THRESHOLD = .5;")
		shader.code = code
		_shaders[mode] = shader
	var mat := ShaderMaterial.new()
	mat.shader = _shaders[mode]
	mat.set_shader_parameter("base_map", source.albedo_texture)
	mat.set_shader_parameter("tint", source.albedo_color)
	mat.set_shader_parameter("tex_scale", Vector2(source.uv1_scale.x,source.uv1_scale.y))
	mat.set_shader_parameter("tex_offset", Vector2(source.uv1_offset.x,source.uv1_offset.y))
	mat.set_shader_parameter("rough",source.roughness)
	mat.set_shader_parameter("metal",source.metallic)
	mat.set_shader_parameter("vertex_tint",source.vertex_color_use_as_albedo)
	site.materials[source] = mat
	site.active_materials[mat] = true
	return mat

func _apply(site: Site, eye: Vector3, focus: Vector3) -> void:
	site.last_focus = focus
	site.last_eye = eye
	for mesh in site.meshes:
		# A metre of slack permits small view changes without touching any renderer
		# state. Most of a building's props never need a material override.
		var bounds := mesh.global_transform * mesh.get_aabb()
		if bounds.grow(RADIUS+1.2).intersects_segment(eye,focus) == null: continue
		if mesh.material_override != null:
			var source := mesh.material_override as BaseMaterial3D
			if source != null:
				var mat := _window(site, source)
				site.slots.append({"mesh":mesh, "i":-1, "prior":source, "window":mat})
				mesh.material_override = mat
			continue
		for i in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(i) as BaseMaterial3D
			if source != null:
				var mat := _window(site,source)
				site.slots.append({"mesh":mesh,"i":i,"prior":mesh.get_surface_override_material(i),"window":mat})
				mesh.set_surface_override_material(i,mat)
	# SHOP01 stocks products in MultiMeshes. Keep stock masks, colours, and instance
	# transforms intact, and never edit the source mesh shared by other shop rows.
	for row in site.rows:
		var mm := row.multimesh
		if mm == null or not mm.mesh is ArrayMesh: continue
		var bounds := row.global_transform * row.get_aabb()
		if bounds.grow(RADIUS+1.2).intersects_segment(eye,focus) == null: continue
		if not site.row_meshes.has(mm.mesh):
			var model := mm.mesh.duplicate(false) as ArrayMesh
			for i in model.get_surface_count():
				var src := mm.mesh.surface_get_material(i) as BaseMaterial3D
				if src != null: model.surface_set_material(i, _window(site,src))
			site.row_meshes[mm.mesh] = model
		var view_model: ArrayMesh = site.row_meshes[mm.mesh]
		for i in view_model.get_surface_count():
			var mat := view_model.surface_get_material(i) as ShaderMaterial
			if mat != null: site.active_materials[mat] = true
		var copy := mm.duplicate(false) as MultiMesh
		copy.mesh = view_model
		site.active_rows.append({"node":row,"prior":mm,"copy":copy})
		row.multimesh = copy

func update(feet: Vector3, camera: Camera3D, occupied: Node3D, playing: bool, dt: float, snap: bool) -> void:
	exclusions.clear()
	_timer -= dt
	var sample := _timer <= 0.0 or snap or _last_sample.distance_squared_to(feet) > .5
	if sample:
		_timer = SAMPLE_PERIOD
		_last_sample = feet
	var view := camera.get_camera_transform()
	var focus := feet + Vector3.UP*.8
	var eye := view.origin if camera.projection != Camera3D.PROJECTION_ORTHOGONAL else focus + view.basis.z * camera.far
	for site in _sites:
		if not playing or occupied != null or (site.radius == 0 and not sample):
			if site.radius > 0:
				site.restore()
				site.radius = 0
			site.blocked = false
			continue
		if sample:
			site.blocked = false
			if site.bounds.intersects_segment(eye,focus) != null and not camera.is_position_behind(focus):
				site.build()
				site.blocked = _hits(site, camera, feet)
		if not site.blocked and site.radius == 0: continue
		var target := RADIUS if site.blocked else 0.0
		site.radius = target if snap else move_toward(site.radius, target, dt * (22.0 if site.blocked else 15.0))
		if site.radius == 0:
			site.restore()
			continue
		if site.last_focus.distance_squared_to(focus) > .81 or site.last_eye.distance_squared_to(eye) > 1.44:
			site.restore()
			_apply(site,eye,focus)
		var edge := site.edge(feet)
		var pose := Vector4(focus.x,focus.y,focus.z,site.radius)
		if pose != site.last_uniform or edge != site.last_edge or view.origin != site.last_camera:
			for mat: ShaderMaterial in site.active_materials:
				if view.origin != site.last_camera: mat.set_shader_parameter("eye",view.origin)
				if pose != site.last_uniform: mat.set_shader_parameter("focus_radius",pose)
				if edge != site.last_edge: mat.set_shader_parameter("street_edge",edge)
			site.last_uniform = pose
			site.last_edge = edge
			site.last_camera = view.origin
		if site.radius > .65:
			exclusions.append_array(site.bodies)
