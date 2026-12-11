extends Node3D
## BUG.20 回归：地形"视觉高度场 ↔ 物理碰撞"2 cm 对拍。
##
## 只实例化 `scenes/terrain.tscn`，不加载主场景，避免屋顶 / 建筑 / 载具
## 挡住射线造成假偏差。采样点落在高度场的格点（视觉网格顶点）上，
## 逐个和 `HeightMapShape3D` 的命中高度比较。
##
## 用法：
##   godot --headless --path <repo> res://games/duckov/tools/terrain_collision_probe.tscn
## 退出码：0 = 全部通过；1 = 有空洞或偏差 > 2 cm。

const TERRAIN := "res://games/duckov/scenes/terrain.tscn"
const TOL := 0.02
const SAMPLES := 6000
const RAY_TOP := 400.0
const RAY_BOTTOM := -300.0
## BUG.54：补一层 1 m 网格 raycast（出生点周边 160×160 m，161×161 点）。
const GRID_STEP := 1.0
const GRID_HALF := 80.0
const GRID_CENTER := Vector2(220.0, -620.0)

var _terrain: Node3D = null
var _space: PhysicsDirectSpaceState3D = null
var _asserts := 0
var _fails := 0


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[terrain-probe] %s %s %s" % ["OK " if ok else "BAD", title, detail])


func _ready() -> void:
	_terrain = (load(TERRAIN) as PackedScene).instantiate() as Node3D
	add_child(_terrain)
	# 等两帧物理，确保 HeightMapShape3D 已经进入 space。
	await get_tree().physics_frame
	await get_tree().physics_frame
	_space = get_world_3d().direct_space_state
	var data = _terrain.get("data")
	if data == null:
		_check("高度场资源存在", false)
		get_tree().quit(1)
		return
	var width: int = int(data.get("width"))
	var depth: int = int(data.get("depth"))
	var rect: Rect2 = data.get("world_rect")
	var cell: float = float(data.get("cell_size"))
	var heights: PackedFloat32Array = data.get("heights")
	_check("高度场尺寸与采样数一致",
		width > 1 and depth > 1 and heights.size() == width * depth,
		"%dx%d samples=%d cell=%.2f" % [width, depth, heights.size(), cell])

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261106
	var diffs: Array[float] = []
	var holes := 0
	var hole_at: Array[Vector2] = []
	var worst := 0.0
	var worst_at := Vector2.ZERO
	var n := 0
	# 固定覆盖四角 + 边中 + 随机格点。
	var picks: Array[Vector2i] = [
		Vector2i(0, 0), Vector2i(width - 1, 0),
		Vector2i(0, depth - 1), Vector2i(width - 1, depth - 1),
		Vector2i(width / 2, depth / 2),
	]
	for _i in range(SAMPLES):
		picks.append(Vector2i(rng.randi_range(0, width - 1),
			rng.randi_range(0, depth - 1)))
	for ij in picks:
		var i: int = ij.x
		var j: int = ij.y
		var wx: float = rect.position.x + float(i) * cell
		var wz: float = rect.position.y + float(j) * cell
		var expect: float = heights[i + j * width]
		# HeightMapShape3D 的边界是半开的：射线正好落在地图最外一行/列
		# （z = rect.end.y 等）会判 miss。向内缩 1 cm 再打，仍然对拍的是
		# 同一个格点的高度，不是放宽地形本身的容差。
		var rx: float = clampf(wx, rect.position.x + 0.01, rect.end.x - 0.01)
		var rz: float = clampf(wz, rect.position.y + 0.01, rect.end.y - 0.01)
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(rx, RAY_TOP, rz), Vector3(rx, RAY_BOTTOM, rz), 1)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit := _space.intersect_ray(q)
		n += 1
		if hit.is_empty():
			holes += 1
			if hole_at.size() < 8:
				hole_at.append(Vector2(wx, wz))
			continue
		var got: float = (hit["position"] as Vector3).y
		var diff := absf(got - expect)
		diffs.append(diff)
		if diff > worst:
			worst = diff
			worst_at = Vector2(wx, wz)
	var p95 := 0.0
	if not diffs.is_empty():
		var sorted := diffs.duplicate()
		sorted.sort()
		p95 = sorted[mini(int(float(sorted.size()) * 0.95), sorted.size() - 1)]
	_check("采样点都有地形碰撞", holes == 0,
		"%d/%d 空洞 %s" % [holes, n, str(hole_at)])
	_check("碰撞高度与视觉高度场误差 ≤2 cm", worst <= TOL,
		"p95=%.5f max=%.5f @ %s" % [p95, worst, str(worst_at)])
	# 1 m 网格：任意两个 2 m 高度场格点之间的碰撞面也必须贴住插值高度。
	var grid_holes := 0
	var grid_worst := 0.0
	var grid_worst_at := Vector2.ZERO
	var grid_n := 0
	var half := int(round(GRID_HALF / GRID_STEP))
	for gz in range(-half, half + 1):
		for gx in range(-half, half + 1):
			var wx2: float = GRID_CENTER.x + float(gx) * GRID_STEP
			var wz2: float = GRID_CENTER.y + float(gz) * GRID_STEP
			var expect2: float = float(_terrain.call("height_at", wx2, wz2))
			var q2 := PhysicsRayQueryParameters3D.create(
				Vector3(wx2, RAY_TOP, wz2), Vector3(wx2, RAY_BOTTOM, wz2), 1)
			q2.collide_with_bodies = true
			q2.collide_with_areas = false
			var hit2 := _space.intersect_ray(q2)
			grid_n += 1
			if hit2.is_empty():
				grid_holes += 1
				continue
			var got2: float = (hit2["position"] as Vector3).y
			var d2 := absf(got2 - expect2)
			if d2 > grid_worst:
				grid_worst = d2
				grid_worst_at = Vector2(wx2, wz2)
	_check("1 m 网格采样都有地形碰撞", grid_holes == 0,
		"%d 点，空洞 %d" % [grid_n, grid_holes])
	_check("1 m 网格碰撞高度误差 ≤1 cm", grid_worst <= 0.01,
		"max=%.5f @ %s" % [grid_worst, str(grid_worst_at)])
	print("[terrain-probe] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
