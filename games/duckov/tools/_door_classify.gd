extends SceneTree
## 门洞堵因分类：对每扇"过不去"的门洞打印是被什么挡的、挡在多高、
## 挡在洞口内还是洞口外、挡面法线是不是接近水平（地板 / 雨棚 / 台阶）。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_door_classify.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const DOOR_REPORT := "res://_bake_doors.txt"
const STEP_OUT := 0.6
const HEIGHTS := [0.3, 0.9, 1.5]
const LATERAL := 0.28
const OVERHANG := 0.8

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _doors: Array = []
var _step_out := STEP_OUT


func _step() -> float:
	var e := OS.get_environment("DOOR_STEP_OUT")
	if e.is_empty():
		return STEP_OUT
	return float(e)


func _initialize() -> void:
	_step_out = _step()
	_read_report()
	var ps := load(COLLISION) as PackedScene
	if ps == null:
		push_error("[classify] 加载失败 " + COLLISION)
		quit(1)
		return
	root.add_child(ps.instantiate())
	print("[classify] 报告里的门洞 %d 个" % _doors.size())


func _read_report() -> void:
	var f := FileAccess.open(DOOR_REPORT, FileAccess.READ)
	if f == null:
		return
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var parts := line.split("|")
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
	_st = PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	if _st == null:
		quit(1)
		return true
	_classify()
	quit(0)
	return true


func _classify() -> void:
	for d in _doors:
		var box: AABB = d["box"] as AABB
		var base := _base_of(d)
		var axis_x: bool = d["axis_x"] as bool
		var axis := Vector3(1.0, 0.0, 0.0) if axis_x else Vector3(0.0, 0.0, 1.0)
		var thick: float = box.size.x if axis_x else box.size.z
		var half := thick * 0.5
		var dthick := float(d.get("dthick", 0.2))
		var reach := dthick * 0.5 + _step_out
		var perp := Vector3(-axis.z, 0.0, axis.x)
		var hits: Array = []
		for h in HEIGHTS:
			for o in [-LATERAL, 0.0, LATERAL]:
				var mid: Vector3 = base + Vector3(0.0, h as float, 0.0) + perp * (o as float)
				var hit := _ray(mid - axis * reach, mid + axis * reach)
				if hit.is_empty():
					continue
				var p: Vector3 = hit["position"] as Vector3
				var n: Vector3 = hit["normal"] as Vector3
				var along: float = (p - base).dot(axis)
				hits.append({
					"src": str((hit["collider"] as Node).get_meta("src_mesh", "?")),
					"h": (p.y - base.y),
					"ny": absf(n.y),
					"along": along,
					"inner": absf(along) <= half + 0.02,
				})
		if hits.is_empty():
			continue
		# 只报最有代表性的那一击：优先洞口内的，其次最低的
		hits.sort_custom(func(a, b): return (a["inner"] and not b["inner"]) or (a["inner"] == b["inner"] and a["h"] < b["h"]))
		var t: Dictionary = hits[0] as Dictionary
		print("[堵] %-34s 挡=%-28s 高=%.2f 法线|y|=%.2f 沿轴=%+.2f %s" % [
			d["name"] as String, t["src"] as String, t["h"] as float,
			t["ny"] as float, t["along"] as float,
			"洞口内" if t["inner"] else "洞口外"])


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


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	return _st.intersect_ray(q)


## 报告里的落脚面可能是 "nan"：GDScript 的 float("nan") 会静默得到 0.0，
## 基准一下掉到世界 0 高度，射线打到门洞下方的地板 / 车体上，全是假阳性。
func _f(s: String) -> float:
	if s.is_empty() or s == "nan" or s == "NaN":
		return NAN
	return float(s)
