extends SceneTree
## v14：main.tscn 的真实输入、物理回调、骨骼出膛和主视口渲染回归。

const FRAMES_PER_DIRECTION := 180
const OUTPUT_DIR := "res://.workbuddy/tmp"
const DIRECTIONS := [
	["pos_x", Vector3.RIGHT],
	["neg_x", Vector3.LEFT],
	["pos_z", Vector3.BACK],
	["neg_z", Vector3.FORWARD],
	["pos_x_pos_z", Vector3(1.0, 0.0, 1.0)],
	["neg_x_pos_z", Vector3(-1.0, 0.0, 1.0)],
	["pos_x_neg_z", Vector3(1.0, 0.0, -1.0)],
	["neg_x_neg_z", Vector3(-1.0, 0.0, -1.0)],
]

var _scene: Node3D
# 不在工具脚本解析期引用 Player/Weapon/Bullet：它们依赖稍后才注册的 NetSession autoload。
var _player = null
var _weapon = null
var _input: PlayerNetInput
var _camera: Camera3D
var _muzzle: Node3D
var _gun: Node3D
var _direction_index := 0
var _direction_frame := 0
var _active := false
var _finishing := false
var _shots := 0
var _jams := 0
var _max_axis_error := 0.0
var _max_origin_error := 0.0
var _captures := 0
var _pending_captures := 0
var _capture_started: Dictionary = {}
var _seen_bullets: Dictionary = {}
var _results: Array[Dictionary] = []
var _errors: Array[String] = []
var _paths: Array[String] = []

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	ReplayLock.active = true
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	if packed == null:
		_fail("main.tscn 无法加载")
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	current_scene = _scene
	for _i in range(20):
		await process_frame
	_player = _scene.get("_player") as Node3D
	if _player == null:
		_fail("main._player 未就绪")
		quit(1)
		return
	_weapon = _player.get_weapon()
	_camera = _scene.get("_camera") as Camera3D
	if _weapon == null or _camera == null:
		_fail("真实武器或 CameraRig 缺失")
		quit(1)
		return
	var build: Object = _weapon.get_build()
	if build == null or build.data == null or build.data.id != "m4":
		var selected := false
		var builds: Array = _weapon.get_builds()
		for i in builds.size():
			if builds[i] != null and builds[i].data != null and builds[i].data.id == "m4":
				_weapon.select(i)
				selected = true
				break
		if not selected:
			_fail("已有 weapon_builds 中没有 M4；不改装备或生产逻辑")
			quit(1)
			return
	_muzzle = _weapon.get("_muzzle") as Node3D
	_gun = _weapon.get("_gun") as Node3D
	if _muzzle == null or _gun == null or not _weapon.skeletal_model_pose:
		_fail("真实骨骼枪口或枪身缺失")
		quit(1)
		return
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(OUTPUT_DIR)):
		_fail("既有截图目录不存在")
		quit(1)
		return
	_input = PlayerNetInput.new()
	_player.set_net_input(_input)
	_player.net_role = NetDefs.Avatar.PROXY
	_weapon.infinite_ammo = true
	_weapon.set_fire_mode(WeaponDefs.FireMode.AUTO)
	_weapon.set_holstered(false)
	for entry in DIRECTIONS:
		_results.append({"direction": entry[0], "shots": 0, "axis": 0.0,
			"origin": 0.0, "hip_shots": 0, "ads_shots": 0, "captures": 0, "jams": 0})
	var scene_root := _weapon.call("_scene_root") as Node
	for child in scene_root.get_children():
		if child.is_in_group("bullets"):
			_seen_bullets[child.get_instance_id()] = true
	_weapon.fired.connect(_on_fired)
	_weapon.jammed.connect(_on_jammed)
	physics_frame.connect(_on_physics_frame)
	_active = true
	print("FIREPROBE v14 START scene=%s player=%s role=%d weapon=%s player_priority=%d visual_priority=%d aim_height=%.3f frames_per_dir=%d" % [
		current_scene.get_path(), _player.get_path(), _player.net_role,
		_weapon.get_weapon_name(), _player.process_physics_priority,
		(_weapon.skeletal_visual as Node).process_physics_priority,
		FeelTuning.AIM_PLANE_OFFSET, FRAMES_PER_DIRECTION])
	_watchdog()

func _on_physics_frame() -> void:
	if not _active:
		return
	# 信号发生在本步所有节点的物理回调之前，绝不手动调用 Player/Visual/Weapon。
	if _direction_frame == FRAMES_PER_DIRECTION:
		_report_direction(_direction_index)
		_direction_index += 1
		_direction_frame = 0
		if _direction_index == DIRECTIONS.size():
			_active = false
			_input.apply(Vector2.ZERO, _player.get_aim_point(), 0)
			_finish()
			return
	_direction_frame += 1
	var direction: Vector3 = DIRECTIONS[_direction_index][1]
	var target: Vector3 = _player.global_position + direction.normalized() * 4.0
	target.y = _player.global_position.y + FeelTuning.AIM_PLANE_OFFSET
	var move := Vector2(0.0, 1.0)
	if _direction_index >= 4:
		move = Vector2(1.0 if _direction_index % 2 == 0 else -1.0, 1.0).normalized()
	# 每方向切换一次 hip/ADS，交替选择后半程模式以覆盖两种截图。
	var ads := _direction_frame > FRAMES_PER_DIRECTION / 2
	if _direction_index % 2 == 0:
		ads = not ads
	var held := NetDefs.BTN_FIRE | (NetDefs.BTN_ADS if ads else 0)
	_player.net_role = NetDefs.Avatar.PROXY
	_input.apply(move, target, held)
	_player.set_aim_point(target)
	_camera.call("set_aim_point", target)

func _on_fired(_stats: Resource) -> void:
	if not _active:
		return
	var origin := _muzzle.global_position
	var shot_direction: Vector3 = _weapon.call("_shot_direction", origin)
	var axis_error := rad_to_deg(_gun.global_basis.z.normalized().angle_to(shot_direction.normalized()))
	var scene_root := _weapon.call("_scene_root") as Node
	var bullet: Node3D = null
	var children := scene_root.get_children()
	for i in range(children.size() - 1, -1, -1):
		var candidate := children[i] as Node3D
		if candidate == null or not candidate.is_in_group("bullets") or _seen_bullets.has(candidate.get_instance_id()):
			continue
		if candidate.get("_shooter") != _player:
			continue
		bullet = candidate
		_seen_bullets[candidate.get_instance_id()] = true
		break
	var origin_error := INF
	if bullet == null:
		_fail("%s 第%d帧 fired 未找到新生 Bullet" % [DIRECTIONS[_direction_index][0], _direction_frame])
	else:
		origin_error = bullet.global_position.distance_to(origin)
	_shots += 1
	_max_axis_error = maxf(_max_axis_error, axis_error)
	_max_origin_error = maxf(_max_origin_error, origin_error)
	var result: Dictionary = _results[_direction_index]
	result["shots"] += 1
	result["axis"] = maxf(float(result["axis"]), axis_error)
	result["origin"] = maxf(float(result["origin"]), origin_error)
	var mode := "ads" if _weapon.is_ads() else "hip"
	result[mode + "_shots"] += 1
	if int(result["shots"]) == 1 or axis_error >= 1.0 or origin_error >= 0.001:
		print("FIREPROBE shot dir=%s frame=%d mode=%s axis_error=%.6f origin_error=%.9f muzzle=%s" % [
			result["direction"], _direction_frame, mode, axis_error, origin_error, origin])
	if axis_error >= 1.0 and bullet != null:
		print("FIREPROBE AXIS_DETAIL gun_axis=%s shot_direction=%s bullet_direction=%s aim=%s" % [
			_gun.global_basis.z.normalized(), shot_direction, bullet.call("get_direction"),
			_weapon.get("_aim_point")])
	if _direction_frame >= FRAMES_PER_DIRECTION / 2 + 5 and not _capture_started.has(_direction_index):
		_capture_started[_direction_index] = true
		_pending_captures += 1
		# 独立异步任务：不 await，且在等待渲染前锁定方向和射击数据，不能阻塞物理步。
		_capture(_direction_index, mode, origin, shot_direction)

func _on_jammed() -> void:
	if not _active:
		return
	_jams += 1
	_results[_direction_index]["jams"] += 1
	print("FIREPROBE JAM dir=%s frame=%d cooldown=%.3f rust=%.3f" % [
		DIRECTIONS[_direction_index][0], _direction_frame,
		float(_weapon.get("_jam_timer")), float(_weapon.rust_ratio())])

func _capture(index: int, mode: String, shot_origin: Vector3, shot_direction: Vector3) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var stem := "%s/v14_main_%s_%s" % [OUTPUT_DIR, DIRECTIONS[index][0], mode]
	var full_path := stem + ".png"
	var zoom_path := stem + "_zoom.png"
	if image == null or image.is_empty():
		_fail("%s 主视口没有有效图像" % stem)
		_pending_captures -= 1
		return
	var points: Array[Vector2] = [
		_camera.unproject_position(_player.global_position),
		_camera.unproject_position(_player.global_position + Vector3.UP * 1.8),
		_camera.unproject_position(_gun.global_position),
		_camera.unproject_position(_muzzle.global_position),
		_camera.unproject_position(shot_origin),
		_camera.unproject_position(shot_origin + shot_direction.normalized() * 3.0),
	]
	var low := points[0]
	var high := points[0]
	for point in points:
		low = low.min(point)
		high = high.max(point)
	var start := Vector2i(int(floor(low.x - 48.0)), int(floor(low.y - 48.0)))
	var end := Vector2i(int(ceil(high.x + 48.0)), int(ceil(high.y + 48.0)))
	var rect := Rect2i(start, end - start).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if rect.size.x <= 0 or rect.size.y <= 0:
		_fail("%s 玩家/枪口裁剪区域不在主视口内" % stem)
		_pending_captures -= 1
		return
	var zoom := image.get_region(rect)
	zoom.resize(rect.size.x * 3, rect.size.y * 3, Image.INTERPOLATE_LANCZOS)
	var full_error := image.save_png(full_path)
	var zoom_error := zoom.save_png(zoom_path)
	if full_error == OK and zoom_error == OK:
		_captures += 1
		_results[index]["captures"] += 1
		_paths.append(ProjectSettings.globalize_path(full_path))
		_paths.append(ProjectSettings.globalize_path(zoom_path))
		print("FIREPROBE CAPTURE dir=%s mode=%s viewport=%s crop=%s zoom=%s full=%s closeup=%s" % [
			DIRECTIONS[index][0], mode, image.get_size(), rect, zoom.get_size(),
			ProjectSettings.globalize_path(full_path), ProjectSettings.globalize_path(zoom_path)])
	else:
		_fail("%s 截图保存失败 full=%s zoom=%s" % [stem, error_string(full_error), error_string(zoom_error)])
	_pending_captures -= 1

func _report_direction(index: int) -> void:
	var result: Dictionary = _results[index]
	print("FIREPROBE DIRECTION dir=%s frames=%d shots=%d hip=%d ads=%d max_axis_error=%.6f max_origin_error=%.9f captures=%d jams=%d" % [
		result["direction"], FRAMES_PER_DIRECTION, result["shots"], result["hip_shots"],
		result["ads_shots"], result["axis"], result["origin"], result["captures"], result["jams"]])
	if int(result["shots"]) <= 8:
		_fail("%s 真实射击仅%d发，未超过8发" % [result["direction"], result["shots"]])

func _finish() -> void:
	if _finishing:
		return
	_finishing = true
	for _i in range(120):
		if _pending_captures == 0:
			break
		await process_frame
	if _pending_captures != 0:
		_fail("仍有%d个异步截图未完成" % _pending_captures)
	var passed := _shots > 30 and _max_axis_error < 1.0 and _max_origin_error < 0.001 \
		and _captures == 8 and _errors.is_empty()
	print("FIREPROBE RESULT version=v14-main shots=%d max_axis_error=%.6f max_origin_error=%.9f captures=%d jams=%d errors=%d passed=%s" % [
		_shots, _max_axis_error, _max_origin_error, _captures, _jams, _errors.size(), str(passed)])
	for message in _errors:
		print("FIREPROBE ERROR ", message)
	for path in _paths:
		print("FIREPROBE IMAGE ", path)
	ReplayLock.active = false
	quit(0 if passed else 1)

func _watchdog() -> void:
	await create_timer(120.0).timeout
	if not _finishing:
		_active = false
		_input.apply(Vector2.ZERO, _player.get_aim_point(), 0)
		_fail("真实场景测试超时")
		_finish()

func _fail(message: String) -> void:
	_errors.append(message)
	push_error("FIREPROBE " + message)
