extends RefCounted
## AID.2 感知：A-07 视觉（视锥 / 距离 / 遮挡 / 光照与夜视）+ A-08 听觉（NoiseBus）+ A-09 道具倍率。
##
## 参数全部来自 enemies.json 预设（EnemyDefs），公式：
##   有效视距 = sightDistance × 光照系数 × 姿态系数 × sense_mult.x
##     光照系数 = clamp(光照 + nightVisionAbility × (1 - 光照), 0.15, 1)
##     姿态：目标蹲伏 ×0.7、冲刺 ×1.15
##   视锥 = sightAngle（全角；360 = 全向）；CLOSE_RANGE 内不看朝向直接察觉
##   遮挡 = 眼高 → 目标胸高的物理射线（只打关卡静态层 bit0）
##   察觉累积：awareness += dt / detect_time，
##     detect_time = reactionTime × (1 + 0.5 × 距离 / 有效视距) × 夜间反应系数
##     夜间反应系数在光照 0.6 → 0.1 之间从 1 线性过渡到 nightReactionTimeFactor
##   丢失：看不见后 awareness 按 forgetTime 线性衰减到 0
##   听觉：NoiseBus.heard_by(位置, hearingAbility × sense_mult.y)，自己的枪声不算

const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")

const CLOSE_RANGE := 2.5
const LOS_MASK := 1
const CROUCH_MULT := 0.7
const SPRINT_MULT := 1.15
## 听到的声音响度低于它就当没听见（脚步在 20 m 外 ≈ 0.4）
const HEAR_THRESHOLD := 0.35

var cfg: Dictionary = {}
var host: Node3D = null
var eye_height := 1.15
## A-09：耳机 / 夜视仪等道具对 (视觉, 听觉) 的倍率
var sense_mult := Vector2.ONE

var target: Node3D = null
var awareness := 0.0
var seeing := false
var last_seen_pos := Vector3.INF
var last_seen_time := -INF
var last_seen_vel := Vector3.ZERO
var heard: Dictionary = {}
## 本次计算的有效视距 / 视锥半角（调试画锥用）
var eff_dist := 0.0
var half_angle := PI
var ignore_sources: Array = []


func _init(p_cfg: Dictionary, p_host: Node3D) -> void:
	cfg = p_cfg
	host = p_host
	half_angle = deg_to_rad(EnemyDefs.f(cfg, "sightAngle")) * 0.5


func light_factor(light: float) -> float:
	var nv := EnemyDefs.f(cfg, "nightVisionAbility")
	return clampf(light + nv * (1.0 - light), 0.15, 1.0)


func night_reaction(light: float) -> float:
	var k := clampf((0.6 - light) / 0.5, 0.0, 1.0)
	return lerpf(1.0, EnemyDefs.f(cfg, "nightReactionTimeFactor"), k)


func base_sight(light: float) -> float:
	# S-56：天气（vision_mult）× 昼夜（phase_mult）再叠一层。两者是相乘的两层：
	# 暴雨夜里既受雨幕影响又受夜色影响，不是取小的那个。
	return EnemyDefs.f(cfg, "sightDistance") * light_factor(light) * sense_mult.x \
		* weather_vision_mult()


## 天气 × 相位的视觉联合修正。没有天气服务时按晴天白天（两个都 =1）返回，
## 工具场景 / 单测的行为不变。
func weather_vision_mult() -> float:
	return clampf(WeatherService.coeff_global("vision_mult", 1.0) \
		* WeatherService.phase_mult_global(), 0.05, 1.0)


## 一次完整感知。candidates = 可能的敌对目标（已按阵营筛过）
func update(dt: float, light: float, candidates: Array) -> void:
	var me := host.global_position
	var eye := me + Vector3(0.0, eye_height, 0.0)
	var fwd := Vector3(sin(host.rotation.y), 0.0, cos(host.rotation.y))
	var base := base_sight(light)
	eff_dist = base
	# S-56：雨幕 / 夜色顺带把视锥收窄一点（"命中权重"）。只对有朝向的单位收：
	# sightAngle=360 的全向单位跳过锥判定，收了反而会漏看侧面的人。
	var wmult := weather_vision_mult()
	var half := half_angle
	if half < PI - 0.01:
		half = maxf(half * (0.5 + 0.5 * wmult), 0.15)
	var best: Node3D = null
	var best_d := INF
	var best_eff := base
	for c in candidates:
		var t := c as Node3D
		if t == null or not is_instance_valid(t) or _is_dead(t):
			continue
		# 安全区内的玩家 / 目标对敌方 AI 不可感知，避免它们沿着最后已知位置
		# 贴到边界上反复重锁。
		if RaidZone.in_safe(t.global_position):
			continue
		var to := t.global_position - me
		var d := Vector2(to.x, to.z).length()
		var eff := base * _posture_mult(t)
		if d > eff:
			continue
		if d > CLOSE_RANGE and half < PI - 0.01:
			var flat := Vector3(to.x, 0.0, to.z).normalized()
			if fwd.angle_to(flat) > half:
				continue
		if not has_los(eye, t.global_position + Vector3(0.0, 1.0, 0.0), t):
			continue
		# 优先已经锁定的目标，其次最近的
		var score := d - (3.0 if t == target else 0.0)
		if score < best_d:
			best_d = score
			best = t
			best_eff = eff
	seeing = best != null
	if seeing:
		if best != target:
			target = best
		var d := host.global_position.distance_to(best.global_position)
		var detect := EnemyDefs.f(cfg, "reactionTime") * (1.0 + 0.5 * d / maxf(best_eff, 0.1)) * night_reaction(light)
		awareness = minf(awareness + dt / maxf(detect, 0.05), 1.0)
		last_seen_pos = best.global_position
		last_seen_time = _now()
		last_seen_vel = best.get("velocity") as Vector3 if "velocity" in best else Vector3.ZERO
	else:
		awareness = maxf(awareness - dt / maxf(EnemyDefs.f(cfg, "forgetTime"), 0.1), 0.0)
		if awareness <= 0.0 and _now() - last_seen_time > EnemyDefs.f(cfg, "forgetTime"):
			target = null
	_hear()


func _hear() -> void:
	var hearing := EnemyDefs.f(cfg, "hearingAbility") * sense_mult.y
	var all := NoiseBus.heard_by(host.global_position, hearing, ignore_sources)
	heard = {}
	for h in all:
		var hit := h as Dictionary
		if RaidZone.in_safe(hit["pos"] as Vector3):
			continue
		if float(hit["loudness"]) >= HEAR_THRESHOLD:
			heard = hit
			break


## 被打 / 队友报点时直接把目标位置写进来（不算"看见"）
func notify(pos: Vector3, who: Node3D = null, boost := 1.0) -> void:
	if RaidZone.in_safe(pos):
		return
	if who != null and is_instance_valid(who):
		target = who
	last_seen_pos = pos
	last_seen_time = _now()
	awareness = clampf(maxf(awareness, boost), 0.0, 1.0)


## 安全区目标专用：清掉视觉 / 听觉 / 最后位置，让状态机可以无残留地回巢。
func forget() -> void:
	target = null
	awareness = 0.0
	seeing = false
	last_seen_pos = Vector3.INF
	last_seen_time = -INF
	last_seen_vel = Vector3.ZERO
	heard = {}


func seen_ago() -> float:
	return _now() - last_seen_time


func has_los(from: Vector3, to: Vector3, ignore_target: Node = null) -> bool:
	var w := host.get_world_3d()
	if w == null:
		return true
	if SmokeCloud.blocks_segment(host.get_tree(), from, to):
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to, LOS_MASK)
	var ex: Array[RID] = []
	if host is CollisionObject3D:
		ex.append((host as CollisionObject3D).get_rid())
	if ignore_target is CollisionObject3D:
		ex.append((ignore_target as CollisionObject3D).get_rid())
	q.exclude = ex
	return w.direct_space_state.intersect_ray(q).is_empty()


func _posture_mult(t: Node) -> float:
	if t.has_method("is_crouching") and bool(t.call("is_crouching")):
		return CROUCH_MULT
	if "_sprinting" in t and bool(t.get("_sprinting")):
		return SPRINT_MULT
	return 1.0


static func _is_dead(t: Node) -> bool:
	if t.has_method("is_dead"):
		return bool(t.call("is_dead"))
	if "alive" in t:
		return not bool(t.get("alive"))
	return false


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001
