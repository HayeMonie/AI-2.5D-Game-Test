extends SceneTree
## MAP.0 一次性诊断：门洞"没地板"到底是洞里真的没有地板，还是只盒心那一根
## 射线恰好从地板边缘 / 板缝漏过去了。两种是不同的修法，报告里得分得开。
##
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/_map0_door_probe.gd -- --level level10
##   ... -- --level level10 --limit 60 --grid 5
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

var _cfg = null
var _node: Node = null
var _terrain_node: Node = null
var _st: PhysicsDirectSpaceState3D = null
var _frame := 0
var _doors: Array[Dictionary] = []
var _scope := Rect2()
var _limit := 40
var _gn := 5


func _initialize() -> void:
	var id := _arg("--level", "level10")
	_limit = int(_arg("--limit", "40"))
	_gn = maxi(2, int(_arg("--grid", "5")))
	_cfg = LevelRegistry.load_config(id)
	if _cfg == null:
		print("[door-probe] 没有这张图：%s" % id)
		quit(2)
		return
	_scope = _cfg.effective_world_rect()
	_read_doors(ProjectSettings.globalize_path(_cfg.reports_dir))
	print("[door-probe] id=%s 作用域=%s 门洞=%d" % [id, str(_scope), _doors.size()])
	if not FileAccess.file_exists(_cfg.collision_out):
		print("[door-probe] 碰撞产物不存在：%s" % _cfg.collision_out)
		quit(2)
		return
	var raw := load(_cfg.collision_out)
	if not (raw is PackedScene):
		print("[door-probe] 碰撞产物不是 PackedScene：%s" % _cfg.collision_out)
		quit(2)
		return
	_node = (raw as PackedScene).instantiate()
	root.add_child(_node)
	_terrain_node = _make_terrain_body()
	if _terrain_node != null:
		root.add_child(_terrain_node)
	_frame = 0


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	_run()
	quit(0)
	return false


func _run() -> void:
	var th: Resource = _cfg.terrain_height()
	var off: Vector2 = _cfg.terrain_offset()
	var offcenter := 0
	var nowhere := 0
	var buried := 0
	var shown := 0
	for d in _doors:
		if shown >= _limit:
			break
		var box: AABB = d["box"] as AABB
		if _door_floor(box) != INF:
			continue
		shown += 1
		var c := box.get_center()
		var ty := -9999.0
		if th != null and th.has_method("height_at"):
			ty = th.call("height_at", c.x + off.x, c.z + off.y) as float
		var stack := _stack(c.x, c.z, box)
		var g := _grid(box)
		var tag := "盒内也没地板"
		if g["hits"] as int > 0:
			tag = "盒心漏采样（盒内 %d/%d 点有地板）" % [g["hits"] as int, g["n"] as int]
			offcenter += 1
		else:
			nowhere += 1
		if ty > box.end.y:
			tag += "；地形(%.2f)高过洞顶(%.2f)" % [ty, box.end.y]
			buried += 1
		print("[door-probe] %-34s 心(%.2f,%.2f) 洞y[%.2f,%.2f] 地形=%.2f | %s" % [
			d["name"] as String, c.x, c.z, box.position.y, box.end.y, ty, tag])
		print("      竖堆: %s" % (" | ".join(stack) if not stack.is_empty() else "空"))
		print("      盒内: %s" % (g["text"] as String))
	print("[door-probe] 没地板 %d 个里：盒心漏采样 %d，盒内确实没地板 %d，地形高过洞顶 %d" % [
		shown, offcenter, nowhere, buried])


## 门洞里脚下那层地板：从洞顶往下打，第一个命中就是（与 level_audit 同口径）
func _door_floor(box: AABB) -> float:
	var c := box.get_center()
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(c.x, box.end.y - 0.1, c.z), Vector3(c.x, box.position.y + 0.05, c.z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q) as Dictionary
	if hit.is_empty():
		return INF
	return (hit["position"] as Vector3).y


## 这一根 xz 竖线上从上往下所有碰撞面（逐个排除已命中的体，最多 6 层）
func _stack(x: float, z: float, box: AABB) -> Array[String]:
	var out: Array[String] = []
	var excl: Array[RID] = []
	for _i in 6:
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(x, box.end.y + 40.0, z), Vector3(x, box.position.y - 40.0, z))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.exclude = excl
		var hit := _st.intersect_ray(q) as Dictionary
		if hit.is_empty():
			break
		var col: Object = hit.get("collider")
		out.append("%s@%.3f" % [
			((col as Node).name if col is Node else str(col)),
			(hit["position"] as Vector3).y])
		if col is CollisionObject3D:
			excl.append((col as CollisionObject3D).get_rid())
		else:
			break
	return out


## 盒内 gn×gn 个点各打一条（与 _door_floor 同样的起止高度），看有多少点探到地板
func _grid(box: AABB) -> Dictionary:
	var n := 0
	var hits := 0
	var best_y := -INF
	var names: Dictionary = {}
	for i in _gn:
		for j in _gn:
			var fx := (float(i) + 0.5) / float(_gn)
			var fz := (float(j) + 0.5) / float(_gn)
			var x: float = box.position.x + box.size.x * fx
			var z: float = box.position.z + box.size.z * fz
			var q := PhysicsRayQueryParameters3D.create(
				Vector3(x, box.end.y - 0.1, z), Vector3(x, box.position.y + 0.05, z))
			q.collide_with_bodies = true
			q.collide_with_areas = false
			var hit := _st.intersect_ray(q) as Dictionary
			n += 1
			if hit.is_empty():
				continue
			hits += 1
			var y: float = (hit["position"] as Vector3).y
			if y > best_y:
				best_y = y
			var col: Object = hit.get("collider")
			var nm: String = (col as Node).name if col is Node else str(col)
			names[nm] = int(names.get(nm, 0)) + 1
	var parts: Array[String] = []
	for k in names:
		parts.append("%s×%d" % [k, names[k] as int])
	return {"n": n, "hits": hits, "best_y": best_y,
		"text": "%d/%d 命中，最高 y=%.3f（%s）" % [
			hits, n, (best_y if hits > 0 else 0.0),
			", ".join(parts) if not parts.is_empty() else "无"]}


func _read_doors(dir: String) -> void:
	_doors = []
	var f := FileAccess.open("%s/doors.csv" % dir, FileAccess.READ)
	if f == null:
		return
	var head := (f.get_line() as String).split(",")
	while not f.eof_reached():
		var line := f.get_line() as String
		if line.is_empty():
			continue
		var cells := line.split(",")
		var row: Dictionary = {}
		for i in mini(cells.size(), head.size()):
			row[head[i] as String] = cells[i] as String
		if row.get("keep", "N") != "Y":
			continue
		var mn := Vector3(_f(row, "min_x"), _f(row, "min_y"), _f(row, "min_z"))
		var mx := Vector3(_f(row, "max_x"), _f(row, "max_y"), _f(row, "max_z"))
		var box := AABB(mn, mx - mn)
		if _scope.size.x > 0.0 and not _scope.has_point(Vector2(box.get_center().x, box.get_center().z)):
			continue
		_doors.append({"name": row.get("name", ""), "box": box})
	f.close()


func _f(d: Dictionary, key: String) -> float:
	return (d.get(key, "0") as String).to_float()


## 与 level_audit 等价的地形碰撞体（高度场是世界系，产物是本图局部系）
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


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
