extends SceneTree
## MAP.0 一次性诊断：可达性为什么红。
## 把最大几个走不到块的"边界成因"分门别类打印出来：
##   no_ground  邻格压根没有地面（地形都没铺到）
##   no_walk    邻格有地面但头顶不够（被天花板 / 门楣压住）
##   step       邻格能站但高差大于 reach_step_height（迈不上去）
## 用法：--level level34 [--min 50] [--noc]

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelField := preload("res://games/duckov/scripts/level/level_field.gd")

var _cfg: Resource
var _scope := Rect2()


func _init() -> void:
	var id := _arg("--level", "level34")
	var min_cells := int(_arg("--min", "50"))
	_cfg = LevelRegistry.load_config(id)
	if _cfg == null:
		print("[reach-diag] 没有这张图：%s" % id)
		quit(2)
		return
	_scope = _cfg.effective_world_rect()
	var dir: String = ProjectSettings.globalize_path(_cfg.reports_dir)
	var insts := _read_instances(dir)
	var carves := _read_carves(dir)
	var probe := _arg("--cell", "")
	if not probe.is_empty():
		_probe(insts, carves, probe)
		quit(0)
		return
	var spawn: Vector3 = _resolve_spawn(dir)
	var spec = _cfg.audit_spec
	var cell: float = spec.reach_step as float

	var f0 := LevelField.build(insts, cell, true, _cfg.terrain_height(),
		_cfg.terrain_offset(), _cfg.terrain_rect(), _scope, [])
	var r0 := LevelField.reach(f0, spawn, 2.2, spec.reach_step_height as float, 400000)
	var f1 := LevelField.build(insts, cell, true, _cfg.terrain_height(),
		_cfg.terrain_offset(), _cfg.terrain_rect(), _scope, carves)
	var r1 := LevelField.reach(f1, spawn, 2.2, spec.reach_step_height as float, 400000)
	print("[reach-diag] id=%s 实例=%d carve=%d spawn=%s" % [id, insts.size(), carves.size(), str(spawn)])
	print("[reach-diag] 无 carve：可走 %d 覆盖 %.4f 最大块 %d 头顶压住 %d" % [
		r0["walkable"], r0["coverage"], r0["island_largest"], r0["blocked_by_ceil"]])
	print("[reach-diag] 带 carve：可走 %d 覆盖 %.4f 最大块 %d 头顶压住 %d" % [
		r1["walkable"], r1["coverage"], r1["island_largest"], r1["blocked_by_ceil"]])
	print("[reach-diag] 带 carve 分类：抬升 %d 块 %d 格（最大 %d 格）；围死 %d 块 %d 格（最大 %d 格）" % [
		r1["raised_blocks"], r1["raised_cells"], r1["raised_largest"],
		r1["sealed_blocks"], r1["sealed_cells"], r1["sealed_largest"]])

	# 重跑一遍分块，拿到每块的成员格
	var parts := _components(f1, spawn, spec.reach_step_height as float)
	var order := parts.keys()
	order.sort_custom(func(a, b): return (parts[a] as Array).size() > (parts[b] as Array).size())
	_classify(f1, parts, order, spec.reach_step_height as float)
	var shown := 0
	for k in order:
		var arr: Array = parts[k]
		if arr.size() < min_cells:
			break
		shown += 1
		if shown > 6:
			break
		_dump_island(f1, arr, spec.reach_step_height as float, k == order[0])
	quit(0)


## 单格下钻：--cell cx,cz（格坐标）→ 谁压的地面、谁压的天花板、有没有 carve
func _probe(insts: Array, carves: Array[AABB], probe: String) -> void:
	var spec = _cfg.audit_spec
	var cell: float = spec.reach_step as float
	var parts := probe.split(",")
	var cx := int((parts[0] as String).to_float())
	var cz := int((parts[1] as String).to_float())
	var f := LevelField.build(insts, cell, true, _cfg.terrain_height(),
		_cfg.terrain_offset(), _cfg.terrain_rect(), _scope, carves)
	var k := Vector2i(cx, cz)
	var ground: Dictionary = f["ground"] as Dictionary
	var ceil_y: Dictionary = f["ceil"] as Dictionary
	print("[probe] 格 (%d,%d) 世界 x[%.0f,%.0f] z[%.0f,%.0f]" % [cx, cz, cx * cell, (cx + 1) * cell, cz * cell, (cz + 1) * cell])
	print("[probe] ground=%s ceil=%s 净空=%s" % [
		str(ground.get(k, "无")), str(ceil_y.get(k, "无")),
		str((ceil_y.get(k, 1e9) as float) - (ground.get(k, 0.0) as float))])
	var hit := 0
	for d in insts:
		var ab: AABB = (d as Dictionary)["ab"] as AABB
		var x0 := int(floor(ab.position.x / cell))
		var x1 := int(floor(ab.end.x / cell))
		var z0 := int(floor(ab.position.z / cell))
		var z1 := int(floor(ab.end.z / cell))
		if cx < x0 or cx > x1 or cz < z0 or cz > z1:
			continue
		hit += 1
		if hit <= 12:
			print("    实例 %s 底%.2f 顶%.2f 足迹%.1fx%.1f 类=%s 因=%s" % [
				(d as Dictionary)["name"], ab.position.y, ab.end.y,
				ab.size.x, ab.size.z, d.get("category", ""), d.get("reason", "")])
	print("[probe] 覆盖该格的实体实例 %d 个" % hit)
	var ch := 0
	for cb in carves:
		var box := cb as AABB
		var x0 := int(floor(box.position.x / cell))
		var x1 := int(floor(box.end.x / cell))
		var z0 := int(floor(box.position.z / cell))
		var z1 := int(floor(box.end.z / cell))
		if cx < x0 or cx > x1 or cz < z0 or cz > z1:
			continue
		ch += 1
		if ch <= 6:
			print("    carve 底%.2f 顶%.2f 足迹%.2fx%.2f" % [box.position.y, box.end.y, box.size.x, box.size.z])
	print("[probe] 覆盖该格的门洞 %d 个" % ch)


func _dump_island(field: Dictionary, arr: Array, step_h: float, is_main: bool) -> void:
	var ground: Dictionary = field["ground"] as Dictionary
	var ceil_y: Dictionary = field["ceil"] as Dictionary
	var cell: float = field["cell"] as float
	var walkable := _walkable(field)
	var no_ground := 0
	var no_walk := 0
	var step := 0
	var step_ys: Array[float] = []
	var step_at: Array[String] = []
	var no_walk_at: Array[String] = []
	var min_x := 999999
	var max_x := -999999
	var min_z := 999999
	var max_z := -999999
	var in_set := {}
	for c in arr:
		in_set[c] = true
		var cc := c as Vector2i
		min_x = mini(min_x, cc.x); max_x = maxi(max_x, cc.x)
		min_z = mini(min_z, cc.y); max_z = maxi(max_z, cc.y)
	for c in arr:
		var cc := c as Vector2i
		var y: float = ground[cc] as float
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = cc + (d as Vector2i)
			if in_set.has(n):
				continue
			if not ground.has(n):
				no_ground += 1
				continue
			var ny: float = ground[n] as float
			var head: float = ceil_y.get(n, ny + 1000.0) as float
			if head - ny < 2.2:
				no_walk += 1
				if no_walk_at.size() < 3:
					no_walk_at.append("(%d,%d)y=%.2f净空%.2f" % [n.x, n.y, ny, head - ny])
				continue
			if ny - y > step_h:
				step += 1
				step_ys.append(ny - y)
				if step_at.size() < 3:
					step_at.append("(%d,%d)dy=%.2f" % [n.x, n.y, ny - y])
	print("--- 块 %s 格数=%d 世界矩形 x[%.0f,%.0f] z[%.0f,%.0f]" % [
		"主块" if is_main else "孤块", arr.size(),
		min_x * cell, (max_x + 1) * cell, min_z * cell, (max_z + 1) * cell])
	print("    边界邻格：没地面 %d / 头顶不够 %d / 高差过大 %d" % [no_ground, no_walk, step])
	if not no_walk_at.is_empty():
		print("    头顶不够例：%s" % ", ".join(no_walk_at))
	if not step_at.is_empty():
		var mx := 0.0
		for v in step_ys:
			mx = maxf(mx, v as float)
		print("    高差例：%s（最大 dy=%.2f，限 %.2f）" % [", ".join(step_at), mx, step_h])


## 走不到的块到底是"抬升平台（能跳下来，只是爬不上去）"还是"被围死"。
## 抬升 = 至少有一条边界外邻格可走且不比它高（跳下去就回主块）；
## 围死 = 所有出口要么要往上迈、要么邻格压根站不住。
func _classify(field: Dictionary, parts: Dictionary, order: Array, step_h: float) -> void:
	var ground: Dictionary = field["ground"] as Dictionary
	var walkable := _walkable(field)
	var raised_cells := 0
	var raised_blocks := 0
	var sealed_cells := 0
	var sealed_blocks := 0
	var drop_hist := {}
	var top: Array[String] = []
	for i in range(1, order.size()):
		var arr: Array = parts[order[i]]
		var in_set := {}
		for c in arr:
			in_set[c] = true
		var can_drop := false
		var drop := INF
		for c in arr:
			var cc := c as Vector2i
			var y: float = ground[cc] as float
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n: Vector2i = cc + (d as Vector2i)
				if in_set.has(n) or not walkable.has(n):
					continue
				var ny: float = ground[n] as float
				if ny <= y:
					can_drop = true
					drop = minf(drop, y - ny)
		if can_drop:
			raised_cells += arr.size()
			raised_blocks += 1
			if top.size() < 8:
				top.append("%d格/落差%.1fm" % [arr.size(), drop])
		else:
			sealed_cells += arr.size()
			sealed_blocks += 1
	print("[classify] 抬升平台 %d 块 %d 格；围死 %d 块 %d 格" % [
		raised_blocks, raised_cells, sealed_blocks, sealed_cells])
	print("[classify] 抬升平台样例（格数/到主块的落差）：%s" % ", ".join(top))
	_above_terrain(field, parts, order)


## 孤块的地面是"屋顶"（明显高于地形）还是"地形台地"（贴着地形）。
## 贴地形 = 玩家其实能走上去，是 4 m 格 + 1.2 m 台阶阈值判不出来。
func _above_terrain(field: Dictionary, parts: Dictionary, order: Array) -> void:
	var th: Resource = _cfg.terrain_height()
	if th == null or not th.has_method("height_at"):
		return
	var off: Vector2 = _cfg.terrain_offset()
	var ground: Dictionary = field["ground"] as Dictionary
	var cell: float = field["cell"] as float
	for i in range(1, mini(order.size(), 6)):
		var arr: Array = parts[order[i]]
		var ds: Array[float] = []
		for c in arr:
			var cc := c as Vector2i
			var wx: float = (cc.x as float) * cell + off.x
			var wz: float = (cc.y as float) * cell + off.y
			ds.append((ground[cc] as float) - (th.call("height_at", wx, wz) as float))
		ds.sort()
		var med: float = ds[ds.size() / 2] as float
		print("[above-terrain] %d 格：地面-地形 中位 %.2f m（%.2f ~ %.2f）" % [
			arr.size(), med, ds[0] as float, ds[ds.size() - 1] as float])


func _walkable(field: Dictionary) -> Dictionary:
	var ground: Dictionary = field["ground"] as Dictionary
	var ceil_y: Dictionary = field["ceil"] as Dictionary
	var out := {}
	for k in ground.keys():
		var y: float = ground[k] as float
		var head: float = ceil_y.get(k, y + 1000.0) as float
		if head - y >= 2.2:
			out[k] = true
	return out


## 分成连通块：返回 seed -> 成员格数组
func _components(field: Dictionary, spawn: Vector3, step_h: float) -> Dictionary:
	var ground: Dictionary = field["ground"] as Dictionary
	var walkable := _walkable(field)
	var cell: float = field["cell"] as float
	var seen := {}
	var out := {}
	var start := Vector2i(int(floor(spawn.x / cell)), int(floor(spawn.z / cell)))
	var seeds: Array[Vector2i] = []
	if walkable.has(start):
		seeds.append(start)
	for k in walkable.keys():
		seeds.append(k as Vector2i)
	for s in seeds:
		if seen.has(s):
			continue
		var q := PackedInt64Array()
		seen[s] = true
		q.append((s.x + 32768) * 65536 + (s.y + 32768))
		var members: Array = []
		var hi := 0
		while hi < q.size():
			var v: int = q[hi] as int
			hi += 1
			var c := Vector2i(v / 65536 - 32768, v % 65536 - 32768)
			members.append(c)
			var y: float = ground[c] as float
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n: Vector2i = c + (d as Vector2i)
				if not walkable.has(n) or seen.has(n):
					continue
				if (ground[n] as float) - y > step_h:
					continue
				seen[n] = true
				q.append((n.x + 32768) * 65536 + (n.y + 32768))
		out[s] = members
	return out


func _read_instances(dir: String) -> Array:
	var out: Array = []
	for r in _csv("%s/instances.csv" % dir):
		var d := r as Dictionary
		if (d.get("solid", "N") as String) != "Y":
			continue
		var ab := _box(d)
		if not _in_scope(ab):
			continue
		out.append({"name": d.get("name", ""), "ab": ab,
			"solid": true, "category": d.get("category", ""), "reason": d.get("reason", ""),
			"footprint": _f(d, "footprint")})
	return out


func _read_carves(dir: String) -> Array[AABB]:
	var out: Array[AABB] = []
	for r in _csv("%s/doors.csv" % dir):
		var d := r as Dictionary
		if (d.get("keep", "N") as String) != "Y":
			continue
		var box := _box(d)
		if not _in_scope(box):
			continue
		out.append(box)
	return out


func _resolve_spawn(dir: String) -> Vector3:
	if _cfg.spawn != Vector3.ZERO:
		return _cfg.spawn
	var j := JSON.new()
	var f := FileAccess.open("%s/bake_manifest.json" % dir, FileAccess.READ)
	if f != null:
		j.parse(f.get_as_text())
		f.close()
	var sp = (j.get_data() as Dictionary).get("spawn", [0, 0, 0])
	if sp is Array:
		return Vector3((sp as Array)[0] as float, (sp as Array)[1] as float, (sp as Array)[2] as float)
	return Vector3.ZERO


func _in_scope(ab: AABB) -> bool:
	if _scope.size.x <= 0.0 or _scope.size.y <= 0.0:
		return true
	var c := ab.get_center()
	return _scope.has_point(Vector2(c.x, c.z))


func _box(d: Dictionary) -> AABB:
	var mn := Vector3(_f(d, "min_x"), _f(d, "min_y"), _f(d, "min_z"))
	var mx := Vector3(_f(d, "max_x"), _f(d, "max_y"), _f(d, "max_z"))
	return AABB(mn, mx - mn)


func _f(d: Dictionary, k: String) -> float:
	var v: Variant = d.get(k, 0)
	return (v as float) if (v is int or v is float) else (v as String).to_float()


func _csv(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var head: Array = (f.get_line() as String).split(",")
	var out: Array = []
	while not f.eof_reached():
		var line := f.get_line() as String
		if line.is_empty():
			continue
		var vals := line.split(",")
		var row := {}
		for i in mini(vals.size(), head.size()):
			row[(head[i] as String).strip_edges()] = (vals[i] as String).strip_edges()
		out.append(row)
	f.close()
	return out


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
