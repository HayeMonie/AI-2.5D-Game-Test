extends Node3D
## 真机（带窗口）诊断：点 GM 面板上的“地图传送”按钮，再按 M 开图右键，
## 看右键到底走没走到地图的输入分支。跑完自动退出。
## 用法: godot --path <proj> --resolution 1280x720 res://games/duckov/tools/_mtp_real.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _map: MapHud = null
var _step := 0
var _step_frame := 0
var _at := Vector2(640.0, 400.0)


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 1200:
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
			_main.set_process(false)
			_next(1)
		1:
			if held >= 90 or _player.is_on_floor():
				_click_toggle()
				_next(2)
		2:
			if held < 4:
				return
			print("[mtp-real] map_teleport=%s" % GmPanel.map_teleport)
			_press_key(KEY_M)
			_next(3)
		3:
			if held < 6:
				return
			print("[mtp-real] is_open=%s" % MapHud.is_open)
			DisplayServer.warp_mouse(_at)
			_next(4)
		4:
			if held < 4:
				return
			print("[mtp-real] mouse=%s dest_has=%s" % [
				str(DisplayServer.mouse_get_position()),
				_map._dest_rect().has_point(_at)])
			Input.parse_input_event(_rmb(_at))
			_next(5)
		5:
			if held < 8:
				return
			print("[mtp-real] menu=%s visible=%s" % [
				_map._menu != null,
				(_map._menu.visible if _map._menu != null else false)])
			if _map._menu != null:
				print("[mtp-real] 菜单位置=%s 点击点=%s" % [
					str(_map._menu.position), str(_at)])
			var img := get_viewport().get_texture().get_image()
			img.save_png("res://games/duckov/tools/_mtp_real.png")
			_next(6)
		6:
			if held < 6:
				return
			if _map._menu != null:
				_map._menu.id_pressed.emit(MapHud.TELEPORT_ID)
			_next(7)
		7:
			if held < 30:
				return
			print("[mtp-real] 传送后 x=%.0f z=%.0f y=%.2f is_open=%s" % [
				_player.global_position.x, _player.global_position.z,
				_player.global_position.y, MapHud.is_open])
			var img2 := get_viewport().get_texture().get_image()
			img2.save_png("res://games/duckov/tools/_mtp_real2.png")
			get_tree().quit(0)


func _next(s: int) -> void:
	_step = s
	_step_frame = _frames


## 真点一次 GM 面板上的“地图传送”开关
func _click_toggle() -> void:
	var panel := _main.get_node("GM/Panel")
	print("[mtp-real] panel=%s script=%s kids=%d" % [
		str(panel), str((panel as Node).get_script()), panel.get_child_count()])
	var found := false
	var names: Array[String] = []
	var btn := _find_button_in(panel, "地图传送")
	if btn != null:
		btn.pressed.emit()
		found = true
	_collect(panel, names)
	print("[mtp-real] 面板里 %d 个按钮: %s" % [names.size(), ", ".join(names)])
	print("[mtp-real] 点到了地图传送按钮=%s" % found)


func _find_button_in(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button_in(c, text)
		if found != null:
			return found
	return null


func _collect(node: Node, out: Array[String]) -> void:
	if node is Button:
		out.append((node as Button).text)
	for c in node.get_children():
		_collect(c, out)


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
