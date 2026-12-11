extends SceneTree
## MAP.0 / M-05 + M-09 + M-15 —— 关卡几何审计门禁。
##
## 之前这四条（空气墙 0 / 悬空物 0 / 门洞可通行 / 重叠面清理）散在
## `_hole_audit.gd` `_wall_audit.gd` `_walkmap.gd` `door_audit.gd` 里，每个都把
## `res://games/duckov/scenes/level34_*.scn` 写死在顶部常量上 —— 换一张图就没
## 跑得动，也就根本没进 CI。这里按 LevelConfig 重写：给 id 就审这张图。
##
## 判定口径（改了要同步改 level_audit_spec.gd 的注释）：
##   空气墙   —— 碰撞体在世界里找不到任何渲染内容罩着它（渲染层缺东西）
##   悬空物   —— 从实例底面往下 float_probe 米打不到任何碰撞（底下是空的）
##   门洞通行 —— 门洞盒内部三个高度横穿一条线，线上不能有碰撞
##   重叠面   —— 同网格同位姿的重复实例，加网格内部被去重掉的重复三角
##   可达性   —— 从出生点按"迈得上去"的高度做 BFS，看能站的格子覆盖了多少
##   尺度     —— Y-up、原点、厘米当米这三件事
##
## 生命周期：这是一个 SceneTree 脚本，物理门禁（悬空/门洞/出生点）要真的
## 打射线，所以流程是「纯数据门禁 → 把碰撞产物塞进物理世界 → 跑几帧物理
## → 收工卸掉 → 下一张图」。--all 也是一张一张来，绝不把两张图的碰撞场景
## 同时塞进同一个物理世界（那样互相挡射线，结论全是假的）。
##
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/level_audit.gd -- --level level34
##   godot --headless --path . --script res://games/duckov/tools/level_audit.gd -- --all
## 报告: tools/_out/level/<id>/audit.json（同时打一行 [level-audit] 给 CI）
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelField := preload("res://games/duckov/scripts/level/level_field.gd")
const LevelAuditSpec := preload("res://games/duckov/scripts/level/level_audit_spec.gd")

## 一次审计里最多打多少条悬空探测射线（大头是大地形，够用了）
const FLOAT_LIMIT := 30000
## 超过这个体量的实例当地基看，不查悬空（地形 / 整栋建筑外壳）
const FLOAT_SKIP_FOOTPRINT := 60.0
## 底面比当地地形面高不超过这么多（米）就算贴着地形站，不查悬空。
## 地形是三角网插值出来的，实例 AABB 又是方的，几厘米的出入很正常。
const FLOAT_TERRAIN_EPS := 0.10
## 门洞里横穿的三个离地高度（米）：脚踝 / 腰 / 头
const DOOR_HEIGHTS := [0.5, 1.0, 1.6]
## 碰撞体塞进物理世界后，空跑几帧才登记进 space state
const PHYSICS_WARMUP := 6

var _cfg = null
var _ids: Array[String] = []
var _idx := 0
var _node: Node = null
## 临时地形碰撞体（M-06 之前先用世界地形），和碰撞产物一起挂、一起卸
var _terrain_node: Node = null
var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _solid: Array[Dictionary] = []
var _all: Array[Dictionary] = []
## 作用域内的实例（关卡矩形里），可达性高度场只吃这些
var _in_scope: Array[Dictionary] = []
var _doors: Array[Dictionary] = []
var _manifest: Dictionary = {}
var _render_aabbs := PackedFloat32Array()
var _spawn := Vector3.ZERO
## 审计作用域：关卡矩形（effective_world_rect）。几何门禁只判这里面的东西 ——
## 源场景里飘在关卡外的离群实例（level34 有 1500+ 个）既没有地形罩着、也不在
## 可玩范围内，算进去只会把悬空 / 门洞门禁拖成全红。跳过多少要在报告里说清楚。
var _scope := Rect2()
var _gate_count := 0
var _gate_red := 0
var _audited: Array[String] = []
var _skipped: Array[String] = []
var _t0 := 0
var _trace_dir := ""


## 计时打点：大图审计要跑几分钟，卡在哪一步得看得见
func _lap(msg: String) -> void:
	var line := "[audit-trace] %7d ms  %s" % [Time.get_ticks_msec() - _t0, msg]
	print(line)
	if _trace_dir.is_empty():
		return
	var f := FileAccess.open("%s/audit_trace.txt" % _trace_dir, FileAccess.READ_WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_line(line)
	f.close()


# ---------- 流程 ----------

func _initialize() -> void:
	_t0 = Time.get_ticks_msec()
	if _has("--all"):
		_ids = LevelRegistry.ids()
	else:
		_ids = [_arg("--level", LevelRegistry.current_id())]
	_idx = 0
	_next()


## 一张一张推进：纯数据门禁先跑掉，能进物理就挂上去等帧，不能就接着下一张
func _next() -> void:
	while _idx < _ids.size():
		var id := _ids[_idx] as String
		_idx += 1
		var cfg := LevelRegistry.load_config(id)
		if cfg == null:
			print("[level-audit] 红：%s 的配置不存在（%s）" % [id, LevelRegistry.config_path(id)])
			_gate_count += 1
			_gate_red += 1
			continue
		if not _has_reports(cfg):
			# 没烘过的图（拼图世界就是）不能判红，跳过并说清楚
			print("[level-audit] 跳过 %s：%s 下没有烘焙报告，先跑 level_bake.gd -- --level %s" % [
				id, cfg.reports_dir, id])
			_skipped.append(id)
			continue
		_cfg = cfg
		_trace_dir = cfg.ensure_report_dir()
		_audited.append(id)
		_lap("开始 %s" % id)
		_audit_data(id)
		if _start_physics():
			_lap("挂上碰撞产物，等物理帧")
			return
	_finish()


func _finish() -> void:
	print("[level-audit] 图=%d 门禁=%d 红=%d 已审=[%s] 跳过=[%s]" % [
		_ids.size(), _gate_count, _gate_red,
		",".join(_audited), ",".join(_skipped)])
	quit(1 if _gate_red > 0 else 0)


## 有没有烘过：没有报告就不能判红（拼图世界归另一条链路管）
func _has_reports(cfg) -> bool:
	var dir := ProjectSettings.globalize_path(cfg.reports_dir)
	return FileAccess.file_exists("%s/bake_manifest.json" % dir) \
		or FileAccess.file_exists("%s/instances.csv" % dir)


func _audit_data(id: String) -> void:
	var dir: String = _cfg.ensure_report_dir()
	_scope = _cfg.effective_world_rect()
	_lap("作用域 %s" % str(_scope))
	_read_manifest(dir)
	_lap("manifest")
	_read_instances(dir)
	_lap("instances: 全部=%d 实体=%d 作用域内=%d" % [
		_all.size(), _solid.size(), _in_scope.size()])
	_read_doors(dir)
	_lap("doors: keep=%d" % _doors.size())
	_read_render_aabbs()
	_lap("render aabbs: %d 个盒子" % (_render_aabbs.size() / 6))
	_spawn = _resolve_spawn()
	_lap("spawn=%s" % str(_spawn))

	var checks: Array[Dictionary] = []
	checks.append(_check_scale())
	_lap("check scale")
	checks.append(_check_overlap())
	_lap("check overlap")
	checks.append(_check_airwall())
	_lap("check airwall")
	# 同 level_bake：地形不在碰撞产物里，可达性 / 出生点要自己把地形压进高度场，
	# 否则露天一格地面都没有，reach 恒为 0/0。
	# 只算关卡矩形内的实例：外面的离群实例没有地形，算进来只会拉低覆盖率。
	var _spec: LevelAuditSpec = _cfg.audit_spec as LevelAuditSpec
	var _extent := maxf(_scope.size.x, _scope.size.y)
	var _cell := LevelField.cell_for(_extent, _spec.reach_step, _spec.reach_min_cells_across)
	var field := LevelField.build(_in_scope, _cell, true,
		_cfg.terrain_height(), _cfg.terrain_offset(), _cfg.terrain_rect(), _scope,
		_door_prisms())
	_lap("field: cell=%.2f cells=%d solid=%d" % [field.get("cell", 0.0) as float,
		field.get("cells", 0), field.get("solid_instances", 0)])
	checks.append(_check_reach(field))
	_lap("check reach")

	var red := 0
	for c in checks:
		if not (c as Dictionary).get("pass", false) as bool:
			red += 1
	_gate_count += checks.size()
	_gate_red += red
	_write_audit(dir, checks, red)
	print("[level-audit] id=%s 门禁=%d 红=%d 空气墙=%d 悬空=%d 门洞=%s 重叠=%d 可达=%s 尺度=%s" % [
		id, checks.size(), red,
		_val(checks, "airwall", "count"), _val(checks, "float", "count"),
		"%.4f" % _fval(checks, "door_pass", "rate"), _val(checks, "overlap", "count"),
		"%.4f" % _fval(checks, "reach", "coverage"), "Y" if _flag(checks, "scale") else "N"])
	for c in checks:
		var cc := c as Dictionary
		if not (cc.get("pass", false) as bool):
			print("[level-audit]   红·%s：%s" % [cc.get("name", ""), cc.get("detail", "")])


func _val(checks: Array, name: String, key: String) -> int:
	for c in checks:
		var cc := c as Dictionary
		if (cc.get("name", "") as String) == name:
			return cc.get(key, 0) as int
	return 0


## 同一个取值器，但按浮点返回 —— 覆盖率 / 通行率用 int 取会一律显示 0
func _fval(checks: Array, name: String, key: String) -> float:
	for c in checks:
		var cc := c as Dictionary
		if (cc.get("name", "") as String) == name:
			return cc.get(key, 0.0) as float
	return 0.0


func _flag(checks: Array, name: String) -> bool:
	for c in checks:
		var cc := c as Dictionary
		if (cc.get("name", "") as String) == name:
			return cc.get("pass", false) as bool
	return false


# ---------- 读报告 / 产物 ----------

func _read_manifest(dir: String) -> void:
	_manifest = {}
	var p := "%s/bake_manifest.json" % dir
	if not FileAccess.file_exists(p):
		push_warning("[level-audit] 没有 bake_manifest.json，先跑 level_bake.gd")
		return
	var f := FileAccess.open(p, FileAccess.READ)
	var txt := f.get_as_text() if f != null else ""
	if f != null:
		f.close()
	var j := JSON.new()
	if j.parse(txt) == OK:
		_manifest = j.get_data() as Dictionary


func _read_instances(dir: String) -> void:
	_all = []
	_solid = []
	_in_scope = []
	var rows := _csv("%s/instances.csv" % dir)
	for r in rows:
		var d := r as Dictionary
		var ab := _box(d)
		var item := {"name": d.get("name", ""), "ab": ab,
			"solid": (d.get("solid", "N") as String) == "Y",
			"category": d.get("category", ""), "reason": d.get("reason", ""),
			"footprint": _f(d, "footprint")}
		_all.append(item)
		if item["solid"] as bool:
			_solid.append(item)
		if _in_scope_rect(ab):
			_in_scope.append(item)


## 盒子中心落在关卡矩形里 = 参与几何门禁。矩形没填（老配置）就当全在作用域内。
func _in_scope_rect(ab: AABB) -> bool:
	if _scope.size.x <= 0.0 or _scope.size.y <= 0.0:
		return true
	var c := ab.get_center()
	return _scope.has_point(Vector2(c.x, c.z))


## 报告里存的是 min/max 两端，AABB 构造要的是 (position, size)。
## 之前直接拿 max 当 size，坐标一为负就是负体积，AABB 上任何操作都会刷
## "size is negative"，9 百万次直接把审计拖死。
func _box(d: Dictionary) -> AABB:
	var mn := Vector3(_f(d, "min_x"), _f(d, "min_y"), _f(d, "min_z"))
	var mx := Vector3(_f(d, "max_x"), _f(d, "max_y"), _f(d, "max_z"))
	return AABB(mn, mx - mn)


func _read_doors(dir: String) -> void:
	_doors = []
	for r in _csv("%s/doors.csv" % dir):
		var d := r as Dictionary
		if (d.get("keep", "N") as String) != "Y":
			continue
		var box := _box(d)
		# 关卡矩形外的门洞不审：那儿连地面都没有，"没地板"是实情但不是关卡的锅
		if not _in_scope_rect(box):
			continue
		_doors.append({"name": d.get("name", ""), "box": box})


## 门洞 prism（M-08 开凿后的洞口盒）喂给高度场：碰撞层已经把门楣剔掉了，
## 天花板层不跟着抬的话每个门口净空都只有门楣高，房间会被判成走不到的孤岛。
## 与 level_bake 的 _prisms 同源（bake 写 doors.csv，audit 读回来）。
func _door_prisms() -> Array[AABB]:
	var out: Array[AABB] = []
	for d in _doors:
		out.append((d as Dictionary)["box"] as AABB)
	return out


func _read_render_aabbs() -> void:
	_render_aabbs = PackedFloat32Array()
	if not FileAccess.file_exists(_cfg.render_out):
		return
	var ps := load(_cfg.render_out)
	if not (ps is PackedScene):
		return
	var st := (ps as PackedScene).get_state()
	for i in st.get_node_count():
		for p in st.get_node_property_count(i):
			if st.get_node_property_name(i, p) == "group_aabbs":
				var v: Variant = st.get_node_property_value(i, p)
				if v is PackedFloat32Array:
					_render_aabbs = v as PackedFloat32Array
				return


## 出生点：产物里写了就用产物（那才是烘焙真正写进去的），否则用配置
func _resolve_spawn() -> Vector3:
	if not FileAccess.file_exists(_cfg.collision_out):
		return _cfg.spawn
	var ps := load(_cfg.collision_out)
	if not (ps is PackedScene):
		return _cfg.spawn
	var st := (ps as PackedScene).get_state()
	for i in st.get_node_count():
		for p in st.get_node_property_count(i):
			if st.get_node_property_name(i, p) == "spawn_position":
				var v: Variant = st.get_node_property_value(i, p)
				if v is Vector3:
					return v as Vector3
	return _cfg.spawn


func _csv(path: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not FileAccess.file_exists(path):
		push_warning("[level-audit] 缺报告：%s" % path)
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	var header := (f.get_line() as String).split(",")
	while not f.eof_reached():
		var line := f.get_line()
		if (line as String).is_empty():
			continue
		var cells := (line as String).split(",")
		var row: Dictionary = {}
		for i in mini(cells.size(), header.size()):
			row[header[i] as String] = cells[i]
		out.append(row)
	f.close()
	return out


func _f(d: Dictionary, key: String) -> float:
	var v: Variant = d.get(key, "")
	if v == null:
		return 0.0
	return float(v as String) if v is String else float(v)


# ---------- 纯数据门禁 ----------

## 尺度一致性（M-15）：Y-up（水平尺寸远大于竖直）、原点没跑飞、没把厘米当米
func _check_scale() -> Dictionary:
	var spec = _cfg.audit_spec
	var ab := _level_aabb()
	var s := ab.size
	var horiz := maxf(s.x, s.z)
	var issues: Array[String] = []
	if s.y <= 0.0:
		issues.append("竖直尺寸为 0")
	elif horiz < s.y * (spec.up_axis_ratio as float):
		issues.append("不像 Y-up，水平 %.1f < 竖直 %.1f × %.1f" % [
			horiz, s.y, spec.up_axis_ratio as float])
	if s.y > (spec.max_height as float):
		issues.append("竖直 %.1f m 超过上限 %.1f（多半是把厘米当米）" % [
			s.y, spec.max_height as float])
	var c := ab.get_center()
	var d := Vector2(c.x, c.z).length()
	if d > (spec.origin_tolerance as float):
		issues.append("中心离原点 %.1f m 超过 %.1f" % [d, spec.origin_tolerance as float])
	# 关卡矩形外的实体不进包围盒，但数量要摆在报告里：涨了说明源场景变了
	var outside := 0
	for it in _solid:
		if not _in_scope_rect((it as Dictionary)["ab"] as AABB):
			outside += 1
	return {"name": "scale", "pass": issues.is_empty(), "count": issues.size(),
		"detail": "；".join(issues) if not issues.is_empty() else "Y-up / 原点 / 尺度正常",
		"size": [s.x, s.y, s.z], "center": [c.x, c.y, c.z],
		"out_of_scope": outside}


## 关卡包围盒：只收关卡矩形内的实体实例。
## 源场景里散在关卡外的远景装饰（level34 的 RandomGeneratorMesh_* 之类）能飘到
## ±300 m 高、离关卡几公里远。算进包围盒的话"竖直 564 m 超过上限"这种红纯属噪音
## —— 尺度门禁要抓的是"整张图把厘米当米烘了"，不是这些离群装饰。
func _level_aabb() -> AABB:
	var out := AABB()
	var first := true
	for d in _in_scope:
		if not (d.get("solid", false) as bool):
			continue
		var ab: AABB = d["ab"] as AABB
		out = ab if first else out.merge(ab)
		first = false
	if not first:
		return out
	# 作用域内一个实体都没有（配置没填世界矩形 / 实例表为空）时才退回 manifest
	var m: Variant = _manifest.get("level_aabb", null)
	if m is Dictionary:
		var mn: Array = (m as Dictionary).get("min", []) as Array
		var mx: Array = (m as Dictionary).get("max", []) as Array
		if mn.size() == 3 and mx.size() == 3:
			return AABB(Vector3(mn[0], mn[1], mn[2]),
				Vector3(mx[0], mx[1], mx[2]) - Vector3(mn[0], mn[1], mn[2]))
	return AABB()


## 重叠面（M-05 第四条）：同网格同位姿的重复实例 + 网格内部被去重掉的重复三角。
## 后者烘焙时已经清掉了，这里只报数不清零 —— 突然涨一位数说明源场景变了。
func _check_overlap() -> Dictionary:
	var spec = _cfg.audit_spec
	var eps: float = 1000.0 / maxf(0.001, spec.overlap_eps as float)
	var seen: Dictionary = {}
	var dup := 0
	var sample: Array[String] = []
	var limit: int = spec.overlap_sample_limit as int
	var scanned := 0
	for d in _solid:
		scanned += 1
		if limit > 0 and scanned > limit:
			break
		var ab: AABB = d["ab"] as AABB
		var k := "%s|%d,%d,%d|%d,%d,%d" % [
			d["name"],
			int(ab.position.x * eps), int(ab.position.y * eps), int(ab.position.z * eps),
			int(ab.end.x * eps), int(ab.end.y * eps), int(ab.end.z * eps)]
		if seen.has(k):
			dup += 1
			if sample.size() < 10:
				sample.append(d["name"] as String)
		else:
			seen[k] = true
	var faces: int = _manifest.get("overlap_duplicates", 0) as int
	var ok := dup <= (spec.overlap_max as int)
	return {"name": "overlap", "pass": ok, "count": dup, "faces_deduped": faces,
		"sample": sample, "limit": spec.overlap_max,
		"detail": "重复实例 %d（限 %d），网格内去重三角 %d%s" % [
			dup, spec.overlap_max as int, faces,
			"，例：" + ", ".join(sample) if dup > 0 else ""]}


## 空气墙（M-05 第一条）：有碰撞、渲染层却罩不住它 —— 玩家撞在看不见的东西上。
## 渲染层的分组 AABB 是合并过的，所以这条主要防"碰撞比渲染多"的回归。
func _check_airwall() -> Dictionary:
	var spec = _cfg.audit_spec
	var skin: float = spec.airwall_skin as float
	var misses := 0
	var sample: Array[String] = []
	var covered := 0
	if _render_aabbs.is_empty():
		return {"name": "airwall", "pass": false, "count": 0,
			"detail": "读不到渲染产物的 group_aabbs，先跑 level_bake.gd"}
	var boxes: Array[AABB] = []
	for i in range(0, _render_aabbs.size() - 5, 6):
		boxes.append(AABB(Vector3(_render_aabbs[i], _render_aabbs[i + 1], _render_aabbs[i + 2]),
			Vector3(_render_aabbs[i + 3], _render_aabbs[i + 4], _render_aabbs[i + 5])))
	for d in _solid:
		var ab: AABB = (d["ab"] as AABB).grow(skin)
		var hit := false
		for b in boxes:
			if (b as AABB).intersects(ab):
				hit = true
				break
		if hit:
			covered += 1
		else:
			misses += 1
			if sample.size() < 10:
				sample.append(d["name"] as String)
	var ok := misses <= (spec.airwall_max as int)
	return {"name": "airwall", "pass": ok, "count": misses, "covered": covered,
		"limit": spec.airwall_max, "sample": sample,
		"detail": "没渲染罩住的碰撞体 %d（限 %d）%s" % [
			misses, spec.airwall_max as int,
			"，例：" + ", ".join(sample) if misses > 0 else ""]}


## 可达性（M-09）：从出生点 BFS，能站的格子里走得到多少；走不到的再按连通块统计
## —— 台地顶 / 屋顶这种迈不上去的小平台会拉低覆盖率，但不算关卡有问题，真正要抓
## 的是"有一大块和出生点不连通"。所以两个条件都得过。
func _check_reach(field: Dictionary) -> Dictionary:
	var spec = _cfg.audit_spec
	var ss = _cfg.spawn_spec
	var r := LevelField.reach(field, _spawn, ss.clearance as float,
		spec.reach_step_height as float, spec.reach_max_cells as int)
	var cov: float = r.get("coverage", 0.0) as float
	# 门禁只认"围死"块里最大的那块：抬升平台（屋顶 / 台地）连成片是合法设计，
	# 拿不分类型的最大孤立块判红，等于不许一张图有连片的屋顶。
	var ir: float = r.get("sealed_largest_ratio", 0.0) as float
	var cov_min: float = spec.reach_coverage_min as float
	var ir_max: float = spec.reach_island_ratio_max as float
	var sr: float = r.get("sealed_ratio", 0.0) as float
	var sr_max: float = spec.reach_sealed_ratio_max as float
	var why: Array[String] = []
	if cov < cov_min:
		why.append("覆盖率 %.1f%% 低于下限 %.0f%%" % [cov * 100.0, cov_min * 100.0])
	if ir > ir_max:
		why.append("最大围死块 %d 格占 %.1f%%，超过上限 %.0f%%" % [
			r.get("sealed_largest", 0) as int, ir * 100.0, ir_max * 100.0])
	if sr > sr_max:
		why.append("围死 %d 格占 %.1f%%，超过上限 %.0f%%" % [
			r.get("sealed_cells", 0) as int, sr * 100.0, sr_max * 100.0])
	var ok := why.is_empty()
	var trunc: bool = r.get("truncated", false) as bool
	return {"name": "reach", "pass": ok, "coverage": snappedf(cov, 0.0001),
		"reached": r.get("reached", 0), "walkable": r.get("walkable", 0),
		"blocked_by_ceil": r.get("blocked_by_ceil", 0),
		"island_count": r.get("island_count", 0),
		"island_largest": r.get("island_largest", 0),
		"island_largest_ratio": snappedf(r.get("island_largest_ratio", 0.0) as float, 0.0001),
		"island_largest_rect": r.get("island_largest_rect", []),
		"sealed_largest": r.get("sealed_largest", 0),
		"sealed_largest_ratio": snappedf(ir, 0.0001),
		"sealed_largest_rect": r.get("sealed_largest_rect", []),
		"raised_largest": r.get("raised_largest", 0),
		"raised_largest_ratio": snappedf(r.get("raised_largest_ratio", 0.0) as float, 0.0001),
		"raised_cells": r.get("raised_cells", 0), "raised_blocks": r.get("raised_blocks", 0),
		"sealed_cells": r.get("sealed_cells", 0), "sealed_blocks": r.get("sealed_blocks", 0),
		"sealed_ratio": snappedf(sr, 0.0001),
		"limit": cov_min, "island_limit": ir_max, "sealed_limit": sr_max,
		"truncated": trunc,
		"orphan_sample": r.get("orphan_sample", []),
		"orphan_detail": r.get("orphan_detail", []),
		"detail": "可达 %d/%d（%.1f%%，下限 %.0f%%）；走不到的 %d 块里抬升平台 %d 块 %d 格（最大 %d 格）、围死 %d 块 %d 格（%.1f%%，上限 %.0f%%；最大 %d 格占 %.1f%%，上限 %.0f%%）%s%s" % [
			r.get("reached", 0), r.get("walkable", 0), cov * 100.0, cov_min * 100.0,
			r.get("island_count", 0) as int,
			r.get("raised_blocks", 0) as int, r.get("raised_cells", 0) as int,
			r.get("raised_largest", 0) as int,
			r.get("sealed_blocks", 0) as int, r.get("sealed_cells", 0) as int,
			sr * 100.0, sr_max * 100.0,
			r.get("sealed_largest", 0) as int, ir * 100.0, ir_max * 100.0,
			"（BFS 撞到 max_cells=%d 预算，没走完）" % [spec.reach_max_cells as int] if trunc else "",
			" —— " + "；".join(why) if not why.is_empty() else ""]}


# ---------- 物理门禁 ----------

## 把碰撞产物挂上去，等 _physics_process 跑够帧再判。挂不上就直接判红。
func _start_physics() -> bool:
	var why := ""
	var ps: PackedScene = null
	if not FileAccess.file_exists(_cfg.collision_out):
		why = "碰撞产物不存在：%s" % _cfg.collision_out
	else:
		var raw := load(_cfg.collision_out)
		if raw is PackedScene:
			ps = raw as PackedScene
		else:
			why = "碰撞产物不是 PackedScene：%s" % _cfg.collision_out
	if ps == null:
		_record_physics([
			{"name": "door_pass", "pass": false, "count": 0, "rate": 0.0, "detail": why},
			{"name": "float", "pass": false, "count": 0, "detail": why},
			{"name": "spawn_ground", "pass": false, "count": 1, "detail": why}])
		return false
	_node = ps.instantiate()
	root.add_child(_node)
	# 地面不在碰撞产物里 —— 运行时是 terrain.tscn 铺的。不挂地形的话
	# 悬空探测往下一根都打不中（全误报）、门洞找不到地板、出生点脚下也是空的。
	_terrain_node = _make_terrain_body()
	if _terrain_node != null:
		root.add_child(_terrain_node)
	_frame = 0
	_st = null
	return true


## 造一个和运行时 terrain.tscn 等价的地形碰撞体，坐标从世界系挪回本图局部系。
## 写死在审计里是因为高度场资源就那一份，没必要再拉一个 scene 进来。
func _make_terrain_body() -> Node:
	var th: Resource = _cfg.terrain_height()
	if th == null:
		return null
	var w: int = th.get("width") as int
	var d: int = th.get("depth") as int
	var hs: PackedFloat32Array = th.get("heights") as PackedFloat32Array
	if w <= 1 or d <= 1 or hs.size() < w * d:
		return null
	var cell: float = th.get("cell_size") as float
	var r: Rect2 = th.get("world_rect") as Rect2
	var sh := HeightMapShape3D.new()
	sh.map_width = w
	sh.map_depth = d
	sh.map_data = hs
	var col := CollisionShape3D.new()
	col.shape = sh
	# HeightMapShape3D 的采样点间距固定 1、中心在原点，所以 XZ 缩放到格距、
	# Y 保持 1，再把原点挪到覆盖矩形的中心（与 scripts/terrain.gd 一致）
	col.scale = Vector3(cell, 1.0, cell)
	col.position = Vector3(
		r.position.x + cell * float(w - 1) * 0.5, 0.0,
		r.position.y + cell * float(d - 1) * 0.5)
	var body := StaticBody3D.new()
	body.name = "AuditTerrain"
	body.add_child(col)
	# 高度场是世界坐标，产物是本图局部坐标，整体反向平移回来
	var off := _cfg.terrain_offset() as Vector2
	body.position = Vector3(-off.x, 0.0, -off.y)
	return body


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < PHYSICS_WARMUP:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	var out: Array[Dictionary] = [_check_doors(), _check_float(), _check_spawn()]
	_record_physics(out)
	if _node != null:
		root.remove_child(_node)
		_node.free()
		_node = null
	if _terrain_node != null:
		root.remove_child(_terrain_node)
		_terrain_node.free()
		_terrain_node = null
	_next()
	return false


func _record_physics(out: Array[Dictionary]) -> void:
	var red := 0
	for c in out:
		if not (c as Dictionary).get("pass", false) as bool:
			red += 1
	_gate_count += out.size()
	_gate_red += red
	_write_audit(_cfg.ensure_report_dir(), out, red, "audit_physics")
	print("[level-audit] id=%s 物理门禁=%d 红=%d 门洞=%s 悬空=%d 出生点=%s" % [
		_cfg.id, out.size(), red,
		str(_pval(out, "door_pass", "rate")), _pval(out, "float", "count"),
		"Y" if _flag(out, "spawn_ground") else "N"])
	for c in out:
		var cc := c as Dictionary
		if not (cc.get("pass", false) as bool):
			print("[level-audit]   红·%s：%s" % [cc.get("name", ""), cc.get("detail", "")])


func _pval(checks: Array, name: String, key: String):
	for c in checks:
		var cc := c as Dictionary
		if (cc.get("name", "") as String) == name:
			return cc.get(key, 0)
	return 0


## 门洞可通行（M-05 第三条）：门洞盒内部横穿一条线，线上不能有碰撞。
## 从盒心往外打（盒内应当已被开凿掏空），打得到东西就说明洞没开通。
## 落脚面按足迹内缩的 5 个点取中位：门洞 prism 比门本身宽（M-08 按 carve_w_pad
## 外扩），盒心常常正好压在地板接缝上或落在地板边缘外几毫米，只打盒心那一条会
## 漏过去，把通得好好的门报成"没地板"（level34 21 个、level10 46 个里绝大多数）。
func _check_doors() -> Dictionary:
	var spec = _cfg.audit_spec
	var limit: int = spec.door_limit as int
	var samples: int = spec.door_samples as int
	var total := 0
	var passed := 0
	var blocked: Array[String] = []
	var nofloor := 0
	var nofloor_detail: Array[Dictionary] = []
	var recovered := 0
	for d in _doors:
		if total >= limit:
			break
		total += 1
		var box: AABB = d["box"] as AABB
		if box.size == Vector3.ZERO:
			# doors.csv 少了数值列，读不到盒子 —— 这是报告的问题不是关卡的问题
			if blocked.size() < 3:
				blocked.append("%s(报告没数值列)" % (d["name"] as String))
			continue
		var floor_y := _door_floor(box)
		if floor_y == INF:
			if blocked.size() < 10:
				blocked.append("%s(没地板)" % (d["name"] as String))
			nofloor += 1
			if nofloor_detail.size() < 3:
				nofloor_detail.append(_nofloor_info(d["name"] as String, box))
			continue
		if _door_floor_center(box) == INF:
			# 盒心那一条漏了、靠其余探点才找到地板 —— 旧口径会把这些门算成堵死
			recovered += 1
		var dir := _through_axis(box)
		var half := absf(box.size.dot(dir)) * 0.5
		var ok := true
		for i in mini(samples, DOOR_HEIGHTS.size()):
			var y: float = floor_y + DOOR_HEIGHTS[i]
			if y > box.end.y:
				continue
			var c := Vector3(box.get_center().x, y, box.get_center().z)
			if _hit(c, c + dir * (half - 0.05)) or _hit(c, c - dir * (half - 0.05)):
				ok = false
				break
		if ok:
			passed += 1
		elif blocked.size() < 10:
			blocked.append(d["name"] as String)
	var rate: float = (float(passed) / float(total)) if total > 0 else 0.0
	var ok := rate >= (spec.door_pass_min as float)
	return {"name": "door_pass", "pass": ok, "rate": snappedf(rate, 0.0001),
		"total": total, "passed": passed, "limit": spec.door_pass_min,
		"blocked_sample": blocked,
		"nofloor": nofloor, "nofloor_detail": nofloor_detail, "recovered": recovered,
		"detail": "门洞通行 %d/%d（%.1f%%），下限 %.0f%%%s" % [
			passed, total, rate * 100.0, (spec.door_pass_min as float) * 100.0,
			("，堵住的：" + ", ".join(blocked) if not blocked.is_empty() else "")
			+ ("（多点采样救回 %d 个盒心漏采样的门）" % recovered if recovered > 0 else "")]}


## 门洞里往下探不到地板时，把现场记进报告（不 print）：洞口悬空、地形错层、
## 还是地板压根没碰撞，是三种不同的修法，报告使用者得能一眼分开。
func _nofloor_info(name: String, box: AABB) -> Dictionary:
	var c := box.get_center()
	var from := Vector3(c.x, box.end.y - 0.1, c.z)
	var down := _st.intersect_ray(PhysicsRayQueryParameters3D.create(
		from, Vector3(c.x, box.position.y - 50.0, c.z))) as Dictionary
	var up := _st.intersect_ray(PhysicsRayQueryParameters3D.create(
		from, Vector3(c.x, box.end.y + 50.0, c.z))) as Dictionary
	var th: Resource = _cfg.terrain_height()
	var ty := -9999.0
	if th != null and th.has_method("height_at"):
		ty = th.call("height_at", c.x + _cfg.terrain_offset().x,
			c.z + _cfg.terrain_offset().y) as float
	return {"name": name,
		"center": [snappedf(c.x, 0.01), snappedf(c.z, 0.01)],
		"hole_y": [snappedf(box.position.y, 0.001), snappedf(box.end.y, 0.001)],
		"terrain": snappedf(ty, 0.001),
		"down_y": snappedf(((down["position"] as Vector3).y) if not down.is_empty() else -9999.0, 0.001),
		"down_hit": _collider_name(down),
		"up_y": snappedf(((up["position"] as Vector3).y) if not up.is_empty() else -9999.0, 0.001),
		"up_hit": _collider_name(up)}


static func _collider_name(hit: Dictionary) -> String:
	if hit.is_empty():
		return ""
	var col: Object = hit.get("collider")
	if col == null:
		return ""
	return (col as Node).name if col is Node else str(col)


## 门洞里脚下那层地板：从洞顶往下打，第一个命中就是。
func _door_floor(box: AABB) -> float:
	var ys := _door_floor_points(box)
	if ys.is_empty():
		return INF
	return _median(ys)


## 门洞足迹内每个探点打到的落脚面高度（没打到的点不进数组）
func _door_floor_points(box: AABB) -> Array[float]:
	var ys: Array[float] = []
	for p in _probe_points(box):
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(p.x, box.end.y - 0.1, p.y),
			Vector3(p.x, box.position.y + 0.05, p.y))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit := _st.intersect_ray(q) as Dictionary
		if hit.is_empty():
			continue
		ys.append((hit["position"] as Vector3).y)
	return ys


## 只打盒心那一条（旧口径）：留着统计"多点采样救回来多少门"
func _door_floor_center(box: AABB) -> float:
	var c := box.get_center()
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(c.x, box.end.y - 0.1, c.z), Vector3(c.x, box.position.y + 0.05, c.z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q) as Dictionary
	if hit.is_empty():
		return INF
	return (hit["position"] as Vector3).y


static func _median(ys: Array[float]) -> float:
	var s := ys.duplicate() as Array[float]
	s.sort()
	return s[s.size() / 2] as float


## 穿门方向 = 门洞盒最短的那条水平轴
func _through_axis(box: AABB) -> Vector3:
	return Vector3(1.0, 0.0, 0.0) if box.size.x <= box.size.z else Vector3(0.0, 0.0, 1.0)


## 悬空物（M-05 第二条）：底面正下方 probe 米内探不到任何碰撞 = 底下是空的。
## 屋顶 / 天花 / 地形按名字跳过，超大体量的（整块地面）也跳过。
##
## 底面已经贴着或埋在地形面以下的实例直接算有支撑：射线起点在地形面以下时，
## 往下打永远打不到地形（地形在它头顶上），会集体误报成悬空。楼梯、台阶、
## 半埋的石头、顺坡斜放的板子都属于这一类。真悬空的（底面高于地形）不受影响。
func _check_float() -> Dictionary:
	var spec = _cfg.audit_spec
	var re := RegEx.create_from_string(spec.float_skip_regex as String)
	var probe: float = spec.float_probe as float
	var deep: float = spec.float_deep_probe as float
	var th: Resource = _cfg.terrain_height()
	var toff: Vector2 = _cfg.terrain_offset()
	var n := 0
	var floating := 0
	var out_of_scope := 0
	var on_terrain := 0
	var sample: Array[String] = []
	var far := 0
	var gap_min := INF
	var gap_max := 0.0
	for d in _solid:
		var ab: AABB = d["ab"] as AABB
		if not _in_scope_rect(ab):
			out_of_scope += 1
			continue
		if (d["footprint"] as float) > FLOAT_SKIP_FOOTPRINT:
			continue
		var nm: String = d["name"] as String
		if re.search(nm) != null:
			continue
		n += 1
		if n > FLOAT_LIMIT:
			break
		if th != null and th.has_method("height_at"):
			var cx: float = ab.get_center().x + toff.x
			var cz: float = ab.get_center().z + toff.y
			var ty: float = th.call("height_at", cx, cz) as float
			if ab.position.y <= ty + FLOAT_TERRAIN_EPS:
				on_terrain += 1
				continue
		var from_y: float = ab.position.y - 0.05
		if _supported(ab, from_y, probe):
			continue
		# 贴身 3 m 内没有支撑：再往下探一档，分出"远支撑"和"真悬空"
		var gap: float = _support_depth(ab, from_y, deep)
		if gap < 0.0:
			floating += 1
			if sample.size() < 10:
				sample.append("%s(底 %.2f，向下 %.0f m 空)" % [nm, ab.position.y, deep])
		else:
			far += 1
			gap_min = minf(gap_min, gap)
			gap_max = maxf(gap_max, gap)
	var ok := floating <= (spec.float_max as int)
	return {"name": "float", "pass": ok, "count": floating, "checked": n,
		"limit": spec.float_max, "sample": sample, "out_of_scope": out_of_scope,
		"on_terrain": on_terrain, "far": far,
		"far_gap": [(snappedf(gap_min, 0.01) if far > 0 else 0.0), snappedf(gap_max, 0.01)],
		"detail": "悬空 %d/%d（限 %d，探 %.1f+%.1f m，关外跳过 %d，贴地形 %d，远支撑 %d 间距 %.1f~%.1f m）%s" % [
			floating, n, spec.float_max as int, probe, deep, out_of_scope, on_terrain,
			far, (gap_min if far > 0 else 0.0), gap_max,
			"，例：" + ", ".join(sample) if floating > 0 else ""]}


## 出生点脚下有没有地：出生点探测（AABB 高度场）与真实碰撞对不上的话这里红
func _check_spawn() -> Dictionary:
	if _spawn == Vector3.ZERO:
		return {"name": "spawn_ground", "pass": false, "count": 1,
			"detail": "出生点是 (0,0,0)，没探测到，检查烘焙报告"}
	var from := Vector3(_spawn.x, _spawn.y + 1.5, _spawn.z)
	var to := Vector3(_spawn.x, _spawn.y - 4.0, _spawn.z)
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q)
	if (hit as Dictionary).is_empty():
		return {"name": "spawn_ground", "pass": false, "count": 1,
			"spawn": [_spawn.x, _spawn.y, _spawn.z],
			"detail": "出生点 %s 下方 4 m 内没有地面" % str(_spawn)}
	var y: float = ((hit as Dictionary)["position"] as Vector3).y
	var dy := absf(y - _spawn.y)
	var ok := dy <= 1.5
	return {"name": "spawn_ground", "pass": ok, "count": 0 if ok else 1,
		"spawn": [_spawn.x, _spawn.y, _spawn.z], "ground_y": y,
		"detail": "出生点 %s 脚下地面 y=%.2f（差 %.2f m）" % [str(_spawn), y, dy]}


func _hit(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return not (_st.intersect_ray(q) as Dictionary).is_empty()


## 底面往下打射线找支撑：中心 + 足迹内缩四角，共 5 条，任一命中就算站住了。
## Prfb_SteelFrame_* / Prfb_Stairs / Prfb_WoodBoards / SM_LiftingRod01 这些镂空
## 件的碰撞是几根杆不是一个盒子，只打中心会正好从缝里穿过去，把落地的好件
## 报成悬空（level34 的 306 个悬空里绝大部分是这个）。
func _supported(ab: AABB, from_y: float, probe: float) -> bool:
	for p in _probe_points(ab):
		if _hit(Vector3(p.x, from_y, p.y), Vector3(p.x, from_y - probe, p.y)):
			return true
	return false


## 5 个探点的 XZ：中心 + 四角往里缩。缩多少按足迹比例，小件退化到接近中心，
## 免得探到足迹外面去（那已经不是这个件底下了）。
static func _probe_points(ab: AABB) -> Array[Vector2]:
	var c := ab.get_center()
	var ix := minf(ab.size.x * 0.25, 0.4)
	var iz := minf(ab.size.z * 0.25, 0.4)
	var x0 := ab.position.x + ix
	var x1 := ab.end.x - ix
	var z0 := ab.position.z + iz
	var z1 := ab.end.z - iz
	var out: Array[Vector2] = [Vector2(c.x, c.z)]
	for p in [Vector2(x0, z0), Vector2(x1, z0), Vector2(x0, z1), Vector2(x1, z1)]:
		var q := p as Vector2
		if q.distance_to(Vector2(c.x, c.z)) > 0.05:
			out.append(q)
	return out


## 底面往下 probe 米内最近的一处支撑有多远；一处都没有就返回 -1。
func _support_depth(ab: AABB, from_y: float, probe: float) -> float:
	var best := -1.0
	for p in _probe_points(ab):
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(p.x, from_y, p.y), Vector3(p.x, from_y - probe, p.y))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit: Dictionary = _st.intersect_ray(q) as Dictionary
		if hit.is_empty():
			continue
		var d: float = from_y - ((hit["position"] as Vector3).y as float)
		if best < 0.0 or d < best:
			best = d
	return best


# ---------- 报告 ----------

func _write_audit(dir: String, checks: Array[Dictionary], red: int, name := "audit") -> void:
	var payload := {"id": _cfg.id, "checks": checks, "red": red,
		"spawn": [_spawn.x, _spawn.y, _spawn.z],
		"manifest": _manifest}
	var f := FileAccess.open("%s/%s.json" % [dir, name], FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)
