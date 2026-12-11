extends SceneTree
## 拼接世界验收：跑真实 main 场景，先确认角色在原 desert 出生点还能正常落地（零回归），
## 再把角色搬到 farm 那张图的落地点，看它站不站得住、有没有掉进虚空、地形接不接得上。
## 用法：godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_farm_tp_test.gd
const MAIN := "res://games/duckov/scenes/main.tscn"

var _frame := 0
var _state := 0
var _state_frame := 0
var _main: Node = null
var _player: Player = null
var _ok := true
var _desert_y := 0.0
var _farm_spawn := Vector3.ZERO


func _check(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_ok = false
	print("[farm_tp] %s %s | %s" % ["PASS" if ok else "FAIL", name, detail])


func _go(s: int) -> void:
	_state = s
	_state_frame = _frame


func _held() -> int:
	return _frame - _state_frame


func _initialize() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	root.add_child(_main)
	print("[farm_tp] main 已实例化")


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame > 2400:
		_check("整体没超时", false, "state=%d" % _state)
		_finish()
		return true
	match _state:
		0:
			_player = _main.get_node_or_null("Player") as Player
			if _player == null:
				return false
			_main.set_process(false)
			_go(1)
		1:
			if _held() < 90 and not _player.is_on_floor():
				return false
			_desert_y = _player.global_position.y
			var want: Vector3 = _player.get_spawn()
			_check("desert 出生点 XZ 仍是 (220, -620)",
				Vector2(want.x, want.z).distance_to(Vector2(220.0, -620.0)) < 0.5,
				"spawn=%s" % want)
			_check("desert 角色站得住", _player.is_on_floor(), "y=%.3f" % _desert_y)
			_go(2)
		2:
			var col := _main.get_node_or_null("LevelCollision")
			var extra: Array = []
			if col != null and "extra_spawns" in col:
				extra = col.extra_spawns
			_check("碰撞层带上了 farm 落地点", extra.size() >= 1, "extra_spawns=%s" % str(extra))
			if extra.is_empty():
				_finish()
				return true
			_farm_spawn = extra[0] as Vector3
			_player.global_position = _farm_spawn + Vector3(0.0, 2.5, 0.0)
			_go(3)
		3:
			if _held() < 150 and not _player.is_on_floor():
				return false
			var p := _player.global_position
			_check("farm 落地点角色站得住", _player.is_on_floor(), "y=%.3f" % p.y)
			_check("farm 没掉进虚空", p.y > -5.0 and is_finite(p.y), "y=%.3f" % p.y)
			_check("farm 落地高度接近烘焙值 5.55", absf(p.y - _farm_spawn.y) < 2.0,
				"y=%.3f want≈%.3f" % [p.y, _farm_spawn.y])
			_check("farm 落点在 farm 那一侧", p.x > 1200.0, "x=%.1f" % p.x)
			_probe_west(p)
			_probe_grid(p.z)
			_probe_route(_farm_spawn, _player.get_spawn())
			_finish()
			return true
	return false


## 竖直往下连打几条射线，把这一列上的面全列出来（排除角色自己），返回 [{y, collider}]
func _stack(st: PhysicsDirectSpaceState3D, x: float, z: float) -> Array:
	var out: Array = []
	var excl: Array[RID] = []
	if _player != null:
		excl.append(_player.get_rid())
	var top := 40.0
	for _i in 40:
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, top, z), Vector3(x, -20.0, z))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.exclude = excl
		var hit := st.intersect_ray(q)
		if hit.is_empty():
			break
		var hy: float = (hit["position"] as Vector3).y
		out.append({"y": hy, "who": hit["collider"]})
		top = hy - 0.05
	return out


## 返回这一列地形面的高度，没有就 NaN
func _terrain_y(st: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var tn := _main.get_node_or_null("Terrain")
	for h in _stack(st, x, z):
		if (h["who"] as Node) == tn or (h["who"] as Node).is_class("StaticBody3D") \
				and (h["who"] as Node).get_parent() == tn:
			return h["y"] as float
	return NAN


## 从 farm 落地点往西一路采到接缝外，看地形是不是连续、有没有挡路的墙
func _probe_west(p: Vector3) -> void:
	var st := root.get_world_3d().direct_space_state
	if st == null:
		_check("拿得到物理空间", false, "")
		return
	var stack := _stack(st, p.x, p.z)
	print("[farm_tp] 落点竖直剖面 x=%.1f z=%.1f（角色 y=%.3f）" % [p.x, p.z, p.y])
	for i in stack.size():
		var h: Dictionary = stack[i]
		print("[farm_tp]   #%d y=%.3f  %s" % [i, h["y"], str((h["who"] as Node).get_path())])
	_probe_roof(st, p)
	var z := p.z
	var gaps := 0
	var walls := 0
	var worst := 0.0
	var prev := NAN
	var xs := []
	var x := p.x
	while x > 1150.0:
		xs.append(x)
		x -= 10.0
	xs.append(1150.0)
	var prof := PackedStringArray()
	var prevx := 0.0
	for sx in xs:
		var ty := _terrain_y(st, sx, z)
		if is_nan(ty):
			gaps += 1
			print("[farm_tp]   这一列没探到地形 x=%.1f" % sx)
			prev = NAN
			continue
		if not is_nan(prev) and absf(ty - prev) > 3.0:
			prof.append("x %.0f->%.0f : %.2f -> %.2f" % [prevx, sx, prev, ty])
		if not is_nan(prev):
			worst = maxf(worst, absf(ty - prev))
		prev = ty
		prevx = sx
		# 站起来那一格有没有被挡住
		if _blocked_at(st, Vector3(sx, ty + 1.0, z)):
			walls += 1
	print("[farm_tp] 西向采样 %d 点 x[1150..%.0f] z=%.1f" % [xs.size(), p.x, z])
	for l in prof:
		print("[farm_tp]   落差>3m ", l)
	_check("西向基本一路都有地形", gaps <= 5, "没探到地形的列 %d/%d" % [gaps, xs.size()])
	_check("西向相邻 10 m 地形坡度不超过 45 度", worst <= 10.0,
			"最大邻点落差 %.2f m / 10 m（约 %.0f 度）" % [worst, rad_to_deg(atan(worst / 10.0))])
	print("[farm_tp] 西向被挡住的采样点 %d（农庄自身建筑也会算，仅作参考）" % walls)


## farm 落点踩在屋顶上，量一下这块屋顶够不够大、下得来下不来
func _probe_roof(st: PhysicsDirectSpaceState3D, p: Vector3) -> void:
	var same := 0
	var total := 0
	for dx in [-4.0, -2.0, 0.0, 2.0, 4.0]:
		for dz in [-4.0, 0.0, 4.0]:
			total += 1
			var s := _stack(st, p.x + dx, p.z + dz)
			if s.is_empty():
				continue
			if absf((s[0]["y"] as float) - p.y) < 0.6:
				same += 1
	print("[farm_tp] 落点周围 ±4 m 共 %d 点，%d 点与落点同高（屋顶大小参考）" % [total, same])
	_check("落点不是孤零零一个点", same >= 4, "同高点 %d/%d" % [same, total])


func _blocked_at(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.4
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	return not st.intersect_shape(q, 1).is_empty()


## 直接读烘焙出来的高度场，沿 farm 落点所在的那一行从东往西扫回 desert，
## 这是地形连续性的权威判据，跟物理射线的结果互相印证
func _probe_grid(z: float) -> void:
	var data = load("res://games/duckov/data/terrain_height_world.res")
	if data == null:
		_check("读得到世界高度场", false, "")
		return
	var nx: int = data.width
	var nz: int = data.depth
	var h: PackedFloat32Array = data.heights
	var cell: float = data.cell_size
	var rect: Rect2 = data.world_rect
	print("[farm_tp] 高度场 %dx%d 格距 %.1f 覆盖 %s" % [nx, nz, cell, str(rect)])
	var j: int = clampi(int((z - rect.position.y) / cell), 0, nz - 1)
	var i0: int = clampi(int((1150.0 - rect.position.x) / cell), 0, nx - 1)
	var i1: int = clampi(int((2140.0 - rect.position.x) / cell), 0, nx - 1)
	var nan := 0
	var worst := 0.0
	var worst_x := 0.0
	var prev := NAN
	var n := 0
	for i in range(i0, i1 + 1):
		n += 1
		var y: float = h[i + j * nx]
		if not is_finite(y):
			nan += 1
			prev = NAN
			continue
		if not is_nan(prev) and absf(y - prev) > worst:
			worst = absf(y - prev)
			worst_x = rect.position.x + float(i) * cell
		prev = y
	print("[farm_tp] 沿 z=%.1f 扫 %d 格（x %.0f..%.0f，格距 %.1f m）" % [
		z, n, rect.position.x + float(i0) * cell, rect.position.x + float(i1) * cell, cell])
	print("[farm_tp]   这一行最大相邻落差 %.2f m @ x≈%.0f（NaN 格 %d）" % [worst, worst_x, nan])
	_check("这一行高度场没有空洞", nan == 0, "NaN 格 %d" % nan)
	_compare_steps()


## 台阶陡不陡，拿旧的单图 desert 当基准比：拼接不该让地形变得更碎
func _compare_steps() -> void:
	var ratio := func(path: String) -> float:
		var d = load(path)
		if d == null:
			return NAN
		var w: int = d.width
		var dp: int = d.depth
		var hs: PackedFloat32Array = d.heights
		var bad := 0
		var tot := 0
		for j in dp:
			for i in w:
				var c: float = hs[i + j * w]
				if not is_finite(c):
					continue
				for dd in [Vector2i(1, 0), Vector2i(0, 1)]:
					var ai: int = i + dd.x
					var aj: int = j + dd.y
					if ai >= w or aj >= dp:
						continue
					var nb: float = hs[ai + aj * w]
					if not is_finite(nb):
						continue
					tot += 1
					if absf(nb - c) > 1.5:
						bad += 1
		return 100.0 * float(bad) / float(tot)
	var r_old: float = ratio.call("res://games/duckov/data/terrain_height.res")
	var r_new: float = ratio.call("res://games/duckov/data/terrain_height_world.res")
	print("[farm_tp] 相邻格落差 >1.5 m 的边占比：旧 %.3f%%  新 %.3f%%" % [r_old, r_new])
	_check("拼接后地形没有比原来更碎", r_new <= r_old * 1.2,
		"新 %.3f%% vs 旧 %.3f%%" % [r_new, r_old])


## 在高度场上从 farm 落点往 desert 出生点做一次真正的寻路：
## 往上最多迈 STEP（player.gd STEP_HEIGHT=0.7），往下随便跳。走通了才叫"拼起来了"
func _probe_route(from: Vector3, to: Vector3) -> void:
	var data = load("res://games/duckov/data/terrain_height_world.res")
	if data == null:
		_check("读得到世界高度场", false, "")
		return
	var nx: int = data.width
	var h: PackedFloat32Array = data.heights
	var cell: float = data.cell_size
	var rect: Rect2 = data.world_rect
	var step := 0.7

	var si: int = clampi(int((from.x - rect.position.x) / cell), 0, nx - 1)
	var sj: int = clampi(int((from.z - rect.position.y) / cell), 0, data.depth - 1)
	var gi: int = clampi(int((to.x - rect.position.x) / cell), 0, nx - 1)
	var gj: int = clampi(int((to.z - rect.position.y) / cell), 0, data.depth - 1)
	var prev := PackedInt32Array()
	prev.resize(nx * data.depth)
	prev.fill(-1)
	var start: int = si + sj * nx
	var goal: int = gi + gj * nx
	prev[start] = start
	var queue := PackedInt32Array()
	queue.append(start)
	var head := 0
	var found := false
	while head < queue.size():
		var k: int = queue[head]
		head += 1
		if k == goal:
			found = true
			break
		var ci: int = k % nx
		var cj: int = k / nx
		var hc: float = h[k]
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ai: int = ci + d.x
			var aj: int = cj + d.y
			if ai < 0 or aj < 0 or ai >= nx or aj >= data.depth:
				continue
			var k2: int = ai + aj * nx
			if prev[k2] != -1:
				continue
			if h[k2] > hc + step:
				continue
			prev[k2] = k
			queue.append(k2)
	if not found:
		_check("farm -> desert 在地形上走得通", false,
			"从 (%d,%d) 到 (%d,%d) 没找到路" % [si, sj, gi, gj])
		return
	# 回溯，量一下这一路最长要爬多高、一共多长
	var climb := 0.0
	var steps := 0
	var cur: int = goal
	while cur != start:
		var p: int = prev[cur]
		climb = maxf(climb, h[cur] - h[p])
		cur = p
		steps += 1
	_check("farm -> desert 在地形上走得通", true,
		"%d 格 = %.0f m，单步最多爬 %.2f m" % [steps, float(steps) * cell, climb])


func _finish() -> void:
	print("[farm_tp] result: ", "PASS" if _ok else "FAIL")
	quit(0 if _ok else 1)
