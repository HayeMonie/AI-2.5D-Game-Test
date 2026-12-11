extends SceneTree
## 碰撞空洞体检：逐 triangle 抽查"看得见的面片上有没有对应的碰撞"。
##
## 上一版(_wall_audit.gd)只从实例中心往外打几条射线，倾斜 / L 形 / 只有一段被
## 挖掉的墙都测不出来。这里改成按三角抽样：每个候选实例均匀抽若干三角，从两侧
## 沿法线 ±0.45 m 打一条短射线；打不到东西就说明这一片没有碰撞。
## 再按"缺碰撞那一片"的世界 AABB 算出洞的宽高，跟门洞比大小：
##   - 洞比任何一扇门都大，附近又没有门 —— 就是人能穿过去的"没碰撞的墙"
##   - 洞旁边有门，但是贴图墙面照样糊在洞口 —— 就是"看得见的墙挡着门"
##
## 用法:
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_hole_audit.gd
## 报告写到 res://_hole_audit.txt

const RENDER := "res://games/duckov/scenes/level34_render.scn"
const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const DOOR_REPORT := "res://_bake_doors.txt"
const REPORT := "res://_hole_audit.txt"

## 每个实例最多抽查多少个三角
const MAX_SAMPLES := 24
## 射线向两侧探出的距离：够吃到贴在同一处的碰撞面
const SKIN := 0.45
## 只看"像一面墙"的实例：竖直方向至少这么高，最大边在这个范围内
const MIN_UP := 1.2
const MIN_SPAN := 1.0
const MAX_SPAN := 60.0

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _rows: Array = []
var _prisms: Array[AABB] = []
var _prism_names: Array[String] = []


func _initialize() -> void:
	root.add_child((load(COLLISION) as PackedScene).instantiate())
	root.add_child((load(RENDER) as PackedScene).instantiate())
	_load_prisms()
	print("[hole] 加载完成 prism=%d" % _prisms.size())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	if _st == null:
		push_error("[hole] 拿不到 direct space state")
		quit(1)
		return true
	_scan()
	_write()
	quit(0)
	return true


func _load_prisms() -> void:
	if not FileAccess.file_exists(DOOR_REPORT):
		return
	var lines := FileAccess.open(DOOR_REPORT, FileAccess.READ).get_as_text().split("\n", false)
	for ln in lines:
		var p := (ln as String).split("|")
		if p.size() < 8 or (p[0] as String) != "KEEP":
			continue
		var pos := _v3(p[2] as String)
		var size := _v3(p[3] as String)
		_prisms.append(AABB(pos, size))
		_prism_names.append(p[1] as String)


func _v3(s: String) -> Vector3:
	var a := s.split(",")
	if a.size() < 3:
		return Vector3.ZERO
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _scan() -> void:
	var lr := root.get_node_or_null("Level34Render")
	if lr == null:
		return
	var names: PackedStringArray = lr.get("group_names")
	var counts: PackedInt32Array = lr.get("group_counts")
	var tfs: PackedFloat32Array = lr.get("instance_transforms")
	var cursor := 0
	for gi in range(names.size()):
		var mmi := lr.get_node_or_null(names[gi]) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			cursor += int(counts[gi]) * 12
			continue
		var faces := _local_faces(mmi.multimesh.mesh)
		var n := int(counts[gi])
		for j in range(n):
			var t := _tf(tfs, cursor)
			cursor += 12
			_scan_instance(names[gi], j, mmi.multimesh.mesh, faces, t)
	print("[hole] 候选实例=%d" % _rows.size())


func _scan_instance(gname: String, idx: int, mesh: Mesh, faces: PackedVector3Array, t: Transform3D) -> void:
	var la := mesh.get_aabb()
	var full := Vector3(
		(t.basis.x * la.size.x).length(),
		(t.basis.y * la.size.y).length(),
		(t.basis.z * la.size.z).length())
	var span: float = maxf(full.x, maxf(full.y, full.z))
	if full.y < MIN_UP or span < MIN_SPAN or span > MAX_SPAN:
		return
	var tri_n := faces.size() / 3
	if tri_n < 1:
		return
	var stride: int = maxi(1, ceili(float(tri_n) / float(MAX_SAMPLES)))
	var sampled := 0
	var uncovered := 0
	var area_total := 0.0
	var area_uncovered := 0.0
	var hole_ab := AABB()
	var have_hole := false
	var i := 0
	while i < tri_n:
		var a := t * faces[i * 3]
		var b := t * faces[i * 3 + 1]
		var c := t * faces[i * 3 + 2]
		var area := 0.5 * ((b - a).cross(c - a)).length()
		area_total += area
		sampled += 1
		var mid := (a + b + c) / 3.0
		var nrm := ((b - a).cross(c - a)).normalized()
		if nrm.length_squared() < 0.5:
			i += stride
			continue
		if not _covered(mid, nrm):
			uncovered += 1
			area_uncovered += area
			if have_hole:
				hole_ab = hole_ab.expand(mid)
			else:
				hole_ab = AABB(mid, Vector3.ZERO)
				have_hole = true
		i += stride
	if not have_hole:
		return
	_rows.append({
		"group": gname, "idx": idx,
		"pos": t * la.get_center(), "size": full, "mesh": mesh.resource_path,
		"sampled": sampled, "uncovered": uncovered,
		"area": area_total, "area_un": area_uncovered,
		"hole": hole_ab,
	})


func _covered(mid: Vector3, nrm: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(mid + nrm * SKIN, mid - nrm * SKIN)
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return not _st.intersect_ray(q).is_empty()


func _local_faces(mesh: Mesh) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if verts == null or verts.is_empty():
			continue
		if index != null and index.size() >= 3:
			var i := 0
			while i + 2 < index.size():
				out.append(verts[index[i]])
				out.append(verts[index[i + 1]])
				out.append(verts[index[i + 2]])
				i += 3
		else:
			var j := 0
			while j + 2 < verts.size():
				out.append(verts[j])
				out.append(verts[j + 1])
				out.append(verts[j + 2])
				j += 3
	return out


func _tf(f: PackedFloat32Array, at: int) -> Transform3D:
	return Transform3D(
		Vector3(f[at], f[at + 1], f[at + 2]),
		Vector3(f[at + 3], f[at + 4], f[at + 5]),
		Vector3(f[at + 6], f[at + 7], f[at + 8]),
		Vector3(f[at + 9], f[at + 10], f[at + 11]))


func _write() -> void:
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f == null:
		push_error("[hole] 报告写不出来")
		return
	f.store_line("group|idx|pos|size|mesh|sampled|uncovered|area|area_un|hole_pos|hole_size|door|door_dist")
	for r in _rows:
		var hole: AABB = r["hole"] as AABB
		var hc := hole.get_center()
		var near := _nearest_door(hc)
		var p: Vector3 = r["pos"] as Vector3
		var s: Vector3 = r["size"] as Vector3
		f.store_line("%s|%d|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%s|%d|%d|%.1f|%.1f|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%s|%.2f" % [
			r["group"], int(r["idx"]), p.x, p.y, p.z, s.x, s.y, s.z, r["mesh"],
			int(r["sampled"]), int(r["uncovered"]), float(r["area"]), float(r["area_un"]),
			hc.x, hc.y, hc.z, hole.size.x, hole.size.y, hole.size.z,
			near[1], float(near[0])])
	f.flush()
	print("[hole] 报告 %s，%d 条" % [REPORT, _rows.size()])


## 返回 [水平距离, 门名]
func _nearest_door(hc: Vector3) -> Array:
	var best := [1e9, "-"]
	for i in _prisms.size():
		var box: AABB = _prisms[i]
		var c := box.get_center()
		var d := Vector2(hc.x - c.x, hc.z - c.z).length()
		if d < float(best[0]):
			best = [d, _prism_names[i]]
	return best