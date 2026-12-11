extends Node3D
## 回归：GM 面板开着 → 开地图传送 → M 开图 → 右键（含正落在 GM 面板列上的点）
## → 菜单落在光标处 → 真传送；再验关图后 GM 面板还点得动、关掉开关后右键恢复复位。
## 动作排成队列逐个执行，每步之间隔几帧，避免踩事件时序的坑。
##
## 坐标：Input.parse_input_event 的鼠标位置是**窗口像素**，引擎会再按拉伸比例的倒数
## 折成 canvas 坐标（canvas_items/expand，视口 1152x648）。想让游戏在 canvas 的 p 处
## 收到点击，就得送 p*S。早期版本直接送 canvas 坐标，1920 窗口下游戏收到的是 p/1.667，
## 假出一片"死区"，A 点那次失败就是这么来的。
## 用法: godot --path <proj> --resolution 1920x1080 res://games/duckov/tools/_mtp_check.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const GAP := 8

var _frames := 0
var _main: Node = null
var _player: Player = null
var _map: MapHud = null
var _gm: Control = null
var _acts: Array[Callable] = []
var _step_frame := 0
var _done := false
## B 落在 GM 面板那 430 宽的列里；A 由地图矩形算出来，取列左边那半边
var _a := Vector2.ZERO
var _b := Vector2(900.0, 300.0)
## canvas -> 窗口像素
var _s := Vector2.ONE


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_plan()


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 2400:
		get_tree().quit(0)
		return
	if _done:
		return
	if _acts.is_empty():
		_done = true
		get_tree().quit(0)
		return
	if _frames - _step_frame < GAP:
		return
	_acts.pop_front().call()
	_step_frame = _frames


func _boot() -> void:
	if _main.get_node_or_null("GM/Panel") == null \
			or _main.get_node_or_null("MapHud/Panel") == null:
		_acts.push_front(_boot)
		return
	_player = _main.get_node("Player") as Player
	_map = _main.get_node("MapHud/Panel") as MapHud
	_gm = _main.get_node("GM/Panel") as Control
	var win := Vector2(DisplayServer.window_get_size())
	var vp := get_viewport().get_visible_rect().size
	_s = Vector2(win.x / vp.x, win.y / vp.y)
	print("[check] viewport=%s window=%s 比例=%s" % [str(vp), str(win), str(_s)])


# ---------------------------------------------------------------- 用例

func _open_gm() -> void:
	_press_key(KEY_QUOTELEFT)
	_acts.push_front(func() -> void:
		print("[check] GM 面板 visible=%s" % _gm.visible))


## 关图前后各点一次「无敌」，验证 GM 面板一直是能点的
func _click_god(tag: String) -> void:
	var btn := _btn("无敌")
	if btn == null:
		return
	var at := btn.get_global_rect().get_center()
	var before := _player.get_attributes().health.invincible
	_acts.push_front(func() -> void:
		print("[check] %s：真点 GM「无敌」%s  前=%s 后=%s" % [
			tag, str(at), before, _player.get_attributes().health.invincible]))
	_acts.push_front(func() -> void: _lmb(at, false))
	_acts.push_front(func() -> void: _lmb(at, true))
	_acts.push_front(func() -> void: _hover(at))


func _enable_teleport(on: bool) -> void:
	_btn("地图传送").pressed.emit()
	_acts.push_front(func() -> void:
		print("[check] map_teleport=%s（期望 %s）" % [GmPanel.map_teleport, on]))


func _open_map() -> void:
	_press_key(KEY_M)
	_acts.push_front(func() -> void:
		print("[check] 大地图 is_open=%s layer 地图=%d GM=%d" % [
			MapHud.is_open, (_map.get_parent() as CanvasLayer).layer,
			(_gm.get_parent() as CanvasLayer).layer])
		var d := _map._dest_rect()
		_a = Vector2(clampf(d.get_center().x - 260.0, d.position.x + 8.0, 700.0),
			d.get_center().y)
		print("[check] 地图矩形=%s  A=%s  B=%s" % [str(d), str(_a), str(_b)]))


func _right_click(tag: String, at: Vector2) -> void:
	_acts.push_front(func() -> void: _report(tag, at))
	_acts.push_front(func() -> void: _rmb(at))


func _report(tag: String, at: Vector2) -> void:
	if _map._menu == null:
		print("[check] %s 点%s 菜单=未创建" % [tag, str(at)])
		return
	var pos := Vector2(_map._menu.position)
	print("[check] %s 点%s 菜单=%s 菜单 position=%s（应为点击点）误差=%.1f 目标=%s" % [
		tag, str(at), _map._menu.visible, str(pos), (pos - at).length(),
		str(_map._teleport_at)])


func _hide_menu() -> void:
	if _map._menu != null:
		_map._menu.hide()


func _teleport() -> void:
	if _map._menu != null and _map._menu.visible:
		_map._menu.id_pressed.emit(MapHud.TELEPORT_ID)
	_acts.push_front(func() -> void:
		print("[check] 传送后 x=%.0f z=%.0f y=%.2f is_open=%s" % [
			_player.global_position.x, _player.global_position.z,
			_player.global_position.y, MapHud.is_open]))


func _shot() -> void:
	get_viewport().get_texture().get_image().save_png(
		"res://games/duckov/tools/_mtp_check.png")


func _no_menu_when_off() -> void:
	_acts.push_front(func() -> void:
		print("[check] 关掉开关后右键：菜单=%s 缩放=%.2f（应 1.00）" % [
			_map._menu != null and _map._menu.visible, _map._zoom]))


# ---------------------------------------------------------------- 事件

func _btn(text: String) -> Button:
	return _find_button_in(_gm, text)


func _find_button_in(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button_in(c, text)
		if found != null:
			return found
	return null


func _press_key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)


## canvas 坐标 -> 窗口像素再送进去
func _scaled(at: Vector2) -> Vector2:
	return at * _s


func _mouse(at: Vector2, btn: int, down: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = down
	ev.position = _scaled(at)
	ev.global_position = _scaled(at)
	return ev


func _rmb(at: Vector2) -> void:
	Input.parse_input_event(_mouse(at, MOUSE_BUTTON_RIGHT, true))


func _lmb(at: Vector2, down: bool) -> void:
	Input.parse_input_event(_mouse(at, MOUSE_BUTTON_LEFT, down))


func _hover(at: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = _scaled(at)
	ev.global_position = _scaled(at)
	Input.parse_input_event(ev)


# ---------------------------------------------------------------- 编排

func _plan() -> void:
	_acts.append(_boot)
	_acts.append(func() -> void: _open_gm())
	_acts.append(func() -> void: _click_god("开图前"))
	_acts.append(func() -> void: _enable_teleport(true))
	_acts.append(func() -> void: _open_map())
	_acts.append(func() -> void: _right_click("A(列外)", _a))
	_acts.append(_hide_menu)
	_acts.append(func() -> void: _right_click("B(列上)", _b))
	_acts.append(_shot)
	_acts.append(_teleport)
	_acts.append(func() -> void: _click_god("关图后"))
	_acts.append(func() -> void: _enable_teleport(false))
	_acts.append(func() -> void: _open_map())
	_acts.append(func() -> void: _right_click("B(关掉开关)", _b))
	_acts.append(_no_menu_when_off)
