extends SceneTree
## 建筑入口可达性审计（地形烘焙之后的体检）。
##
## 对每个名字像地坪的网格（floor / ground）：
##   1) 用射线量出地坪顶面高度（= 门槛高度）；
##   2) 从地坪外沿朝 8 个方向每 2 m 采一次地形高度，一直采到 14 m 外；
##   3) 朝建筑方向走的每一段抬升都不能超过角色台阶上限 STEP_UP，
##      最大的那一段就是"门槛"，取 8 个方向里最好的那个；
##   4) 门槛 > STEP_UP 的列为"进不去"，交给阶段 3 补楼梯 / 坡道 / 垫高。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/terrain_entry.gd -- [--level level34]
## M-01：给 `--level <id>` 就换图——源场景 / 高度场 / 覆盖范围都取自 LevelConfig
## （跟 bake_terrain 同一份口径），不给默认 level34，配置读不到才退回下面的常量。

## 本目录没有 class_name（见 level_config.gd 头部注释），统一 preload 拿类型
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const DEFAULT_LEVEL := "level34"
const FALLBACK_LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
const FALLBACK_HEIGHT := "res://games/duckov/data/terrain_height.res"
var LEVEL := FALLBACK_LEVEL
var HEIGHT_RES := FALLBACK_HEIGHT
const FLOOR_NAME := "(?i)floor|ground"
## 原版里上下高台的替代路线：楼梯 / 坡道 / 梯子
const STAIR_NAME := "(?i)stair|ramp|ladder|step"
## 多远以内算"这处高台自带楼梯"
const STAIR_RADIUS := 25.0
const MIN_FOOTPRINT := 2.0
const MIN_NORMAL_Y := 0.7
## 角色一帧能迈上去的高度，跟 player.gd 的 STEP_HEIGHT 保持一致
const STEP_UP := 0.7
## 采样步长（米）与采样段数：8 段 = 门外 14 m
const SAMPLE_STEP := 2.0
const SAMPLE_SEGS := 8
const EDGE_OFFSET := 1.0
## 跟 bake_terrain.gd 一致的覆盖范围：范围外的格子 height_at 返回 0，结论不可信
var X0 := -40.0
var X1 := 800.0
var Z0 := -950.0
var Z1 := 260.0

var _space := RID()
var _bodies: Array[RID] = []
## ConcavePolygonShape3D 是引用计数的，不持有就会被释放成空壳
var _shapes: Array[Shape3D] = []
var _data = null


func _init() -> void:
	_resolve_level(_arg("--level", DEFAULT_LEVEL))
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


## M-01：换 id 即换图。源场景取 tile[0]，高度场取 terrain_height_out，
## 覆盖范围取 terrain_bake_rect()（跟 bake_terrain 一致，范围外高度不可信）。
func _resolve_level(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		push_error("[entry] 配置不存在：%s，用默认常量继续" % id)
		return
	LEVEL = cfg.tile_scene(0) if cfg.tile_count() > 0 else cfg.source_scene
	if cfg.terrain_height_out != "":
		HEIGHT_RES = cfg.terrain_height_out
	var r := cfg.terrain_bake_rect()
	if r.size.x > 0.0 and r.size.y > 0.0:
		X0 = r.position.x
		Z0 = r.position.y
		X1 = r.end.x
		Z1 = r.end.y
	print("[entry] 图=%s 源=%s 高度场=%s 范围 x=(%.0f, %.0f) z=(%.0f, %.0f)" % [
		id, LEVEL, HEIGHT_RES, X0, X1, Z0, Z1])


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	_data = load(HEIGHT_RES)
	if _data == null:
		print("[entry] 找不到高度场 %s，先跑 bake_terrain.gd" % HEIGHT_RES)
		quit(1)
		return
	var ps := load(LEVEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var meshes: Array[MeshInstance3D] = []
	_collect(inst, meshes)
	_build_space(meshes, base)
	var st: PhysicsDirectSpaceState3D = PhysicsServer3D.space_get_direct_state(_space)
	var rx := RegEx.create_from_string(FLOOR_NAME)
	var rs := RegEx.create_from_string(STAIR_NAME)
	var stairs: Array[Vector2] = []
	var rows: Array[Dictionary] = []
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		if rs.search(mesh.resource_path) != null or rs.search(m.name) != null:
			var sab: AABB = (base * m.transform) * mesh.get_aabb()
			stairs.append(Vector2(sab.get_center().x, sab.get_center().z))
		if rx.search(mesh.resource_path) == null and rx.search(m.name) == null:
			continue
		var xf: Transform3D = base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		if maxf(ab.size.x, ab.size.z) < MIN_FOOTPRINT:
			continue
		var h_floor := _floor_height(st, ab)
		if is_nan(h_floor):
			continue
		var best: float = INF
		var best_dir := 0.0
		var c0 := Vector2(ab.get_center().x, ab.get_center().z)
		var in_range: bool = c0.x >= X0 and c0.x <= X1 and c0.y >= Z0 and c0.y <= Z1
		for k in 8:
			var a: float = TAU * float(k) / 8.0
			var dir := Vector2(sin(a), cos(a))
			var bar := _barrier(ab, dir, h_floor)
			if bar < best:
				best = bar
				best_dir = rad_to_deg(a)
		rows.append({
			"name": mesh.resource_path.get_file(),
			"pos": c0,
			"size": Vector2(ab.size.x, ab.size.z),
			"floor": h_floor,
			"barrier": best,
			"dir": best_dir,
			"in_range": in_range,
		})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a["barrier"] as float) < (b["barrier"] as float))
	print("[entry] 地坪 %d 处，台阶上限 %.2f m（门外 14 m 内最好的那个方向）" % [
		rows.size(), STEP_UP])
	var bad := 0
	for r in rows:
		var b: float = r["barrier"] as float
		if b > STEP_UP:
			bad += 1
	print("[entry] 迈不进去（门槛 > %.2f m）: %d 处" % [STEP_UP, bad])
	print("[entry] 关卡里的楼梯 / 坡道 / 梯子: %d 个" % stairs.size())
	for r in rows:
		if (r["barrier"] as float) <= STEP_UP:
			continue
		var p := r["pos"] as Vector2
		var s := r["size"] as Vector2
		var near := ""
		var nd: float = INF
		for stp in stairs:
			var d: float = p.distance_to(stp)
			if d < nd:
				nd = d
		if nd <= STAIR_RADIUS:
			near = "  有楼梯 %.0f m" % nd
		else:
			near = "  !! 附近 %.0f m 内没有楼梯" % nd
		if not (r["in_range"] as bool):
			near += "  （在地形覆盖范围外，高度不可信）"
		print("[entry]   %-34s 门槛 %5.2f m  地坪 y=%6.2f  %7.1f,%8.1f  尺寸 %.0fx%.0f  最好的方向 %.0f°%s" % [
			r["name"], r["barrier"], r["floor"], p.x, p.y, s.x, s.y, r["dir"], near])
	print("[entry] 最顺畅的 8 处：")
	for r in rows.slice(0, mini(8, rows.size())):
		var p2 := r["pos"] as Vector2
		print("[entry]   %-34s 门槛 %5.2f m  地坪 y=%6.2f  %7.1f,%8.1f" % [
			r["name"], r["barrier"], r["floor"], p2.x, p2.y])
	_free_space()
	quit(0)


## 从地坪外沿沿 dir 往外采样，返回"朝建筑方向走"时最大的单段抬升。
func _barrier(ab: AABB, dir: Vector2, h_floor: float) -> float:
	var c := Vector2(ab.get_center().x, ab.get_center().z)
	var rx2: float = ab.size.x * 0.5
	var rz2: float = ab.size.z * 0.5
	# 从中心沿 dir 走到 AABB 边界的距离
	var tx: float = rx2 / maxf(absf(dir.x), 0.001)
	var tz: float = rz2 / maxf(absf(dir.y), 0.001)
	var t: float = minf(tx, tz) + EDGE_OFFSET
	var bar: float = h_floor - _data.height_at(c.x + dir.x * t, c.y + dir.y * t)
	var prev: float = INF
	for k in SAMPLE_SEGS:
		var d: float = t + float(k) * SAMPLE_STEP
		var h: float = _data.height_at(c.x + dir.x * d, c.y + dir.y * d)
		if prev != INF:
			bar = maxf(bar, prev - h)
		prev = h
	return bar


## 地坪顶面高度：在地坪 AABB 内打 9 个点向下射线，取命中高度的中位数。
func _floor_height(st: PhysicsDirectSpaceState3D, ab: AABB) -> float:
	var vals: Array[float] = []
	for gz in range(3):
		for gx in range(3):
			var x: float = ab.position.x + (float(gx) + 0.5) / 3.0 * ab.size.x
			var z: float = ab.position.z + (float(gz) + 0.5) / 3.0 * ab.size.z
			var q := PhysicsRayQueryParameters3D.new()
			q.from = Vector3(x, ab.end.y + 1.0, z)
			q.to = Vector3(x, ab.position.y - 1.0, z)
			q.collide_with_bodies = true
			q.collide_with_areas = false
			q.collision_mask = 0xFFFFFFFF
			var r := st.intersect_ray(q)
			if r.is_empty():
				continue
			if (r["normal"] as Vector3).y < MIN_NORMAL_Y:
				continue
			vals.append((r["position"] as Vector3).y)
	if vals.size() < 3:
		return NAN
	vals.sort()
	return vals[vals.size() / 2]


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
		added += 1
	print("[entry] 物理空间: %d 个刚体 / %d 份 trimesh" % [added, _shapes.size()])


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
	PhysicsServer3D.free_rid(_space)
