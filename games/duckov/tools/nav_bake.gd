extends Node3D
## AID.1 / A-01 A-02 A-05：整图分块导航烘焙（三种 agent 尺寸）+ 掩体点采样。
##
## 用法（任选其一，可同时开多个进程并行：每块靠"建目录"原子认领，互不重复）：
##   MagicLomix: run_scene headless res://games/duckov/tools/nav_bake.tscn
##   CLI:        godot --headless --path <proj> res://games/duckov/tools/nav_bake.tscn -- --only=0,0,3,3 --force
## 可选作业文件 res://tools/_out/nav/bake_job.json：
##   {"only": [cx0, cz0, cx1, cz1], "force": false, "cover": true}
## 断点续跑：产物已存在且没 force 的块直接跳过；认领目录在 tools/_out/nav/claims/，
## 进程被杀后要重跑那几块，删掉对应认领目录即可。
##
## 产物：data/nav/world/<size>/nav_<size>_<cx>_<cz>.res、data/nav/world/cover/cover_<cx>_<cz>.json、
## data/nav/world/nav_manifest.json；报告 tools/_out/nav/bake_<pid>.csv、progress_<pid>.txt。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavSource := preload("res://games/duckov/scripts/nav/nav_source.gd")

const COLLISION := "res://games/duckov/scenes/world_collision.scn"
const TERRAIN := "res://games/duckov/data/terrain_height_world.res"
const CLAIM_DIR := "res://tools/_out/nav/claims"
const JOB := "res://tools/_out/nav/bake_job.json"
## 出生点（排序用：先烘出生点周边，最早能验收）
const SPAWN := Vector2(220.0, -620.0)

## 掩体采样：射线高度（蹲姿 / 站姿）、探测距离、方向数、每块保留数与最小间距
const COVER_LOW := 0.9
const COVER_HIGH := 1.6
const COVER_PROBE := 1.6
const COVER_DIRS := 8
const COVER_KEEP := 32
const COVER_SPACING := 3.0

var _opts := {"only": [], "force": false, "cover": true}
var _tasks: Array[Vector2i] = []
var _buckets := {}
var _terrain: Resource = null
var _collision: Node = null
var _phase := 0
var _frames := 0
var _done := 0
var _skipped := 0
var _report: FileAccess = null
var _tag := ""
var _t_start := 0


func _ready() -> void:
	_tag = str(OS.get_process_id())
	_t_start = Time.get_ticks_msec()
	_read_opts()
	DirAccess.make_dir_recursive_absolute(_abs(NavDefs.REPORT_DIR))
	DirAccess.make_dir_recursive_absolute(_abs(CLAIM_DIR))
	DirAccess.make_dir_recursive_absolute(_abs(NavDefs.COVER_DIR))
	for s in NavDefs.SIZES:
		DirAccess.make_dir_recursive_absolute(_abs(NavDefs.OUT_DIR + "/" + s))
	_report = FileAccess.open("%s/bake_%s.csv" % [NavDefs.REPORT_DIR, _tag], FileAccess.WRITE)
	_report.store_line("cx,cz,tris_in,src_ms,size,polys,verts,bake_ms,cover")
	_log("开始 opts=%s" % str(_opts))
	_collision = (load(COLLISION) as PackedScene).instantiate()
	add_child(_collision)
	_terrain = load(TERRAIN)
	if _opts["cover"]:
		_add_terrain_body()
	_log("碰撞层与地形已加载 %d ms" % (Time.get_ticks_msec() - _t_start))


func _physics_process(_delta: float) -> void:
	_frames += 1
	match _phase:
		0:
			# 等几帧让物理体进空间（掩体射线要用）
			if _frames < 6:
				return
			_build_tasks()
			var t0 := Time.get_ticks_msec()
			var only := {}
			for c in _tasks:
				only[c] = true
			_buckets = NavSource.bucket_shapes(_collision, only)
			_log("归集 %d 块几何 %d ms，待处理 %d 块" % [_buckets.size(), Time.get_ticks_msec() - t0, _tasks.size()])
			_phase = 1
		1:
			if _tasks.is_empty():
				_finish()
				_phase = 2
				return
			var c: Vector2i = _tasks.pop_front()
			if not _claim(c):
				_skipped += 1
				return
			_bake_chunk(c)
			_done += 1
			_progress(c)
		_:
			pass


func _read_opts() -> void:
	if FileAccess.file_exists(JOB):
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(JOB))
		if v is Dictionary:
			for k in (v as Dictionary):
				_opts[k] = (v as Dictionary)[k]
	for a in OS.get_cmdline_user_args():
		if a == "--force":
			_opts["force"] = true
		elif a == "--no-cover":
			_opts["cover"] = false
		elif a.begins_with("--only="):
			var parts := a.substr(7).split(",")
			if parts.size() == 4:
				_opts["only"] = [int(parts[0]), int(parts[1]), int(parts[2]), int(parts[3])]


func _build_tasks() -> void:
	var only: Array = _opts.get("only", []) as Array
	for c in NavDefs.all_chunks():
		if only.size() == 4 and (c.x < int(only[0]) or c.y < int(only[1]) or c.x > int(only[2]) or c.y > int(only[3])):
			continue
		if not bool(_opts["force"]) and _chunk_done(c):
			continue
		_tasks.append(c)
	_tasks.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return NavDefs.chunk_rect(a).get_center().distance_squared_to(SPAWN) \
			< NavDefs.chunk_rect(b).get_center().distance_squared_to(SPAWN))


## 这一块三种尺寸都烘过了吗（空块也会留一个空 navmesh 文件做"烘过"的标记）
func _chunk_done(c: Vector2i) -> bool:
	for s in NavDefs.SIZES:
		if not FileAccess.file_exists(NavDefs.navmesh_path(s, c)):
			return false
	return true


## 原子认领：目录已存在 = 别的进程拿走了
func _claim(c: Vector2i) -> bool:
	var err := DirAccess.make_dir_absolute(_abs("%s/%d_%d" % [CLAIM_DIR, c.x, c.y]))
	return err == OK


func _bake_chunk(c: Vector2i) -> void:
	var t0 := Time.get_ticks_msec()
	var pieces: Array = _buckets.get(c, []) as Array
	var tris := NavSource.tri_count(pieces)
	var sg := NavSource.build_source(pieces, _terrain, c)
	var src_ms := Time.get_ticks_msec() - t0
	_buckets.erase(c)
	var duck_nm: NavigationMesh = null
	for s in NavDefs.SIZES:
		var t1 := Time.get_ticks_msec()
		var nm := NavDefs.make_navmesh(s, c)
		if sg.has_data():
			NavigationServer3D.bake_from_source_geometry_data(nm, sg, Callable())
		var ms := Time.get_ticks_msec() - t1
		nm.resource_name = "nav_%s_%d_%d" % [s, c.x, c.y]
		var err := ResourceSaver.save(nm, NavDefs.navmesh_path(s, c), ResourceSaver.FLAG_COMPRESS)
		if err != OK:
			push_error("[nav_bake] 存盘失败 %s err=%d" % [NavDefs.navmesh_path(s, c), err])
		if s == "duck":
			duck_nm = nm
		var covers := -1
		if s == "duck" and bool(_opts["cover"]):
			covers = _sample_cover(c, nm)
		_report.store_line("%d,%d,%d,%d,%s,%d,%d,%d,%d" % [c.x, c.y, tris, src_ms, s,
			nm.get_polygon_count(), nm.get_vertices().size(), ms, covers])
	_report.flush()
	_log("块 (%d,%d) 三角 %d 源 %d ms 总 %d ms duck_polys=%d" % [c.x, c.y, tris, src_ms,
		Time.get_ticks_msec() - t0, duck_nm.get_polygon_count() if duck_nm != null else 0])


# ---------------------------------------------------------------- A-05 掩体点

## 候选 = 导航网格的边界边中点（贴墙的那一圈，已经让出了 agent 半径）。
## 每个候选朝 8 个方向打两根水平射线（蹲高 / 站高），蹲高打中 ≥1 方向才算掩体；
## 站高也打中 = 全掩体（可站着躲），否则是半掩体（得蹲，或探头射击）。
## 评分 = 0.6 × 命中方向占比 + 全掩体 0.4 / 半掩体 0.2。按分取前 COVER_KEEP，间距 ≥ COVER_SPACING。
func _sample_cover(c: Vector2i, nm: NavigationMesh) -> int:
	var st := get_world_3d().direct_space_state
	var verts := nm.get_vertices()
	var edge_count := {}
	for pi in nm.get_polygon_count():
		var poly := nm.get_polygon(pi)
		for k in poly.size():
			var a := poly[k]
			var b := poly[(k + 1) % poly.size()]
			var key := Vector2i(mini(a, b), maxi(a, b))
			edge_count[key] = int(edge_count.get(key, 0)) + 1
	var rect := NavDefs.chunk_rect(c).grow(-0.5)
	var cands: Array = []
	for key in edge_count:
		if int(edge_count[key]) != 1:
			continue
		var e := key as Vector2i
		var m := (verts[e.x] + verts[e.y]) * 0.5
		if not rect.has_point(Vector2(m.x, m.z)):
			continue
		cands.append(m)
		# 长边再补两个四分点，免得一整面长墙只有一个候选
		if verts[e.x].distance_to(verts[e.y]) > 4.0:
			cands.append(verts[e.x].lerp(verts[e.y], 0.25))
			cands.append(verts[e.x].lerp(verts[e.y], 0.75))
	var scored: Array = []
	for p in cands:
		var foot := _ground_at(st, p as Vector3)
		if is_nan(foot):
			continue
		var base := Vector3((p as Vector3).x, foot, (p as Vector3).z)
		var hits := 0
		var full := false
		var normal := Vector2.ZERO
		for d in COVER_DIRS:
			var ang := TAU * float(d) / float(COVER_DIRS)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			if _ray(st, base + Vector3(0.0, COVER_LOW, 0.0), dir * COVER_PROBE):
				hits += 1
				normal -= Vector2(dir.x, dir.z)
				if _ray(st, base + Vector3(0.0, COVER_HIGH, 0.0), dir * COVER_PROBE):
					full = true
		if hits == 0 or hits >= COVER_DIRS - 1:
			# 四面都被挡的是缝隙 / 柱子里，不是能用的掩体
			continue
		var score := 0.6 * float(hits) / float(COVER_DIRS) + (0.4 if full else 0.2)
		scored.append({"p": base, "n": normal.normalized(), "s": score, "full": full})
	scored.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float((a as Dictionary)["s"]) > float((b as Dictionary)["s"]))
	var kept: Array = []
	for e in scored:
		var ok := true
		for k2 in kept:
			if ((k2 as Dictionary)["p"] as Vector3).distance_to((e as Dictionary)["p"] as Vector3) < COVER_SPACING:
				ok = false
				break
		if ok:
			kept.append(e)
			if kept.size() >= COVER_KEEP:
				break
	var rows: Array = []
	for e in kept:
		var d := e as Dictionary
		var p := d["p"] as Vector3
		var n := d["n"] as Vector2
		rows.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01),
			snappedf(n.x, 0.01), snappedf(n.y, 0.01), snappedf(float(d["s"]), 0.01), 1 if d["full"] else 0])
	var f := FileAccess.open(NavDefs.cover_path(c), FileAccess.WRITE)
	f.store_string(JSON.stringify({"chunk": [c.x, c.y], "fields": ["x", "y", "z", "nx", "nz", "score", "full"], "points": rows}))
	f.close()
	return rows.size()


func _ground_at(st: PhysicsDirectSpaceState3D, p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 1.0, 0.0), p - Vector3(0.0, 2.5, 0.0))
	var hit := st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


func _ray(st: PhysicsDirectSpaceState3D, from: Vector3, delta: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, from + delta)
	q.hit_back_faces = true
	return not st.intersect_ray(q).is_empty()


## 地形碰撞（掩体射线要能打到坡），照 terrain.gd 的 HeightMapShape3D 摆法
func _add_terrain_body() -> void:
	if _terrain == null:
		return
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var sh := HeightMapShape3D.new()
	sh.map_width = _terrain.width
	sh.map_depth = _terrain.depth
	sh.map_data = _terrain.heights
	col.shape = sh
	var cell: float = _terrain.cell_size
	col.scale = Vector3(cell, 1.0, cell)
	col.position = Vector3(
		(_terrain.world_rect as Rect2).position.x + cell * float(_terrain.width - 1) * 0.5, 0.0,
		(_terrain.world_rect as Rect2).position.y + cell * float(_terrain.depth - 1) * 0.5)
	body.add_child(col)
	add_child(body)


# ---------------------------------------------------------------- 收尾

func _progress(c: Vector2i) -> void:
	var f := FileAccess.open("%s/progress_%s.txt" % [NavDefs.REPORT_DIR, _tag], FileAccess.WRITE)
	f.store_string("pid=%s done=%d skipped=%d left=%d last=%d,%d elapsed_s=%d\n" % [
		_tag, _done, _skipped, _tasks.size(), c.x, c.y, (Time.get_ticks_msec() - _t_start) / 1000])
	f.close()


func _finish() -> void:
	write_manifest()
	_log("完成：本进程烘 %d 块，跳过 %d 块，耗时 %d s" % [_done, _skipped, (Time.get_ticks_msec() - _t_start) / 1000])
	var f := FileAccess.open("%s/progress_%s.txt" % [NavDefs.REPORT_DIR, _tag], FileAccess.WRITE)
	f.store_string("pid=%s done=%d skipped=%d left=0 finished=1 elapsed_s=%d\n" % [
		_tag, _done, _skipped, (Time.get_ticks_msec() - _t_start) / 1000])
	f.close()
	if _report != null:
		_report.close()
	get_tree().quit()


## 扫产物目录写清单：哪些块烘过、哪些块有多边形。幂等，最后一个收尾的进程写全量。
static func write_manifest() -> void:
	var sizes := {}
	for s in NavDefs.SIZES:
		var baked: Array = []
		var nonempty: Array = []
		for c in NavDefs.all_chunks():
			var p := NavDefs.navmesh_path(s, c)
			if not FileAccess.file_exists(p):
				continue
			baked.append([c.x, c.y])
			var nm := load(p) as NavigationMesh
			if nm != null and nm.get_polygon_count() > 0:
				nonempty.append([c.x, c.y])
		sizes[s] = {"agent": NavDefs.agent(s), "baked": baked, "nonempty": nonempty}
	var data := {
		"level": NavDefs.LEVEL_ID, "origin": [NavDefs.ORIGIN.x, NavDefs.ORIGIN.y],
		"chunk": NavDefs.CHUNK, "nx": NavDefs.NX, "nz": NavDefs.NZ, "border": NavDefs.BORDER,
		"cell_height": NavDefs.CELL_HEIGHT, "sizes": sizes,
		"generated": Time.get_datetime_string_from_system(),
	}
	var f := FileAccess.open(NavDefs.MANIFEST, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()


func _log(msg: String) -> void:
	print("[nav_bake %s] %s" % [_tag, msg])
	var f := FileAccess.open("%s/log_%s.txt" % [NavDefs.REPORT_DIR, _tag], FileAccess.READ_WRITE \
		if FileAccess.file_exists("%s/log_%s.txt" % [NavDefs.REPORT_DIR, _tag]) else FileAccess.WRITE)
	f.seek_end()
	f.store_line("[%d s] %s" % [(Time.get_ticks_msec() - _t_start) / 1000, msg])
	f.close()


func _abs(p: String) -> String:
	return ProjectSettings.globalize_path(p)
