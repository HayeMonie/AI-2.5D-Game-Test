extends SceneTree
## 关卡可通行性实测工具（headless）。
## 用烘焙后的碰撞场景当真实物理环境，拿玩家自己的碰撞胶囊去穿门 / 扫空气墙。
##
##   godot --headless --path <工程> --script res://games/duckov/tools/door_audit.gd
##   ... --grid              空气墙扫描模式（出生点周围按网格走一遍）
##   ... --limit=400         门模式采样上限
##   ... --radius=300        --grid 扫描半径（米）
##   ... --step=8            --grid 网格步长（米）
##   ... --collision=<path>  指定被测的碰撞场景（默认用当前烘焙产物，
##                           传旧的 .scn.bak 就能做"修复前"对照）
##   ... --level=<id>        换图：碰撞场景取 LevelConfig.collision_out，
##                           门列表的源场景取 source_scene（不给 = level34 旧常量）
##
## 退出码：0 = 通过；1 = 过不去率超过阈值；2 = 场景加载失败。

## 本目录没有 class_name（见 level_config.gd 头部注释），统一 preload 拿类型
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
## M-01：不给 --level 就退回下面两个历史常量（level34 的 legacy 布局）
const FALLBACK_SRC := "res://games/duckov/art/level/unity_level34.tscn"
const FALLBACK_COLLISION := "res://games/duckov/scenes/level34_collision.scn"
var LEVEL_SRC := FALLBACK_SRC
var COLLISION := FALLBACK_COLLISION
const PLAYER := "res://games/duckov/scenes/player.tscn"

## 和 bake_level.gd 保持一致：整词匹配，Indoors / Bedroom 不算门。
const DOOR_RE := "(?i)(^|[^a-z])(door|gate|shutter)"
const DOOR_MIN_W := 0.6
const DOOR_MAX_W := 3.5
const DOOR_MAX_T := 1.2
const DOOR_MIN_H := 1.2
const DOOR_MAX_H := 4.0

## 挡路物叫这些名字 = 隐形代理 / 触发盒又回到了碰撞里，属于必须为零的红线。
const BAD_NAME_RE := "(?i)(col_|trigger|fowblock|navmesh|occluder|invisible|blocker)"

const FAIL_DOOR_LIMIT := 0.15
const FAIL_GRID_LIMIT := 0.12
const MAX_GRID_CELLS := 6000

const SWEEP_STEP := 0.25
const FLOOR_UP := 1.5
const FLOOR_DOWN := 4.0
const MAX_DY := 1.5
const LIFT := 0.02
const STAND_OUTS := [1.2, 0.95, 0.75, 0.6]

var _st: PhysicsDirectSpaceState3D = null
var _cap: CapsuleShape3D = null
var _cap_off := 0.75
var _rid2src: Dictionary = {}
var _id2src: Dictionary = {}
var _doors: Array[Dictionary] = []
var _base := Transform3D()
var _frame := 0
var _phase := 0
var _mode := "door"
var _limit := 100000
var _radius := 300.0
var _step := 8.0
var _collision := COLLISION
var _collision_set := false
var _level_id := ""
var _center := Vector3.ZERO
var _center_set := false
var _verbose := false
var _block_at := Vector3.ZERO
var _spawn := Vector3.ZERO
var _min_y := 0.0
var _max_y := 0.0
var _stat: Dictionary = {}
var _blockers: Dictionary = {}
var _re_bad: RegEx = null
var _re_door: RegEx = null


func _initialize() -> void:
	_stat = {"valid": 0, "pass": 0, "fail": 0, "hole": 0, "reach": 0, "pairs": 0}
	_re_bad = RegEx.create_from_string(BAD_NAME_RE)
	_re_door = RegEx.create_from_string(DOOR_RE)
	_args()
	_resolve_level()
	if not _load_collision():
		quit(2)
		return
	if not _load_capsule():
		quit(2)
		return
	if _mode == "door":
		_load_doors()
	if not _center_set:
		_center = _spawn
	print("[audit] 模式=%s 胶囊 r=%.2f h=%.2f 样本上限=%d" % [
		_mode, _cap.radius, _cap.height, _limit])


func _args() -> void:
	## Godot 4 里 `--` 之后的参数只在 get_cmdline_user_args() 里，只扫
	## get_cmdline_args() 的话上面那些开关全都不生效（以前就是坏的）。两份都扫。
	var sources: Array[PackedStringArray] = [
		OS.get_cmdline_args(), OS.get_cmdline_user_args()]
	for src in sources:
		for a in src:
			_apply_arg(a as String)


func _apply_arg(a: String) -> void:
	if a == "--grid":
		_mode = "grid"
	elif a.begins_with("--limit="):
		_limit = int(a.substr(8))
	elif a.begins_with("--radius="):
		_radius = float(a.substr(9))
	elif a.begins_with("--step="):
		_step = float(a.substr(7))
	elif a == "--detail":
		_verbose = true
	elif a.begins_with("--collision="):
		_collision = a.substr(12)
		_collision_set = true
	elif a.begins_with("--level="):
		_level_id = a.substr(8)


## M-01：换 id 即换图。显式 --collision= 优先，否则碰撞场景取配置的
## collision_out（level34 是 legacy 布局，配置里钉住了旧路径，行为和以前一致）。
func _resolve_level() -> void:
	if _level_id == "":
		return
	var cfg := LevelRegistry.load_config(_level_id)
	if cfg == null:
		push_error("[audit] 配置不存在：%s，用 level34 旧常量继续" % _level_id)
		return
	LEVEL_SRC = cfg.source_scene
	if not _collision_set:
		_collision = cfg.collision_out
	print("[audit] 图=%s 源=%s 碰撞=%s" % [_level_id, LEVEL_SRC, _collision])


func _load_collision() -> bool:
	var ps := load(_collision) as PackedScene
	if ps == null:
		print("[audit] 碰撞场景加载失败: " + _collision)
		return false
	var inst := ps.instantiate()
	root.add_child(inst)
	if "spawn_position" in inst:
		_spawn = inst.get("spawn_position") as Vector3
		_min_y = float(inst.get("level_min_y"))
		_max_y = float(inst.get("level_max_y"))
	_build_name_map(inst)
	print("[audit] 被测=%s" % _collision)
	print("[audit] 碰撞体=%d spawn=%s y=(%.1f, %.1f)" % [
		_rid2src.size(), str(_spawn), _min_y, _max_y])
	return true


func _build_name_map(n: Node) -> void:
	if n is StaticBody3D:
		var nm := n.name
		if n.has_meta("src_mesh"):
			nm = n.get_meta("src_mesh") as String
		_rid2src[n.get_rid()] = nm
		_id2src[n.get_instance_id()] = nm
	for c in n.get_children():
		_build_name_map(c)


func _load_capsule() -> bool:
	var ps := load(PLAYER) as PackedScene
	if ps == null:
		print("[audit] 玩家场景加载失败: " + PLAYER)
		return false
	var p := ps.instantiate()
	root.add_child(p)
	var cs: CollisionShape3D = p.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if cs == null or not (cs.shape is CapsuleShape3D):
		print("[audit] 玩家没有胶囊碰撞体")
		root.remove_child(p)
		return false
	var src: CapsuleShape3D = cs.shape as CapsuleShape3D
	_cap = CapsuleShape3D.new()
	_cap.radius = src.radius
	_cap.height = src.height
	_cap_off = cs.transform.origin.y
	root.remove_child(p)
	return true


func _load_doors() -> void:
	var ps := load(LEVEL_SRC) as PackedScene
	if ps == null:
		print("[audit] 源关卡加载失败: " + LEVEL_SRC)
		return
	var inst := ps.instantiate()
	_base = inst.transform
	var meshes: Array[MeshInstance3D] = []
	for c in inst.get_children():
		if c is MeshInstance3D:
			meshes.append(c as MeshInstance3D)
	for m in meshes:
		if m.mesh == null:
			continue
		if _re_door.search(m.name) == null:
			continue
		var ab: AABB = (_base * m.transform) * m.mesh.get_aabb()
		var axis_x := ab.size.x <= ab.size.z
		var thick := ab.size.z
		var width := ab.size.x
		if axis_x:
			thick = ab.size.x
			width = ab.size.z
		if width < DOOR_MIN_W or width > DOOR_MAX_W or thick > DOOR_MAX_T:
			continue
		if ab.size.y < DOOR_MIN_H or ab.size.y > DOOR_MAX_H:
			continue
		_doors.append({"name": m.name, "aabb": ab, "axis_x": axis_x})
		if _doors.size() >= _limit:
			break
	print("[audit] 门样本=%d" % _doors.size())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 3:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	if _st == null:
		print("[audit] 拿不到物理 direct state")
		quit(2)
		return true
	if _mode == "door":
		_run_doors()
	else:
		_run_grid()
	return true


# ---------- 门模式 ----------

func _run_doors() -> void:
	for d in _doors:
		_test_door(d as Dictionary)
	_report("门", FAIL_DOOR_LIMIT)
	quit(0 if _ok(FAIL_DOOR_LIMIT) else 1)


func _test_door(d: Dictionary) -> void:
	var ab: AABB = d["aabb"] as AABB
	var axis_x: bool = d["axis_x"] as bool
	# 近似方形的门（厚宽差不多）薄轴判不准，两个轴都试，过一个就算过。
	var r := _try_door(d, axis_x)
	if (r["passed"] as bool) or not (r["valid"] as bool):
		_apply(r, d, axis_x)
		return
	var r2 := _try_door(d, not axis_x)
	if r2["passed"] as bool:
		_apply(r2, d, not axis_x)
		return
	_apply(r, d, axis_x)


func _apply(r: Dictionary, d: Dictionary, axis_x: bool) -> void:
	if not (r["valid"] as bool):
		return
	_stat["valid"] = (_stat["valid"] as int) + 1
	if r["passed"] as bool:
		_stat["pass"] = (_stat["pass"] as int) + 1
		return
	_count_fail(r["who"] as String, r["kind"] as String)
	if _verbose:
		var ab: AABB = d["aabb"] as AABB
		print("[door] %s size=%s axis=%s 站得住=%s 挡=%s (%s)" % [
			d["name"] as String, str(ab.size), ("x" if axis_x else "z"),
			("是" if (r["stand"] as bool) else "否"), r["who"] as String, r["kind"] as String])


func _try_door(d: Dictionary, axis_x: bool) -> Dictionary:
	var ab: AABB = d["aabb"] as AABB
	var n := Vector3(0.0, 0.0, 1.0)
	var thick := ab.size.z
	if axis_x:
		n = Vector3(1.0, 0.0, 0.0)
		thick = ab.size.x
	var sill: float = ab.position.y
	var c: Vector3 = ab.get_center()
	# 墙常常比门厚，固定"门前 1.2 m"这个站位本身可能还在墙里，
	# 所以沿法线往外扫，取第一个真正站得住的点当"玩家走到门口"。
	var ra := _approach(c, n, sill)
	var rb := _approach(c, -n, sill)
	var ya: float = ra["y"] as float
	var yb: float = rb["y"] as float
	var ok: bool = (ra["ok"] as bool) and (rb["ok"] as bool)
	var who_s: String = (ra["who"] as String) if not (ra["ok"] as bool) else (rb["who"] as String)
	if is_nan(ya) or is_nan(yb) or absf(ya - yb) > MAX_DY:
		return {"valid": false, "passed": false, "stand": false, "who": "", "kind": "reach"}
	if not ok:
		return {"valid": true, "passed": false, "stand": false,
			"who": "<站不住>" + who_s, "kind": "reach"}
	var from_a: Vector3 = ra["point"] as Vector3
	var from_b: Vector3 = rb["point"] as Vector3
	var w1 := _sweep(from_a, from_b)
	var w2 := _sweep(from_b, from_a)
	if w1 == "" and w2 == "":
		return {"valid": true, "passed": true, "stand": true, "who": "", "kind": ""}
	var who := w1
	if who == "":
		who = w2
	# 挡在门洞自身厚度范围内 = 门没开；挡在更外面 = 门口够不着（另一类问题）
	var hole_zone: float = thick * 0.5 + _cap.radius + 0.15
	var kind := "hole"
	if absf((_block_at - c).dot(n)) > hole_zone:
		kind = "reach"
	if _verbose:
		print("[door]   挡在法线方向 %+.2f m 处（门厚 %.2f，半厚+胶囊=%.2f）" % [
			(_block_at - c).dot(n), thick, thick * 0.5 + _cap.radius])
	return {"valid": true, "passed": false, "stand": true, "who": who, "kind": kind}


## 沿法线从门中心往外找落脚点：先要有地面，再要求胶囊放得下。
func _approach(c: Vector3, n: Vector3, sill: float) -> Dictionary:
	var res := {"ok": false, "point": Vector3.ZERO, "who": "", "y": NAN}
	var i := 0
	while i < 28:
		var d := 0.25 + 0.1 * float(i)
		var p := c + n * d
		var y := _floor_y(p, sill)
		if is_nan(y):
			i += 1
			continue
		if is_nan(res["y"] as float):
			res["y"] = y
		if absf(y - sill) <= MAX_DY:
			var center := Vector3(p.x, y + _cap_off + LIFT, p.z)
			var who := _hits_at(center)
			if who == "":
				res["ok"] = true
				res["point"] = center
				return res
			if (res["who"] as String) == "":
				res["who"] = who
		i += 1
	return res


# ---------- 空气墙扫描 ----------

func _run_grid() -> void:
	var n := int(floor(_radius * 2.0 / _step))
	while (n + 1) * (n + 1) > MAX_GRID_CELLS:
		_step *= 1.25
		n = int(floor(_radius * 2.0 / _step))
	var cells: Dictionary = {}
	var half := n / 2
	var scanned := 0
	for iz in range(-half, half + 1):
		for ix in range(-half, half + 1):
			var p := Vector3(_center.x + float(ix) * _step, 0.0, _center.z + float(iz) * _step)
			var y := _floor_y2(p)
			if is_nan(y):
				scanned += 1
				if scanned % 1000 == 0:
					print("[audit]   扫描中 %d 格，可站立 %d" % [scanned, cells.size()])
				continue
			if _hits_at(Vector3(p.x, y + _cap_off + LIFT, p.z)) != "":
				scanned += 1
				if scanned % 1000 == 0:
					print("[audit]   扫描中 %d 格，可站立 %d" % [scanned, cells.size()])
				continue
			cells["%d,%d" % [ix, iz]] = y
			scanned += 1
			if scanned % 1000 == 0:
				print("[audit]   扫描中 %d 格，可站立 %d" % [scanned, cells.size()])
	print("[audit] 可站立网格=%d 步长=%.1f m" % [cells.size(), _step])
	var tested := 0
	for k in cells.keys():
		var parts := (k as String).split(",")
		var ix := int(parts[0])
		var iz := int(parts[1])
		var y: float = cells[k] as float
		for dir in [[1, 0], [0, 1]]:
			var nk := "%d,%d" % [ix + (dir[0] as int), iz + (dir[1] as int)]
			if not cells.has(nk):
				continue
			var ny: float = cells[nk] as float
			if absf(ny - y) > MAX_DY:
				continue
			var a := Vector3(_center.x + float(ix) * _step, y + _cap_off + LIFT, _center.z + float(iz) * _step)
			var b := Vector3(_center.x + float(ix + (dir[0] as int)) * _step, ny + _cap_off + LIFT, _center.z + float(iz + (dir[1] as int)) * _step)
			_stat["pairs"] = (_stat["pairs"] as int) + 1
			var w := _sweep(a, b)
			tested += 1
			if tested % 1000 == 0:
				print("[audit]   通行测试中 %d 段" % tested)
			if w == "":
				_stat["pass"] = (_stat["pass"] as int) + 1
			else:
				_count_fail(w, "hole")
	_report("空气墙", FAIL_GRID_LIMIT)
	quit(0 if _ok(FAIL_GRID_LIMIT) else 1)


# ---------- 物理查询 ----------

func _floor_y(at: Vector3, sill: float) -> float:
	# 以门坎为基准上下探，避免一枪打到屋顶把胶囊放到房顶上
	return _ray_down(Vector3(at.x, sill + FLOOR_UP, at.z), sill - FLOOR_DOWN)


func _floor_y2(at: Vector3) -> float:
	return _ray_down(Vector3(at.x, _max_y + 10.0, at.z), _min_y - 10.0)


func _ray_down(from: Vector3, to_y: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, to_y, from.z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


## 沿直线分段推进胶囊，返回第一个挡路的来源网格名；"" = 通得过。
func _sweep(a: Vector3, b: Vector3) -> String:
	var d := b - a
	var dist := d.length()
	var steps := maxi(2, int(ceil(dist / SWEEP_STEP)))
	for i in range(steps + 1):
		var p: Vector3 = a + d * (float(i) / float(steps))
		var who := _hits_at(p)
		if who != "":
			_block_at = p
			return who
	return ""


func _hits_at(p: Vector3) -> String:
	if _cap == null or _st == null:
		return ""
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _cap
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.004
	var hits: Array = _st.intersect_shape(q, 4)
	if hits.is_empty():
		return ""
	for h in hits:
		var nm := _name_of(h as Dictionary)
		if nm != "":
			return nm
	return "<unknown>"


## 不同构建里 intersect_* 返回的 collider 可能是 RID / ObjectID / Node，全接住。
func _name_of(h: Dictionary) -> String:
	var c: Variant = h.get("collider", null)
	if c == null:
		c = h.get("rid", null)
	if c is Node:
		return _src_of(c as Node)
	if c is RID:
		if _rid2src.has(c):
			return _rid2src[c] as String
	elif typeof(c) == TYPE_INT:
		if _id2src.has(c):
			return _id2src[c] as String
	return ""


func _src_of(n: Node) -> String:
	if n.has_meta("src_mesh"):
		return n.get_meta("src_mesh") as String
	return n.name


# ---------- 汇总 ----------

func _count_fail(who: String, kind: String) -> void:
	_stat["fail"] = (_stat["fail"] as int) + 1
	_stat[kind] = (_stat[kind] as int) + 1
	_blockers[who] = (_blockers.get(who, 0) as int) + 1
	if _re_bad.search(who) != null:
		_stat["bad"] = (_stat.get("bad", 0) as int) + 1


func _total() -> int:
	if _mode == "door":
		return _stat["valid"] as int
	return _stat["pairs"] as int


func _rate() -> float:
	var t := _total()
	if t <= 0:
		return 0.0
	return float(_stat["hole"] as int) / float(t)


func _ok(limit: float) -> bool:
	var bad := _stat.get("bad", 0) as int
	if bad > 0:
		return false
	return _rate() <= limit


func _report(label: String, limit: float) -> void:
	var t := _total()
	print("==================== %s 实测 ====================" % label)
	print("[audit] 有效样本=%d 过得去=%d 门洞没开=%d (%.1f%%) 门口够不着=%d 阈值=%.0f%%" % [
		t, _stat["pass"] as int, _stat["hole"] as int, _rate() * 100.0,
		_stat["reach"] as int, limit * 100.0])
	print("[audit] 隐形代理类挡路=%d（必须为 0）" % (_stat.get("bad", 0) as int))
	var keys := _blockers.keys()
	keys.sort_custom(func(a: String, b: String) -> bool:
		return (_blockers[a] as int) > (_blockers[b] as int))
	print("[audit] 挡路 top 15:")
	for i in range(mini(15, keys.size())):
		var k: String = keys[i] as String
		print("   %-46s x%d" % [k, _blockers[k] as int])
	print("[audit] 结论=%s" % ("PASS" if _ok(limit) else "FAIL"))
