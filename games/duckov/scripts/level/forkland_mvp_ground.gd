extends RefCounted
## One edited height array is used for both the existing HeightMapShape3D and the
## few mesh tiles affected by the old street. Work outside C0 stays in Build 01.
const HALF_WORLD := 1024
const GRID := 1025
const TILE := 128
const CELL := 2.0
const PAD_EDGE := 1.75
const PAD_BLEND := 3.4
const CORE_SURFACE := "res://forkland_character/art/core_surface.png"
const CORE_HALF := 256.0
const CORE_PIXELS_PER_METER := 4.0
const ROAD_FEATHER := 1.4

var field: Node3D
var heights: PackedFloat32Array
var changed := 0
var rebuilt_tiles := 0

static func xz(pair: Array) -> Vector2:
	return Vector2(float(pair[0]), float(pair[1]))

func ground_at(p: Vector2) -> float:
	return field.call("ht", heights, p.x, p.y)

func at(p: Vector2, lift: float = 0.03) -> Vector3:
	return Vector3(p.x, ground_at(p) + lift, p.y)

func setup(terrain: Node3D, sites: Array, streets: Array, core_surface: Image = null, height_offsets: Dictionary = {}) -> bool:
	field = terrain
	var grids: Array = field.get("grids")
	if grids.size() != 1:
		return false
	heights = grids[0]
	if heights.size() != GRID * GRID:
		return false
	var edits := {}
	for site: Dictionary in sites:
		_grade_site(site, edits)
	# Authored relief shares the mesh, collision and nav height samples. A
	# building's graded pad always wins if a future sample overlaps it.
	for index: int in height_offsets:
		if not edits.has(index):
			edits[index] = Vector2(0.0, heights[index] + float(height_offsets[index]))
	var dirty := {}
	for index: int in edits:
		var x := index % GRID
		@warning_ignore("integer_division")
		var z: int = index / GRID
		var record: Vector2 = edits[index]
		var blend := 1.0 - smoothstep(PAD_EDGE, PAD_EDGE + PAD_BLEND, record.x)
		var y := lerpf(heights[index], record.y, blend)
		if absf(y - heights[index]) < 0.002:
			continue
		heights[index] = y
		changed += 1
		# Normals and the common vertex rows are rebuilt on both sides of tile boundaries.
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var tile := Vector2i(floori(float(x + dx) / TILE), floori(float(z + dz) / TILE))
				if tile.x >= 0 and tile.x < 8 and tile.y >= 0 and tile.y < 8:
					dirty[tile] = true
	grids[0] = heights
	var collision: CollisionShape3D = field.get("body_col")
	var shape := collision.shape as HeightMapShape3D
	shape.map_data = heights
	var tiles: Node3D = field.get("draw_tiles")
	for key: Vector2i in dirty:
		var chunk := tiles.get_node("tile_%02d_%02d" % [key.x, key.y]) as MeshInstance3D
		_update_tile(chunk, key)
	return changed > 0 and tiles.get_child_count() == 64 and _paint(sites, streets, core_surface)

func _grade_site(site: Dictionary, edits: Dictionary) -> void:
	var center := xz(site.p)
	var half := Vector2(float(site.w), float(site.d)) * 0.5
	var extent := half.length() + PAD_EDGE + PAD_BLEND
	var yaw := deg_to_rad(float(site.yaw))
	var x0 := maxi(0, floori((center.x - extent + HALF_WORLD) / CELL))
	var x1 := mini(GRID - 1, ceili((center.x + extent + HALF_WORLD) / CELL))
	var z0 := maxi(0, floori((center.y - extent + HALF_WORLD) / CELL))
	var z1 := mini(GRID - 1, ceili((center.y + extent + HALF_WORLD) / CELL))
	for j in range(z0, z1 + 1):
		for i in range(x0, x1 + 1):
			var p := Vector2(i, j) * CELL - Vector2.ONE * HALF_WORLD
			if maxf(absf(p.x), absf(p.y)) <= 32.0:
				continue
			# Around the oriented footprint, lay a level pad with a soft edge in the shared terrain.
			var local := (p - center).rotated(yaw)
			var edge := (local.abs() - half).max(Vector2.ZERO).length()
			if edge >= PAD_EDGE + PAD_BLEND:
				continue
			var index := j * GRID + i
			if edits.has(index) and (edits[index] as Vector2).x <= edge:
				continue
			edits[index] = Vector2(edge, float(site.y) - 0.025)

func _update_tile(chunk: MeshInstance3D, at_tile: Vector2i) -> void:
	var arrays := chunk.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for j in TILE + 1:
		for i in TILE + 1:
			var x := at_tile.x * TILE + i
			var z := at_tile.y * TILE + j
			var l := maxi(x - 1, 0)
			var r := mini(x + 1, GRID - 1)
			var u := maxi(z - 1, 0)
			var d := mini(z + 1, GRID - 1)
			var v := j * (TILE + 1) + i
			vertices[v].y = heights[z * GRID + x]
			normals[v] = Vector3(
				(heights[z * GRID + l] - heights[z * GRID + r]) / (CELL * (r - l)), 1.0,
				(heights[u * GRID + x] - heights[d * GRID + x]) / (CELL * (d - u))
			).normalized()
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var rebuilt := ArrayMesh.new()
	rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	chunk.mesh = rebuilt
	rebuilt_tiles += 1

func _paint(sites: Array, streets: Array, core_surface: Image) -> bool:
	# The terrain shader replaces the world mask with this higher resolution
	# surface in the central 512 m. Stamp the same streets into both masks.
	var core := Image.load_from_file(CORE_SURFACE) if core_surface == null else core_surface.duplicate() as Image
	if core == null or core.get_size() != Vector2i(2048, 2048):
		return false
	var masks: Array = field.get("masks")
	var mask := masks[0].duplicate() as Image
	for site: Dictionary in sites:
		var center := xz(site.p)
		var yaw := deg_to_rad(float(site.yaw))
		var half := Vector2(float(site.w), float(site.d)) * 0.5
		var extent := half.length() + 1.6
		for z in range(floori(center.y - extent), ceili(center.y + extent) + 1):
			for x in range(floori(center.x - extent), ceili(center.x + extent) + 1):
				var outside := ((Vector2(x, z) - center).rotated(yaw).abs() - half).max(Vector2.ZERO).length()
				var weight := 1.0 - smoothstep(0.1, 1.6, outside)
				if weight > 0.0:
					_mark(mask, x, z, weight, false)
	for street: Array in streets:
		var points: Array = street[1]
		for i in points.size() - 1:
			var a := xz(points[i])
			var b := xz(points[i + 1])
			var width := float(street[0])
			_paint_strip(mask, a, b, width, true)
			_paint_core_road(core, a, b, width)
	for site: Dictionary in sites:
		_paint_strip(mask, xz(site.porch), xz(site.touch), 1.85, false)
	masks[0] = mask
	var surface: ShaderMaterial = field.get("surface_mat")
	surface.set_shader_parameter("u_mask", ImageTexture.create_from_image(mask))
	core.generate_mipmaps()
	surface.set_shader_parameter("core_surface", ImageTexture.create_from_image(core))
	return true

func _paint_core_road(core: Image, a: Vector2, b: Vector2, width: float) -> void:
	var radius := width * 0.5
	var margin := radius + ROAD_FEATHER
	var origin := Vector2.ONE * CORE_HALF
	var lo := ((a.min(b) - Vector2.ONE * margin + origin) * CORE_PIXELS_PER_METER).floor().max(Vector2.ZERO)
	var hi := ((a.max(b) + Vector2.ONE * margin + origin) * CORE_PIXELS_PER_METER).ceil().min(Vector2(core.get_size()))
	for j in range(int(lo.y), int(hi.y)):
		for i in range(int(lo.x), int(hi.x)):
			var p := (Vector2(i, j) + Vector2.ONE * 0.5) / CORE_PIXELS_PER_METER - origin
			if maxf(absf(p.x), absf(p.y)) <= 32.0:
				continue
			var dist := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
			var road := 1.0 - smoothstep(radius, margin, dist)
			if road <= 0.0:
				continue
			var c := core.get_pixel(i, j)
			if road > c.r:
				# The road takes coverage away from soil, grass and mud. A max
				# blend protects existing roads and keeps joins order independent.
				var remaining := (1.0 - road) / (1.0 - c.r)
				core.set_pixel(i, j, Color(road, c.g * remaining, c.b * remaining, c.a * remaining))

func _paint_strip(mask: Image, a: Vector2, b: Vector2, width: float, paved: bool) -> void:
	var radius := width * 0.5
	var feather := ROAD_FEATHER if paved else 0.7
	var margin := radius + feather
	for z in range(floori(minf(a.y, b.y) - margin), ceili(maxf(a.y, b.y) + margin) + 1):
		for x in range(floori(minf(a.x, b.x) - margin), ceili(maxf(a.x, b.x) + margin) + 1):
			var p := Vector2(x, z)
			var dist := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
			if dist < margin:
				_mark(mask, x, z, (1.0 - smoothstep(radius, margin, dist)) * (0.9 if paved else 0.85), paved)

func _mark(mask: Image, x: int, z: int, strength: float, paved: bool) -> void:
	if maxi(absi(x), absi(z)) <= 32:
		return
	var color := mask.get_pixel(x + HALF_WORLD, z + HALF_WORLD)
	if paved:
		color.r = maxf(color.r, strength)
	else:
		color.g = maxf(color.g, strength)
	mask.set_pixel(x + HALF_WORLD, z + HALF_WORLD, color)

