extends Node3D
## 遮挡故障取证之二：真机位 A/B。
##
## 在"角色真的能走到"的地方取景：先从出生点附近用物理射线扫出带屋顶的立柱
## （头顶 2.3~6 m 内有天花板 = 屋里），再沿三个距离走过去（远处 / 贴墙 / 进屋），
## 每个机位同角度截两张：遮挡开 / 遮挡关。差异体积加上遮挡账本里的数字，就能
## 说明"走近时建筑是不是直接没了"，以及"屋里是不是被刷成了白板"。
##
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1024x640 \
##         res://games/duckov/tools/_occ_play.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1024, 640)
const WARMUP := 150
const SETTLE := 90
const RAY_MASK := 1
## 立柱扫描：出生点周围多少米、每格多远。射线很贵，够找到几个代表点就收工。
const SCAN_RADIUS := 60.0
const SCAN_STEP := 10.0
const SCAN_MAX_COLS := 90
const RAY_TOP := 80.0
const RAY_BOTTOM := -40.0
## 屋里判定：天花板离地多少米算（过高是中庭/过高厂房，过低是桌子）
const CEIL_MIN := 2.3
const CEIL_MAX := 6.0
const MAX_SPOTS := 3

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _terrain: Node = null
var _collision: Node = null
var _occ: Node = null
var _space: PhysicsDirectSpaceState3D = null
var _spots: Array = []
var _queue: Array = []
var _busy := false
var _done := false
var _spawn := Vector3.ZERO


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
		_terrain = _game.get_node_or_null("Terrain")
		_collision = _game.get_node_or_null("LevelCollision")
		_occ = _game.get_node_or_null("LevelOcclusion")
		_space = get_world_3d().direct_space_state
		if _collision != null:
			_spawn = _collision.get("spawn_position") as Vector3
		print("[play] 出生点=%s 角色=%s" % [_fmt_v(_spawn), _fmt_v(_player.global_position)])
		_spots = _find_indoor_spots()
		print("[play] 找到屋里点 %d 个" % _spots.size())
		for sp in _spots:
			_queue.append({"tag": "%d屋内" % int(sp["idx"]), "p": sp["inside"], "indoor": true})
			# 站在"靠着摄像机那一侧"的楼前：锁视角相机在角色的 +X/+Z 上方，
			# 所以往这个方向挪出去，屋子正好夹在相机和角色之间 —— 就是玩家说的
			# "走近建筑"那一刻
			if sp.has("front"):
				_queue.append({"tag": "%d楼前" % int(sp["idx"]), "p": sp["front"], "indoor": false})
			_queue.append({"tag": "%d贴墙" % int(sp["idx"]), "p": sp["near"], "indoor": false})
			_queue.append({"tag": "%d远处" % int(sp["idx"]), "p": sp["far"], "indoor": false})
		# 最后压一脚最密的地方：多层建筑里一整摞楼板可能同时压在视线上，
		# 看淡出预算和"角色轮廓兜底"的配合
		var dense := _densest_cell()
		if dense != Vector3.ZERO:
			_queue.append({"tag": "密集区", "p": dense, "indoor": false})
		# 高个儿建筑：站在它朝向摄像机那一侧 4 m 外，屋子正好夹在相机和角色之间
		for bw in _building_waypoints():
			_queue.append({"tag": bw["tag"], "p": bw["p"], "indoor": false})
	_run()


## 挑两栋像样的楼（高 >= 3 m、水平 >= 6 m），在它们朝向摄像机的一侧取两个机位。
func _building_waypoints() -> Array:
	var out: Array = []
	var home := Vector2(_spawn.x, _spawn.z)
	var cands: Array = []
	var lr := _game.get_node_or_null("LevelRender")
	if lr == null:
		return out
	for child in lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mm := (child as MultiMeshInstance3D).multimesh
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
			if sz.y < 3.0 or maxf(sz.x, sz.z) < 6.0:
				continue
			var d := Vector2(c.x, c.z).distance_to(home)
			if d < 10.0:
				continue
			cands.append({"c": c, "half": half, "d": d})
	cands.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	var cam_dir := Vector2(0.5, 0.866).normalized()
	for i in range(mini(cands.size(), 2)):
		var cd: Dictionary = cands[i]
		var c: Vector3 = cd["c"]
		var half: Vector3 = cd["half"]
		var reach := maxf(half.x, half.z) + 4.0
		out.append({"tag": "楼%d前" % i,
			"p": Vector3(c.x + cam_dir.x * reach, c.y - half.y + 0.9, c.z + cam_dir.y * reach)})
	print("[play] 高楼候选=%d 取前 %d 栋" % [cands.size(), out.size()])
	return out


## 实例最挤的那块 8 m 网格的中心，用来压测淡出预算。
func _densest_cell() -> Vector3:
	var tally: Dictionary = {}
	var lr := _game.get_node_or_null("LevelRender")
	if lr == null:
		return Vector3.ZERO
	for child in lr.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mm := (child as MultiMeshInstance3D).multimesh
		if mm == null or mm.mesh == null:
			continue
		var cl := mm.mesh.get_aabb().get_center()
		for i in range(mm.instance_count):
			var c := mm.get_instance_transform(i) * cl
			var key := "%d_%d" % [floori(c.x / 8.0), floori(c.z / 8.0)]
			tally[key] = int(tally.get(key, 0)) + 1
	var best_key := ""
	var best_n := 0
	for k in tally:
		if int(tally[k]) > best_n:
			best_n = int(tally[k])
			best_key = String(k)
	if best_key == "":
		return Vector3.ZERO
	var parts := best_key.split("_")
	var cx := (float(str(parts[0])) + 0.5) * 8.0
	var cz := (float(str(parts[1])) + 0.5) * 8.0
	print("[play] 最密网格=(%.0f,%.0f) 实例=%d" % [cx, cz, best_n])
	return Vector3(cx, _standing_y(cx, cz), cz)


## 从关卡渲染层里挑"房间尺寸"的构件，把角色放进它肚子中间，再用四面射线确认
## 真的在屋里（不是露天的台子底下）。返回按离出生点由近到远排序的点。
func _find_indoor_spots() -> Array:
	var out: Array = []
	var home := Vector2(_spawn.x, _spawn.z)
	var cands: Array = []
	var lr := _game.get_node_or_null("LevelRender")
	if lr != null:
		for child in lr.get_children():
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
				# 房间尺寸：高 2.4~6 m，水平两轴 3~16 m
				if sz.y < 2.4 or sz.y > 6.0:
					continue
				if minf(sz.x, sz.z) < 3.0 or maxf(sz.x, sz.z) > 16.0:
					continue
				var d := Vector2(c.x, c.z).distance_to(home)
				if d < 8.0 or d > SCAN_RADIUS:
					continue
				cands.append({"c": c, "half": half, "sz": sz, "d": d,
					"mesh": mm.mesh.resource_path.get_file()})
	cands.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	var tried := 0
	for cd in cands:
		tried += 1
		if tried > SCAN_MAX_COLS:
			break
		var c: Vector3 = cd["c"]
		var half: Vector3 = cd["half"]
		var floor_y := c.y - half.y + 0.9
		if not _enclosed(c.x, floor_y + 0.4, c.z):
			continue
		out.append({
			"pos": Vector3(c.x, floor_y, c.z),
			"ceil": c.y + half.y,
			"d": float(cd["d"]),
		})
		if out.size() >= MAX_SPOTS:
			break
	print("[play] 房间构件候选=%d 通过四面封闭测试的=%d" % [cands.size(), out.size()])
	out.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	# 去重：彼此至少隔 20 m
	var chosen: Array = []
	for cd in out:
		var ok := true
		for prev in chosen:
			if Vector2(prev["pos"].x, prev["pos"].z).distance_to(Vector2(cd["pos"].x, cd["pos"].z)) < 20.0:
				ok = false
				break
		if not ok:
			continue
		chosen.append(cd)
		if chosen.size() >= MAX_SPOTS:
			break
	var res: Array = []
	for i in range(chosen.size()):
		var cd: Dictionary = chosen[i]
		var inside: Vector3 = cd["pos"]
		var outward := _exit_direction(inside, float(cd["ceil"]))
		var wall := _march_to_open(inside, outward, float(cd["ceil"]))
		# 相机水平方位：main.tscn 里 yaw=30°，机位在角色的 (sin30, cos30) 方向上
		var cam_dir := Vector2(0.5, 0.866).normalized()
		res.append({
			"idx": i,
			"inside": inside,
			"ceil": cd["ceil"],
			"dir": outward,
			"wall": wall,
			"front": Vector3(inside.x + cam_dir.x * (wall + 4.0), inside.y,
				inside.z + cam_dir.y * (wall + 4.0)),
			"near": Vector3(inside.x + outward.x * (wall + 3.0), inside.y, inside.z + outward.y * (wall + 3.0)),
			"far": Vector3(inside.x + outward.x * (wall + 12.0), inside.y, inside.z + outward.y * (wall + 12.0)),
		})
	for sp in res:
		print("[play] 屋%d 距离出生点=%.0fm 屋内=%s 天花板=%.1f 墙外方向=%s 到开口=%.1fm" % [
			int(sp["idx"]), sp["d"] if sp.has("d") else -1.0, _fmt_v(sp["inside"]),
			float(sp["ceil"]), str(sp["dir"]), float(sp["wall"])])
	return res


## 四面射线都撞到东西 = 这是个封闭的房间。
func _enclosed(x: float, y: float, z: float) -> bool:
	if _space == null:
		return false
	for dir in [Vector3(1.0, 0.0, 0.0), Vector3(-1.0, 0.0, 0.0),
			Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, -1.0)]:
		var from := Vector3(x, y, z)
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * 4.0, RAY_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		if _space.intersect_ray(q).is_empty():
			return false
	return true


## 某一列上的所有水平面（自上而下）。返回 Y 值数组。
func _surfaces(x: float, z: float) -> Array:
	var out: Array = []
	var from_y := RAY_TOP
	for _i in range(8):
		var hit := _ray_down(x, from_y, z)
		if hit.is_empty():
			break
		var hy := (hit["position"] as Vector3).y
		out.append(hy)
		from_y = hy - 0.15
		if from_y <= RAY_BOTTOM:
			break
	return out


func _ray_down(x: float, from_y: float, z: float) -> Dictionary:
	if _space == null:
		return {}
	if from_y <= RAY_BOTTOM:
		return {}
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, from_y, z), Vector3(x, RAY_BOTTOM, z), RAY_MASK)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return _space.intersect_ray(q)


## 在自上而下的表面里找"可以站人、头顶有天花板"的那一层，返回下标。
func _pick_floor(surfs: Array) -> int:
	if surfs.size() < 2:
		return -1
	for i in range(surfs.size() - 1):
		var floor_y := float(surfs[i + 1])
		var ceil_y := float(surfs[i])
		var gap := ceil_y - floor_y
		if gap >= CEIL_MIN and gap <= CEIL_MAX:
			return i + 1
	return -1


## 往外走哪边能出去：四个方向里挑一个最快走不到屋顶的方向。
func _exit_direction(inside: Vector3, ceil_y: float) -> Vector2:
	var best := Vector2(0.0, 1.0)
	var best_d := 1e9
	for dir in [Vector2(0.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, -1.0), Vector2(-1.0, 0.0)]:
		var d := _march_to_open(inside, dir, ceil_y)
		if d < best_d:
			best_d = d
			best = dir
	return best


## 沿一个方向往外挪，直到"这一列不存在这个屋顶"，返回挪出的距离。
func _march_to_open(inside: Vector3, dir: Vector2, ceil_y: float) -> float:
	if ceil_y > 1e8:
		return 6.0
	var band_lo := ceil_y - 0.6
	var band_hi := ceil_y + 0.6
	var d := 2.0
	while d <= 40.0:
		var x := inside.x + dir.x * d
		var z := inside.z + dir.y * d
		var found := false
		for hy in _surfaces(x, z):
			if float(hy) >= band_lo and float(hy) <= band_hi:
				found = true
				break
		if not found:
			return d
		d += 2.0
	return 40.0


func _run() -> void:
	_busy = true
	if _queue.is_empty():
		_finish()
		return
	var wp: Dictionary = _queue.pop_front()
	print("[play] --- 进入机位 %s 队列剩 %d" % [wp["tag"], _queue.size()])
	var p: Vector3 = wp["p"]
	# 屋内就在屋里那一层站着；屋外才落到最上面那个踩得住的面
	if bool(wp["indoor"]):
		_player.global_position = p
	else:
		_player.global_position = Vector3(p.x, _standing_y(p.x, p.z), p.z)
	_player.set("velocity", Vector3.ZERO)
	_cam.set("_smooth_target", _player.global_position)
	_cam.set("_initialized", true)
	await _settle()
	print("[play] ==== %s 角色=%s" % [wp["tag"], _fmt_v(_player.global_position)])
	_dump_state()
	print("[play] --- 落位完成，开始截图")
	var tag_on := "res://games/duckov/tools/_play_%s_on.png" % wp["tag"]
	var img_on := _save(tag_on)
	if _occ != null:
		_occ.set("enabled", false)
		if _occ.has_method("restore_all"):
			_occ.call("restore_all")
	await _settle()
	_dump_state()
	var tag_off := "res://games/duckov/tools/_play_%s_off.png" % wp["tag"]
	var img_off := _save(tag_off)
	if img_on != null and img_off != null:
		# 两张图差多少：差异越大说明遮挡系统动的手脚越多
		print("[play]   画面差异=%.1f%% 变亮=%.1f%% 变暗=%.1f%%" % _diff(img_on, img_off))
		var w := _white(img_on, img_off)
		print("[play]   中央区域纯白占比 遮挡开=%.1f%% 遮挡关=%.1f%%" % [w[0], w[1]])
	if _occ != null:
		_occ.set("enabled", true)
	print("[play] --- 机位 %s 结束" % wp["tag"])
	_busy = false


## 中央区域的"刷白"占比：三通道都超过 0.86 的像素比例。
## 幽灵副本要是没有贴图，就会把画面拍成一片纯白，这个数会明显偏高。
func _white(a: Image, b: Image) -> Array:
	var out := [0.0, 0.0]
	var imgs := [a, b]
	for k in range(2):
		var img: Image = imgs[k]
		var white := 0
		var tot := 0
		var x0 := int(img.get_width() * 0.22)
		var x1 := int(img.get_width() * 0.78)
		var y0 := int(img.get_height() * 0.08)
		var y1 := int(img.get_height() * 0.72)
		for y in range(y0, y1, 3):
			for x in range(x0, x1, 3):
				var c := img.get_pixel(x, y)
				tot += 1
				if c.r > 0.86 and c.g > 0.86 and c.b > 0.86:
					white += 1
		out[k] = 100.0 * float(white) / float(maxf(tot, 1))
	return out


## 站到这一列最上面那个"踩得住"的面上。
func _standing_y(x: float, z: float) -> float:
	var surfs := _surfaces(x, z)
	if surfs.is_empty():
		if _terrain != null and _terrain.has_method("height_at"):
			return (_terrain.call("height_at", x, z) as float) + 0.2
		return 0.2
	return float(surfs[0]) + 0.9


func _save(path: String) -> Image:
	var img := _vp.get_texture().get_image()
	if img == null:
		print("[play]   取不到渲染结果（可能跑在无显示环境里）")
		return null
	img.save_png(path)
	print("[play]   存图 %s" % path.get_file())
	return img


## 两张图的差异：改动像素占比 + 变亮 / 变暗各占多少。
func _diff(a: Image, b: Image) -> Array:
	var changed := 0
	var brighter := 0
	var darker := 0
	var tot := 0
	var x0 := int(a.get_width() * 0.22)
	var x1 := int(a.get_width() * 0.78)
	var y0 := int(a.get_height() * 0.08)
	var y1 := int(a.get_height() * 0.72)
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			tot += 1
			var la := 0.2126 * ca.r + 0.7152 * ca.g + 0.0722 * ca.b
			var lb := 0.2126 * cb.r + 0.7152 * cb.g + 0.0722 * cb.b
			if absf(la - lb) > 0.03:
				changed += 1
				if la > lb:
					brighter += 1
				else:
					darker += 1
	var n := float(maxf(tot, 1))
	return [100.0 * float(changed) / n, 100.0 * float(brighter) / n, 100.0 * float(darker) / n]


## 把 LevelOcclusion 的账本打成一行。
func _dump_state() -> void:
	if _occ == null:
		print("[play]   没有 LevelOcclusion")
		return
	var hidden: Dictionary = _occ.get("_hidden")
	var states: Dictionary = _occ.get("_states")
	var slots: Array = _occ.get("_slots")
	var extents: Array = _occ.get("_extents")
	var rule_count := {1: 0, 2: 0, 3: 0}
	var ghost := 0
	var ext_max := 0.0
	var ext_sum := 0.0
	var white_ghost := 0
	for raw in hidden:
		var code := int(raw)
		var rule := int(hidden[code])
		rule_count[rule] = int(rule_count[rule]) + 1
		var slot := -1
		if states.has(code):
			slot = int((states[code] as Dictionary)["slot"])
		if slot >= 0:
			ghost += 1
		var gi := int(code / 1048576)
		if gi < extents.size():
			var e := (extents[gi] as PackedFloat32Array)[code % 1048576]
			ext_max = maxf(ext_max, e)
			ext_sum += e
	var busy := 0
	for s in slots:
		if bool((s as Dictionary)["busy"]):
			busy += 1
			var mi := (s as Dictionary)["mi"] as MeshInstance3D
			# 幽灵副本有没有带纹理：看材质里有没有贴图采样器
			if mi != null and mi.material_override != null:
				var sm := mi.material_override as ShaderMaterial
				if sm != null:
					white_ghost += 1
	print("[play]   遮挡中=%d 视线=%d 外壳=%d 头顶=%d 有副本=%d 无副本=%d(这些直接消失) 槽位=%d/%d" % [
		hidden.size(), rule_count[1], rule_count[2], rule_count[3],
		ghost, hidden.size() - ghost, busy, slots.size()])
	print("[play]   消失实例尺寸 最大=%.1fm 平均=%.1fm 纯色幽灵数=%d" % [
		ext_max, ext_sum / float(maxf(hidden.size(), 1)), white_ghost])
	if _occ.has_method("blockers_covered"):
		print("[play]   挡路的都淡开了吗=%s" % str(_occ.call("blockers_covered")))


func _fmt_v(v: Vector3) -> String:
	return "(%.1f,%.1f,%.1f)" % [v.x, v.y, v.z]


func _finish() -> void:
	print("[play] 完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await get_tree().process_frame
