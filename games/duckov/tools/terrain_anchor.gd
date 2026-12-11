extends SceneTree
## 高度场采样原型：为每个网格格心求出"最底层朝上的可站立面"高度 —— 也就是角色
## 站在地面（不是屋顶、不是地下室）时的脚底高度。这个高度场就是真地形的骨架。
## 做法：从高空向下反复打射线，每次命中后从上一个命中点下方 5 cm 继续往下打，
## 收集所有"朝上"(normal.y > 0.7) 的面，取 y ∈ [-6, +12] 范围内最低的那个。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/terrain_anchor.gd -- [--level level34] [--out res://...]
## M-01：给 `--level <id>` 就换图——源场景与采样范围都取自 LevelConfig（跟
## bake_terrain 同一份口径），不给默认 level34，配置读不到才退回下面的常量。
## `--out` 改的是那张俯视预览 png 的落点（默认仍在 tools/ 下，跑测试请指到
## `games/duckov/tools/_out/`，那个目录不入库）。

## 本目录没有 class_name（见 level_config.gd 头部注释），统一 preload 拿类型
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const DEFAULT_LEVEL := "level34"
const FALLBACK_LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
const DEFAULT_OUT := "res://games/duckov/tools/_terrain_anchor.png"
var OUT := DEFAULT_OUT
var LEVEL := FALLBACK_LEVEL
const MIN_FOOTPRINT := 1.0
const STEP := 4.0
var X0 := 0.0
var X1 := 760.0
var Z0 := -900.0
var Z1 := 220.0
const CAST_TOP := 60.0
const CAST_BOTTOM := -30.0
const MAX_HITS := 8
const MIN_NORMAL_Y := 0.7
const ANCHOR_MIN := -6.0
const ANCHOR_MAX := 12.0
const STEP_HEIGHT := 0.6

var _space := RID()
var _bodies: Array[RID] = []
var _shapes: Array[Shape3D] = []


func _init() -> void:
	_resolve_level(_arg("--level", DEFAULT_LEVEL))
	OUT = _arg("--out", DEFAULT_OUT)
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


## M-01：换 id 即换图。源场景取 tile[0]，采样范围取 terrain_bake_rect()。
func _resolve_level(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		push_error("[anchor] 配置不存在：%s，用默认常量继续" % id)
		return
	LEVEL = cfg.tile_scene(0) if cfg.tile_count() > 0 else cfg.source_scene
	var r := cfg.terrain_bake_rect()
	if r.size.x > 0.0 and r.size.y > 0.0:
		X0 = r.position.x
		Z0 = r.position.y
		X1 = r.end.x
		Z1 = r.end.y
	print("[anchor] 图=%s 源=%s 范围 x=(%.0f, %.0f) z=(%.0f, %.0f)" % [
		id, LEVEL, X0, X1, Z0, Z1])


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	var ps := load(LEVEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var meshes: Array[MeshInstance3D] = []
	_collect(inst, meshes)
	_build_space(meshes, base)
	var st := PhysicsServer3D.space_get_direct_state(_space)

	var nx := int(round((X1 - X0) / STEP))
	var nz := int(round((Z1 - Z0) / STEP))
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	var filled := 0
	var t0 := Time.get_ticks_msec()
	for iz in range(nz):
		for ix in range(nx):
			var x: float = X0 + (float(ix) + 0.5) * STEP
			var z: float = Z0 + (float(iz) + 0.5) * STEP
			var y := _lowest_floor(st, x, z)
			h[ix + iz * nx] = y
			if not is_nan(y):
				filled += 1
	print("[anchor] %dx%d=%d 格 in %.1fs  有地面锚点=%d (%.0f%%)  待填充=%d" % [
		nx, nz, nx * nz, (Time.get_ticks_msec() - t0) / 1000.0,
		filled, 100.0 * float(filled) / float(nx * nz), nx * nz - filled])
	_hist(h)
	_steps(h, nx, nz)
	_fill_preview(h, nx, nz)
	_free_space()
	quit(0)


## 从上往下反复打，返回最低那层"朝上"的面；没有就返回 NAN。
func _lowest_floor(st: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var from_y := CAST_TOP
	var found := NAN
	for _i in range(MAX_HITS):
		var q := PhysicsRayQueryParameters3D.new()
		q.from = Vector3(x, from_y, z)
		q.to = Vector3(x, CAST_BOTTOM, z)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.collision_mask = 0xFFFFFFFF
		var r := st.intersect_ray(q)
		if r.is_empty():
			break
		var p: Vector3 = r["position"] as Vector3
		var n: Vector3 = r["normal"] as Vector3
		if n.y > MIN_NORMAL_Y and p.y > ANCHOR_MIN and p.y < ANCHOR_MAX:
			found = p.y
		from_y = p.y - 0.05
		if from_y <= CAST_BOTTOM:
			break
	return found


func _hist(h: PackedFloat32Array) -> void:
	var lo := -6.0
	var hi := 12.0
	var bin := 0.5
	var n := int(ceil((hi - lo) / bin))
	var counts := PackedInt32Array()
	counts.resize(n)
	var total := 0
	for i in range(h.size()):
		if is_nan(h[i]):
			continue
		total += 1
		var k: int = int(floor((h[i] - lo) / bin))
		if k >= 0 and k < n:
			counts[k] += 1
	print("[anchor] --- 最底层地面高度（有锚点 %d 格）---" % total)
	for k in range(n):
		if counts[k] == 0:
			continue
		var a: float = lo + float(k) * bin
		print("[anchor] y[%5.1f,%5.1f) %6d %5.1f%% %s" % [
			a, a + bin, counts[k], 100.0 * float(counts[k]) / float(total),
			_bar(counts[k], total)])


func _steps(h: PackedFloat32Array, nx: int, nz: int) -> void:
	var deltas := PackedFloat32Array()
	for iz in range(nz):
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				continue
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var ax: int = ix + d.x
				var az: int = iz + d.y
				if ax >= nx or az >= nz:
					continue
				var y2: float = h[ax + az * nx]
				if not is_nan(y2):
					deltas.append(y2 - y)
	var blocked := 0
	for v in deltas:
		if absf(v) > STEP_HEIGHT:
			blocked += 1
	print("[anchor] 相邻(%.0fm)落差 > %.2f m 的坎: %d/%d (%.1f%%)" % [
		STEP, STEP_HEIGHT, blocked, deltas.size(),
		100.0 * float(blocked) / float(maxi(deltas.size(), 1))])


## 试填：空缺格用邻域中位数迭代扩散，看看填完之后的高度分布和坎的数量
func _fill_preview(h: PackedFloat32Array, nx: int, nz: int) -> void:
	var w := h.duplicate() as PackedFloat32Array
	var missing := 0
	for i in range(w.size()):
		if is_nan(w[i]):
			w[i] = 0.0
			missing += 1
	for _round in range(40):
		var changed := 0
		var src := w.duplicate() as PackedFloat32Array
		for iz in range(nz):
			for ix in range(nx):
				var i: int = ix + iz * nx
				if not is_nan(h[i]):
					continue
				var vals: Array[float] = []
				for dz in range(-1, 2):
					for dx in range(-1, 2):
						var ax: int = ix + dx
						var az: int = iz + dz
						if ax < 0 or ax >= nx or az < 0 or az >= nz:
							continue
						vals.append(src[ax + az * nx])
				if vals.is_empty():
					continue
				vals.sort()
				var med: float = vals[vals.size() / 2]
				if absf(med - w[i]) > 0.01:
					w[i] = med
					changed += 1
		if changed == 0:
			break
	print("[fill] 空缺 %d 格已用邻域中位数填平" % missing)
	var blocked := 0
	var edges := 0
	for iz in range(nz):
		for ix in range(nx):
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var ax: int = ix + d.x
				var az: int = iz + d.y
				if ax >= nx or az >= nz:
					continue
				edges += 1
				if absf(w[ax + az * nx] - w[ix + iz * nx]) > STEP_HEIGHT:
					blocked += 1
	print("[fill] 填充后相邻落差 > %.2f m 的坎: %d/%d (%.2f%%)" % [
		STEP_HEIGHT, blocked, edges, 100.0 * float(blocked) / float(maxi(edges, 1))])
	_image(w, nx, nz, OUT)


func _image(h: PackedFloat32Array, nx: int, nz: int, path: String) -> void:
	var img := Image.create(nx, nz, false, Image.FORMAT_RGB8)
	for iz in range(nz):
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			var t: float = clampf((y + 4.0) / 20.0, 0.0, 1.0)
			img.set_pixel(ix, iz, Color(0.25 + t * 0.65, 0.55 + t * 0.3, 0.3))
	img.save_png(path)
	print("[img] %s (%dx%d)" % [path, nx, nz])


func _bar(v: int, total: int) -> String:
	var n := int(round(float(v) / float(maxi(total, 1)) * 36.0))
	var s := ""
	for _i in range(n):
		s += "#"
	return s


func _build_space(meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var shape_of: Dictionary = {}
	var added := 0
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		if maxf(ab.size.x, maxf(ab.size.y, ab.size.z)) < MIN_FOOTPRINT:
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
			_shapes.append(sh)
		var s: Shape3D = shape_of[key] as Shape3D
		if s == null:
			continue
		var b := PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
		PhysicsServer3D.body_set_space(b, _space)
		PhysicsServer3D.body_add_shape(b, s.get_rid(), xf, false)
		_bodies.append(b)
		added += 1
	print("[space] bodies=%d shapes=%d" % [added, _shapes.size()])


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


func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		_collect(c, out)


func _free_space() -> void:
	for b in _bodies:
		PhysicsServer3D.free_rid(b)
	_bodies.clear()
	if _space.is_valid():
		PhysicsServer3D.free_rid(_space)
		_space = RID()
