extends Node3D
## 相机防穿墙（F-16）回归测试："光标移到左上半边，镜头突然怼到角色脸上"。
## 机位距离被夹到 CAM_MIN_DISTANCE 的触发条件是：焦点被 aim_lead 推进了脚边的
## 某个碰撞体（贴着停的车、墙角、跟随对象自己），防穿墙射线在 0 m 处命中。
## 无头环境里 warp_mouse 是空操作、get_mouse_position 返回垃圾值，所以这里不碰鼠标，
## 直接按 aim_lead 把焦点推到一圈方向上，复现"光标绕角色转一圈"的几何。
## 用法: godot --headless --path <proj> res://games/duckov/tools/cam_clip_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const DIRS := 16

var _fails := 0


func _ready() -> void:
	var packed := load(MAIN) as PackedScene
	var main := packed.instantiate()
	add_child(main)
	var player := main.get_node("Player") as Node3D
	var cam := main.get_node("Camera3D") as Node3D
	# 载具落位 / 地形高度查询 / HUD 挂载都在这段时间里完成
	for i in 120:
		await get_tree().physics_frame
	main.set_process(false)
	player.set_physics_process(false)
	_sweep(player, cam)
	await _blocker_check(player, cam)
	print("[cam-clip] %s" % ("PASS" if _fails == 0 else "FAIL %d 项" % _fails))
	get_tree().quit(1 if _fails > 0 else 0)


## 焦点被 aim_lead 推向一圈方向（= 光标绕角色转一圈）时，机位距离应该稳定在 19 m。
func _sweep(player: Node3D, cam: Node3D) -> void:
	var base := player.global_position
	var off: Vector3 = cam._offset
	var full := off.length()
	var bad := 0
	for i in DIRS:
		var a := TAU * float(i) / float(DIRS)
		var focus := base + Vector3(cos(a), 0.0, sin(a)) * FeelTuning.CAM_AIM_LEAD
		cam._smooth_target = focus
		var got := focus.distance_to(cam._avoid_clipping(focus + off) as Vector3)
		if got < full - 0.5:
			bad += 1
			print("[cam-clip]   方向 %4d° 机位 %.3f m（应 ~%.3f）" % [int(rad_to_deg(a)), got, full])
	_check(bad == 0, "绕圈 %d/%d 个方向机位保持 %.1f m" % [DIRS - bad, DIRS, full])


## 焦点脚边的挡体不该把机位拽到最近距离；它后面的真墙仍然要收机位。
func _blocker_check(player: Node3D, cam: Node3D) -> void:
	var base := player.global_position
	var off: Vector3 = cam._offset
	var full := off.length()
	var focus := base + Vector3(0.0, 0.0, -1.0) * FeelTuning.CAM_AIM_LEAD
	cam._smooth_target = focus
	var dir3 := off.normalized()

	# 1) 把焦点整个包住的箱子：射线起点在它内部，拉机位到最近也没有意义
	var around := _box(Vector3(2.0, 2.0, 2.0))
	around.global_position = focus
	await get_tree().physics_frame
	var d_around := focus.distance_to(cam._avoid_clipping(focus + off) as Vector3)
	_check(absf(d_around - full) < 0.5,
		"焦点在挡体内部时机位保持 %.1f m（实测 %.3f）" % [full, d_around])

	# 2) 后面 8 m 处的墙：丢掉前一个挡体后还得把它找回来（F-16 不能修没了）
	var wall := _box(Vector3(20.0, 20.0, 0.4))
	wall.global_position = focus + dir3 * 8.0
	wall.look_at(focus, Vector3.UP)
	await get_tree().physics_frame
	var d_wall := focus.distance_to(cam._avoid_clipping(focus + off) as Vector3)
	# 8 m 比"最近机位"（full × CAM_MIN_RATIO ≈ 13.7 m）还近，收近只会把画面怼到
	# 角色脸上；这种情况交给遮挡系统淡出，镜头完全不动。
	_check(absf(d_wall - full) < 0.5,
		"贴身的墙（8 m）不再收机位，保持 %.1f m（实测 %.3f）" % [full, d_wall])

	# 3) 远处 16 m 的墙才是真的要收的：收到挡点前，且不低于最近机位
	var far := _box(Vector3(20.0, 20.0, 0.4))
	far.global_position = focus + dir3 * 16.0
	far.look_at(focus, Vector3.UP)
	await get_tree().physics_frame
	var d_far := focus.distance_to(cam._avoid_clipping(focus + off) as Vector3)
	var nearest: float = maxf(FeelTuning.CAM_MIN_DISTANCE, full * FeelTuning.CAM_MIN_RATIO)
	_check(d_far < full - 0.5 and d_far >= nearest - 0.01,
		"远处的墙（16 m）机位收到 %.3f m（最近机位 %.3f，默认 %.1f）" % [d_far, nearest, full])

	remove_child(far)
	remove_child(around)
	remove_child(wall)
	await get_tree().physics_frame
	await _jitter_check(focus, cam, off, full)


## 机位距离在临界值上下跳时（瞄准点被 aim_lead 推动、角色贴着墙蹭），实际机位必须
## 是平滑的：不能逐帧在"收近"与"复位"之间弹，也就是画面忽大忽小的鬼畜。
func _jitter_check(focus: Vector3, cam: Node3D, off: Vector3, full: float) -> void:
	var dir3 := off.normalized()
	var blocker := _box(Vector3(20.0, 20.0, 0.4))
	blocker.global_position = focus + dir3 * 16.0
	blocker.look_at(focus, Vector3.UP)
	await get_tree().physics_frame
	# 三种焦点轮流出现：挡点 16 m / 挡点 16.6 m（aim_lead 抖了 0.6 m）/ 完全没挡体
	# （抬到 80 m 高空，19 m 的机位射线一定打不到东西）
	var clear := focus + Vector3(0.0, 80.0, 0.0)
	var states := [focus, focus - dir3 * 0.6, clear]
	var delta := 1.0 / 60.0
	# 先让镜头到位（收近本身要花几帧），再开始量"抖"的幅度
	cam._smooth_target = states[0]
	for _warm in 60:
		cam._step_clip(delta, full)
	var prev := -1.0
	var worst := 0.0
	var lo := full
	var hi := 0.0
	for i in 120:
		cam._smooth_target = states[i % states.size()]
		var d: float = cam._step_clip(delta, full)
		if prev >= 0.0:
			worst = maxf(worst, absf(d - prev))
		prev = d
		lo = minf(lo, d)
		hi = maxf(hi, d)
	_check(worst < 0.35, "临界抖动下单帧机位变化最大 %.3f m（应 < 0.35）" % worst)
	_check(hi - lo < 1.5, "临界抖动下机位波动 %.3f m（应 < 1.5）" % (hi - lo))
	# 抖动结束、挡体真的没了之后机位要恢复到默认距离，不能一直缩着
	cam._smooth_target = clear
	for i in 120:
		prev = cam._step_clip(delta, full)
	_check(absf(prev - full) < 0.05,
		"挡体消失后机位恢复 %.1f m（实测 %.3f）" % [full, prev])
	remove_child(blocker)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
	print("[cam-clip] %s %s" % ["ok  " if ok else "FAIL", what])


func _box(size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)
	return body
