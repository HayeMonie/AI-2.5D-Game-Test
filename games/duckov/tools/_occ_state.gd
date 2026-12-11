extends Node3D
## 遮挡系统的现场取证：把角色放到"屋子内部"和"屋子外侧靠近处"两个位置，
## 抓出这一帧到底哪些实例被判遮挡、每条规则的编号、实例尺寸、有没有分到
## 幽灵副本、幽灵用的是什么材质；同时把 LevelRender 各组的 material_override
## 打出来，确认材质链是否正常。最后各存一张截图。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_occ_state.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 150
const SETTLE := 120
## 只挑实例密集区（城镇）里的屋子，别扎到空地或者原点那堆东西里
const PRINT_MAX := 24
const DENSITY_CELL := 40.0

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _occ: Node = null
var _lr: Node = null
var _spots: Array = []
var _hot_boxes: Array = []
var _step := 0
var _busy := false
var _done := false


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
		_terrain = _game.get_node("Terrain") as Node
		_occ = _game.get_node("LevelOcclusion") as Node
		_lr = _game.get_node_or_null("LevelRender")
		_dump_groups()
		var hot := _hot_cells()
		print("[occstate] 最密的几块 40m 网格: %s" % hot)
		_spots = _pick_spots()
		print("[occstate] 候选点=%d" % _spots.size())
	_run_step()


## LevelRender 各组：实例数 / 网格最大边 / 材质覆盖
func _dump_groups() -> void:
	if _lr == null:
		print("[occstate] 没有 LevelRender")
		return
	var n := 0
	var with_mat := 0
	var over6 := 0
	var total := 0
	for child in _lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		n += 1
		total += mm.instance_count
		if mmi.material_override != null:
			with_mat += 1
		if n <= 6:
			var la := mm.mesh.get_aabb()
			print("[occstate] 组%d 名=%s 实例=%d 网格AABB=%s 材质=%s" % [
				n, mmi.name, mm.instance_count, str(la.size),
				"空" if mmi.material_override == null else mmi.material_override.resource_path.get_file()])
		var la2 := mm.mesh.get_aabb()
		var hl := la2.size * 0.5
		for i in range(mm.instance_count):
			var t := mm.get_instance_transform(i)
			var half := t.basis.x.abs() * hl.x + t.basis.y.abs() * hl.y + t.basis.z.abs() * hl.z
			var e := maxf(half.x, maxf(half.y, half.z)) * 2.0
			if e > 6.0:
				over6 += 1
	print("[occstate] 组数=%d 实例总数=%d 有材质覆盖的组=%d 尺寸>6m的实例=%d" % [
		n, total, with_mat, over6])


## 按 40 m 网格统计实例密度，返回最密的前 6 块中心
func _hot_cells() -> String:
	var tally: Dictionary = {}
	var boxes: Array = []
	if _lr != null:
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
				var key := "%d_%d" % [floori(c.x / DENSITY_CELL), floori(c.z / DENSITY_CELL)]
				tally[key] = int(tally.get(key, 0)) + 1
				boxes.append({"c": c, "half": half})
	var arr: Array = []
	for k in tally:
		arr.append({"key": k, "n": int(tally[k])})
	arr.sort_custom(func(a, b): return int(a["n"]) > int(b["n"]))
	var out: Array = []
	for i in range(mini(arr.size(), 6)):
		var kk: String = arr[i]["key"]
		var parts := kk.split("_")
		out.append("(%d,%d)=%d" % [int(str(parts[0])) * 40, int(str(parts[1])) * 40, int(arr[i]["n"])])
	_hot_boxes = boxes
	return ",".join(out)


## 挑三个"房间尺寸大盒"：盒高 >= 2.2 m、最大边 <= 20 m。
func _pick_spots() -> Array:
	var out: Array = []
	if _lr == null:
		return out
	var seen: Dictionary = {}
	# 先定一个"城镇中心"：实例最密的那块网格的中心
	var home := Vector2.ZERO
	var best := 0
	var tally2: Dictionary = {}
	for b in _hot_boxes:
		var c: Vector3 = b["c"]
		var k := "%d_%d" % [floori(c.x / DENSITY_CELL), floori(c.z / DENSITY_CELL)]
		tally2[k] = int(tally2.get(k, 0)) + 1
	for k2 in tally2:
		if int(tally2[k2]) > best:
			best = int(tally2[k2])
			var k2s := String(k2)
			var pp := k2s.split("_")
			home = Vector2((float(str(pp[0])) + 0.5) * DENSITY_CELL,
				(float(str(pp[1])) + 0.5) * DENSITY_CELL)
	print("[occstate] 城镇中心≈(%.0f,%.0f) 那一格有 %d 个实例" % [home.x, home.y, best])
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
			var mn := minf(sz.x, minf(sz.y, sz.z))
			var mx := maxf(sz.x, maxf(sz.y, sz.z))
			if mn < 1.6 or mx > 20.0 or sz.y < 2.0:
				continue
			if Vector2(c.x, c.z).distance_to(home) > 160.0:
				continue
			var key := "%d_%d" % [floori(c.x / 25.0), floori(c.z / 25.0)]
			if seen.has(key):
				continue
			seen[key] = true
			out.append({"center": c, "half": half, "size": sz})
			if out.size() >= 2:
				return out
	return out


func _run_step() -> void:
	_busy = true
	var sp: Dictionary = _spots[_step / 2] if _spots.size() > 0 else {}
	if sp.is_empty():
		_finish()
		return
	var inside := (_step % 2) == 0
	var c: Vector3 = sp["center"]
	var half: Vector3 = sp["half"]
	var target: Vector3
	if inside:
		target = Vector3(c.x, c.y - half.y + 0.9, c.z)
	else:
		# 站在盒子 -Z 那面墙外 3.5 m 处，模拟"角色走近建筑"
		target = Vector3(c.x, c.y - half.y + 0.9, c.z - half.z - 3.5)
	var gy := _terrain.call("height_at", target.x, target.z) as float
	_player.global_position = Vector3(target.x, maxf(target.y, gy + 0.2), target.z)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	var tag := "内" if inside else "外"
	print("[occstate] ==== 第%d个点 角色在%s 位置=(%.1f,%.1f,%.1f) 盒尺寸=%s" % [
		_step / 2, tag, _player.global_position.x, _player.global_position.y,
		_player.global_position.z, str(sp["size"])])
	_dump_state()
	var img := _vp.get_texture().get_image()
	img.save_png("res://games/duckov/tools/_occ_%d_%s.png" % [_step / 2, "in" if inside else "out"])
	_step += 1
	if _step >= _spots.size() * 2:
		_finish()
		return
	_busy = false


## 把 LevelOcclusion 的内部账本翻出来
func _dump_state() -> void:
	if _occ == null:
		print("[occstate] 没有 LevelOcclusion")
		return
	var hidden: Dictionary = _occ.get("_hidden") as Dictionary
	var states: Dictionary = _occ.get("_states") as Dictionary
	var slots: Array = _occ.get("_slots") as Array
	var extents: Array = _occ.get("_extents") as Array
	var meshes: Array = _occ.get("_meshes") as Array
	var vfrom: Vector3 = _occ.get("_from") as Vector3
	var vto: Vector3 = _occ.get("_to") as Vector3
	var rule_name := {1: "视线", 2: "外壳", 3: "头顶"}
	var no_ghost := 0
	var busy_slots := 0
	for s in slots:
		if bool((s as Dictionary)["busy"]):
			busy_slots += 1
	var rule_count := {1: 0, 2: 0, 3: 0}
	var ext_max := 0.0
	var ghosted := 0
	var lines: Array = []
	for raw in hidden:
		var code := int(raw)
		var rule := int(hidden[code])
		rule_count[rule] = int(rule_count[rule]) + 1
		var gi := int(code / 1048576)
		var idx := code % 1048576
		var ext := 0.0
		if gi < extents.size():
			ext = (extents[gi] as PackedFloat32Array)[idx]
		ext_max = maxf(ext_max, ext)
		var slot := -1
		var alpha := -1.0
		if states.has(code):
			var st: Dictionary = states[code]
			slot = int(st["slot"])
			alpha = float(st["alpha"])
		if slot < 0:
			no_ghost += 1
		else:
			ghosted += 1
		var mname := ""
		if gi < meshes.size():
			var mm := meshes[gi] as MultiMesh
			if mm != null and mm.mesh != null:
				mname = mm.mesh.resource_path.get_file()
		lines.append("    %s 尺寸=%.1fm 幽灵=%s alpha=%.2f 网格=%s" % [
			rule_name.get(rule, str(rule)), ext,
			("槽%d" % slot) if slot >= 0 else "无(直接消失)", alpha, mname])
	lines.sort()
	for i in range(mini(lines.size(), PRINT_MAX)):
		print(lines[i])
	if lines.size() > PRINT_MAX:
		print("    ... 还有 %d 条" % (lines.size() - PRINT_MAX))
	print("[occstate] 视线段 相机=%.1f,%.1f,%.1f 胸口=%.1f,%.1f,%.1f 长度=%.1f" % [
		vfrom.x, vfrom.y, vfrom.z, vto.x, vto.y, vto.z, vfrom.distance_to(vto)])
	print("[occstate] 规则分布 视线=%d 外壳=%d 头顶=%d" % [
		rule_count[1], rule_count[2], rule_count[3]])
	print("[occstate] 遮挡中=%d 有幽灵=%d 没有幽灵副本=%d 占用槽位=%d/%d 最大尺寸=%.1fm" % [
		hidden.size(), ghosted, no_ghost, busy_slots, slots.size(), ext_max])
	var geom := _ghost_materials()
	print("[occstate] 幽灵材质: %s" % geom)


func _ghost_materials() -> String:
	var slots: Array = _occ.get("_slots") as Array
	var out: Array = []
	for s in slots:
		var sd := s as Dictionary
		if not bool(sd["busy"]):
			continue
		var mi := sd["mi"] as MeshInstance3D
		if mi == null:
			continue
		var mo := mi.material_override
		out.append("%s" % ("空" if mo == null else mo.resource_path.get_file() if mo.resource_path != "" else mo.get_class()))
	return "[" + ",".join(out) + "]" if out.size() > 0 else "[]"


func _finish() -> void:
	print("[occstate] 完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await get_tree().process_frame
