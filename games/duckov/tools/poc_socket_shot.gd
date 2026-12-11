extends Node3D
## 在真实 player.tscn 上检查骨骼挂枪；需有渲染器，不能用 --headless。
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
var _vp: SubViewport
var _player: Node3D
var _visual: Node
var _sk: Skeleton3D
var _ap: AnimationPlayer
var _mount: Node3D
var _model: Node3D
var _weapon: Node
var _cam: Camera3D
var _shots := 0
var _max_position_error := 0.0
var _max_rotation_error := 0.0
var _expected_local := Transform3D.IDENTITY

var _live := false
var _walk_only := false
var _live_frame := 0
var _input: PlayerNetInput
var _max_axis_error := 0.0
var _max_support_error := 0.0
var _max_origin_error := 0.0
var _captures := {}
var _live_label := ""
var _capture_busy := false
var _reload_starts := 0
var _reload_completions := 0
var _live_was_reloading := false

func _on_fired(_stats: WeaponStats) -> void:
	_shots += 1
	if not _live:
		return
	var muzzle: Node3D = _weapon.get("_muzzle")
	var gun: Node3D = _weapon.get("_gun")
	var direction: Vector3 = _weapon.call("_shot_direction", muzzle.global_position)
	var error := rad_to_deg(gun.global_basis.z.normalized().angle_to(direction))
	_max_axis_error = maxf(_max_axis_error, error)
	# 从真实新生子弹采样出膛位置，不再用武器挂点自证。
	var scene_root: Node = _weapon.call("_scene_root")
	var children := scene_root.get_children()
	for i in range(children.size() - 1, -1, -1):
		if children[i] is Bullet:
			_max_origin_error = maxf(_max_origin_error, (children[i] as Node3D).global_position.distance_to(muzzle.global_position))
			break
	if _shots <= 4 or error > 1.0:
		print("LIVEFIRE shot=%d axis_error_deg=%.6f origin=%s label=%s" % [_shots, error, str(muzzle.global_position), _live_label])
	if _live_frame % 90 >= 50 and not _captures.has(_live_label) and not _capture_busy:
		if _live_frame < 8 * 90 or _live_label in ["move_08_ads", "move_09_ads", "cycle_02_part_3"]:
			_captures[_live_label] = true
			_capture_live(_live_label)

func _check_local() -> void:
	var bone_global := _sk.global_transform * _sk.get_bone_global_pose(_sk.find_bone("weapon_r"))
	var actual := bone_global.affine_inverse() * _model.global_transform
	_max_position_error = maxf(_max_position_error, actual.origin.distance_to(_expected_local.origin))
	_max_rotation_error = maxf(_max_rotation_error, actual.basis.get_rotation_quaternion().angle_to(_expected_local.basis.get_rotation_quaternion()))

func _exercise() -> void:
	var tree := _player.get_node("AnimationTree") as AnimationTree
	_ap.stop()
	tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	tree.active = true
	_expected_local = _mount.transform * _model.transform
	_weapon.fired.connect(_on_fired)
	_weapon.call("set_holstered", false)
	_weapon.call("set_aim_direction", Vector3.BACK)
	_weapon.call("set_aim_point", Vector3(0, 1.4, 10))
	for cycle in range(3):
		_weapon.call("set_ads", cycle % 2 == 1)
		for frame in range(90):
			_player.get_node("ModelPivot").rotation.y = float(frame) * 0.01
			_visual.call("_process", 1.0 / 60.0)
			tree.set("parameters/Locomotion/blend_position", Vector2.ZERO)
			tree.advance(1.0 / 60.0)
			_sk.force_update_all_bone_transforms()
			_weapon.call("update", 1.0 / 60.0, true, frame == 0)
			_weapon.call("commit_skeletal_fire")
			await RenderingServer.frame_post_draw
			_check_local()
		_weapon.call("start_reload")
		var started: bool = _weapon.call("is_reloading")
		print("RIGCYCLE reload_started=%s cycle=%d shots=%d" % [started, cycle, _shots])
		for frame in range(210):
			_visual.call("_process", 1.0 / 60.0)
			tree.advance(1.0 / 60.0)
			_sk.force_update_all_bone_transforms()
			_weapon.call("update", 1.0 / 60.0, false, false)
			_weapon.call("commit_skeletal_fire")
			await RenderingServer.frame_post_draw
			_check_local()
			if cycle == 0 and frame == 65:
				await _save("reload_actual_mid")
		_visual.call("_process", 0.0)
	tree.advance(0.05)
	_sk.force_update_all_bone_transforms()
	await _save("after_3_fire_reload_cycles")
	print("RIGCYCLE RESULT shots=%d position_drift=%.6f rotation_drift_deg=%.6f" % [_shots, _max_position_error, rad_to_deg(_max_rotation_error)])

func _ready() -> void:
	if "--live" in OS.get_cmdline_user_args():
		_run_live()
		return
	_vp = SubViewport.new()
	_vp.size = Vector2i(1100, 1000)
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var world := Node3D.new()
	_vp.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.35, 0.38, 0.42)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.8
	world.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-45, -35, 0)
	light.light_energy = 1.7
	world.add_child(light)
	_player = PLAYER_SCENE.instantiate()
	world.add_child(_player)
	for i in range(4):
		await get_tree().process_frame
	_player.set_physics_process(false)
	_player.set_process(false)
	_visual = _player.get_node("PalworldPoCVisual")
	_visual.set_process(false)
	_visual.set_physics_process(false)
	var silhouette := _player.get_node("Silhouette")
	if silhouette.has_method("_restore"):
		silhouette.call("_restore")
	silhouette.set_process(false)
	_weapon = _player.get_node("ModelPivot/Weapon")
	_weapon.set("inventory", null)
	var builds: Array[GunBuild] = [WeaponRegistry.build_weapon(WeaponRegistry.weapon_by_id("m4"))]
	_weapon.set("_builds", builds)
	_weapon.call("_apply_weapon", 0)
	_player.global_position = Vector3.ZERO
	_sk = _visual.call("_find_skeleton", _player.get_node("ModelPivot/Duck"))
	_ap = _visual.get("_model_player")
	_mount = _visual.get("_weapon_mount")
	_model = _mount.get_node("Model")
	_player.get_node("AnimationTree").set("active", false)
	var aligner := _player.get_node_or_null("WeaponAimAligner")
	if aligner != null:
		aligner.set_physics_process(false)
		aligner.set_process(false)
	_cam = Camera3D.new()
	world.add_child(_cam)
	_cam.current = true
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = 1.6
	# 前方 +Z，从角色右前侧看右手/扳机/左手。
	var focus := Vector3(0, 1.25, 0.28)
	_cam.position = focus + Vector3(-2.0, 0.25, 0.6)
	_cam.look_at(focus)
	var args := OS.get_cmdline_user_args()
	var production := "--production" in args
	var clips := ["Idle_AssaultRifle", "Aim_AssaultRifle", "WalkFwd_Aim_AssaultRifle", "Reload_AssaultRifle"]
	for short_name in clips:
		var name: String = "AS_Player_Female_" + short_name
		_visual.call("_ensure_clip", name)
		_ap.play(name)
		_ap.pause()
		_ap.seek(_ap.get_animation(name).length * 0.5, true)
		_sk.force_update_all_bone_transforms()
		if production:
			await _save(short_name + "_production")
		else:
			for roll in [0.0]:
				for offset in [Vector3(0, 0.07, 0.18), Vector3(0, -0.03, 0.08), Vector3(0, -0.06, 0.0)]:
					# 枪口 +Z -> weapon_r +X；正反 roll 用画面确定枪顶方向。
					_mount.transform = Transform3D(Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.BACK, roll), Vector3.ZERO)
					_model.transform = Transform3D(Basis.IDENTITY, offset)
					await _save("%s_roll%d_offset%d" % [short_name, int(rad_to_deg(roll)), int(offset.z * 100)])
	if production:
		await _exercise()
	print("SOCKETSHOT completed production=%s" % production)
	get_tree().quit()

func _save(label: String) -> void:
	for i in range(2):
		await RenderingServer.frame_post_draw
	var path := "res://.workbuddy/tmp/grip_" + label + ".png"
	var error := _vp.get_texture().get_image().save_png(path)
	var pose := _sk.get_bone_global_pose(_sk.find_bone("weapon_r"))
	print("SOCKETSHOT %s err=%d axes=%s hand_in_socket=%s" % [label, error, str(pose.basis), str(pose.affine_inverse() * _sk.get_bone_global_pose(_sk.find_bone("middle_01_r")).origin)])

## 实际 Player/Weapon/Visual 物理回调全部保持启用；这里只在输入阶段注入测试键位。
func _run_live() -> void:
	_walk_only = "--walk-only" in OS.get_cmdline_user_args()
	_vp = SubViewport.new()
	_vp.size = Vector2i(1200, 1000)
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var world := Node3D.new()
	_vp.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.35, 0.38, 0.42)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.8
	world.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-45, -35, 0)
	light.light_energy = 1.7
	world.add_child(light)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 0.2, 200)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position.y = -0.1
	world.add_child(floor_body)
	_player = PLAYER_SCENE.instantiate()
	_player.set("net_role", NetDefs.Avatar.PROXY)
	world.add_child(_player)
	_player.call("set_cosmetic", true)
	_input = PlayerNetInput.new()
	_player.call("set_net_input", _input)
	for i in range(5):
		await get_tree().process_frame
	_visual = _player.get_node("PalworldPoCVisual")
	_sk = _visual.get("_sk")
	_mount = _visual.get("_weapon_mount")
	_model = _mount.get_node("Model")
	_weapon = _player.get_node("ModelPivot/Weapon")
	_weapon.set("inventory", null)
	var builds: Array[GunBuild] = [WeaponRegistry.build_weapon(WeaponRegistry.weapon_by_id("m4"))]
	_weapon.set("_builds", builds)
	_weapon.call("_apply_weapon", 0)
	_weapon.set("infinite_ammo", true)
	_weapon.fired.connect(_on_fired)
	_expected_local = _mount.transform * _model.transform
	var silhouette := _player.get_node("Silhouette")
	silhouette.call("_restore")
	silhouette.set_process(false)
	_cam = Camera3D.new()
	world.add_child(_cam)
	_cam.current = true
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = 2.8
	# 子弹进入与角色相同的 SubViewport 世界，确保截图是实际出膛而非另一个世界。
	_vp.reparent(get_tree().root)
	get_tree().current_scene = _vp
	set_physics_process_priority(-2000)
	_live = true
	print("LIVE start: actual_player_callbacks=true actual_weapon_update=true version=%s" % _visual.get("VERSION"))

func _physics_process(_delta: float) -> void:
	if not _live:
		return
	_live_frame += 1
	var stage := int((_live_frame - 1) / 90)
	if _walk_only and stage >= 8:
		_live = false
		print("WALKONLY RESULT max_support_error=%.6f bone_local_position_drift=%.6f captures=%d" % [_max_support_error, _max_position_error, _captures.size()])
		get_tree().quit(0 if _max_support_error < 0.04 and _captures.size() == 8 else 1)
		return
	var phase := (_live_frame - 1) % 90
	var aim_dir := Vector3.LEFT if stage % 2 == 0 else Vector3.RIGHT
	var move := Vector2.ZERO
	var buttons := 0
	if stage < 16:
		var angle := float(stage % 8) * PI * 0.25
		move = Vector2(sin(angle), cos(angle))
		if stage >= 8:
			buttons |= NetDefs.BTN_ADS
		if phase >= 20:
			buttons |= NetDefs.BTN_FIRE
		if stage % 4 == 3:
			buttons |= NetDefs.BTN_SPRINT
		_live_label = "move_%02d_%s" % [stage, "ads" if stage >= 8 else "hip"]
	elif stage < 28:
		# 三轮真实换弹（每轮4阶段：连射/换弹/等待/复射）。
		var part := (stage - 16) % 4
		if part == 0 or part == 3:
			buttons |= NetDefs.BTN_FIRE
		if part == 1 and phase == 0:
			_weapon.set("_mag", 5)
			buttons |= NetDefs.BTN_RELOAD
		_live_label = "cycle_%02d_part_%d" % [int((stage - 16) / 4), part]
	else:
		_live = false
		print("LIVE RESULT shots=%d max_axis_error_deg=%.6f max_muzzle_origin_error=%.6f max_support_error=%.6f bone_local_pos_drift=%.6f reload_starts=%d reload_completions=%d captures=%d" % [_shots, _max_axis_error, _max_origin_error, _max_support_error, _max_position_error, _reload_starts, _reload_completions, _captures.size()])
		get_tree().quit(0 if _shots > 30 and _max_axis_error < 1.0 and _max_origin_error < 0.001 and _max_support_error < 0.04 and _reload_completions == 3 else 1)
		return
	if _walk_only:
		buttons &= ~NetDefs.BTN_FIRE
		_live_label = "walkonly_" + _live_label
	var aim := _player.global_position + aim_dir * 5.0 + Vector3.UP * 0.7
	_player.call("set_aim_point", aim)
	_input.apply(move, aim, buttons)

func _process(_delta: float) -> void:
	if not _live:
		return
	var reloading: bool = _weapon.call("is_reloading")
	if reloading and not _live_was_reloading:
		_reload_starts += 1
	if not reloading and _live_was_reloading:
		_reload_completions += 1
	_live_was_reloading = reloading
	_check_local()
	var velocity_now: Vector3 = _player.get("velocity")
	if not reloading and Vector2(velocity_now.x, velocity_now.z).length() > 0.5:
		var finger_world := _sk.to_global(_sk.get_bone_global_pose(_sk.find_bone("middle_01_l")).origin)
		var support: Vector3 = _visual.get("_support_grip")
		_max_support_error = maxf(_max_support_error, finger_world.distance_to(_model.to_global(support)))
	var focus := _player.global_position + Vector3(0, 1.1, 0)
	_cam.position = focus + Vector3(-3.0, 4.0, 4.0)
	_cam.look_at(focus)
	if _walk_only and _live_frame % 90 == 55 and not _captures.has(_live_label) and not _capture_busy:
		_captures[_live_label] = true
		_capture_live(_live_label)

func _capture_live(label: String) -> void:
	_capture_busy = true
	await RenderingServer.frame_post_draw
	var error := _vp.get_texture().get_image().save_png("res://.workbuddy/tmp/v14_" + label + ".png")
	print("LIVE CAPTURE %s err=%d" % [label, error])
	_capture_busy = false
