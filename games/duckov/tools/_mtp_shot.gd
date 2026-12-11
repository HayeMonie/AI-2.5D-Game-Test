extends Node3D
## 判断 PopupMenu 的 position 到底是窗口像素还是 canvas 坐标。
## 做法：右键前、右键后各截一张（都是 1920x1080 的视口纹理），做差分，
## 把差异按 16x9 的格子统计出来 —— 菜单那一坨落在哪个格子，一眼就能看出。
## 用法: godot --path <proj> --resolution 1920x1080 res://games/duckov/tools/_mtp_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const GAP := 8
const AT := Vector2(430.0, 300.0)

var _frames := 0
var _main: Node = null
var _map: MapHud = null
var _gm: Control = null
var _acts: Array[Callable] = []
var _step_frame := 0
var _s := Vector2.ONE
var _before: Image = null


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_acts.append(_boot)
	_acts.append(func() -> void: _press_key(KEY_QUOTELEFT))
	_acts.append(func() -> void: _find_button_in(_gm, "地图传送").pressed.emit())
	_acts.append(func() -> void: _press_key(KEY_M))
	_acts.append(_grab_before)
	_acts.append(_click)
	_acts.append(_diff)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 1200:
		get_tree().quit(0)
		return
	if _acts.is_empty():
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
	_map = _main.get_node("MapHud/Panel") as MapHud
	_gm = _main.get_node("GM/Panel") as Control
	var win := Vector2(DisplayServer.window_get_size())
	var vp := get_viewport().get_visible_rect().size
	_s = Vector2(win.x / vp.x, win.y / vp.y)
	print("[shot] 视口=%s 窗口=%s 比例=%s" % [str(vp), str(win), str(_s)])


func _grab_before() -> void:
	_before = get_viewport().get_texture().get_image()


func _click() -> void:
	Input.parse_input_event(_mk(AT * _s, MOUSE_BUTTON_RIGHT, true))
	_acts.push_front(func() -> void:
		print("[shot] 点(canvas)=%s 送(窗口)=%s 菜单 position=%s size=%s" % [
			str(AT), str(AT * _s), str(_map._menu.position), str(_map._menu.size)]))


func _diff() -> void:
	var after := get_viewport().get_texture().get_image()
	print("[shot] 截图尺寸=%s" % str(after.get_size()))
	var w := after.get_width()
	var h := after.get_height()
	var cols := 16
	var rows := 9
	var cell := Vector2(float(w) / cols, float(h) / rows)
	var hits: Array[int] = []
	for i in cols * rows:
		hits.append(0)
	var minx := w
	var miny := h
	var maxx := -1
	var maxy := -1
	for y in h:
		for x in w:
			var a := _before.get_pixel(x, y)
			var b := after.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.08:
				continue
			var cx := clampi(int(float(x) / cell.x), 0, cols - 1)
			var cy := clampi(int(float(y) / cell.y), 0, rows - 1)
			hits[cy * cols + cx] += 1
			minx = mini(minx, x)
			maxx = maxi(maxx, x)
			miny = mini(miny, y)
			maxy = maxi(maxy, y)
	print("[shot] 差异包围盒 x[%d..%d] y[%d..%d]" % [minx, maxx, miny, maxy])
	print("[shot] 差异分布（每格 %dx%d 像素，数字=差异像素数）" % [int(cell.x), int(cell.y)])
	for r in rows:
		var line := ""
		for c in cols:
			var n := hits[r * cols + c]
			line += "%8d" % n
		print("[shot] %s" % line)
	after.save_png("res://games/duckov/tools/_mtp_shot.png")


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