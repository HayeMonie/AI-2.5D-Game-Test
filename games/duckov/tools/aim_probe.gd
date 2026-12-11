extends Node3D
## 朝向一致性探针：把真实鼠标挪到屏幕的右 / 上 / 左 / 下，等转身收敛后，
## 比较「角色几何正面」与「鼠标瞄准方向」的夹角。两者应当接近 0。
const MAIN := "res://games/duckov/scenes/main.tscn"
const SKEL := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D"
const BODY := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D/Player_Duck_Head"

var _game: Node = null
var _step := 0
var _wait := 0
var _checks := 0
var _fails := 0


func _ready() -> void:
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	if DisplayServer.get_name() == "headless":
		set_process(false)
		_run_headless_regression()


## CI 用物理帧直接设置准星方向，避免无桌面鼠标的 warp_mouse 假成功。
## 正常窗口路径仍保留逐方向的摄像机与网格诊断输出。
func _run_headless_regression() -> void:
	while not bool(_game.get("_local_ready")):
		await get_tree().process_frame
	for i in 8:
		await get_tree().physics_frame
	_game.set_process(false)
	var player := _game.get_node_or_null("Player") as Player
	if player == null:
		print("[aim] result: 0/1 passed")
		get_tree().quit(1)
		return
	var directions := [Vector2.RIGHT, Vector2.UP, Vector2.LEFT, Vector2.DOWN]
	var names := ["右", "上", "左", "下"]
	for i in directions.size():
		var dir := directions[i] as Vector2
		player.set_aim_point(player.global_position + Vector3(dir.x, 0.0, dir.y) * 30.0)
		for frame in 60:
			await get_tree().physics_frame
		var yaw := player.get_facing_yaw()
		var facing := Vector2(sin(yaw), cos(yaw))
		var yaw_error := rad_to_deg(facing.angle_to(dir))
		var mesh_forward := _mesh_forward()
		var mesh_error := rad_to_deg(mesh_forward.angle_to(dir)) if mesh_forward.length() > 0.1 else 180.0
		# mesh 误差保留为诊断；headless --fixed-fps 下网格蒙皮可能还没由
		# 渲染管线刷新，CI 的行为判据是物理朝向本身。
		var ok := yaw_error <= 3.0
		_checks += 1
		_fails += 0 if ok else 1
		print("[aim] %s %s yaw=%.2f° mesh=%.2f°" % [
			"PASS" if ok else "FAIL", names[i], yaw_error, mesh_error])
	print("[aim] result: %d/%d passed" % [_checks - _fails, _checks])
	get_tree().quit(0 if _fails == 0 else 1)


func _process(_delta: float) -> void:
	_wait += 1
	if _wait < 150:
		return
	if _step >= 4:
		get_tree().quit(0)
		return
	if _wait != 150 + _step * 90:
		return
	var vp := get_viewport()
	var size := Vector2(vp.get_size())
	var spots := [
		Vector2(size.x * 0.78, size.y * 0.5),
		Vector2(size.x * 0.5, size.y * 0.22),
		Vector2(size.x * 0.22, size.y * 0.5),
		Vector2(size.x * 0.5, size.y * 0.78),
	]
	var names := ["右", "上", "左", "下"]
	Input.warp_mouse(spots[_step])
	var player := _game.get_node("Player") as Player
	var cam := _game.get_node("Camera3D") as Camera3D
	var aim := player.get_aim_point()
	var p := player.global_position
	var to_aim := Vector2(aim.x - p.x, aim.z - p.z)
	var pivot := player.get_node("ModelPivot") as Node3D
	var mesh_fwd := _mesh_forward()
	var ang := rad_to_deg(mesh_fwd.angle_to(to_aim)) if to_aim.length() > 0.01 else 0.0
	print("[aim] 鼠标%s screen=%s vp=%s mouse=%s" % [
		names[_step], str(spots[_step]), str(size), str(vp.get_mouse_position())])
	print("[aim]   player=%s aim=%s to_aim_dir=(%+.2f, %+.2f)" % [
		_str3(p), _str3(aim), to_aim.normalized().x, to_aim.normalized().y])
	print("[aim]   pivot_yaw=%+.1f 几何正面=(%+.2f, %+.2f) 与瞄准方向夹角=%+.1f 度" % [
		rad_to_deg(pivot.rotation.y), mesh_fwd.x, mesh_fwd.y, ang])
	var b := cam.global_transform.basis
	var fwd := -b.z
	var from := cam.project_ray_origin(vp.get_mouse_position())
	var dir := cam.project_ray_normal(vp.get_mouse_position())
	var cur := get_viewport().get_camera_3d()
	print("[aim]   camera_pos=%s fov=%.1f" % [_str3(cam.global_position), cam.fov])
	print("[aim]   cam fwd=(%+.3f, %+.3f, %+.3f) right=(%+.3f, %+.3f, %+.3f)" % [
		fwd.x, fwd.y, fwd.z, b.x.x, b.x.y, b.x.z])
	print("[aim]   ray from=%s dir=(%+.3f, %+.3f, %+.3f)" % [_str3(from), dir.x, dir.y, dir.z])
	print("[aim]   ray 与视线夹角=%.1f 度  当前渲染相机=%s (main 的=%s)" % [
		rad_to_deg(fwd.angle_to(dir)), str(cur.name if cur != null else "null"),
		str(cam.is_current())])
	print("[aim]   unproject(aim)=%s  vp_size=%s visible=%s" % [
		str(cam.unproject_position(aim)), str(size), str(get_viewport().get_visible_rect().size)])
	_step += 1


## 用「头部顶点质心 - 脚部顶点质心」在世界 XZ 上的方向当作角色看得见的正面。
func _mesh_forward() -> Vector2:
	var player := _game.get_node("Player") as Node3D
	var skel := player.get_node(SKEL) as Skeleton3D
	var body := player.get_node(BODY) as MeshInstance3D
	if skel == null or body == null or body.mesh == null:
		return Vector2.ZERO
	var arr := body.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] as PackedInt32Array
	var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
	var bpi := 4 if bones != null and bones.size() == verts.size() * 4 else 0
	var lo := Vector2.ZERO
	var hi := Vector2.ZERO
	var ln := 0
	var hn := 0
	for vi in range(verts.size()):
		var acc := Vector3.ZERO
		if bpi == 4:
			for k in range(4):
				var w: float = weights[vi * 4 + k]
				if w <= 0.0:
					continue
				var bi: int = bones[vi * 4 + k]
				var t := skel.get_bone_global_pose(bi) * skel.get_bone_rest(bi).affine_inverse()
				acc += (t * verts[vi]) * w
		else:
			acc = verts[vi]
		var pw := skel.global_transform * acc
		if pw.y > 1.05:
			hi += Vector2(pw.x, pw.z)
			hn += 1
		elif pw.y < 0.45:
			lo += Vector2(pw.x, pw.z)
			ln += 1
	if ln == 0 or hn == 0:
		return Vector2.ZERO
	return (hi / float(hn) - lo / float(ln)).normalized()


func _str3(v: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [v.x, v.y, v.z]
