extends SceneTree
## HeightMapShape3D 坐标语义探针：造一个 5x7 的高度图，每个格填一个"能反推出
## 它在第几行第几列"的高度值，然后从高空往下打射线，看命中点的 (x,z) 与高度，
## 从而确认：顶点间距是多少、原点在角上还是中心、以及 Jolt 接不接受这种尺寸。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/hmap_probe.gd


func _initialize() -> void:
	var w := 5
	var d := 7
	var data := PackedFloat32Array()
	data.resize(w * d)
	for j in range(d):
		for i in range(w):
			data[i + j * w] = float(i) * 1.0 + float(j) * 0.01
	var sh := HeightMapShape3D.new()
	sh.map_width = w
	sh.map_depth = d
	sh.map_data = data
	print("[hmap] data size=%d" % data.size())
	var space := PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(space, true)
	var b := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_space(b, space)
	PhysicsServer3D.body_add_shape(b, sh.get_rid(), Transform3D.IDENTITY, false)
	var st := PhysicsServer3D.space_get_direct_state(space)
	for z in range(-5, 6):
		var line := ""
		for x in range(-4, 5):
			var q := PhysicsRayQueryParameters3D.new()
			q.from = Vector3(float(x), 50.0, float(z))
			q.to = Vector3(float(x), -50.0, float(z))
			q.collide_with_bodies = true
			var r := st.intersect_ray(q)
			if r.is_empty():
				line += "  .  "
			else:
				line += "%5.2f" % (r["position"] as Vector3).y
		print("[hmap] z=%3d  %s" % [z, line])
	print("[hmap] x 轴从左到右: -4 .. +4")
	# 再试一次"大尺寸 + 缩放"：确认 421x606 这种尺寸 Jolt 收不收
	var big := HeightMapShape3D.new()
	big.map_width = 421
	big.map_depth = 606
	var bd := PackedFloat32Array()
	bd.resize(421 * 606)
	bd.fill(3.0)
	big.map_data = bd
	var b2 := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(b2, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_space(b2, space)
	# 用非等比缩放试探：X/Z 放大 2 倍（格距），Y 保持 1（高度不放大）
	PhysicsServer3D.body_add_shape(b2, big.get_rid(),
		Transform3D(Basis().scaled(Vector3(2.0, 1.0, 2.0)), Vector3(0.0, 0.0, 0.0)), false)
	var q2 := PhysicsRayQueryParameters3D.new()
	q2.from = Vector3(100.0, 50.0, -200.0)
	q2.to = Vector3(100.0, -50.0, -200.0)
	q2.collide_with_bodies = true
	print("[hmap] big(421x606) scaled(2,1,2) ray -> %s" % str(st.intersect_ray(q2)))
	quit(0)
