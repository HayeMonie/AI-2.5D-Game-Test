extends Node
## 方案 A 正式 player.tscn 的可回退视觉替换：只改模型/材质/动画源。
## 玩法、碰撞、武器、网络、输入都不动；player.gd 原有的两个参数路径保持不变：
##   parameters/Locomotion/blend_position   （player.gd 每帧写，四向 + 速度比例）
##   parameters/Dodge/request               （player.gd 在 _start_dodge 里 FIRE）
## 其余状态（冲刺/瞄准/收枪/换弹/切枪/受击/翻滚方向）全部通过公开只读 API 采样，
## 由本脚本驱动额外的 OneShot 层和动态 clip 选择 —— player.gd 一行不改。

const MODEL_MATERIAL_DIR := "res://games/duckov/art/character/palworld_poc/materials/"
const MATERIALS := [
	"MI_Player_Female_Body",
	"MI_Player_Female_Outfit_OldCloth001_v01_M01",
	"MI_Player_Female_Outfit_OldCloth001_v01_M02",
	"MI_Player_Female_Outfit_OldCloth001_v01_M03",
	"MI_Player_Head001",
	"MI_Player_Brow001",
	"MI_Player_Eye001",
	"MI_Player_Hair001",
]

const AnimMap := preload("res://games/duckov/scripts/palworld_anim_map.gd")
## 暂停全身受击动作：普通命中和饥渴扣血都应延续当前姿势。
const HIT_REACTION_ENABLED := false
const NetDefs := preload("res://games/duckov/scripts/net/net_defs.gd")

var _root: Node3D = null
var _player: Node = null
var _weapon: Node = null
var _attrs: Node = null
var _tree: AnimationTree = null
var _model_player: AnimationPlayer = null
var _bank: Node = null
var _map: RefCounted = null

## 动画树里可换的 clip 节点引用（运行时改 animation 名）
var _n_loco: Array[AnimationNodeAnimation] = []   # [center, fwd, bwd, left, right]
var _n_dodge: AnimationNodeAnimation = null
var _n_reload: AnimationNodeAnimation = null
var _n_draw: AnimationNodeAnimation = null
var _n_hit: AnimationNodeAnimation = null
var _has_downed_clip := false
var _duck_rest := Transform3D.IDENTITY
## 前、后、左、右片段在落脚段的反向脚掌速度（米/秒，原速采样）。
const WALK_STRIDE_SPEED := Vector4(1.70, 1.77, 2.04, 1.58)
const JOG_STRIDE_SPEED := Vector4(2.86, 2.79, 2.86, 2.61)

## 状态去重：只在 clip 名真正变化时写动画树，避免每帧重建
var _state_sig: String = ""
var _was_dodging := false
var _was_reloading := false
var _was_downed := false
var _last_wtype := -999
var _ready_ok := false

## Strafe dash：四向 Dodge 不改朝向。player.gd 的 _start_dodge 会把 ModelPivot
## 转向 dash 方向（duck 翻滚需要），这里在视觉层把朝向锁回起手前的瞄准方向。
var _model_pivot: Node3D = null
var _dash_locking := false

## 方案 A：骨骼提供完整位置/旋转，枪只使用一次标定的局部变换。
## 禁止独立世界朝向覆盖，也不把配件 GRIP 槽当成角色右手握持点。
## weapon.gd 仍保留逻辑与弹道引用，Model 的姿态改由此 rig 独占。
var _weapon_socket: BoneAttachment3D = null
var _weapon_mount: Node3D = null
var _grip_target: Marker3D = null
var _grip_compensation := Vector3.ZERO
const GRIP_FALLBACK := Vector3(0.0, -0.09, 0.02)
const VERSION := "v15-animation-state-and-stride"
const PoseSolver := preload("res://games/duckov/scripts/weapon_aim_aligner.gd")
const M4Support := preload("res://games/duckov/scripts/m4_support_hand.gd")
## 枪口 +Z 映射到 weapon_r +X，骨骼 +Y 对应枪械上方。
const RIFLE_MODEL_OFFSET := Vector3(0.0, 0.07, 0.18)
## 整枪网格的握持标定，不使用配件 GRIP 安装槽。
const RIFLE_GRIPS := {
	"m4": [Vector3(0.0, 0.05, 0.18), Vector3(-0.025, 0.065, 0.18)],
	"ak47": [Vector3(0.0, 0.07, 0.18), Vector3(-0.025, 0.08, 0.22)],
	"ak103": [Vector3(0.0, 0.07, 0.18), Vector3(-0.025, 0.08, 0.22)],
}
var _sk: Skeleton3D
var _duck: Node3D
var _weapon_model: Node3D
var _gun_mesh: Node3D
var _muzzle_node: Node3D
var _pose_solver: RefCounted
var _m4_support := M4Support.new()
var _spine_idx := -1
var _weapon_bone_idx := -1
var _left_bones: Array[int] = []
var _support_grip := Vector3.ZERO
var _has_support_grip := false
var _shot_pose_left := 0.0

func _inspecting_kit() -> bool:
	var camera := get_viewport().get_camera_3d()
	return camera != null and is_instance_valid(_player) and camera.get_meta(&"inspect_unit",0) == _player.get_instance_id()

signal pose_evaluated

func _ready() -> void:
	# player.gd 的 _ready 先建 duck 树；等一帧再重建，避免被它的 _build_anim_tree 覆盖
	await get_tree().process_frame
	_setup()

func _setup() -> void:
	_root = get_parent() as Node3D
	_player = _root
	_model_pivot = _root.get_node_or_null("ModelPivot") as Node3D
	_bank = get_node_or_null("../AnimBank")
	var model := _root.get_node_or_null("ModelPivot/Duck")
	_tree = _root.get_node_or_null("AnimationTree") as AnimationTree
	_weapon = _root.get_node_or_null("ModelPivot/Weapon")
	_attrs = _root.get_node_or_null("Attributes")
	if model == null or _tree == null or _bank == null:
		push_error("POC_SWAP: missing model / tree / bank")
		return
	_model_player = _find_player(model)
	if _model_player == null:
		push_error("POC_SWAP: AnimationPlayer not found under model")
		return

	_map = AnimMap.new()
	var names: Array = []
	for c in _bank.call("get_clips"):
		names.append(String(c.get("name", "")))
	_map.call("configure", names)

	_duck = model as Node3D
	_duck_rest = _duck.transform
	_sk = _find_skeleton(model)
	if _sk == null:
		push_error("POC_SWAP: skeleton missing")
		return
	_spine_idx = _sk.find_bone("spine_01")
	_weapon_bone_idx = _sk.find_bone("weapon_r")
	for bone_name in ["upperarm_l", "lowerarm_l", "hand_l", "middle_01_l"]:
		_left_bones.append(_sk.find_bone(bone_name))
	_pose_solver = PoseSolver.new()
	_m4_support.bind(_sk)
	_bind_materials(model)
	_rebuild_tree(_tree, _model_player)
	_setup_weapon_socket(model)
	# 与 Player 物理步同源；一次性求值后修正整条双臂链，再同步挂点。
	_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	set_process(false)
	set_physics_process_priority(-999)
	set_physics_process(true)
	_ready_ok = true

	if HIT_REACTION_ENABLED and _attrs != null and _attrs.has_signal("hurt"):
		if not _attrs.hurt.is_connected(_on_hurt):
			_attrs.hurt.connect(_on_hurt)

	print("POC_SWAP ready: model=%s clips=%d materials=%d state_driven=true version=%s" % [
		model.name, names.size(), MATERIALS.size(), VERSION])

	if "--poc-shot-main" in OS.get_cmdline_args():
		var silhouette := _root.get_node_or_null("Silhouette")
		if silhouette != null:
			if silhouette.has_method("_restore"):
				silhouette.call("_restore")
			silhouette.set_process(false)
			silhouette.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png(
			"res://games/duckov/art/character/palworld_poc/poc_main_shot.png")
		print("POC_SHOT_MAIN saved")

# ---------------------------------------------------------------- 每帧状态驱动
func _physics_process(delta: float) -> void:
	if not _ready_ok:
		return
	_shot_pose_left = maxf(_shot_pose_left - delta, 0.0)
	_process(delta)
	_evaluate_pose(delta)
	if _weapon != null:
		_weapon.call("commit_skeletal_fire")

## Weapon 真正出膛之前调用：不增加动画时间，只重采样本帧姿势和准星。
## 包括第一发、急转准星和同物理帧多弹丸；玩法的射速/散布/伤害不变。
func prepare_for_shot() -> void:
	if not _ready_ok:
		return
	_shot_pose_left = 0.20
	_weapon.call("cache_skeletal_shot_target", _muzzle_node.global_position)
	_process(0.0)
	_evaluate_pose(0.0)

func _evaluate_pose(delta: float) -> void:
	if _sk == null or _tree == null or _weapon_model == null:
		return
	_m4_support.restore(_sk)
	var armed := not _holstered() and _weapon.call("get_build") != null
	var downed := bool(_player.call("is_animation_incapacitated"))
	var busy := _reloading() or bool(_player.call("is_dodging")) or downed
	var player_velocity: Vector3 = _player.call("get_animation_velocity")
	var flat_velocity := Vector3(player_velocity.x, 0.0, player_velocity.z)
	var firearm := _weapon_type() <= AnimMap.WType.LMG
	var aiming := firearm and armed and not busy and (bool(_player.call("is_aiming")) or _shot_pose_left > 0.0 or _inspecting_kit() or flat_velocity.length_squared() > 0.01)
	# 急转准星时让整个人形 rig 承担超过45度的部分，避免腰部扭180度。
	# Player 的玩法 yaw、转速与碰撞不改。下肢混合按实际可见朝向重算。
	var extra_yaw := 0.0
	if aiming:
		var gap := angle_difference(_model_pivot.rotation.y, _aim_yaw())
		extra_yaw = gap - clampf(gap, -PI * 0.25, PI * 0.25)
	var model_pose := _duck_rest
	if downed and _has_downed_clip:
		# 旧鸭子的倾角仍供碰撞表现使用，人形网格改由完整骨骼片段躺倒。
		var pivot := _model_pivot.transform
		var upright := Transform3D(Basis(Vector3.UP, _model_pivot.rotation.y),
			Vector3(pivot.origin.x, 0.025, pivot.origin.z))
		model_pose = pivot.affine_inverse() * upright * model_pose
	elif not is_zero_approx(extra_yaw):
		model_pose.basis = Basis(Vector3.UP, extra_yaw) * model_pose.basis
	_duck.transform = model_pose
	_apply_stride(Vector3.ZERO if downed else flat_velocity, extra_yaw)
	_tree.advance(delta)
	_sk.force_update_all_bone_transforms()
	if aiming and _spine_idx >= 0 and _weapon_bone_idx >= 0:
		var in_bone := _weapon_mount.transform * _weapon_model.transform
		var bone_world := _sk.global_transform * _sk.get_bone_global_pose(_weapon_bone_idx)
		var origin := (bone_world * in_bone) * _muzzle_node.position
		# 本地用出膛目标；木偶不跑 Weapon 输入，因此直接取权威快照的准星。
		var puppet := int(_player.get("net_role")) == NetDefs.Avatar.PUPPET
		var target: Vector3 = _player.call("get_aim_point") if puppet else _weapon.call("get_skeletal_aim_target", origin)
		var delta_target := target - origin
		if Vector2(delta_target.x, delta_target.z).length() < FeelTuning.CONVERGE_MIN or target == Vector3.ZERO:
			var yaw := _model_pivot.rotation.y
			var shot_dir: Vector3 = Vector3(sin(yaw), 0.0, cos(yaw)) if puppet else _weapon.call("_shot_direction", origin)
			target = origin + shot_dir * 100.0
		_pose_solver.call("align_upper_body", _sk, _spine_idx, _weapon_bone_idx, in_bone, _gun_mesh.basis, _muzzle_node.position, target)
		if _has_support_grip and not _m4_support.has_target() and not _left_bones.has(-1):
			bone_world = _sk.global_transform * _sk.get_bone_global_pose(_weapon_bone_idx)
			var grip_world := (bone_world * in_bone) * _support_grip
			_pose_solver.call("solve_support_hand", _sk, _left_bones[0], _left_bones[1], _left_bones[2], _left_bones[3], grip_world)
	_sk.force_update_all_bone_transforms()
	# BoneAttachment 的延后通知不能成为出膛读到上一帧的原因。
	# 这里只同步真实 weapon_r 完整变换，没有独立覆盖枪的世界旋转。
	_weapon_socket.transform = _sk.get_bone_global_pose(_weapon_bone_idx)
	_weapon_model.visible = armed and not downed and bool((_weapon as Node3D).visible) and not bool(_player.call("is_dodging"))
	var field := _weapon.get("field_visual") as Node3D
	if field != null:
		var reloading := _reloading()
		var phase := float(_weapon.call("reload_progress"))
		var can_support := _weapon_model.visible and not bool(_player.call("is_animation_sprinting"))
		_m4_support.sample(_sk, _left_bones, _pose_solver, _weapon_model, can_support, reloading, phase, delta)
		field.call("sample_reload", reloading, phase, _pose_solver, _left_bones)
		_sk.force_update_all_bone_transforms()
	if not _weapon.feed_exchange.props.is_empty():
		_weapon.feed_exchange.sample(_weapon,_sk,_left_bones,_pose_solver,_reloading(),_weapon.reload_progress())
	pose_evaluated.emit()

func _apply_stride(flat_velocity: Vector3, extra_yaw: float) -> void:
	var speed := flat_velocity.length()
	if speed <= 0.04:
		_tree.set("parameters/Locomotion/blend_position", Vector2.ZERO)
		_tree.set("parameters/StrideRate/scale", 1.0)
		return
	var local := Basis(Vector3.UP, -(_model_pivot.rotation.y + extra_yaw)) * flat_velocity
	var norm := absf(local.x) + absf(local.z)
	var direction := Vector2(local.x, local.z) / norm
	var rates := JOG_STRIDE_SPEED if bool(_player.call("is_animation_sprinting")) else WALK_STRIDE_SPEED
	var lateral := rates.z if direction.x < 0.0 else rates.w
	var longitudinal := rates.y if direction.y < 0.0 else rates.x
	var ref_speed := lateral * absf(direction.x) + longitudinal * absf(direction.y)
	# 速度负责步频，低速才混入站姿；归一到四方向组成的菱形，斜向不会掉到待机。
	var motion := smoothstep(0.04, 0.8, speed)
	_tree.set("parameters/Locomotion/blend_position", direction * motion)
	_tree.set("parameters/StrideRate/scale", lerpf(1.0, clampf(speed / ref_speed, 0.5, 3.2), motion))

func _process(_delta: float) -> void:
	if not _ready_ok or _map == null or _tree == null:
		return
	var wtype := _weapon_type()
	var ads := (_player.call("is_aiming") as bool) or _shot_pose_left > 0.0 or _inspecting_kit()
	var sprint := bool(_player.call("is_animation_sprinting"))
	var downed := bool(_player.call("is_animation_incapacitated"))
	var holstered := _holstered()
	var dodging := not downed and bool(_player.call("is_dodging"))
	var reloading := not downed and _reloading()

	# Dash 方向：player.gd 的 _dodge_dir 是世界方向。转成本地要用"准星朝向"而不是
	# get_facing_yaw() —— 后者在 _start_dodge 里已被 ForceTurnTo 改成 dash 方向了。
	# 准星朝向按 player.gd:_update_facing 的算法从公开 get_aim_point() 现算。
	var aim_yaw := _aim_yaw()
	if dodging and not _was_dodging:
		var world_dir: Vector3 = _player.get("_dodge_dir")
		var local_dir := Basis(Vector3.UP, -aim_yaw) * world_dir.normalized()
		var dc: String = _map.call("dodge", local_dir)
		_ensure_clip(dc)
		if _n_dodge != null and dc != "":
			_n_dodge.animation = StringName(_anim_key(dc))
			_n_dodge.timeline_length = maxf(FeelTuning.DASH_TIME, 0.01)
		_dash_locking = true
		print("POC_DASH dir=%s clip=%s aim_yaw=%.3f" % [str(local_dir), dc, aim_yaw])
	if dodging and _dash_locking and _model_pivot != null:
		# 每帧回写：player.gd 的 _start_dodge / _face_dodge / _update_facing 有 6 处
		# 写 ModelPivot.rotation.y，只在上升沿锁一次会被它们覆盖。
		# 用准星方向实时对齐，dash 中角色始终面向准星。
		_model_pivot.rotation.y = aim_yaw
	if not dodging and _was_dodging:
		_dash_locking = false
		_tree.set("parameters/Dodge/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
	_was_dodging = dodging

	# 换弹上升沿：fire 自己的 OneShot（不占用 player.gd 的参数）
	if reloading and not _was_reloading:
		var rc: String = _map.call("reload", wtype)
		_ensure_clip(rc)
		if _n_reload != null and rc != "":
			_n_reload.animation = StringName(_anim_key(rc))
			_n_reload.timeline_length = maxf(float(_weapon.call("reload_duration")), 0.01)
			_tree.set("parameters/Reload/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	elif not reloading and _was_reloading:
		_tree.set("parameters/Reload/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
	_was_reloading = reloading

	# 切枪 / 从收枪恢复：weapon_changed 信号走回调；这里兜底检测类型变化
	if not downed and wtype != _last_wtype and _last_wtype != -999:
		_fire_draw(wtype)
	_last_wtype = wtype

	if downed and not _was_downed:
		for action in ["Dodge", "Reload", "Draw", "Hit"]:
			_tree.set("parameters/%s/request" % action, AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
		if _has_downed_clip:
			_tree.set("parameters/DownedStart/seek_request", 0.0)
	if _has_downed_clip and downed != _was_downed:
		_tree.set("parameters/Downed/blend_amount", 1.0 if downed else 0.0)
	_was_downed = downed

	# 主移动混合：只在状态签名变化时重算 5 个 blend point
	var sig := "%d|%s|%s|%s" % [wtype, sprint, ads, holstered]
	if sig != _state_sig:
		_state_sig = sig
		_apply_locomotion(wtype, sprint, ads, holstered)

func _apply_locomotion(wtype: int, sprint: bool, ads: bool, holstered: bool) -> void:
	# 冲刺不再把五点压成同一个无方向 Sprint —— 那样腿部步伐和移动方向会脱节。
	# locomotion() 在 sprint 时返回 Jog 四向 Aim（Fwd/Bwd/Left/Right），
	# BlendSpace2D 靠 auto_triangles 在四向点之间插值出完整八方向（含四个斜向）。
	var clips: Array = _map.call("locomotion", wtype, sprint, ads, holstered)
	for i in range(mini(clips.size(), _n_loco.size())):
		var c: String = String(clips[i])
		_ensure_clip(c)
		if c != "" and _n_loco[i] != null:
			_n_loco[i].animation = StringName(_anim_key(c))

func _fire_draw(wtype: int) -> void:
	var dc: String = _map.call("draw", wtype)
	_ensure_clip(dc)
	if _n_draw != null and dc != "":
		_n_draw.animation = StringName(_anim_key(dc))
		_tree.set("parameters/Draw/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)

func _on_hurt(_info: Variant) -> void:
	if not _ready_ok or _tree == null or bool(_player.call("is_animation_incapacitated")):
		return
	var hc: String = _map.call("damage")
	_ensure_clip(hc)
	if _n_hit != null and hc != "":
		_n_hit.animation = StringName(_anim_key(hc))
		_tree.set("parameters/Hit/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)

func _weapon_type() -> int:
	if _weapon == null:
		return 2   # 默认 AR
	var build: Object = _weapon.call("get_build") if _weapon.has_method("get_build") else null
	if build == null:
		return 2
	var data: Object = build.get("data")
	if data == null:
		return 2
	return int(data.get("weapon_type"))

## 准星方向（模型本地 yaw），与 player.gd:_update_facing 的 target_yaw 算法一致。
## 用公开 get_aim_point()，不依赖被 dash 污染的 _facing_yaw。
func _aim_yaw() -> float:
	if _player == null or not _player.has_method("get_aim_point"):
		return float(_player.call("get_facing_yaw")) if _player != null else 0.0
	var aim: Vector3 = _player.call("get_aim_point")
	var to_aim: Vector3 = aim - _player.global_position
	to_aim.y = 0.0
	if to_aim.length_squared() < 0.36:   # AIM_FACE_MIN_DIST=0.6
		return float(_player.call("get_facing_yaw"))
	return atan2(to_aim.x, to_aim.z)

func _holstered() -> bool:
	return _weapon != null and _weapon.has_method("is_holstered") and bool(_weapon.call("is_holstered"))

func _reloading() -> bool:
	return _weapon != null and _weapon.has_method("is_reloading") and bool(_weapon.call("is_reloading"))

## AnimationLibrary 不接受名字里的 ':' / '|' —— HYBRID: 只是映射层的内部标识，
## 注册进 library 时必须换成安全名（用下划线），动画树节点引用同一个安全名。
static func _anim_key(name: String) -> String:
	return name.replace(":", "_").replace("|", "_")

func _ensure_clip(name: String) -> void:
	if name == "" or _model_player == null:
		return
	var key := _anim_key(name)
	var lib: AnimationLibrary = _model_player.get_animation_library("")
	if lib == null:
		lib = AnimationLibrary.new()
		_model_player.add_animation_library("", lib)
	if lib.has_animation(key):
		return
	var anim: Animation = null
	if name.begins_with("HYBRIDF:"):
		# v11 静止待机：上半身冻结在 WalkFwd_Aim 的握枪帧（双手贴枪、不摆臂），
		# 下半身取 Idle_None 站立。解决静止 clip 张手 / 枪斜跨的问题。
		var parts := name.substr(8).split("|")
		if parts.size() == 2:
			anim = _bank.call("get_hybrid_animation", parts[0], parts[1], name, true) as Animation
	elif name.begins_with("HYBRID:"):
		# 腰射 / 收枪八方向：上半身取一套、下半身取四向步伐，由 bank 按骨骼掩码合成
		var parts := name.substr(7).split("|")
		if parts.size() == 2:
			anim = _bank.call("get_hybrid_animation", parts[0], parts[1], name) as Animation
	else:
		anim = _bank.call("get_animation", name) as Animation
	if anim != null:
		lib.add_animation(key, anim)

# ---------------------------------------------------------------- 动画树重建
func _rebuild_tree(tree: AnimationTree, player: AnimationPlayer) -> void:
	# 每层 OneShot 串在主混合外面；fade 短，避免吞掉动作本身
	var bs := AnimationNodeBlendSpace2D.new()
	bs.min_space = Vector2(-1.0, -1.0)
	bs.max_space = Vector2(1.0, 1.0)
	bs.auto_triangles = true
	bs.sync = true
	_n_loco.clear()
	var points := [
		["Idle", Vector2(0.0, 0.0)],
		["Walk_Fwd", Vector2(0.0, 1.0)],
		["Walk_Bwd", Vector2(0.0, -1.0)],
		["Walk_Left", Vector2(-1.0, 0.0)],
		["Walk_Right", Vector2(1.0, 0.0)],
	]
	for i in range(points.size()):
		var node := AnimationNodeAnimation.new()
		node.animation = StringName("AS_Player_Female_Idle_None")
		bs.add_blend_point(node, points[i][1])
		bs.set_blend_point_name(i, points[i][0])
		_n_loco.append(node)

	_n_dodge = _make_clip_node("AS_Player_Female_DodgeForward")
	_n_reload = _make_clip_node("AS_Player_Female_Reload_AssaultRifle")
	for clip in [_n_dodge, _n_reload]:
		clip.use_custom_timeline = true
		clip.stretch_time_scale = true
	_n_dodge.timeline_length = maxf(FeelTuning.DASH_TIME, 0.01)
	_n_reload.timeline_length = 1.0
	_n_draw = _make_clip_node("AS_Player_Female_Draw_AssaultRifle")
	_n_hit = _make_clip_node("AS_Player_Female_Damage")

	var dodge_one := AnimationNodeOneShot.new()
	dodge_one.fadein_time = 0.04
	dodge_one.fadeout_time = 0.06
	var reload_one := AnimationNodeOneShot.new()
	reload_one.fadein_time = 0.06
	reload_one.fadeout_time = 0.10
	var draw_one := AnimationNodeOneShot.new()
	draw_one.fadein_time = 0.06
	draw_one.fadeout_time = 0.10
	var hit_one := AnimationNodeOneShot.new()
	hit_one.fadein_time = 0.03
	hit_one.fadeout_time = 0.12

	var blend := AnimationNodeBlendTree.new()
	blend.add_node("Locomotion", bs)
	blend.add_node("StrideRate", AnimationNodeTimeScale.new())
	blend.add_node("DodgeClip", _n_dodge)
	blend.add_node("ReloadClip", _n_reload)
	blend.add_node("DrawClip", _n_draw)
	blend.add_node("HitClip", _n_hit)
	blend.add_node("Dodge", dodge_one)
	blend.add_node("Reload", reload_one)
	blend.add_node("Draw", draw_one)
	blend.add_node("Hit", hit_one)
	blend.connect_node("StrideRate", 0, "Locomotion")
	blend.connect_node("Reload", 0, "StrideRate")
	blend.connect_node("Reload", 1, "ReloadClip")
	blend.connect_node("Draw", 0, "Reload")
	blend.connect_node("Draw", 1, "DrawClip")
	blend.connect_node("Hit", 0, "Draw")
	blend.connect_node("Hit", 1, "HitClip")
	blend.connect_node("Dodge", 0, "Hit")
	blend.connect_node("Dodge", 1, "DodgeClip")
	var downed_clip: String = _map.call("downed")
	_ensure_clip(downed_clip)
	_has_downed_clip = not downed_clip.is_empty() and player.has_animation(_anim_key(downed_clip))
	if _has_downed_clip:
		var downed_anim := _make_clip_node(_anim_key(downed_clip))
		downed_anim.use_custom_timeline = true
		downed_anim.stretch_time_scale = true
		downed_anim.timeline_length = 0.85
		blend.add_node("DownedClip", downed_anim)
		blend.add_node("DownedStart", AnimationNodeTimeSeek.new())
		blend.add_node("Downed", AnimationNodeBlend2.new())
		blend.connect_node("DownedStart", 0, "DownedClip")
		blend.connect_node("Downed", 0, "Dodge")
		blend.connect_node("Downed", 1, "DownedStart")
		blend.connect_node("output", 0, "Downed")
	else:
		blend.connect_node("output", 0, "Dodge")
	tree.tree_root = blend
	tree.anim_player = tree.get_path_to(player)
	tree.active = true

func _make_clip_node(clip: String) -> AnimationNodeAnimation:
	var node := AnimationNodeAnimation.new()
	node.animation = StringName(clip)
	return node

# ---------------------------------------------------------------- 方案 A：骨骼挂点
## 把 Weapon/Model 整棵子树 reparent 到 weapon_r 的 BoneAttachment3D 下。
## weapon.gd 的 @onready 引用（_model/_gun/_muzzle）是缓存节点而非路径，
## reparent 后开火 / 换弹 / 切枪 / 改装逻辑照常；Muzzle 一起跟到手上，弹道起点自动对齐。
## 模型前方与枪口均是 +Z；weapon_r 的枪口轴是 +X，不能把骨骼 -Z 当作前方。
## 局部轴校准保持不变；不同姿态由骨骼动画承担，不再单独转枪。
func _setup_weapon_socket(model: Node) -> void:
	var sk := _find_skeleton(model)
	if sk == null or _weapon == null:
		push_warning("POC_SOCKET: no skeleton / weapon, skip")
		return
	var wr_idx := sk.find_bone("weapon_r")
	if wr_idx < 0:
		push_warning("POC_SOCKET: skeleton missing weapon_r, skip")
		return

	_weapon_socket = BoneAttachment3D.new()
	_weapon_socket.name = "WeaponSocket"
	_weapon_socket.bone_name = "weapon_r"
	sk.add_child(_weapon_socket)

	var mount := Node3D.new()
	mount.name = "WeaponMount"
	# 标定的是骨骼局部坐标，不是准星世界方向。持续跟随手腕/换弹的完整旋转。
	mount.basis = Basis(Vector3.UP, PI * 0.5)
	_weapon_socket.add_child(mount)
	_weapon_mount = mount

	var weapon_node := _weapon as Node3D
	var weapon_model := weapon_node.get_node_or_null("Model") as Node3D
	if weapon_model == null:
		push_warning("POC_SOCKET: Weapon/Model missing, skip")
		return
	var old_world := weapon_model.global_position
	weapon_model.reparent(mount, false)
	weapon_model.transform = Transform3D(Basis.IDENTITY, RIFLE_MODEL_OFFSET)
	_weapon_model = weapon_model
	_gun_mesh = weapon_model.get_node("Gun") as Node3D
	_muzzle_node = weapon_model.get_node("Muzzle") as Node3D
	# 原鸭子枪械后坐力会独立移动/翻转 Model，枪离开人形手；骨骼模式不写这层。
	weapon_node.set("skeletal_model_pose", true)
	weapon_node.set("skeletal_visual", self)
	_refresh_weapon_muzzle(null)
	if not weapon_node.weapon_changed.is_connected(_refresh_weapon_muzzle):
		weapon_node.weapon_changed.connect(_refresh_weapon_muzzle)
	weapon_node.build_changed.connect(_refresh_m4_support)
	# 兼容已有诊断节点。这个标记仅表示 weapon_r 原点，不代表实际枪柄或 IK。
	_grip_target = Marker3D.new()
	_grip_target.name = "GripIKTarget"
	_grip_target.position = -_grip_compensation
	weapon_model.add_child(_grip_target)
	print("POC_SOCKET ready: bone=weapon_r old=%s local_model=%s version=%s" % [
		str(old_world), str(RIFLE_MODEL_OFFSET), VERSION])

func _refresh_weapon_muzzle(_build: Variant) -> void:
	if _weapon == null or _weapon_mount == null:
		return
	var build: Object = _weapon.call("get_build")
	_refresh_m4_support(build)
	if build == null:
		return
	var data: WeaponData = build.get("data")
	if data == null:
		return
	_has_support_grip = RIFLE_GRIPS.has(data.id) and build.get("assembly") == null
	var offset := RIFLE_MODEL_OFFSET
	if _has_support_grip:
		offset = RIFLE_GRIPS[data.id][0]
		_support_grip = RIFLE_GRIPS[data.id][1]
	var field := _weapon.get("field_visual") as Node3D
	if field != null:
		field.call("bind_actor", _sk)
		offset = -Vector3(field.call("appearance_anchor", ^"A05/GripContact_R"))
		_support_grip = field.call("appearance_anchor", ^"A04/SupportContact_L")
		_has_support_grip = true
	_weapon_model.position = offset
	_grip_compensation = offset
	if _grip_target != null:
		_grip_target.position = -offset
	if build.get("assembly") != null:
		return
	var muzzle := _weapon_mount.get_node_or_null("Model/Muzzle") as Node3D
	if data != null and muzzle != null:
		# 复用项目已有的逐枪网格枪口定位，不能继续用所有枪共用的 (0,0.1,0.4)。
		muzzle.position = data.get_socket(WeaponDefs.SlotType.MUZZLE).origin

func _refresh_m4_support(build: Variant) -> void:
	if _weapon_model != null:
		_m4_support.configure(build, _weapon_model, _weapon.get("field_visual") as Node3D)


func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var found := _find_skeleton(c)
		if found != null:
			return found
	return null

# ---------------------------------------------------------------- 工具
func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_player(c)
		if found != null:
			return found
	return null

func _bind_materials(root: Node) -> void:
	var bound := 0
	for mi in _find_meshes(root):
		if mi.mesh == null:
			continue
		for surface in range(mi.mesh.get_surface_count()):
			if surface >= MATERIALS.size():
				break
			var mat := load(MODEL_MATERIAL_DIR + MATERIALS[surface] + ".tres") as Material
			if mat != null:
				mi.set_surface_override_material(surface, mat)
				bound += 1
			else:
				push_error("POC_SWAP material load failed: " + MATERIALS[surface])
	print("POC_SWAP materials bound=%d mesh_surfaces=%d" % [bound, _surface_total(root)])

func _surface_total(root: Node) -> int:
	var total := 0
	for mi in _find_meshes(root):
		if mi.mesh != null:
			total += mi.mesh.get_surface_count()
	return total

func _find_meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_find_meshes(c))
	return out
