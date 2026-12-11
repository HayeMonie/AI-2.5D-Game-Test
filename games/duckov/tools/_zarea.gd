extends SceneTree
## 立面矩形里到底还画着多少墙面。
##
## 拿"三角个数"判不准：一整片墙常常就几个大三角，重心在门洞外、身体却压在
## 门洞上。这里把每个 z 向墙面三角（法线朝 ±Z，投影到 XY 是等面积的）用矩形
## 裁一刀，剩下的面积就是画面上还挡着多少。
##
## 既能量烘焙产物（MultiMesh），也能量原始美术场景（普通 MeshInstance3D 树），
## 这样"改之前 / 改之后"可以直接比。
##
##   ZA_RENDER  场景路径（默认 level34_render.scn）
##   ZA_X0/X1/Y0/Y1  立面矩形（默认门洞 261.6..263.7 × 0..2.2）
##
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_zarea.gd

const RENDER := "res://games/duckov/scenes/level34_render.scn"

var _r := Rect2()
var _by_z: Dictionary = {}
var _by_name: Dictionary = {}
var _list: Array = []
## 只统计这个 z 附近的墙面（默认商店北立面）的"按高度分段"面积
var _zf := -10000.0
var _by_band: Dictionary = {}


func _initialize() -> void:
	var x0 := _fenv("ZA_X0", 261.6)
	var x1 := _fenv("ZA_X1", 263.7)
	var y0 := _fenv("ZA_Y0", 0.0)
	var y1 := _fenv("ZA_Y1", 2.2)
	_r = Rect2(x0, y0, x1 - x0, y1 - y0)
	_zf = _fenv("ZA_ZFOCUS", -10000.0)
	var path := OS.get_environment("ZA_RENDER")
	if path == "":
		path = RENDER
	var ps := load(path) as PackedScene
	if ps == null:
		print("[za] read fail " + path)
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	if OS.get_environment("ZA_COLL") == "1":
		_scan_bodies(inst)
		_report(x0, x1, y0, y1)
		quit(0)
		return
	if inst is LevelRender:
		(inst as LevelRender).apply_instance_data()
		for ch in inst.get_children():
			var mmi := ch as MultiMeshInstance3D
			if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
				continue
			var mesh: Mesh = mmi.multimesh.mesh
			var carved := mesh.has_meta("mat_key")
			var nm := mesh.resource_path
			if carved:
				nm = mesh.get_meta("mat_key") as String
			var mm := mmi.multimesh
			var n_inst := 1 if carved else mm.instance_count
			for ii in range(n_inst):
				var xf := Transform3D.IDENTITY
				if not carved:
					xf = mmi.global_transform * mm.get_instance_transform(ii)
				_measure(mesh, xf, nm, carved)
	else:
		_scan_tree(inst)
	_report(x0, x1, y0, y1)
	quit(0)


func _scan_tree(n: Node) -> void:
	var mi := n as MeshInstance3D
	if mi != null and mi.mesh != null:
		var want := OS.get_environment("ZA_DBG")
		if want != "" and mi.name.contains(want) and _dbg < 6:
			_dbg += 1
			print("[za] dbg %s path=%s local=%s global=%s aabb=%s" % [
				mi.name, mi.get_path(), str(mi.transform.origin),
				str(mi.global_transform.origin), str(mi.mesh.get_aabb())])
		_measure(mi.mesh, mi.global_transform, mi.name, false)
	for c in n.get_children():
		_scan_tree(c)


## 碰撞场景：把 trimesh 静态体的面也按同一把尺子量一遍
func _scan_bodies(n: Node) -> void:
	var sb := n as StaticBody3D
	if sb != null:
		for cs in sb.get_children():
			var cs3 := cs as CollisionShape3D
			if cs3 == null or cs3.shape == null:
				continue
			var cp := cs3.shape as ConcavePolygonShape3D
			if cp == null:
				continue
			var faces := cp.get_faces()
			var xf := cs3.global_transform
			var i := 0
			while i + 2 < faces.size():
				var a := xf * faces[i]
				var b := xf * faces[i + 1]
				var c := xf * faces[i + 2]
				i += 3
				var nrm := (b - a).cross(c - a)
				if absf(nrm.z) < 0.7 * nrm.length():
					continue
				var area := _clip_area(Vector2(a.x, a.y), Vector2(b.x, b.y),
					Vector2(c.x, c.y), _r)
				if area <= 1e-6:
					continue
				var zk := int(round((a.z + b.z + c.z) / 3.0 * 4.0))
				if _by_z.has(zk):
					_by_z[zk] = (_by_z[zk] as float) + area
				else:
					_by_z[zk] = area
					_by_name[zk] = sb.name
	for ch in n.get_children():
		_scan_bodies(ch)


var _dbg := 0


func mesh_surfaces(m: Mesh) -> int:
	return m.get_surface_count()


func _measure(mesh: Mesh, xf: Transform3D, nm: String, _carved: bool) -> void:
	for s in range(mesh.get_surface_count()):
		var arr: Array = mesh.surface_get_arrays(s)
		var v := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if v == null:
			continue
		var idx := arr[Mesh.ARRAY_INDEX] as PackedInt32Array
		var n := idx.size() if (idx != null and idx.size() >= 3) else v.size()
		var i := 0
		while i + 2 < n:
			var ia := idx[i] if idx != null else i
			var ib := idx[i + 1] if idx != null else i + 1
			var ic := idx[i + 2] if idx != null else i + 2
			i += 3
			var a := xf * v[ia]
			var b := xf * v[ib]
			var c := xf * v[ic]
			var nrm := (b - a).cross(c - a)
			if absf(nrm.z) < 0.7 * nrm.length():
				continue
			var area := _clip_area(Vector2(a.x, a.y), Vector2(b.x, b.y),
				Vector2(c.x, c.y), _r)
			if area <= 1e-6:
				continue
			var zk := int(round((a.z + b.z + c.z) / 3.0 * 4.0))
			if _by_z.has(zk):
				_by_z[zk] = (_by_z[zk] as float) + area
			else:
				_by_z[zk] = area
				_by_name[zk] = nm.get_file()
			if OS.get_environment("ZA_LIST") != "":
				_list.append([area, a, b, c, nm.get_file()])
			if _zf > -9000.0 and absf((a.z + b.z + c.z) / 3.0 - _zf) < 0.35:
				var band := int(floor((a.y + b.y + c.y) / 3.0 / 0.2))
				if _by_band.has(band):
					_by_band[band] = (_by_band[band] as float) + area
				else:
					_by_band[band] = area


func _report(x0: float, x1: float, y0: float, y1: float) -> void:
	var keys: Array = _by_z.keys()
	keys.sort()
	var total := 0.0
	for k in keys:
		var av := _by_z[k] as float
		total += av
		print("[za]   z=%7.2f  面积 %7.3f m2   %s" % [
			(k as int) / 4.0, av, _by_name[k] as String])
	print("[za] 矩形 x[%.2f..%.2f] y[%.1f..%.1f]（%.2f m2）内墙面共 %.3f m2" % [
		x0, x1, y0, y1, (x1 - x0) * (y1 - y0), total])
	if _zf > -9000.0:
		var bk: Array = _by_band.keys()
		bk.sort()
		var line := ""
		for k in bk:
			line += "  y%.1f-%.1f:%.2f" % [
				(k as int) * 0.2, (k as int) * 0.2 + 0.2, _by_band[k] as float]
		print("[za] z≈%.2f 的墙面按高度分段（m2）：%s" % [_zf, line])
	if OS.get_environment("ZA_LIST") != "":
		_list.sort_custom(_cmp_area)
		var i := 0
		while i < _list.size() and i < 12:
			var e := _list[i] as Array
			print("[za]   #%d 面积 %.3f  z=(%.2f,%.2f,%.2f) x=(%.2f,%.2f,%.2f) y=(%.2f,%.2f,%.2f) %s" % [
				i, e[0] as float,
				(e[1] as Vector3).z, (e[2] as Vector3).z, (e[3] as Vector3).z,
				(e[1] as Vector3).x, (e[2] as Vector3).x, (e[3] as Vector3).x,
				(e[1] as Vector3).y, (e[2] as Vector3).y, (e[3] as Vector3).y,
				e[4] as String])
			i += 1


func _cmp_area(a, b) -> bool:
	return (a as Array)[0] as float > (b as Array)[0] as float


## 三角被矩形裁掉后剩下的面积（Sutherland-Hodgman + 鞋带公式）
func _clip_area(a: Vector2, b: Vector2, c: Vector2, r: Rect2) -> float:
	var poly := [a, b, c]
	var edges := [
		[Vector2(1.0, 0.0), r.position.x],
		[Vector2(-1.0, 0.0), -r.end.x],
		[Vector2(0.0, 1.0), r.position.y],
		[Vector2(0.0, -1.0), -r.end.y],
	]
	for e in edges:
		var nrm := (e as Array)[0] as Vector2
		var d := (e as Array)[1] as float
		var out: Array = []
		for i in range(poly.size()):
			var p := poly[i] as Vector2
			var q := poly[(i + 1) % poly.size()] as Vector2
			var dp := p.dot(nrm) - d
			var dq := q.dot(nrm) - d
			if dp >= 0.0:
				out.append(p)
			if (dp >= 0.0) != (dq >= 0.0):
				var t := dp / (dp - dq)
				out.append(p + (q - p) * t)
		poly = out
		if poly.size() < 3:
			return 0.0
	var s := 0.0
	for i in range(poly.size()):
		var p := poly[i] as Vector2
		var q := poly[(i + 1) % poly.size()] as Vector2
		s += p.x * q.y - q.x * p.y
	return absf(s) * 0.5


func _fenv(k: String, d: float) -> float:
	var raw := OS.get_environment(k)
	return float(raw) if raw != "" else d
