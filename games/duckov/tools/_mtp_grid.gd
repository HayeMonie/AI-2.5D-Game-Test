extends Node3D
## 大地图开着时，在整块屏幕上打网格右键，看哪些点能弹出「传送到这里」。
##
## 坐标：Input.parse_input_event 塞进去的鼠标位置会被当成**窗口像素**，
## 再乘拉伸比例的倒数变成 canvas 坐标（canvas_items/expand，视口 1152x648）。
## 1920x1080 下这个比例是 1.667 —— 直接塞 canvas 坐标，地图收到的是它 /1.667，
## 会假出一片"死区"。所以这里统一按窗口坐标注入：送 p*S，地图看到的就是 p。

const MAIN := "res://games/duckov/scenes/main.tscn"
const GAP := 6

var _frames := 0
var _main: Node = null
var _map: MapHud = null
var _gm: Control = null
var _acts: Array[Callable] = []
var _step_frame := 0
var _pts: Array[Vector2] = []
var _rows: Array[String] = []
## canvas -> 窗口像素
var _s := Vector2.ONE


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_acts.append(_boot)
	_acts.append(func() -> void: _press_key(KEY_QUOTELEFT))
	_acts.append(func() -> void: _find_button_in(_gm, "地图传送").pressed.emit())
	_acts.append(func() -> void: _press_key(KEY_M))
	_acts.append(_build_grid)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 3000:
		_finish()
		return
	if _acts.is_empty():
		_finish()
		return
	if _frames - _step_frame < GAP:
		return
	_acts.pop_front().call()
	_step_frame = _frames


func _finish() -> void:
	if _rows.is_empty():
		return
	print("[grid] 点(canvas) | 在矩形 | 菜单 | 菜单位置")
	for r in _rows:
		print("[grid] %s" % r)
	_rows = []
	get_tree().quit(0)


func _boot() -> void:
	if _main.get_node_or_null("GM/Panel") == null \
			or _main.get_node_or_null("MapHud/Panel") == null:
		_acts.push_front(_boot)
		return
	_map = _main.get_node("MapHud/Panel") as MapHud
	_gm = _main.get_node("GM/Panel") as Control
	var win := Vector2(DisplayServer.window_get_size())
	var vp := get_viewport().get_visible_rect().size
	_s = Vector2(win.x / vp.x, win.y / vp.y)
	print("[grid] 视口=%s 窗口=%s 比例=%s" % [str(vp), str(win), str(_s)])


func _build_grid() -> void:
	print("[grid] 大地图 is_open=%s GM 面板 visible=%s" % [MapHud.is_open, _gm.visible])
	var d := _map._dest_rect()
	print("[grid] 地图矩形=%s" % str(d))
	for y in [140.0, 300.0, 440.0, 560.0]:
		for x in [200.0, 430.0, 660.0, 880.0, 1050.0]:
			_pts.append(Vector2(x, y))
	for p in _pts:
		_acts.append(func() -> void: _probe(p))


func _probe(p: Vector2) -> void:
	if _map._menu != null:
		_map._menu.hide()
	var inside := _map._dest_rect().has_point(p)
	Input.parse_input_event(_mk(p * _s, MOUSE_BUTTON_RIGHT, true))
	_acts.push_front(func() -> void:
		var up := _map._menu != null and _map._menu.visible
		var seen := _map.get_local_mouse_position()
		var want := p * _s
		var got := Vector2(_map._menu.position) if _map._menu != null else Vector2.ZERO
		_rows.append("%s | 内=%s | 菜单=%s | 期望=%s 实际=%s 尺寸=%s" % [
			str(p), inside, up, str(want), str(got),
			str(_map._menu.size) if _map._menu != null else "-"]))


func _mk(at: Vector2, btn: int, down: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = down
	ev.position = at
	ev.global_position = at
	return ev


func _press_key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)


func _find_button_in(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button_in(c, text)
		if found != null:
			return found
	return null