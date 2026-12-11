extends SceneTree
## 可行走地图探针：拿烘焙好的碰撞层，按格子试"人能不能站在这里"，再做一次连通洪水填充。
##
## 症状排查：看得见的墙却走得过去 = 那一格既没被静态体挡住，又从屋外连到了屋里。
## 这里直接用和角色同尺寸的胶囊去问物理空间，比按实例名猜准得多。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_walkmap.gd
## 环境变量：
##   WM_X0 WM_Z0 WM_X1 WM_Z1 区域（世界坐标，米）
##   WM_STEP 格距（默认 0.5）
##   WM_TAG 输出文件名后缀
## 输出到 res://_walkmap.txt 与控制台 ASCII 图

const COLLISION := "res://games/duckov/scenes/world_collision.scn"
const REPORT := "res://_walkmap.txt"

## 胶囊按角色体形来：半径 0.35、柱高 1.4，站立时中心离地 1.05
const CAP_R := 0.35
const CAP_H := 1.4
const CAP_CY := 0.85
## 探地射线最高点：压在屋檐底下（屋檐 ~2.9 m），否则会先命中屋顶，
## 测出来的"屋内"其实是站在屋顶上
const FLOOR_RAY_TOP := 2.4
## 固定人高，理由同上
const STAND_Y := 1.0

var _frame := 0


func _envf(name: String, dflt: float) -> float:
	var raw := OS.get_environment(name)
	if raw.is_empty():
		return dflt
	return float(raw)


func _initialize() -> void:
	root.add_child((load(COLLISION) as PackedScene).instantiate())
	print("[walkmap] 碰撞层已加载")


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	var st := root.get_world_3d().direct_space_state
	if st == null:
		push_error("[walkmap] 拿不到 physical space state")
		quit(1)
		return true
	_run(st)
	quit(0)
	return true


func _floor_y(st: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, _envf("WM_RAY_TOP", FLOOR_RAY_TOP), z), Vector3(x, -12.0, z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


func _blocked(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var shape := CapsuleShape3D.new()
	shape.radius = CAP_R
	shape.height = CAP_H
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	var hits := st.intersect_shape(q, 1)
	return not hits.is_empty()


func _run(st: PhysicsDirectSpaceState3D) -> void:
	var x0 := _envf("WM_X0", 238.0)
	var z0 := _envf("WM_Z0", -540.0)
	var x1 := _envf("WM_X1", 272.0)
	var z1 := _envf("WM_Z1", -516.0)
	var step := _envf("WM_STEP", 0.5)
	var nx := int(round((x1 - x0) / step))
	var nz := int(round((z1 - z0) / step))
	print("[walkmap] 区域 x[%.1f..%.1f] z[%.1f..%.1f] 格距 %.2f -> %dx%d" % [x0, x1, z0, z1, step, nx, nz])

	var free := []
	var floors := []
	free.resize(nx * nz)
	floors.resize(nx * nz)
	for iz in range(nz):
		for ix in range(nx):
			var x := x0 + (float(ix) + 0.5) * step
			var z := z0 + (float(iz) + 0.5) * step
			floors[iz * nx + ix] = 0.0
			free[iz * nx + ix] = not _blocked(st, Vector3(x, STAND_Y, z))

	# 洪水填充：从区域边缘的空格出发
	var seen := []
	seen.resize(nx * nz)
	var queue: Array[int] = []
	for iz in range(nz):
		for ix in range(nx):
			if (ix == 0 or iz == 0 or ix == nx - 1 or iz == nz - 1) and free[iz * nx + ix]:
				queue.append(iz * nx + ix)
				seen[iz * nx + ix] = true
	while not queue.is_empty():
		var cur: int = queue.pop_back()
		var cx: int = cur % nx
		var cz: int = cur / nx
		for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var ax: int = cx + (d as Array)[0] as int
			var az: int = cz + (d as Array)[1] as int
			if ax < 0 or az < 0 or ax >= nx or az >= nz:
				continue
			var k2: int = az * nx + ax
			if seen[k2] or not free[k2]:
				continue
			# 跨 1.2 m 以上的高差不算连通（跳台 / 落差）
			if absf((floors[k2] as float) - (floors[cur] as float)) > 1.2:
				continue
			seen[k2] = true
			queue.append(k2)

	var lines := PackedStringArray()
	for iz in range(nz):
		var row := ""
		for ix in range(nx):
			var k: int = iz * nx + ix
			if not free[k]:
				row += "#"
			elif seen[k]:
				row += "."
			else:
				row += "o"      # 站得下但从外面走不到 = 屋内封闭空间
		lines.append("%5.1f %s" % [z0 + (float(iz) + 0.5) * step, row])
	for l in lines:
		print(l)

	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f != null:
		f.store_line("%.3f %.3f %.3f %.3f %.3f" % [x0, z0, x1, z1, step])
		for iz in range(nz):
			var row := ""
			for ix in range(nx):
				var k: int = iz * nx + ix
				row += "#" if not free[k] else ("." if seen[k] else "o")
			f.store_line("%.2f|%s" % [z0 + (float(iz) + 0.5) * step, row])
		f.flush()
	print("[walkmap] 报告 -> %s" % REPORT)
