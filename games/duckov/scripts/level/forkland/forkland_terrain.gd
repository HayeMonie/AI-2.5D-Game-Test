extends Node3D
## Native Forkland terrain. The signed height grid stays identical across peers.
## Cosmetic scatter follows only the local player; it never owns a collider.
const Ground := preload("res://games/duckov/scripts/level/forkland_mvp_ground.gd")
const HeightData := preload("res://games/duckov/scripts/terrain_height.gd")
const MaskData := preload("res://games/duckov/scripts/terrain_mask.gd")
const NoiseTable := preload("res://games/duckov/scripts/level/forkland/noise_table.gd")
const Leaf := preload("res://games/duckov/scripts/level/forkland/meadow.gd")
const Forms := preload("res://games/duckov/scripts/level/forkland/detail_forms.gd")
const SurfacePilot := preload("res://games/duckov/scripts/level/forkland/forkland_surface_pilot.gd")
const ScatterRules := preload("res://games/duckov/scripts/terrain_scatter_rules.gd")
const HEIGHT := preload("res://games/duckov/data/levels/forkland_terrain/baked/terrain_height.res")
const MASK := preload("res://games/duckov/data/levels/forkland_terrain/baked/terrain_mask.res")
const TILES := preload("res://games/duckov/data/levels/forkland_terrain/baked/terrain_tiles.tscn")
const SHADER := preload("res://games/duckov/data/levels/forkland_terrain/look/terrain_detail.gdshader")
const CORE := preload("res://games/duckov/data/levels/forkland_terrain/look/core_surface.res")
const GRASS := preload("res://games/duckov/data/levels/forkland_terrain/look/grass.gdshader")
const STONE := preload("res://games/duckov/data/levels/forkland_terrain/look/stone.gdshader")
const LOOK := "res://games/duckov/data/levels/forkland_terrain/look/"
const ANCHORS := preload("res://games/duckov/data/levels/forkland_terrain/anchor_instances.tres")
const LOCAL_SURFACES := {
	"u_detail": "grain", "u_marks": "lanes", "core_marks": "core_marks", "anchor_mask": "anchor_style_mask",
	"anchor_marks": "anchor_marks", "u_surface_ink": "anchor_surface_ink", "biomes": "biomes",
	"mineral_ink": "mineral_ink", "atlas": "atlas",
}
const WORLD_RECT := Rect2(-1024, -1024, 2048, 2048)

var grids: Array[PackedFloat32Array] = []
var masks: Array[Image] = []
var body_col: CollisionShape3D
var draw_tiles: Node3D
var surface_mat: ShaderMaterial
var ground := Ground.new()
var _pilot := SurfacePilot.new()
var data: HeightData
var _biomes: Image
var _meadow: Node3D
var _meshes: Array[Mesh] = []
var _materials: Array[Material] = []
var _last_cell := Vector2i(-99999, -99999)

func build(sites: Array, streets: Array) -> bool:
	var h := HEIGHT as HeightData
	var m := MASK as MaskData
	grids.append(h.heights)
	masks.append(m.image)
	var body := StaticBody3D.new()
	body.name = "Heightfield"
	body_col = CollisionShape3D.new()
	var shape := HeightMapShape3D.new()
	shape.map_width = h.width
	shape.map_depth = h.depth
	shape.map_data = h.heights
	body_col.shape = shape
	body_col.scale = Vector3(h.cell_size, 1, h.cell_size)
	body_col.position = Vector3(h.world_rect.get_center().x, 0, h.world_rect.get_center().y)
	body.add_child(body_col)
	add_child(body)

	surface_mat = ShaderMaterial.new()
	surface_mat.shader = SHADER
	surface_mat.set_shader_parameter("u_mask_origin", h.world_rect.position)
	surface_mat.set_shader_parameter("u_mask_size", h.world_rect.size)
	draw_tiles = TILES.instantiate()
	add_child(draw_tiles)
	for tile: MeshInstance3D in draw_tiles.get_children():
		tile.material_override = surface_mat
	if not ground.setup(self, sites, streets, CORE, _pilot.offsets(Ground.HALF_WORLD, Ground.CELL, Ground.GRID)):
		return false
	data = HeightData.new(h.world_rect, h.cell_size, ground.heights, h.width, h.depth)
	data.anti_diagonal = true
	_pilot.install_outcrops(self)
	if DisplayServer.get_name() == "headless":
		return true
	var noise := NoiseTable.new()._noise()
	surface_mat.set_shader_parameter("u_noise", noise)
	for param: String in LOCAL_SURFACES:
		var image := load(LOOK + str(LOCAL_SURFACES[param]) + ".res") as Image
		if image == null or image.is_empty():
			return false
		if param == "biomes":
			_biomes = image
		var mipped := image.duplicate() as Image
		mipped.generate_mipmaps()
		surface_mat.set_shader_parameter(param, ImageTexture.create_from_image(mipped))
	_meshes.assign([Leaf.build(), _stone_mesh(), Forms.form(0), Forms.form(1)])
	var grass := ShaderMaterial.new()
	grass.shader = GRASS
	var stone := ShaderMaterial.new()
	stone.shader = STONE
	_materials.assign([grass, stone, null, null])
	_meadow = Node3D.new()
	_meadow.name = "LocalGroundDetail"
	add_child(_meadow)
	_build_anchor_detail()
	return _pilot.setup(self, surface_mat, noise)

func height_at(x: float, z: float) -> float:
	return ht(grids[0], x, z) if not grids.is_empty() else 0.0

func weight_at(x: float, z: float) -> Color:
	var p := Vector2(x, z) - WORLD_RECT.position
	var cell := Vector2i(p.round())
	if masks.is_empty() or not Rect2i(Vector2i.ZERO, masks[0].get_size()).has_point(cell):
		return Color(0, 0, 0, 0)
	return masks[0].get_pixelv(cell)

func ht(samples: PackedFloat32Array, x: float, z: float) -> float:
	var u := clampf((x - WORLD_RECT.position.x) / Ground.CELL, 0, Ground.GRID - 1)
	var v := clampf((z - WORLD_RECT.position.y) / Ground.CELL, 0, Ground.GRID - 1)
	var i := mini(floori(u), Ground.GRID - 2)
	var j := mini(floori(v), Ground.GRID - 2)
	var fx := u - i
	var fz := v - j
	var a := samples[j * Ground.GRID + i]
	var b := samples[j * Ground.GRID + i + 1]
	var c := samples[(j + 1) * Ground.GRID + i]
	var d := samples[(j + 1) * Ground.GRID + i + 1]
	if fx + fz <= 1.0:
		return a + (b - a) * fx + (c - a) * fz
	return d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)

func scatter(near: Vector3) -> void:
	if _meadow == null:
		return
	var cell := Vector2i(floori(near.x / 16.0), floori(near.z / 16.0))
	if cell == _last_cell:
		return
	_last_cell = cell
	for child in _meadow.get_children():
		_meadow.remove_child(child)
		child.queue_free()
	for kind in 4:
		var transforms: Array[Transform3D] = []
		var colors: Array[Color] = []
		for j in range(cell.y - 1, cell.y + 2):
			for i in range(cell.x - 1, cell.x + 2):
				var rng := RandomNumberGenerator.new()
				rng.seed = absi(hash(Vector3i(i, j, kind)))
				for attempt in [260, 12, 43, 110][kind]:
					var x := i * 16.0 + rng.randf() * 16.0
					var z := j * 16.0 + rng.randf() * 16.0
					var radius := maxf(absf(x), absf(z))
					if radius <= 32.0 or radius >= 1024.0:
						continue
					var mask := weight_at(x, z)
					if kind == 0 and not ScatterRules.pass_grass(mask):
						continue
					if kind == 1 and not ScatterRules.pass_stone(mask, rng.randf()):
						continue
					if kind >= 2:
						if radius <= 256.0 or not ScatterRules.pass_common(mask):
							continue
						var bio := _biomes.get_pixel(roundi(x + 1024.0), roundi(z + 1024.0))
						if kind == 2 and (mask.b > 0.73 or rng.randf() > bio.r * bio.r * 1.3):
							continue
						if kind == 3 and (mask.b < 0.22 or rng.randf() > bio.g * bio.g):
							continue
					var s := rng.randf_range(0.65, 1.18)
					var b := Basis(Vector3.UP, rng.randf() * TAU).scaled_local(Vector3(s, s * rng.randf_range(0.64, 1.16), s))
					var g := rng.randf_range(0.82, 1.13)
					# Keep the other cells' original RNG sequence across the blend.
					if _pilot.replaces_scatter(Vector2(x, z), float(absi(hash(Vector2(x, z))) % 65536) / 65536.0):
						continue
					transforms.append(Transform3D(b, Vector3(x, height_at(x, z) - 0.036, z)))
					colors.append(Color(g * 1.02, g, g * 0.9))
		_scatter_mesh(_meadow, kind, transforms, colors)

func _build_anchor_detail() -> void:
	for kind in 2:
		var transforms: Array[Transform3D] = []
		var colors: Array[Color] = []
		for p: Array in ANCHORS.data:
			if int(p[0]) != kind:
				continue
			transforms.append(Transform3D(Basis(Vector3.UP, p[3]).scaled_local(Vector3(p[4], p[5], p[6])),
				Vector3(p[1], p[10], p[2])))
			colors.append(Color(p[7], p[8], p[9]))
		_scatter_mesh(self, kind, transforms, colors)

func _scatter_mesh(parent: Node3D, kind: int, transforms: Array[Transform3D], colors: Array[Color]) -> void:
	if transforms.is_empty():
		return
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = _meshes[kind]
	mesh.instance_count = transforms.size()
	for i in transforms.size():
		mesh.set_instance_transform(i, transforms[i])
		mesh.set_instance_color(i, colors[i])
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = mesh
	instance.material_override = _materials[kind]
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)

func _stone_mesh() -> ArrayMesh:
	var stone := SphereMesh.new()
	stone.radius = 0.22
	stone.height = 0.44
	stone.radial_segments = 5
	stone.rings = 3
	var arrays := stone.surface_get_arrays(0)
	var colors := PackedColorArray()
	colors.resize((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	colors.fill(Color.WHITE)
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
