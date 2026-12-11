extends Node
## AID.1 运行时导航：三张 NavigationServer 地图（鸭子 / 大型 / Boss），按玩家位置流式挂载
## 离线烘好的 128 m 块（data/nav/world/<size>/），并提供寻路、贴网、可达判定与 A-04 动态阻挡重烘。
##
## 不铺 NavigationRegion3D / NavigationAgent3D 节点：直接走 NavigationServer3D 的 RID 接口，
## 180 块 × 3 尺寸也不会往场景树里塞几百个节点。各尺寸的地图 cell_size 与烘焙参数一致
## （NavDefs.AGENTS），相邻块边重合，由地图的边连接自动缝起来。
##
## 取实例：`NavService.of(get_tree())`（preload 本脚本后调静态方法）；没挂这个节点时返回 null，
## 调用方一律退回直线移动 —— 锈潮 / 敌人的老测试场景都不挂它，行为保持不变。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavSource := preload("res://games/duckov/scripts/nav/nav_source.gd")

signal regions_changed(size: String)

## 以每个焦点为中心挂几圈块（2 = 5×5 块，256 m 半径，罩住 160 m 的 LOD 距离）
@export var load_radius := 2
## 卸载滞后：离开 load_radius + unload_slack 圈才卸，免得在块边上来回挂载
@export var unload_slack := 1
## 每个尺寸最多同时挂多少块（多人分散时兜底）
@export var max_regions_per_size := 60
## 多久重算一次焦点集合
@export var focus_interval := 0.25
@export var sizes: Array[String] = ["duck", "large", "boss"]

static var _current: Node = null

var _maps := {}          # size -> RID
var _regions := {}       # size -> { Vector2i: RID }
var _loaded_nm := {}     # size -> { Vector2i: NavigationMesh }
var _pending := {}       # path -> [size, Vector2i]
var _overrides := {}     # size -> { Vector2i: NavigationMesh }（A-04 重烘结果）
var _nonempty := {}      # size -> { Vector2i: true }
## 第一次挂区域时地图的迭代号：地图是异步合并的，迭代号越过它才说明第一版网真的能查了
var _first_iter := {}    # size -> int
## 地图真的能查了（迭代号越过首挂 + 贴网探针拿到了几何）。区域本身也是异步建的，
## 光看地图迭代号会在"区域还没建完"时误报就绪，于是再用一次贴网查询确认
var _ready_ok := {}      # size -> true
var _extra_foci: Array = []
var _focus_left := 0.0
var _blockers := {}      # id -> AABB
var _dirty := {}         # Vector2i -> true
var _dirty_left := -1.0
var _rebaking := {}      # Vector2i -> task id
var _shape_cache: Array = []   # [[ConcavePolygonShape3D, Transform3D, Rect2]]
## 0 = 没登记，3 = 主线程分帧抄变换中，1 = 线程里算包围盒，2 = 可用。
## 登记 19120 个形状的包围盒要 ~4 s，放线程里；读 global_transform 只能在主线程，分帧每帧抄 GATHER_PER_FRAME 个
var _cache_state := 0
var _cache_task := -1
var _gather_nodes: Array = []
var _gather_raw: Array = []
var _gather_i := 0
const GATHER_PER_FRAME := 2500
var _terrain: Resource = null
var _stats := {"loads": 0, "unloads": 0, "paths": 0, "path_us": 0, "rebakes": 0}


static func of(_tree: SceneTree = null) -> Node:
	if _current != null and is_instance_valid(_current) and _current.is_inside_tree():
		return _current
	return null


func _enter_tree() -> void:
	_current = self


func _exit_tree() -> void:
	if _current == self:
		_current = null
	if _cache_state == 1:
		WorkerThreadPool.wait_for_task_completion(_cache_task)
	for task: Array in _rebaking.values():
		WorkerThreadPool.wait_for_task_completion(int(task[0]))
	_rebaking.clear()
	for s in _regions:
		for c in (_regions[s] as Dictionary):
			NavigationServer3D.free_rid((_regions[s] as Dictionary)[c])
	for s in _maps:
		NavigationServer3D.free_rid(_maps[s])
	_regions.clear()
	_maps.clear()


func _ready() -> void:
	var man := NavDefs.load_manifest()
	for s in sizes:
		var m := NavigationServer3D.map_create()
		NavigationServer3D.map_set_up(m, Vector3.UP)
		NavigationServer3D.map_set_cell_size(m, NavDefs.cell_size(s))
		NavigationServer3D.map_set_cell_height(m, NavDefs.CELL_HEIGHT)
		NavigationServer3D.map_set_edge_connection_margin(m, 0.5)
		NavigationServer3D.map_set_link_connection_radius(m, 1.0)
		# 块边顶点重合处默认栅格偏粗，会报"多于 2 条边占同一格"；细一档就干净了
		NavigationServer3D.map_set_merge_rasterizer_cell_scale(m, 0.25)
		NavigationServer3D.map_set_active(m, true)
		_maps[s] = m
		_regions[s] = {}
		_loaded_nm[s] = {}
		_overrides[s] = {}
		var ne := {}
		var entry: Dictionary = ((man.get("sizes", {}) as Dictionary).get(s, {})) as Dictionary
		for pair in entry.get("nonempty", []) as Array:
			ne[Vector2i(int(pair[0]), int(pair[1]))] = true
		_nonempty[s] = ne
	if man.is_empty():
		push_warning("[nav] 没有导航清单 %s：先跑 tools/nav_bake.tscn。寻路退回直线" % NavDefs.MANIFEST)
	else:
		print("[nav] 导航清单已读：%s" % str(sizes.map(func(s: String) -> String:
			return "%s=%d块" % [s, (_nonempty[s] as Dictionary).size()])))


func _process(delta: float) -> void:
	_poll_pending()
	_focus_left -= delta
	if _focus_left <= 0.0:
		_focus_left = focus_interval
		_refresh_regions()
	if _dirty_left > 0.0:
		_dirty_left -= delta
		if _dirty_left <= 0.0:
			_start_rebakes()


# ---------------------------------------------------------------- 查询

func map(size: String) -> RID:
	return _maps.get(size, _maps.get("duck", RID())) as RID


## 这张图同步过至少一次了吗（区域刚挂上的那一帧地图还没合并，查路会是空的）
func is_ready(size: String) -> bool:
	if _ready_ok.has(size):
		return not (_regions.get(size, {}) as Dictionary).is_empty()
	var m := map(size)
	if not m.is_valid() or (_regions.get(size, {}) as Dictionary).is_empty():
		return false
	if NavigationServer3D.map_get_iteration_id(m) <= int(_first_iter.get(size, 1 << 30)):
		return false
	var regs := _regions[size] as Dictionary
	var c: Vector2i = regs.keys()[0]
	var probe := Vector3(NavDefs.chunk_rect(c).get_center().x, 0.0, NavDefs.chunk_rect(c).get_center().y)
	if NavigationServer3D.map_get_closest_point(m, probe) == Vector3.ZERO:
		return false
	_ready_ok[size] = true
	return true


func chunk_loaded(size: String, c: Vector2i) -> bool:
	return (_regions.get(size, {}) as Dictionary).has(c)


## 这一点附近有导航网吗：所在块已挂载，且贴网点离它水平 ≤ tol
func covers(p: Vector3, size: String, tol := 2.0) -> bool:
	if not chunk_loaded(size, NavDefs.chunk_of(p)) or not is_ready(size):
		return false
	var q := closest_point(p, size)
	return Vector2(q.x - p.x, q.z - p.z).length() <= tol and absf(q.y - p.y) < 3.0


## 贴网点。先只查所在块那一个区域（几百个多边形），离得远（贴着块边 / 网外）才查整张图
func closest_point(p: Vector3, size := "duck") -> Vector3:
	if not is_ready(size):
		return p
	var rid: RID = (_regions.get(size, {}) as Dictionary).get(NavDefs.chunk_of(p), RID())
	if rid.is_valid():
		var q := NavigationServer3D.region_get_closest_point(rid, p)
		if Vector2(q.x - p.x, q.z - p.z).length() < 1.0 and absf(q.y - p.y) < 3.0:
			return q
	return NavigationServer3D.map_get_closest_point(map(size), p)


## 寻路。optimize=true 走 Godot 的漏斗拉直（拐角已经贴着障碍切过去）。
## 区域限定（included_regions）：先只给起点块、终点块和两点连线经过的块；
## 终点没贴到目标（要绕到旁边的块）再放宽到"包围盒外扩一块"重查一次。
## 实测：不限区域 ~1.5 ms/条（起终点贴网要遍历全部 75 个区域），外扩一圈 ~0.7 ms，只走连线 ~0.2 ms。
func path(from: Vector3, to: Vector3, size := "duck", optimize := true) -> PackedVector3Array:
	if not is_ready(size):
		return PackedVector3Array()
	var t0 := Time.get_ticks_usec()
	var p := _query(from, to, size, optimize, _regions_on_line(from, to, size))
	if p.is_empty() or Vector2(p[p.size() - 1].x - to.x, p[p.size() - 1].z - to.z).length() > 1.5:
		var wide := _query(from, to, size, optimize, _regions_between(from, to, size))
		if not wide.is_empty() and (p.is_empty() or wide[wide.size() - 1].distance_to(to) < p[p.size() - 1].distance_to(to) - 0.5):
			p = wide
	_stats["paths"] = int(_stats["paths"]) + 1
	_stats["path_us"] = int(_stats["path_us"]) + (Time.get_ticks_usec() - t0)
	return p


func _query(from: Vector3, to: Vector3, size: String, optimize: bool, regions: Array[RID]) -> PackedVector3Array:
	var q := NavigationPathQueryParameters3D.new()
	q.map = map(size)
	q.start_position = from
	q.target_position = to
	q.path_postprocessing = NavigationPathQueryParameters3D.PATH_POSTPROCESSING_CORRIDORFUNNEL if optimize \
		else NavigationPathQueryParameters3D.PATH_POSTPROCESSING_EDGECENTERED
	q.metadata_flags = NavigationPathQueryParameters3D.PATH_METADATA_INCLUDE_NONE
	q.included_regions = regions
	q.path_search_max_distance = from.distance_to(to) * 3.0 + 40.0
	var r := NavigationPathQueryResult3D.new()
	NavigationServer3D.query_path(q, r)
	return r.path


## 两点连线经过的块（每 16 m 采样一次）+ 起终点块
func _regions_on_line(a: Vector3, b: Vector3, size: String) -> Array[RID]:
	var out: Array[RID] = []
	var regs := _regions.get(size, {}) as Dictionary
	var seen := {}
	var n := maxi(int(ceil(Vector2(b.x - a.x, b.z - a.z).length() / 16.0)), 1)
	for i in n + 1:
		var c := NavDefs.chunk_of(a.lerp(b, float(i) / float(n)))
		if seen.has(c):
			continue
		seen[c] = true
		var rid: RID = regs.get(c, RID())
		if rid.is_valid():
			out.append(rid)
	return out


func _regions_between(a: Vector3, b: Vector3, size: String) -> Array[RID]:
	var out: Array[RID] = []
	var regs := _regions.get(size, {}) as Dictionary
	var c0 := NavDefs.chunk_of(Vector3(minf(a.x, b.x), 0.0, minf(a.z, b.z))) - Vector2i.ONE
	var c1 := NavDefs.chunk_of(Vector3(maxf(a.x, b.x), 0.0, maxf(a.z, b.z))) + Vector2i.ONE
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var rid: RID = regs.get(Vector2i(cx, cz), RID())
			if rid.is_valid():
				out.append(rid)
	return out


## 附近随机一个能走到的点（巡逻 / 搜查用）。试 tries 次，失败返回 center 的贴网点
func random_point_near(center: Vector3, radius: float, size := "duck", tries := 6) -> Vector3:
	var base := closest_point(center, size)
	for i in tries:
		var a := randf() * TAU
		var r := sqrt(randf()) * radius
		var cand := center + Vector3(cos(a) * r, 0.0, sin(a) * r)
		var q := closest_point(cand, size)
		if Vector2(q.x - cand.x, q.z - cand.z).length() < 1.5 and absf(q.y - center.y) < 4.0:
			return q
	return base


## 两点之间能走通吗（路径终点贴到目标 tol 以内）
func reachable(from: Vector3, to: Vector3, size := "duck", tol := 1.0) -> bool:
	var p := path(from, to, size)
	if p.is_empty():
		return false
	var e := p[p.size() - 1]
	return Vector2(e.x - to.x, e.z - to.z).length() <= tol


func loaded_navmeshes(size: String) -> Dictionary:
	return _loaded_nm.get(size, {}) as Dictionary


func stats() -> Dictionary:
	var out := _stats.duplicate()
	for s in sizes:
		out["regions_" + s] = (_regions[s] as Dictionary).size()
	out["pending"] = _pending.size()
	out["avg_path_us"] = int(_stats["path_us"]) / maxi(int(_stats["paths"]), 1)
	return out


# ---------------------------------------------------------------- 流式挂载

## 除玩家以外再加焦点（调试相机、测试场景、远处的 Boss 战等）
func add_focus(n: Node3D) -> void:
	if not _extra_foci.has(n):
		_extra_foci.append(n)
	_focus_left = 0.0


func remove_focus(n: Node3D) -> void:
	_extra_foci.erase(n)


func _foci() -> Array[Vector3]:
	var out: Array[Vector3] = []
	# 本机玩家在 player 组，联机替身在 net_player 组（服务器上 12 个人各自一圈）
	for g in ["player", "net_player"]:
		for n in get_tree().get_nodes_in_group(g):
			if n is Node3D and is_instance_valid(n):
				out.append((n as Node3D).global_position)
	for n in _extra_foci.duplicate():
		if not is_instance_valid(n):
			_extra_foci.erase(n)
			continue
		out.append((n as Node3D).global_position)
	return out


func _refresh_regions() -> void:
	var foci := _foci()
	if foci.is_empty():
		return
	var keep := {}
	var want := {}
	for f in foci:
		var fc := NavDefs.chunk_of(f)
		var rk := load_radius + unload_slack
		for dz in range(-rk, rk + 1):
			for dx in range(-rk, rk + 1):
				var c := fc + Vector2i(dx, dz)
				if not NavDefs.valid(c):
					continue
				keep[c] = true
				if absi(dx) <= load_radius and absi(dz) <= load_radius:
					var d := float(dx * dx + dz * dz)
					want[c] = minf(float(want.get(c, INF)), d)
	var order := want.keys()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return float(want[a]) < float(want[b]))
	for s in sizes:
		var regs := _regions[s] as Dictionary
		for c in regs.keys():
			if not keep.has(c):
				_unload(s, c)
		for c in order:
			if regs.size() >= max_regions_per_size:
				break
			if regs.has(c) or not (_nonempty[s] as Dictionary).has(c):
				continue
			_request(s, c)


func _request(size: String, c: Vector2i) -> void:
	var ov := _overrides[size] as Dictionary
	if ov.has(c):
		_attach(size, c, ov[c] as NavigationMesh)
		return
	var p := NavDefs.navmesh_path(size, c)
	if _pending.has(p):
		return
	if ResourceLoader.load_threaded_request(p, "NavigationMesh") != OK:
		return
	_pending[p] = [size, c]


func _poll_pending() -> void:
	if _pending.is_empty():
		return
	for p in _pending.keys():
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var info: Array = _pending[p]
		_pending.erase(p)
		if st != ResourceLoader.THREAD_LOAD_LOADED:
			push_warning("[nav] 载入失败 %s" % p)
			continue
		var nm := ResourceLoader.load_threaded_get(p) as NavigationMesh
		if nm != null:
			_attach(info[0] as String, info[1] as Vector2i, nm)


func _attach(size: String, c: Vector2i, nm: NavigationMesh) -> void:
	var regs := _regions[size] as Dictionary
	var rid: RID = regs.get(c, RID())
	if not rid.is_valid():
		rid = NavigationServer3D.region_create()
		NavigationServer3D.region_set_map(rid, map(size))
		NavigationServer3D.region_set_transform(rid, Transform3D())
		NavigationServer3D.region_set_owner_id(rid, get_instance_id())
		regs[c] = rid
		if not _first_iter.has(size):
			_first_iter[size] = NavigationServer3D.map_get_iteration_id(map(size))
	NavigationServer3D.region_set_navigation_mesh(rid, nm)
	(_loaded_nm[size] as Dictionary)[c] = nm
	_stats["loads"] = int(_stats["loads"]) + 1
	regions_changed.emit(size)


func _unload(size: String, c: Vector2i) -> void:
	var regs := _regions[size] as Dictionary
	if not regs.has(c):
		return
	NavigationServer3D.free_rid(regs[c])
	regs.erase(c)
	(_loaded_nm[size] as Dictionary).erase(c)
	_stats["unloads"] = int(_stats["unloads"]) + 1
	regions_changed.emit(size)


## 立刻把某点周围的块同步挂上（测试场景 / 传送后用，不等线程）
func preload_around(p: Vector3, radius := 1) -> void:
	var fc := NavDefs.chunk_of(p)
	for s in sizes:
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				var c := fc + Vector2i(dx, dz)
				if not NavDefs.valid(c) or chunk_loaded(s, c) or not (_nonempty[s] as Dictionary).has(c):
					continue
				var ov := _overrides[s] as Dictionary
				var nm := ov[c] as NavigationMesh if ov.has(c) else load(NavDefs.navmesh_path(s, c)) as NavigationMesh
				if nm != null:
					_attach(s, c, nm)
		NavigationServer3D.map_force_update(map(s))


# ---------------------------------------------------------------- A-04 动态阻挡

## 放 / 撤一个动态阻挡（关上的门、倒塌的墙、路障）。0.3 s 去抖后在线程里重烘受影响的块，
## 烘完原地换掉区域的导航网，不掉帧。aabb 为世界坐标。
func set_blocker(id: String, aabb: AABB) -> void:
	_blockers[id] = aabb
	_mark_dirty(Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z))


func clear_blocker(id: String) -> void:
	if not _blockers.has(id):
		return
	var aabb: AABB = _blockers[id]
	_blockers.erase(id)
	_mark_dirty(Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z))


## 可破坏墙等改了碰撞几何后调：受影响的块按当前碰撞层重烘
func mark_area_dirty(r: Rect2) -> void:
	_mark_dirty(r)


func _mark_dirty(r: Rect2) -> void:
	var g := r.grow(NavDefs.BORDER + 0.5)
	var c0 := NavDefs.chunk_of(Vector3(g.position.x, 0.0, g.position.y))
	var c1 := NavDefs.chunk_of(Vector3(g.end.x, 0.0, g.end.y))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cz)
			if NavDefs.valid(c):
				_dirty[c] = true
	_dirty_left = 0.3


func rebakes_running() -> int:
	return _rebaking.size()


func _start_rebakes() -> void:
	if _cache_state == 0:
		_begin_cache()
	if _cache_state == 3:
		_gather_step()
		_dirty_left = 0.001
		return
	if _cache_state == 1:
		if not WorkerThreadPool.is_task_completed(_cache_task):
			_dirty_left = 0.1
			return
		WorkerThreadPool.wait_for_task_completion(_cache_task)
		_cache_state = 2
	for c in _dirty.keys():
		if _rebaking.has(c):
			continue   # 正在烘，烘完再看是否还脏
		_dirty.erase(c)
		var blockers: Array = []
		var cr := NavDefs.geom_rect(c)
		for id in _blockers:
			var b: AABB = _blockers[id]
			if cr.intersects(Rect2(b.position.x, b.position.z, b.size.x, b.size.z)):
				blockers.append({"aabb": b})
		var job := {"c": c, "blockers": blockers, "terrain": _terrain, "result": {}}
		var tid := WorkerThreadPool.add_task(_rebake_job.bind(job), false, "nav_rebake")
		_rebaking[c] = [tid, job]
	set_process(true)
	_poll_rebakes.call_deferred()


func _rebake_job(job: Dictionary) -> void:
	var c: Vector2i = job["c"]
	# 取几何也在线程里做：一块几万三角的筛选放主线程会卡掉几十毫秒
	var sg := NavSource.build_source(_pieces_for(c), job["terrain"] as Resource, c, job["blockers"] as Array)
	var res := {}
	for s in sizes:
		var nm := NavDefs.make_navmesh(s, c)
		NavigationServer3D.bake_from_source_geometry_data(nm, sg, Callable())
		res[s] = nm
	job["result"] = res


func _poll_rebakes() -> void:
	while not _rebaking.is_empty():
		for c in _rebaking.keys():
			var tid: int = (_rebaking[c] as Array)[0]
			if not WorkerThreadPool.is_task_completed(tid):
				continue
			WorkerThreadPool.wait_for_task_completion(tid)
			var job: Dictionary = (_rebaking[c] as Array)[1]
			_rebaking.erase(c)
			var res: Dictionary = job["result"]
			for s in res:
				(_overrides[s] as Dictionary)[c] = res[s]
				if chunk_loaded(s, c):
					_attach(s, c, res[s] as NavigationMesh)
			_stats["rebakes"] = int(_stats["rebakes"]) + 1
		if not _rebaking.is_empty():
			await get_tree().process_frame
	if not _dirty.is_empty():
		_dirty_left = 0.05


func _begin_cache() -> void:
	var lc := get_tree().current_scene.get_node_or_null("LevelCollision") if get_tree().current_scene != null else null
	var td := get_tree().current_scene.get_node_or_null("Terrain") if get_tree().current_scene != null else null
	_terrain = td.get("data") as Resource if td != null else load("res://games/duckov/data/terrain_height_world.res")
	# 不用 find_children：一次遍历 ~4 万个节点要 30 ms+，改成分帧广度优先
	_gather_nodes = [lc] if lc != null else []
	if get_tree().current_scene != null:
		var street := get_tree().current_scene.get_node_or_null("OldStreetBuildings")
		if street != null:
			_gather_nodes.append(street)
	_gather_raw = []
	_gather_i = 0
	_cache_state = 3


func _gather_step() -> void:
	var budget := GATHER_PER_FRAME
	while budget > 0 and _gather_i < _gather_nodes.size():
		var n: Node = _gather_nodes[_gather_i]
		_gather_i += 1
		budget -= 1
		if n == null or not is_instance_valid(n):
			continue
		var cs := n as CollisionShape3D
		if cs != null:
			if not cs.disabled and cs.shape is ConcavePolygonShape3D:
				_gather_raw.append([cs.shape, cs.global_transform])
			continue
		_gather_nodes.append_array(n.get_children())
	if _gather_i < _gather_nodes.size():
		return
	var raw := _gather_raw
	_gather_nodes = []
	_gather_raw = []
	_cache_state = 1
	_cache_task = WorkerThreadPool.add_task(_build_cache.bind(raw), false, "nav_shape_cache")


func _build_cache(raw: Array) -> void:
	var out: Array = []
	for e in raw:
		var box := _shape_aabb(e[0] as ConcavePolygonShape3D, e[1] as Transform3D)
		out.append([e[0], e[1], Rect2(box.position.x, box.position.z, box.size.x, box.size.z)])
	_shape_cache = out


func _shape_aabb(sh: ConcavePolygonShape3D, xf: Transform3D) -> AABB:
	var f: PackedVector3Array = xf * sh.get_faces()
	if f.is_empty():
		return AABB()
	var box := AABB(f[0], Vector3.ZERO)
	for v in f:
		box = box.expand(v)
	return box


func _pieces_for(c: Vector2i) -> Array:
	var out: Array = []
	var r := NavDefs.geom_rect(c)
	for e in _shape_cache:
		if not (e[2] as Rect2).intersects(r):
			continue
		var f: PackedVector3Array = (e[1] as Transform3D) * (e[0] as ConcavePolygonShape3D).get_faces()
		out.append(NavSource._clip_to(f, r))
	return out
