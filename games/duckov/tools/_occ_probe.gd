extends Node3D
## 遮挡故障取证之一：统计层。
##
## 两件事必须分开证明：
##   1. 选中规则到底挑了多少实例（会不会把整个关卡都划进去）
##   2. 被挑中的实例里，有多少分到了幽灵副本 —— 没分到的就是"直接消失"
##
## 同时把关卡渲染层的整体尺度、实例尺寸分布、以及每个"离角色最近/最挡视线"
## 的实例各自的判定来源打出来，用来确认线段测试是不是真的成立。
##
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1024x640 \
##         res://games/duckov/tools/_occ_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1024, 640)
const WARMUP := 150
const SETTLE := 90
## 眼里最高的输出条数
const PRINT_MAX := 20

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _occ: Node = null
var _lr: Node = null
var _done := false
var _busy := false
var _step := 0
var _spots: Array = []
## 每步记录一次结果，最后一起打印
var _rows: Array = []


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _busy or _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		_occ = _game.get_node_or_null("LevelOcclusion")
		_lr = _game.get_node_or_null("LevelRender")
		_dump_level_scale()
		_spots = _pick_spots()
	_run()


## 关卡渲染层的实际尺寸：全部实例的世界包围盒、尺寸分布。
func _dump_level_scale() -> void:
	if _lr == null:
		return
	var n := 0
	var total := 0
	var mn := Vector3(1e9, 1e9, 1e9)
	var mx := Vector3(-1e9, -1e9, -1e9)
	var buckets := [0, 0, 0, 0, 0]
	var labels := ["<=1m", "1-2m", "2-6m", "6-24m", ">24m"]
	var over_six := []
	for child in _lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		n += 1
		total += mm.instance_count
		var la := mm.mesh.get_aabb()
		var cl := la.get_center()
		var hl := la.size * 0.5
		for i in range(mm.instance_count):
			var t := mm.get_instance_transform(i)
			var c := t * cl
			var half := t.basis.x.abs() * hl.x + t.basis.y.abs() * hl.y + t.basis.z.abs() * hl.z
			mn = mn.min(c - half)
			mx = mx.max(c + half)
			var e := maxf(half.x * 2.0, maxf(half.y * 2.0, half.z * 2.0))
			if e <= 1.0:
				buckets[0] += 1
			elif e <= 2.0:
				buckets[1] += 1
			elif e <= 6.0:
				buckets[2] += 1
			elif e <= 24.0:
				buckets[3] += 1
				over_six.append(e)
			else:
				buckets[4] += 1
	print("[probe] 组=%d 实例=%d 关卡包围盒 min=%s max=%s 跨度=%s" % [
		n, total, _fmt_v(mn), _fmt_v(mx), _fmt_v(mx - mn)])
	print("[probe] 尺寸分布 %s=%d %s=%d %s=%d %s=%d %s=%d" % [
		labels[0], buckets[0], labels[1], buckets[1], labels[2], buckets[2],
		labels[3], buckets[3], labels[4], buckets[4]])
	var grid = _occ.get("_grid") if _occ != null else {}
	print("[probe] 遮挡网格单元数=%d" % (grid.size() if typeof(grid) == TYPE_DICTIONARY else -1))
	# 实例数据到底有没有回填：看数组长度和第一个实例的位移
	if _lr != null:
		var gn = _lr.get("group_names")
		var n0 := String(gn[0]) if gn != null and gn.size() > 0 else "<空>"
		print("[probe] group_names[0]=%s 取节点=%s 子节点数=%d" % [
			n0, str(_lr.get_node_or_null(NodePath(n0))), _lr.get_child_count()])
		print("[probe] instance_transforms 长度=%d (18075 个实例应为 %d)" % [
			int(_lr.get("instance_transforms").size()) if _lr.get("instance_transforms") != null else -1,
			18075 * 12])
		var first := _lr.get_child(0) as MultiMeshInstance3D
		if first != null and first.multimesh != null:
			var idt := Transform3D()
			var same := 0
			for i in range(mini(first.multimesh.instance_count, 200)):
				if first.multimesh.get_instance_transform(i).origin.is_equal_approx(idt.origin):
					same += 1
			print("[probe] 组0 实例=%d 前200个里位移仍是原点的=%d 首个位移=%s" % [
				first.multimesh.instance_count, same,
				str(first.multimesh.get_instance_transform(0).origin)])
	# 建表时刻 vs 现在：两组包围盒对不上，就说明建表时实例数据还没回填
	var snap := _union_of_boxes()
	print("[probe] 建表快照包围盒 min=%s max=%s" % [_fmt_v(snap[0]), _fmt_v(snap[1])])
	print("[probe] LevelRender 世界变换=%s" % str((_lr as Node3D).global_transform))


## 遮挡系统建表时记下来的实例包围盒，取并集。
func _union_of_boxes() -> Array:
	var mn := Vector3(1e9, 1e9, 1e9)
	var mx := Vector3(-1e9, -1e9, -1e9)
	if _occ == null:
		return [mn, mx]
	var boxes: Array = _occ.get("_boxes")
	for f in boxes:
		var arr := f as PackedFloat32Array
		for i in range(0, arr.size(), 6):
			mn = mn.min(Vector3(arr[i], arr[i + 1], arr[i + 2]))
			mx = mx.max(Vector3(arr[i + 3], arr[i + 4], arr[i + 5]))
	return [mn, mx]


## 挑"能代表屋子"的实例：高度 >= 2.2 m 且 <= 8 m、水平尺寸 4~20 m，
## 优先取离出生点近的，去重半径 30 m。
func _pick_spots() -> Array:
	var out: Array = []
	if _lr == null:
		return out
	var seen := {}
	var cands: Array = []
	for child in _lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		var la := mm.mesh.get_aabb()
		var cl := la.get_center()
		var hl := la.size * 0.5
		for i in range(mm.instance_count):
			var t := mm.get_instance_transform(i)
			var c := t * cl
			var half := t.basis.x.abs() * hl.x + t.basis.y.abs() * hl.y + t.basis.z.abs() * hl.z
			var sz := half * 2.0
			if sz.y < 2.2 or sz.y > 8.0:
				continue
			if minf(sz.x, sz.z) < 3.0 or maxf(sz.x, sz.z) > 20.0:
				continue
			cands.append({"c": c, "sz": sz, "half": half, "gi": -1, "mesh": mm.mesh.resource_path.get_file()})
	cands.sort_custom(func(a, b): return Vector2(a["c"].x, a["c"].z).length() < Vector2(b["c"].x, b["c"].z).length())
	for cd in cands:
		var c: Vector3 = cd["c"]
		var key := "%d_%d" % [roundi(c.x / 30.0), roundi(c.z / 30.0)]
		if seen.has(key):
			continue
		seen[key] = true
		out.append(cd)
		if out.size() >= 4:
			break
	print("[probe] 候选屋子=%d: %s" % [out.size(), _fmt_spots(out)])
	return out


func _run() -> void:
	_busy = true
	if _spots.is_empty():
		_finish()
		return
	var sp: Dictionary = _spots[_step / 2]
	var inside := (_step % 2) == 0
	var c: Vector3 = sp["c"]
	var half: Vector3 = sp["half"]
	var p := Vector3(c.x, c.y - half.y + 0.9, c.z)
	if not inside:
		# 站在屋子朝向摄像机那一侧外面 4 m：相机在 +X/+Z 方向俯视，
		# 所以选 +Z 那面墙外，这样建筑物正好夹在相机和角色之间
		p = Vector3(c.x, c.y - half.y + 0.9, c.z + half.z + 4.0)
	_player.global_position = p
	_cam.set("_smooth_target", p)
	_cam.set("_initialized", true)
	await _settle()
	var tag := "屋内" if inside else "屋外"
	var st := _snapshot()
	print("[probe] ==== 屋子%d 角色%s 位置=%s 盒尺寸=%s 网格=%s" % [
		_step / 2, tag, _fmt_v(_player.global_position), _fmt_v(sp["sz"]), sp["mesh"]])
	print("[probe]   命中规则 视线=%d 外壳=%d 头顶=%d 合计=%d" % [
		st["r1"], st["r2"], st["r3"], st["n"]])
	print("[probe]   有幽灵副本=%d 无副本(直接消失)=%d 槽位占用=%d/%d" % [
		st["ghost"], st["noghost"], st["busy"], st["slots"]])
	print("[probe]   消失实例尺寸 最大=%.1fm 中位=%.1fm" % [st["ext_max"], st["ext_med"]])
	print("[probe]   线段复检：真正压在视线上的=%d 只靠迟滞留下的=%d" % [st["fresh"], st["stale"]])
	for line in st["top"]:
		print("[probe]     %s" % line)
	_rows.append(st)
	_step += 1
	if _step >= _spots.size() * 2:
		_finish()
		return
	_busy = false


## 现场快照：把 LevelOcclusion 的账本翻出来逐条看。
func _snapshot() -> Dictionary:
	var out := {"r1": 0, "r2": 0, "r3": 0, "n": 0, "ghost": 0, "noghost": 0,
		"busy": 0, "slots": 0, "ext_max": 0.0, "ext_med": 0.0,
		"fresh": 0, "stale": 0, "top": []}
	if _occ == null:
		return out
	var hidden: Dictionary = _occ.get("_hidden")
	var states: Dictionary = _occ.get("_states")
	var extents: Array = _occ.get("_extents")
	var boxes: Array = _occ.get("_boxes")
	var slots: Array = _occ.get("_slots")
	var vfrom: Vector3 = _occ.get("_from")
	var vto: Vector3 = _occ.get("_to")
	out["slots"] = slots.size()
	for s in slots:
		if bool((s as Dictionary)["busy"]):
			out["busy"] += 1
	var exts: Array = []
	var lines: Array = []
	var rule_name := {1: "视线", 2: "外壳", 3: "头顶"}
	for raw in hidden:
		var code := int(raw)
		var rule := int(hidden[code])
		out["r%d" % rule] += 1
		out["n"] += 1
		var slot := -1
		if states.has(code):
			slot = int((states[code] as Dictionary)["slot"])
		if slot >= 0:
			out["ghost"] += 1
		else:
			out["noghost"] += 1
		var gi := int(code / 1048576)
		var idx := code % 1048576
		var ext := 0.0
		if gi < extents.size():
			ext = (extents[gi] as PackedFloat32Array)[idx]
		exts.append(ext)
		out["ext_max"] = maxf(out["ext_max"], ext)
		# 复检：不带 margin 再算一次线段，看它到底压不压在线上
		var fresh := false
		if gi < boxes.size():
			var f := boxes[gi] as PackedFloat32Array
			var at := idx * 6
			fresh = _seg_raw(vfrom, vto, f[at], f[at + 1], f[at + 2],
				f[at + 3], f[at + 4], f[at + 5])
		if fresh:
			out["fresh"] += 1
		else:
			out["stale"] += 1
		lines.append("%s 尺寸=%.1fm 幽灵=%s 压线=%s" % [
			rule_name.get(rule, str(rule)), ext,
			("槽%d" % slot) if slot >= 0 else "无(消失)", "是" if fresh else "否"])
	exts.sort()
	out["ext_med"] = exts[exts.size() / 2] if exts.size() > 0 else 0.0
	lines.sort()
	for i in range(mini(lines.size(), PRINT_MAX)):
		out["top"].append(lines[i])
	return out


## 不带任何 margin 的线段 / AABB 相交（同 _segment_hits 的 slab 法）
func _seg_raw(from: Vector3, to: Vector3, minx: float, miny: float, minz: float,
		maxx: float, maxy: float, maxz: float) -> bool:
	var t0 := 0.0
	var t1 := 1.0
	var d := to - from
	if absf(d.x) < 1e-8:
		if from.x < minx or from.x > maxx:
			return false
	else:
		var ax := (minx - from.x) / d.x
		var bx := (maxx - from.x) / d.x
		if ax > bx:
			var sx := ax
			ax = bx
			bx = sx
		t0 = maxf(t0, ax)
		t1 = minf(t1, bx)
		if t0 > t1:
			return false
	if absf(d.y) < 1e-8:
		if from.y < miny or from.y > maxy:
			return false
	else:
		var ay := (miny - from.y) / d.y
		var by := (maxy - from.y) / d.y
		if ay > by:
			var sy := ay
			ay = by
			by = sy
		t0 = maxf(t0, ay)
		t1 = minf(t1, by)
		if t0 > t1:
			return false
	if absf(d.z) < 1e-8:
		if from.z < minz or from.z > maxz:
			return false
	else:
		var az := (minz - from.z) / d.z
		var bz := (maxz - from.z) / d.z
		if az > bz:
			var sz := az
			az = bz
			bz = sz
		t0 = maxf(t0, az)
		t1 = minf(t1, bz)
		if t0 > t1:
			return false
	return true


func _fmt_v(v: Vector3) -> String:
	return "(%.1f,%.1f,%.1f)" % [v.x, v.y, v.z]


func _fmt_spots(arr: Array) -> String:
	var out: Array = []
	for cd in arr:
		out.append("%s/%s" % [_fmt_v(cd["c"]), cd["mesh"]])
	return ",".join(out)


func _finish() -> void:
	print("[probe] 完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await get_tree().process_frame
