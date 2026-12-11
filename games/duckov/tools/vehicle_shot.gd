extends Node3D
## 载具的实机截图：把关卡渲到离屏 SubViewport，拍三张——
##   _vehicle_lot.png   站在停车场里看六辆车
##   _vehicle_drive.png 开着轿车跑起来（HUD 有车速 / 油量 / 耐久）
##   _vehicle_trunk.png 打开后备箱面板
## 用法: godot --rendering-driver d3d12 --path <proj> --resolution 1280x720 res://games/duckov/tools/vehicle_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
const WARMUP := 150

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _car: Vehicle = null
var _frames := 0
var _done := false
var _step := 0
var _busy := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done or _busy:
		return
	_busy = true
	if _step == 0:
		await _shot_lot()
		_step = 1
	elif _step == 1:
		await _shot_drive()
		_step = 2
	elif _step == 2:
		await _shot_trunk()
		_done = true
	_busy = false
	if _done:
		get_tree().quit(0)


func _shot_lot() -> void:
	_ensure_cars()
	for c in _game.get_children():
		var v := c as Vehicle
		if v != null and v.def_id == "vehicle_sedan":
			_car = v
	if _car == null:
		return
	# 站到停车场中间，让六辆车都进画面
	_player.global_position = _car.global_position + Vector3(6.0, 2.0, 4.0)
	await _two_frames()
	await _two_frames()
	_save("res://games/duckov/tools/_vehicle_lot.png")


## 出生点改为购买制后，截图工具自己摆六辆车；落点直接用商人服务的车位。
func _ensure_cars() -> void:
	var mgr := _game.get_node_or_null("VehicleManager") as VehicleManager
	var shop := VehicleShopService.of(_game.get_tree())
	if mgr == null or shop == null or not mgr.vehicles().is_empty():
		return
	for i in VehicleDefs.ORDER.size():
		mgr.spawn(VehicleDefs.ORDER[i], shop.slot_position(FactionDefs.ALLY, i), 180.0)


func _shot_drive() -> void:
	if _car == null:
		return
	_player.global_position = _car.global_position + Vector3(2.2, 1.0, 0.0)
	await _two_frames()
	_tap(69)  # E 上车
	await _two_frames()
	print("[shot] riding=%s seat=%d" % [str(_player.is_riding()), _player.get_seat_index()])
	_press(87, true)  # W 油门
	for i in 120:
		await get_tree().process_frame
	await _two_frames()
	print("[shot] speed=%.2f m/s (%.0f km/h) fuel=%.1f hp=%.1f" % [
		_car.speed(), _car.speed_kmh(), _car.fuel, _car.hp])
	_save("res://games/duckov/tools/_vehicle_drive.png")
	_press(87, false)


func _shot_trunk() -> void:
	if _car == null:
		return
	_tap(69)  # E 下车
	await _two_frames()
	await _two_frames()
	_player.global_position = _car.global_position + Vector3(2.2, 1.0, 0.0)
	await _two_frames()
	await _two_frames()
	_tap(88)  # X 后备箱
	await _two_frames()
	await _two_frames()
	print("[shot] trunk_open=%s" % str(VehicleUI.trunk_open))
	_save("res://games/duckov/tools/_vehicle_trunk.png")


func _tap(keycode: int) -> void:
	_press(keycode, true)
	_press(keycode, false)


func _press(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[shot] %s err=%d" % [path, img.save_png(path)])
