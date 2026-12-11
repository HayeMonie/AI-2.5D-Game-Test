extends SceneTree
## MAP.0 / M-14 —— 切块与流式加载门禁（CI 里叫 `map0_stream`）。
##
## 判据都挑"便宜且能证伪"的（架构文档 §6）：
##   1) 块内容 AABB 的并集要盖住整图碰撞体的 AABB，且每块内容要与自己的网格矩形相交
##      —— 用网格矩形并集判覆盖会误报：碰撞体按中心归块，边缘会溢出网格（level10 踩过）
##   2) 块之间不重叠、索引不重复 —— 重叠 = 实例重复，总数不守恒
##   3) 切块体数 / 覆盖三角 == 整图产物 —— 唯一一条能一次证伪"切错了"的检查
##   4) 被门洞开凿过的碰撞体一个都不许跨块 —— 拆开了门洞判定就废
##   5) 模拟玩家走遍每一块（网格中心 + 四内角），脚下那块必须已经加载
## 另外做一次真加载抽样（随机 1 块），证明清单里的路径与体数不是纸面数字。
##
## `--deep` 是最硬的一条：从整图产物重算归块，逐块比对体数。默认不开（慢）。
## `--bench` 是步 0 埋点：整图 vs 3×3 块的加载耗时与静态内存。
## `--leak` 只跑泄漏回归：同一片 3×3 反复 load→unload_all，判"每轮清空"与
##   "跨轮卸载后内存收敛"。默认也跑（挂在判据 7），加这个开关只是跳过其余判据。
##
## `world` 是另一条线的拼图世界（level34 沙漠 + level10 农场镇），本工具不碰。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/level_stream_audit.gd -- --all
##   ... -- --level level10 [--deep] [--bench] [--leak]
## 报告：tools/_out/level/<id>/stream_bench.json（仅 --bench）

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
const LevelChunkLib := preload("res://games/duckov/scripts/level/level_chunk_lib.gd")
const LevelStreamer := preload("res://games/duckov/scripts/level_streamer.gd")

## 泄漏回归的轮数与阈值（不写死在断言里，方便调档）：
## 反复进出同一片 3×3，第一轮会把 PackedScene 拉进资源缓存（一次性、合法），
## 所以"收敛"看的是第 2 轮起卸载后的静态内存增量，容差取"绝对值"与
## "首轮常驻内存的比例"两者中较大的那个 —— 小图不被 2 MB 卡死，大图不被比例放水。
const LEAK_ROUNDS := 3
const LEAK_MEM_SLACK_MB := 2.0
const LEAK_MEM_RATIO := 0.1

var _all := false
var _one := ""
var _bench := false
var _deep := false
var _leak := false
var _ids: Array[String] = []
var _passed := 0
var _failed := 0
var _red := 0
var _skipped: Array[String] = []


func _init() -> void:
	_all = _has("--all")
	_bench = _has("--bench")
	_deep = _has("--deep")
	_leak = _has("--leak")
	_one = _arg("--level", "")
	if _all:
		for c in LevelRegistry.all():
			_ids.append((c as LevelConfig).id)
	elif not _one.is_empty():
		_ids.append(_one)
	else:
		_ids.append(LevelRegistry.current_id())
	for id in _ids:
		_run_one(id)
	print("[stream] 图=%d 通过=%d 失败=%d 红=%d 跳过=[%s]" % [
		_ids.size(), _passed, _failed, _red, ", ".join(_skipped)])
	quit(1 if _failed > 0 else 0)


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
	if not FileAccess.file_exists(cfg.chunk_lib_out()):
		_skipped.append("%s(未切块)" % id)
		return
	var lib: LevelChunkLib = load(cfg.chunk_lib_out())
	if lib == null:
		_failed += 1
		_red += 1
		print("[stream] %s FAIL 块清单读不出来：%s" % [id, cfg.chunk_lib_out()])
		return
	if _bench:
		_run_bench(cfg, lib)
		return
	var reds: Array[String] = []
	if not _leak:
		reds.append_array(_check_cover(lib))
		reds.append_array(_check_unique(lib))
		reds.append_array(_check_conservation(lib))
		reds.append_array(_check_carved(lib))
		reds.append_array(_check_files(lib))
		reds.append_array(_check_walk(lib, id))
		reds.append_array(_check_real_load(lib))
		if _deep:
			reds.append_array(_check_deep(cfg, lib))
	reds.append_array(_check_leak(lib))
	if reds.is_empty():
		_passed += 1
		print("[stream] %s PASS 块=%d 体=%d/%d 三角=%d/%d 开凿=%d/%d 字节=%.2f MB" % [
			id, lib.chunks.size(), lib.total_bodies(), lib.source_bodies,
			lib.total_tris(), lib.source_tris, lib.carved_names().size(),
			lib.carved_total, float(lib.total_bytes()) / 1048576.0])
	else:
		_failed += 1
		_red += reds.size()
		print("[stream] %s FAIL 红=%d" % [id, reds.size()])
		for r in reds:
			print("[stream]   红：%s" % r)


# ---------- 判据 ----------


## 判据 1：块内容 AABB 的并集要盖住整图，且每块内容要与自己的网格矩形相交。
## 不能用网格矩形并集：碰撞体按中心归块，边缘会溢出网格，并集反而漏掉图的最外圈。
func _check_cover(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	if lib.chunks.is_empty():
		return ["块清单是空的"]
	var umin := Vector2(INF, INF)
	var umax := Vector2(-INF, -INF)
	var off := 0
	var off_keys: Array[String] = []
	for c in lib.chunks:
		var cx := c["cx"] as int
		var cz := c["cz"] as int
		if not c.has("min") or not c.has("max"):
			out.append("块 %d,%d 缺 min/max 字段" % [cx, cz])
			continue
		var mn: Vector2 = c["min"] as Vector2
		var mx: Vector2 = c["max"] as Vector2
		umin.x = minf(umin.x, mn.x)
		umin.y = minf(umin.y, mn.y)
		umax.x = maxf(umax.x, mx.x)
		umax.y = maxf(umax.y, mx.y)
		var gr := lib.grid_rect(cx, cz)
		var hit := not (mx.x < gr.position.x or mn.x > gr.end.x
			or mx.y < gr.position.y or mn.y > gr.end.y)
		if not hit:
			off += 1
			if off_keys.size() < 5:
				off_keys.append("%d,%d" % [cx, cz])
	if off > 0:
		out.append("有 %d 块的内容与自己的网格矩形不相交（例：%s）" % [
			off, ", ".join(off_keys)])
	var wmin: Vector2 = lib.whole_min
	var wmax: Vector2 = lib.whole_max
	var covered := (wmin.x >= umin.x - 0.01 and wmin.y >= umin.y - 0.01
		and wmax.x <= umax.x + 0.01 and wmax.y <= umax.y + 0.01)
	if not covered:
		out.append("块并集没盖住整图：块=[%.1f,%.1f]-[%.1f,%.1f] 图=[%.1f,%.1f]-[%.1f,%.1f]" % [
			umin.x, umin.y, umax.x, umax.y, wmin.x, wmin.y, wmax.x, wmax.y])
	return out


## 判据 2：块索引不重复（网格矩形天然不重叠，重复就说明装箱逻辑错了）
func _check_unique(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	var seen: Dictionary = {}
	for c in lib.chunks:
		var k := "%d,%d" % [c["cx"] as int, c["cz"] as int]
		if seen.has(k):
			out.append("块索引重复：%s" % k)
		seen[k] = true
	return out


## 判据 3：体数与覆盖三角守恒
func _check_conservation(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	if lib.total_bodies() != lib.source_bodies:
		out.append("体数不守恒：块=%d 整图=%d" % [lib.total_bodies(), lib.source_bodies])
	if lib.total_tris() != lib.source_tris:
		out.append("覆盖三角不守恒：块=%d 整图=%d" % [lib.total_tris(), lib.source_tris])
	return out


## 判据 4：被门洞开凿过的碰撞体一个都不许跨块
func _check_carved(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	var names := lib.carved_names()
	if lib.carved_total == 0:
		return out
	if names.size() != lib.carved_total:
		out.append("开凿体数对不上：块清单去重=%d carve.csv=%d" % [names.size(), lib.carved_total])
	var total := 0
	for c in lib.chunks:
		total += c.get("carved", 0) as int
	if total != lib.carved_total:
		out.append("开凿体被跨块拆分：块内合计=%d 应为=%d" % [total, lib.carved_total])
	return out


## 判据 5 的前置：清单里写的路径真的在
func _check_files(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	for c in lib.chunks:
		var p := c.get("path", "") as String
		if p.is_empty() or not FileAccess.file_exists(p):
			out.append("块场景缺失：%s" % p)
	return out


## 判据 5：模拟玩家走遍每一块（网格中心 + 四内角），脚下那块必须在。
## 只采已有块的网格内部点：空网格本来就没有碰撞体，采它只会假红。
func _check_walk(lib: LevelChunkLib, id: String) -> Array[String]:
	var out: Array[String] = []
	var s: Node = LevelStreamer.new()
	s.set("lib", lib)
	s.set("simulate", true)
	s.set("load_radius", 1)
	s.set("keep_radius", 2)
	root.add_child(s)
	var inset := 1.0
	var samples := 0
	var misses := 0
	var missed_keys: Array[String] = []
	for c in lib.chunks:
		var gr := lib.grid_rect(c["cx"] as int, c["cz"] as int)
		var pts: Array[Vector3] = []
		pts.append(Vector3(gr.get_center().x, 0.0, gr.get_center().y))
		pts.append(Vector3(gr.position.x + inset, 0.0, gr.position.y + inset))
		pts.append(Vector3(gr.end.x - inset, 0.0, gr.position.y + inset))
		pts.append(Vector3(gr.position.x + inset, 0.0, gr.end.y - inset))
		pts.append(Vector3(gr.end.x - inset, 0.0, gr.end.y - inset))
		for p in pts:
			samples += 1
			s.call("update", p)
			# 每帧最多一块：3×3 = 9 块，给足 11 帧
			for _i in 11:
				s.call("poll")
			var idx := lib.index_of(p)
			if not (s.call("is_loaded", idx.x, idx.y) as bool):
				misses += 1
				var k := "%d,%d" % [idx.x, idx.y]
				if not missed_keys.has(k) and missed_keys.size() < 5:
					missed_keys.append(k)
	var peak := s.call("loaded_count") as int
	var walked := s.call("stats") as Dictionary
	s.call("unload_all")
	root.remove_child(s)
	s.free()
	if misses > 0:
		out.append("行走模拟有 %d/%d 个采样点脚下没块（例：%s）" % [
			misses, samples, ", ".join(missed_keys)])
	# 迟滞生效的话，常驻块数不该超过 (2*keep+1)^2
	var cap := 25
	if peak > cap:
		out.append("常驻块数 %d 超过卸载半径上限 %d" % [peak, cap])
	elif out.is_empty():
		print("[stream]   %s 行走 采样=%d 峰值常驻=%d 加载调度=%d 卸载=%d" % [
			id, samples, peak, walked.get("loaded", 0) as int,
			walked.get("unloaded", 0) as int])
	return out


## 真加载抽样：随机抽最多 3 块真的读进来，体数与三角都要与清单一致。
## 随机而非固定，是为了让 CI 多次运行能覆盖到不同的块。
func _check_real_load(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	if lib.chunks.is_empty():
		return out
	var picks: Array[Dictionary] = []
	var want := mini(3, lib.chunks.size())
	var guard := 0
	while picks.size() < want and guard < 64:
		guard += 1
		var cand: Dictionary = lib.chunks[randi() % lib.chunks.size()] as Dictionary
		var dup := false
		for p0 in picks:
			if (p0["path"] as String) == (cand["path"] as String):
				dup = true
				break
		if not dup:
			picks.append(cand)
	for pick in picks:
		out.append_array(_load_one(lib, pick as Dictionary))
	return out


func _load_one(lib: LevelChunkLib, pick: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var ps: PackedScene = load(pick["path"] as String)
	if ps == null:
		out.append("块场景读不出来：%s" % (pick["path"] as String))
		return out
	var inst: Node = ps.instantiate()
	if inst == null:
		out.append("块场景实例化失败：%s" % (pick["path"] as String))
		return out
	var n := inst.get("collision_bodies") as int
	if n != (pick["bodies"] as int):
		out.append("块 %s 体数不符：场景=%d 清单=%d" % [
			pick["path"] as String, n, pick["bodies"] as int])
	var solid := 0
	for ch in inst.get_children():
		if ch is StaticBody3D:
			solid += 1
	if solid != n:
		out.append("块 %s 子节点数不符：%d != %d" % [pick["path"] as String, solid, n])
	var tris := inst.get("collision_coverage_triangles") as int
	if tris != (pick["tris"] as int):
		out.append("块 %s 三角不符：场景=%d 清单=%d" % [
			pick["path"] as String, tris, pick["tris"] as int])
	inst.free()
	print("[stream]   %s 真加载抽样 块=(%d,%d) 体=%d 三角=%d 字节=%d" % [
		lib.level_id, pick["cx"] as int, pick["cz"] as int, n, tris,
		pick.get("bytes", 0) as int])
	return out


## `--deep`：从整图碰撞产物重算归块，逐块比对体数 + 整图 AABB + 整图体数。
## 这是唯一一条不依赖块清单自身数字的证据（其余判据都以 source_* 为分母）。
func _check_deep(cfg: LevelConfig, lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	var ps: PackedScene = load(cfg.collision_out)
	if ps == null:
		return ["深度校验读不出整图：%s" % cfg.collision_out]
	var inst: Node = ps.instantiate()
	if inst == null:
		return ["深度校验整图实例化失败：%s" % cfg.collision_out]
	var src_bodies := inst.get("collision_bodies") as int
	var size := lib.chunk_size
	var groups: Dictionary = {}
	var wmin := Vector2(INF, INF)
	var wmax := Vector2(-INF, -INF)
	var counted := 0
	for ch in inst.get_children():
		var b := ch as Node3D
		if not (b is StaticBody3D):
			continue
		var ab := _world_aabb(b)
		if ab.size.x <= 0.0 and ab.size.y <= 0.0 and ab.size.z <= 0.0:
			continue
		var c := ab.get_center()
		wmin.x = minf(wmin.x, ab.position.x)
		wmin.y = minf(wmin.y, ab.position.z)
		wmax.x = maxf(wmax.x, ab.end.x)
		wmax.y = maxf(wmax.y, ab.end.z)
		var k := "%d,%d" % [int(floor(c.x / size)), int(floor(c.z / size))]
		groups[k] = (groups.get(k, 0) as int) + 1
		counted += 1
	inst.free()
	if src_bodies != lib.source_bodies:
		out.append("整图体数与清单不符：整图=%d 清单=%d" % [src_bodies, lib.source_bodies])
	if counted != src_bodies:
		out.append("整图可归块体数=%d 与 collision_bodies=%d 不符" % [counted, src_bodies])
	if groups.size() != lib.chunks.size():
		out.append("块数不符：重算=%d 清单=%d" % [groups.size(), lib.chunks.size()])
	var wrong := 0
	var wrong_keys: Array[String] = []
	for c in lib.chunks:
		var k := "%d,%d" % [c["cx"] as int, c["cz"] as int]
		var got := groups.get(k, -1) as int
		if got != (c["bodies"] as int):
			wrong += 1
			if wrong_keys.size() < 5:
				wrong_keys.append("%s(重算%d/清单%d)" % [
					k, got, c["bodies"] as int])
	if wrong > 0:
		out.append("有 %d 块体数与重算不符（例：%s）" % [wrong, ", ".join(wrong_keys)])
	if wmin.distance_to(lib.whole_min) > 0.01 or wmax.distance_to(lib.whole_max) > 0.01:
		out.append("整图 AABB 不符：重算=[%.1f,%.1f]-[%.1f,%.1f] 清单=[%.1f,%.1f]-[%.1f,%.1f]" % [
			wmin.x, wmin.y, wmax.x, wmax.y,
			lib.whole_min.x, lib.whole_min.y, lib.whole_max.x, lib.whole_max.y])
	if out.is_empty():
		print("[stream]   %s 深度校验 块=%d 体=%d 全部逐块对上" % [
			lib.level_id, groups.size(), counted])
	return out


# ---------- 步 0 埋点：加载预算 ----------


## 判据 7：泄漏回归。同一片 3×3 反复 load→unload_all，两条判据：
##   1) 每轮 unload_all 之后必须清空（子节点 0、loaded_count 0）—— 有残留就是漏；
##   2) 跨轮"卸载后"静态内存增量必须收敛 —— 反复进出不该越攒越多。
## 这一条补的是 M-14 的真缺口：前面的判据都只证明"切得对"，没证明"能反复进出"。
func _check_leak(lib: LevelChunkLib) -> Array[String]:
	var out: Array[String] = []
	if lib.chunks.is_empty():
		return out
	var s: Node = LevelStreamer.new()
	s.set("lib", lib)
	s.set("load_radius", 1)
	s.set("keep_radius", 2)
	root.add_child(s)
	var mid := Vector3((lib.whole_min.x + lib.whole_max.x) * 0.5, 0.0,
		(lib.whole_min.y + lib.whole_max.y) * 0.5)
	## 换一个离中心最远的块当"走出去"的目标：update() 只在跨块时才重算，
	## 不换中心的话第二轮起就是空转（实测第一轮 9 块、后两轮 0 块）。
	var c0 := lib.index_of(mid)
	var far_i := c0
	var far_d := -1
	for c in lib.chunks:
		var ci := Vector2i(c["cx"] as int, c["cz"] as int)
		var d := maxi(abs(ci.x - c0.x), abs(ci.y - c0.y))
		if d > far_d:
			far_d = d
			far_i = ci
	var fr: Rect2 = lib.grid_rect(far_i.x, far_i.y)
	var far := Vector3(fr.get_center().x, 0.0, fr.get_center().y)
	var ring := lib.ring(c0.x, c0.y, 1)
	var want := 0
	for v in ring:
		if lib.has((v as Vector2i).x, (v as Vector2i).y):
			want += 1
	var mb := 1048576.0
	var base := Performance.get_monitor(Performance.MEMORY_STATIC)
	var rest: Array[float] = []
	var held: Array[int] = []
	var r := 0
	while r < LEAK_ROUNDS:
		r += 1
		s.call("unload_all")
		s.call("update", far)
		s.call("poll")
		s.call("unload_all")
		if far_d > 0:
			s.call("update", mid)
		else:
			for v in ring:
				s.call("ensure_now", (v as Vector2i).x, (v as Vector2i).y)
		var frames := 0
		while (s.call("pending_count") as int) > 0 and frames < 256:
			s.call("poll")
			frames += 1
		held.append(s.call("loaded_count") as int)
		if (s.call("loaded_count") as int) != want:
			out.append("第 %d 轮只加载了 %d/%d 块，泄漏回归本身就是空转" % [
				r, s.call("loaded_count") as int, want])
		s.call("unload_all")
		var kids := s.get_child_count()
		if kids != 0:
			out.append("第 %d 轮 unload_all 后仍挂着 %d 个块子节点" % [r, kids])
		var lc := s.call("loaded_count") as int
		if lc != 0:
			out.append("第 %d 轮 unload_all 后 loaded_count=%d" % [r, lc])
		rest.append(Performance.get_monitor(Performance.MEMORY_STATIC))
	root.remove_child(s)
	s.free()
	var first := float(rest[0] - base) / mb
	var grow := float(rest[rest.size() - 1] - rest[0]) / mb
	var allow := maxf(LEAK_MEM_SLACK_MB, absf(first) * LEAK_MEM_RATIO)
	if grow > allow:
		out.append("反复进出后卸载残留内存 %.2fMB（首轮常驻 %.2fMB，容差 %.2fMB）" % [
			grow, first, allow])
	print("[stream]   %s 泄漏回归 轮=%d 常驻块=%s 首轮常驻=%.2fMB 卸载后增量=%.2fMB 容差=%.2fMB" % [
		lib.level_id, LEAK_ROUNDS, str(held), first, grow, allow])
	return out


## 整图一次加载 vs 3×3 块常驻：耗时与静态内存。数字落进 stream_bench.json，
## 是架构文档 §7 步 1 的收益证据，也是后面定预算的基线。
func _run_bench(cfg: LevelConfig, lib: LevelChunkLib) -> void:
	var t0 := Time.get_ticks_msec()
	var m0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var whole_ps: PackedScene = load(cfg.collision_out)
	var whole_ms := Time.get_ticks_msec() - t0
	var m1 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var whole_inst: Node = whole_ps.instantiate()
	var whole_inst_ms := Time.get_ticks_msec() - t0
	var m2 := Performance.get_monitor(Performance.MEMORY_STATIC)
	whole_inst.free()

	var s: Node = LevelStreamer.new()
	s.set("lib", lib)
	s.set("load_radius", 1)
	s.set("keep_radius", 2)
	root.add_child(s)
	var mid := Vector3((lib.whole_min.x + lib.whole_max.x) * 0.5, 0.0,
		(lib.whole_min.y + lib.whole_max.y) * 0.5)
	var c0 := lib.index_of(mid)
	var t1 := Time.get_ticks_msec()
	var m3 := Performance.get_monitor(Performance.MEMORY_STATIC)
	s.call("update", mid)
	var frames := 0
	while (s.call("pending_count") as int) > 0 and frames < 64:
		s.call("poll")
		frames += 1
	var block_ms := Time.get_ticks_msec() - t1
	var m4 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var loaded := s.call("loaded_count") as int
	var bodies_in_tree := 0
	for ch in s.get_children():
		bodies_in_tree += (ch as Node).get_child_count()
	s.call("unload_all")
	root.remove_child(s)
	s.free()

	var mb := 1048576.0
	print("[bench] %s 整图 加载=%dms 实例化=%dms 内存=%.1fMB | 3x3块 块=%d 体=%d 加载=%dms 帧=%d 内存=%.1fMB" % [
		cfg.id, whole_ms, whole_inst_ms, float(m2 - m0) / mb,
		loaded, bodies_in_tree, block_ms, frames, float(m4 - m3) / mb])
	var abs := ProjectSettings.globalize_path(cfg.report_path("stream_bench.json"))
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	var f := FileAccess.open(abs, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"id": cfg.id,
			"whole": {"load_ms": whole_ms, "instantiate_ms": whole_inst_ms,
				"static_mem_mb": float(m2 - m0) / mb,
				"bodies": lib.source_bodies, "tris": lib.source_tris,
				"file_bytes": FileAccess.get_size(cfg.collision_out)},
			"blocks": {"chunks": loaded, "bodies": bodies_in_tree,
				"load_ms": block_ms, "frames": frames,
				"static_mem_mb": float(m4 - m3) / mb,
				"file_bytes": lib.total_bytes(),
				"all_chunk_bytes": lib.total_bytes(),
				"all_chunks": lib.chunks.size()},
			"center": [c0.x, c0.y],
			"chunk_size": lib.chunk_size,
		}, "  "))
		f.close()
	_passed += 1


# ---------- 小工具 ----------


## 碰撞体的世界 AABB（口径与 level_chunk.gd 完全一致：body_xf * shape 子节点 transform）
func _world_aabb(b: Node3D) -> AABB:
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


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
