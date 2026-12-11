class_name StaminaComponent
extends Node
## 耐力。对应 `CharacterMainControl.cs` 的 `MaxStamina / StaminaDrainRate /
## StaminaRecoverRate / StaminaRecoverTime` 与 `UpdateStats()`：
##
##   奔跑时   : current -= StaminaDrainRate × 倍率 × dt   （头在水里倍率 ×2）
##   不奔跑时 : 计时器累计到 StaminaRecoverTime 之后，按 StaminaRecoverRate 回
##   任何一次消耗都会把恢复计时器清零（所以刚冲刺完要等一下才开始回）
##
## 起步门槛也照搬 `CanRun()`：耐力低于 20% 时起不来（已经在跑的不打断），归零直接停。
## 翻滚一次固定扣 10 点（`CA_Dash.cs` 的 `staminaCost = 10`）。

signal changed(current: float, maximum: float)
## 耐力不够、冲刺被打断。
signal exhausted

@export var stats: CharacterStats = null
@export var base_max := 100.0
@export var base_drain_rate := 7.0
@export var base_recover_rate := 20.0
@export var base_recover_time := 1.5

var current := 0.0
var is_running := false
## 恢复速率的外部系数（F-07）：能量 / 水分 / 体温都往这里叠。
## 由 `AttributesComponent._process` 每帧写，组件自己不知道饥渴这回事。
var recover_multiplier := 1.0
var _recover_timer := 0.0
var _last_max := -1.0


func _ready() -> void:
	if current <= 0.0:
		current = max_stamina()


# ---------------------------------------------------------------- 派生值

func max_stamina() -> float:
	return stats.max_stamina() if stats != null else base_max


func drain_rate() -> float:
	return stats.stamina_drain_rate() if stats != null else base_drain_rate


func recover_rate() -> float:
	return stats.stamina_recover_rate() if stats != null else base_recover_rate


func recover_time() -> float:
	return stats.stamina_recover_time() if stats != null else base_recover_time


func ratio() -> float:
	return clampf(current / maxf(max_stamina(), 0.001), 0.0, 1.0)


## 耐力是否已耗尽（current<=0.0）：纯查询、无副作用，供 HUD / 控制器读取。
func is_exhausted() -> bool:
	return current <= 0.0


# ---------------------------------------------------------------- 每帧

## `running` = 这一帧是否在奔跑，`head_in_water` = 头有没有入水（消耗翻倍）。
func update(delta: float, running: bool, head_in_water := false) -> void:
	var load := 1.0 if running else 0.0
	if head_in_water:
		load *= 2.0
	if load > 0.001:
		# 只有正消耗才走 use()/残值扣净；drain_rate() 可能被负 ADD 修饰减到 <=0，
		# 此时 use()（r2 起）返回 false，若不加守卫会被误判成「残值」把 current 清零。
		var cost := drain_rate() * load * delta
		if cost > 0.0 and not use(cost):
			# BUG.66：逐帧消耗在最后一帧因 current < 单帧扣量被 use() 整笔拒绝，
			# current 永远卡在 (0, 单帧扣量] 的正残值、到不了精确的 0.0；于是
			# can_run() 的 r<=0 永不成立、is_running 恒真、exhausted 不触发，
			# HUD 又把残值取整显示成 0 → 「显示 0 却仍全速奔跑」。这里把这点残值
			# 扣净并复位，让耐力真正归零。use() 对翻滚等一次性消耗的语义保持不变。
			_recover_timer = 0.0
			var before := current
			current = 0.0
			is_running = false
			if not is_equal_approx(before, current):
				_emit()
				exhausted.emit()
		else:
			is_running = current > 0.0
		return
	is_running = false
	_recover_timer += delta
	if _recover_timer >= recover_time():
		var before := current
		var rate := recover_rate() * maxf(recover_multiplier, 0.0)
		current = move_toward(current, max_stamina(), rate * delta)
		if not is_equal_approx(current, before):
			_emit()


func use(amount: float) -> bool:
	# BUG.66 r2：零/负消耗不是一次有效消耗，不能「无条件放行」返回 true。
	# 原 return true 是零消耗旁路：配合运行时把 DASH_STAMINA_COST 热改成 <=0，
	# 会让 use() 不扣耐力、不 emit 却报「成功」，翻滚得以绕过耐力账本。改为
	# false 与「current < amount 不够就拒绝」同口径：不扣、不 emit、不重置恢复
	# 计时、不发 exhausted。全库调用点已核对，正常路径 amount 恒 > 0。
	if amount <= 0.0:
		return false
	if current < amount:
		return false
	_recover_timer = 0.0
	current = maxf(0.0, current - amount)
	_emit()
	if current <= 0.0:
		exhausted.emit()
	return true


## 够不够起跑（本体 `CanRun()`：低于 20% 起不来，归零直接跑不动）。
func can_run() -> bool:
	var r := ratio()
	if r <= 0.0:
		return false
	if r < 0.2 and not is_running:
		return false
	return true


func refill() -> void:
	current = max_stamina()
	_emit()


func _emit() -> void:
	var m := max_stamina()
	_last_max = m
	changed.emit(current, m)
