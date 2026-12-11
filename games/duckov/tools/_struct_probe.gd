extends SceneTree
## 逐个结构性实例问："你这个盒子内部到底有没有静态体？"
## 盒子往里缩 0.15 m，避免贴上邻居也算命中；报告完全没有任何碰
## 撞体（< 15% 采样点有实体）的实例，按离玩家的距离排序。
##
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_struct_probe.gd
##   输入 res://_struct_cands.txt，输出 res://_struct_hollow.txt

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const CANDS := "res://_struct_cands.txt"
const REPORT := "res://_struct_hollow.txt"
const INSET := 0.15
const SAMPLES_X := 3
const SAMPLES_Y := 2
const SAMPLES_Z := 3
const SPHERE_R := 0.25
## 低于这个命中比例就算"这东西压根没有碰撞体"
const HOLLOW_RATIO := 0.15

var _frame := 0


func _initialize() -> void:
	root.add_child((load(COLLISION) as PackedScene).instantiate())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	var st := root.get_world_3d().direct_space_state
	if st == null:
		quit(1)
		return true
	_run(st)
	quit(0)
	return true


func _hits(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var shape := SphereShape3D.new()
	shape.radius = SPHERE_R
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	return not st.intersect_shape(q, 1).is_empty()


func _run(st: PhysicsDirectSpaceState3D) -> void:
	var f := FileAccess.open(CANDS, FileAccess.READ)
	if f == null:
		print("[hollow] 读不到候选文件")
		return
	var out := FileAccess.open(REPORT, FileAccess.WRITE)
	var checked := 0
	var hollow := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var p := line.split("|", false)
		if p.size() < 4:
			continue
		var lo := (p[2] as String).split(",", false)
		var hi := (p[3] as String).split(",", false)
		var a := Vector3(float(lo[0]), float(lo[1]), float(lo[2]))
		var b := Vector3(float(hi[0]), float(hi[1]), float(hi[2]))
		# 只看人高这一段：0.3 ~ 2.1 m
		var y0 := maxf(a.y, 0.3)
		var y1 := minf(b.y, 2.1)
		if y1 - y0 < 0.4:
			continue
		var shrink := Vector3(minf((b.x - a.x) * 0.35, INSET), 0.0, minf((b.z - a.z) * 0.35, INSET))
		var total := 0
		var hit_n := 0
		for ix in range(SAMPLES_X):
			for iy in range(SAMPLES_Y):
				for iz in range(SAMPLES_Z):
					var tx := lerpf(a.x + shrink.x, b.x - shrink.x, float(ix) / float(SAMPLES_X - 1))
					var tz := lerpf(a.z + shrink.z, b.z - shrink.z, float(iz) / float(SAMPLES_Z - 1))
					var ty := lerpf(y0, y1, float(iy) / float(SAMPLES_Y - 1))
					total += 1
					if _hits(st, Vector3(tx, ty, tz)):
						hit_n += 1
		checked += 1
		var ratio: float = float(hit_n) / float(total)
		if ratio <= HOLLOW_RATIO and out != null:
			hollow += 1
			out.store_line("%s|%s|%s|%s|%.2f" % [p[0], p[1], p[2], p[3], ratio])
	f.close()
	if out != null:
		out.flush()
	print("[hollow] 检查 %d 个实例，疑似无碰撞体 %d -> %s" % [checked, hollow, REPORT])
