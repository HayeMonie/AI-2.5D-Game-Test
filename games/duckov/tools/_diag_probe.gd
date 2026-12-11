extends SceneTree
## 一次性诊断：问物理世界「门洞盒附近 / 悬空物底下到底有什么」。
## 用法: godot --headless --path . --script res://games/duckov/tools/_diag_probe.gd -- --level level34
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

var _cfg = null
var _node: Node = null
var _terrain: Node = null
var _frame := 0
var _st: PhysicsDirectSpaceState3D = null


func _initialize() -> void:
	var id := "level34"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			id = a.substr(8)
	_cfg = LevelRegistry.load_config(id)
	var ps: PackedScene = load(_cfg.collision_out)
	_node = ps.instantiate()
	root.add_child(_node)
	print("[diag] 挂上 %s" % _cfg.collision_out)
	_terrain = _mount_terrain()
	if _terrain != null:
		root.add_child(_terrain)
		print("[diag] 挂上地形体 %s pos=%s" % [_terrain.name, (_terrain as Node3D).position])
	else:
		print("[diag] 没有地形体")


func _mount_terrain() -> Node:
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
	col.scale = Vector3(cell, 1.0, cell)
	col.position = Vector3(r.position.x + cell * float(w - 1) * 0.5, 0.0,
		r.position.y + cell * float(d - 1) * 0.5)
	var body := StaticBody3D.new()
	body.name = "AuditTerrain"
	body.add_child(col)
	var off: Vector2 = _cfg.terrain_offset() as Vector2
	body.position = Vector3(-off.x, 0.0, -off.y)
	print("[diag] 地形 %dx%d cell=%.1f rect=%s offset=%s" % [w, d, cell, r, off])
	return body


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	_st = root.get_world_3d().direct_space_state
	_doors()
	_floats()
	_controls()
	_ground_grid()
	return true


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return _st.intersect_ray(q)


## 竖着扫一列：从 top 扫到 bot，每 0.2 m 打一小段，命中的 y 就是有料的高度
func _column(x: float, z: float, top: float, bot: float) -> Array[float]:
	var out: Array[float] = []
	var y := top
	while y > bot:
		var h := _ray(Vector3(x, y, z), Vector3(x, y - 0.2, z))
		if not h.is_empty():
			var py: float = (h["position"] as Vector3).y
			if out.is_empty() or absf(out[-1] - py) > 0.15:
				out.append(py)
		y -= 0.2
	return out


## 带名字的竖扫：命中就报 "y@碰撞体名"
func _column_named(x: float, z: float, top: float, bot: float) -> Array[String]:
	var out: Array[String] = []
	var last := INF
	var y := top
	while y > bot:
		var h := _ray(Vector3(x, y, z), Vector3(x, y - 0.2, z))
		if not h.is_empty():
			var py: float = (h["position"] as Vector3).y
			if absf(last - py) > 0.15:
				var coll: Node = h.get("collider", null)
				out.append("%.2f@%s" % [py, coll.name if coll != null else "?"])
				last = py
		y -= 0.2
	return out


## 全图网格：每点一条长射线，看有多少地方根本没地面
func _ground_grid() -> void:
	var m := _manifest_from_bake()
	var r: Rect2 = _cfg.world_rect
	var mn := Vector3(r.position.x, m[1], r.position.y)
	var mx := Vector3(r.position.x + r.size.x, m[4], r.position.y + r.size.y)
	var n := 16
	var miss := 0
	var ys: Array[float] = []
	var samples: Array[String] = []
	for i in n:
		for j in n:
			var x: float = lerpf(mn.x, mx.x, float(i) / float(n - 1))
			var z: float = lerpf(mn.z, mx.z, float(j) / float(n - 1))
			var h := _ray(Vector3(x, mx.y + 5.0, z), Vector3(x, mn.y - 5.0, z))
			if h.is_empty():
				miss += 1
				if samples.size() < 6:
					samples.append("(%.0f,%.0f)" % [x, z])
			else:
				ys.append((h["position"] as Vector3).y)
	ys.sort()
	print("[diag] 地面网格 %dx%d：空=%d/%d 命中 y 中位数=%.2f 最低=%.2f 最高=%.2f 空点例：%s" % [
		n, n, miss, n * n,
		ys[ys.size() / 2] if not ys.is_empty() else 0.0,
		ys[0] if not ys.is_empty() else 0.0,
		ys[-1] if not ys.is_empty() else 0.0,
		", ".join(samples)])
	# 出生点
	var sp := _spawn_point()
	var h2 := _ray(Vector3(sp.x, sp.y + 3.0, sp.z), Vector3(sp.x, sp.y - 20.0, sp.z))
	print("[diag] 出生点 %s 脚下：%s" % [sp, "空" if h2.is_empty() else "%.3f" % (h2["position"] as Vector3).y])


func _manifest_from_bake() -> Array:
	var p := "%s/bake_manifest.json" % (_cfg.ensure_report_dir() as String)
	var f := FileAccess.open(p, FileAccess.READ)
	var txt := f.get_as_text() if f != null else "{}"
	if f != null:
		f.close()
	var j := JSON.new()
	if j.parse(txt) != OK:
		return [-1, -1, -1, 1, 1, 1]
	var d := j.get_data() as Dictionary
	var a := d.get("level_aabb", {}) as Dictionary
	var mnn := a.get("min", [0, 0, 0]) as Array
	var mxx := a.get("max", [0, 0, 0]) as Array
	return [float(mnn[0]), float(mnn[1]), float(mnn[2]),
		float(mxx[0]), float(mxx[1]), float(mxx[2])]


func _spawn_point() -> Vector3:
	var ps: PackedScene = load(_cfg.collision_out)
	var st := ps.get_state()
	for i in st.get_node_count():
		for p in st.get_node_property_count(i):
			if st.get_node_property_name(i, p) == "spawn_position":
				return st.get_node_property_value(i, p) as Vector3
	return _cfg.spawn


func _doors() -> void:
	var dir := _cfg.ensure_report_dir() as String
	var f := FileAccess.open("%s/doors.csv" % dir, FileAccess.READ)
	var lines := f.get_as_text().split("\n")
	f.close()
	var n := 0
	for i in range(1, lines.size()):
		var ln: String = lines[i]
		if ln.length() < 5:
			continue
		var c := ln.split(",")
		if c.size() < 13 or c[4] != "Y":
			continue
		n += 1
		if n > 4:
			break
		# 末尾 6 列才是 min_x..max_z（前面 box_min/box_max 里带逗号，朴素 split 会错位）
		var mn := Vector3(float(c[c.size() - 6]), float(c[c.size() - 5]), float(c[c.size() - 4]))
		var mx := Vector3(float(c[c.size() - 3]), float(c[c.size() - 2]), float(c[c.size() - 1]))
		var box := AABB(mn, mx - mn)
		var ctr := box.get_center()
		print("[diag] 门%02d %s w=%s h=%s t=%s box=%s..%s" % [n, c[0], c[1], c[2], c[3], mn, mx])
		print("[diag]   竖扫(xz=盒心, %s -> %s): %s" % [
			mx.y + 1.0, mn.y - 4.0, _column(ctr.x, ctr.z, mx.y + 1.0, mn.y - 4.0)])
		var d := Vector3(1.0, 0.0, 0.0) if box.size.x <= box.size.z else Vector3(0.0, 0.0, 1.0)
		var half := absf(box.size.dot(d)) * 0.5
		for hy in [mn.y + 0.3, ctr.y, mx.y - 0.3]:
			var p := Vector3(ctr.x, hy, ctr.z)
			var a := _ray(p, p + d * (half + 1.5))
			var b := _ray(p, p - d * (half + 1.5))
			print("[diag]   y=%.2f 穿轴%s 正向=%s 反向=%s" % [
				hy, d, _fmt(a), _fmt(b)])


func _floats() -> void:
	var dir := _cfg.ensure_report_dir() as String
	var f := FileAccess.open("%s/instances.csv" % dir, FileAccess.READ)
	var lines := f.get_as_text().split("\n")
	f.close()
	var head := (lines[0] as String).split(",")
	var seen := 0
	for i in range(1, lines.size()):
		var ln: String = lines[i]
		if ln.length() < 5:
			continue
		var c := ln.split(",")
		var d := {}
		for k in head.size():
			d[head[k]] = c[k] if k < c.size() else ""
		if d.get("solid", "N") != "Y":
			continue
		var nm: String = d.get("name", "")
		if not nm.begins_with("RandomGeneratorMesh"):
			continue
		seen += 1
		if seen > 5:
			break
		var mn := Vector3(float(d["min_x"]), float(d["min_y"]), float(d["min_z"]))
		var mx := Vector3(float(d["max_x"]), float(d["max_y"]), float(d["max_z"]))
		var ctr := (mn + mx) * 0.5
		print("[diag] 悬空候选 %s solid=%s cat=%s fp=%s box=%s..%s" % [
			nm, d.get("solid", ""), d.get("category", ""), d.get("footprint", ""), mn, mx])
		print("[diag]   竖扫(自身+/-10)：%s" % [_column(ctr.x, ctr.z, mx.y + 10.0, mn.y - 10.0)])
		print("[diag]   竖扫带名：%s" % [_column_named(ctr.x, ctr.z, mx.y + 10.0, mn.y - 10.0)])
		# 旁边 8 m 处的竖扫：看看这块地到底有没有地面
		print("[diag]   旁扫(+8,0)：%s" % [_column_named(ctr.x + 8.0, ctr.z, mx.y + 10.0, mn.y - 10.0)])
		_body_of(nm, ctr)


## 在碰撞场景里按 src_mesh 元信息找这个实例对应的体，打印它的世界 AABB
func _body_of(nm: String, ctr: Vector3) -> void:
	var best: Node = null
	var bd := INF
	for c in _node.get_children():
		if not (c is StaticBody3D):
			continue
		if (c.get_meta("src_mesh", "") as String) != nm:
			continue
		var d: float = (c.get_global_transform().origin - ctr).length_squared() if false else (c as Node3D).global_position.distance_squared_to(ctr)
		if d < bd:
			bd = d
			best = c
	if best == null:
		print("[diag]   体：没找到 src_mesh=%s" % nm)
		return
	var cs: CollisionShape3D = (best as Node3D).get_node("S") as CollisionShape3D
	var sh: Shape3D = cs.shape
	var gt := (best as Node3D).get_global_transform()
	print("[diag]   体：%s pos=%s shape=%s aabb=%s" % [
		best.name, gt.origin, sh.get_class(), gt * sh.get_debug_mesh().get_aabb()])


## 随便挑几个 structure 小件，验证射线本身打得中东西
func _controls() -> void:
	var dir := _cfg.ensure_report_dir() as String
	var f := FileAccess.open("%s/instances.csv" % dir, FileAccess.READ)
	var lines := f.get_as_text().split("\n")
	f.close()
	var head := (lines[0] as String).split(",")
	var seen := 0
	for i in range(1, lines.size()):
		var ln: String = lines[i]
		if ln.length() < 5:
			continue
		var c := ln.split(",")
		var d := {}
		for k in head.size():
			d[head[k]] = c[k] if k < c.size() else ""
		if d.get("solid", "N") != "Y" or d.get("category", "") != "structure":
			continue
		seen += 1
		if seen > 4:
			break
		var mn := Vector3(float(d["min_x"]), float(d["min_y"]), float(d["min_z"]))
		var mx := Vector3(float(d["max_x"]), float(d["max_y"]), float(d["max_z"]))
		var ctr := (mn + mx) * 0.5
		print("[diag] 对照 %s fp=%s box=%s..%s 竖扫：%s" % [
			d.get("name", ""), d.get("footprint", ""), mn, mx,
			_column(ctr.x, ctr.z, mx.y + 3.0, mn.y - 3.0)])


func _fmt(h: Dictionary) -> String:
	if h.is_empty():
		return "空"
	var p := h["position"] as Vector3
	var coll: Node = h.get("collider", null)
	return "命中 y=%.2f @%s" % [p.y, coll.name if coll != null else "?"]
