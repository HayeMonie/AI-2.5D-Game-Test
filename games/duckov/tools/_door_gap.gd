extends SceneTree
## 门洞体检（细化版）：量"实际开出来的口子有多宽"，顺便告诉你旁边到底有没有墙。
##
## 对每个开了洞的门：
##   1) 先沿墙的方向（横向）左右各探 20 m，找不到东西就说明这个方向本来就没墙，
##      房子就到这儿为止，不算挖过头；
##   2) 有墙的情况下，从门中心往两侧逐级拉开，在离地 0.5 / 1.2 / 1.9 m 三个高度
##      穿墙打射线，量出"还能打穿"的最大横向距离 —— 这就是实际口子的半宽。
##      对比这一扇门本来该开的口子（CARVE 盒宽的一半），多出来的就是挖过头的部分。
##
## 用法:
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_door_gap.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const DOOR_REPORT := "res://_bake_doors.txt"
const REPORT := "res://_door_gap.txt"

const PROBE_H := [0.5, 1.2, 1.9]
const OFFSETS := [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]
const REACH := 3.0
## 横向探索：超过这个距离没有东西，就认为这个方向没有连续的墙
const LATERAL_MAX := 20.0

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _rows: Array = []
var _prisms: Array = []
var _names: Array[String] = []


func _initialize() -> void:
	root.add_child((load(COLLISION) as PackedScene).instantiate())
	_load()


func _physics_process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	if _st == null:
		quit(1)
		return true
	_scan()
	_write()
	quit(0)
	return true


func _load() -> void:
	if not FileAccess.file_exists(DOOR_REPORT):
		return
	for ln in FileAccess.open(DOOR_REPORT, FileAccess.READ).get_as_text().split("\n", false):
		var p := (ln as String).split("|")
		if p.size() < 8 or (p[0] as String) != "KEEP":
			continue
		var pos := _v3(p[2] as String)
		var size := _v3(p[3] as String)
		var ya := float(p[4])
		var yb := float(p[5])
		var axis_x := (p[6] as String) == "X"
		var floor_y := maxf(ya, yb)
		if is_nan(floor_y):
			floor_y = pos.y
		_prisms.append({"pos": pos, "size": size, "floor": floor_y, "axis_x": axis_x})
		_names.append(p[1] as String)


func _v3(s: String) -> Vector3:
	var a := s.split(",")
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _scan() -> void:
	for i in _prisms.size():
		var d: Dictionary = _prisms[i]
		var pos: Vector3 = d["pos"]
		var size: Vector3 = d["size"]
		var axis_x: bool = d["axis_x"]
		var width: float = size.z if axis_x else size.x
		var thick: float = size.x if axis_x else size.z
		var c: Vector3 = pos + size * 0.5
		var n: Vector3 = Vector3(1.0, 0.0, 0.0) if axis_x else Vector3(0.0, 0.0, 1.0)
		var lat: Vector3 = Vector3(0.0, 0.0, 1.0) if axis_x else Vector3(1.0, 0.0, 0.0)
		var fl: float = float(d["floor"])
		var reach: float = thick * 0.5 + REACH
		# 1) 这个方向有没有连续的墙
		var lateral_hits: Array = []
		for side in [-1.0, 1.0]:
			var base: Vector3 = c
			base.y = fl + 1.2
			var q := PhysicsRayQueryParameters3D.create(base, base + lat * side * LATERAL_MAX)
			q.collision_mask = 0xFFFFFFFF
			var hit := _st.intersect_ray(q)
			lateral_hits.append(base.distance_to(hit["position"] as Vector3) if not hit.is_empty() else -1.0)
		# 2) 两侧各自能打穿到多远（相对门洞边缘）
		var sides: Array = []
		for side in [-1.0, 1.0]:
			if float(lateral_hits[1 if side > 0 else 0]) < 0.0:
				sides.append(-1.0)
				continue
			var open_until := -1.0
			for off in OFFSETS:
				var blocked := false
				for h in PROBE_H:
					var base: Vector3 = c + lat * side * (width * 0.5 + float(off))
					base.y = fl + float(h)
					if _solid(base - n * reach, base + n * reach):
						blocked = true
				if blocked:
					break
				open_until = float(off)
			sides.append(open_until)
		_rows.append({"name": _names[i], "c": c, "width": width, "thick": thick,
			"lat_l": lateral_hits[0], "lat_r": lateral_hits[1],
			"open_l": sides[0], "open_r": sides[1], "floor": fl,
			"axis": "X" if axis_x else "Z"})


func _solid(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b)
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return not _st.intersect_ray(q).is_empty()


func _write() -> void:
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f == null:
		push_error("[gap] 报告写不出来")
		return
	f.store_line("door|pos|floor|axis|width|thick|lat_l|lat_r|open_l|open_r|extra")
	for r in _rows:
		var extra := maxf(float(r["open_l"]), float(r["open_r"]))
		f.store_line("%s|%.2f,%.2f,%.2f|%.2f|%s|%.2f|%.2f|%.1f|%.1f|%.1f|%.1f|%.1f" % [
			r["name"], (r["c"] as Vector3).x, (r["c"] as Vector3).y, (r["c"] as Vector3).z,
			float(r["floor"]), r["axis"], float(r["width"]), float(r["thick"]),
			float(r["lat_l"]), float(r["lat_r"]),
			float(r["open_l"]), float(r["open_r"]), extra])
	f.flush()
	var srt := _rows.duplicate()
	srt.sort_custom(func(a, b): return maxf(float(a["open_l"]), float(a["open_r"])) > maxf(float(b["open_l"]), float(b["open_r"])))
	print("[gap] 报告 %s，%d 扇门（extra = 门洞边缘之外还能横向打穿的距离）" % [REPORT, _rows.size()])
	for r in srt.slice(0, mini(15, srt.size())):
		print("[gap]   extra=%.1f  %s  门宽=%.2f 横向有墙 %.1f/%.1f" % [
			maxf(float(r["open_l"]), float(r["open_r"])), r["name"], float(r["width"]), float(r["lat_l"]), float(r["lat_r"])])