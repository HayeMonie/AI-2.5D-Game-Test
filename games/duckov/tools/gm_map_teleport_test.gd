extends Node3D
## GM「地图传送」自检：跑真实 main 场景，先打开 GM 的地图传送开关，
## 按 M 开大图，在图上一个已知屏幕点右键，从弹出来的菜单里选传送，
## 再核对角色（以及他正开着的车）是不是真落在了那个世界坐标上。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/gm_map_teleport_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _main: Node = null
var _player: Player = null
var _map: MapHud = null
var _results: Array = []
var _state := 0
var _state_frame := 0
var _click_at := Vector2.ZERO
var _want := Vector2.ZERO
var _from := Vector3.ZERO
var _done := false


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames > 3000:
		_check("整体没超时", false, "state=%d" % _state)
		_finish()
		return
	var held := _frames - _state_frame
	match _state:
		0:  # 等 main 把 GM 面板和地图挂上来
			if _main.get_node_or_null("GM/Panel") == null \
					or _main.get_node_or_null("MapHud/Panel") == null:
				return
			_player = _main.get_node("Player") as Player
			_map = _main.get_node("MapHud/Panel") as MapHud
			# main 的 _process 只管"鼠标 -> 瞄准点"，headless 下鼠标坐标是垃圾值
			_main.set_process(false)
			_check("main 挂上了 GM 面板和地图", _player != null and _map != null, "")
			if _player == null or _map == null:
				_finish()
				return
			_go(1)
		1:  # 等落地，免得把自由落体算进传送前后的位移
			if held >= 60 or _player.is_on_floor():
				_go(2)
		2:
			GmPanel.map_teleport = true
			_press_key(KEY_M)
			_go(3)
		3:  # 开图后等两帧，_dest_rect 才有正确尺寸
			if held < 3:
				return
			_check("M 打开了大地图", MapHud.is_open, "is_open=%s" % MapHud.is_open)
			_click_at = _map._big_area().get_center()
			_want = _map._screen_to_world(_click_at)
			_from = _player.global_position
			var far := _want.distance_to(Vector2(_from.x, _from.z))
			_check("取到一个离当前位置很远的落点", far > 30.0, "%.0f m" % far)
			_right_click(_click_at)
			_go(4)
		4:
			if held < 3:
				return
			_check("图上右键弹出了传送菜单",
				_map._menu != null and _map._menu.visible,
				"" if _map._menu == null else "菜单项：%s" % _map._menu.get_item_text(0))
			if _map._menu == null:
				_finish()
				return
			_check("菜单就弹在右键那一点上", _map._menu.position == Vector2i(_click_at),
				"菜单 %s 点击 %s" % [str(_map._menu.position), str(_click_at)])
			_map._menu.hide()  # 真点是引擎先收起菜单再发信号，这里手动对齐
			_map._menu.id_pressed.emit(MapHud.TELEPORT_ID)
			_go(5)
		5:
			if held < 6:
				return
			_check_landed(_want, "角色")
			_check("传送完地图自动收起", not MapHud.is_open, "is_open=%s" % MapHud.is_open)
			_go(6)
		6:  # 关掉开关：右键退回成复位视角，不再弹菜单
			GmPanel.map_teleport = false
			_press_key(KEY_M)
			_go(7)
		7:
			if held < 3:
				return
			_map._zoom = 4.0
			_right_click(_map._big_area().get_center())
			_go(8)
		8:
			if held < 3:
				return
			_check("开关关掉后右键是复位视角",
				is_equal_approx(_map._zoom, MapHud.ZOOM_MIN) and not _map._menu.visible,
				"zoom=%.2f menu=%s" % [_map._zoom, _map._menu.visible])
			_press_key(KEY_ESCAPE)
			_go(9)
		9:  # 骑着车传送：车得跟着一起走，否则下一帧就被拽回座位
			if held < 3:
				return
			_get_in_vehicle()
			_go(10)
		10:
			if held < 6:
				return
			_check("角色坐进了车里", _player.is_riding(), "riding=%s" % _player.is_riding())
			if not _player.is_riding():
				_finish()
				return
			GmPanel.map_teleport = true
			_press_key(KEY_M)
			_go(11)
		11:
			if held < 3:
				return
			_click_at = _map._big_area().get_center() + Vector2(120.0, 80.0)
			_want = _map._screen_to_world(_click_at)
			_from = _player.global_position
			_right_click(_click_at)
			_go(12)
		12:
			if held < 3:
				return
			if _map._menu == null:
				_check("骑在车上右键也能弹出传送菜单", false, "菜单未创建")
				_finish()
				return
			_map._menu.hide()
			_map._menu.id_pressed.emit(MapHud.TELEPORT_ID)
			_go(13)
		13:
			if held < 8:
				return
			_check_landed(_want, "连人带车")
			var v := _player.get_vehicle()
			var vd := Vector2(v.global_position.x, v.global_position.z).distance_to(_want)
			_check("车也落在了同一个点", vd < 2.0, "偏 %.1f m" % vd)
			_finish()


func _go(state: int) -> void:
	_state = state
	_state_frame = _frames


func _check_landed(want: Vector2, who: String) -> void:
	var p := _player.global_position
	var d := Vector2(p.x, p.z).distance_to(want)
	_check("%s传送到了右键那个点" % who, d < 2.0,
		"目标 (%.0f, %.0f) 实际 (%.0f, %.0f) 偏 %.1f m" % [want.x, want.y, p.x, p.z, d])
	_check("%s落地高度合理" % who, p.y > -20.0 and p.y < 200.0, "y=%.2f" % p.y)
	_check("%s确实换了地方" % who,
		Vector2(p.x, p.z).distance_to(Vector2(_from.x, _from.z)) > 10.0, "")


func _get_in_vehicle() -> void:
	var vm := _main.get_node_or_null("VehicleManager") as VehicleManager
	if vm == null:
		_check("场景里有 VehicleManager", false, "")
		return
	var v := vm.spawn("vehicle_sedan", _player.global_position + Vector3(4.0, 0.5, 0.0), 0.0)
	if v == null:
		_check("刷出了一台车", false, "")
		return
	v.enter(_player, 0)


func _press_key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)


func _right_click(at: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	ev.position = at
	# 走 _gui_input：大图打开时面板是 MOUSE_FILTER_STOP，真机上鼠标事件被 GUI
	# 吃掉，只到得了 _gui_input，_unhandled_input 根本不会被喊（右键复位老功能
	# 就是这么一直不生效的）。另外 headless 的窗口只有 64x36，用
	# Input.parse_input_event 会把屏幕坐标按 18 倍拉伸成 viewport 坐标，点会落
	# 到地图外，所以这里直接把事件交给地图，坐标系与 _dest_rect() 一致。
	_map._gui_input(ev)


func _check(name: String, ok: bool, detail := "") -> bool:
	_results.append(ok)
	print("[gm-map-tp] %-26s %s  %s" % [name, "PASS" if ok else "FAIL", detail])
	return ok


func _finish() -> void:
	_done = true
	GmPanel.map_teleport = false
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[gm-map-tp] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0)
