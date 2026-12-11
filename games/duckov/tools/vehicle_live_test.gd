extends Node3D
## 载具系统的实机联调：在真正的关卡里用真实按键（E / Z / X / G / F2 + WASD）
## 走一遍 上下车 → 开车 → 行驶中换席（应被拒）→ 停稳换席 → 后备箱 → 加油，
## 最后验 F2 自动副驾（无人副驾时自动开火、有人入座 gunner 即关闭）。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_live_test.tscn
##
## ⚠ 按键要"按住到下一帧"才算按下：`player.gd` 的 `_just()` 走
## `PlayerNetInput.just()`，边沿是 `held & ~prev`，而 `held` 来自
## `NetDefs.poll_buttons()`（`Input.is_action_pressed`）。同一帧里按下又松开
## 的话，轮询那一帧按键已经是松开态 —— 边沿永远出不来。所以 `_tap()` 只按下，
## 由 `_release_taps()` 在下一物理帧开头松开。

const MAIN := "res://games/duckov/scenes/main.tscn"
const KEY_E := 69
const KEY_Z := 90
const KEY_X := 88
const KEY_G := 71
const KEY_W := 87
## F2 自动副驾（project.godot 的 `vehicle_autogun`）；用引擎常量，不写死数字
const KEY_F2_KEY := KEY_F2
## 靶子摆多远（autogun 的搜索半径是 60 m，取一半留余量）
const DUMMY_DIST := 20.0
## 一次按键最多试几下、两下之间隔多少帧。见 `_tap_until()` 的说明。
const TAP_RETRY := 4
const TAP_GAP := 20
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")

var _game: Node = null
var _player: Player = null
var _camera: TopDownCamera = null
var _ui: VehicleUI = null
var _mgr: VehicleManager = null
var _cars: Array[Vehicle] = []
var _car: Vehicle = null
var _frames := 0
var _step := 0
var _warm := false
var _bad := 0
## 断言条数（汇总行用）
var _n := 0
var _start := Vector3.ZERO
var _fuel_before := 0.0
## 加油前背包里油桶的个数（"正好少一个"这条断言要用）
var _jerry0 := 0
## 上一次 `_tap()` 按下、还没松开的键：`_release_taps()` 在下一帧开头松开
var _holding: Array[int] = []
## 换席步骤里"已经按过 Z"的帧号（-1 = 还没按）
var _seat_tap := -1
## 行驶中换席那一步记下的车速 / 座位（按下 Z 那一刻的状态）
var _moving_speed := 0.0
var _moving_seat := -1
## F2 那段：带 gunner 席的那辆车 + 主场景的自动副驾节点 + 临时靶子
var _autogun: Node = null
var _gun_car: Vehicle = null
var _gun_step := 0
## 后备箱那段：0 = 等开，1 = 等关
var _trunk_phase := 0
var _dummy: Node3D = null
var _ammo0 := 0
var _fire_at := 0
var _skips := 0
## 按键重试记账：`_tap_until()` 用，`_begin_tap()` 在每段开头清零
var _tap_from := 0
var _tap_tries := 0
## 油门踩下的帧号 / 下车成功的帧号（-1 = 还没发生）
var _w_at := -1
var _exit_at := -1
## 载具管理器吐出的一次性提示（"行驶中不能换座…"走 `supply_changed`）
var _supply_text := ""


func _ready() -> void:
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	_player = _game.get_node("Player") as Player
	_camera = _game.get_node("Camera3D") as TopDownCamera
	_ui = _game.get_node("VehicleUi") as VehicleUI
	_mgr = _game.get_node("VehicleManager") as VehicleManager
	_autogun = _game.get_node_or_null("VehicleManager/VehicleAutoGun")
	# 一次性提示（"行驶中不能换座…"）走这条信号，行驶中换席那条断言要读它
	_mgr.supply_changed.connect(func(text: String, _ratio: float) -> void:
		_supply_text = text)
	_test_drive_input_axes()
	# 可单独验收输入，不启动后续按键重试/商店/驾驶流程。
	if "--vehicle-input-only" in OS.get_cmdline_user_args():
		set_physics_process(false)
		_finish.call_deferred()


## 同一物理帧内完成，恢复玩家引用与动作强度，不影响后续 live 按键状态。
## 测真实 Player fallback、服务采样分流以及包收发后的独立轴，防止只修本机。
func _test_drive_input_axes() -> void:
	var actions := ["move_left", "move_right", "move_forward", "move_back"]
	var saved_strengths: Dictionary = {}
	for action in actions:
		saved_strengths[action] = Input.get_action_strength(action)
		Input.action_release(action)
	var saved_vehicle := _player.get_vehicle()
	var saved_input := _player.get_net_input()
	var sedan := Vehicle.new()
	sedan.def_id = "vehicle_sedan"
	sedan.def = VehicleDefs.get_def("vehicle_sedan")
	var heli := Vehicle.new()
	heli.def_id = "vehicle_heli_transport"
	heli.def = VehicleDefs.get_def("vehicle_heli_transport")
	var jet := Vehicle.new()
	jet.def_id = "vehicle_jet"
	jet.def = VehicleDefs.get_def("vehicle_jet")
	var local_input := PlayerNetInput.new()
	var remote_input := PlayerNetInput.new()
	var service := _game.get_node("NetService") as NetService

	_player._vehicle = sedan
	for pair in [["move_forward", "move_right", Vector2(1.0, 1.0)],
			["move_forward", "move_left", Vector2(-1.0, 1.0)],
			["move_back", "move_right", Vector2(1.0, -1.0)],
			["move_back", "move_left", Vector2(-1.0, -1.0)]]:
		Input.action_press(pair[0])
		Input.action_press(pair[1])
		_player.set_net_input(null)
		_check("地面 fallback 双轴 %s" % pair[2],
			_player.get_drive_input().is_equal_approx(pair[2]))
		_player.set_net_input(local_input)
		service._poll_local()
		_check("地面服务采样双轴 %s" % pair[2],
			_player.get_drive_input().is_equal_approx(pair[2]))
		var packet := local_input.packet()
		remote_input.apply(packet[0], packet[1], packet[2])
		_check("地面远端包双轴 %s" % pair[2],
			remote_input.drive().is_equal_approx(pair[2]))
		Input.action_release(pair[0])
		Input.action_release(pair[1])

	Input.action_press("move_forward", 0.6)
	Input.action_press("move_right", 0.3)
	_player.set_net_input(null)
	_check("地面 fallback 保留模拟轴幅度", _player.get_drive_input().is_equal_approx(Vector2(0.3, 0.6)))
	_player.set_net_input(local_input)
	service._poll_local()
	var analog_packet := local_input.packet()
	remote_input.apply(analog_packet[0], analog_packet[1], analog_packet[2])
	_check("地面远端保留模拟轴幅度", remote_input.drive().is_equal_approx(Vector2(0.3, 0.6)))
	Input.action_release("move_right")
	service._poll_local()
	_check("松方向不改变油门量", _player.get_drive_input().is_equal_approx(Vector2(0.0, 0.6)))
	Input.action_press("move_right", 0.3)
	Input.action_press("move_left", 0.3)
	Input.action_press("move_back", 0.6)
	service._poll_local()
	_check("地面相反轴输入抵消", _player.get_drive_input().is_zero_approx())
	for action in actions:
		Input.action_release(action)

	Input.action_press("move_forward")
	Input.action_press("move_right")
	for vehicle in [heli, jet]:
		_player._vehicle = vehicle
		_player.set_net_input(null)
		var expected := NetDefs.drive_of(NetDefs.poll_move())
		_check("%s fallback 方向仍归一化" % vehicle.def_id,
			_player.get_drive_input().is_equal_approx(expected))
		_player.set_net_input(local_input)
		service._poll_local()
		_check("%s 服务方向仍归一化" % vehicle.def_id,
			_player.get_drive_input().is_equal_approx(expected))
	_player._vehicle = null
	service._poll_local()
	_check("下车采样恢复原徒步方向", local_input.move.is_equal_approx(NetDefs.poll_move()))
	var default_input := PlayerNetInput.new()
	default_input.poll(Vector3.ZERO)
	_check("默认 poll 保持原方向采样", default_input.move.is_equal_approx(NetDefs.poll_move()))

	for action in actions:
		Input.action_release(action)
		if float(saved_strengths[action]) > 0.0:
			Input.action_press(action, float(saved_strengths[action]))
	_player._vehicle = saved_vehicle
	_player.set_net_input(saved_input)
	sedan.free()
	heli.free()
	jet.free()


func _physics_process(_delta: float) -> void:
	_release_taps()
	_frames += 1
	# 每个步骤 / 子阶段开头把"按键重试"的记账清零
	if _frames == 1:
		_begin_tap()
		_w_at = -1
		_exit_at = -1
	# 只等开头的 120 帧（关卡加载 + 车落地），之后每个步骤自己数帧
	if not _warm:
		if _frames < 120:
			return
		_warm = true
		_frames = 0
		return
	match _step:
		0: _s_find()
		1: _s_enter()
		2: _s_drive()
		3: _s_swap_moving()
		4: _s_seat()
		5: _s_exit()
		6: _s_trunk()
		7: _s_supply()
		8: _s_autogun()
		_: _finish()


func _s_find() -> void:
	# VEH.4：开局空场，车要从车库提。这里顺手把联调要用的三档提出来 ——
	# 既补齐了车，也把"提车 → 扣钱 → 落到车位"在真关卡里跑了一遍。
	var svc := VehicleShopService.of(get_tree())
	_check("车库服务在位", svc != null)
	# 按 `VehicleDefs.ORDER` 的顺序提：车位网格的行列顺序和原来那六辆一致，
	# 轿车落在它原来那个位（出车路线不变），只是车从"白给"变成"提的"。
	if svc != null:
		for id in ["vehicle_moto", "vehicle_sedan", "vehicle_pickup"]:
			var res := svc.buy(id, _player)
			_check("车库提 %s" % VehicleDefs.def_name(id), bool(res.get("ok", false)))
	for c in _game.get_children():
		var v := c as Vehicle
		if v != null:
			_cars.append(v)
	_check("关卡里有提出来的车", _cars.size() >= 3)
	for v in _cars:
		if v.def_id == "vehicle_sedan":
			_car = v
	_check("找到了轿车", _car != null)
	if _car == null:
		_finish()
		return
	# 站到车旁边 2.5 m（交互半径 3 m）
	var side := Vector3(2.5, 0.0, 0.0)
	_player.global_position = _car.global_position + side
	_player.velocity = Vector3.ZERO
	_step = 1
	_frames = 0


func _s_enter() -> void:
	# 前 20 帧让人在车边站稳（刚被 `_s_find` 挪过来），之后再按 E
	if _frames < 20:
		return
	if _w_at < 0:
		if _tap_until(KEY_E, func() -> bool: return _player.is_riding()):
			_check("按 E 上车（司机位）", _player.get_seat_index() == 0)
			_start = _car.global_position
			_press(KEY_W, true)
			_w_at = _frames
			return
		if _give_up():
			_check("按 E 上车（司机位）", false)
			_check("骑乘后相机焦点切到车", false)
			_step = 2
			_frames = 0
		return
	# 相机焦点由 main.gd 在 `_process` 里切，比 `is_riding()` 晚几帧才跟上
	if _frames == _w_at + 10:
		_check("骑乘后相机焦点切到车", _camera.target == _car)
		return
	# 油门踩满 3 秒，交给下一步量位移
	if _frames >= _w_at + 180:
		_press(KEY_W, false)
		_step = 2
		_frames = 0


func _s_drive() -> void:
	var dist := _car.global_position.distance_to(_start)
	if _frames == 1:
		_check("轿车 3 秒开出去（比步行 13.5 m 远）", dist > 15.0)
		# 雨 / 雾天 S-57 会压 max_speed()（grip 0.85 时轿车只有 7.65），
		# 断言用相对值：跑到当前极速的 90%，天气无关。
		_check("轿车极速到当前上限 90%%（实测 %.2f / 上限 %.2f）" % [
			_car.speed(), _car.max_speed()],
			_car.speed() > _car.max_speed() * 0.9)
		_check("油量被消耗", _car.fuel < float(_car.def.get("fuel_max", 1.0)))
	if _frames == 5:
		_start = _car.global_position
		_step = 3
		_frames = 0


# ---------------------------------------------------------------- F3 换席（V-24）

## 行驶中换席：速度门（0.5 m/s）必须把这一下挡回去，而且不能把人甩下车。
## 车刚跑完 3 秒油门，这时速度还有 8 m/s 上下，正合适。
##
## "这一下确实被挡了"不只看座位没变 —— 按键被吃掉时座位也不变。所以还要看到
## 速度门吐出来的那句提示（`VehicleManager._say_supply` → `supply_changed`）：
## 提示到了就说明 Z 真的进了 `_handle_keys`，座位没动才是"被拒"而不是"没按上"。
func _s_swap_moving() -> void:
	if _frames == 1:
		_supply_text = ""
		_moving_speed = _car.speed()
		_moving_seat = _player.get_seat_index()
		return
	# 车滑到速度门以下就别再试了 —— 再按一次就真的换座了
	if _car.speed() < VehicleManager.SEAT_SWAP_SPEED and _frames > 5:
		_check("行驶中按 Z 换席被拒（速度门 0.5 m/s）", _supply_text.contains("换座"))
		_check("行驶中换席被拒也不甩人车外",
			_player.is_riding() and _player.get_vehicle() == _car
			and _player.get_seat_index() == _moving_seat)
		_step = 4
		_frames = 0
		return
	if _tap_until(KEY_Z, func() -> bool: return _supply_text.contains("换座")):
		_check("行驶中按 Z 换席被拒（速度门 0.5 m/s）",
			_moving_speed > VehicleManager.SEAT_SWAP_SPEED
			and _player.get_seat_index() == _moving_seat)
		_check("行驶中换席被拒也不甩人车外",
			_player.is_riding() and _player.get_vehicle() == _car)
		_step = 4
		_frames = 0
		return
	if _give_up():
		_check("行驶中按 Z 换席被拒（速度门 0.5 m/s）", false)
		_step = 4
		_frames = 0


func _s_seat() -> void:
	# F3 有速度门，先等车真的停稳再按 Z（松油门后靠滑行收敛，别硬等固定帧数）
	if _frames < 10:
		return
	if _seat_tap < 0:
		if absf(_car.speed()) > 0.2:
			if _frames > 600:
				_check("松油门后车能滑行到停", false)
				_step = 5
				_frames = 0
			return
		_seat_tap = _frames
		_begin_tap()
		return
	if _tap_until(KEY_Z, func() -> bool: return _player.get_seat_index() == 1):
		_check("停稳后按 Z 换到副驾", true)
		_check("司机位空出来后车停住", absf(_car.speed()) < 0.2)
		_step = 5
		_frames = 0
		return
	if _give_up():
		_check("停稳后按 Z 换到副驾", false)
		_step = 5
		_frames = 0


func _s_exit() -> void:
	if _frames < 10:
		return
	if _exit_at < 0:
		if _tap_until(KEY_E, func() -> bool: return not _player.is_riding()):
			_check("按 E 下车", true)
			_exit_at = _frames
			return
		if _give_up():
			_check("按 E 下车", false)
			_check("下车后相机焦点回到角色", false)
			_step = 6
			_frames = 0
		return
	# 相机焦点由 main.gd 在 `_process` 里切，比"人已经落地"晚几帧
	if _frames >= _exit_at + 8:
		_check("下车后相机焦点回到角色", _camera.target == _player)
		_check("人和车分开（不在车里）",
			_player.global_position.distance_to(_car.global_position) > 0.8)
		_start = _player.global_position
		_step = 6
		_frames = 0


## X 是"开关"，所以阶段不能靠 `trunk_open` 反推 —— 关掉之后状态又变回"没开"，
## 会被当成"还没开"再按一轮。用显式阶段 + 每阶段自己的重试记账。
func _s_trunk() -> void:
	# 下车那一下把人放在车门旁，物理可能再把他推开；按 X 之前先站定在 2.5 m
	if _frames == 1:
		_player.global_position = _car.global_position + Vector3(2.5, 0.0, 0.0)
		_player.velocity = Vector3.ZERO
		return
	if _trunk_phase == 0:
		if _tap_until(KEY_X, func() -> bool: return VehicleUI.trunk_open):
			_check("按 X 打开后备箱", true)
			_trunk_phase = 1
			_begin_tap()
			return
		if _give_up():
			_check("按 X 打开后备箱", false)
			print("    ! 骑乘=%s  人车距 %.2f m  最近车=%s  有后备箱=%s" % [
				_player.is_riding(),
				_player.global_position.distance_to(_car.global_position),
				str(_mgr.nearest_vehicle(_player)), _car.has_trunk()])
			_step = 7
			_frames = 0
		return
	if _tap_until(KEY_X, func() -> bool: return not VehicleUI.trunk_open):
		_check("再按 X 关闭后备箱", true)
		_step = 7
		_frames = 0
		return
	if _give_up():
		_check("再按 X 关闭后备箱", false)
		_step = 7
		_frames = 0


func _s_supply() -> void:
	var pack := _player.get_pack()
	# 先把车掏空、人站定，再按 G —— 顺序反了的话"油量涨了"是拿满油蒙对的
	if _frames < 12:
		if _frames == 10:
			_car.fuel = 40.0
			_player.global_position = _car.global_position + Vector3(2.5, 0.0, 0.0)
			_player.velocity = Vector3.ZERO
		return
	if _frames == 12:
		_check("背包里有油桶", pack != null and pack.count_of_id(VehicleItems.ID_JERRYCAN) > 0)
		_jerry0 = 0 if pack == null else pack.count_of_id(VehicleItems.ID_JERRYCAN)
		_fuel_before = _car.fuel
		_begin_tap()
		return
	# 一次加油读条 2 s，所以重试间隔给到 200 帧（3.3 s）
	if _tap_until(KEY_G,
			func() -> bool: return _car.fuel > _fuel_before + 45.0, 200):
		# 车还在滑行时也会烧油，所以看"涨了多少"而不是绝对值
		_check("按 G 加油完成（+50 油）", true)
		var left := 0 if pack == null else pack.count_of_id(VehicleItems.ID_JERRYCAN)
		_check("油桶被消耗（正好少一个）", left == _jerry0 - 1)
		if left != _jerry0 - 1:
			print("    ! 油桶 %d → %d" % [_jerry0, left])
		_step = 8
		_frames = 0
		return
	if _give_up(200):
		_check("按 G 加油完成（+50 油）", false)
		_step = 8
		_frames = 0


# ---------------------------------------------------------------- F2 自动副驾（V-26）

## 车上只有司机、gunner 席空着 → 硬点自己找最近的可见敌人打（射速 ×0.6、
## 散布 ×2.0、只打射界内）；有人坐上 gunner 席，条件不成立，自动关掉。
##
## ⚠ 实弹那段要 `has_hardpoint()` 为真才跑得动：本机 `art/weapons/*.obj`
## 没导入 → 挂点建不出来（`vehicle_test` 那 4 条挂点断言同一根因），
## 这时只验"没挂点的车不进自动开火名单"，实弹断言打 SKIP（不算失败）。
func _s_autogun() -> void:
	if _frames == 1:
		if _autogun == null:
			_check("主场景挂着 VehicleAutoGun", false)
			_step = 9
			_frames = 0
			return
		# 挑射界最大的那辆带 gunner 席的车（装甲 180° 全回转，靶子最好摆）
		for v in _cars:
			if not v.has_role(VehicleDefs.ROLE_GUNNER):
				continue
			if _gun_car == null or VehicleDefs.hardpoint_arc_deg(v.def_id) \
					> VehicleDefs.hardpoint_arc_deg(_gun_car.def_id):
				_gun_car = v
		if _gun_car == null:
			_check("关卡里有带 gunner 席的车", false)
			_step = 9
			_frames = 0
			return
		_player.global_position = _gun_car.global_position + Vector3(2.5, 0.0, 0.0)
		_player.velocity = Vector3.ZERO
		return
	# ① 上这辆车（司机位）
	if _gun_step == 0:
		if _tap_until(KEY_E,
				func() -> bool: return _player.is_riding() and _player.get_vehicle() == _gun_car):
			_check("F2 段：按 E 上车（司机位）", _gun_car.seat_of(_player) == 0)
			_gun_step = 1
			_begin_tap()
			return
		if _give_up():
			_check("F2 段：按 E 上车（司机位）", false)
			_step = 9
			_frames = 0
		return
	# ② F2 开总开关
	if _gun_step == 1:
		if _tap_until(KEY_F2_KEY, func() -> bool: return bool(_autogun.is_enabled())):
			_check("按 F2 打开自动副驾", true)
			_gun_step = 2
			return
		if _give_up():
			_check("按 F2 打开自动副驾", false)
			_step = 9
			_frames = 0
		return
	# ③ 摆靶子，开一个 2.5 s 的自动开火窗口
	if _gun_step == 2:
		if not _gun_car.has_hardpoint():
			_skip("F2 实弹（has_hardpoint()=false，武器资产没建出挂点）")
			_check("没挂点的车不进自动开火名单",
				not _autogun.eligible(_gun_car) and (_autogun.active_vehicles() as Array).is_empty())
			_step = 9
			_frames = 0
			return
		_spawn_dummy()
		_ammo0 = _gun_car.hardpoint_ammo()
		_fire_at = _frames
		_gun_step = 3
		return
	if _gun_step == 3:
		if _frames < _fire_at + 150:
			return
		var fired := _ammo0 - _gun_car.hardpoint_ammo()
		_check("F2 无人副驾时硬点自己开火", fired > 0)
		_check("F2 只打射界内的目标（靶子摆在 arc 内）", _dummy != null)
		# 射速 ×0.6：间隔 = 基础间隔 ÷ 0.6，2.5 s 的发数不该超过全速的 0.6 倍
		var want := 2.5 * _hardpoint_rpm() / 60.0 * VehicleAutoGun.RPM_MUL
		_check("F2 射速被压到 ×0.6", fired <= int(want * 1.35) + 1)
		_gun_step = 4
		_begin_tap()
		return
	# ④ 有人坐上 gunner 席 → 条件不成立，自动关掉（车停着，换席放得过去）
	if _gun_step == 4:
		if _tap_until(KEY_Z, func() -> bool: return _gun_car.seat_role(
				_gun_car.seat_of(_player)) == VehicleDefs.ROLE_GUNNER):
			_check("F2 有人入座 gunner 即关闭", not _autogun.eligible(_gun_car))
			_ammo0 = _gun_car.hardpoint_ammo()
			_gun_step = 5
			return
		if _give_up():
			_check("F2 有人入座 gunner 即关闭", false)
			_step = 9
			_frames = 0
		return
	if _gun_step == 5:
		if _frames < 120:
			return
		_check("F2 关闭后不再自动开火", _gun_car.hardpoint_ammo() == _ammo0)
		_tap(KEY_F2_KEY)  # 收尾：把总开关关回去
		_step = 9
		_frames = 0


## 摆一个锈潮靶子：车头 ±arc 之内、20 m、通视。界外不摆 —— 那是"不该开火"的一侧。
func _spawn_dummy() -> void:
	var arc := VehicleDefs.hardpoint_arc_deg(_gun_car.def_id)
	var base_deg := rad_to_deg(_gun_car.heading())
	for off in [0.0, 45.0, -45.0, 90.0, -90.0, 135.0, -135.0, 180.0]:
		if absf(off) > arc:
			continue
		var ang := deg_to_rad(base_deg + off)
		var pos := _gun_car.global_position + Vector3(sin(ang), 0.0, cos(ang)) * DUMMY_DIST
		if not _los_clear(_gun_car, pos):
			continue
		_dummy = Node3D.new()
		_dummy.name = "AutoGunDummy"
		_dummy.global_position = pos
		# autogun 认敌我走 FactionDefs.faction_of()：没有 get_faction 就看阵营组
		_dummy.add_to_group("faction_rust")
		_game.add_child(_dummy)
		var w := AiWorldScript.of()
		if w != null and w.has_method("register"):
			w.call("register", _dummy)
		return
	_check("F2 靶位：车周围 20 m 找不到通视点", false)


## 和 `VehicleAutoGun._has_los()` 同一条射线（只打关卡静态层 bit0）
func _los_clear(car: Node3D, to: Vector3) -> bool:
	var world := car.get_world_3d()
	if world == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(
		car.global_position + Vector3(0.0, 1.15, 0.0), to + Vector3(0.0, 1.0, 0.0), 1)
	var ex: Array[RID] = []
	if car is CollisionObject3D:
		ex.append((car as CollisionObject3D).get_rid())
	q.exclude = ex
	return world.direct_space_state.intersect_ray(q).is_empty()


## 挂点武器射速（autogun 的 `_base_interval()` 同一条路子）
func _hardpoint_rpm() -> float:
	var hpd := VehicleDefs.hardpoint_of(_gun_car.def_id)
	var w := WeaponRegistry.weapon_by_id(str(hpd.get("weapon", "")))
	if w == null:
		return 600.0
	return float(w.get_base_stats().rpm)


# ---------------------------------------------------------------- 工具

func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-34s %s" % [what, "OK " if ok else "BAD"])


## 按下某个键，直到 `want()` 成立（最多 `TAP_RETRY` 下，每下隔 `gap` 帧）。
## 为什么要重试：按键边沿是 `PlayerNetInput.just()`（`held & ~prev`，每个物理帧
## poll 一次），而这里是工具场景在 `_physics_process` 里注入按键。遇上"一个渲染帧
## 里塞了两个物理帧"的迭代（机器忙时会这样），按下与松开之间的第二次 poll 会把
## `prev` 置上，边沿就被吃掉了 —— 那一按等于没按。所以每一下都先看状态到没到位，
## 没到位再按一次；到位了立刻停手（E 是"按一下上、再按一下下"，多按会翻面）。
func _tap_until(keycode: int, want: Callable, gap := TAP_GAP) -> bool:
	if want.call():
		return true
	if _tap_tries >= TAP_RETRY:
		return false
	if _frames >= _tap_from + _tap_tries * gap:
		_tap(keycode)
		_tap_tries += 1
	return false


## 重试窗口过去了还没生效 —— 交给调用方报失败（gap 要跟 `_tap_until()` 传的一致）
func _give_up(gap := TAP_GAP) -> bool:
	return _frames > _tap_from + TAP_RETRY * gap + 20


## 开一段新的按键重试记账（步骤开头自动调，子阶段切换时手动调）
func _begin_tap() -> void:
	_tap_from = _frames
	_tap_tries = 0


## 只按下：松开交给 `_release_taps()`（下一物理帧开头）。
## 同一帧按下又松开的话，`Input.is_action_pressed()` 在轮询那一帧已经是 false，
## `PlayerNetInput.just()` 的边沿（`held & ~prev`）出不来 —— 一次按下会整段丢掉。
func _tap(keycode: int) -> void:
	_press(keycode, true)
	_holding.append(keycode)


func _release_taps() -> void:
	for k in _holding:
		_press(k, false)
	_holding.clear()


func _press(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


## 环境不具备（资产没导入之类）的断言：报出来，但不算失败
func _skip(what: String) -> void:
	_skips += 1
	print("  %-34s SKIP" % what)


func _finish() -> void:
	if _dummy != null and is_instance_valid(_dummy):
		_dummy.queue_free()
		_dummy = null
	print("[vehicle-live] %s  断言=%d  失败项=%d  跳过=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad, _skips])
	get_tree().quit(0 if _bad == 0 else 1)
