extends SceneTree
## 一次性诊断：把 level_audit 判成"悬空"的实例逐个问一遍 —— 它脚下到底有什么、
## 地形面在哪、往下 20 m 打不打得中东西。用来区分"真悬空"和"地形/分类误判"。
## 用法: godot --headless --path . --script res://games/duckov/tools/_diag_float.gd -- --level level34
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

var _cfg = null
var _node: Node = null
var _terrain_node: Node = null
var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _want := 12
var _limit := 0
var _probe := 3.0
var _skip_fp := 60.0
var _eps := 0.10


func _initialize() -> void:
	var id := "level34"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			id = a.substr(8)
	_cfg = LevelRegistry.load_config(id)
	var spec = _cfg.audit_spec
	_probe = spec.float_probe as float
	# 足迹阈值是 level_audit.gd 里的常量（FLOAT_SKIP_FOOTPRINT），spec 上没有
	var ps: PackedScene = load(_cfg.collision_out)
	_node = ps.instantiate()
	root.add_child(_node)
	_terrain_node = _make_terrain_body()
	if _terrain_node != null:
		root.add_child(_terrain_node)
	print("[diagfloat] 图=%s 探针=%.1f 跳过足迹=%.1f 地形体=%s" % [
		id, _probe, _skip_fp, "有" if _terrain_node != null else "无"])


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
	col.scale = Vector3(cell, 1.0, cell)
	col.position = Vector3(r.position.x + cell * float(w - 1) * 0.5, 0.0,
		r.position.y + cell * float(d - 1) * 0.5)
	var body := StaticBody3D.new()
	body.name = "AuditTerrain"
	body.add_child(col)
	var off := _cfg.terrain_offset() as Vector2
	body.position = Vector3(-off.x, 0.0, -off.y)
	return body


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	_st = root.get_world_3d().direct_space_state
	_run()
	return true


func _run() -> void:
	var spec = _cfg.audit_spec
	var re := RegEx.create_from_string(spec.float_skip_regex as String)
	var th: Resource = _cfg.terrain_height()
	var toff := _cfg.terrain_offset() as Vector2
	var scope: Rect2 = _cfg.world_rect
	var n := 0
	var floating := 0
	var on_terrain := 0
	var out_of_scope := 0
	var big_fp := 0
	var by_name := {}
	for d in _csv("%s/instances.csv" % (_cfg.ensure_report_dir() as String)):
		if (d.get("solid", "N") as String) != "Y":
			continue
		var mn := Vector3(_f(d, "min_x"), _f(d, "min_y"), _f(d, "min_z"))
		var mx := Vector3(_f(d, "max_x"), _f(d, "max_y"), _f(d, "max_z"))
		var ab := AABB(mn, mx - mn)
		if scope.size.x > 0.0 and not scope.has_point(Vector2(ab.get_center().x, ab.get_center().z)):
			out_of_scope += 1
			continue
		if (_f(d, "footprint")) > _skip_fp:
			big_fp += 1
			continue
		var nm: String = d.get("name", "") as String
		if re.search(nm) != null:
			continue
		n += 1
		var ty := -9999.0
		if th != null and th.has_method("height_at"):
			ty = th.call("height_at", ab.get_center().x + toff.x, ab.get_center().z + toff.y) as float
		if th != null and ab.position.y <= ty + _eps:
			on_terrain += 1
			continue
		var from := Vector3(ab.get_center().x, ab.position.y - 0.05, ab.get_center().z)
		var to := Vector3(from.x, from.y - _probe, from.z)
		if _hit(from, to):
			continue
		floating += 1
		var key := _classify(nm)
		by_name[key] = (by_name.get(key, 0) as int) + 1
		if floating <= _want:
			var long := _ray(from, Vector3(from.x, from.y - 25.0, from.z))
			print("[diagfloat] %02d %s" % [floating, nm])
			print("   box=%s..%s 底=%.2f 地形y=%.2f 底-地形=%.2f" % [
				mn, mx, ab.position.y, ty, ab.position.y - ty])
			print("   3m=%s 25m=%s" % ["命中" if _hit(from, to) else "空",
				"命中 y=%.2f @%s" % [(long["position"] as Vector3).y, _cname(long)]
					if not long.is_empty() else "空"])
			print("   体=%s 竖扫=%s" % [_body_of(nm, ab.get_center()),
				", ".join(_column_named(ab.get_center().x, ab.get_center().z,
					mx.y + 2.0, mn.y - 12.0))])
	print("[diagfloat] 判悬空=%d 受检=%d 贴地形=%d 足迹过大=%d 关外=%d" % [
		floating, n, on_terrain, big_fp, out_of_scope])
	var items := by_name.keys()
	items.sort()
	for k in items:
		print("[diagfloat] 归类 %s = %d" % [k, by_name[k]])


func _classify(nm: String) -> String:
	for tag in ["SteelFrame", "Stairs", "WoodBoards", "LiftingRod", "RockWall", "RandomGeneratorMesh"]:
		if nm.contains(tag):
			return tag
	return nm.split("_")[0] if nm.contains("_") else nm


func _body_of(nm: String, ctr: Vector3) -> String:
	for c in _node.get_children():
		if not (c is StaticBody3D):
			continue
		if (c.get_meta("src_mesh", "") as String) != nm:
			continue
		if (c as Node3D).global_position.distance_squared_to(ctr) > 4.0:
			continue
		var cs := (c as Node3D).get_node("S") as CollisionShape3D
		if cs == null or cs.shape == null:
			return "%s(无形)" % c.name
		return "%s(%s)" % [c.name, cs.shape.get_class()]
	return "无对应体"


func _column_named(x: float, z: float, top: float, bot: float) -> Array[String]:
	var out: Array[String] = []
	var last := INF
	var y := top
	while y > bot:
		var h := _ray(Vector3(x, y, z), Vector3(x, y - 0.25, z))
		if not h.is_empty():
			var py: float = (h["position"] as Vector3).y
			if absf(last - py) > 0.2:
				out.append("%.2f@%s" % [py, _cname(h)])
				last = py
		y -= 0.25
	return out


func _cname(h: Dictionary) -> String:
	var coll: Node = h.get("collider", null)
	return coll.name if coll != null else "?"


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return _st.intersect_ray(q)


func _hit(from: Vector3, to: Vector3) -> bool:
	return not _ray(from, to).is_empty()


func _csv(path: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not FileAccess.file_exists(path):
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
