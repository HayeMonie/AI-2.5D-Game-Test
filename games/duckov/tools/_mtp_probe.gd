extends Node3D
## 诊断：GM 面板**真的开着**时，大地图上右键能不能弹出传送菜单。
## 全程只用 viewport 坐标注入事件，不 warp 真实鼠标，避免两套坐标混用。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _map: MapHud = null
var _gm: Control = null
var _step := 0
var _step_frame := 0
## A 在 GM 面板列左边，B 正好落在 GM 面板那 430 宽的列里
var _a := Vector2(300.0, 300.0)
var _b := Vector2(900.0, 300.0)


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 1500:
		get_tree().quit(0)
		return
	var held := _frames - _step_frame
	match _step:
		0:
			if _main.get_node_or_null("GM/Panel") == null \
					or _main.get_node_or_null("MapHud/Panel") == null:
				return
			_player = _main.get_node("Player") as Player
			_map = _main.get_node("MapHud/Panel") as MapHud
			_gm = _main.get_node("GM/Panel") as Control
			print("[probe] viewport=%s window=%s" % [
				str(get_viewport().get_visible_rect().size),
				str(DisplayServer.window_get_size())])
			_next(1)
		1:
			if held >= 120 or _player.is_on_floor():
				_press_key(KEY_QUOTELEFT)
				_next(2)
		2:
			if held < 4:
				return
			print("[probe] GM 面板 visible=%s  is_open=%s" % [_gm.visible, GmPanel.is_open])
			for c in _gm.get_children():
				var ct := c as Control
				print("[probe]   GM 子节点 %s rect=%s filter=%s" % [
					c.name, str(ct.get_rect()), ct.mouse_filter])
			_click_toggle()
			_next(3)
		3:
			if held < 4:
				return
			print("[probe] map_teleport=%s" % GmPanel.map_teleport)
			_press_key(KEY_M)
			_next(4)
		4:
			if held < 6:
				return
			print("[probe] 大地图 is_open=%s  mouse_filter=%s" % [MapHud.is_open, _map.mouse_filter])
			print("[probe] 提示行=%s" % _map._hint.text)
			print("[probe] layer: 地图=%d  GM=%d" % [
				(_map.get_parent() as CanvasLayer).layer,
				(_gm.get_parent() as CanvasLayer).layer])
			_next(5)
		5:
			if held < 4:
				return
			_try_click("A", _a)
			_next(6)
		6:
			if held < 8:
				return
			_report("A")
			if _map._menu != null:
				_map._menu.hide()
			_next(7)
		7:
			if held < 6:
				return
			_try_click("B", _b)
			_next(8)
		8:
			if held < 8:
				return
			_report("B")
			var img := get_viewport().get_texture().get_image()
			img.save_png("res://games/duckov/tools/_mtp_probe.png")
			_next(9)
		9:
			if held < 6:
				return
			if _map._menu != null and _map._menu.visible:
				_map._menu.id_pressed.emit(MapHud.TELEPORT_ID)
			_next(10)
		10:
			if held < 40:
				return
			print("[probe] 传送后 x=%.0f z=%.0f y=%.2f is_open=%s" % [
				_player.global_position.x, _player.global_position.z,
				_player.global_position.y, MapHud.is_open])
			get_tree().quit(0)


func _next(s: int) -> void:
	_step = s
	_step_frame = _frames


func _try_click(tag: String, at: Vector2) -> void:
	print("[probe] %s 右键 %s  在地图矩形内=%s" % [
		tag, str(at), _map._dest_rect().has_point(at)])
	Input.parse_input_event(_rmb(at))


func _report(tag: String) -> void:
	var up := _map._menu != null and _map._menu.visible
	print("[probe] %s 结果：菜单弹出=%s" % [tag, up])
	if _map._menu != null:
		print("[probe] %s 菜单 position=%s 文案=%s" % [
			tag, str(_map._menu.position), _map._menu.get_item_text(0)])
		print("[probe] %s 目标世界点=%s" % [tag, str(_map._teleport_at)])


func _click_toggle() -> void:
	var btn := _find_button_in(_gm, "地图传送")
	if btn != null:
		btn.pressed.emit()
	print("[probe] 点到地图传送按钮=%s" % (btn != null))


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


func _rmb(at: Vector2) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	ev.position = at
	ev.global_position = at
	return ev
