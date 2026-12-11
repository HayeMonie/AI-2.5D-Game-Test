extends SceneTree
## 小地图烘焙前的粗扫探针：按粗网格向下打射线，打印 ASCII 俯视图 +
## "真实地形"（高于空基地平面 y=-0.5）的包围盒，用来定正式烘焙的范围。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/map_scan.gd -- [--level level34]
## M-01：给 `--level <id>` 就换源图（取自 LevelConfig）；两张 png 固定落
## `games/duckov/tools/_out/`（不入库），名字带 id，换图不会互相覆盖。

## 本目录没有 class_name（见 level_config.gd 头部注释），统一 preload 拿类型
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const DEFAULT_LEVEL := "level34"
const FALLBACK_LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
var LEVEL := FALLBACK_LEVEL
var OUT_PNG := "res://games/duckov/tools/_out/map_scan_level34.png"
var OUT_FINE_PNG := "res://games/duckov/tools/_out/map_fine_level34.png"

const STEP := 20.0
const FINE_STEP := 5.0
const FINE_X0 := -100.0
const FINE_X1 := 900.0
const FINE_Z0 := -1000.0
const FINE_Z1 := 300.0
const MIN_FOOTPRINT := 1.0
const RAY_TOP := 420.0
const RAY_BOTTOM := -320.0
const BASE_Y := -0.5
const TERRAIN_MIN_Y := 0.0

var _space := RID()
var _bodies: Array[RID] = []


## M-01：换 id 即换图——源场景取 tile[0]（没有就 source_scene），产物名带 id。
func _resolve_level(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		push_error("[scan] 配置不存在：%s，用默认常量继续" % id)
		return
	LEVEL = cfg.tile_scene(0) if cfg.tile_count() > 0 else cfg.source_scene
	OUT_PNG = "res://games/duckov/tools/_out/map_scan_%s.png" % id
	OUT_FINE_PNG = "res://games/duckov/tools/_out/map_fine_%s.png" % id
	print("[scan] 图=%s 源=%s" % [id, LEVEL])


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	_resolve_level(_arg("--level", DEFAULT_LEVEL))
	var ps := load(LEVEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var meshes: Array[MeshInstance3D] = []
	_collect(inst, meshes)
	var ab := AABB()
	var first := true
	var shape_of: Dictionary = {}
	var added := 0
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = base * m.transform
		var b: AABB = xf * mesh.get_aabb()
		if first:
			ab = b
			first = false
		else:
			ab = ab.merge(b)
		var fp: float = maxf(b.size.x, maxf(b.size.y, b.size.z))
		if fp < MIN_FOOTPRINT:
			continue
		var key := mesh.get_instance_id()
		if not shape_of.has(key):
			var faces := PackedVector3Array()
			_append_triangles(mesh, Transform3D.IDENTITY, faces)
			if faces.size() < 3:
				shape_of[key] = null
				continue
			var sh := ConcavePolygonShape3D.new()
			sh.set_faces(faces)
			shape_of[key] = sh
		var s: Shape3D = shape_of[key] as Shape3D
		if s == null:
			continue
		_add_shape(s, xf)
		added += 1
	print("[scan] meshes=%d shapes=%d bodies=%d" % [meshes.size(), shape_of.size(), added])
	print("[scan] level AABB pos=%s size=%s" % [str(ab.position), str(ab.size)])

	var nx := int(ceil(ab.size.x / STEP))
	var nz := int(ceil(ab.size.z / STEP))
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	h.fill(NAN)
	var st := PhysicsServer3D.space_get_direct_state(_space)
	var q := PhysicsRayQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var t0 := Time.get_ticks_msec()
	for iz in range(nz):
		for ix in range(nx):
			var wx: float = ab.position.x + (float(ix) + 0.5) * STEP
			var wz: float = ab.position.z + (float(iz) + 0.5) * STEP
			q.from = Vector3(wx, RAY_TOP, wz)
			q.to = Vector3(wx, RAY_BOTTOM, wz)
			var hit := st.intersect_ray(q)
			h[ix + iz * nx] = NAN if hit.is_empty() else (hit["position"] as Vector3).y
	print("[scan] rays=%dx%d=%d in %.1fs" % [nx, nz, nx * nz,
		(Time.get_ticks_msec() - t0) / 1000.0])

	# ASCII 俯视图：' ' 无地面 / '.' 空基地 / 数字 = 真实地形高度档
	var rows: Array[String] = []
	var min_x := 1e9
	var max_x := -1e9
	var min_z := 1e9
	var max_z := -1e9
	var terrain_cells := 0
	for iz in range(nz):
		var line := ""
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			var wx: float = ab.position.x + (float(ix) + 0.5) * STEP
			var wz: float = ab.position.z + (float(iz) + 0.5) * STEP
			if is_nan(y):
				line += " "
			elif y <= TERRAIN_MIN_Y:
				line += "."
			else:
				terrain_cells += 1
				if wx < min_x:
					min_x = wx
				if wx > max_x:
					max_x = wx
				if wz < min_z:
					min_z = wz
				if wz > max_z:
					max_z = wz
				var band := clampi(int(floor(y / 10.0)), 0, 9)
				line += str(band)
		rows.append(line)
	for r in rows:
		print("  " + r)
	print("[scan] terrain cells=%d (%.2f km2)" % [
		terrain_cells, float(terrain_cells) * STEP * STEP / 1e6])
	print("[scan] terrain bbox x=(%.0f, %.0f) z=(%.0f, %.0f) size=(%.0f, %.0f)" % [
		min_x, max_x, min_z, max_z, max_x - min_x, max_z - min_z])
	for k in [0.92, 0.85, 0.75, 0.65, 0.55]:
		_trim(nx, nz, h, ab, k)
	_clusters(nx, nz, h, ab)

	var ymin := 1e9
	var ymax := -1e9
	for i in range(h.size()):
		if is_nan(h[i]):
			continue
		ymin = minf(ymin, h[i])
		ymax = maxf(ymax, h[i])
	print("[scan] ground y range=(%.1f, %.1f)" % [ymin, ymax])

	var img := Image.create(nx, nz, false, Image.FORMAT_RGB8)
	for iz in range(nz):
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				img.set_pixel(ix, iz, Color(0.0, 0.0, 0.0))
			elif y <= TERRAIN_MIN_Y:
				img.set_pixel(ix, iz, Color(0.12, 0.12, 0.14))
			else:
				var t: float = clampf((y - TERRAIN_MIN_Y) / 40.0, 0.0, 1.0)
				img.set_pixel(ix, iz, Color(0.2 + t * 0.7, 0.55 + t * 0.3, 0.25))
	img.save_png(OUT_PNG)
	print("[scan] png=%s" % OUT_PNG)
	_fine(st)
	_free_space()
	quit(0)


## 细扫：在候选城区矩形内按 FINE_STEP 打射线，输出 x/z 两个方向的占用剖面
## 和一张俯视占位图，用来定最终烘焙范围。
func _fine(st: PhysicsDirectSpaceState3D) -> void:
	var nx := int(ceil((FINE_X1 - FINE_X0) / FINE_STEP))
	var nz := int(ceil((FINE_Z1 - FINE_Z0) / FINE_STEP))
	var q := PhysicsRayQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	h.fill(NAN)
	var t0 := Time.get_ticks_msec()
	for iz in range(nz):
		for ix in range(nx):
			var wx: float = FINE_X0 + (float(ix) + 0.5) * FINE_STEP
			var wz: float = FINE_Z0 + (float(iz) + 0.5) * FINE_STEP
			q.from = Vector3(wx, RAY_TOP, wz)
			q.to = Vector3(wx, RAY_BOTTOM, wz)
			var hit := st.intersect_ray(q)
			h[ix + iz * nx] = NAN if hit.is_empty() else (hit["position"] as Vector3).y
	print("[fine] rays=%dx%d=%d in %.1fs" % [nx, nz, nx * nz,
		(Time.get_ticks_msec() - t0) / 1000.0])
	var hits := 0
	for i in range(h.size()):
		if not is_nan(h[i]):
			hits += 1
	print("[fine] ground cells=%d/%d (%.0f%%)" % [
		hits, h.size(), 100.0 * float(hits) / float(h.size())])
	var colz := PackedInt32Array()
	colz.resize(nz)
	var rowx := PackedInt32Array()
	rowx.resize(nx)
	for iz in range(nz):
		for ix in range(nx):
			if is_nan(h[ix + iz * nx]):
				continue
			colz[iz] += 1
			rowx[ix] += 1
	print("[fine] --- z 剖面 (每 %d 行: z / 命中数) ---" % 10)
	for iz in range(0, nz, 10):
		var wz: float = FINE_Z0 + float(iz) * FINE_STEP
		print("[fine] z=%7.0f %s %d" % [wz, _bar(colz[iz], nx), colz[iz]])
	print("[fine] --- x 剖面 (每 %d 列) ---" % 10)
	for ix in range(0, nx, 10):
		var wx: float = FINE_X0 + float(ix) * FINE_STEP
		print("[fine] x=%7.0f %s %d" % [wx, _bar(rowx[ix], nz), rowx[ix]])
	var img := Image.create(nx, nz, false, Image.FORMAT_RGB8)
	for iz in range(nz):
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				img.set_pixel(ix, iz, Color(0.02, 0.02, 0.03))
			else:
				var t: float = clampf((y + 5.0) / 40.0, 0.0, 1.0)
				img.set_pixel(ix, iz, Color(0.25 + t * 0.65, 0.6 + t * 0.3, 0.3))
	img.save_png(OUT_FINE_PNG)
	print("[fine] png=%s" % OUT_FINE_PNG)


func _bar(v: int, total: int) -> String:
	var n := int(round(float(v) / float(maxi(total, 1)) * 40.0))
	var s := ""
	for _i in range(n):
		s += "#"
	return s


func _append_triangles(mesh: Mesh, xf: Transform3D, out: PackedVector3Array) -> void:
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null or verts.is_empty():
			continue
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx != null and idx.size() >= 3:
			var i := 0
			while i + 2 < idx.size():
				out.append(xf * verts[idx[i]])
				out.append(xf * verts[idx[i + 1]])
				out.append(xf * verts[idx[i + 2]])
				i += 3
		elif verts.size() >= 3:
			var j := 0
			while j + 2 < verts.size():
				out.append(xf * verts[j])
				out.append(xf * verts[j + 1])
				out.append(xf * verts[j + 2])
				j += 3


func _add_shape(shape: Shape3D, xf: Transform3D) -> void:
	var b := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_space(b, _space)
	PhysicsServer3D.body_add_shape(b, shape.get_rid(), xf, false)
	_bodies.append(b)


func _free_space() -> void:
	for b in _bodies:
		PhysicsServer3D.free_rid(b)
	_bodies.clear()
	if _space.is_valid():
		PhysicsServer3D.free_rid(_space)
		_space = RID()


func _init() -> void:
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		_collect(c, out)


## 密度裁剪：反复削掉"命中数最少的那一圈边"，直到再削就会丢掉超过
## KEEP 比例的命中格 —— 剩下的矩形就是内容真正扎堆的地方。
func _trim(nx: int, nz: int, h: PackedFloat32Array, ab: AABB, keep: float) -> void:
	var x0 := 0
	var x1 := nx - 1
	var z0 := 0
	var z1 := nz - 1
	var total := 0
	for i in range(h.size()):
		if not is_nan(h[i]):
			total += 1
	if total == 0:
		return
	var removed := 0
	while true:
		var best := -1
		var best_count := 1 << 30
		var counts: Array[int] = [_side_count(nx, nz, h, x0, x1, z0, z0),
			_side_count(nx, nz, h, x0, x1, z1, z1),
			_side_count(nx, nz, h, x0, x0, z0, z1),
			_side_count(nx, nz, h, x1, x1, z0, z1)]
		for k in range(4):
			if counts[k] < best_count:
				best_count = counts[k]
				best = k
		if best < 0 or float(removed + best_count) / float(total) > 1.0 - keep:
			break
		removed += best_count
		match best:
			0: z0 += 1
			1: z1 -= 1
			2: x0 += 1
			3: x1 -= 1
		if x1 <= x0 or z1 <= z0:
			break
	var wx0: float = ab.position.x + float(x0) * STEP
	var wx1: float = ab.position.x + (float(x1) + 1.0) * STEP
	var wz0: float = ab.position.z + float(z0) * STEP
	var wz1: float = ab.position.z + (float(z1) + 1.0) * STEP
	print("[scan] trim(%.2f): x=(%.0f, %.0f) z=(%.0f, %.0f) size=(%.0f, %.0f) kept=%d/%d (%.0f%%)" % [
		keep,
		wx0, wx1, wz0, wz1, wx1 - wx0, wz1 - wz0, total - removed, total,
		100.0 * float(total - removed) / float(total)])


## 连通域分析：命中格按 8 邻域聚成一片片，按格子数排序打印包围盒。
## 用来看清"城区"分成几块、各在哪、多大。
func _clusters(nx: int, nz: int, h: PackedFloat32Array, ab: AABB) -> void:
	var seen := PackedByteArray()
	seen.resize(nx * nz)
	var out: Array[Dictionary] = []
	for i in range(nx * nz):
		if seen[i] == 1 or is_nan(h[i]):
			continue
		var queue: Array[int] = [i]
		seen[i] = 1
		var qi := 0
		var cells: Array[int] = []
		while qi < queue.size():
			var c: int = queue[qi]
			qi += 1
			cells.append(c)
			var cx := c % nx
			var cz := c / nx
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var ax := cx + dx
					var az := cz + dz
					if ax < 0 or ax >= nx or az < 0 or az >= nz:
						continue
					var j := ax + az * nx
					if seen[j] == 1 or is_nan(h[j]):
						continue
					seen[j] = 1
					queue.append(j)
		var minx := 1000000
		var maxx := -1000000
		var minz := 1000000
		var maxz := -1000000
		for c2 in cells:
			var ix: int = (c2 as int) % nx
			var iz: int = (c2 as int) / nx
			minx = mini(minx, ix)
			maxx = maxi(maxx, ix)
			minz = mini(minz, iz)
			maxz = maxi(maxz, iz)
		out.append({
			"n": cells.size(),
			"x0": ab.position.x + float(minx) * STEP,
			"x1": ab.position.x + (float(maxx) + 1.0) * STEP,
			"z0": ab.position.z + float(minz) * STEP,
			"z1": ab.position.z + (float(maxz) + 1.0) * STEP,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a["n"] as int) > (b["n"] as int))
	for i in range(mini(8, out.size())):
		var e: Dictionary = out[i] as Dictionary
		print("[scan] cluster%d cells=%d x=(%.0f, %.0f) z=(%.0f, %.0f) size=(%.0f, %.0f) area=%.2fkm2" % [
			i, e["n"] as int, e["x0"] as float, e["x1"] as float,
			e["z0"] as float, e["z1"] as float,
			(e["x1"] as float) - (e["x0"] as float),
			(e["z1"] as float) - (e["z0"] as float),
			float(e["n"] as int) * STEP * STEP / 1e6])


func _side_count(nx: int, nz: int, h: PackedFloat32Array, xa: int, xb: int, za: int, zb: int) -> int:
	var c := 0
	for iz in range(za, zb + 1):
		for ix in range(xa, xb + 1):
			if not is_nan(h[ix + iz * nx]):
				c += 1
	return c
