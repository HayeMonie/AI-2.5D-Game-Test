class_name ItemUseState
extends RefCounted
## 使用一件东西的读条状态（SYS.2 / S-09）。
##
## 原作里"用"不是按下就生效：`ActionTimer` 走完 `Item.UseTime` 才 `OnFinish`
## （`TeamSoda.Duckov.Core.cs:5055-5075`，UseTime 见 `ItemStatsSystem.cs:3162`）。
## 所以急救箱要站定 2.5 秒（见 `data/tuning/medic.tres` 的 `time`），中途开枪 /
## 翻滚 / 挨打就断，断了不算用过、不扣数量。
##
## 语义刻意和 `SearchState` 对齐（begin / tick / cancel / abort / progress），
## 玩家那边照搜刮那一套驱动就行。这里不需要世界坐标，所以是 RefCounted
## 而不是 Node3D —— 使用动作不占场景树，也不进 `search_states` 组。

var data: ItemData = null
## 正在用的那一堆（读条结束后按它的当前位置扣数量）
var stack: ItemStack = null
var label := ""
var total_time := 0.0
var elapsed := 0.0
## 正在读条
var active := false
## 读满了（等调用方结算）
var finished := false


func begin(item: ItemData, at: ItemStack) -> void:
	data = item
	stack = at
	label = "" if item == null else item.display_name
	total_time = 0.0 if item == null else maxf(item.use_time, 0.0)
	elapsed = 0.0
	active = true
	finished = false


func progress() -> float:
	if not active and not finished:
		return 0.0
	if total_time <= 0.0:
		return 1.0
	return clampf(elapsed / total_time, 0.0, 1.0)


func remaining() -> float:
	return maxf(total_time - elapsed, 0.0)


## 由玩家每帧驱动。返回 true = 这一帧刚好读完，该结算了。
func tick(delta: float) -> bool:
	if not active:
		return false
	elapsed += delta
	if elapsed < total_time:
		return false
	finished = true
	active = false
	return true


## 主动收手（开枪 / 翻滚 / 挨打 / 起搜刮）：不算用过，进度归零。
func cancel() -> void:
	active = false
	finished = false
	elapsed = 0.0


## 东西没了（被丢掉 / 换场景）：连引用一起清掉。
func abort() -> void:
	cancel()
	data = null
	stack = null
	label = ""


func is_done() -> bool:
	return finished


## 进度条上那句话（"使用 绷带 1.2s"）。
func hint() -> String:
	if data == null:
		return ""
	return "使用 %s %.1fs" % [data.display_name, remaining()]
