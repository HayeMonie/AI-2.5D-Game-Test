extends SceneTree
## 单扇门的逐条射线复现：把体检用的 9 条射线打一遍，打印每条命中了哪个体、
## 撞在多高、法线朝哪。用来核对"到底是谁挡的"。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_door_rays.gd -- Door01

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const DOOR_REPORT := "res://_bake_doors.txt"
const HEIGHTS := [0.3, 0.9, 1.5]
const LATERAL := 0.28
const OVERHANG := 0.8
const STEP_OUT := 0.6

var _frame := 0
var _want := ""
var _box := AABB()
var _axis_x := false
var _dthick := 0.2
var _base := Vector3.ZERO


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if not a.begins_with("-") and _want.is_empty():
			_want = a
	_read()
	var ps := load(COLLISION) as PackedScene
	root.add_child(ps.instantiate())
	print("[rays] 门洞 %s 盒子=%s dthick=%.2f" % [_want, str(_box), _dthick])


func _read() -> void:
	var f := FileAccess.open(DOOR_REPORT, FileAccess.READ)
	if f == null:
		return
	while not f.eof_reached():
		var line := f.get_line()
		var parts := line.split("|")
		if parts.size() < 7 or parts[0] != "KEEP" or parts[1] != _want:
			continue
		var pp := (parts[2] as String).split(",")
		var ss := (parts[3] as String).split(",")
		_box = AABB(Vector3(float(pp[0]), float(pp[1]), float(pp[2])),
			Vector3(float(ss[0]), float(ss[1]), float(ss[2])))
		_axis_x = parts[6] == "X"
		_dthick = _f(parts[7]) if parts.size() > 7 else 0.2
		var ya := _f(parts[4])
		var yb := _f(parts[5])
		var c := _box.get_center()
		var y := _box.position.y
		var low := NAN
		if not is_nan(ya):
			low = ya
		if not is_nan(yb) and (is_nan(low) or yb < low):
			low = yb
		if not is_nan(low) and low < y + OVERHANG:
			y = minf(y, low)
		_base = Vector3(c.x, y, c.z)
	f.close()


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	var st := PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	var axis := Vector3(1.0, 0.0, 0.0) if _axis_x else Vector3(0.0, 0.0, 1.0)
	var perp := Vector3(-axis.z, 0.0, axis.x)
	var reach := _dthick * 0.5 + STEP_OUT
	for h in HEIGHTS:
		for o in [-LATERAL, 0.0, LATERAL]:
			var mid := _base + Vector3(0.0, h as float, 0.0) + perp * (o as float)
			var q := PhysicsRayQueryParameters3D.create(mid - axis * reach, mid + axis * reach)
			q.collide_with_areas = false
			var hit := st.intersect_ray(q)
			if hit.is_empty():
				continue
			var p: Vector3 = hit["position"] as Vector3
			var n: Vector3 = hit["normal"] as Vector3
			print("[rays] h=%.1f 偏=%+.2f 撞到 %s @ (%.2f, %.2f, %.2f) 法线|y|=%.2f 沿轴=%+.2f" % [
				h as float, o as float, (hit["collider"] as Node).name,
				p.x, p.y, p.z, absf(n.y), (p - _base).dot(axis)])
	quit(0)
	return true


## 报告里的落脚面可能是 "nan"：GDScript 的 float("nan") 会静默得到 0.0，
## 基准一下掉到世界 0 高度，射线打到门洞下方的地板 / 车体上，全是假阳性。
func _f(s: String) -> float:
	if s.is_empty() or s == "nan" or s == "NaN":
		return NAN
	return float(s)
