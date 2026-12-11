class_name VehicleFlight
extends RefCounted
## 载具飞行层（V-56）：运输直升机的高度积分、阶段状态机与落地条件判定。
##
## 和别的分层一个路子：全是静态函数，第一个参数 `v` 是那台 `Vehicle`，
## 状态挂在车身上（`_flight` 字典），这里只放"怎么算"。
##
## 复用而不是重造：燃油 / 耐久 / 部件 / 损毁链全部原样吃 `Vehicle` 现成的，
## 这一层只接管"位移怎么算"——地面档位走 `_drive()`，有 `flight` 档位的走这里。
## 高度用**离地高度**（射线量到脚下的地面），不是世界 Y，这样野外坡地也能判接地。
##
## 阶段（row 40 的六种）：GROUNDED 接地滑行 → TAKEOFF 起飞准备 → CLIMB 爬升
## → CRUISE 巡航悬停 → DESCEND 下降 → TOUCHDOWN 接地收桨 → 回 GROUNDED。

const VehicleDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const VehicleDamage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")

## 升降输入：空格 = 拉升、C = 下降，键位写在 `project.godot` 的 InputMap 里，
## V-63 起同时接进 HUD 提示组 / 设置面板重绑 / 联机按键位表。这一层只认动作名。
const LIFT_UP := "heli_lift_up"
const LIFT_DOWN := "heli_lift_down"

enum Phase { GROUNDED, TAKEOFF, CLIMB, CRUISE, DESCEND, TOUCHDOWN }

## 射线往上下各探这么远：往下找地面（altitude 的来源），往上查净空
const DOWN_PROBE := 500.0
const UP_PROBE := 300.0
## 离地小于这个值就算"贴地了"，可以判接地（避免悬停高度抖动导致阶段来回跳）
## BUG 11.19：机坪刷车被物理顶起后离地 ~0.3m，0.25 会误判为离地导致无法登机；
## 与固定翼 vehicle_jet.gd 的 GROUND_EPS(0.45) 对齐。
const GROUND_EPS := 0.45
## 悬停判定阈值：升降速度绝对值小于它就算在保持高度
const HOVER_EPS := 0.05
## V-64 ｜ 旋翼满转速所需的"起飞准备时长"倍数：spool 从 0 到 takeoff_time 是离地
## 准备，再走一倍才把升力建满 —— 刚转 CLIMB 时升力是渐入，不是一离地就满。
## 只被手感层读；缺省 spool_lift=0 时这一层整体不启用，起飞时间不变。
const SPOOL_FULL_MULT := 2.0
## 速度低于此值时没有稳定的移动方向，保留最后一次航向，避免悬停时随机打转。
const HEADING_SPEED_EPS := 0.08


# ---------------------------------------------------------------- 读数

## 是不是飞行器：档位表里带 `flight` 段的就是。别的档位一个字节都不动。
static func is_aircraft(v) -> bool:
	return not (v.def.get("flight", {}) as Dictionary).is_empty()


static func cfg(v, key: String, fallback: float) -> float:
	var f := v.def.get("flight", {}) as Dictionary
	return float(f.get(key, fallback))


static func phase(v) -> Phase:
	return int((v._flight as Dictionary).get("phase", Phase.GROUNDED)) as Phase


static func phase_name(v) -> String:
	match phase(v):
		Phase.GROUNDED: return "grounded"
		Phase.TAKEOFF: return "takeoff"
		Phase.CLIMB: return "climb"
		Phase.CRUISE: return "cruise"
		Phase.DESCEND: return "descend"
		Phase.TOUCHDOWN: return "touchdown"
	return "grounded"


## V-61 ｜ 名字转回枚举（客户端从网络包里收到的是名字）。
## 未知名字按 grounded 处理 —— 客户端拿到不认识的阶段不该崩。
static func phase_by_name(pname: String) -> Phase:
	match pname:
		"takeoff": return Phase.TAKEOFF
		"climb": return Phase.CLIMB
		"cruise": return Phase.CRUISE
		"descend": return Phase.DESCEND
		"touchdown": return Phase.TOUCHDOWN
	return Phase.GROUNDED


## 离地高度 m（不是世界 Y）
static func altitude(v) -> float:
	return float((v._flight as Dictionary).get("altitude", 0.0))


## 升降速度 m/s（正 = 在爬升）。HUD 与 V-60 读它。
static func climb_rate_now(v) -> float:
	return float((v._flight as Dictionary).get("vario", 0.0))


## V-66 ｜ 固定翼油门杆位置 0..1；不是固定翼 / 本机没有权威状态（联机客户端）返回 -1。
static func throttle_now(v) -> float:
	var f := v._flight as Dictionary
	if not f.has("throttle"):
		return -1.0
	# 联机客户端不跑权威飞行积分，本地杆位恒 0，显示出来只会误导
	if v is Node and (v as Node).is_inside_tree() \
			and not NetService.simulates((v as Node).get_tree()):
		return -1.0
	return float(f.get("throttle", 0.0))


## V-66 ｜ 固定翼是否处于失速（HUD 告警用）。
static func stalled_now(v) -> bool:
	return bool((v._flight as Dictionary).get("stalled", false))


## V-66 ｜ 飞行器镜头距离：随离地高度（和固定翼的空速）把机位拉远，
## 俯视角里看得见要飞去的地方。`cam_mul` 是升空后的倍率，地面档位原样返回 base。
## 读的都是联机客户端也有的量（altitude / _speed），所以两端镜头一致。
static func camera_distance(v, base: float) -> float:
	if not is_aircraft(v):
		return base
	var fixed := bool(v.def.get("fixed_wing", false))
	var src := (v.def.get("jet", {}) if fixed else v.def.get("flight", {})) as Dictionary
	var mul := float(src.get("cam_mul", 1.0))
	var up := clampf(altitude(v) / maxf(float(src.get("cam_alt_full", 12.0)), 0.1), 0.0, 1.0)
	var out := base * lerpf(1.0, mul, up)
	if fixed:
		var ratio := clampf(absf(float(v._speed)) / maxf(float(v.def.get("speed", 1.0)), 0.1), 0.0, 1.0)
		out *= lerpf(1.0, float(src.get("cam_speed_zoom", 1.0)), ratio)
	return out


static func airborne(v) -> bool:
	return phase(v) != Phase.GROUNDED and phase(v) != Phase.TOUCHDOWN


## 真正踩在地上（接地态）。V-57 的"仅接地可登离"认这个，
## 不认 `airborne()` 的取反 —— 收桨那一米虽然不在空中，也还没到能开门的时候。
static func is_grounded(v) -> bool:
	return phase(v) == Phase.GROUNDED


# ---------------------------------------------------------------- 初始化与每帧

static func init(v) -> void:
	v._flight = {
		"phase": Phase.GROUNDED,
		"altitude": 0.0,
		"vario": 0.0,
		"spool": 0.0,
	}
	# 飞行不吃 grounded 那套：不要贴地吸附、不要地板判定，垂直方向由这里全权给速度。
	# 地面档位的 `motion_mode` 一个没改，所以六档手感 0 偏差。
	v.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	v.floor_snap_length = 0.0


## 每帧位移。调用点 `Vehicle._physics_process`（权威侧，`simulates()` 之内）。
static func drive(v, delta: float) -> void:
	var f: Dictionary = v._flight
	var driver := v._seats[0] as Node if v._seats.size() > 0 else null
	var unmanned := driver == null or not is_instance_valid(driver)
	var inp := Vector2.ZERO
	if not unmanned:
		inp = driver.get_drive_input()
	# V-67 ｜ 无人时别读全局按键：lift_input() 的 fallback 会读 Input 的空格 / C，
	# 否则买完直升机玩家按一下空格（跳跃 / 关面板），停在机坪上的直升机就会
	# 自己进入起飞准备。周期变距 / 机头转向在无输入时本来就自稳，无需再早退。
	var lift := 0.0
	if not unmanned:
		lift = lift_input(v, driver)

	var phase_now: Phase = int(f.get("phase", Phase.GROUNDED)) as Phase
	var alt := _ground_clearance(v)

	# 接地态却悬在空中（刚生成被摆在半空 / 被顶起来）：先自动沉回地面。
	# 没有这一段，0.6 m 的生成高度会被判成"已经在悬停"，然后永远落不了地。
	if phase_now == Phase.GROUNDED and not bool(_landing_support(v).get("contact", false)):
		phase_now = Phase.TOUCHDOWN
		f["spawn_settle"] = true
	# 主动降落松杆可以刹停悬停；只有初始接地生成在半空的恢复继续自动回落。
	if phase_now == Phase.TOUCHDOWN and absf(lift) <= 0.01 and not bool(f.get("spawn_settle", false)):
		phase_now = Phase.CRUISE
	if absf(lift) > 0.01:
		f["spawn_settle"] = false
	# 触地不安全或还在最后慢沉时，上升必须能取消落地，不能被TOUCHDOWN吞掉。
	# 此时旋翼尚在转；安全停稳之后的正常起飞仍走原TAKEOFF准备。
	if phase_now == Phase.TOUCHDOWN and lift > 0.01 and v.fuel > 0.0:
		phase_now = Phase.CLIMB
		f["spool"] = maxf(float(f.get("spool", 0.0)), cfg(v, "takeoff_time", 2.0))

	# 起飞准备：旋翼加速那几秒不能离地，必须一直拉着上升键。
	# 松杆 / 改按下降就取消起飞并把转速归零，别让「点一下空格也能起飞」。
	if phase_now == Phase.TAKEOFF:
		if lift <= 0.01:
			phase_now = Phase.GROUNDED
			f["spool"] = 0.0
		else:
			var spool := float(f.get("spool", 0.0)) + delta
			f["spool"] = spool
			if spool >= cfg(v, "takeoff_time", 2.0):
				phase_now = Phase.CLIMB
	elif phase_now == Phase.GROUNDED and lift > 0.01 and v.fuel > 0.0:
		phase_now = Phase.TAKEOFF
		f["spool"] = 0.0

	# V-66 ｜ 升降（集体桨）：先算「想要的升降速度」，再按 lift_response 追过去 ——
	# 拉杆不是瞬间满速、松杆也不是瞬间钉死，Cleared Hot 那种有分量的升降。
	var want_vario := 0.0
	if phase_now == Phase.TAKEOFF:
		want_vario = 0.0
	elif phase_now == Phase.TOUCHDOWN:
		want_vario = -cfg(v, "touchdown_speed", 0.6)
	elif v.fuel <= 0.0:
		# 油尽失去动力：不许爬升，靠自转缓慢下沉。
		# 没有这一段，油尽的直升机会因为没有重力也收不到下降指令而永远挂在天上。
		want_vario = -cfg(v, "descend_rate", 5.0) * 0.4
	elif lift > 0.01:
		want_vario = cfg(v, "climb_rate", 6.0) * lift
	elif lift < -0.01:
		want_vario = -cfg(v, "descend_rate", 5.0) * (-lift)
	# 松杆 = 0：CRUISE 的语义就是「保持这个高度」
	# V-64 ｜ 旋翼转速驱动爬升升力（下降 / 收桨 / 油尽不吃）
	want_vario = _apply_spool_lift(v, want_vario)
	var vacc := maxf(cfg(v, "lift_response", 14.0), 0.1)
	var max_alt := cfg(v, "max_alt", 120.0)
	if want_vario > 0.0:
		# 接近升限按刹停距离提前收爬升率：平滑停在升限上，不冲过头再弹回
		want_vario = minf(want_vario, sqrt(2.0 * vacc * maxf(max_alt - alt, 0.0)))
	elif want_vario < 0.0 and phase_now != Phase.TOUCHDOWN:
		# 落地前拉平（flare）：离地越近下降率越小，最后一两米不砸地
		want_vario = maxf(want_vario, -maxf(alt * cfg(v, "flare_k", 1.2), cfg(v, "flare_min_speed", 0.6)))
	var vario := 0.0
	if phase_now != Phase.TAKEOFF and phase_now != Phase.GROUNDED:
		vario = move_toward(float(f.get("vario", 0.0)), want_vario, vacc * delta)
	if alt >= max_alt and vario > 0.0:
		vario = 0.0
	# 无人空中的直升机失去集体桨控制，按实际垂速渐进下坠；不再永远自动悬停。
	# 接地购买停机不动，TAKEOFF只有确实离地时才进入这条；生成小高度按真实落差结算。
	if unmanned and (phase_now != Phase.GROUNDED and phase_now != Phase.TAKEOFF or alt > GROUND_EPS):
		vario = maxf(float(f.get("vario", 0.0)) - cfg(v, "unmanned_gravity", 9.8) * delta,
			-cfg(v, "unmanned_terminal_speed", 25.0))

	# V-66 ｜ 水平（周期变距）：Cleared Hot 式 —— WASD 是屏幕方向不是油门/方向盘，
	# 机身先往输入方向倾、倾角再变成加速度，所以起步有「压机头」、急停有「后仰刹车」，
	# 松杆会带着惯性滑一段再被自稳刹住；机头只跟实际移动方向，不读鼠标准星。
	var mx: float = v.max_speed()
	var vel_h: Vector2 = f.get("vel_h", Vector2.ZERO)
	# 外部把速度清零了（损毁 / 联机落位 / 上下车复位）：状态里的惯性一并作废
	if v._speed == 0.0 and vel_h.length_squared() > 0.0025:
		vel_h = Vector2.ZERO
	var tilt: Vector2 = f.get("tilt", Vector2.ZERO)
	if phase_now == Phase.CLIMB or phase_now == Phase.CRUISE or phase_now == Phase.DESCEND:
		var wish := screen_wish(inp, _driver_view_yaw(driver))
		var step := cyclic_step(v, vel_h, tilt, wish, mx, delta)
		vel_h = step["vel"]
		tilt = step["tilt"]
	else:
		# 滑橇着地（接地 / 起飞准备 / 收桨）：地面摩擦吃掉水平惯性，机身回正
		vel_h = vel_h.move_toward(Vector2.ZERO, float(v.def.get("brake", 4.0)) * 2.0 * delta)
		tilt = tilt.move_toward(Vector2.ZERO, 3.0 * delta)
	var vel: Vector3 = v.velocity
	vel.x = vel_h.x
	vel.z = vel_h.y
	vel.y = vario
	v.velocity = vel
	var incoming_velocity: Vector3 = vel
	var before_move_y: float = v.global_position.y
	v.move_and_slide()
	VehicleDamage.air_collision(v, incoming_velocity, delta)
	if v.destroyed:
		return
	# 顶棚/地面会截掉垂直速度：读实际结果，不能把被挡住的期望爬升留作惯性。
	vario = (float(v.global_position.y) - before_move_y) / maxf(delta, 0.0001)
	# 撞墙 / 擦楼：沿用 move_and_slide 削过的水平速度，惯性被障碍物吃掉
	vel_h = Vector2(v.velocity.x, v.velocity.z)
	v._speed = vel_h.length()
	# 高度与阶段收口：位移发生之后再量，否则读的是上一帧的旧位置
	var clearance := _ground_clearance(v)
	var support := _landing_support(v)
	var ground_contact := false
	for i in v.get_slide_collision_count():
		if v.get_slide_collision(i).get_normal().y >= 0.65:
			ground_contact = true
	# 新接地不能只靠4cm射线距离，否则硬落地会在真实碰撞前清掉速度，绕过撞击。
	# 已经停稳的GROUNDED仍用几何容差保持，避免零速度时没有新slide而反复离地。
	var blocked_descent := incoming_velocity.y < -0.05 and vario > incoming_velocity.y + 0.05
	var supported := bool(support.get("contact", false)) and (phase_now == Phase.GROUNDED or ground_contact or blocked_descent)
	var descending := lift < -0.01 or vario < -HOVER_EPS or bool(f.get("spawn_settle", false))
	if (supported or (clearance < GROUND_EPS and descending)) and vario <= HOVER_EPS and phase_now != Phase.TAKEOFF:
		if phase_now == Phase.DESCEND or phase_now == Phase.CLIMB or phase_now == Phase.CRUISE:
			phase_now = Phase.TOUCHDOWN
		clearance = maxf(clearance, 0.0)
		if supported:
			vario = 0.0
		vel_h = vel_h.move_toward(Vector2.ZERO, float(v.def.get("brake", 9.0)) * delta)
		v._speed = vel_h.length()
	elif clearance >= GROUND_EPS:
		if vario > HOVER_EPS:
			phase_now = Phase.CLIMB
		elif vario < -HOVER_EPS:
			phase_now = Phase.DESCEND
		elif phase_now != Phase.TAKEOFF:
			phase_now = Phase.CRUISE

	if phase_now == Phase.TOUCHDOWN:
		# 收桨：贴稳之后回接地，滑行阶段重新可用
		if supported and absf(v._speed) < 0.2:
			phase_now = Phase.GROUNDED
			f["spawn_settle"] = false
	# BUG.37 用户复核口径：必须用这一帧最终结算的 vel_h，而不是输入或准星。
	# 位姿广播读同一个 vel_h / _heading，所以单机与联机客户端看到同一朝向。
	# 低速或接地时保留最后航向；有速度时直接对齐，不保留追角滞后。
	_steer_heading(v, vel_h, phase_now == Phase.CLIMB or phase_now == Phase.CRUISE \
		or phase_now == Phase.DESCEND)

	f["phase"] = phase_now
	f["altitude"] = clearance
	f["vario"] = vario
	f["vel_h"] = vel_h
	f["tilt"] = tilt
	_spin_rotor(v, phase_now, delta)
	# 旋翼转速推进 + 纯视觉机身姿态（都在位移算完之后）
	_tick_spool(v, phase_now, delta)
	_apply_attitude(v, tilt, delta)


# ---------------------------------------------------------------- V-66 手感层（Cleared Hot 式周期变距）
#
# 水平运动不再是「车头方向 × 标量速度」，而是一份世界系 XZ 速度向量 + 一份倾角向量：
#   · 输入（屏幕方向）→ 目标倾角；倾角按 `tilt_response` 滞后追目标（机身有转动惯量）；
#   · 倾角 × `cyclic_accel` = 水平加速度；二次空气阻力让极速自然收敛在 max_speed()；
#   · 松杆时自稳器反向倾斜（`hover_brake`）把直升机刹停 —— 有一段滑行、但不会一直飘；
#   · 机头由移动方向唯一确定，不随鼠标准星，也不再需要追角转速参数；
#   · 姿态只写 `_body`（外观根节点），碰撞盒挂在 `v` 上，位移 / 落地判定不受影响。


## 屏幕方向输入 → 世界系 XZ 期望方向（长度 ≤ 1）。和步行同一套约定：
## W 永远是屏幕上方，按相机偏航转过去（见 `Player.set_view_yaw`）。
static func screen_wish(inp: Vector2, view_yaw: float) -> Vector2:
	var w := Vector3(inp.x, 0.0, -inp.y)
	if absf(view_yaw) > 0.0001:
		w = w.rotated(Vector3.UP, view_yaw)
	return Vector2(w.x, w.z).limit_length(1.0)


## 一步周期变距积分（纯函数，便于自检）。返回 `{"vel": Vector2, "tilt": Vector2}`。
## `vel` / `tilt` / `wish` 都是世界系 XZ（x → 世界 X，y → 世界 Z）。
static func cyclic_step(v, vel: Vector2, tilt: Vector2, wish: Vector2,
		max_speed: float, delta: float) -> Dictionary:
	var acc := maxf(cfg(v, "cyclic_accel", 10.0), 0.0)
	var resp := maxf(cfg(v, "tilt_response", 3.5), 0.01)
	var brake := maxf(cfg(v, "hover_brake", 0.6), 0.0)
	var mx := maxf(max_speed, 0.1)
	var target := wish.limit_length(1.0)
	var stabilizing := target.length_squared() < 0.0001 and brake > 0.0
	if stabilizing:
		# 自稳：倾角正比于当前速度反向打，速度越小打得越轻 —— 接近临界阻尼，
		# 松杆后先滑一段、机身后仰把速度吃掉，最后稳稳停住不来回晃。
		target = (-vel / mx * brake * 2.0).limit_length(1.0)
	# 本项目自稳候选：刹车/反打倾角稍快建立，正常起步仍用原tilt_response。
	if stabilizing or target.dot(vel) < -0.0001:
		resp = maxf(cfg(v, "brake_response", resp), 0.01)
	tilt = tilt.lerp(target, 1.0 - exp(-resp * delta))
	vel += tilt * acc * delta
	var spd := vel.length()
	if spd > 0.0001:
		var r := spd / mx
		var drag := acc * r * r
		vel -= vel / spd * minf(drag * delta, spd)
	var stop_speed := cfg(v, "hover_stop_speed", 0.0)
	if stabilizing and stop_speed > 0.0 and vel.length() <= stop_speed \
			and tilt.length() <= cfg(v, "hover_stop_tilt", 0.02):
		# 只收口已经接近静止的无输入状态，不截断大速度或仍有明显倾角的惯性。
		vel = Vector2.ZERO
		tilt = Vector2.ZERO
	return {"vel": vel, "tilt": tilt}


## 机头朝向：飞行中直接对齐世界系水平速度，不读 driver / get_aim_point()。
## 接地、触地收桨、低速悬停时保持最后一次航向。用户要求「朝向和移动方向
## 保持一致」，所以这里不做平滑追角：平滑会让转向过程中机头短暂落后于位移。
static func _steer_heading(v, vel_h: Vector2, flying: bool) -> void:
	var f: Dictionary = v._flight
	# 旧追角状态清掉：外观层不再拿它做尾桨侧倾，联机包也不依赖它。
	f["yaw_rate"] = 0.0
	if not flying or vel_h.length_squared() <= HEADING_SPEED_EPS * HEADING_SPEED_EPS:
		return
	var target := _yaw_target(vel_h)
	if is_nan(target):
		return
	v._heading = wrapf(target, -PI, PI)
	v.rotation.y = v._heading


## 目标偏航角（弧度，与 `_heading` 同一约定：fwd = (sin, cos)）。
## 纯函数只接受世界系速度，任何鼠标 / 准星 / 驾驶员状态都进不来。
static func _yaw_target(vel_h: Vector2) -> float:
	if vel_h.length_squared() <= HEADING_SPEED_EPS * HEADING_SPEED_EPS:
		return NAN
	return wrapf(atan2(vel_h.x, vel_h.y), -PI, PI)


static func _driver_view_yaw(driver: Node) -> float:
	if driver != null and is_instance_valid(driver) and driver.has_method("get_view_yaw"):
		return float(driver.call("get_view_yaw"))
	return 0.0


## 旋翼转速 → 升力系数（0..1）。与 `_spin_rotor()` 同源：都读 `f["spool"]` 与
## `takeoff_time`。满转速 = 两个起飞准备时长（第一个用于离地准备，第二个让离地后
## 的爬升升力从半值渐入到满），所以刚转 CLIMB 时不是"一点就有满升力"。
## `spool_lift` 是渐入强度，缺省 0 → 恒返回 1.0（现状爬升速度）。
static func spool_lift_scale(v, spool: float) -> float:
	var tt := maxf(cfg(v, "takeoff_time", 2.0), 0.001)
	var ramp := clampf(spool / (tt * SPOOL_FULL_MULT), 0.0, 1.0)
	var strength := clampf(cfg(v, "spool_lift", 0.0), 0.0, 1.0)
	return lerpf(1.0, ramp, strength)


## 只在"真的在爬升"时把升力系数乘上去：下降 / 收桨 / 油尽自转全不吃这一层。
static func _apply_spool_lift(v, vario: float) -> float:
	if vario <= 0.0 or cfg(v, "spool_lift", 0.0) <= 0.0:
		return vario
	var spool := float((v._flight as Dictionary).get("spool", 0.0))
	return vario * spool_lift_scale(v, spool)


## 离地后旋翼转速继续爬到满（TAKEOFF 段由状态机自己累加，这里不重复加，
## 免得起飞时间被偷偷砍半）；仅安全接地归零，慢沉保留转速以便取消降落。
## 缺省 spool_lift=0 时整个函数
## 直接返回，`f["spool"]` 保持 V-56 的原语义与取值，一点都不写。
static func _tick_spool(v, phase_now: Phase, delta: float) -> void:
	if cfg(v, "spool_lift", 0.0) <= 0.0:
		return
	var f: Dictionary = v._flight
	var full := maxf(cfg(v, "takeoff_time", 2.0), 0.001) * SPOOL_FULL_MULT
	match phase_now:
		Phase.CLIMB, Phase.CRUISE, Phase.DESCEND, Phase.TOUCHDOWN:
			f["spool"] = minf(float(f.get("spool", 0.0)) + delta, full)
		Phase.GROUNDED:
			f["spool"] = 0.0


## 机身姿态角（弧度）：x = 低头 pitch（正 = 机头朝下），y = 侧倾 roll（正 = 向右压坡度）。
## 纯数值函数，不碰节点。倾角向量是世界系的，这里投到机身系：
## 往机头方向加速 → 低头，往机身右侧加速 → 右倾，侧飞 / 倒飞都能对上。
## `pitch_mul` / `roll_mul` 是满倾角时的角度（度），fallback 0 → 恒零（不倾斜）。
static func attitude_from_tilt(v, tilt: Vector2, heading: float) -> Vector2:
	var f := v.def.get("flight", {}) as Dictionary
	var pitch_mul := float(f.get("pitch_mul", 0.0))
	var roll_mul := float(f.get("roll_mul", 0.0))
	var fwd := Vector2(sin(heading), cos(heading))
	var right := Vector2(-cos(heading), sin(heading))
	var t := tilt.limit_length(1.0)
	return Vector2(deg_to_rad(pitch_mul) * t.dot(fwd), deg_to_rad(roll_mul) * t.dot(right))


## 把姿态写到外观根节点 `_body`。两个乘子都为 0 时直接返回（连节点都不碰），
## 残骸态（`apply_wreck` 自己定 body.rotation.z）也跳过，别把残骸的歪斜抹平。
## 倾角本身已经带滞后，这里只做一层很轻的平滑去掉帧间抖动；
## `_spin_rotor` 改的是 `_body` 的子节点 rotation.y，与父节点 rotation.x/z 不冲突。
static func _apply_attitude(v, tilt: Vector2, delta: float) -> void:
	var f := v.def.get("flight", {}) as Dictionary
	if float(f.get("pitch_mul", 0.0)) == 0.0 and float(f.get("roll_mul", 0.0)) == 0.0:
		return
	if v._body == null or not is_instance_valid(v._body):
		return
	if bool(v.get("_wreck_applied")):
		return
	var body := v._body as Node3D
	var want := attitude_from_tilt(v, tilt, float(v._heading))
	var k := clampf(delta * 12.0, 0.0, 1.0)
	body.rotation.x = lerpf(body.rotation.x, want.x, k)
	body.rotation.z = lerpf(body.rotation.z, want.y, k)


## 客户端旋翼表现：按网络阶段推进视觉计时，不执行飞行物理或消耗。
static func puppet_visual_tick(v, delta: float) -> void:
	# 客户端不跑 drive，但旋翼仍需按权威阶段逐帧更新。spool 仅作本地视觉计时。
	if not is_aircraft(v) or v.destroyed or v._flight.is_empty():
		return
	var phase_now := phase(v)
	if phase_now == Phase.GROUNDED:
		v._flight["spool"] = 0.0
	elif phase_now == Phase.TAKEOFF:
		v._flight["spool"] = minf(float(v._flight.get("spool", 0.0)) + delta,
			cfg(v, "takeoff_time", 2.0))
	_spin_rotor(v, phase_now, delta)


## 旋翼视觉：接地静止时不转，起飞准备开始按 spool 加速到巡航转速。
## 纯表现，找不到节点就静默跳过；所有 Rotor 开头的 LOD 节点一起转。
static func _spin_rotor(v, phase_now: Phase, delta: float) -> void:
	if v._body == null:
		return
	var spool := float((v._flight as Dictionary).get("spool", 0.0))
	var want := 0.0
	if phase_now == Phase.TAKEOFF:
		want = 12.0 * clampf(spool / maxf(cfg(v, "takeoff_time", 2.0), 0.001), 0.0, 1.0)
	elif phase_now != Phase.GROUNDED:
		want = 12.0
	v._rotor_spool = spool
	v._rotor_angle = wrapf(float(v._rotor_angle) + want * delta, -PI, PI)
	v._rotor_target = v._rotor_angle
	_apply_rotor_angle(v)


## BUG.10：客户端旋翼表现。`_rotor_target` 是主机最近一包的角度；
## 本地按当前阶段速度推进，偏差超过半圈直接对齐，避免 20 Hz 包造成台阶。
static func puppet_tick(v, delta: float) -> void:
	if v == null or v._body == null:
		return
	var ph := phase(v)
	var spool := float((v._flight as Dictionary).get("spool", v._rotor_spool))
	if spool < 0.0:
		spool = 1.0 if ph != Phase.GROUNDED else 0.0
	var want := 0.0
	if ph == Phase.TAKEOFF:
		want = 12.0 * clampf(spool / maxf(cfg(v, "takeoff_time", 2.0), 0.001), 0.0, 1.0)
	elif ph != Phase.GROUNDED:
		want = 12.0
	v._rotor_spool = spool
	v._rotor_angle = wrapf(float(v._rotor_angle) + want * delta, -PI, PI)
	_apply_rotor_angle(v)


static func _apply_rotor_angle(v) -> void:
	if v == null or v._body == null:
		return
	for c in (v._body as Node).get_children():
		var n3d := c as Node3D
		if n3d != null and n3d.name.begins_with("Rotor"):
			n3d.rotation.y = float(v._rotor_angle)


## 升降输入：-1 下降 / 0 松杆 / +1 拉升。
## 优先问驾驶员（`Player.get_lift_input()` 和 `TestDriver` 都实现这个契约）：
## V-63 起这也是联机的唯一通路 —— 服务器上的驾驶员替身从网络按键位读拉杆，
## 而不是读服务器本机的 `Input`。没有该契约的驾驶员才退回动作表。
static func lift_input(v, driver: Node) -> float:
	if driver != null and is_instance_valid(driver) and driver.has_method("get_lift_input"):
		return clampf(float(driver.call("get_lift_input")), -1.0, 1.0)
	if InputMap.has_action(LIFT_UP) and InputMap.has_action(LIFT_DOWN):
		return clampf(Input.get_axis(LIFT_DOWN, LIFT_UP), -1.0, 1.0)
	return 0.0


# ---------------------------------------------------------------- 落地条件（表驱动）

## 能不能在这儿落地。返回 `{"ok": bool, "why": String}`。
## 三个条件全是 row 40 的原话：坡度 ≤ land_slope、头顶净空 ≥ land_clear、四周无障碍。
static func _landing_support(v) -> Dictionary:
	var world: World3D = v.get_world_3d()
	if world == null:
		return {"ok": false, "contact": false, "why": "没有物理世界"}
	var collider := v.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if collider == null or not collider.shape is BoxShape3D:
		return {"ok": false, "contact": false, "why": "没有可判定的机体足迹"}
	# 取实际碰撞盒底面中心+四角，允许可支撑平面坡度，不要求五点同一世界Y。
	var size := (collider.shape as BoxShape3D).size
	var hx := maxf(size.x * 0.5 - 0.05, 0.01)
	var hz := maxf(size.z * 0.5 - 0.05, 0.01)
	var local_points := [Vector3(0.0, -size.y * 0.5, 0.0),
		Vector3(-hx, -size.y * 0.5, -hz), Vector3(-hx, -size.y * 0.5, hz),
		Vector3(hx, -size.y * 0.5, -hz), Vector3(hx, -size.y * 0.5, hz)]
	var heights: Array[float] = []
	var min_gap := INF
	var max_height := -INF
	var limit := cfg(v, "land_slope", 10.0)
	for point in local_points:
		var foot: Vector3 = collider.global_transform * point
		var origin := foot + Vector3.UP * 0.5
		var q := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.DOWN * DOWN_PROBE)
		q.exclude = [v.get_rid()]
		var hit: Dictionary = world.direct_space_state.intersect_ray(q)
		if hit.is_empty():
			return {"ok": false, "contact": false, "why": "足迹下没有完整地面"}
		var normal: Vector3 = hit.get("normal", Vector3.UP)
		var slope := rad_to_deg(acos(clampf(normal.dot(Vector3.UP), -1.0, 1.0)))
		if slope > limit + 0.2:
			return {"ok": false, "contact": false, "why": "坡度 %.1f° 超过 %.1f°" % [slope, limit]}
		var ground: Vector3 = hit.get("position", foot)
		heights.append(ground.y)
		min_gap = minf(min_gap, foot.y - ground.y)
		max_height = maxf(max_height, ground.y)
	# 四角拟合平面，中点也应在同一平面；台边两高两低不等于可支撑斜坡。
	var center_height := (heights[1] + heights[2] + heights[3] + heights[4]) * 0.25
	var twist := absf(heights[1] + heights[4] - heights[2] - heights[3])
	var gx := (heights[3] + heights[4] - heights[1] - heights[2]) / (4.0 * hx)
	var gz := (heights[2] + heights[4] - heights[1] - heights[3]) / (4.0 * hz)
	var plane_slope := rad_to_deg(atan(sqrt(gx * gx + gz * gz)))
	if absf(heights[0] - center_height) > 0.08 or twist > 0.16 or plane_slope > limit + 0.2:
		return {"ok": false, "contact": false, "why": "足迹跨越边缘或地面不平稳"}
	return {"ok": true, "contact": min_gap <= 0.04 and min_gap >= -0.08,
		"ground_y": max_height, "body_height": size.y, "why": ""}


## 脚下候选落点建议，不阻止下降；安全接地另需contact。
static func can_land(v) -> Dictionary:
	if bool(v.def.get("fixed_wing", false)):
		return _legacy_can_land(v)
	var world: World3D = v.get_world_3d()
	if world == null:
		return {"ok": false, "why": "没有物理世界"}
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var excl: Array[RID] = [v.get_rid()]
	var support := _landing_support(v)
	if not bool(support.get("ok", false)):
		return {"ok": false, "why": str(support.get("why", "落点不平稳"))}
	var ground_y := float(support.get("ground_y", v.global_position.y))
	var origin := Vector3(v.global_position.x, ground_y + 0.5, v.global_position.z)

	var clear := cfg(v, "land_clear", 3.0)
	var up := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.UP * UP_PROBE)
	up.exclude = excl
	var hit_up: Dictionary = space.intersect_ray(up)
	if not hit_up.is_empty():
		var ceiling: float = float((hit_up.get("position", origin) as Vector3).y) - ground_y \
			- float(support.get("body_height", v.def.get("height", 3.0)))
		if ceiling < clear:
			return {"ok": false, "why": "头顶净空 %.1f m 不足 %.1f m" % [ceiling, clear]}

	var probe := cfg(v, "land_probe", 6.0)
	var footprint := maxf(float(v.def.get("length", 8.0)), float(v.def.get("width", 2.6))) * 0.5 \
		+ probe * 0.5
	for dir in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1),
			Vector3(0.7, 0, 0.7), Vector3(-0.7, 0, 0.7), Vector3(0.7, 0, -0.7), Vector3(-0.7, 0, -0.7)]:
		var side := PhysicsRayQueryParameters3D.create(origin, origin + dir.normalized() * footprint)
		side.exclude = excl
		var hit_side: Dictionary = space.intersect_ray(side)
		if not hit_side.is_empty():
			return {"ok": false, "why": "四周有障碍"}
	return {"ok": true, "why": ""}


## 固定翼也使用can_land显示建议；完整保留其本轮之前的中心射线算法和坐标基准。
static func _legacy_can_land(v) -> Dictionary:
	var world: World3D = v.get_world_3d()
	if world == null:
		return {"ok": false, "why": "没有物理世界"}
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var excl: Array[RID] = [v.get_rid()]
	var origin: Vector3 = v.global_position + Vector3.UP * 0.5
	var down := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.DOWN * DOWN_PROBE)
	down.exclude = excl
	var hit_down: Dictionary = space.intersect_ray(down)
	if hit_down.is_empty():
		return {"ok": false, "why": "脚下没有地面"}
	var normal := hit_down.get("normal", Vector3.UP) as Vector3
	var slope := rad_to_deg(acos(clampf(normal.dot(Vector3.UP), -1.0, 1.0)))
	if slope > cfg(v, "land_slope", 10.0):
		return {"ok": false, "why": "坡度 %.1f° 超过 %.1f°" % [slope, cfg(v, "land_slope", 10.0)]}
	var clear := cfg(v, "land_clear", 3.0)
	var up := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.UP * UP_PROBE)
	up.exclude = excl
	var hit_up: Dictionary = space.intersect_ray(up)
	if not hit_up.is_empty():
		var ceiling: float = float((hit_up.get("position", origin) as Vector3).y) - origin.y
		if ceiling < clear:
			return {"ok": false, "why": "头顶净空 %.1f m 不足 %.1f m" % [ceiling, clear]}
	var probe := cfg(v, "land_probe", 6.0)
	var footprint := maxf(float(v.def.get("length", 8.0)), float(v.def.get("width", 2.6))) * 0.5 \
		+ probe * 0.5
	for dir in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1),
			Vector3(0.7, 0, 0.7), Vector3(-0.7, 0, 0.7), Vector3(0.7, 0, -0.7), Vector3(-0.7, 0, -0.7)]:
		var side := PhysicsRayQueryParameters3D.create(origin, origin + dir.normalized() * footprint)
		side.exclude = excl
		var hit_side: Dictionary = space.intersect_ray(side)
		if not hit_side.is_empty():
			return {"ok": false, "why": "四周有障碍"}
	return {"ok": true, "why": ""}


## 离地高度：往下打一条射线量脚下的地面。探不到地面时按世界 Y 兜底
## （保证在没有地面的空场景里也不会报负高度）。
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
	# ⚠ 减的是 `global_position.y`（碰撞盒底面），不是加了 0.5 的 origin：
	# origin 只是为了让射线从车体内部安全地出发，拿它当高度会凭空多出 0.5 m。
	return maxf(v.global_position.y - ground_y, 0.0)
