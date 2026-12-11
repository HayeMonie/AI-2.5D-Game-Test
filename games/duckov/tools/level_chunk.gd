extends SceneTree
## MAP.0 / M-14 —— 碰撞层切块：把整图 `<id>_collision.scn` 按 chunk_size 网格
## 拆成若干块场景 + 一份块清单，给 `LevelStreamer` 用。
##
## 为什么从碰撞层开始（架构文档 §7 步 1）：碰撞是最大的一块（level34 45 MB /
## level10 33 MB），而且它没有遮挡淡出的耦合 —— 渲染层切块要动
## `level_render.gd` 的实例回填与 `level_occlusion.gd` 的网格表，风险不在一个量级。
## 这一步做完，渲染层仍是一次性加载，游戏行为不变。
##
## 切块不重新烘焙：碰撞体的 shape / transform / 开凿结果全部沿用整图产物，
## 这里只做"重新装箱"。所以判据是**体数守恒**（块体数之和 == 整图体数），
## 由 `level_stream_audit.gd` 把关。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/level_chunk.gd -- --all
##   ... -- --level level10 [--chunk-size 128] [--force] [--dry]
## 产物：
##   scenes/levels/<id>/chunks/<id>_collision_<cx>_<cz>.scn
##   data/levels/<id>_chunks.tres（LevelChunkLib）
## 报告：tools/_out/level/<id>/chunks.csv / chunks.json

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
const LevelChunkLib := preload("res://games/duckov/scripts/level/level_chunk_lib.gd")
const COLLISION_SCRIPT := "res://games/duckov/scripts/level_collision.gd"

var _all := false
var _one := ""
var _dry := false
var _force := false
var _size_override := 0.0
var _ids: Array[String] = []
var _done := 0
var _blocks := 0
var _bodies := 0
var _skipped: Array[String] = []
var _errors: Array[String] = []


func _init() -> void:
	_all = _has("--all")
	_dry = _has("--dry")
	_force = _has("--force")
	_one = _arg("--level", "")
	var sz := _arg("--chunk-size", "")
	if not sz.is_empty():
		_size_override = sz.to_float()
	if _all:
		for c in LevelRegistry.all():
			_ids.append((c as LevelConfig).id)
	elif not _one.is_empty():
		_ids.append(_one)
	else:
		_ids.append(LevelRegistry.current_id())
	for id in _ids:
		_run_one(id)
	print("[chunk] 图=%d 切块=%d 块=%d 体=%d 跳过=[%s]" % [
		_ids.size(), _done, _blocks, _bodies, ", ".join(_skipped)])
	for e in _errors:
		print("[chunk] 错误：%s" % e)
	quit(1 if not _errors.is_empty() else 0)


# ---------- 一张图 ----------


func _run_one(id: String) -> void:
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		_skipped.append("%s(无配置)" % id)
		return
	if id == "world":
		_skipped.append("world(拼图世界)")
		return
	if not FileAccess.file_exists(cfg.collision_out):
		_skipped.append("%s(无碰撞产物)" % id)
		return
	if not _force and FileAccess.file_exists(cfg.chunk_lib_out()):
		_skipped.append("%s(已有清单)" % id)
		return
	var size := _size_override if _size_override > 0.0 else cfg.collision_spec.chunk_size as float
	var t0 := Time.get_ticks_msec()
	var ps: PackedScene = load(cfg.collision_out)
	if ps == null:
		_errors.append("%s 碰撞层读不出来：%s" % [id, cfg.collision_out])
		return
	var inst: Node = ps.instantiate()
	if inst == null:
		_errors.append("%s 碰撞层实例化失败" % id)
		return
	var src_bodies := inst.get("collision_bodies") as int
	var src_tris := inst.get("collision_coverage_triangles") as int
	var spawn := inst.get("spawn_position") as Vector3
	var base_xf: Transform3D = inst.transform
	# 被门洞开凿过的碰撞体：门洞判定靠它们，切块时一个都不许拆开（架构文档 §3.3 第 2 条）
	var carved := _carved_names(cfg.carve_report())

	# 1) 归块：按**碰撞体世界 AABB 的中心点**归（架构文档 §3.3 第 1 条）
	var groups: Dictionary = {}
	var bodies: Array[Node] = []
	var whole_min := Vector2(INF, INF)
	var whole_max := Vector2(-INF, -INF)
	var re_door := RegEx.create_from_string(cfg.mesh_rules.door_regex as String)
	for ch in inst.get_children():
		var b: Node3D = ch as Node3D
		if not (b is StaticBody3D):
			continue
		var ab := _world_aabb(b)
		if ab.size.x <= 0.0 and ab.size.y <= 0.0 and ab.size.z <= 0.0:
			continue
		var c := ab.get_center()
		whole_min.x = minf(whole_min.x, ab.position.x)
		whole_min.y = minf(whole_min.y, ab.position.z)
		whole_max.x = maxf(whole_max.x, ab.end.x)
		whole_max.y = maxf(whole_max.y, ab.end.z)
		var cx := int(floor(c.x / size))
		var cz := int(floor(c.z / size))
		var key := "%d,%d" % [cx, cz]
		if not groups.has(key):
			groups[key] = {"cx": cx, "cz": cz, "bodies": [], "tris": 0, "doors": 0,
				"min": Vector2(INF, INF), "max": Vector2(-INF, -INF),
				"miny": INF, "maxy": -INF, "carved_names": []}
		var g: Dictionary = groups[key] as Dictionary
		(g["bodies"] as Array).append(b)
		g["tris"] = (g["tris"] as int) + _tris_of(b)
		g["miny"] = minf(g["miny"] as float, ab.position.y)
		g["maxy"] = maxf(g["maxy"] as float, ab.end.y)
		var src_name := b.get_meta("src_mesh", b.name) as String
		if re_door.search(src_name) != null:
			g["doors"] = (g["doors"] as int) + 1
		if carved.has(src_name):
			(g["carved_names"] as Array).append(src_name)
		g["min"] = Vector2(minf((g["min"] as Vector2).x, ab.position.x),
			minf((g["min"] as Vector2).y, ab.position.z))
		g["max"] = Vector2(maxf((g["max"] as Vector2).x, ab.end.x),
			maxf((g["max"] as Vector2).y, ab.end.z))
		bodies.append(b)

	# 2) 逐块装箱写盘（碰撞体搬家，shape / transform 一律不动）
	var lib := LevelChunkLib.new()
	lib.level_id = id
	lib.chunk_size = size
	lib.source = cfg.collision_out
	lib.source_bodies = src_bodies
	lib.source_tris = src_tris
	lib.carved_total = carved.size()
	lib.whole_min = whole_min
	lib.whole_max = whole_max
	var keys: Array[String] = []
	for k in groups.keys():
		keys.append(k as String)
	keys.sort()
	var csv: Array[String] = ["cx,cz,bodies,tris,doors,carved,min_x,min_z,max_x,max_z,bytes,path"]
	var total_bytes := 0
	for key in keys:
		var g: Dictionary = groups[key] as Dictionary
		var cx := g["cx"] as int
		var cz := g["cz"] as int
		var path := cfg.chunk_scene(cx, cz)
		var bytes := 0
		var n_bodies := (g["bodies"] as Array).size()
		var spawn_here := _in_grid(spawn, cx, cz, size)
		if _dry:
			print("[chunk] DRY 不写盘：%s 体=%d 三角=%d" % [path, n_bodies, g["tris"] as int])
		else:
			var root := Node3D.new()
			root.name = "%sCollision_%d_%d" % [id, cx, cz]
			root.set_script(load(COLLISION_SCRIPT))
			root.transform = base_xf
			for b in (g["bodies"] as Array):
				var node := b as Node
				inst.remove_child(node)
				# 先摘掉旧 owner 再挂到块 root 下，否则引擎会警告 owner 不一致，
				# pack 出来的场景也可能漏子节点
				node.owner = null
				root.add_child(node)
				node.owner = root
				for sub in node.get_children():
					(sub as Node).owner = root
			root.set("collision_bodies", n_bodies)
			root.set("collision_triangles", g["tris"] as int)
			root.set("collision_coverage_triangles", g["tris"] as int)
			root.set("collision_chunks", 1)
			root.set("level_min_y", g["miny"] as float)
			root.set("level_max_y", g["maxy"] as float)
			root.set("spawn_position", spawn if spawn_here else Vector3.ZERO)
			DirAccess.make_dir_recursive_absolute(
				ProjectSettings.globalize_path(cfg.chunk_dir()))
			var out := PackedScene.new()
			out.pack(root)
			var err := ResourceSaver.save(out, path)
			if err != OK:
				_errors.append("%s 写盘失败(%d)：%s" % [id, err, path])
			root.free()
			bytes = FileAccess.get_size(path) if FileAccess.file_exists(path) else 0
		total_bytes += bytes
		lib.chunks.append({
			"cx": cx, "cz": cz,
			"min": g["min"], "max": g["max"],
			"bodies": n_bodies, "tris": g["tris"] as int, "doors": g["doors"] as int,
			"carved": (g["carved_names"] as Array).size(),
			"carved_names": g["carved_names"],
			"bytes": bytes, "path": path,
		})
		csv.append("%d,%d,%d,%d,%d,%d,%.2f,%.2f,%.2f,%.2f,%d,%s" % [
			cx, cz, n_bodies, g["tris"] as int, g["doors"] as int,
			(g["carved_names"] as Array).size(),
			(g["min"] as Vector2).x, (g["min"] as Vector2).y,
			(g["max"] as Vector2).x, (g["max"] as Vector2).y, bytes, path])
		_blocks += 1
		_bodies += n_bodies

	# 3) 清单 + 报告
	if not _dry:
		if ResourceSaver.save(lib, cfg.chunk_lib_out()) != OK:
			_errors.append("%s 清单写盘失败：%s" % [id, cfg.chunk_lib_out()])
		_write(cfg.report_path("chunks.csv"), csv)
		_write(cfg.report_path("chunks.json"), [JSON.stringify({
			"level_id": id, "chunk_size": size, "source": cfg.collision_out,
			"source_bodies": src_bodies, "source_tris": src_tris,
			"chunk_bodies": lib.total_bodies(), "chunk_tris": lib.total_tris(),
			"chunk_doors": lib.total_doors(), "chunks": lib.chunks.size(),
			"carved_total": lib.carved_total, "carved_chunked": lib.carved_names().size(),
			"total_bytes": total_bytes,
			"whole_min": [whole_min.x, whole_min.y], "whole_max": [whole_max.x, whole_max.y],
			"elapsed_ms": Time.get_ticks_msec() - t0,
		}, "  ")])
	inst.free()
	_done += 1
	print("[chunk] %s 块=%d 体=%d/%d 三角=%d/%d 门=%d 字节=%.2f MB 用时=%dms" % [
		id, lib.chunks.size(), lib.total_bodies(), src_bodies,
		lib.total_tris(), src_tris, lib.total_doors(),
		float(total_bytes) / 1048576.0, Time.get_ticks_msec() - t0])


# ---------- 小工具 ----------


## carve.csv 里被开凿过的实例名（去重）。没有烘焙报告就返回空，门禁那条判据转跳过。
func _carved_names(path: String) -> Dictionary:
	var out: Dictionary = {}
	var abs := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(abs):
		return out
	var f := FileAccess.open(abs, FileAccess.READ)
	if f == null:
		return out
	var head := true
	while not f.eof_reached():
		var line := f.get_csv_line()
		if head:
			head = false
			continue
		if line.size() > 0 and not (line[0] as String).is_empty():
			out[line[0] as String] = true
	f.close()
	return out


## 碰撞体的世界 AABB（faces 是局部或世界坐标取决于有没有开凿过，统一按 body 变换走）
func _world_aabb(b: Node3D) -> AABB:
	# 开凿过的 body：transform 是 IDENTITY、faces 已经是世界坐标；
	# 没开凿的：transform 是实例变换、faces 是局部坐标。两种都要乘上 body 的变换。
	var body_xf: Transform3D = b.transform
	for ch in b.get_children():
		if not (ch is CollisionShape3D):
			continue
		var sh: Shape3D = (ch as CollisionShape3D).shape
		if sh == null or not (sh is ConcavePolygonShape3D):
			continue
		var faces := (sh as ConcavePolygonShape3D).get_faces()
		var xf: Transform3D = body_xf * (ch as Node3D).transform
		var mnx := INF
		var mny := INF
		var mnz := INF
		var mxx := -INF
		var mxy := -INF
		var mxz := -INF
		for i in faces.size():
			var p: Vector3 = xf * faces[i]
			if p.x < mnx:
				mnx = p.x
			if p.y < mny:
				mny = p.y
			if p.z < mnz:
				mnz = p.z
			if p.x > mxx:
				mxx = p.x
			if p.y > mxy:
				mxy = p.y
			if p.z > mxz:
				mxz = p.z
		if faces.size() > 0:
			return AABB(Vector3(mnx, mny, mnz), Vector3(mxx - mnx, mxy - mny, mxz - mnz))
	return AABB()


func _tris_of(b: Node3D) -> int:
	var n := 0
	for ch in b.get_children():
		if not (ch is CollisionShape3D):
			continue
		var sh: Shape3D = (ch as CollisionShape3D).shape
		if sh == null or not (sh is ConcavePolygonShape3D):
			continue
		n += (sh as ConcavePolygonShape3D).get_faces().size() / 3
	return n


## 出生点落在哪一块：那块的 spawn_position 才是真值，其余块留 0
func _in_grid(p: Vector3, cx: int, cz: int, size: float) -> bool:
	var x0 := float(cx) * size
	var z0 := float(cz) * size
	return p.x >= x0 and p.x <= x0 + size and p.z >= z0 and p.z <= z0 + size


func _write(path: String, lines: Array[String]) -> void:
	var abs := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	var f := FileAccess.open(abs, FileAccess.WRITE)
	if f == null:
		_errors.append("报告写盘失败：%s" % path)
		return
	for l in lines:
		f.store_line(l)
	f.close()


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
