class_name VehicleHitch
extends RefCounted
## 载具拖拽层（V-39 拖拽回收 / L-23 吊装位的拖拽交互底座）：
## 拖车用绞盘把瘫车（`is_immobile()`）或残骸（`destroyed`）拖走。
##
## 和别的分层一个路子：全是静态函数，第一个参数是拖车；状态挂在车身上
## （`_hitched` = 我在拖谁 / `_towed_by` = 谁在拖我），这里只放"怎么算"。
##
## 绳子模型（不引入物理关节，避免 Jolt 约束在 wreck 塌陷姿态上抖）：
##   * 目标每帧被推向拖车正后方 `gap`（两车半长 + 垫距）那个锚点，
##     速度上限 = 拖车当前速度 + 余量 → 跟得上、不叠进拖车（不穿模的验收）；
##   * 位移走目标自己的 `move_and_slide()` → 被墙挡住就滑开或停下，不硬插值穿墙；
##   * 水平距离超过 `ROPE_BREAK` 视为绳断，自动解挂。
##
## L-23 适配：这里的"挂接大件"就是吊装交互的底座——目标校验收敛在
## `towable()` 一处，后勤线将来加集装箱实体时改这一个函数即可复用。

const GRAVITY := 24.0

## 挂钩距离：得把两台车开到这么近才能挂上
const TOW_RANGE := 10.0
## 绳长上限：超过视为绷断（撞死角 / 被卡住太久）
const ROPE_BREAK := 14.0
## 锚点垫距：两车碰撞盒之间留的空隙（不穿模的余量）
const GAP_PAD := 0.8
## 拖着东西时的极速折扣（拖车吃载重惩罚的镜像）
const TOW_SPEED_MUL := 0.6
## 跟随速度余量：绳弹性（m/s），让目标在拖车加减速时能追上锚点
const SLACK := 2.0
## 被拖车甩正的角速度（rad/s）：慢慢摆到与拖车同向，避免横着拖
const ALIGN_RATE := 2.0


# ---------------------------------------------------------------- 读数

## 这台车现在能不能被拖：瘫了（V-25 引擎/轮全废）或已经是残骸。
## 健康车不能被拖 —— 要拖走健康车是抢车，走交互那套，不是绞盘的事。
static func towable(t) -> bool:
	if t == null or not is_instance_valid(t):
		return false
	if t.get("def") == null or (t.get("def") as Dictionary).is_empty():
		return false
	return bool(t.destroyed) or bool(t.call("is_immobile"))


static func towing(v):
	if v == null or not is_instance_valid(v):
		return null
	var t = v.get("_hitched")
	return t if t != null and is_instance_valid(t) else null


static func towed_by(v):
	if v == null or not is_instance_valid(v):
		return null
	var t = v.get("_towed_by")
	return t if t != null and is_instance_valid(t) else null


## 拖车极速折扣：拖着东西跑不快。挂进 `Vehicle.max_speed()` 的乘法层。
static func tow_mult(v) -> float:
	return 1.0 if towing(v) == null else TOW_SPEED_MUL


## 两车锚距：半长和 + 垫距。拖车把目标带在自己正后方这么远。
static func gap_of(tower, target) -> float:
	var tl := float((tower.get("def") as Dictionary).get("length", 3.0))
	var gl := float((target.get("def") as Dictionary).get("length", 3.0))
	return tl * 0.5 + gl * 0.5 + GAP_PAD


# ---------------------------------------------------------------- 挂 / 解

## 挂绳。返回 `{"ok": bool, "why": String}`，why 是给玩家看的中文拒绝原因。
static func hitch(tower, target) -> Dictionary:
	if tower == null or not is_instance_valid(tower) \
			or target == null or not is_instance_valid(target):
		return {"ok": false, "why": "目标无效"}
	if tower == target:
		return {"ok": false, "why": "不能拖自己"}
	if bool(tower.destroyed):
		return {"ok": false, "why": "拖车已经毁了"}
	if not towable(target):
		return {"ok": false, "why": "目标车还能自己跑"}
	if towing(tower) != null:
		return {"ok": false, "why": "拖车已经挂着别的车"}
	if towed_by(target) != null:
		return {"ok": false, "why": "目标已经被别的车拖着"}
	if towed_by(tower) != null:
		return {"ok": false, "why": "本车正被拖，不能再去拖别人"}
	if int(target.call("rider_count")) > 0:
		return {"ok": false, "why": "目标车内还有人"}
	var d: float = (tower.global_position - target.global_position).length()
	if d > TOW_RANGE:
		return {"ok": false, "why": "距离太远（%.0f m > %0.f m）" % [d, TOW_RANGE]}
	tower.set("_hitched", target)
	target.set("_towed_by", tower)
	return {"ok": true, "why": ""}


static func unhitch(tower, _reason := "") -> bool:
	var target = towing(tower)
	if target == null:
		return false
	tower.set("_hitched", null)
	target.set("_towed_by", null)
	return true


# ---------------------------------------------------------------- 每帧

## 拖车侧每帧调一次（没在拖就空转）。负责把目标带到锚点、判绳断。
static func tick(tower, delta: float) -> void:
	var target = towing(tower)
	if target == null:
		return
	var dist2d := Vector2(
		tower.global_position.x - target.global_position.x,
		tower.global_position.z - target.global_position.z).length()
	if dist2d > ROPE_BREAK:
		# 绳断：超距（目标被墙卡死 / 拖车被拉走）自动解挂，不隐式穿墙
		unhitch(tower, "over_distance")
		return
	follow_step(target, tower, delta)


## 目标被绳子带一帧。**只由拖车的 tick 调**——目标自己的 `_physics_process`
## 在被拖期间跳过位移（两个 move_and_slide 会打架）。
static func follow_step(target, tower, delta: float) -> void:
	var fwd := Vector3(sin(float(tower._heading)), 0.0, cos(float(tower._heading)))
	var anchor: Vector3 = tower.global_position - fwd * gap_of(tower, target)
	# target 是 Node（V-39 的 towable 协议将来也给后勤的集装箱实体用），
	# global_position 是 Variant——显式标注，警告即错误的项目里推不出来
	var to_anchor: Vector3 = anchor - target.global_position
	to_anchor.y = 0.0
	# 速度上限 = 拖车速度 + 余量：拖车静止时目标也静止（绳是绷的，不是橡皮筋）
	var cap := absf(float(tower._speed)) + SLACK
	# 步长 = min(剩余距离, cap×dt)：落后时按 cap 追（SLACK 真正生效），
	# 贴近锚点后按剩余距离走（正好贴住，不越位）
	var step: float = minf(to_anchor.length(), cap * maxf(delta, 0.001))
	var vel: Vector3 = to_anchor.normalized() * (step / maxf(delta, 0.001))
	vel.y = -GRAVITY
	target.velocity = vel
	target.move_and_slide()
	# 慢慢甩正：被拖车最终与拖车同向，避免横着铲地
	var h: float = float(target._heading)
	target._heading = lerp_angle(h, float(tower._heading),
		clampf(ALIGN_RATE * delta, 0.0, 1.0))
	target.rotation.y = target._heading
