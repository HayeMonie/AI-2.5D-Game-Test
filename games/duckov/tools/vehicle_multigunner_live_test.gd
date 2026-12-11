extends Node3D
## 多功能战车真实按键联调：主场景 + 真实 Player + E 上车 + W 驾驶。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/vehicle_multigunner_live_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const CAR_AT := Vector3(219.5, 0.5, -610.0)

var _game: Node = null
var _player: Player = null
var _mgr: VehicleManager = null
var _svc: VehicleShopService = null
var _v: Vehicle = null
var _n := 0
var _bad := 0
var _frames := 0
var _step := 0
var _start := Vector3.ZERO
var _e_at := 0
var _ammo0 := 0


func _ready() -> void:
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	_player = _game.get_node("Player") as Player
	_mgr = _game.get_node("VehicleManager") as VehicleManager
	_svc = VehicleShopService.of(get_tree())
	var at := CAR_AT
	if _svc != null:
		var slot := _svc.free_spot(FactionDefs.ALLY)
		if slot != Vector3.ZERO:
			at = slot + Vector3(0.0, 0.5, 0.0)
	_v = _mgr.spawn("vehicle_multigunner", at, 180.0)
	_check("刷出多功能战车", _v != null)
	if _v == null:
		_finish()
		return
	_player.global_position = _v.global_position + Vector3(3.8, 0.0, 0.0)
	_player.velocity = Vector3.ZERO
	# 放一个商人站在车尾，模拟车位贴着商店/后勤站点：
	# E 必须优先上车，不能被商人面板抢走。
	var merchant := ShopMerchant.new()
	merchant.path_id = 900001
	merchant.faction = FactionDefs.ALLY
	_game.add_child(merchant)
	merchant.global_position = _v.global_position + Vector3(0.0, 0.0, 3.0)
	await _frames_wait(120)
	_frames = 0
	_step = 1


func _physics_process(_delta: float) -> void:
	_frames += 1
	match _step:
		1:
			if _frames < 20:
				return
			var near := _mgr.nearest_vehicle(_player)
			print("[ifv-live] dist=%.2f near=%s destroyed=%s seats=%d" % [
				_player.global_position.distance_to(_v.global_position),
				"-" if near == null else near.def_id,
				str(_v.destroyed), _v.seat_count()])
			_check("最近载具识别到多功能战车", near == _v)
			_check("玩家满足座位契约", Vehicle.fulfills_seat_contract(_player))
			_check("大车交互半径 4.2", is_equal_approx(
				float(_v.def.get("interact_range", 0.0)), 4.2))
			_check("物理位置在交互半径内",
				_player.global_position.distance_to(_v.global_position)
				< float(_v.def.get("interact_range", VehicleDefs.INTERACT_RANGE)))
			_player.global_position = _v.global_position + Vector3(4.5, 0.0, 0.0)
			_check("4.5 m 不会误识别", _mgr.nearest_vehicle(_player) == null)
			_player.global_position = _v.global_position + Vector3(3.8, 0.0, 0.0)
			for off in [Vector3(2.5, 0.0, 0.0), Vector3(0.0, 0.0, -2.5),
					Vector3(0.0, 0.0, 2.5)]:
				print("[ifv-live] approach %s dist=%.2f" % [
					str(off), _v.global_position.distance_to(_v.global_position + off)])
			_key_e(true)
			_e_at = _frames
			_step = 2
		2:
			if _frames == _e_at + 12:
				_key_e(false)
			if _frames < _e_at + 20:
				return
			_check("按 E 后进入多功能战车", _player.is_riding()
				and _player.get_vehicle() == _v)
			_check("进入的是司机席", _player.get_seat_index() == 0)
			_check("车边 E 没被商人面板抢走", not TraderPanel.is_open)
			if not _player.is_riding():
				print("[ifv-live] panels trader=%s logi=%s logi_v2=%s team=%s" % [
					str(TraderPanel.is_open), str(LogiPanel.is_open),
					str(LogiV2Panel.is_open), str(TeamLogiPanel.is_open)])
				var direct := _v.enter(_player, 0)
				print("[ifv-live] direct enter=", direct)
				_check("直接 enter(0) 能进车", direct >= 0)
			_start = _v.global_position
			_press_w(true)
			_step = 3
			_frames = 0
		3:
			if _frames < 90:
				return
			_press_w(false)
			var moved := _start.distance_to(_v.global_position)
			_check("司机席 W 能开动（位移 > 1 m）", moved > 1.0)
			_check("车速 > 0.5 m/s", _v.speed() > 0.5)
			print("[ifv-live] moved=%.2f speed=%.2f fuel=%.1f" % [
				moved, _v.speed(), _v.fuel])
			_step = 4
			_frames = 0
		4:
			# Z 换座有 0.5 m/s 速度门；等车滑停再按，避免把"行驶中拒绝"误判成失败
			if absf(_v.speed()) > 0.3 and _frames < 360:
				return
			_check("松油门后车能停住", absf(_v.speed()) <= 0.3)
			Input.action_press("vehicle_seat")
			_step = 5
			_frames = 0
		5:
			if _frames >= 4:
				Input.action_release("vehicle_seat")
			if _player.get_seat_index() != 1 and _frames < 24:
				return
			_check("停车后按 Z 换到副驾席", _player.get_seat_index() == 1)
			Input.action_press("ads")
			_step = 6
			_frames = 0
		6:
			if _frames >= 4:
				Input.action_release("ads")
			if not _v.is_gripped() and _frames < 24:
				return
			_check("副驾右键握把接管车顶火力", _v.is_gripped())
			_check("司机已离开驾驶席", _v.seat_of(_player) == 1)
			_ammo0 = _v.hardpoint_ammo()
			_check("导弹舱初始有弹", _ammo0 > 0)
			Input.action_press("fire")
			_step = 7
			_frames = 0
		7:
			if _frames < 24:
				return
			Input.action_release("fire")
			_check("副驾左键能发射导弹", _v.hardpoint_ammo() < _ammo0)
			print("[ifv-live] gunner ammo %d -> %d" % [_ammo0, _v.hardpoint_ammo()])
			_finish()


func _press_w(on: bool) -> void:
	if on:
		Input.action_press("move_forward")
	else:
		Input.action_release("move_forward")


func _key_e(pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_E
	ev.keycode = KEY_E
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-44s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	print("[ifv-live] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _frames_wait(n: int) -> void:
	for i in n:
		await get_tree().physics_frame
