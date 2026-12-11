extends SceneTree
## 单个门洞的挡路三角体检：把挡住射线那一撞附近的三角全打印出来，
## 看门洞到底开没开、留下来的三角法线朝哪（水平=墙，垂直=地板/顶）。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_door_diag.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const DOOR_REPORT := "res://_bake_doors.txt"
## 要体检的门名（留空就查前 6 个堵死的）
const WANT := "SM_TrailerHouse3_Door_6"
const STEP_OUT := 0.6
const HEIGHTS := [0.3, 0.9, 1.5]
const LATERAL := 0.28
const DUMP_R := 2.0

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _doors: Array = []


func _initialize() -> void:
	_read_report()
	root.add_child((load(COLLISION) as PackedScene).instantiate())
	print("[diag] 门洞 %d 个" % _doors.size())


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
		_doors.append({"name": parts[1], "box": box,
			"ya": float(parts[4]), "yb": float(parts[5]), "axis_x": axis_x})
	f.close()


func _physics_process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_st = PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	var n := 0
	for d in _doors:
		if WANT != "" and (d["name"] as String) != WANT:
			continue
		var hit := _first_hit(d)
		if hit == null:
			print("[通] %s" % d["name"])
			continue
		n += 1
		_dump(d, hit)
		if WANT == "" and n >= 6:
			break
	quit(0)
	return true


func _first_hit(d: Dictionary) -> Dictionary:
	var box: AABB = d["box"] as AABB
	var c: Vector3 = box.get_center()
	var y: float = box.position.y
	var ya: float = d["ya"]
	var yb: float = d["yb"]
	var low := NAN
	if not is_nan(ya):
		low = ya
	if not is_nan(yb) and (is_nan(low) or yb < low):
		low = yb
	if not is_nan(low) and low < y + 0.8:
		y = minf(y, low)
	var base := Vector3(c.x, y, c.z)
	var axis := Vector3(1.0, 0.0, 0.0) if (d["axis_x"] as bool) else Vector3(0.0, 0.0, 1.0)
	var thick: float = box.size.x if (d["axis_x"] as bool) else box.size.z
	var reach: float = thick * 0.5 + STEP_OUT
	var perp := Vector3(-axis.z, 0.0, axis.x)
	for h in HEIGHTS:
		for o in [-LATERAL, 0.0, LATERAL]:
			var mid: Vector3 = base + Vector3(0.0, h as float, 0.0) + perp * (o as float)
			var q := PhysicsRayQueryParameters3D.create(mid - axis * reach, mid + axis * reach)
			q.collide_with_areas = false
			var r := _st.intersect_ray(q)
			if not r.is_empty():
				r["_h"] = h
				r["_o"] = o
				return r
	return {}


func _dump(d: Dictionary, hit: Dictionary) -> void:
	var box: AABB = d["box"] as AABB
	print("[堵] %s 盒子 pos=%s size=%s axis_x=%s" % [
		d["name"] as String, _v(box.position), _v(box.size), str(d["axis_x"])])
	print("     落脚面 ya=%.2f yb=%.2f 撞点=%s 高度=%.1f 横偏=%.2f 来源=%s" % [
		d["ya"] as float, d["yb"] as float, _v(hit["position"] as Vector3),
		hit["_h"] as float, hit["_o"] as float,
		str((hit["collider"] as Node).get_meta("src_mesh", "?"))])
	var src := ((hit["collider"] as Node).get_meta("src_mesh", "")) as String
	var nb := 0
	for b in root.find_children("*", "StaticBody3D", true, false):
		if ((b as Node).get_meta("src_mesh", "") as String) != src:
			continue
		var cs := (b as Node).get_node_or_null("S") as CollisionShape3D
		if cs == null or cs.shape == null:
			continue
		var faces: PackedVector3Array = (cs.shape as ConcavePolygonShape3D).get_faces()
		var xf: Transform3D = (b as Node3D).transform
		var p: Vector3 = hit["position"] as Vector3
		var shown := 0
		var i := 0
		while i + 2 < faces.size():
			var a := xf * faces[i]
			var bb := xf * faces[i + 1]
			var cc := xf * faces[i + 2]
			var mid := (a + bb + cc) / 3.0
			if mid.distance_to(p) < DUMP_R:
				var nrm := (bb - a).cross(cc - a).normalized()
				print("     三角 mid=%s 法线y=%+.2f 边长=%.2f/%.2f/%.2f" % [
					_v(mid), nrm.y, a.distance_to(bb), bb.distance_to(cc), cc.distance_to(a)])
				shown += 1
				if shown >= 8:
					break
			i += 3
		print("     附近 %d m 内三角 %d 面（该体共 %d 面）" % [DUMP_R, shown, faces.size() / 3])
		nb += 1
		if nb >= 2:
			break


func _v(v: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [v.x, v.y, v.z]
