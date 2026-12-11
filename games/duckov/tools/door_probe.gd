extends SceneTree
## 门洞体检：把烘焙好的碰撞场景加载起来，逐个门洞用射线做通过性检查，
## 看门洞到底有没有被实体墙堵住（视觉上门开着、人却过不去就是它）。
## 门洞的盒子 / 落脚面直接读烘焙报告 _bake_doors.txt，和 bake_level.gd 用同一套数据。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/door_probe.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
## bake_level.gd 写出来的门洞报告
const DOOR_REPORT := "res://_bake_doors.txt"
## 从门扇表面往外再多探这么远（米），确认不是"洞开了但外面还堵着"。
## 注意它加在【门扇】厚度上，不是加在开凿盒上：开凿盒沿门法线外扩了
## CARVE_PAD（2 m 以上），拿开凿盒算探测距离会越探越远，永远在追自己尾巴。
## 可以用 DOOR_STEP_OUT 环境变量临时改，避免来回改代码
const STEP_OUT := 0.6


func _step_out() -> float:
	var e := OS.get_environment("DOOR_STEP_OUT")
	if e.is_empty():
		return STEP_OUT
	return float(e)


func _path(env: String, dft: String) -> String:
	var e := OS.get_environment(env)
	if e.is_empty():
		return dft
	return e
## 射线高度：脚踝 / 腰 / 头，三条都通才算人过得去
const HEIGHTS := [0.3, 0.9, 1.5]
## 左右各偏一点，模拟胶囊的直径
const LATERAL := 0.28
## 落脚面比洞底高出这么多以上，就当它是雨棚 / 上层楼板，别拿它当地面
const OVERHANG := 0.8

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _doors: Array = []
var _no_prism := 0
## 当前门洞是被哪些网格挡住的（烘焙时把来源网格名写进了 meta）
var _blockers: Dictionary = {}


func _initialize() -> void:
	_read_report()
	var ps := load(_path("DOOR_COLLISION", COLLISION)) as PackedScene
	if ps == null:
		push_error("[probe] 加载失败 " + COLLISION)
		quit(1)
		return
	root.add_child(ps.instantiate())
	print("[probe] 报告里的门洞 %d 个" % _doors.size())


## 报告格式：KEEP|名字|px,py,pz|sx,sy,sz|ya|yb[|法线轴]
## 最后一列是 bake_level.gd 后来才加的，旧报告没有；缺了就按 prism 盒子反推。
## 注意别搞反：prism 的厚 = 门厚 + CARVE_PAD*2，一定比宽（下限 1.2）长，
## 所以"长的那条水平轴"才是法线轴 —— axis_x 时 size.x > size.z。
func _read_report() -> void:
	var f := FileAccess.open(_path("DOOR_REPORT", DOOR_REPORT), FileAccess.READ)
	if f == null:
		push_error("[probe] 读不到 " + DOOR_REPORT)
		return
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var parts := line.split("|")
		if parts[0] == "NOSIZE":
			_no_prism += 1
			continue
		if parts[0] != "KEEP":
			continue
		var pp := (parts[2] as String).split(",")
		var ss := (parts[3] as String).split(",")
		var box := AABB(
			Vector3(float(pp[0]), float(pp[1]), float(pp[2])),
			Vector3(float(ss[0]), float(ss[1]), float(ss[2])))
		var axis_x := box.size.x > box.size.z
		if parts.size() > 6:
			axis_x = parts[6] == "X"
		# 门扇真实厚度（烘焙写进报告最后一列）。缺了就从盒子反推：
		# 盒子的厚 = 门厚 + CARVE_PAD*2，扣掉一个保守外扩量估个门厚。
		var dthick := 0.2
		if parts.size() > 7:
			dthick = _f(parts[7])
		else:
			dthick = maxf(0.2, (box.size.x if axis_x else box.size.z) - 3.2)
		_doors.append({
			"name": parts[1], "box": box,
			"ya": _f(parts[4]), "yb": _f(parts[5]),
			"axis_x": axis_x, "dthick": dthick,
		})
	f.close()


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	if _st == null:
		_st = PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	if _st == null:
		push_error("[probe] 拿不到物理 direct state")
		quit(1)
		return true
	_probe_all()
	quit(0)
	return true


func _probe_all() -> void:
	var blocked := 0
	var ok := 0
	for d in _doors:
		if _door_passable(d):
			ok += 1
			continue
		blocked += 1
		var box: AABB = d["box"] as AABB
		print("[堵] %s @ (%.1f, %.1f, %.1f) 挡路的=%s" % [
			d["name"] as String, box.get_center().x, box.position.y,
			box.get_center().z, str(_blockers.keys())])
	print("[probe] 结果：通行 %d / 堵死 %d / 连 prism 都没生成 %d" % [
		ok, blocked, _no_prism])


## 单个门洞：按报告里的盒子取中心，沿法线方向打一束射线
func _door_passable(d: Dictionary) -> bool:
	var box: AABB = d["box"] as AABB
	var base := _base_of(d)
	# 法线轴必须跟烘焙时保持一致：prism 是"厚 + 两侧余量"×"宽"，
	# 只看盒子长短会猜反（宽 4.5 m 的双开门比 2.1 m 的厚还长）。
	var axis_x: bool = d["axis_x"] as bool
	var axis := Vector3(1.0, 0.0, 0.0)
	if not axis_x:
		axis = Vector3(0.0, 0.0, 1.0)
	# 探到门扇外 STEP_OUT 为止：够确认"出了门站不站得住"，
	# 又不会把 2 m 外另一栋楼的墙算到这扇门头上。
	var reach: float = (d["dthick"] as float) * 0.5 + _step_out()
	return _axis_clear(base, axis, reach)


## 人站着的高度基准：洞底和两侧落脚面取最低者；落脚面要是比洞底高一大截
## （雨棚 / 上层楼板被当成地面）就只信洞底。
func _base_of(d: Dictionary) -> Vector3:
	var box: AABB = d["box"] as AABB
	var c: Vector3 = box.get_center()
	var y := box.position.y
	var ya: float = d["ya"]
	var yb: float = d["yb"]
	var low := NAN
	if not is_nan(ya):
		low = ya
	if not is_nan(yb) and (is_nan(low) or yb < low):
		low = yb
	if not is_nan(low) and low < y + OVERHANG:
		y = minf(y, low)
	return Vector3(c.x, y, c.z)


## 沿门洞法线打一束射线（三个高度 × 三个横向偏移），全通才算通。
## 只用射线不用 intersect_shape —— trimesh 是空壳，形状查询打不中它。
func _axis_clear(base: Vector3, axis: Vector3, reach: float) -> bool:
	_blockers.clear()
	var perp := Vector3(-axis.z, 0.0, axis.x)
	for h in HEIGHTS:
		for o in [-LATERAL, 0.0, LATERAL]:
			var mid: Vector3 = base + Vector3(0.0, h as float, 0.0) + perp * (o as float)
			if _ray_hit(mid - axis * reach, mid + axis * reach):
				return false
	return true


## 单独一条射线有没有撞到东西；撞到就把来源网格名记下来
func _ray_hit(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q)
	if hit.is_empty():
		return false
	var body := hit["collider"] as Node
	if body != null and body.has_meta("src_mesh"):
		var src: String = body.get_meta("src_mesh")
		_blockers[src] = (_blockers.get(src, 0) as int) + 1
	return true


## 报告里的落脚面可能是 "nan"：GDScript 的 float("nan") 会静默得到 0.0，
## 基准一下掉到世界 0 高度，射线打到门洞下方的地板 / 车体上，全是假阳性。
func _f(s: String) -> float:
	if s.is_empty() or s == "nan" or s == "NaN":
		return NAN
	return float(s)
