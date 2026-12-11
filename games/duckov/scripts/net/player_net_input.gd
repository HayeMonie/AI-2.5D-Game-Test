class_name PlayerNetInput
extends RefCounted
## 一帧输入的容器，同时是 `player.gd` 读输入的唯一入口。
##
## 为什么要这一层：`player.gd` 现在满地 `Input.is_action_pressed(...)`。联机之后
## "输入"有两个来源 —— 本机的真实键盘（本地玩家）和网络（服务器上的远端替身、
## 客户端上的 puppet）。把来源收进这里，`player.gd` 就还是那一份移动 / 开火代码，
## 只是"按住 / 刚按下"这两个问题改问 `_net_input`，不至于被供出来两套逻辑。
##
## 边沿（just）不上传：只传"按住"位，由 `held & ~prev` 找"刚按下"。
## 连续同值网络包之间用 `_pending_just` 保住未被物理帧消费的上升沿。
## 少传一个字段，也就少一处"按下的那一帧刚好丢包于是这次开火丢了"的坑。

var move := Vector2.ZERO
var aim := Vector3.ZERO
var held := 0
var _prev := 0
## 服务器 PROXY 在玩家松键前会连续收到多个同值 `_srv_input` 包；若每次
## apply 都把 held 原样搬进 _prev，首包的上升沿会在物理帧消费前被第二包抹掉。
## 这里把尚未消费的上升沿记成位掩码，直到该键真的松开或消费一次。
var _pending_just := 0
## "刚按下"的闩：同一个动作在一次输入帧里只许兑现一次。
## 物理帧和渲染帧不是一比一的（渲染 30 fps 时一个渲染帧里跑两个物理帧），
## `player.gd` 又在两个回调里都读边沿 —— 没有这把闩，按一次 R 会换弹两次。
var _edge: Dictionary = {}


## 本地玩家：从真实 Input 抓一帧（每物理帧调一次）。
## `over_ui`：鼠标正悬在会接收点击的 UI 控件上（教程横幅的按钮等）。
## 这一帧的左键归 UI 用，不把开火位打进去 —— 单机、客户端预测、
## 上报服务器共用这一份 held，在这里掐掉就全链路都不会当成扣扳机。
## `ground_drive` 仅在地面载具上启用：油门与转向按独立轴采样，保留模拟幅度。
## 仍复用 move 字段（y 正为后）；徒步与飞行器的方向向量采样保持原样。
## `downed` 为真时原地等待救援：move 和全部动作位清零，V 的维修位也不留。
func poll(aim_point: Vector3, over_ui := false, ground_drive := false,
		downed := false) -> void:
	move = NetDefs.poll_move()
	if ground_drive:
		move = Vector2(Input.get_axis("move_left", "move_right"),
			Input.get_axis("move_forward", "move_back"))
	aim = aim_point
	var next_held := NetDefs.poll_buttons()
	if over_ui:
		next_held &= ~int(NetDefs.BTN_FIRE)
	if downed:
		move = Vector2.ZERO
		next_held &= NetDefs.BTN_GIVE_UP
	_set_held(next_held)


## 网络侧：把一帧包塞进来。上一帧的 held 自动变成 prev，边沿就出来了。
## `downed` 为服务器 / 旧调用链兜底，倒地态一律拒绝位移与按键。
func apply(m: Vector2, a: Vector3, buttons: int, downed := false) -> void:
	move = m
	aim = a
	var next_held := buttons
	if downed:
		move = Vector2.ZERO
		next_held &= NetDefs.BTN_GIVE_UP
	_set_held(next_held)


## 每帧只更新一次前后沿和边沿闩：新的上升沿要合并进 sticky 掩码，
## 已松开的键对应的 pending / 本帧闩一起清掉，下一次按下才能再触发。
func _set_held(next_held: int) -> void:
	var old_held := held
	var fresh := next_held & ~old_held
	_prev = old_held
	held = next_held
	_pending_just = (_pending_just | fresh) & next_held
	var released := old_held & ~next_held
	if released != 0:
		for action in _edge.keys():
			if (int(NetDefs.ACTION_BITS[action]) & released) != 0:
				_edge.erase(action)


## puppet 重放：先把会改权威世界的位剥掉，再灌进去。
## `downed` 为真时整帧输入清零，避免倒地木偶站起来放动作或产生位移。
func apply_replay(m: Vector2, a: Vector3, buttons: int, downed := false) -> void:
	apply(m, a, buttons & ~NetDefs.BTN_LOCAL_ONLY, downed)


func pressed(action: StringName) -> bool:
	if not NetDefs.ACTION_BITS.has(action):
		return false
	return (held & int(NetDefs.ACTION_BITS[action])) != 0


func just(action: StringName) -> bool:
	if not NetDefs.ACTION_BITS.has(action):
		return false
	if _edge.has(action):
		return false
	var bit := int(NetDefs.ACTION_BITS[action])
	if (_pending_just & bit) != 0:
		_pending_just &= ~bit
		_edge[action] = true
		return true
	if (held & bit) == 0 or (_prev & bit) != 0:
		return false
	_edge[action] = true
	return true


## 驾驶向量：y 为正 = 油门（W）。符号换算集中在 `NetDefs.drive_of`。
func drive() -> Vector2:
	return NetDefs.drive_of(move)


## 打成网络包：[move, aim, buttons]
func packet() -> Array:
	return [move, aim, held]
