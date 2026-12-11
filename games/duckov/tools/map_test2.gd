extends Node3D
## 小地图 / 大地图的独立验收：不碰 main.tscn（它在被别的改动折腾），
## 只把 player.tscn + map_ui.tscn 放进离屏视口，截四张图：
##   _map2_mini.png      小地图（含玩家箭头、出生点、靶子红点）
##   _map2_big.png       M 键打开的大地图
##   _map2_zoom.png      滚轮放大两级后
##   _map2_closed.png    再按 M 关闭后小地图回来
##   _map2_z1/z2/z4/z8.png  四档缩放（玩家居中 + 小偏移）
##   _map2_drag.png      左键拖拽 80×50 px 后
## 用法: godot --path <proj> --resolution 1280x720 res://games/duckov/tools/map_test2.tscn

const PLAYER_SCENE := "res://games/duckov/scenes/player.tscn"
const MAP_SCENE := "res://games/duckov/scenes/map_ui.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 20
## 假靶子：验证 map_marker 分组会变成地图上的红点
const MARKERS: Array[Vector2] = [Vector2(280.0, -430.0), Vector2(520.0, 60.0)]

var _vp: SubViewport = null
var _panel: MapHud = null
var _player: Player = null
var _frames := 0
var _running := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	_player = (load(PLAYER_SCENE) as PackedScene).instantiate() as Player
	_vp.add_child(_player)
	_player.global_position = Vector3(227.7, 2.0, -451.6)
	for m in MARKERS:
		var n := Node3D.new()
		n.add_to_group("map_marker")
		_vp.add_child(n)
		n.global_position = Vector3((m as Vector2).x, 0.0, (m as Vector2).y)

	var ui := (load(MAP_SCENE) as PackedScene).instantiate()
	_vp.add_child(ui)
	_panel = ui.get_node("Panel") as MapHud
	_panel.setup(_player)
	print("[map2] player=%s markers=%d" % [str(_player.global_position), _panel._markers().size()])


func _process(_delta: float) -> void:
	_frames += 1
	if _running or _frames < WARMUP:
		return
	_running = true
	await _run()
	get_tree().quit(0)


func _run() -> void:
	await _two_frames()
	_report("mini")
	_save("res://games/duckov/tools/_map2_mini.png")
	_push_key(KEY_M)
	await _two_frames()
	_report("big")
	_save("res://games/duckov/tools/_map2_big.png")
	for z in [1.0, 2.0, 4.0, 8.0]:
		_panel._zoom = float(z)
		# 以玩家为中心再给一个小偏移：每个倍率都能看到自己箭头和红点，
		# 同时仍覆盖"缩放 + 平移"两条路径。
		var uv := _panel._map.world_to_uv(_player.global_position)
		var d := _panel._dest_size()
		_panel._pan = (Vector2(0.5, 0.5) - uv) * d \
			+ Vector2(float(z) * 8.0, float(z) * -6.0)
		_panel._clamp_pan()
		_panel.queue_redraw()
		await _two_frames()
		_report("zoom%d" % int(z))
		_save("res://games/duckov/tools/_map2_z%d.png" % int(z))
	# 拖拽：按下左键 -> 移动 -> 松开，验证 pan 跟着光标走且标记同步。
	_panel._zoom = 4.0
	_panel._pan = Vector2.ZERO
	_panel.queue_redraw()
	await _two_frames()
	var before := _panel._pan
	_push_mouse(Vector2(640.0, 360.0), true)
	_push_motion(Vector2(720.0, 410.0))
	_push_mouse(Vector2(720.0, 410.0), false)
	await _two_frames()
	_report("drag")
	print("[map2] drag pan %s -> %s" % [str(before), str(_panel._pan)])
	_save("res://games/duckov/tools/_map2_drag.png")
	# 滚轮缩放一级，证明输入路由仍然生效
	_push_wheel(Vector2(640.0, 360.0), MOUSE_BUTTON_WHEEL_UP)
	await _two_frames()
	_report("wheel")
	_save("res://games/duckov/tools/_map2_zoom.png")
	_push_key(KEY_M)
	await _two_frames()
	_report("closed")
	_save("res://games/duckov/tools/_map2_closed.png")


func _report(tag: String) -> void:
	print("[map2] %s: open=%s zoom=%.3f pan=%s markers=%d yaw=%.3f dir=%s" % [
		tag, str(_panel.is_open), _panel._zoom, str(_panel._pan), _panel._markers().size(),
		_player.get_facing_yaw(), str(_panel._facing_screen_dir())])


func _push_key(keycode: int) -> void:
	var down := InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	_vp.push_input(down)
	var up := InputEventKey.new()
	up.keycode = keycode
	up.physical_keycode = keycode
	up.pressed = false
	_vp.push_input(up)


func _push_wheel(at: Vector2, button: int) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.position = at
	ev.global_position = at
	_vp.push_input(ev)


func _push_mouse(at: Vector2, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = at
	ev.global_position = at
	_vp.push_input(ev)


func _push_motion(at: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.global_position = at
	ev.relative = Vector2(80.0, 50.0)
	_vp.push_input(ev)


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[map2] %s err=%d" % [path, img.save_png(path)])


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
