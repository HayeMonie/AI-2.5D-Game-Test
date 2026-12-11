class_name BuffInstance
extends RefCounted
## 一个挂在角色身上的 buff 实例。对应 `Buff.cs` 的运行期部分：
## 层数、剩余时间、以及它在属性表上真正加进去的那几条修饰器（撤的时候靠这个）。

var data: BuffData = null
var layers := 1
var elapsed := 0.0
## 持续伤害的计时器：攒够 `data.dot_period` 就打一次。
var dot_timer := 0.0
## 攒下来还没交给 BuffManager 结算的伤害次数。
var pending_ticks := 0
## 真正塞进 CharacterStats 的修饰器（每条都是 data.modifiers 的副本）。
var applied: Array[CharStatMod] = []


func _init(d: BuffData) -> void:
	data = d
	layers = 1
	# 生存类 DoT（饥饿/口渴）挂上时把计时器预置满，使同一帧就产出第一跳，
	# 消除"挂上后要等满一个 dot_period 才第一次掉血"的延迟（bug1）。
	# 流血/骨裂等战斗 DoT 不设 dot_immediate，保持既有节奏不变。
	if d != null and d.dot_immediate and d.dot_period > 0.0:
		dot_timer = d.dot_period


func tick(delta: float) -> void:
	elapsed += delta
	if data == null or not data.has_dot():
		return
	dot_timer += delta
	while dot_timer >= data.dot_period:
		dot_timer -= data.dot_period
		pending_ticks += 1


## 取走并清零待结算的伤害次数。
func take_dot_ticks() -> int:
	var n := pending_ticks
	pending_ticks = 0
	return n


func remaining() -> float:
	if data == null or not data.limited_life_time:
		return INF
	return maxf(data.total_life_time - elapsed, 0.0)


func is_out_of_time() -> bool:
	if data == null or not data.limited_life_time:
		return false
	return elapsed >= data.total_life_time


## 同 id 再来一次：刷时间 + 叠层。
func refresh(incoming: BuffData) -> void:
	elapsed = 0.0
	if layers < data.max_layers:
		layers += 1


func title() -> String:
	if data == null:
		return ""
	if layers > 1:
		return "%s ×%d" % [data.display_name, layers]
	return data.display_name
