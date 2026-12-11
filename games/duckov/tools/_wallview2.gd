extends SceneTree
## 机位体检 v2：把墙按朝向分成两类（法线 ±X / 法线 ±Z），按当前机位的真实投影
## （含俯角与透视、背面按有向面积剔除）算出各占了屏幕多少万像素。
## 判据：yaw=0 时其中一类必然接近 0（被压成一条线），转开之后两类都 > 0。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_wallview2.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
const SPOTS := [
	Vector3(603.0, 0.0, -458.0),
	Vector3(256.0, 0.0, -519.0),
	Vector3(485.0, 0.0, -650.0),
	Vector3(687.0, 0.0, -472.0),
]
const PITCH := -62.0
const DIST := 19.0
const FOV := 35.0
const W := 1280.0
const H := 720.0
const RADIUS := 45.0
const YAWS := [0.0, 30.0, 45.0]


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
		if minf(ab.size.x, ab.size.z) > 0.8 or ab.size.y < 1.2:
			continue
		walls.append(ab)
	print("[wv2] 片状墙 %d 片" % walls.size())
	for sp in SPOTS:
		for yaw in YAWS:
			var m := _measure(sp, walls, yaw)
			var fmt := "[wv2] 点(%.0f,%.0f) yaw=%2.0f  法线±X墙 %7.1f 万px  法线±Z墙 %7.1f 万px  顶面 %7.1f 万px  少/多 %.0f%%"
			print(fmt % [
				sp.x, sp.z, yaw, m.x / 10000.0, m.z / 10000.0, m.y / 10000.0,
				100.0 * minf(m.x, m.z) / maxf(maxf(m.x, m.z), 0.01)])
	quit(0)


## x = 法线 ±X 的墙（南北向墙）屏幕面积，z = 法线 ±Z 的墙（东西向墙），y = 顶面
func _measure(sp: Vector3, walls: Array, yaw_deg: float) -> Vector3:
	var cam := _cam_pos(sp, yaw_deg)
	var focal := (H * 0.5) / tan(deg_to_rad(FOV) * 0.5)
	var ax := 0.0
	var az := 0.0
	var ay := 0.0
	var nx := 0
	var nz := 0
	for ab in walls:
		var a: AABB = ab as AABB
		var c := a.get_center()
		if Vector2(c.x - sp.x, c.z - sp.z).length() > RADIUS:
			continue
		# 四面侧墙 + 顶面：面积 x 正对程度 x 透视系数 = 屏幕上占的像素
		var sides := [
			[Vector3(-1.0, 0.0, 0.0), a.size.y * a.size.z],
			[Vector3(1.0, 0.0, 0.0), a.size.y * a.size.z],
			[Vector3(0.0, 0.0, -1.0), a.size.y * a.size.x],
			[Vector3(0.0, 0.0, 1.0), a.size.y * a.size.x],
		]
		for s in sides:
			var n: Vector3 = s[0]
			var fc := c + n * (absf(n.x) * a.size.x + absf(n.z) * a.size.z) * 0.5
			var to_cam := cam - fc
			if to_cam.dot(n) <= 0.0:
				continue
			var L := to_cam.length()
			if L < 1.0:
				continue
			var v := -to_cam / L
			var px: float = (s[1] as float) * absf(n.dot(v)) * (focal / L) * (focal / L)
			if absf(n.x) > 0.5:
				ax += px
				nx += 1
			else:
				az += px
				nz += 1
		var top := Vector3(0.0, 1.0, 0.0)
		var tc := c + top * a.size.y * 0.5
		var tt := cam - tc
		if tt.y > 0.0 and tt.length() > 1.0:
			ay += (a.size.x * a.size.z) * absf(top.dot(-tt / tt.length())) \
				* (focal / tt.length()) * (focal / tt.length())
	print("[wv2]   参与统计：±X墙 %d 片  ±Z墙 %d 片" % [nx, nz])
	return Vector3(ax, az, ay)


func _cam_pos(sp: Vector3, yaw_deg: float) -> Vector3:
	var pitch := deg_to_rad(PITCH)
	var yaw := deg_to_rad(yaw_deg)
	var horiz := cos(-pitch) * DIST
	return sp + Vector3(sin(yaw) * horiz, sin(-pitch) * DIST, cos(yaw) * horiz)


func _world_xf(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = n
	while cur != null:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
