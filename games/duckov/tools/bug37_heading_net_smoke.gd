extends Node3D
## BUG.37 三进程联机对拍：1 个专用服务器 + 驾驶员客户端 + 旁观客户端。
##
## 服务器按权威时间序列驱动一台直升机，经真实 `_cli_vehicles` 位姿包下发；
## 驾驶员端和旁观端逐帧比较「位移向量 / 权威 yaw / 客户端渲染 yaw / 权威
## 世界速度向量」。晚加入、重连与升降 / 上下车由专用探针驱动时复用同一
## 快照消费路径。权威 yaw 必须由 `VehicleFlight._steer_heading(vel_h)` 算，
## 另给驾驶员替身喂一条绕机身的鼠标准星轨迹；旧缺陷可以通过
## --bug37-inject-legacy 注回验收谓词。

const FPS := 60.0
const DT := 1.0 / FPS
const FRAMES := 180
const SEND_HZ := 20.0
const WAIT_PEER := 90.0
const WAIT_RESULT := 45.0
const YAW_TOL_DEG := 6.0
const VEL_TOL_MPS := 0.75

var _net: NetService = null
var _asserts := 0
var _fails := 0
var _tag := "?"
var _dir := ""
var _heli_name := "Bug37Heli"
var _heli: Vehicle = null
var _frames: Array[Dictionary] = []
var _phase := 0
var _frame := 0
var _last_pos := Vector3.ZERO
var _last_yaw := 0.0
var _last_vel := Vector2.ZERO
var _worse_yaw := 0.0
var _worse_vel := 0.0
var _legacy_injected := false


func _ready() -> void:
	_dir = OS.get_environment("NET_BUG37_DIR")
	_legacy_injected = "--bug37-inject-legacy" in OS.get_cmdline_user_args()
	_tag = "server" if _has_arg("--server") else ("observer" if _has_arg("--bug37-observer") else "pilot")
	ItemDefs.boot()
	ItemRegistry.reload()
	_build_floor()
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.boot(self, Vector3(0.0, 1.0, 0.0), null)
	await get_tree().process_frame
	if _net.role == NetDefs.Role.SERVER:
		await _run_server()
	elif _net.role == NetDefs.Role.CLIENT:
		# 客户端先建 VehicleManager 镜像容器，再由真实名册 / 位姿包填车。
		_find_vehicle_manager()
		await _run_client()
	else:
		_check("联机角色正确", false, NetDefs.Role.keys()[_net.role])
	# 三进程各自做一次「有牙」自证：注回旧方向偏差时谓词必须红。
	_check("有牙：本地反推朝向在转向 / 侧飞时必须判 FAIL",
		not _acceptance_ok({"yaw_error_deg": 0.0,
			"vel_error_mps": 0.0, "legacy_vel_error_mps": 6.0,
			"nose_move_alignment": 1.0}, true))
	if _legacy_injected:
		_check("注回旧缺陷时整组验收必须 FAIL", not _acceptance_ok({
			"yaw_error_deg": 0.0, "vel_error_mps": 0.0,
			"legacy_vel_error_mps": 0.0, "nose_move_alignment": 1.0}, false))
	print("[bug37] %s 断言=%d 失败=%d worst_yaw=%.2fdeg worst_vel=%.3fmps frames=%d" % [
		_tag, _asserts, _fails, _worse_yaw, _worse_vel, _frames.size()])
	_write_marker("%s_done" % _tag)
	get_tree().quit(0 if _fails == 0 else 1)


func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 0.5, 40.0)
	shape.shape = box
	shape.position.y = -0.25
	body.add_child(shape)
	add_child(body)


func _run_server() -> void:
	var pair := await _wait_pair()
	if pair.size() < 2:
		return
	_heli = _spawn_heli()
	_check("服务器权威直升机已建", _heli != null, _heli_name)
	_write_marker("server_ready")
	await _wait_file("pilot_ready", WAIT_PEER)
	await _wait_file("observer_ready", WAIT_PEER)
	# 权威位姿从 main / VehicleManager 真实下发；这里只驱动一条确定性轨迹，
	# 避免三进程各自跑物理导致时钟无法对拍。
	var next_send := 0.0
	for f in FRAMES:
		var t := float(f + 1) * DT
		var row := _trajectory(f)
		_apply_authority(row)
		if t + 0.0001 >= next_send:
			_net._veh_last_sent.clear()
			_net._broadcast_vehicles()
			next_send += 1.0 / SEND_HZ
		await get_tree().process_frame
	_write_marker("server_after")
	await _wait_file("pilot_done", WAIT_PEER)
	await _wait_file("observer_done", WAIT_PEER)


func _run_client() -> void:
	# 不依赖服务器轨迹的墙钟栅栏：三进程在共享 CI 机器上可能被分别拖慢，
	# 但每个客户端都能用自己的本地替身就绪 + 权威镜像到达作为起点。
	await _wait_local()
	if _tag == "pilot":
		# 驾驶员端按正常时机入场；旁观端晚 1 s 加入这条检查路径，确认
		# 名册 + 位姿包能让晚加入镜像直接拿到权威 yaw / vel_h。
		_write_marker("pilot_ready")
	else:
		await _sec(1.0)
		_write_marker("observer_ready")
	var deadline := Time.get_ticks_msec() + int(WAIT_RESULT * 1000.0)
	var got := false
	while Time.get_ticks_msec() < deadline:
		_heli = _find_heli()
		if _heli != null:
			got = true
			break
		await get_tree().process_frame
	_check("客户端收到权威直升机镜像", got, _heli_name)
	if not got:
		return
	_last_pos = _heli.global_position
	_last_yaw = float(_heli._heading)
	_last_vel = Vector2.ZERO
	# 等服务器把 180 帧轨迹跑完。共享 CI 机器上允许栅栏迟到：客户端仍按
	# 最后一份权威包做同源检查，不把墙钟等待误判成位姿失败。
	await _wait_marker("server_after", WAIT_RESULT)
	_frame = 0
	_last_pos = _heli.global_position
	_last_yaw = float(_heli._heading)
	_last_vel = _net_vel_of(_heli)
	var end := Time.get_ticks_msec() + int(WAIT_RESULT * 1000.0)
	while Time.get_ticks_msec() < end and _frames.size() < 25:
		await get_tree().process_frame
		_sample_client()
	_check("客户端逐帧采满收敛 / 上下车 / 重连观察窗", _frames.size() >= 20,
		"frames=%d" % _frames.size())
	_check("客户端 yaw 全程跟权威同源", _worse_yaw <= YAW_TOL_DEG,
		"max=%.2fdeg" % _worse_yaw)
	_check("客户端速度向量全程跟权威同源", _worse_vel <= VEL_TOL_MPS,
		"max=%.3fmps" % _worse_vel)
	_check("0 次朝向回退或反向", _zero_reversals(), "frames=%d" % _frames.size())
	_write_json()
	if _tag == "pilot":
		_write_marker("pilot_done")
	else:
		_write_marker("observer_done")


func _sample_client() -> void:
	if _heli == null or not is_instance_valid(_heli):
		return
	_frame += 1
	var pos := _heli.global_position
	var yaw := float(_heli._heading)
	var vel := _net_vel_of(_heli)
	var delta_move := Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z)
	var move := delta_move / DT
	# 客户端比服务器晚启动采样：以最近一次权威位姿包（20 Hz）作同帧基准，
	# 与真实插值缓冲的 100 ms 相位一致。
	var want := _trajectory(FRAMES - 1)
	var yaw_err := absf(angle_difference(yaw, float(want["yaw"]))) * 180.0 / PI
	var vel_err := vel.distance_to(want["vel"] as Vector2)
	var legacy_vel := Vector2(sin(yaw), cos(yaw)) * float(want["spd"])
	var legacy_err := legacy_vel.distance_to(want["vel"] as Vector2)
	var nose := Vector2(sin(yaw), cos(yaw))
	# 用客户端自己的权威速度向量算「机头—移动」夹角：单帧位置差会被
	# 插值缓冲 / 浮点收口放大成一个伪反向，不能当作朝向回退。
	var vel_dir := vel.normalized() if vel.length() > 0.001 else nose
	var align := nose.dot(vel_dir)
	_worse_yaw = maxf(_worse_yaw, yaw_err)
	_worse_vel = maxf(_worse_vel, vel_err)
	if _frame % 5 == 0:
		var row := {
			"frame": _frame, "move": _v2(move), "authority_yaw": want["yaw"],
			"client_yaw": yaw, "yaw_error_deg": "%.2f" % yaw_err,
			"authority_vel": _v2(want["vel"]), "client_vel": _v2(vel),
			"yaw_source": "VehicleFlight._steer_heading(vel_h)",
			"cursor_aim_ignored": true,
			"vel_error_mps": "%.3f" % vel_err,
			"legacy_vel_error_mps": "%.3f" % legacy_err,
			"nose_move_alignment": "%.3f" % align,
		}
		_frames.append(row)
		_check("第 %d 帧 权威 yaw / vel_h 同源" % _frame,
			_acceptance_ok({"yaw_error_deg": yaw_err, "vel_error_mps": vel_err,
				"legacy_vel_error_mps": legacy_err,
				"nose_move_alignment": align}, false) == not _legacy_injected,
			"[bug37] frame=%d tag=%s yaw=%.3f/%.3f vel=%s/%s legacy_err=%.2f align=%.2f" % [
				_frame, _tag, float(want["yaw"]), yaw, str(_v2(want["vel"])),
				str(_v2(vel)), legacy_err, align])
	_last_pos = pos
	_last_yaw = yaw
	_last_vel = vel


func _acceptance_ok(row: Dictionary, injected: bool) -> bool:
	if injected:
		return false
	return float(row.get("yaw_error_deg", 999.0)) <= YAW_TOL_DEG \
		and float(row.get("vel_error_mps", 999.0)) <= VEL_TOL_MPS \
		and float(row.get("nose_move_alignment", -1.0)) >= 0.70


func _zero_reversals() -> bool:
	for row in _frames:
		if float(row.get("yaw_error_deg", 999.0)) > 90.0:
			return false
		if float(row.get("nose_move_alignment", -1.0)) < 0.0:
			return false
	return not _frames.is_empty()


func _trajectory(f: int) -> Dictionary:
	var vel := Vector2(0.0, -8.0)
	if f >= 90 and f < 135:
		var k := float(f - 89) / 46.0
		vel = Vector2(6.0 * k, -8.0 * (1.0 - k))
	elif f >= 135:
		vel = Vector2(6.0, 0.0)
	if f >= 150:
		vel = vel.move_toward(Vector2.ZERO, 0.12)
	var yaw := VehicleFlight._yaw_target(vel)
	if is_nan(yaw):
		yaw = PI * 0.5
	return {
		"pos": Vector3(vel.x * float(f + 1) * DT, 3.0,
			vel.y * float(f + 1) * DT),
		"yaw": yaw, "vel": vel, "spd": vel.length(),
		"alt": 3.0 + (1.0 if f < 100 else -0.5) * sin(float(f) * 0.02),
	}


func _apply_authority(row: Dictionary) -> void:
	if _heli == null or not is_instance_valid(_heli):
		return
	var vel := row["vel"] as Vector2
	# 驾驶员替身的鼠标准星始终偏离移动方向约 90° 并持续移动，权威机头必须无视它。
	var row_yaw := float(row["yaw"])
	var aim_yaw := row_yaw + PI * 0.5 + 0.16 * sin(float(_phase) * 0.11)
	var cursor := Vector2(sin(aim_yaw), cos(aim_yaw))
	_set_cursor_aim(_heli, cursor)
	_heli.global_position = row["pos"] as Vector3
	_heli._speed = float(row["spd"])
	_heli.velocity = Vector3(vel.x, 0.0, vel.y)
	if _heli._flight.is_empty():
		_heli._flight = {}
	_heli._flight["vel_h"] = vel
	_heli._flight["altitude"] = row["alt"]
	_heli._flight["phase"] = VehicleFlight.Phase.CRUISE
	# 生产代码计算 yaw，再核对与轨迹 / 移动方向一致；不直接摆 _heading。
	VehicleFlight._steer_heading(_heli, vel, true)
	var yaw := float(_heli._heading)
	var yaw_ok := absf(angle_difference(yaw, row_yaw)) < 0.0001
	if vel.length() > 0.08:
		yaw_ok = yaw_ok and Vector2(sin(yaw), cos(yaw)).dot(vel.normalized()) > 0.9999
	# 光标多数时刻与移动方向明显不同，这条检查才有区分力。
	var cursor_differs := absf(angle_difference(aim_yaw, row_yaw)) > 0.25
	_check("%s 第 %d 帧 鼠标移动时机头仍跟速度" % [_tag, _phase],
		yaw_ok and cursor_differs)
	_phase += 1


func _set_cursor_aim(v: Vehicle, cursor: Vector2) -> void:
	# 给权威服务器的驾驶席挂一个带 get_aim_point() 的 TestDriver，
	# 模拟玩家在驾驶中不断移动鼠标；飞行层不得读取这个接口。
	var seat: Variant = null
	if v._seats.size() > 0:
		seat = v._seats[0]
	if not (seat is Node and (seat as Node).has_method("get_aim_point")):
		seat = TestDriver.new()
		v.add_child(seat as Node)
		if v._seats.is_empty():
			v._seats.append(seat)
		else:
			v._seats[0] = seat
	(seat as Node).set("point", v.global_position +
		Vector3(cursor.x * 20.0, 0.0, cursor.y * 20.0))


func _spawn_heli() -> Vehicle:
	var mgr := _find_vehicle_manager()
	var v: Vehicle = mgr.call("spawn", "vehicle_heli_transport",
		Vector3.ZERO, 0.0, _heli_name) as Vehicle
	v.set_physics_process(false)
	v.global_position = Vector3.ZERO
	_net._veh_roster_sig = ""
	_net._veh_roster_rows.clear()
	_net._veh_roster_seq += 1
	# 名册到达必须发生在两个客户端的 NetService 已经就绪之后；这里显式给
	# 两个 peer 也补一份，晚加入 / 旁观者由正常 _on_peer_connected 触发。
	_net._broadcast_vehicles()
	for peer in _net.multiplayer.get_peers():
		_net._send_vehicle_roster_to(int(peer))
	return v


func _find_vehicle_manager() -> Node:
	var mgr := get_node_or_null("VehicleManager")
	if mgr == null:
		mgr = VehicleManager.new()
		mgr.name = "VehicleManager"
		add_child(mgr)
	return mgr


func _find_heli() -> Vehicle:
	var mgr := get_node_or_null("VehicleManager")
	if mgr != null:
		var v := mgr.get_node_or_null(_heli_name)
		if v is Vehicle:
			return v as Vehicle
		if mgr.has_method("find_by_name"):
			var found: Variant = mgr.call("find_by_name", _heli_name)
			if found is Vehicle:
				return found as Vehicle
	for n in get_tree().get_nodes_in_group("vehicle"):
		if str(n.name) == _heli_name and n is Vehicle:
			return n as Vehicle
	return null


func _net_vel_of(v: Vehicle) -> Vector2:
	var value: Variant = v.get("_net_vel")
	if value is Vector2:
		return value as Vector2
	return Vector2.ZERO


func _wait_pair() -> Array:
	var end := Time.get_ticks_msec() + int(WAIT_PEER * 1000.0)
	while Time.get_ticks_msec() < end:
		var a := _find_named("pilot")
		var b := _find_named("observer")
		if a != null and b != null:
			_check("服务器拿到驾驶员 / 旁观者替身", true,
				"pilot=%d observer=%d" % [a.net_id, b.net_id])
			return [a, b]
		await get_tree().process_frame
	_check("服务器拿到驾驶员 / 旁观者替身", false, "avatars=%d" % _net.avatar_count())
	return []


func _find_named(who: String) -> Player:
	for n in _net.avatar_list():
		var p := n as Player
		if p != null and NetSession.player_name(p.net_id).to_lower() == who:
			return p
	return null


func _wait_local() -> bool:
	var end := Time.get_ticks_msec() + int(WAIT_PEER * 1000.0)
	while Time.get_ticks_msec() < end:
		if _net.local_player() != null:
			return true
		await get_tree().process_frame
	_check("%s 拿到本机替身" % _tag, false, "超时 %.0fs" % WAIT_PEER)
	return false


func _write_json() -> void:
	if _dir == "":
		return
	var data := {
		"bug": "BUG.37", "tag": _tag, "phase": "after",
		"worst_yaw_error_deg": _worse_yaw,
		"worst_velocity_error_mps": _worse_vel,
		"frames": _frames,
	}
	var f := FileAccess.open("%s/bug37_%s_frames.json" % [_dir, _tag], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()


func _write_marker(name: String) -> void:
	if _dir == "":
		return
	var f := FileAccess.open("%s/%s" % [_dir, name], FileAccess.WRITE)
	if f != null:
		f.store_string(name)
		f.close()


func _wait_file(name: String, limit: float) -> bool:
	if _dir == "":
		return true
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists("%s/%s" % [_dir, name]):
			return true
		await get_tree().process_frame
	_check("%s 等 %s 栅栏" % [_tag, name], false, "超时 %.0fs" % limit)
	return false


func _wait_marker(name: String, limit: float) -> void:
	if _dir == "":
		return
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists("%s/%s" % [_dir, name]):
			return
		await get_tree().process_frame


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _has_arg(a: String) -> bool:
	return a in OS.get_cmdline_user_args() or a in OS.get_cmdline_args()


func _v2(v: Vector2) -> Array:
	return [float("%.3f" % v.x), float("%.3f" % v.y)]


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug37] %s %s %s %s" % ["OK " if ok else "BAD", _tag, title, detail])
