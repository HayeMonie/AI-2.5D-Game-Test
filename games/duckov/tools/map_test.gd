extends Node3D
## 小地图 / 大地图验收：把真实主场景渲进离屏视口，
##   1) 截一张带小地图的游戏画面 _map_mini.png
##   2) 往视口里塞一个 M 键，截大地图 _map_big.png
##   3) 再塞一个滚轮事件，截缩放后的大地图 _map_big_zoom.png
## 用法: godot --path <proj> --resolution 1280x720 res://games/duckov/tools/map_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(1280, 720)

var _vp: SubViewport = null
var _game: Node = null
var _frames := 0
var _step := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP:
		return
	if _step == 0:
		_step = 1
		await _two_frames()
		_report("mini")
		_save("res://games/duckov/tools/_map_mini.png")
		_push_key(KEY_M)
		return
	if _step == 1:
		_step = 2
		await _two_frames()
		_report("big")
		_save("res://games/duckov/tools/_map_big.png")
		_push_wheel(Vector2(640.0, 360.0), MOUSE_BUTTON_WHEEL_UP)
		_push_wheel(Vector2(640.0, 360.0), MOUSE_BUTTON_WHEEL_UP)
		return
	if _step == 2:
		_step = 3
		await _two_frames()
		_report("zoom")
		_save("res://games/duckov/tools/_map_big_zoom.png")
		# 关掉大地图，再截一张确认小地图回来了
		_push_key(KEY_M)
		return
	if _step == 3:
		_step = 4
		await _two_frames()
		_report("closed")
		_save("res://games/duckov/tools/_map_closed.png")
		get_tree().quit(0)


func _report(tag: String) -> void:
	var panel := _game.get_node_or_null("MapHud/Panel") as MapHud
	if panel == null:
		print("[map_test] %s: MapHud/Panel NOT FOUND" % tag)
		return
	var player := _game.get_node_or_null("Player") as Node3D
	print("[map_test] %s: open=%s zoom=%.2f pan=%s player=%s markers=%d" % [
		tag, str(panel.is_open), panel._zoom, str(panel._pan),
		str(player.global_position) if player != null else "-",
		panel._markers().size()])


func _push_key(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	_vp.push_input(ev)
	ev = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = false
	_vp.push_input(ev)


func _push_wheel(at: Vector2, button: int) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.position = at
	ev.global_position = at
	_vp.push_input(ev)


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[map_test] %s err=%d" % [path, img.save_png(path)])


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
