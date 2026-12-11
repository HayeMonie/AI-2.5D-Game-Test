class_name PlayerMedicalLock
extends RefCounted
## 倒地时锁住需要站立操作的游戏面板与全部动作按键位。
##
## 单独一个类是为了避开 `UiGuard <-> MapHud / InventoryPanel` 的循环依赖：
## 面板可以依赖这里，这里只读 `player` 组，不反向依赖任何面板。

## 面板自己加入这个组并提供 `close_for_medical()`；倒地瞬间由这里统一收起。
const PANEL_GROUP := &"medical_lockable_panel"
## 倒地后原地等待救援；V 实际绑定 `vehicle_repair / BTN_REPAIR`，不能放行。
## BUG.58：唯一例外是「主动死亡」意图位。它不是动作，不会改世界状态，
## 只是把意图上报给服务器裁决；其余位仍一律清零（BUG.18 口径不变）。
const DOWNED_ALLOWED_BUTTONS := NetDefs.BTN_GIVE_UP
static func is_locked() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return false
	# 只锁本机操作的那个 player。联机客户端会为倒地队友建 PUPPET，
	# 全局扫 player 组会把施救者的 E / X 面板输入一起挡掉。
	for n in tree.get_nodes_in_group(NetDefs.GROUP_LOCAL):
		if is_player_locked(n):
			return true
	return false


## 只判断这个替身本人，避免远端玩家倒地时误锁本机玩家的输入。
static func is_player_locked(p) -> bool:
	# BUG.45：DEAD 与 DOWNED 同为禁动状态。补杀后客户端医疗状态机被镜像成
	# DEAD，只判 is_downed() 会让输入闸门整扇打开 —— 倒地姿态下还能开火 / 移动。
	return p != null and is_instance_valid(p) \
		and p.has_method("is_downed") \
		and (bool(p.call("is_downed")) \
			or (p.has_method("is_dead") and bool(p.call("is_dead"))))


## `_input()` 事件闸门：和 filter_buttons() 同一条「本机本人」规则。
## 面板即便在倒地前已打开，键盘 / 鼠标交互也不会漏到右键菜单或背包格子。
static func consume_input(event: InputEvent) -> bool:
	if not is_locked():
		return false
	# BUG.58：倒地期间放行的唯一按键。事件本身不吞，Input 状态与
	# `poll_buttons()` 才能读到这一次长按；裁决仍在服务器。
	if event is InputEventKey and event.is_action("give_up_death"):
		return false
	if event is InputEventMouse:
		return _consume_event(event)
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed and key.keycode != KEY_ESCAPE:
			return false
		if key.keycode == KEY_ESCAPE:
			return _consume_event(event)
		for action in NetDefs.ACTION_BITS:
			if event.is_action(action as String):
				return _consume_event(event)
	return false


static func _consume_event(_event: InputEvent) -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var vp := null if tree == null else tree.root
	if vp != null:
		vp.set_input_as_handled()
	return true


## 权威输入、本机轮询和 puppet 重放共用的按键位闸门。
static func filter_buttons(p, buttons: int) -> int:
	return buttons & DOWNED_ALLOWED_BUTTONS if is_player_locked(p) else buttons


## 已经开着的面板不会因为输入被锁就自动消失；倒地时主动收一次，避免背包 /
## 地图 / 改枪台盖住倒地 HUD。面板只暴露一个无参数关闭方法，这里不认具体类型。
static func close_standing_panels() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	for n in tree.get_nodes_in_group(PANEL_GROUP):
		if n != null and is_instance_valid(n) and n.has_method("close_for_medical"):
			n.call("close_for_medical")
