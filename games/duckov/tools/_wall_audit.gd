extends SceneTree
## 全图体检"看得见却没有碰撞的墙"。
##
## 症状：贴图墙面立在那儿，胶囊撞不上去，人直接从墙里穿进屋子。
## 做法：把渲染层和碰撞层同时加进物理空间，逐个"墙样"实例（竖直方向 >= 1.6 m、
## 最大边 1.5~40 m）从盒子中心向世界三轴 + 自身三轴各打正反两向射线；一条都
## 打不到东西，就说明这块看得见的体面一片碰撞都没有。
##
## 注意：headless 下 MultiMesh.set_instance_transform 不落盘（DummyMesh 不存
## 实例变换），所以这里直接按 group_counts 从 LevelRender.instance_transforms
## 里读，跟 level_render.gd 回填时的游标顺序一致。
##
## 用法:
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_wall_audit.gd
## 报告写到 res://_wall_audit.txt

const RENDER := "res://games/duckov/scenes/level34_render.scn"
const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const REPORT := "res://_wall_audit.txt"

## 竖直方向小于这个就不算"墙"（护栏、台阶、家具边缘）
const MIN_UP := 1.6
const MIN_SPAN := 1.5
## 超过这个多半是整栋建筑外壳或地形块，不在这里的排查范围
const MAX_SPAN := 40.0
## 单条射线的长度：从中心往两侧各打这么远，足够穿出被测体本身
const RAY_LEN := 26.0
## 射线越过自身表面再多探这么远，够吃到贴着的那层碰撞就行
const SKIN := 0.3

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _rows: Array = []


func _initialize() -> void:
	var rp := load(RENDER) as PackedScene
	var cp := load(COLLISION) as PackedScene
	if rp == null or cp == null:
		push_error("[audit] 场景加载失败")
		quit(1)
		return
	root.add_child(cp.instantiate())
	root.add_child(rp.instantiate())
	print("[audit] scenes loaded")


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	if _st == null:
		_st = root.get_world_3d().direct_space_state
	if _st == null:
		push_error("[audit] 拿不到 direct space state")
		quit(1)
		return true
	_scan()
	_write_report()
	quit(0)
	return true


func _scan() -> void:
	var lr := root.get_node_or_null("Level34Render")
	if lr == null:
		push_error("[audit] 找不到 Level34Render")
		return
	var names: PackedStringArray = lr.get("group_names")
	var counts: PackedInt32Array = lr.get("group_counts")
	var tfs: PackedFloat32Array = lr.get("instance_transforms")
	if names.is_empty() or counts.is_empty() or tfs.is_empty():
		push_error("[audit] LevelRender 实例数据为空")
		return
	var cursor := 0
	var checked := 0
	for gi in range(names.size()):
		var mmi := lr.get_node_or_null(names[gi]) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			cursor += int(counts[gi]) * 12
			continue
		var la := mmi.multimesh.mesh.get_aabb()
		var cl := la.get_center()
		var hl := la.size * 0.5
		for j in range(int(counts[gi])):
			var t := _read_transform(tfs, cursor)
			cursor += 12
			# e = 旋转后的真实全长（hl 是半尺寸，乘回来）
			var e := Vector3(
				(t.basis.x * hl.x).length(),
				(t.basis.y * hl.y).length(),
				(t.basis.z * hl.z).length()) * 2.0
			var span: float = maxf(e.x, maxf(e.y, e.z))
			if e.y < MIN_UP or span < MIN_SPAN or span > MAX_SPAN:
				continue
			checked += 1
			var center := t * cl
			var world_ab := _abs_extent(t, hl)
			if _hits_something(center, mmi.global_transform * t, e, world_ab):
				continue
			_rows.append({
				"group": names[gi],
				"idx": j,
				"pos": center,
				"size": _abs_extent(t, hl) * 2.0,
				"mesh": mmi.multimesh.mesh.resource_path,
			})
	print("[audit] 检查砖体=%d 缺碰撞=%d" % [checked, _rows.size()])


func _read_transform(f: PackedFloat32Array, at: int) -> Transform3D:
	return Transform3D(
		Vector3(f[at], f[at + 1], f[at + 2]),
		Vector3(f[at + 3], f[at + 4], f[at + 5]),
		Vector3(f[at + 6], f[at + 7], f[at + 8]),
		Vector3(f[at + 9], f[at + 10], f[at + 11]))


## 世界坐标下的半尺寸（把旋转后的局部半尺寸投影到世界轴上）
func _abs_extent(t: Transform3D, hl: Vector3) -> Vector3:
	var b := t.basis
	return Vector3(
		absf(b.x.x) * hl.x + absf(b.y.x) * hl.y + absf(b.z.x) * hl.z,
		absf(b.x.y) * hl.x + absf(b.y.y) * hl.y + absf(b.z.y) * hl.z,
		absf(b.x.z) * hl.x + absf(b.y.z) * hl.y + absf(b.z.z) * hl.z)


## 从中心向六个方向打射线，任一条有命中就算"这里有实体"。
##
## 射线长度只到"这块体的表面再外 0.3 m"为止 —— 射线打太长会把隔壁墙、
## 屋里家具算进来，于是明明整片没了还报"有东西挡着"。长度按世界轴向的
## AABB 半尺寸和自身三轴的半尺寸分别给， dikdörtgen 斜放的体型也能贴合。
## 中段被开洞的那种要另外分片采样，这里只认整块消失的。
func _hits_something(center: Vector3, world_xf: Transform3D, local_e: Vector3, world_e: Vector3) -> bool:
	var b := world_xf.basis
	var dirs: Array[Dictionary] = [
		{"d": Vector3(1, 0, 0), "half": world_e.x * 0.5},
		{"d": Vector3(0, 1, 0), "half": world_e.y * 0.5},
		{"d": Vector3(0, 0, 1), "half": world_e.z * 0.5},
		{"d": b.x.normalized(), "half": local_e.x * 0.5},
		{"d": b.y.normalized(), "half": local_e.y * 0.5},
		{"d": b.z.normalized(), "half": local_e.z * 0.5},
	]
	for rec in dirs:
		var d: Vector3 = rec["d"] as Vector3
		if d.length_squared() < 0.5:
			continue
		var reach: float = minf(rec["half"] as float + SKIN, RAY_LEN)
		for sign in [-1.0, 1.0]:
			var q := PhysicsRayQueryParameters3D.create(center, center + d * sign * reach)
			q.collision_mask = 0xFFFFFFFF
			q.collide_with_bodies = true
			q.collide_with_areas = false
			if not _st.intersect_ray(q).is_empty():
				return true
	return false


func _write_report() -> void:
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f == null:
		push_error("[audit] 报告写不出来")
		return
	f.store_line("group|idx|pos|size|mesh")
	for r in _rows:
		var p: Vector3 = r["pos"] as Vector3
		var s: Vector3 = r["size"] as Vector3
		f.store_line("%s|%d|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%s" % [
			r["group"], int(r["idx"]), p.x, p.y, p.z, s.x, s.y, s.z, r["mesh"]])
	f.flush()
	print("[audit] 报告写到 %s，共 %d 条" % [REPORT, _rows.size()])