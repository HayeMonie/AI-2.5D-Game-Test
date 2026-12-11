extends RefCounted
## 载具固定翼飞行层（V-65 ｜ vehicle_jet）：喷气机的滑跑起飞、空速升力、失速与巡航。
##
## 与 `VehicleFlight`（直升机）对等的**独立**层：顶层 `def.fixed_wing` 是分流开关，
## `Vehicle._physics_process` 优先判它，jet 永不进 `VehicleFlight.drive()` 的直升机
## 状态机（不能悬停、不按空格原地拔起）。固定翼数值全部来自独立的 `jet` 字典；
## `def.flight` 只放 `{"fixed_wing": true}` 作「飞行器」标记（GM 刷机坪 / 商店停机坪
## / UI 落点文案都读它），数值一个都不塞进去。
##
## 状态仍挂在车身的 `_flight` 字典（键 phase / altitude / vario），phase 整数与
## `VehicleFlight.Phase` 对齐 —— 于是 `VehicleFlight.altitude / phase_name / airborne /
## is_grounded / phase_by_name` 那批纯读数不用改一行就能复用，HUD、V-57 登离机门禁、
## V-61 联机飞行读数全部天然兼容。这里只接管「位移怎么算」。
##
## 固定翼玩法（Foxhole 式滑跑起飞）：接地给油门沿跑道加速，地速到 `rotate_speed`
## 且前方 `runway_clear` 内无障碍才抬轮离地；空中升力靠空速维持，空速掉到
## `stall_speed` 以下就强制失速下沉（固定翼不能悬停）；松油门靠空气阻力慢慢减速。

## 升降输入动作名沿用直升机那组（project.godot 已配键位），不改 InputMap。
const LIFT_UP := "heli_lift_up"
const LIFT_DOWN := "heli_lift_down"
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")

## 往下探地面 / 往前探跑道的射线长度与阈值
const DOWN_PROBE := 500.0
## V-67 ｜ 接地容差要盖过「机坪厚度 + 物理解算的抬升」：机坪平台本身没有碰撞体，
## 买车刷在 PAD_THICK(0.18) 上，move_and_slide 的 depenetration 还会再把车顶
## 高约 0.1 m。原来 0.25 会被这一下顶过去，静止的车被判成「离地失速」。
const GROUND_EPS := 0.45

## phase 整数与 `VehicleFlight.Phase` 对齐（GROUNDED=0 / CLIMB=2 / CRUISE=3 /
## DESCEND=4 / TOUCHDOWN=5）。⚠ 这里刻意复用整数而不是新枚举：读数是
## `VehicleFlight.phase_name(v)`，换一套编号 HUD / 联机就对不上了。
const PH_GROUNDED := 0
const PH_CLIMB := 2
const PH_CRUISE := 3
const PH_DESCEND := 4
const PH_TOUCHDOWN := 5


# ---------------------------------------------------------------- 判定与读数

## 是不是固定翼（vehicle.gd 的分流开关）。地面档与直升机一律 false。
static func is_fixed_wing(v) -> bool:
	return bool(v.def.get("fixed_wing", false))


## 读 `jet` 字典的数值，一律带 fallback —— 表里没配的键退回现状值，不崩。
static func cfg(v, key: String, fallback: float) -> float:
	var j := v.def.get("jet", {}) as Dictionary
	return float(j.get(key, fallback))


# ---------------------------------------------------------------- 初始化

static func init(v) -> void:
	# 复用同一份 `_flight` 字典：`VehicleFlight` 的纯读数函数（altitude / phase_name /
	# airborne / is_grounded）直接读它，jet 不必另起一份状态、也不用改 vehicle.gd 转发。
	v._flight = {
		"phase": PH_GROUNDED,
		"altitude": 0.0,
		"vario": 0.0,
		"throttle": 0.0,
		"gamma": 0.0,
		"bank": 0.0,
		"stalled": false,
		"takeoff_roll": 0.0,
		"runway_heading": float(v._heading),
	}
	# 固定翼同样不吃 grounded 那套地板吸附：垂直方向由这一层全权给速度。
	v.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	v.floor_snap_length = 0.0


# ---------------------------------------------------------------- 每帧位移

## V-66 ｜ Foxhole 式固定翼手感：
##   · W / S 推拉**油门杆**（松手保持当前档位，HUD 显示百分比），不是按住才有推力；
##     油门收到 0 还按 S = 地面刹车 / 空中减速板。
##   · 空速由能量方程积分：推力 − 二次阻力 − 爬升的重力分量 − 压坡度转弯的诱导阻力，
##     所以爬升掉速、俯冲加速、急转弯会把速度吃掉，满油门平飞极速 = `speed`。
##   · A / D 是**压坡度**，不是直接转机头：坡度按 `roll_rate` 建立，转弯角速度
##     = g·turn_g·tan(坡度) / 空速 —— 慢速转得急、高速转得大，松手先改平再停转。
##   · 空格 / C 拉 / 推杆改航迹角（`pitch_rate` 渐变），爬升率 = 空速 × sin(航迹角)。
##   · 空速跌破 `stall_speed` 失速：机头自己往下掉、舵效变差、额外下沉，
##     必须靠俯冲把速度攒回来才能改出 —— 固定翼不能悬停。
static func drive(v, delta: float) -> void:
	var f: Dictionary = v._flight
	var driver := v._seats[0] as Node if v._seats.size() > 0 else null
	# V-67 ｜ 没人坐在驾驶席 = 停机：不读全局按键、不抬头、不失速、收油门，
	# 只让残余速度摩擦滑停。以前无人时照样跑完整套飞行积分：机坪平台没有碰撞体，
	# 车被刷在 PAD_THICK(0.18) 高处又被物理解算顶起，离地高度越过 GROUND_EPS
	# 就被判「空中失速」，失速自动下俯的 -g·sin(gamma) 变成水平推力 ——
	# 买完车它会在机坪上自己加速跑走。
	var unmanned := driver == null or not is_instance_valid(driver)
	if unmanned and int(f.get("phase", PH_GROUNDED)) == PH_GROUNDED \
			and absf(float(v._speed)) < 0.1 and _ground_clearance(v) <= GROUND_EPS + 0.1:
		_idle(v, delta)
		return
	var inp := Vector2.ZERO
	if not unmanned:
		inp = driver.get_drive_input()
	var lift := 0.0 if unmanned else _lift_input(v, driver)
	var g := cfg(v, "gravity", 9.8)
	# 固定翼自带推力模型（不吃地面车那套部件 / 天气 / 载重乘区）
	var mx := maxf(float(v.def.get("speed", 55.0)), 1.0)

	# ① 油门杆：松手保持，油尽时杆位还在但发动机不出力
	var thr := float(f.get("throttle", 0.0))
	var thr_rate := cfg(v, "throttle_rate", 1.2)
	if inp.y > 0.01:
		thr += thr_rate * inp.y * delta
	elif inp.y < -0.01:
		thr -= thr_rate * (-inp.y) * delta
	thr = clampf(thr, 0.0, 1.0)
	if unmanned:
		# 弃机后切断推力，但空速、航迹、失速和撞击继续解算，不能凭空停在空中。
		thr = 0.0
	var braking := inp.y < -0.01 and thr <= 0.0
	var power := thr if v.fuel > 0.0 else 0.0

	var phase_now := int(f.get("phase", PH_GROUNDED))
	var alt := _ground_clearance(v)
	var on_ground := phase_now in [PH_GROUNDED, PH_TOUCHDOWN] and _ground_contact(v)
	var spd := maxf(float(v._speed), 0.0)
	var settling := phase_now in [PH_GROUNDED, PH_TOUCHDOWN] and alt <= GROUND_EPS + 0.1 \
		and spd < cfg(v, "rotate_speed", 24.0) and not on_ground
	var gamma := float(f.get("gamma", 0.0))
	var bank := float(f.get("bank", 0.0))
	var stall := cfg(v, "stall_speed", 16.0)
	var max_bank := deg_to_rad(cfg(v, "max_bank", 60.0))
	var recover := maxf(cfg(v, "stall_recover_speed", 18.0), stall)
	var stalled := not on_ground and not settling and spd < (recover if bool(f.get("stalled", false)) else stall)
	var roll_distance := float(f.get("takeoff_roll", 0.0))
	var runway_heading := float(f.get("runway_heading", v._heading))

	# ② 纵向能量
	var thrust_max := cfg(v, "throttle_accel", 16.0)
	var drag_c := thrust_max / (mx * mx)
	# V-67 ｜ 重力沿航迹的分量只在真正离地时做功。贴着地面时 gamma 即便为负
	# （失速残留 / 被物理解算顶起来的那一帧）也不能把重力算成水平推力，
	# 否则静止的飞机会被自己的「俯冲」推着在机坪上跑。
	var acc := thrust_max * power - drag_c * spd * spd
	if on_ground:
		if spd > 0.0:
			acc -= cfg(v, "roll_friction", 0.6)
		if braking or unmanned:
			acc -= cfg(v, "brake_decel", 12.0)
	else:
		acc -= g * sin(gamma)
		if braking:
			acc -= cfg(v, "airbrake_decel", 6.0)
		var bank_r := absf(bank) / maxf(max_bank, 0.01)
		acc -= cfg(v, "turn_bleed", 4.0) * bank_r * bank_r
	spd = clampf(spd + acc * delta, 0.0, mx * 1.3)
	stalled = not on_ground and not settling and spd < (recover if stalled else stall)

	# ③ 横滚 + 协调转弯（地面走前轮转向）
	var roll_rate := deg_to_rad(cfg(v, "roll_rate", 140.0))
	var turn := clampf(inp.x, -1.0, 1.0)
	if on_ground:
		bank = move_toward(bank, 0.0, roll_rate * delta)
		if absf(turn) > 0.01 and spd > 0.3:
			var rot_spd := maxf(cfg(v, "rotate_speed", 24.0), 0.1)
			var taxi := deg_to_rad(cfg(v, "taxi_turn", 50.0)) \
				* clampf(1.0 - spd / rot_spd * 0.8, 0.15, 1.0)
			v._heading -= taxi * turn * delta
	else:
		var roll_response := cfg(v, "roll_return_rate", cfg(v, "roll_rate", 140.0)) \
			if absf(turn) < 0.01 else cfg(v, "roll_rate", 140.0)
		bank = move_toward(bank, turn * max_bank, deg_to_rad(roll_response) * (0.5 if stalled else 1.0) * delta)
		var w := g * cfg(v, "turn_g", 2.0) * tan(bank) / maxf(spd, stall)
		var wmax := deg_to_rad(cfg(v, "max_turn_rate", 60.0))
		w = clampf(w, -wmax, wmax) * (0.4 if stalled else 1.0)
		v._heading -= w * delta
	v._heading = wrapf(float(v._heading), -PI, PI)
	v.rotation.y = v._heading
	var fwd := Vector3(sin(v._heading), 0.0, cos(v._heading))

	# ④ 俯仰 / 航迹角
	var pitch_rate := deg_to_rad(cfg(v, "pitch_rate", 28.0))
	var climb_ang := deg_to_rad(cfg(v, "climb_angle", 16.0))
	var dive_ang := deg_to_rad(cfg(v, "dive_angle", 28.0))
	if on_ground:
		# 滑跑段：速度不到 rotate_speed、或前方跑道有障碍，就别想离地。
		# 3×3 车位根本跑不起来 —— 这正是 jet 必须落机坪 / 被识别为飞行器的原因。
		if lift > 0.01 and thr >= 0.6 and spd >= cfg(v, "rotate_speed", 24.0) \
				and roll_distance >= cfg(v, "takeoff_roll", 35.0) and _runway_clear(v, fwd):
			# 本项目操作：连续滑跑到速后主动拉杆，落地滑跑不会自动再起飞。
			gamma = move_toward(maxf(gamma, 0.0), climb_ang * lift, pitch_rate * delta)
			phase_now = PH_CLIMB
		else:
			gamma = 0.0
			if phase_now != PH_TOUCHDOWN:
				phase_now = PH_GROUNDED
	else:
		var want := 0.0
		if stalled:
			want = -deg_to_rad(cfg(v, "stall_dive_angle", 35.0))
		elif unmanned:
			want = -deg_to_rad(cfg(v, "unmanned_glide_angle", 12.0))
		elif lift > 0.01:
			want = climb_ang * lift
		elif lift < -0.01:
			want = -dive_ang * (-lift)
		gamma = move_toward(gamma, want, pitch_rate * (0.6 if stalled else 1.0) * delta)

	var vario := spd * sin(gamma)
	if settling:
		# 初次交付/上车时离地几十厘米应按重力轻落，不能直接套零空速失速的11m/s下沉。
		gamma = 0.0
		vario = maxf(v.velocity.y - g * delta, -2.0)
		phase_now = PH_TOUCHDOWN
	if stalled:
		vario -= cfg(v, "dive_speed", 11.0) * clampf(1.0 - spd / maxf(stall, 0.1), 0.0, 1.0)
	vario = minf(vario, cfg(v, "climb_speed", 14.0))
	if vario > 0.0:
		vario = minf(vario, maxf(cfg(v, "service_ceiling", 220.0) - alt, 0.0) * 0.8)
	if not on_ground and not settling:
		if stalled or vario < -0.05:
			phase_now = PH_DESCEND
		elif vario > 0.05:
			phase_now = PH_CLIMB
		else:
			phase_now = PH_CRUISE

	var horiz := spd * cos(gamma)
	var vel: Vector3 = v.velocity
	vel.x = fwd.x * horiz
	vel.z = fwd.z * horiz
	vel.y = vario
	v.velocity = vel
	var incoming_velocity: Vector3 = vel
	var before: Vector3 = v.global_position
	v.move_and_slide()
	VehicleDamageX.air_collision(v, incoming_velocity, delta)
	if v.destroyed:
		return
	# 撞上障碍：沿用 move_and_slide 削过的水平速度，别穿模后还保持满速
	var hv := Vector2(v.velocity.x, v.velocity.z).length()
	if horiz > 1.0 and hv < horiz * 0.8:
		spd = hv / maxf(cos(gamma), 0.2)

	# 收口：位移之后重新量离地高度，否则读的是上一帧的旧位置。
	var clearance := _ground_clearance(v)
	var supported := _ground_contact(v)
	vario = v.velocity.y
	var touched := _has_ground_collision(v)
	if supported and touched and incoming_velocity.y <= 0.0 and not on_ground:
		phase_now = PH_TOUCHDOWN
		gamma = 0.0
		stalled = false
		roll_distance = 0.0
		runway_heading = float(v._heading)
	elif on_ground and supported:
		var moved := Vector2(v.global_position.x - before.x, v.global_position.z - before.z).length()
		if spd < 2.0 or absf(wrapf(float(v._heading) - runway_heading, -PI, PI)) > deg_to_rad(15.0):
			roll_distance = 0.0
			runway_heading = float(v._heading)
		else:
			roll_distance += moved
	if supported and (on_ground or touched) and spd < 1.0 and incoming_velocity.y <= 0.0:
		phase_now = PH_GROUNDED

	v._speed = spd
	f["phase"] = phase_now
	f["altitude"] = clearance
	f["vario"] = vario
	f["throttle"] = thr
	f["gamma"] = gamma
	f["bank"] = bank
	f["stalled"] = stalled
	f["takeoff_roll"] = roll_distance
	f["runway_heading"] = runway_heading
	_apply_attitude(v, gamma, bank, delta)


## V-67 ｜ 停机（无人）：收油门、机头改平、坡度改平、清失速，只让残余地速
## 按刹车摩擦滑停，绝不产生新的推力 / 抬头 / 下俯。买完车刷在机坪上、玩家
## 还没上车时走的就是这条，车必须一动不动地停在停机点上。
static func _idle(v, delta: float) -> void:
	var f: Dictionary = v._flight
	var spd := move_toward(maxf(float(v._speed), 0.0), 0.0,
		cfg(v, "brake_decel", 12.0) * delta)
	var fwd := Vector3(sin(v._heading), 0.0, cos(v._heading))
	var vel: Vector3 = v.velocity
	vel.x = fwd.x * spd
	vel.z = fwd.z * spd
	vel.y = 0.0
	v.velocity = vel
	# 只有还在滑行时才走物理步：静止的停机不需要 move_and_slide，否则机坪
	# 上那次 depenetration 每帧都把车身往上顶一点点，看起来像「自己在动」。
	if spd > 0.001:
		v.move_and_slide()
	v._speed = spd
	f["throttle"] = 0.0
	f["gamma"] = 0.0
	f["bank"] = 0.0
	f["stalled"] = false
	f["vario"] = 0.0
	f["phase"] = PH_GROUNDED
	f["altitude"] = maxf(_ground_clearance(v), 0.0)
	_apply_attitude(v, 0.0, 0.0, delta)


# ---------------------------------------------------------------- 输入 / 射线 / 姿态

## -1 推杆下降 / 0 松杆 / +1 拉杆爬升。优先问驾驶员（Player / TestDriver 都实现
## `get_lift_input`），没有该契约才退回动作表 —— 和 `VehicleFlight.lift_input` 同款。
static func _lift_input(v, driver: Node) -> float:
	if driver != null and is_instance_valid(driver) and driver.has_method("get_lift_input"):
		return clampf(float(driver.call("get_lift_input")), -1.0, 1.0)
	if InputMap.has_action(LIFT_UP) and InputMap.has_action(LIFT_DOWN):
		return clampf(Input.get_axis(LIFT_DOWN, LIFT_UP), -1.0, 1.0)
	return 0.0


## 滑跑起飞需要前方净空：朝车头打一条水平射线，`runway_clear` 米内有障碍就抬不了轮。
## 没有物理世界（空场景自检）时视为净空充足，别让自检因为缺地面卡死。
static func _runway_clear(v, fwd: Vector3) -> bool:
	var world: World3D = v.get_world_3d()
	if world == null:
		return true
	var excl: Array[RID] = [v.get_rid()]
	var right := Vector3(fwd.z, 0.0, -fwd.x)
	var distance := cfg(v, "runway_clear", 24.0)
	# Check the actual silhouette plus a small margin on both sides of the game runway.
	var half_width := float(v.def.get("width", 9.0)) * 0.5 + 0.50
	var min_normal := cos(deg_to_rad(cfg(v, "runway_slope", 8.0)))
	var max_grade := tan(deg_to_rad(cfg(v, "runway_slope", 8.0)))
	var center_query := PhysicsRayQueryParameters3D.create(v.global_position + Vector3.UP,
		v.global_position + Vector3.DOWN * 2.0)
	center_query.exclude = excl
	var center: Dictionary = world.direct_space_state.intersect_ray(center_query)
	if center.is_empty() or (center["normal"] as Vector3).y < min_normal:
		return false
	# Sample across the span, not just centre and tips. A wider set of wings must
	# still notice an obstacle between the fuselage and the new outermost sample.
	var intervals := maxi(1,ceili(half_width / .80))
	for lateral in range(-intervals, intervals+1):
		var offset := half_width * float(lateral) / intervals
		var origin: Vector3 = v.global_position + right * offset + Vector3.UP * 0.6
		var q := PhysicsRayQueryParameters3D.create(origin, origin + fwd * distance)
		q.exclude = excl
		var obstacle: Dictionary = world.direct_space_state.intersect_ray(q)
		# 合格缓坡与水平射线相交不是墙；后面仍验证整条支持走廊，不能仅按Terrain名称放行。
		if not obstacle.is_empty() and (obstacle["normal"] as Vector3).y < min_normal:
			return false
		var previous: Vector3 = center["position"]
		var previous_normal: Vector3 = center["normal"]
		var count := int(ceil(distance / 3.0))
		for i in count + 1:
			var along := minf(float(i) * 3.0, distance)
			var p: Vector3 = v.global_position + right * offset + fwd * along
			var horizontal := Vector2(p.x - previous.x, p.z - previous.z).length()
			var window := max_grade * horizontal + 0.22
			var top := Vector3(p.x, previous.y + window, p.z)
			var down := PhysicsRayQueryParameters3D.create(top, top - Vector3.UP * window * 2.0)
			down.exclude = excl
			var support: Dictionary = world.direct_space_state.intersect_ray(down)
			if support.is_empty():
				return false
			var normal: Vector3 = support.get("normal", Vector3.UP)
			var hit: Vector3 = support.get("position", p)
			if normal.y < min_normal:
				return false
			# 连续坡面高度需与相邻法线预测相符；不能只用tan(8°)*3m放过半米直角台阶。
			var average := (normal + previous_normal).normalized()
			var expected := -(average.x * (hit.x - previous.x) + average.z * (hit.z - previous.z)) / maxf(average.y, 0.1)
			if absf((hit.y - previous.y) - expected) > 0.12:
				return false
			var low_ray := PhysicsRayQueryParameters3D.create(previous + Vector3.UP * 0.12,
				Vector3(hit.x, previous.y + 0.12, hit.z))
			low_ray.exclude = excl
			var face: Dictionary = world.direct_space_state.intersect_ray(low_ray)
			if not face.is_empty() and (face["normal"] as Vector3).y < min_normal:
				return false
			previous = hit
			previous_normal = normal
	return true


## 接地只认当前脚下实际支撑，0.45m生成容差不能拿来空中清掉下降速度。
static func _ground_contact(v) -> bool:
	var world: World3D = v.get_world_3d()
	if world == null:
		return false
	var w := float(v.def.get("width", 9.0)) * 0.4
	var l := float(v.def.get("length", 12.0)) * 0.4
	var physical_contact := _has_ground_collision(v)
	var touching := physical_contact
	var excl: Array[RID] = [v.get_rid()]
	for local in [Vector3.ZERO, Vector3(w, 0.0, l), Vector3(-w, 0.0, l),
			Vector3(w, 0.0, -l), Vector3(-w, 0.0, -l)]:
		var p: Vector3 = v.to_global(local)
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.08,
			p + Vector3.DOWN * (1.8 if physical_contact else 0.08))
		q.exclude = excl
		var hit: Dictionary = world.direct_space_state.intersect_ray(q)
		if hit.is_empty() or (hit.get("normal", Vector3.UP) as Vector3).y < 0.65:
			return false
		if local == Vector3.ZERO:
			touching = touching or absf(p.y - (hit["position"] as Vector3).y) <= 0.002
	return touching


static func _has_ground_collision(v) -> bool:
	for i in v.get_slide_collision_count():
		if v.get_slide_collision(i).get_normal().y >= 0.65:
			return true
	return false


## 离地高度：往下打一条射线量脚下地面。探不到时按世界 Y 兜底（不报负高度）。
static func _ground_clearance(v) -> float:
	var world: World3D = v.get_world_3d()
	if world == null:
		return maxf(v.global_position.y, 0.0)
	var origin: Vector3 = v.global_position + Vector3.UP * 0.5
	var q := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.DOWN * DOWN_PROBE)
	var excl: Array[RID] = [v.get_rid()]
	q.exclude = excl
	var hit: Dictionary = world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return maxf(v.global_position.y, 0.0)
	var ground_y: float = float((hit.get("position", Vector3.ZERO) as Vector3).y)
	return maxf(v.global_position.y - ground_y, 0.0)


## 纯视觉姿态：机身俯仰 = 真实航迹角（抬头为负 rotation.x），侧倾 = 真实坡度
## （向右压坡度为正 rotation.z）。数值本身已带 roll_rate / pitch_rate 渐变，这里只做
## 一层轻平滑。只写外观根节点 `_body`，碰撞盒挂在 `v` 上、heading 用 `v.rotation.y`，
## 位移 / 落地判定不受影响。残骸态短路，找不到节点静默跳过。
static func _apply_attitude(v, gamma: float, bank: float, delta: float) -> void:
	if v._body == null or not is_instance_valid(v._body):
		return
	if bool(v.get("_wreck_applied")):
		return
	var body := v._body as Node3D
	var k := clampf(delta * 12.0, 0.0, 1.0)
	body.rotation.x = lerpf(body.rotation.x, -gamma * cfg(v, "pitch_vis", 1.0), k)
	body.rotation.z = lerpf(body.rotation.z, bank * cfg(v, "bank_vis", 1.0), k)
