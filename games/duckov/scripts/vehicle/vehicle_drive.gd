class_name VehicleDrive
extends RefCounted
## 载具驾驶层（V-05 分层）：速度积分、转向、撞墙、轮子爬台阶。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。`_speed` / `_heading`
## 仍然挂在车身上，这里只放"怎么算" —— 车身是 `CharacterBody3D`，
## 位移要过 `move_and_slide()`，把这段挪成子节点反而多一层间接。
##
## 驾驶（v1.2 §2.7）：W 油门线性提速 → S 线性减速、刹停后长按 S 进倒车挡 →
## 松开走指数滑行（drag + 线性尾项）→ 位移 = 车头方向 × 当前速度；A/D 直接转车头，
## 转向角速度随车速折扣、倒车时方向反转。撞墙急停、斜擦减速走 move_and_slide 的滑动。

# 同 `vehicle.gd`：用 preload 引同层模块，不依赖 `.godot` 的全局类缓存
const VehicleDamage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
## 乙线乘区：载重（V-33）、油料类型（V-34）。空载 + 普通燃油时恰好 = 1.0
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")

const GRAVITY := 24.0
## 轮子半径：外观的轮子尺寸也用它（`vehicle.gd` 的 `_build_visual()`）
const WHEEL_RADIUS := 0.34
## 轮子能骑上去的立面高度：路缘、路面接缝、地坪边缘这种矮台。
## 人是抬腿跨过去的（player.gd 的 STEP_HEIGHT = 0.7），车没有腿，只能靠这里补。
const WHEEL_STEP := 0.35
## 试抬的高度梯度：从最小的开始，能过去就用最小那个，别把车举太高
const WHEEL_STEP_TRIES: Array[float] = [0.05, 0.1, 0.18, 0.28, 0.35]
## 抬起来之后往下找落脚面的范围（相对车底）
const WHEEL_STEP_SUPPORT := 0.6
## 撞墙判定：本帧实际位移不到期望的 35% 就当作撞上了，速度砍到 25%（急停）
const CRASH_RATIO := 0.35
const CRASH_KEEP := 0.25


# ---------------------------------------------------------------- 读数

static func speed(v) -> float:
	return v._speed


static func speed_kmh(v) -> float:
	return v._speed * 3.6


static func heading(v) -> float:
	return v._heading


## 极速。乘法层栈：损伤层（V-14/V-15 症状）→ 导线草 → 核心装车。
## 健康车损伤层 = 1.0，数值跟以前完全一致，既有测试不会动。
## 迁移四键（tire/engine 乘区）已并进损伤层 `VehicleDamage.speed_mult()`，
## 数值逐键一致（tire 废 → 0.45，engine 废 → 0.70）。
static func max_speed(v) -> float:
	var s := float(v.def.get("speed", 9.0))
	s *= VehicleDamage.speed_mult(v)
	# 导线草（锈潮 S2b / 设定 §4.2）：雾走过的路上长草，缠轮子。
	# 长满打到 wire_speed_mult —— 这是"轮子 ≠ 安全"那半句的数值形态。
	s *= RustWire.speed_mult(v.global_position)
	# 核心装车（S-42）：车载不吃徒步那条 ×0.6（`RustCore.carrier_speed_mult` 的
	# vehicle 分支返回 vehicle_mult，默认 1.0）。运得快是车的甜头，代价是目标更大、
	# 车毁核心掉车边。
	s *= RustCore.carrier_speed_mult(v)
	# V-34 油料层：高辛烷 ×1.08（普通燃油 ×1.0）
	s *= VehicleFuel.speed_mult(v)
	return s


## 加速度。乘法层栈：损伤层（引擎 warn ×0.75 / 废 ×0.50，warn 轮拖滞）
## → 载重（V-33：×(1 − 0.25·load)）→ 油料（V-34：高辛烷 ×1.15）。
## 健康、空载、普通燃油的车数值跟以前完全一致（§5.3 / V-49）
static func accel_rate(v) -> float:
	var a := float(v.def.get("accel", 5.0))
	a *= VehicleDamage.accel_mult(v)
	a *= VehicleCargo.accel_mult(v)
	a *= VehicleFuel.accel_mult(v)
	return a


## 转向时间（转 180° 需要的秒数，越大转得越慢）。V-33 载重 ×(1 + 0.3·load)：越重越笨
static func turn_rate(v) -> float:
	return float(v.def.get("turn_rate", 1.0)) * VehicleCargo.turn_mult(v)


# ---------------------------------------------------------------- 每帧积分

static func drive(v, delta: float) -> void:
	var driver := v._seats[0] as Node if v._seats.size() > 0 else null
	var inp := Vector2.ZERO
	if driver != null and is_instance_valid(driver):
		inp = driver.get_drive_input()
	# 车身读数包含天气、后勤与拖挂修正；不要绕过这些适配层。
	var mx: float = v.max_speed()
	var rev_max := mx * float(v.def.get("reverse_mul", 0.35))
	var steer := steering_input(v, inp.x, delta)
	var full_speed := float(v.def.get("steer_full_speed", 0.0))
	var low_speed := clampf(absf(v._speed) / full_speed, 0.0, 1.0) if full_speed > 0.0 \
		else (1.0 if absf(v._speed) > 0.15 else 0.0)

	# 转向：角速度 = π / turn_rate（转 180° 所需秒数），随车速折扣，倒车时反向
	# 符号：forward = (sin h, 0, cos h)，车头朝屏幕上方（世界 -Z，h = π）时，h 再增大车头就往世界 -X（屏幕左）偏。
	# D 键给的是 inp.x = +1（move_right - move_left），“往右打”需要 h 减小，所以这里取 -inp.x。
	# 倒车时 signf(_speed) 再翻一次（倒车打方向，车头反向摆）。
	var steer_epsilon := 0.0001 if full_speed > 0.0 else 0.01
	if low_speed > 0.0 and absf(steer) > steer_epsilon:
		var ratio := clampf(absf(v._speed) / mx, 0.0, 1.0)
		var mul := lerpf(1.0, float(v.def.get("turn_mul", 0.8)), ratio)
		var yaw_rate := PI / maxf(float(v.def.get("turn_rate", 1.0)), 0.05) * mul
		var yaw_cap := float(v.def.get("steer_max_yaw_deg", 0.0))
		if yaw_cap > 0.0:
			yaw_rate = minf(yaw_rate, deg_to_rad(yaw_cap))
		# 保留已上线的转向乘区。Cargo.turn_mult 与后勤箱载重有交集，
		# 本次只收敛实现，不额外叠加另一份载重转向惩罚。
		# 限幅先于方向量、低速/天气/载重：摇杆保持线性，环境仍可降低转向。
		# 爆胎拉扯在下面独立积分，不受玩家方向上限限制。
		var ang: float = yaw_rate * (-steer) \
			* delta * v._weather_grip() * LogiVehicleBridge.turn_mult(v) * low_speed
		_apply_heading(v, ang * signf(v._speed))

	# V-15 爆胎偏航：车一动就被往爆胎轮那一侧拉（跟速度方向走，倒车反向）。
	# 健康车 pull = 0，一分都不偏。
	var pull := VehicleDamage.wheel_pull(v)
	if pull != 0.0 and absf(v._speed) > 0.15:
		_apply_heading(v, pull * delta * signf(v._speed))

	if inp.y > 0.01:
		# 油门
		if v.fuel > 0.0:
			v._speed += v.accel_rate() * inp.y * delta
		elif v._speed < 0.0:
			# 无油仍可制动倒车，但不能跨过零产生正向动力。
			v._speed = move_toward(v._speed, 0.0, v.accel_rate() * inp.y * delta)
	elif inp.y < -0.01:
		if v._speed > 0.05:
			# 刹车：比提速快
			v._speed -= float(v.def.get("brake", 9.0)) * (-inp.y) * delta * v._weather_grip()
			if v.fuel <= 0.0:
				v._speed = maxf(v._speed, 0.0)
		elif v.fuel > 0.0:
			# 刹停后长按 S = 倒车挡
			v._speed -= v.accel_rate() * 0.6 * (-inp.y) * delta
	else:
		# 松油门滑行：指数衰减 + 线性尾项
		var mag := absf(v._speed) * pow(float(v.def.get("drag", 0.45)), delta)
		mag = maxf(mag - VehicleDefs.DRAG_LINEAR * delta, 0.0)
		v._speed = signf(v._speed) * mag

	if v.fuel <= 0.0:
		# 油尽熄火：正向与倒车都自然减速至零，不产生反向动力。
		v._speed = move_toward(v._speed, 0.0, float(v.def.get("brake", 9.0)) * 0.5 * delta)
	v._speed = clampf(v._speed, -rev_max, mx)

	var fwd := Vector3(sin(v._heading), 0.0, cos(v._heading))
	var vel: Vector3 = v.velocity
	vel.x = fwd.x * v._speed
	vel.z = fwd.z * v._speed
	vel.y -= GRAVITY * delta
	v.velocity = vel
	var incoming_velocity: Vector3 = vel
	var before: Vector3 = v.global_position
	v.move_and_slide()
	var want := absf(v._speed) * delta
	var stepped := false
	var feedback := bool(v.def.get("drive_contact_feedback", false))
	if want > 0.001:
		var got := Vector2(v.global_position.x - before.x, v.global_position.z - before.z).length()
		var contact := _has_wall_contact(v, incoming_velocity)
		if got < want * (0.95 if feedback and contact else CRASH_RATIO):
			# 先试骑上去再说：撞不动的才是墙，几厘米的路缘不该让车急停
			stepped = try_wheel_step(v, before, fwd * v._speed * delta)
			if not stepped and not feedback:
				v._speed *= CRASH_KEEP
		if feedback and contact and not stepped:
			# 只认水平实际进度，擦墙后不保留虚假的标量车速；上坡不按三维位移放大。
			v._speed = signf(v._speed) * minf(absf(v._speed), got / maxf(delta, 0.0001))
	VehicleDamage.drive_collision(v, incoming_velocity, delta, stepped)


## 配了响应率才建立方向状态，其余车型保持即时输入。
static func steering_input(v, input: float, delta: float) -> float:
	var response := float(v.def.get("steer_response", 0.0))
	if response <= 0.0:
		return input
	var rate := float(v.def.get("steer_return", response)) if absf(input) < 0.0001 else response
	v._drive_steer = lerpf(float(v._drive_steer), input, 1.0 - exp(-maxf(rate, 0.01) * delta))
	if absf(v._drive_steer) < 0.0001 and absf(input) < 0.0001:
		v._drive_steer = 0.0
	return v._drive_steer


## 转动车体前查目标姿态；地板上抬2cm仅用于探测，避免把贴地接触当作侧墙。
static func _apply_heading(v, angle: float) -> void:
	if bool(v.def.get("steer_collision_guard", false)) and absf(angle) > 0.000001:
		var probe: Transform3D = v.global_transform
		probe.origin.y += 0.02
		probe.basis = probe.basis.rotated(Vector3.UP, angle)
		if v.test_move(probe, Vector3.ZERO, null, 0.001, true):
			return
	v._heading += angle
	v.rotation.y = v._heading


static func _has_wall_contact(v, incoming: Vector3) -> bool:
	for i in v.get_slide_collision_count():
		var n: Vector3 = v.get_slide_collision(i).get_normal()
		if absf(n.y) < 0.5 and incoming.dot(n) < -0.01:
			return true
	return false


## 被矮立面挡住时，把整车抬起来一点点再往前挪 —— 车版的"抬腿"。
## 镜像 player._try_step()：车的碰撞盒是贴地的方盒，烘焙路面那层薄壳在路缘处
## 会留下一圈只有几厘米高、却被 floor_max_angle 判成墙的棱线，没有这段就会在
## 路边原地卡死。不探前方高度，直接问物理"抬高这么多能不能过去"，最省事也最准。
static func try_wheel_step(v, before: Vector3, want3: Vector3) -> bool:
	var want := Vector2(want3.x, want3.z)
	if want.length() < 0.001:
		return false
	var got := Vector2(v.global_position.x - before.x, v.global_position.z - before.z)
	var feedback := bool(v.def.get("drive_contact_feedback", false))
	if got.length() > want.length() * (0.98 if feedback else 0.7):
		return false
	if not v.is_on_floor():
		return false
	var world: World3D = v.get_world_3d()
	if world == null:
		return false
	var saved: Vector3 = v.global_position
	var move3 := Vector3(want.x, 0.0, want.y)
	if feedback:
		# move_and_slide 已走掉的距离不再重复加一次，避免越路缘时突然向前窜。
		move3 -= Vector3(got.x, 0.0, got.y)
	for rise in WHEEL_STEP_TRIES:
		if rise > WHEEL_STEP:
			continue
		v.global_position = saved + Vector3(0.0, rise, 0.0)
		# 抬起来的位置本身就嵌在东西里（车顶有雨棚、桥洞），这一档作废
		if v.test_move(v.global_transform, Vector3.ZERO):
			continue
		for f in [1.0, 0.5]:
			var step3: Vector3 = move3 * float(f)
			if v.test_move(v.global_transform, step3):
				continue
			v.global_position += step3
			if has_support(v, world, rise):
				return true
			v.global_position -= step3
	v.global_position = saved
	return false


## 抬起来之后脚下得有落脚面，否则就是被"举"过了一个洞，下一帧会砸下去。
static func has_support(v, world: World3D, rise: float) -> bool:
	var q := PhysicsRayQueryParameters3D.create(
		v.global_position + Vector3.UP * 0.05,
		v.global_position + Vector3.DOWN * (rise + WHEEL_STEP_SUPPORT))
	var excl: Array[RID] = [v.get_rid()]
	q.exclude = excl
	var hit := world.direct_space_state.intersect_ray(q)
	return not hit.is_empty()
