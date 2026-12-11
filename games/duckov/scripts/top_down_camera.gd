extends Camera3D
class_name TopDownCamera
## 俯视角锁视角相机：俯角与朝向固定，只做位置跟随（带阻尼），不参与任何旋转输入。
##
## 投影可以在透视 / 正交之间切换。俯视视角要"等距感"，靠的是拉远距离 + 收小
## FOV（透视变形随之变小）；正交则彻底没有透视变形。切到正交时按
## distance * tan(fov/2) 换算 size，所以两种投影的取景范围一致。
##
## 当前默认照《逃离鸭科夫》的观感调：俯角 62°、FOV 35，俯视更强但保留透视。
##
## F-11：这些数的真相源是 `data/tuning/feel.tres`（`CAMERA_DISTANCE_FOOT 19` /
## 俯角 / FOV / 阻尼）。`_ready()` 里 `use_feel_table` 为真时用表里的值盖一遍，
## 改表即改相机，不用再翻 @export。

@export var target: Node3D = null
## 关掉后就完全按上面 @export 的值跑（回归测试比"表 vs 导出值"时用）。
@export var use_feel_table := true
@export var pitch_degrees := -62.0
## 机位绕世界 Y 轴的水平偏转（度）：0 = 正对建筑正面，只能看到一面墙 ——
## 俯视机位在 yaw=0 时视线正对 -Z，法线朝 ±X 的那类墙被压成一条线，
## 屏幕面积正好是 0（tools/_wall_view.gd 实测：485,-650 处 246 m² / 0 m²）。
## 调到 30 之后画面里的世界顺时针转 30°，两类墙同时摊开（213 m² / 59 m²），
## 一栋楼能看到正面和侧面两堵墙，也不再"横平竖直"。
## 正值 = 机位往 +X 侧摆、画面内容顺时针歪；想要反过来就把值取负（-30）。
## 俯角和距离不变，只改水平方位。
## 注意：改这个值会同时改 WASD 的世界方向（见 Player.set_view_yaw），
## 保证 W 键在屏幕上永远是"往上走"。
@export var yaw_degrees := 30.0
@export var distance := 19.0
@export var follow_damping := 6.0
## 机位距离变化的阻尼（瞄具拉远 / 上下车都走这条）：越大越快到位
@export var distance_damping := 5.0
@export var aim_lead := 0.6
@export var fov_degrees := 35.0
@export var orthographic := false
## 正交的半高（米）。<= 0 时按透视取景自动换算，切换投影画面大小不变。
@export var ortho_size := 0.0
@export var shake_decay := 2.6
@export var shake_max := 0.5
## 相机不穿墙（F-16）：从焦点往机位打一条射线，撞到东西就把机位拉到撞点前面。
@export var avoid_clipping := true
var cutaway_exclusions: Array[RID] = []
## 被挡体收近时的阻尼（收近比推远快，免得镜头在两帧之间钻进几何体）。
@export var clip_in_damping := 9.0
## 恢复默认机位的阻尼（比收近慢）：走到"挡 / 不挡"边界上时，镜头是缓慢推回去
## 而不是每帧在拉近与复位之间弹。
@export var clip_out_damping := 3.5
## 恢复默认机位之前，"没有挡体"要连续保持这么久（秒）。瞄准点会被 aim_lead 推动、
## 角色也会贴着墙蹭，射线每帧的命中距离在临界值上下跳；没有这个保持时间，镜头就会
## 19 m ↔ 最近机位之间反复弹，也就是画面忽大忽小的鬼畜。
@export var clip_hold := 0.2

var _offset := Vector3.ZERO
var _smooth_target := Vector3.ZERO
var _initialized := false
var _aim_point := Vector3.ZERO
var _shake := 0.0
var _distance_target := -1.0
## 防穿墙之后实际用的机位距离（带阻尼），< 0 = 还没算过。
var _clip_dist := -1.0
## 连续"没有挡体"已经多久了，用来配合 clip_hold 把临界抖动滤掉。
var _clip_clear := 0.0
## 正在做上下车过渡（F-17）：这一段用 `CAM_MOUNT_DAMPING`，比平时稍快一点。
var _mounting := false

## 震动来源（F-15）：开火 / 受击 / 爆炸三种幅度不一样，别一律当成开火。
const SHAKE_FIRE := &"fire"
const SHAKE_HIT := &"hit"
const SHAKE_EXPLODE := &"explode"


func _ready() -> void:
	near = 0.1
	far = 800.0
	_apply_feel()
	_update_offset()


## F-11：把手感表里的相机参数盖到 @export 上。表里的数和默认值一致，
## 所以开着也不会改变观感，只是把真相源挪到了 .tres。
func _apply_feel() -> void:
	if not use_feel_table:
		return
	pitch_degrees = FeelTuning.CAM_PITCH
	yaw_degrees = FeelTuning.CAM_YAW
	distance = FeelTuning.CAM_DISTANCE
	follow_damping = FeelTuning.CAM_FOLLOW_DAMPING
	distance_damping = FeelTuning.CAM_DISTANCE_DAMPING
	aim_lead = FeelTuning.CAM_AIM_LEAD
	fov_degrees = FeelTuning.CAM_FOV
	shake_decay = FeelTuning.SHAKE_DECAY
	shake_max = FeelTuning.SHAKE_MAX
	avoid_clipping = FeelTuning.CAM_COLLIDE
	clip_in_damping = FeelTuning.CAM_CLIP_IN_DAMPING
	clip_out_damping = FeelTuning.CAM_CLIP_OUT_DAMPING
	clip_hold = FeelTuning.CAM_CLIP_HOLD


func _update_offset() -> void:
	var pitch := deg_to_rad(pitch_degrees)
	var yaw := deg_to_rad(yaw_degrees)
	# 先按俯角算出"离目标多远、多高"，再把水平那一段绕 Y 轴摆过去。
	# 只转水平分量，俯角因此不变，建筑物依然是从上往下看。
	var horiz := cos(-pitch) * distance
	_offset = Vector3(sin(yaw) * horiz, sin(-pitch) * distance, cos(yaw) * horiz)
	_apply_projection()


func _apply_projection() -> void:
	if orthographic:
		projection = Camera3D.PROJECTION_ORTHOGONAL
		# 正交下近平面贴太近会把高于相机的建筑切掉，留足余量
		near = 0.05
		if ortho_size > 0.0:
			size = ortho_size
		else:
			size = distance * tan(deg_to_rad(fov_degrees) * 0.5)
	else:
		projection = Camera3D.PROJECTION_PERSPECTIVE
		near = 0.1
		fov = fov_degrees


func set_aim_point(p: Vector3) -> void:
	_aim_point = p


## 开车时把镜头拉远一点（看得见前方的路），俯角与朝向保持不变。
func set_distance(d: float) -> void:
	distance = d
	_distance_target = d
	_update_offset()


## 只改目标距离，实际机位在 _process 里按 distance_damping 追过去，
## 免得右键开镜 / 下车的瞬间画面"跳"一下。
## `mounting` = 这是一次上下车过渡（F-17），走 `CAM_MOUNT_DAMPING` 那一档。
func set_distance_target(d: float, mounting := false) -> void:
	_distance_target = d
	if mounting:
		_mounting = true


## 当前水平偏转（弧度）。玩家移动方向和小地图箭头都按它一起转，
## 免得"屏幕上的上"和"W 键走的上"不是同一个方向。
func yaw_rad() -> float:
	return deg_to_rad(yaw_degrees)

## Explicit teleports in the gallery should not sweep the camera across other exhibits.
func snap_follow(at:Vector3) -> void:
	_smooth_target=at
	_initialized=true
	global_position=at+_offset
	look_at(at,Vector3.UP)
	reset_physics_interpolation()

## 给镜头一点短促的抖动。F-15：来源分三档，受击和爆炸比开火更狠，
## 但都按 `shake_max` 封顶，免得连锁爆炸把画面甩飞。
func add_shake(amount: float, source: StringName = SHAKE_FIRE) -> void:
	# U-12 辅助项：设置里关掉屏幕震动就直接不叠加
	if not SettingsStore.screen_shake:
		return
	var scale := 1.0
	match source:
		SHAKE_HIT:
			scale = FeelTuning.SHAKE_HIT_SCALE
		SHAKE_EXPLODE:
			scale = FeelTuning.SHAKE_EXPLODE_SCALE
		_:
			scale = FeelTuning.SHAKE_FIRE_SCALE
	_shake = minf(_shake + amount * scale, shake_max)


func shake_source_scale(source: StringName) -> float:
	match source:
		SHAKE_HIT:
			return FeelTuning.SHAKE_HIT_SCALE
		SHAKE_EXPLODE:
			return FeelTuning.SHAKE_EXPLODE_SCALE
		_:
			return FeelTuning.SHAKE_FIRE_SCALE


func _process(delta: float) -> void:
	if target == null:
		return
	_step_distance(delta)
	var want := target.global_position
	if not _initialized:
		_smooth_target = want
		_initialized = true
	if aim_lead > 0.0 and _aim_point != Vector3.ZERO:
		var lead := _aim_point - want
		lead.y = 0.0
		if lead.length() > 0.001:
			want += lead.normalized() * min(aim_lead, lead.length())
	var t := 1.0 - exp(-follow_damping * delta)
	_smooth_target = _smooth_target.lerp(want, t)
	var full := _offset.length()
	var pos := _smooth_target + _offset
	if full > 0.001:
		var keep := _step_clip(delta, full)
		if keep < full - 0.001:
			pos = _smooth_target + (_offset / full) * keep
	if _shake > 0.0001:
		_shake = maxf(0.0, _shake - shake_decay * delta * (0.4 + _shake))
		var s := _shake
		pos += Vector3(randf_range(-s, s), randf_range(-s, s) * 0.6, randf_range(-s, s))
	global_position = pos
	look_at(_smooth_target, Vector3.UP)
	rotation.z = 0.0


## 相机不穿墙（F-16）。俯视机位在屋檐 / 树冠下会直接穿进几何体里，
## 露出天花板背面甚至看到屋子外面；这里从焦点往机位打一条球射线，
## 撞到东西就把机位收到撞点前 CAM_COLLIDE_RADIUS，但不比"最近机位"更近
## （见 _nearest_allowed）。这一版刻意收得很保守：挡点比最近机位还近就完全不动
## 镜头，交给遮挡系统把挡体淡出 —— 否则靠近建筑、进屋子都会变成画面放大。
func _avoid_clipping(pos: Vector3) -> Vector3:
	var full := pos.distance_to(_smooth_target)
	if full <= 0.001:
		return pos
	var dir := (pos - _smooth_target) / full
	var keep := _clip_distance(_smooth_target, dir, full)
	if keep >= full - 0.001:
		return pos
	return _smooth_target + dir * keep


## 目标机位距离：没有挡体就是 full，有挡体就收到挡点前面一点。
func _clip_distance(focus: Vector3, dir: Vector3, full: float) -> float:
	var world := get_world_3d()
	if world == null:
		return full
	var nearest := _nearest_allowed(full)
	var excludes := _target_excludes()
	# 焦点可能正落在某个碰撞体里（贴着停的车 / 贴着墙 / 就是自己跟随的对象），
	# 那种射线在 0 m 处就命中，机位会被夹到最近机位，画面一下子怼到角色脸上。
	# 挡点比最近机位还近时，拉过去也没有意义（机位照样在遮挡体后面），
	# 所以把这个挡体丢掉再往后找，后面还有真墙就照旧收机位。
	for _i in 4:
		var q := PhysicsRayQueryParameters3D.create(focus, focus + dir * full)
		q.collision_mask = FeelTuning.CAM_COLLIDE_MASK
		q.collide_with_areas = false
		q.collide_with_bodies = true
		q.exclude = excludes
		var hit := world.direct_space_state.intersect_ray(q)
		if hit.is_empty():
			return full
		var blocked_at: float = focus.distance_to(hit["position"] as Vector3)
		var want := blocked_at - FeelTuning.CAM_COLLIDE_RADIUS
		if want >= nearest:
			return clampf(want, nearest, full)
		excludes.append((hit["collider"] as CollisionObject3D).get_rid())
	return full


## 防穿墙允许的最近机位：按当前机位距离的比例算，同时不低于 CAM_MIN_DISTANCE。
## 这一条决定"靠近建筑到底放大多少"：挡点比它还近就完全不动镜头（保持默认机位，
## 交给遮挡系统把挡体淡出）；挡点在它与默认机位之间才收一点点，最多 1 / CAM_MIN_RATIO
## 倍，所以贴墙走、进屋子都不会再有明显的拉近。
func _nearest_allowed(full: float) -> float:
	return maxf(FeelTuning.CAM_MIN_DISTANCE, full * FeelTuning.CAM_MIN_RATIO)


## 目标机位距离 → 实际机位距离（F-16 修"鬼畜"的那一环）：收近快、推远慢，
## 而且"没挡体"要连续保持 clip_hold 这么久才往回推。瞄准点被 aim_lead 推动、
## 角色贴着墙蹭的时候，射线命中距离会在临界值上下跳，没有这两个缓冲镜头就会
## 在最近机位与默认机位之间逐帧弹来弹去。
func _step_clip(delta: float, full: float) -> float:
	if not avoid_clipping:
		_clip_dist = full
		return full
	var want := _clip_distance(_smooth_target, _offset / full, full)
	if _clip_dist < 0.0:
		_clip_dist = want
	elif want < _clip_dist - 0.001:
		_clip_clear = 0.0
		_clip_dist = lerpf(_clip_dist, want, 1.0 - exp(-clip_in_damping * delta))
	elif want > _clip_dist + 0.001:
		_clip_clear += delta
		if _clip_clear < clip_hold:
			return _clip_dist
		_clip_dist = lerpf(_clip_dist, want, 1.0 - exp(-clip_out_damping * delta))
		if absf(_clip_dist - want) < 0.01:
			_clip_dist = want
	else:
		_clip_clear = 0.0
		_clip_dist = want
	return clampf(_clip_dist, 0.0, full)


## 防穿墙射线要忽略"被跟随的那个对象自己"：骑乘时焦点就在车体里，不排除就会命中
## 车自己。角色脚边那些没在跟随的碰撞体（旁边停着的车、贴身的墙角）由
## _avoid_clipping 里"挡点比最近机位还近就丢掉"那一段兜住。墙、屋顶、地形照旧
## 会挡镜头，F-16 不穿墙的功能没丢。
func _target_excludes() -> Array[RID]:
	var out: Array[RID] = []
	out.append_array(cutaway_exclusions)
	if target == null or not is_instance_valid(target):
		return out
	_collect_collision_rids(target, out)
	return out


func _collect_collision_rids(node: Node, out: Array[RID]) -> void:
	if node is CollisionObject3D:
		out.append((node as CollisionObject3D).get_rid())
	for child in node.get_children():
		_collect_collision_rids(child, out)


func _step_distance(delta: float) -> void:
	if _distance_target < 0.0 or is_equal_approx(distance, _distance_target):
		return
	# F-17：上下车那一段用单独的阻尼，比开镜收放快一点
	var damping := FeelTuning.CAM_MOUNT_DAMPING if _mounting else distance_damping
	var t := 1.0 - exp(-damping * delta)
	distance = lerpf(distance, _distance_target, t)
	if absf(distance - _distance_target) < 0.01:
		distance = _distance_target
		_mounting = false
	# 基准距离在变（开镜 / 上下车）：防穿墙的保持计时跟着放行，免得两套阻尼叠在一起
	# 让镜头的推拉慢半拍。
	_clip_clear = maxf(_clip_clear, clip_hold)
	_update_offset()
