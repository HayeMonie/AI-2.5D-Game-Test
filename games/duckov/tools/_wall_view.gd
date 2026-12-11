extends SceneTree
## 机位偏航的量化体检：统计角色周围墙体在屏幕上"实际摊开多少面积"。
## 俯视机位 yaw=0 时视线正对 -Z，法线朝 ±X 的那类墙（南北向墙）被看成一条线，
## 面积接近 0，画面里就只剩"正对着的那一面墙"；yaw 转开之后两类墙同时有面积。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_wall_view.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
const SPOTS := [
	Vector3(227.7, 0.0, -451.6),
	Vector3(603.2, 0.0, -458.0),
	Vector3(484.5, 0.0, -650.0),
]
const PITCH := -62.0
const DIST := 19.0
const RADIUS := 45.0


func _initialize() -> void:
	var ps := load(LEVEL) as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	var walls: Array = []
	for b in _all(inst):
		if not (b is MeshInstance3D):
			continue
		var mi := b as MeshInstance3D
		if mi.mesh == null:
			continue
		var ab: AABB = _world_xf(mi) * mi.mesh.get_aabb()
		var thin := minf(ab.size.x, ab.size.z)
		if thin > 0.8 or ab.size.y < 1.2:
			continue
		walls.append(ab)
	print("[wallview] 片墙（薄且够高）%d 片" % walls.size())
	for sp in SPOTS:
		_report(sp, walls)
	_scan_doors(walls)
	quit(0)


## 拿门洞报告里的点当候选：那些位置两侧都有落脚面，站得住、旁边必有建筑
func _scan_doors(walls: Array) -> void:
	var f := FileAccess.open("res://_bake_doors.txt", FileAccess.READ)
	if f == null:
		return
	var best: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		var parts := line.split("|")
		if parts.size() < 7 or parts[0] != "KEEP":
			continue
		var pp := (parts[2] as String).split(",")
		var ss := (parts[3] as String).split(",")
		var box := AABB(Vector3(float(pp[0]), float(pp[1]), float(pp[2])),
			Vector3(float(ss[0]), float(ss[1]), float(ss[2])))
		var sp := Vector3(box.get_center().x, 0.0, box.get_center().z)
		var m := _measure(sp, walls, 0.0)
		var m30 := _measure(sp, walls, 30.0)
		if m.y > 40.0 and m30.x > 25.0:
			best.append({"p": sp, "s": minf(m.y, m30.x * 1.6), "z": m.y, "x": m30.x,
				"n": parts[1]})
	f.close()
	best.sort_custom(func(a, b): return (a["s"] as float) > (b["s"] as float))
	for e in best.slice(0, mini(8, best.size())):
		var p: Vector3 = e["p"] as Vector3
		print("[wallview] 候选点 (%.0f, %.0f) %-30s 东西向 %.0f m²  南北向@yaw30 %.0f m²" % [
			p.x, p.z, e["n"] as String, e["z"] as float, e["x"] as float])


## 自己沿 parent 链累乘：SceneTree 脚本里还没跑过帧，global_transform 不一定就绪。
func _world_xf(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = n
	while cur != null:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _report(sp: Vector3, walls: Array) -> void:
	for yaw in [0.0, 30.0]:
		var m := _measure(sp, walls, yaw)
		print("[wallview] 点 (%.0f, %.0f) yaw=%2.0f  东西向墙(法线±Z) %6.0f m²  南北向墙(法线±X) %6.0f m²  圈内墙 %d 片  最近 %.1f m" % [
			sp.x, sp.z, yaw, m.y, m.x, m.z, m.w])


## x = 法线沿 ±X 的墙摊开的面积，y = 法线沿 ±Z 的墙，z = 圈内片数，w = 最近距离
func _measure(sp: Vector3, walls: Array, yaw: float) -> Vector4:
	var cam := _cam_pos(sp, yaw)
	var fwd := (sp - cam)
	fwd.y = 0.0
	fwd = fwd.normalized()
	var ax := 0.0
	var az := 0.0
	var n_near := 0
	var near_d := 9999.0
	for ab in walls:
		var a: AABB = ab as AABB
		var d := Vector2(a.get_center().x - sp.x, a.get_center().z - sp.z).length()
		if d < near_d:
			near_d = d
		if d > RADIUS:
			continue
		n_near += 1
		if a.size.x <= a.size.z:
			var n := Vector3(1.0, 0.0, 0.0)
			if cam.x < a.position.x:
				n = Vector3(-1.0, 0.0, 0.0)
			ax += absf(n.dot(fwd)) * (a.size.y * a.size.z)
		else:
			var n2 := Vector3(0.0, 0.0, 1.0)
			if cam.z < a.position.z:
				n2 = Vector3(0.0, 0.0, -1.0)
			az += absf(n2.dot(fwd)) * (a.size.y * a.size.x)
	return Vector4(ax, az, float(n_near), near_d)


func _cam_pos(sp: Vector3, yaw_deg: float) -> Vector3:
	var pitch := deg_to_rad(PITCH)
	var yaw := deg_to_rad(yaw_deg)
	var horiz := cos(-pitch) * DIST
	return sp + Vector3(sin(yaw) * horiz, sin(-pitch) * DIST, cos(yaw) * horiz)


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
