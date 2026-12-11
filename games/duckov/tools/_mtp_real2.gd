extends Node3D
## 真机（带窗口）复现：按真人的操作顺序来一遍——` 开 GM 面板 → 点“地图传送”
## → M 开大图 → 右键（**按下 + 抬起**，真鼠标一次点击是两件事）。
## 两个点各试一次：一个在图中央，一个在右边那条被 GM 面板压住的位置。
## 跑完自动退出。
## 用法: godot --path <proj> --resolution 1920x1080 res://games/duckov/tools/_mtp_real2.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _map: MapHud = null
var _gm: GmPanel = null
var _step := 0
var _step_frame := 0
var _at := Vector2.ZERO
var _menu_after_press := false
var _dest := Rect2()
var _overlay_got := false
var _overlay: Control = null
var _gm_got := false
var _map_got := false
## 视口单位 → 真鼠标像素（stretch=canvas_items：视口 1152x648 被拉到窗口那么大）
var _to_px := 1.0
var _win_pos := Vector2i.ZERO


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 2400:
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
			_gm = _main.get_node("GM/Panel") as GmPanel
			_next(1)
		1:
			if held >= 90 or _player.is_on_floor():
				_key(KEY_QUOTELEFT)
				_next(2)
		2:
			if held < 6:
				return
			print("[mtp2] gm 可见=%s" % _gm.visible)
			_click_toggle()
			_next(3)
		3:
			if held < 6:
				return
			print("[mtp2] map_teleport=%s" % GmPanel.map_teleport)
			_key(KEY_M)
			_next(4)
		4:
			if held < 8:
				return
			var vp := get_viewport().get_visible_rect().size
			_calib_px()
			_dest = _map._dest_rect()
			print("[mtp2] is_open=%s 视口=%s 图矩形=%s" % [
				MapHud.is_open, str(vp), str(_dest)])
			# A：图中央偏左，肯定不在 GM 面板那一列下面
			_at = Vector2(vp.x * 0.35, vp.y * 0.5)
			_next(5)
		5:
			if held < 4:
				return
			_probe(_at, "A 图中央")
			_next(60)
		60:
			if held < 3:
				return
			print("[mtp2] A 按下后菜单=%s" % _menu_after_press)
			_rmb(_at, false)
			_next(61)
		61:
			if held < 10:
				return
			_report("A 抬起后", "res://games/duckov/tools/_mtp_real2_a.png")
			_next(62)
		62:
			if held < 4:
				return
			var vp2 := get_viewport().get_visible_rect().size
			# B：GM 面板那一列（layer 100，右侧 430）压住的位置，且仍在图矩形内
			_at = Vector2(minf(_dest.position.x + _dest.size.x - 60.0, vp2.x - 150.0),
				vp2.y * 0.5)
			print("[mtp2] B 点=%s 在GM面板矩形内=%s 在图矩形内=%s" % [
				str(_at), str(_gm_rect_has(_at)), str(_dest.has_point(_at))])
			_probe(_at, "B GM 面板下面")
			_next(70)
		70:
			if held < 3:
				return
			print("[mtp2] B 按下后菜单=%s" % _menu_after_press)
			_rmb(_at, false)
			_next(71)
		71:
			if held < 10:
				return
			_report("B 抬起后", "res://games/duckov/tools/_mtp_real2_b.png")
			_next(80)
		80:
			if held < 4:
				return
			_add_overlay()
			_next(81)
		81:
			if held < 4:
				return
			if _map._menu != null:
				_map._menu.hide()
			_warp(_at)
			_rmb(_at, true)
			_next(82)
		82:
			if held < 8:
				return
			print("[mtp2] C 覆盖层收到事件=%s 菜单=%s" % [
				_overlay_got, (_map._menu != null and _map._menu.visible)])
			_overlay.queue_free()
			get_tree().quit(0)


## 铺在最上层的 STOP 面板：注入的事件到底走不走 GUI 命中测试，一测就知道
func _add_overlay() -> void:
	var cl := CanvasLayer.new()
	cl.layer = 200
	add_child(cl)
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay.gui_input.connect(func(_ev: InputEvent) -> void:
		_overlay_got = true)
	cl.add_child(_overlay)


func _gm_rect_has(p: Vector2) -> bool:
	var root := _gm.get_child(0) as Control
	if root == null:
		return false
	return root.get_global_rect().has_point(p)


## DisplayServer 用的是窗口像素，视口单位要乘拉伸系数才是同一个点
func _calib_px() -> void:
	var win := Vector2(DisplayServer.window_get_size())
	var vp := get_viewport().get_visible_rect().size
	_to_px = win.x / vp.x if vp.x > 0.0 else 1.0
	_win_pos = DisplayServer.window_get_position()
	print("[mtp2] 窗口=%s 位置=%s 缩放=%.3f" % [str(win), str(_win_pos), _to_px])


func _warp(at: Vector2) -> void:
	DisplayServer.warp_mouse(_win_pos + Vector2i(Vector2(at * _to_px)))


## 右键：把鼠标挪过去，按下（抬起的动作在调用方单独发）
func _probe(at: Vector2, tag: String) -> void:
	if _map._menu != null:
		_map._menu.hide()
	_warp(at)
	_rmb(at, true)
	_menu_after_press = _map._menu != null and _map._menu.visible
	print("[mtp2] %s 点=%s 在图矩形内=%s" % [tag, str(at), str(_dest.has_point(at))])


func _report(tag: String, png: String) -> void:
	var up := _map._menu != null and _map._menu.visible
	print("[mtp2] %s 菜单=%s" % [tag, up])
	if up:
		print("[mtp2]   菜单位置=%s 尺寸=%s 落点=%s" % [
			str(_map._menu.position), str(_map._menu.size),
			str(_map._teleport_at)])
	var img := get_viewport().get_texture().get_image()
	img.save_png(png)


func _next(s: int) -> void:
	_step = s
	_step_frame = _frames


func _click_toggle() -> void:
	var btn := _find_button_in(_gm, "地图传送")
	if btn != null:
		btn.pressed.emit()
	print("[mtp2] 点到了地图传送按钮=%s" % (btn != null))


func _find_button_in(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button_in(c, text)
		if found != null:
			return found
	return null


func _key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)


func _rmb(at: Vector2, down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = down
	ev.button_mask = MOUSE_BUTTON_MASK_RIGHT if down else 0
	ev.position = at
	ev.global_position = at
	Input.parse_input_event(ev)
