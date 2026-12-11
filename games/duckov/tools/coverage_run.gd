extends Node3D
## 实操巡游工具：真的用 WASD 把角色走遍地图主要区域。
##  1) 按关卡 AABB 逐格向下打射线，得到每格落脚面高度；
##  2) 每条网格边打 6 条采样射线（3 个横向偏移 x 2 个高度），把墙体/碎石从导航图里剔掉；
##  3) 从出生点做高度感知的连通扩散，按 120 m 块挑出"含真实地形"的主要区域；
##  4) A* 规划全局路线；行进时用 16 方向射线做局部避障转向；卡住时对前方加罚分并重规划；
##  5) 输出到达区域数、走过格子数、里程、卡住/坠落/重生次数，并画俯视轨迹图。
## 导航图缓存在 NAV_CACHE，删掉该文件即可重新扫描。
## 用法: godot --headless --path <proj> res://games/duckov/tools/coverage_run.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

# ---- 扫描网格 ----
const STEP := 3.0
const X0 := -430.0
const X1 := 1460.0
const Z0 := -1350.0
const Z1 := 920.0
const RAY_TOP := 420.0
const RAY_BOTTOM := -320.0
const DOWN_PER_FRAME := 1500
const CLEAR_PER_FRAME := 3000
const MARK := 60000

# ---- 通行规则 ----
const MAX_RISE := 0.75
const MAX_DROP := 6.0
const CLEAR_UP := 0.9
const CLEAR_UP2 := 1.6
const SIDE_OFF := 0.75
const TERRAIN_MIN_Y := -0.2
const BASE_Y := -0.5

# ---- 区域选择 ----
const BLOCK := 120.0
const REGION_COUNT := 8
const REGION_MIN_DIST := 220.0
const SUB_POINTS := 3
const SUB_MIN_DIST := 45.0

# ---- 巡游 ----
const WAYPOINT_REACH := 3.0
const STUCK_SECONDS := 2.0
const SIDESTEP_TIME := 0.8
const STUCK_PER_TARGET := 10
const TIME_SCALE := 4.0
const MAX_TRAVEL_FRAMES := 200000
const RESPAWN_JUMP := 15.0
# 局部避障：从身前 0.45 m 打到 3.0 m，共 16 个方向
const STEER_START := 0.45
const STEER_LEN := 2.6
const STEER_DIRS := 16

const NAV_CACHE := "D:/GodotProject/_navcache.bin"
const STATUS_TXT := "D:/GodotProject/_coverage_status.txt"
const TRACK_PNG := "D:/GodotProject/_coverage_track.png"
const DONE_TXT := "D:/GodotProject/_coverage_done.txt"
# 分片运行：每次最多跑这么久就存盘退出，重跑自动续上（避免长驻进程被回收）
const MAX_SECONDS := 45.0
const RNG_SEED := 20261018
const MAGIC := 0x43565231

enum Phase { DOWN, CLEAR, TRAVEL, DONE }

var _player: Player = null
var _space: PhysicsDirectSpaceState3D = null
var _phase: int = Phase.DOWN

var _min_cx := 0
var _min_cz := 0
var _nx := 0
var _nz := 0
var _total := 0
var _height := PackedFloat32Array()
var _clear := PackedByteArray()
var _walk := PackedByteArray()
var _penalty := PackedFloat32Array()
var _scan_i := 0
var _next_mark := 0

var _targets: Array[Vector3] = []
var _target_blocks: Array[Vector2i] = []
var _path: Array[Vector3] = []
var _wp := 0
var _region_index := 0
var _reached := 0
var _skipped := 0
var _stuck_for_target := 0

var _visited := PackedByteArray()
var _travel_frames := 0
var _stuck := 0
var _falls := 0
var _respawns := 0
var _distance := 0.0
var _prev_pos := Vector3.ZERO
var _last_y := 0.0
var _need_replan := false
var _sidestep_time := 0.0
var _side_flip := 1
var _stuck_time := 0.0
var _stuck_anchor := Vector3.ZERO
var _last_dir := Vector2.ZERO
var _start_ms := 0
var _sim_time := 0.0
var _resume_pos := Vector3.ZERO


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	add_child((load(MAIN) as PackedScene).instantiate())
	_player = get_child(get_child_count() - 1).get_node("Player") as Player
	_space = get_world_3d().direct_space_state
	Engine.time_scale = TIME_SCALE
	seed(RNG_SEED)
	_min_cx = int(floor(X0 / STEP))
	_min_cz = int(floor(Z0 / STEP))
	_nx = int(floor(X1 / STEP)) - _min_cx + 1
	_nz = int(floor(Z1 / STEP)) - _min_cz + 1
	_total = _nx * _nz
	_height.resize(_total)
	_height.fill(NAN)
	_clear.resize(_total * 4)
	_walk.resize(_total)
	_penalty.resize(_total)
	_visited.resize(_total)
	var start := _player.global_position
	_prev_pos = start
	_last_y = start.y
	print("[cover] spawn=%s grid=%dx%d cells=%d step=%.1f" % [
		str(start), _nx, _nz, _total, STEP])
	if _load_state():
		print("[cover] resumed: phase=%d scan_i=%d target=%d/%d reached=%d dist=%.0fm" % [
			_phase, _scan_i, _region_index, _targets.size(), _reached, _distance])
		if not _resume_pos.is_zero_approx():
			_player.global_position = _resume_pos
			_player.velocity = Vector3.ZERO
			_prev_pos = _resume_pos
			_last_y = _resume_pos.y
			print("[cover] restored player pos=%s" % str(_resume_pos))
		if _phase == Phase.TRAVEL:
			if _targets.is_empty() or _region_index >= _targets.size():
				_report("resume: nothing left")
			elif not _plan_to(_region_index):
				_goto_next_target_or_end()
	else:
		print("[cover] fresh start, scanning from scratch")


func _goto_next_target_or_end() -> void:
	if not _goto_next_target():
		_report("no more reachable target")


func _physics_process(delta: float) -> void:
	match _phase:
		Phase.DOWN:
			_down_step()
		Phase.CLEAR:
			_clear_step()
		Phase.TRAVEL:
			_sim_time += delta
			_travel(delta)
		_:
			return
	if _phase != Phase.DONE and _secs() > MAX_SECONDS:
		_save_state()
		print("[cover] time slice end, state saved (phase=%d scan_i=%d)" % [_phase, _scan_i])
		get_tree().quit(0)


# ---------- 第一遍：向下取落脚面高度 ----------

func _down_step() -> void:
	var budget := DOWN_PER_FRAME
	var q := PhysicsRayQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var excl: Array[RID] = [_player.get_rid()]
	q.exclude = excl
	while budget > 0 and _scan_i < _total:
		var i := _scan_i
		_scan_i += 1
		var cx := _min_cx + i % _nx
		var cz := _min_cz + i / _nx
		q.from = Vector3(_world_x(cx), RAY_TOP, _world_z(cz))
		q.to = Vector3(_world_x(cx), RAY_BOTTOM, _world_z(cz))
		var hit := _space.intersect_ray(q)
		_height[i] = NAN if hit.is_empty() else (hit["position"] as Vector3).y
		budget -= 1
	if _scan_i >= _next_mark:
		_next_mark = _scan_i - (_scan_i % MARK) + MARK
		_log("down %d/%d" % [_scan_i, _total])
	if _scan_i >= _total:
		var have := 0
		for i in range(_total):
			if not is_nan(_height[i]):
				have += 1
		print("[cover] ground cells=%d/%d" % [have, _total])
		_scan_i = 0
		_next_mark = MARK
		_phase = Phase.CLEAR


# ---------- 第二遍：每条正交边做胶囊近似的净空采样 ----------

func _clear_step() -> void:
	var budget := CLEAR_PER_FRAME
	var q := PhysicsRayQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	while budget > 0 and _scan_i < _total:
		var i := _scan_i
		_scan_i += 1
		if is_nan(_height[i]):
			continue
		var cx := _min_cx + i % _nx
		var cz := _min_cz + i / _nx
		var ax := _world_x(cx)
		var az := _world_z(cz)
		# 空基地（3x3 全是基底高度）上不可能有障碍，直接放行，省掉大量射线
		if _flat_base(cx, cz):
			_clear[i * 4 + 0] = 1
			_clear[i * 4 + 1] = 1
			_clear[i * 4 + 2] = 1
			_clear[i * 4 + 3] = 1
			continue
		for d in range(4):
			var dx: int = [1, -1, 0, 0][d]
			var dz: int = [0, 0, 1, -1][d]
			var j := _cell_index_xy(cx + dx, cz + dz)
			if j < 0 or is_nan(_height[j]):
				continue
			if absf(_height[j] - _height[i]) > maxf(MAX_RISE, MAX_DROP):
				continue
			var y := maxf(_height[i], _height[j])
			var bx := _world_x(cx + dx)
			var bz := _world_z(cz + dz)
			# 横向偏移：沿边法线方向平移，覆盖角色胶囊的宽度
			var px := -float(dz) * SIDE_OFF
			var pz := float(dx) * SIDE_OFF
			var ok := true
			for s in range(-1, 2):
				if not ok:
					break
				for k in range(2):
					budget -= 1
					var hy := y + (CLEAR_UP if k == 0 else CLEAR_UP2)
					q.from = Vector3(ax + px * float(s), hy, az + pz * float(s))
					q.to = Vector3(bx + px * float(s), hy, bz + pz * float(s))
					if not _space.intersect_ray(q).is_empty():
						ok = false
						break
			if ok:
				_clear[i * 4 + d] = 1
	if _scan_i >= _next_mark:
		_next_mark = _scan_i - (_scan_i % MARK) + MARK
		_log("clear %d/%d" % [_scan_i, _total])
	if _scan_i >= _total:
		_finish_scan()


## 存盘：导航图 + 巡游进度
func _save_state() -> void:
	var f := FileAccess.open(NAV_CACHE, FileAccess.WRITE)
	if f == null:
		print("[cover] cannot write state file")
		return
	f.store_32(MAGIC)
	f.store_32(_min_cx)
	f.store_32(_min_cz)
	f.store_32(_nx)
	f.store_32(_nz)
	f.store_32(_scan_i)
	f.store_32(_phase)
	f.store_32(_region_index)
	f.store_32(_reached)
	f.store_32(_skipped)
	f.store_32(_travel_frames)
	f.store_32(_targets.size())
	f.store_float(_distance)
	f.store_float(_sim_time)
	f.store_float(_player.global_position.x)
	f.store_float(_player.global_position.y)
	f.store_float(_player.global_position.z)
	for i in range(_targets.size()):
		var t: Vector3 = _targets[i] as Vector3
		f.store_float(t.x)
		f.store_float(t.y)
		f.store_float(t.z)
		var b: Vector2i = _target_blocks[i] as Vector2i
		f.store_32(b.x)
		f.store_32(b.y)
	f.store_buffer(_height.to_byte_array())
	f.store_buffer(_clear)
	f.store_buffer(_walk)
	f.store_buffer(_visited)
	f.store_buffer(_penalty.to_byte_array())
	f.close()


# 读取存档；成功返回 true
## get_32 读出的是无符号值，负索引要还原成有符号
func _i32(v: int) -> int:
	return v - 4294967296 if v >= 2147483648 else v


func _load_state() -> bool:
	var exists := FileAccess.file_exists(NAV_CACHE)
	print("[cover] state file=%s exists=%s size=%d expect=%d" % [
		NAV_CACHE, str(exists),
		FileAccess.get_size(NAV_CACHE) if exists else -1, _total * 13 + 56])
	if not exists:
		return false
	var f := FileAccess.open(NAV_CACHE, FileAccess.READ)
	if f == null:
		print("[cover] cannot open state file")
		return false
	var magic := f.get_32()
	if magic != MAGIC:
		print("[cover] magic mismatch got=%d want=%d" % [magic, MAGIC])
		f.close()
		return false
	var a := _i32(f.get_32())
	var b := _i32(f.get_32())
	var c := _i32(f.get_32())
	var d := _i32(f.get_32())
	if a != _min_cx or b != _min_cz or c != _nx or d != _nz:
		print("[cover] grid mismatch %d,%d,%d,%d" % [a, b, c, d])
		f.close()
		return false
	_scan_i = _i32(f.get_32())
	_phase = _i32(f.get_32())
	_region_index = _i32(f.get_32())
	_reached = _i32(f.get_32())
	_skipped = _i32(f.get_32())
	_travel_frames = _i32(f.get_32())
	var tn := _i32(f.get_32())
	_distance = f.get_float()
	_sim_time = f.get_float()
	_resume_pos = Vector3(f.get_float(), f.get_float(), f.get_float())
	_targets = []
	_target_blocks = []
	for i in range(tn):
		var x := f.get_float()
		var y := f.get_float()
		var z := f.get_float()
		var bx := _i32(f.get_32())
		var bz := _i32(f.get_32())
		_targets.append(Vector3(x, y, z))
		_target_blocks.append(Vector2i(bx, bz))
	var hb := f.get_buffer(_total * 4)
	var cb := f.get_buffer(_total * 4)
	var wb := f.get_buffer(_total)
	var vb := f.get_buffer(_total)
	var pb := f.get_buffer(_total * 4)
	f.close()
	if hb.size() != _total * 4 or cb.size() != _total * 4:
		print("[cover] buffer size mismatch h=%d c=%d" % [hb.size(), cb.size()])
		return false
	if wb.size() != _total or vb.size() != _total or pb.size() != _total * 4:
		print("[cover] buffer size mismatch w=%d v=%d p=%d" % [
			wb.size(), vb.size(), pb.size()])
		return false
	_height = hb.to_float32_array()
	_clear = cb
	_walk = wb
	_visited = vb
	_penalty = pb.to_float32_array()
	return true


func _finish_scan() -> void:
	_mark_reachable()
	var reach := 0
	for i in range(_total):
		if _walk[i] == 1:
			reach += 1
	print("[cover] reachable=%d (%.2f km2) t=%.0fs" % [
		reach, float(reach) * STEP * STEP / 1e6, _secs()])
	_pick_targets()
	if _targets.is_empty():
		print("[cover] no target, abort")
		_phase = Phase.DONE
		get_tree().quit(0)
		return
	_phase = Phase.TRAVEL
	if not _goto_next_target():
		_report("no path to any target")


## 从出生点做高度感知的连通扩散；对角要求两侧正交边都通
func _mark_reachable() -> void:
	var start := _cell_index(_cell_of(_player.global_position))
	if start < 0 or is_nan(_height[start]):
		start = _nearest_ground(start)
	if start < 0:
		return
	_walk[start] = 1
	var queue: Array[int] = [start]
	var qi := 0
	while qi < queue.size():
		var i: int = queue[qi]
		qi += 1
		var cx := _min_cx + i % _nx
		var cz := _min_cz + i / _nx
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dz == 0:
					continue
				var j := _cell_index_xy(cx + dx, cz + dz)
				if j < 0 or _walk[j] == 1:
					continue
				if not _passable(i, j):
					continue
				if dx != 0 and dz != 0:
					if not _passable(i, _cell_index_xy(cx + dx, cz)):
						continue
					if not _passable(i, _cell_index_xy(cx, cz + dz)):
						continue
				_walk[j] = 1
				queue.append(j)


func _nearest_ground(around: int) -> int:
	var cx := _min_cx
	var cz := _min_cz
	if around >= 0:
		cx = _min_cx + around % _nx
		cz = _min_cz + around / _nx
	for r in range(0, 40):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var j := _cell_index_xy(cx + dx, cz + dz)
				if j >= 0 and not is_nan(_height[j]):
					return j
	return -1


## i -> j 是否可走：都有地面、高差在范围内、共享边净空
func _passable(i: int, j: int) -> bool:
	if i < 0 or j < 0:
		return false
	if is_nan(_height[i]) or is_nan(_height[j]):
		return false
	var dh: float = _height[j] - _height[i]
	if dh > MAX_RISE or dh < -MAX_DROP:
		return false
	return _edge_clear(i, j)


func _edge_clear(i: int, j: int) -> bool:
	var dx := j % _nx - i % _nx
	var dz := j / _nx - i / _nx
	if dx == 1 and dz == 0:
		return _clear[i * 4 + 0] == 1
	if dx == -1 and dz == 0:
		return _clear[i * 4 + 1] == 1
	if dx == 0 and dz == 1:
		return _clear[i * 4 + 2] == 1
	if dx == 0 and dz == -1:
		return _clear[i * 4 + 3] == 1
	return false


# ---------- 主要区域选择 ----------

## 按 120 m 块统计"真实地形"格子数（高于基底 -0.5），挑最密的几块，
## 并要求块心互相拉开 REGION_MIN_DIST，避免全挤在一处。
func _pick_targets() -> void:
	var blocks: Dictionary = {}
	for i in range(_total):
		if _walk[i] != 1:
			continue
		var cx := _min_cx + i % _nx
		var cz := _min_cz + i / _nx
		var key := Vector2i(int(floor(_world_x(cx) / BLOCK)), int(floor(_world_z(cz) / BLOCK)))
		var e: Dictionary
		if blocks.has(key):
			e = blocks[key] as Dictionary
		else:
			e = {"terrain": [], "any": []}
			blocks[key] = e
		(e["any"] as Array).append(i)
		if _height[i] > TERRAIN_MIN_Y:
			(e["terrain"] as Array).append(i)
	var ranked: Array[Dictionary] = []
	for key in blocks.keys():
		var e2: Dictionary = blocks[key] as Dictionary
		e2["key"] = key
		ranked.append(e2)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a["terrain"] as Array).size() > (b["terrain"] as Array).size())
	var chosen: Array[Dictionary] = []
	for relax in range(4):
		var min_d := REGION_MIN_DIST - float(relax) * 70.0
		for e in ranked:
			if chosen.size() >= REGION_COUNT:
				break
			var d3: Dictionary = e as Dictionary
			if chosen.has(d3):
				continue
			var k: Vector2i = d3["key"] as Vector2i
			var center := Vector2((float(k.x) + 0.5) * BLOCK, (float(k.y) + 0.5) * BLOCK)
			var ok := true
			for c in chosen:
				var ck: Vector2i = (c as Dictionary)["key"] as Vector2i
				var cc := Vector2((float(ck.x) + 0.5) * BLOCK, (float(ck.y) + 0.5) * BLOCK)
				if center.distance_to(cc) < min_d:
					ok = false
					break
			if ok:
				chosen.append(d3)
		if chosen.size() >= REGION_COUNT:
			break
	for i in range(chosen.size()):
		var e: Dictionary = chosen[i] as Dictionary
		var k: Vector2i = e["key"] as Vector2i
		print("[cover] region%d block=%s center=(%.0f, %.0f) terrain=%d walk=%d" % [
			i, str(k), (float(k.x) + 0.5) * BLOCK, (float(k.y) + 0.5) * BLOCK,
			(e["terrain"] as Array).size(), (e["any"] as Array).size()])
	var points: Array[Vector3] = []
	var owners: Array[Vector2i] = []
	for e in chosen:
		var d: Dictionary = e as Dictionary
		var key: Vector2i = d["key"] as Vector2i
		var pool: Array = (d["terrain"] as Array).duplicate()
		if pool.size() < SUB_POINTS:
			pool = (d["any"] as Array).duplicate()
		pool.shuffle()
		var picked: Array[Vector3] = []
		for ci in pool:
			if picked.size() >= SUB_POINTS:
				break
			var idx: int = ci as int
			var p := Vector3(_world_x(_min_cx + idx % _nx),
				_height[idx], _world_z(_min_cz + idx / _nx))
			var far := picked.is_empty()
			if not far:
				far = true
				for qp in picked:
					if Vector2(p.x - (qp as Vector3).x, p.z - (qp as Vector3).z).length() < SUB_MIN_DIST:
						far = false
						break
			if far:
				picked.append(p)
		for p2 in picked:
			points.append(p2 as Vector3)
			owners.append(key)
	var cur := _player.global_position
	while not points.is_empty():
		var best := 0
		var best_d := 1e18
		for i in range(points.size()):
			var d: float = cur.distance_to(points[i] as Vector3)
			if d < best_d:
				best_d = d
				best = i
		cur = points[best] as Vector3
		_targets.append(cur)
		_target_blocks.append(owners[best])
		points.remove_at(best)
		owners.remove_at(best)
	print("[cover] waypoint targets=%d" % _targets.size())


# ---------- 高度感知 A* ----------

func _find_path(from_i: int, to_i: int) -> PackedInt32Array:
	var empty := PackedInt32Array()
	if from_i < 0 or to_i < 0:
		return empty
	if _walk[from_i] != 1 or _walk[to_i] != 1:
		return empty
	if from_i == to_i:
		return PackedInt32Array([from_i])
	var g := PackedFloat32Array()
	g.resize(_total)
	g.fill(INF)
	var came := PackedInt32Array()
	came.resize(_total)
	came.fill(-1)
	var closed := PackedByteArray()
	closed.resize(_total)
	var heap := MinHeap.new()
	g[from_i] = 0.0
	heap.push(from_i, _h(from_i, to_i))
	while heap.size() > 0:
		var cur: int = heap.pop()
		if closed[cur] == 1:
			continue
		closed[cur] = 1
		if cur == to_i:
			break
		var cx := _min_cx + cur % _nx
		var cz := _min_cz + cur / _nx
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dz == 0:
					continue
				var j := _cell_index_xy(cx + dx, cz + dz)
				if j < 0 or closed[j] == 1 or _walk[j] != 1:
					continue
				var diag := dx != 0 and dz != 0
				var cost := _step_cost(cur, j, diag)
				if cost < 0.0:
					continue
				if diag:
					if _step_cost(cur, _cell_index_xy(cx + dx, cz), false) < 0.0:
						continue
					if _step_cost(cur, _cell_index_xy(cx, cz + dz), false) < 0.0:
						continue
				var ng: float = g[cur] + cost + _penalty[j]
				if ng < g[j]:
					g[j] = ng
					came[j] = cur
					heap.push(j, ng + _h(j, to_i))
	if came[to_i] == -1:
		return empty
	var out: Array[int] = []
	var c := to_i
	while c != -1:
		out.append(c)
		if c == from_i:
			break
		c = came[c]
	out.reverse()
	return PackedInt32Array(out)


func _h(a: int, b: int) -> float:
	var dx: float = absf(float(a % _nx) - float(b % _nx))
	var dz: float = absf(float(a / _nx) - float(b / _nx))
	return (maxf(dx, dz) + 0.4142 * minf(dx, dz)) * STEP


## 该步代价；不可走返回 -1
func _step_cost(a: int, b: int, diag: bool) -> float:
	if not _passable(a, b):
		return -1.0
	var d := STEP * 1.4142 if diag else STEP
	var dh: float = _height[b] - _height[a]
	if dh > 0.3:
		d += 8.0
	if dh > 0.5:
		d += 25.0
	if dh < -1.0:
		d += 4.0
	if dh < -3.0:
		d += 30.0
	return d


class MinHeap:
	var _id := PackedInt32Array()
	var _f := PackedFloat32Array()

	func size() -> int:
		return _id.size()

	func push(id: int, f: float) -> void:
		_id.append(id)
		_f.append(f)
		var i := _id.size() - 1
		while i > 0:
			var p := (i - 1) / 2
			if _f[p] <= _f[i]:
				break
			_swap(i, p)
			i = p

	func pop() -> int:
		var top := _id[0]
		var last := _id.size() - 1
		_id[0] = _id[last]
		_f[0] = _f[last]
		_id.resize(last)
		_f.resize(last)
		var i := 0
		while true:
			var l := i * 2 + 1
			var r := l + 1
			var m := i
			if l < _id.size() and _f[l] < _f[m]:
				m = l
			if r < _id.size() and _f[r] < _f[m]:
				m = r
			if m == i:
				break
			_swap(i, m)
			i = m
		return top

	func _swap(i: int, j: int) -> void:
		var t := _id[i]
		_id[i] = _id[j]
		_id[j] = t
		var tf := _f[i]
		_f[i] = _f[j]
		_f[j] = tf


# ---------- 巡游 ----------

func _goto_next_target() -> bool:
	while _region_index < _targets.size():
		_stuck_for_target = 0
		if _plan_to(_region_index):
			return true
		_skipped += 1
		print("[cover] no path to target %d at %s, skipping" % [
			_region_index + 1, str(_targets[_region_index])])
		_region_index += 1
	return false


func _plan_to(index: int) -> bool:
	var goal: Vector3 = _targets[index] as Vector3
	var gi := _cell_index(_cell_of(goal))
	if gi < 0 or _walk[gi] != 1:
		gi = _nearest_reachable(gi)
	var si := _cell_index(_cell_of(_player.global_position))
	if si < 0 or _walk[si] != 1:
		si = _nearest_reachable(si)
	var cells := _find_path(si, gi)
	if cells.size() < 2:
		return false
	_path = []
	for i in range(cells.size()):
		if i % 3 == 0 or i == cells.size() - 1:
			var ci: int = cells[i] as int
			_path.append(Vector3(_world_x(_min_cx + ci % _nx),
				_height[ci], _world_z(_min_cz + ci / _nx)))
	_path.append(goal)
	_wp = 0
	_stuck_time = 0.0
	_stuck_anchor = _player.global_position
	print("[cover] -> target %d/%d block=%s at %s waypoints=%d" % [
		index + 1, _targets.size(), str(_target_blocks[index]), str(goal), _path.size()])
	return true


func _nearest_reachable(around: int) -> int:
	if around < 0:
		return -1
	var cx := _min_cx + around % _nx
	var cz := _min_cz + around / _nx
	for r in range(1, 40):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(abs(dx), abs(dz)) != r:
					continue
				var j := _cell_index_xy(cx + dx, cz + dz)
				if j >= 0 and _walk[j] == 1:
					return j
	return -1


## 16 方向局部避障：在朝向目标的前提下挑一个前方 2.6 m 净空最好的方向
func _steer(p: Vector3, desired: Vector2) -> Vector2:
	var q := PhysicsRayQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hy := p.y + CLEAR_UP
	var best := desired
	var best_score := -3.0
	for k in range(STEER_DIRS):
		var ang := TAU * float(k) / float(STEER_DIRS)
		var d := Vector2(sin(ang), cos(ang))
		q.from = Vector3(p.x + d.x * STEER_START, hy, p.z + d.y * STEER_START)
		q.to = Vector3(p.x + d.x * (STEER_START + STEER_LEN), hy,
			p.z + d.y * (STEER_START + STEER_LEN))
		if not _space.intersect_ray(q).is_empty():
			continue
		var score: float = d.dot(desired)
		if score > best_score:
			best_score = score
			best = d
	if best_score < -2.5:
		# 四面都堵：沿垂直方向挪一下
		return Vector2(-desired.y, desired.x) * float(_side_flip)
	return best


func _travel(delta: float) -> void:
	_travel_frames += 1
	if _travel_frames % 3000 == 0:
		_log("... sim=%.0fs dist=%.0fm target=%d/%d wp=%d/%d stuck=%d reached=%d" % [
			_sim_time, _distance, _region_index + 1, _targets.size(),
			_wp, _path.size(), _stuck, _reached])
	if _travel_frames > MAX_TRAVEL_FRAMES:
		_report("frame limit")
		return
	var p := _player.global_position
	var moved: float = Vector2(p.x - _prev_pos.x, p.z - _prev_pos.z).length()
	if moved > RESPAWN_JUMP:
		# 掉出地图被拉回出生点，这一跳不计入里程
		_respawns += 1
		print("[cover] respawn#%d -> %s" % [_respawns, str(p)])
		_stuck_time = 0.0
		_stuck_anchor = p
	else:
		_distance += moved
	_prev_pos = p
	var ci := _cell_index(_cell_of(p))
	if ci >= 0:
		_visited[ci] = 1

	if p.y < _last_y - 5.0:
		_falls += 1
	_last_y = p.y

	if _sidestep_time > 0.0:
		# 卡住后先侧移脱困，随后按新的罚分重新规划
		_sidestep_time -= delta
		_drive(Vector2(-_last_dir.y, _last_dir.x) * float(_side_flip))
		if _sidestep_time <= 0.0 and _need_replan:
			_need_replan = false
			if not _plan_to(_region_index):
				_on_target_failed()
		return

	if _wp >= _path.size():
		_reached += 1
		print("[cover] reached target %d/%d at %s (t=%.0fs)" % [
			_region_index + 1, _targets.size(), str(_targets[_region_index]), _secs()])
		_region_index += 1
		if not _goto_next_target():
			_report("all targets done")
		return
	var target: Vector3 = _path[_wp] as Vector3
	var to := target - p
	to.y = 0.0
	if to.length() < WAYPOINT_REACH:
		_wp += 1
		_stuck_time = 0.0
		_stuck_anchor = p
		return
	_last_dir = Vector2(to.x, to.z).normalized()
	var go := _steer(p, _last_dir)
	_drive(go)

	if p.distance_to(_stuck_anchor) < 1.2:
		_stuck_time += delta
	else:
		_stuck_time = 0.0
		_stuck_anchor = p
	if _stuck_time > STUCK_SECONDS:
		_on_stuck(p, target)


func _on_stuck(p: Vector3, target: Vector3) -> void:
	_stuck += 1
	_stuck_time = 0.0
	_stuck_anchor = p
	_stuck_for_target += 1
	print("[cover] stuck#%d (in-target %d) at %s -> %s" % [
		_stuck, _stuck_for_target, str(p), str(target)])
	_penalize_ahead(p, target)
	if _stuck_for_target >= STUCK_PER_TARGET:
		_on_target_failed()
		return
	_side_flip *= -1
	_sidestep_time = SIDESTEP_TIME
	_need_replan = true


## 给"角色 -> 当前目标点"这条线段沿途的格子加罚分，让 A* 下次绕开
func _penalize_ahead(p: Vector3, target: Vector3) -> void:
	var seg := target - p
	seg.y = 0.0
	var n := int(seg.length() / 2.0)
	for k in range(0, n + 2):
		var q := p + seg.normalized() * (2.0 * float(k))
		var ci := _cell_index(_cell_of(q))
		if ci >= 0:
			_penalty[ci] += 150.0


func _on_target_failed() -> void:
	_skipped += 1
	_sidestep_time = 0.0
	_need_replan = false
	print("[cover] give up target %d at %s" % [
		_region_index + 1, str(_targets[_region_index])])
	_region_index += 1
	if not _goto_next_target():
		_report("no more reachable target")


func _drive(dir: Vector2) -> void:
	# player.gd 用 get_vector(left,right,forward,back)：back => +Z, right => +X
	_set_action("move_forward", dir.y < -0.38)
	_set_action("move_back", dir.y > 0.38)
	_set_action("move_left", dir.x < -0.38)
	_set_action("move_right", dir.x > 0.38)


func _set_action(action: String, pressed: bool) -> void:
	if pressed:
		Input.action_press(action)
	else:
		Input.action_release(action)


func _report(reason: String) -> void:
	_set_action("move_forward", false)
	_set_action("move_back", false)
	_set_action("move_left", false)
	_set_action("move_right", false)
	_phase = Phase.DONE
	_save_state()
	var df := FileAccess.open(DONE_TXT, FileAccess.WRITE)
	if df != null:
		df.store_string(reason)
		df.close()
	var walked := 0
	var reach := 0
	for i in range(_total):
		if _visited[i] == 1:
			walked += 1
		if _walk[i] == 1:
			reach += 1
	_draw_track()
	print("[cover] === finished (%s) ===" % reason)
	print("[cover] wallclock=%.0fs sim=%.0fs travel_frames=%d (%.1fx realtime)" % [
		_secs(), _sim_time, _travel_frames, _sim_time / maxf(_secs(), 0.001)])
	print("[cover] reached=%d skipped=%d total=%d blocks=%d" % [
		_reached, _skipped, _targets.size(), _uniq(_target_blocks).size()])
	print("[cover] cells walked=%d / reachable=%d" % [walked, reach])
	print("[cover] distance=%.0f m stuck=%d falls=%d respawns=%d" % [
		_distance, _stuck, _falls, _respawns])
	print("[cover] track png=%s" % TRACK_PNG)
	get_tree().quit(0)


func _uniq(a: Array[Vector2i]) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for v in a:
		var k: Vector2i = v as Vector2i
		if not out.has(k):
			out.append(k)
	return out


## 俯视轨迹图：黑=无地面，深灰=可达未走，绿=走过，红=目标点，蓝=出生点
func _draw_track() -> void:
	var img := Image.create(_nx, _nz, false, Image.FORMAT_RGB8)
	img.fill(Color(0.05, 0.05, 0.06))
	for i in range(_total):
		if _walk[i] == 1:
			img.set_pixel(i % _nx, i / _nx, Color(0.22, 0.22, 0.25))
	for i in range(_total):
		if _visited[i] == 1:
			img.set_pixel(i % _nx, i / _nx, Color(0.15, 0.85, 0.35))
	for t in _targets:
		_stamp(img, _cell_of(t as Vector3), 2, Color(1.0, 0.2, 0.15))
	_stamp(img, _cell_of(_player.get_spawn()), 3, Color(0.2, 0.5, 1.0))
	img.save_png(TRACK_PNG)


func _stamp(img: Image, c: Vector2i, r: int, col: Color) -> void:
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var x := c.x - _min_cx + dx
			var z := c.y - _min_cz + dz
			if x < 0 or x >= _nx or z < 0 or z >= _nz:
				continue
			img.set_pixel(x, z, col)


func _log(s: String) -> void:
	var line := "[cover] %s t=%.0fs" % [s, _secs()]
	print(line)
	var f := FileAccess.open(STATUS_TXT, FileAccess.WRITE)
	if f != null:
		f.store_string(line)
		f.close()


## 3x3 邻域是否全是空基底
func _flat_base(cx: int, cz: int) -> bool:
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var j := _cell_index_xy(cx + dx, cz + dz)
			if j < 0:
				return false
			if is_nan(_height[j]) or absf(_height[j] - BASE_Y) > 0.06:
				return false
	return true


func _secs() -> float:
	return (Time.get_ticks_msec() - _start_ms) / 1000.0


# ---------- 网格坐标 ----------

func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(int(floor(p.x / STEP)), int(floor(p.z / STEP)))


func _cell_index(c: Vector2i) -> int:
	return _cell_index_xy(c.x, c.y)


func _cell_index_xy(cx: int, cz: int) -> int:
	if cx < _min_cx or cx >= _min_cx + _nx:
		return -1
	if cz < _min_cz or cz >= _min_cz + _nz:
		return -1
	return (cx - _min_cx) + (cz - _min_cz) * _nx


func _world_x(cx: int) -> float:
	return (float(cx) + 0.5) * STEP


func _world_z(cz: int) -> float:
	return (float(cz) + 0.5) * STEP
