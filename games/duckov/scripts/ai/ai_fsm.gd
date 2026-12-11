extends RefCounted
## AID.2 / A-10 行为框架：显式状态机（每个状态 enter / tick / exit 三回调）+ 转移日志。
##
## 选状态机而不是行为树：原作敌人（AICharacterController）本身就是"状态 + 计时器"的写法，
## 状态机的每一步都能原样对拍录像；调试面板 / 回放也只需要"当前状态 + 原因 + 进入时刻"。
## 每次转移都写进本机日志并上报 AiWorld（录像 / 面板用），原因字段写明触发条件。

signal changed(from: String, to: String, cause: String)

const AiWorld := preload("res://games/duckov/scripts/ai/ai_world.gd")

var state := ""
var prev := ""
var cause := ""
## 进入当前状态多久了
var since := 0.0
var history: Array = []
var host: Node = null

var _states := {}


func _init(p_host: Node = null) -> void:
	host = p_host


func add(name: String, tick: Callable, enter := Callable(), exit := Callable()) -> void:
	_states[name] = {"tick": tick, "enter": enter, "exit": exit}


func has(name: String) -> bool:
	return _states.has(name)


func start(name: String, why := "start") -> void:
	state = ""
	go(name, why)


## 切状态。已在该状态时不重复进入（返回 false）
func go(to: String, why := "") -> bool:
	if to == state or not _states.has(to):
		return false
	var from := state
	if from != "":
		var ex: Callable = (_states[from] as Dictionary)["exit"]
		if ex.is_valid():
			ex.call()
	prev = from
	state = to
	cause = why
	since = 0.0
	history.append({"t": Time.get_ticks_msec() * 0.001, "from": from, "to": to, "cause": why})
	if history.size() > 32:
		history.pop_front()
	var en: Callable = (_states[to] as Dictionary)["enter"]
	if en.is_valid():
		en.call()
	changed.emit(from, to, why)
	var w := AiWorld.of()
	if w != null and host != null:
		w.call("note_transition", host, from, to, why)
	return true


func tick(dt: float) -> void:
	since += dt
	if state == "":
		return
	var t: Callable = (_states[state] as Dictionary)["tick"]
	if t.is_valid():
		t.call(dt)


func is_in(names: Array) -> bool:
	return names.has(state)
