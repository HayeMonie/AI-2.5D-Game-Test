extends SceneTree
## 地形体检 v2：给"补一块真地形"提供决策数据。
##   1) 全图粗扫：哪些地方本来就有可站立面、高度多少、是什么 mesh 提供的；
##   2) 内容核心区细扫：相邻 2 m 的落差分布 —— 落差 > 0.6 m 就是角色迈不上去的门槛；
##   3) 真地形补丁（SM_Terrain）的范围和高程。
## 关键坑：ConcavePolygonShape3D 默认 backface_collision=false，从下往上打的射线
## 打不中朝上的三角面，所以必须打开，否则"最低面"扫描全是空的。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/terrain_scan.gd -- [--level level34]
## M-01：给 `--level <id>` 就换源图（取自 LevelConfig）；俯视 png 固定落
## `games/duckov/tools/_out/`（不入库），名字带 id。

## 本目录没有 class_name（见 level_config.gd 头部注释），统一 preload 拿类型
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const DEFAULT_LEVEL := "level34"
const FALLBACK_LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
var LEVEL := FALLBACK_LEVEL
var OUT_PNG := "res://games/duckov/tools/_out/terrain_fine_level34.png"
const MIN_FOOTPRINT := 1.0
const RAY_TOP := 420.0
const RAY_BOTTOM := -320.0
const STEP_HEIGHT := 0.6

const COARSE_STEP := 10.0
const FINE_STEP := 2.0
const FINE_X0 := 40.0
const FINE_X1 := 700.0
const FINE_Z0 := -80.0
const FINE_Z1 := 180.0

var _space := RID()
var _bodies: Array[RID] = []
## ConcavePolygonShape3D 是引用计数的：一旦被释放，引用它的 server 刚体就变空壳，
## 射线再也打不中。整个扫描期间必须一直持有这些 shape。
var _shapes: Array[Shape3D] = []
var _owner_of: Dictionary = {}


## M-01：换 id 即换图——源场景取 tile[0]（没有就 source_scene），产物名带 id。
func _resolve_level(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		push_error("[scan] 配置不存在：%s，用默认常量继续" % id)
		return
	LEVEL = cfg.tile_scene(0) if cfg.tile_count() > 0 else cfg.source_scene
	OUT_PNG = "res://games/duckov/tools/_out/terrain_fine_%s.png" % id
	print("[scan] 图=%s 源=%s" % [id, LEVEL])


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _init() -> void:
	_resolve_level(_arg("--level", DEFAULT_LEVEL))
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


func _initialize() -> void:
	var ps := load(LEVEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var meshes: Array[MeshInstance3D] = []
	_collect(inst, meshes)
	var ab := AABB()
	var first := true
	for m in meshes:
		if m.mesh == null:
			continue
		var b: AABB = (base * m.transform) * m.mesh.get_aabb()
		if first:
			ab = b
			first = false
		else:
			ab = ab.merge(b)
	print("[scan] level AABB pos=%s size=%s" % [str(ab.position), str(ab.size)])
	_build_space(meshes, base)
	_terrain_patches(meshes, base)
	var st := PhysicsServer3D.space_get_direct_state(_space)
	_coarse(st, ab)
	_fine(st)
	_free_space()
	quit(0)


# ---------- 真地形补丁在哪 ----------

func _terrain_patches(meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var uni := AABB()
	var first := true
	var n := 0
	for m in meshes:
		if m.mesh == null or not (m.mesh.resource_path as String).contains("SM_Terrain"):
			continue
		var b: AABB = (base * m.transform) * m.mesh.get_aabb()
		if first:
			uni = b
			first = false
		else:
			uni = uni.merge(b)
		n += 1
	if n == 0:
		print("[terr] 关卡里没有 SM_Terrain 补丁")
		return
	print("[terr] SM_Terrain 补丁=%d 片，联合范围 x=(%.0f, %.0f) z=(%.0f, %.0f) 面积=%.0f m2 y=(%.2f, %.2f)" % [
		n, uni.position.x, uni.end.x, uni.position.z, uni.end.z,
		uni.size.x * uni.size.z, uni.position.y, uni.end.y])


# ---------- 1. 全图粗扫 ----------

func _coarse(st: PhysicsDirectSpaceState3D, ab: AABB) -> void:
	var nx := int(ceil(ab.size.x / COARSE_STEP))
	var nz := int(ceil(ab.size.z / COARSE_STEP))
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	var owner := PackedStringArray()
	owner.resize(nx * nz)
	var voids := 0
	var t0 := Time.get_ticks_msec()
	for iz in range(nz):
		for ix in range(nx):
			var x: float = ab.position.x + (float(ix) + 0.5) * COARSE_STEP
			var z: float = ab.position.z + (float(iz) + 0.5) * COARSE_STEP
			var r := _cast(st, Vector3(x, RAY_TOP, z), Vector3(x, RAY_BOTTOM, z))
			var i: int = ix + iz * nx
			if r.is_empty():
				h[i] = NAN
				voids += 1
				continue
			h[i] = (r["position"] as Vector3).y
			owner[i] = _owner_of.get(r["rid"], "?") as String
	print("[coarse] %dx%d=%d rays in %.1fs  无地面=%d (%.0f%%)" % [
		nx, nz, nx * nz, (Time.get_ticks_msec() - t0) / 1000.0,
		voids, 100.0 * float(voids) / float(nx * nz)])
	_hist(h, "全图最高可站立面", -30.0, 30.0, 1.0)
	print("[coarse] --- 走路踩到的都是什么 mesh（按格子数排序）---")
	var tally: Dictionary = {}
	for i in range(nx * nz):
		if is_nan(h[i]):
			continue
		var k: String = owner[i]
		tally[k] = tally.get(k, 0) + 1
	var names: Array[String] = []
	for k in tally.keys():
		names.append(k as String)
	names.sort_custom(func(a: String, b: String) -> bool:
		return (tally[a] as int) > (tally[b] as int))
	for i in range(mini(12, names.size())):
		var k2: String = names[i]
		print("[coarse] %6d 格 (%5.1f%%)  %s" % [
			tally[k2] as int, 100.0 * float(tally[k2] as int) / float(nx * nz - voids),
			k2.get_file()])
	print("[coarse] --- ASCII 俯视图（数字=高度档，空格=没地面）---")
	for iz in range(0, nz, 2):
		var line := ""
		for ix in range(0, nx, 2):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				line += " "
			elif y < -1.0:
				line += "_"
			else:
				line += str(clampi(int(floor(y)), 0, 9))
		print("  " + line)


# ---------- 2. 核心区细扫 + 门槛落差 ----------

func _fine(st: PhysicsDirectSpaceState3D) -> void:
	var nx := int(round((FINE_X1 - FINE_X0) / FINE_STEP))
	var nz := int(round((FINE_Z1 - FINE_Z0) / FINE_STEP))
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	var voids := 0
	var t0 := Time.get_ticks_msec()
	for iz in range(nz):
		for ix in range(nx):
			var x: float = FINE_X0 + (float(ix) + 0.5) * FINE_STEP
			var z: float = FINE_Z0 + (float(iz) + 0.5) * FINE_STEP
			var r := _cast(st, Vector3(x, RAY_TOP, z), Vector3(x, RAY_BOTTOM, z))
			h[ix + iz * nx] = (r["position"] as Vector3).y if not r.is_empty() else NAN
			if r.is_empty():
				voids += 1
	print("[fine] %dx%d=%d rays in %.1fs  无地面=%d (%.0f%%)" % [
		nx, nz, nx * nz, (Time.get_ticks_msec() - t0) / 1000.0,
		voids, 100.0 * float(voids) / float(nx * nz)])
	_hist(h, "核心区最高可站立面(%.0fm 格)" % FINE_STEP, -6.0, 12.0, 0.25)
	# 门槛落差：相邻 %.0f m 的高度差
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
				if is_nan(y2):
					continue
				deltas.append(y2 - y)
	_step_hist(deltas)
	print("[fine] --- ASCII 俯视图（数字=高度档，. =没地面）---")
	for iz in range(0, nz, 2):
		var line := ""
		for ix in range(0, nx, 2):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				line += "."
			elif y < 0.0:
				line += "-"
			else:
				line += str(clampi(int(floor(y)), 0, 9))
		print("  " + line)
	_image(h, nx, nz, OUT_PNG)


func _step_hist(d: PackedFloat32Array) -> void:
	var bins := PackedInt32Array()
	var edges: Array[float] = [-99.0, -2.0, -1.0, -0.6, -0.3, -0.1, 0.1, 0.3, 0.6, 1.0, 2.0, 99.0]
	bins.resize(edges.size() - 1)
	for v in d:
		for k in range(edges.size() - 1):
			if v >= edges[k] and v < edges[k + 1]:
				bins[k] += 1
				break
	print("[step] 相邻落差分布（共 %d 条边，正数=上台阶）" % d.size())
	for k in range(edges.size() - 1):
		if bins[k] == 0:
			continue
		print("[step] [%5.1f, %5.1f) %7d %5.1f%% %s" % [
			edges[k], edges[k + 1], bins[k], 100.0 * float(bins[k]) / float(d.size()),
			_bar(bins[k], d.size())])
	var blocked := 0
	for v in d:
		if v > STEP_HEIGHT:
			blocked += 1
	print("[step] 上不去（> %.2f m）的坎: %d (%.1f%%)" % [
		STEP_HEIGHT, blocked, 100.0 * float(blocked) / float(d.size())])


# ---------- 工具 ----------

func _cast(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.new()
	q.from = a
	q.to = b
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.collision_mask = 0xFFFFFFFF
	return st.intersect_ray(q)


func _hist(h: PackedFloat32Array, title: String, lo: float, hi: float, bin: float) -> void:
	var n := int(ceil((hi - lo) / bin))
	var counts := PackedInt32Array()
	counts.resize(n)
	var total := 0
	for i in range(h.size()):
		if is_nan(h[i]):
			continue
		total += 1
		var k: int = int(floor((h[i] - lo) / bin))
		if k < 0 or k >= n:
			continue
		counts[k] += 1
	print("[hist] %s  有地面样本=%d" % [title, total])
	for k in range(n):
		if counts[k] == 0:
			continue
		var a: float = lo + float(k) * bin
		print("[hist] y[%6.2f,%6.2f) %6d %5.1f%% %s" % [
			a, a + bin, counts[k], 100.0 * float(counts[k]) / float(total),
			_bar(counts[k], total)])


func _bar(v: int, total: int) -> String:
	var n := int(round(float(v) / float(maxi(total, 1)) * 36.0))
	var s := ""
	for _i in range(n):
		s += "#"
	return s


func _image(h: PackedFloat32Array, nx: int, nz: int, path: String) -> void:
	var img := Image.create(nx, nz, false, Image.FORMAT_RGB8)
	for iz in range(nz):
		for ix in range(nx):
			var y: float = h[ix + iz * nx]
			if is_nan(y):
				img.set_pixel(ix, iz, Color(0.05, 0.05, 0.06))
			else:
				var t: float = clampf((y + 4.0) / 20.0, 0.0, 1.0)
				img.set_pixel(ix, iz, Color(0.25 + t * 0.65, 0.55 + t * 0.3, 0.3))
	img.save_png(path)
	print("[img] %s (%dx%d)" % [path, nx, nz])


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
			# 关键：默认 false 时从下往上打的射线打不中朝上的三角面
			sh.backface_collision = true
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
		_owner_of[b] = mesh.resource_path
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
