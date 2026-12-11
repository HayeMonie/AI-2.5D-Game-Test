extends Node3D
## BUG.50 载具多人席位常驻断言（取证 / 归因 / 修复 / 验收一体）。
## 用法: godot --headless --path <repo> res://games/duckov/tools/vehicle_multi_seat_test.tscn
##
## 覆盖「席位表 role 分配 → 登车意图 → 服务器裁决 → 座位快照广播 → 客户端渲染」
## 五层读数，以及多人登车 → 满座 → 换座 → 下车 → 晚加入 → 掉线释放 →
## 席位唯一性 → 注入自证（BUG-182）。
##
## 权威边界按 C4：只有 `NetDefs.simulates(role)` 为真的一侧才改世界状态；
## RPC 入口保持在 `Main` 下 `net_service`（C3），这里只做静态层对拍。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const VEHICLE_CREW_X := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")

## 诊断输出的总开关：DUCKOV_SEAT_DIAG=1 时打印五层读数
const DIAG := true

var _n := 0
var _bad := 0
var _mgr: VehicleManager = null
var _srv: NetService = null
var _cli: NetService = null
var _cli_mgr: VehicleManager = null


func _ready() -> void:
	await _run()
	print("[veh-multi] 断言=%d 失败=%d" % [_n, _bad])
	if _bad == 0:
		print("[veh-multi] 全部通过  断言=%d  失败项=0" % [_n])
	else:
		print("[veh-multi] 有失败项  断言=%d  失败项=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _run() -> void:
	_srv = NetService.new()
	_srv.name = "SeatServer"
	_srv.role = NetDefs.Role.SERVER
	add_child(_srv)
	_cli = NetService.new()
	_cli.name = "SeatClient"
	_cli.role = NetDefs.Role.CLIENT
	add_child(_cli)
	_mgr = VehicleManager.new()
	_mgr.name = "VehicleManager"
	add_child(_mgr)
	var cli_root := Node3D.new()
	cli_root.name = "CliMain"
	add_child(cli_root)
	_cli_mgr = VehicleManager.new()
	_cli_mgr.name = "VehicleManager"
	cli_root.add_child(_cli_mgr)
	# `_release_avatar_seats()` / `_find_vehicle()` 都从 `_main/VehicleManager` 找车，
	# 夹具必须把这条节点路径补齐，否则测的是「没有主场景」的假失败。
	# 两端各挂一份同名 VehicleManager，服务器车与客户端镜像互不串台。
	_srv._main = self
	_cli._main = cli_root
	await get_tree().physics_frame

	await _test_input_relay()
	await _test_authority_full_house()
	await _test_broadcast_and_client_apply()
	await _test_swap_and_exit()
	await _test_late_join()
	await _test_reliable_seat_push()
	await _test_injection_selfcheck()
	await _test_disconnect_release()


# ---------------------------------------------------------------- ⓪ 输入上报 → 服务器裁决

## 复现真实联机的「客户端按 E → `_client_tick` 上报 buttons → `_srv_input`
## 灌进服务器 PROXY 的 PlayerNetInput → VehicleManager._physics_process 裁决」。
## 离线静态层满座能过，不代表这条链路能过；BUG.50 的「上不去」只可能在这里。
func _test_input_relay() -> void:
	_check("E / 登车键位不在被剥掉的上传掩码里",
		(NetDefs.BTN_VEHICLE & ~(NetDefs.BTN_QUICK_MASK | NetDefs.BTN_WPN_MASK)) != 0
		and (NetDefs.BTN_SEAT & ~(NetDefs.BTN_QUICK_MASK | NetDefs.BTN_WPN_MASK)) != 0,
		"BTN_VEHICLE=%d BTN_SEAT=%d" % [NetDefs.BTN_VEHICLE, NetDefs.BTN_SEAT])
	var car := _new_car(_mgr, "RelayBus", "vehicle_apc")
	if car == null:
		return
	var a := _relay_player(200, 0, _srv)
	var b := _relay_player(201, 1, _srv)
	# 两个客户端先后按 E：各自上报自己的 held，服务器分别重放
	NetService.current = _srv
	var inp_a := a.get_net_input()
	var inp_b := b.get_net_input()
	inp_a.apply(Vector2.ZERO, Vector3.ZERO, NetDefs.BTN_VEHICLE, false)
	inp_b.apply(Vector2.ZERO, Vector3.ZERO, 0, false)
	_mgr._physics_process(0.016)
	var seat_a := car.seat_of(a)
	# 松键后再按（边沿闩必须复位，否则第二个人 / 第二次登车永远上不去）
	inp_a.apply(Vector2.ZERO, Vector3.ZERO, 0, false)
	_mgr._physics_process(0.016)
	inp_b.apply(Vector2.ZERO, Vector3.ZERO, NetDefs.BTN_VEHICLE, false)
	_mgr._physics_process(0.016)
	var seat_b := car.seat_of(b)
	_diag("LAYER2 输入重放 -> 裁决 seat_a=%d seat_b=%d ids=%s" % [
		seat_a, seat_b, str(car.seat_net_ids())])
	_check("第 1 人按 E 由服务器替身裁决登车", seat_a == 0,
		"seat=%d" % seat_a)
	_check("第 2 人按 E 能同车入座（不是「上不去」）", seat_b == 1,
		"seat=%d riders=%d" % [seat_b, car.rider_count()])
	_check("两次登车后权威座位表两人并存", car.rider_count() == 2
		and int(car.seat_net_ids()[0]) == 200 and int(car.seat_net_ids()[1]) == 201,
		str(car.seat_net_ids()))
	car.exit(a)
	car.exit(b)
	_free_players([a, b], _srv)
	car.queue_free()


func _relay_player(id: int, idx: int, ns: NetService) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = "RelayP%d" % idx
	add_child(p)
	p.set_physics_process(false)
	p.net_id = id
	p.net_role = NetDefs.Avatar.PROXY
	p.set_net_input(PlayerNetInput.new())
	p.global_position = Vector3(1.4 + float(idx) * 0.2, 0.0, 1.4)
	ns._avatars[id] = p
	return p


# ---------------------------------------------------------------- 夹具

func _spawn_players(count: int, mgr: VehicleManager, ns: NetService) -> Array:
	var out: Array = []
	for i in count:
		var p := PLAYER_SCENE.instantiate() as Player
		p.name = "SeatP%d" % (i + 1)
		add_child(p)
		p.set_physics_process(false)
		p.net_id = 100 + i
		p.global_position = Vector3(2.0 + float(i) * 0.3, 0.0, 2.0)
		ns._avatars[p.net_id] = p
		out.append(p)
	return out


func _new_car(mgr: VehicleManager, nm: String, def_id: String) -> Vehicle:
	var v := mgr.spawn(def_id, Vector3(0.0, 0.4, 0.0))
	if v == null:
		return null
	v.name = nm
	return v


func _free_players(arr: Array, ns: NetService) -> void:
	for p in arr:
		ns._avatars.erase(p.net_id)
		if p != null and is_instance_valid(p):
			p.queue_free()


# ---------------------------------------------------------------- ① 权威侧满座

func _test_authority_full_house() -> void:
	var car := _new_car(_mgr, "SeatBus", "vehicle_apc")
	_check("档位席位表已定义（装甲车 6 座）", car != null and car.seat_count() == 6,
		"seats=%d" % (car.seat_count() if car != null else -1))
	if car == null:
		return
	var ps := _spawn_players(6, _mgr, _srv)
	NetService.current = _srv
	var occupied: Array = []
	for i in ps.size():
		var seat := car.enter(ps[i], i)
		occupied.append(seat)
	_diag("LAYER1 席位表 role=%s" % [str(_roles(car))])
	_diag("LAYER2 登车意图 -> 裁决 seat=%s" % [str(occupied)])
	_diag("LAYER3 权威座位表 ids=%s riders=%d" % [str(car.seat_net_ids()),
		car.rider_count()])
	_check("6 人依次登车全部成功且座号 0..5", occupied == [0, 1, 2, 3, 4, 5],
		str(occupied))
	_check("权威侧满座 rider_count==seat_count", car.rider_count() == car.seat_count(),
		"%d/%d" % [car.rider_count(), car.seat_count()])
	var ids := car.seat_net_ids()
	var uniq := {}
	var dup := 0
	for x in ids:
		var k := int(x)
		if k == 0:
			continue
		if uniq.has(k):
			dup += 1
		uniq[k] = true
	_check("座位表 net_id 一一对应、0 次重复占位", dup == 0 and uniq.size() == 6,
		"dup=%d uniq=%d ids=%s" % [dup, uniq.size(), str(ids)])
	_check("第 7 人被满座拒绝", car.enter(ps[0], 6) < 0 and car.rider_count() == 6, "")
	# 留着给后面的换座 / 下车用例
	_srv.set_meta("car", car)
	_srv.set_meta("ps", ps)


# ---------------------------------------------------------------- ② 广播 → 客户端渲染

func _test_broadcast_and_client_apply() -> void:
	var car: Vehicle = _srv.get_meta("car")
	if car == null:
		return
	var ps: Array = _srv.get_meta("ps")
	# 客户端镜像：同名、同档位；替身表另造一份（客户端的 puppet 不是服务器对象）
	var mirror := _new_car(_cli_mgr, "SeatBus", "vehicle_apc")
	_check("客户端晚加入镜像车席位表长度一致", mirror != null
		and mirror.seat_count() == car.seat_count(), "")
	if mirror == null:
		return
	var cli_ps := _spawn_players(6, _cli_mgr, _cli)
	var ids := car.seat_net_ids()
	# ④ 广播：走与 `_broadcast_vehicles` / `note_vehicle_seats` 相同的读数
	var seq := _srv.note_vehicle_seats(car, 0, ps[0].net_id)
	var args := _srv.vehicle_seat_event_args(str(car.name), 0, ps[0].net_id, seq, ids)
	_diag("LAYER4 广播事件 seq=%d args=%s" % [seq, str(args)])
	_check("广播事件携带整张座位表与递增序号", args.size() == 5
		and int(args[3]) == seq and (args[4] as Array) == ids, str(args))
	# ⑤ 客户端落地：`_apply_vehicle_seats` 的序号仲裁 + `net_apply_seats`
	NetService.current = _cli
	var applied := _cli._apply_vehicle_seats(mirror, args[4] as Array, seq)
	_diag("LAYER5 客户端渲染 ids=%s riders=%d" % [str(mirror.seat_net_ids()),
		mirror.rider_count()])
	_check("客户端按权威座位表落地成功", applied, "applied=%s" % str(applied))
	_check("双端乘客数一致（HUD 乘客 5/5 而非 0/5）",
		mirror.rider_count() == car.rider_count()
		and mirror.rider_count() - 1 == car.seat_count() - 1,
		"cli=%d srv=%d seats=%d" % [mirror.rider_count(), car.rider_count(),
		car.seat_count()])
	_check("客户端座位表逐格与服务器一致", mirror.seat_net_ids() == ids,
		"cli=%s srv=%s" % [str(mirror.seat_net_ids()), str(ids)])
	_check("迟到的旧序号不会回退座位表（seq 仲裁）",
		not _cli._apply_vehicle_seats(mirror, [0, 0, 0, 0, 0, 0], seq),
		"last=%d" % int(_cli._veh_seat_applied.get(str(mirror.name), -1)))
	_cli.set_meta("mirror", mirror)
	_cli.set_meta("ps", cli_ps)


# ---------------------------------------------------------------- ③ 换座 / 下车

func _test_swap_and_exit() -> void:
	var car: Vehicle = _srv.get_meta("car")
	var mirror: Vehicle = _cli.get_meta("mirror")
	if car == null or mirror == null:
		return
	var ps: Array = _srv.get_meta("ps")
	# 驾驶中换座：0 号让出驾驶席到 2 号（2 号先下车腾位）
	_check("驾驶位与乘客位解耦：乘客先下车不影响司机",
		car.exit(ps[2]) and car.seat_of(ps[0]) == 0,
		"driver_seat=%d" % car.seat_of(ps[0]))
	var ok := car.swap_seat(ps[0], 2)
	_check("司机换到乘客席成功且驾驶席腾空", ok and car.seat_of(ps[0]) == 2
		and car.rider_at(0) == null, "ok=%s seat=%d" % [str(ok), car.seat_of(ps[0])])
	var seq2 := _srv.note_vehicle_seats(car, 1, ps[0].net_id)
	var ids2 := car.seat_net_ids()
	NetService.current = _cli
	_cli._apply_vehicle_seats(mirror, ids2, seq2)
	_check("换座后双端座位表仍逐格一致", mirror.seat_net_ids() == ids2,
		"cli=%s srv=%s" % [str(mirror.seat_net_ids()), str(ids2)])
	# 全员下车
	for i in car.seat_count():
		var p := car.rider_at(i)
		if p != null:
			car.exit(p)
	_check("全员下车后权威侧空车", car.rider_count() == 0, "%d" % car.rider_count())
	var seq3 := _srv.note_vehicle_seats(car, 2, ps[0].net_id)
	NetService.current = _cli
	_cli._apply_vehicle_seats(mirror, car.seat_net_ids(), seq3)
	_check("全员下车后客户端同步空车", mirror.rider_count() == 0,
		"%d" % mirror.rider_count())


# ---------------------------------------------------------------- ④ 晚加入补齐

func _test_late_join() -> void:
	var car: Vehicle = _srv.get_meta("car")
	if car == null:
		return
	var ps: Array = _srv.get_meta("ps")
	# 晚加入客户端：镜像车刚建好、尚未收到任何座位事件
	var late := _new_car(_cli_mgr, "LateSeatBus", "vehicle_apc")
	var late_ns := NetService.new()
	late_ns.name = "LateClient"
	late_ns.role = NetDefs.Role.CLIENT
	add_child(late_ns)
	var late_ps := _spawn_players(6, _cli_mgr, late_ns)
	NetService.current = _srv
	car.enter(ps[0], 0)
	car.enter(ps[1], 1)
	var seq := _srv.note_vehicle_seats(car, 0, ps[0].net_id)
	var ids := car.seat_net_ids()
	# 模拟晚加入只拿到周期位姿包（不是可靠事件）：同一张表 + 同一序号
	NetService.current = late_ns
	var applied := late_ns._apply_vehicle_seats(late, ids, seq)
	_check("晚加入按当前座位快照补齐乘员表现", applied
		and late.rider_count() == 2 and late.seat_net_ids() == ids,
		"applied=%s riders=%d ids=%s" % [str(applied), late.rider_count(),
		str(late.seat_net_ids())])
	_free_players(late_ps, late_ns)
	late.queue_free()
	late_ns.queue_free()
	for i in car.seat_count():
		var p := car.rider_at(i)
		if p != null:
			car.exit(p)


# ---------------------------------------------------------------- ④b 可靠补发 + 唯一性

func _test_reliable_seat_push() -> void:
	var car: Vehicle = _srv.get_meta("car")
	if car == null:
		return
	var ps: Array = _srv.get_meta("ps")
	# 晚加入客户端刚建好镜像、还没收到任何座位包
	var late := _new_car(_cli_mgr, "PushSeatBus", "vehicle_apc")
	_check("补发前晚加入镜像车是空车", late != null and late.rider_count() == 0, "")
	if late == null:
		return
	NetService.current = _srv
	car.enter(ps[0], 0)
	car.enter(ps[1], 1)
	_check("同一人被拒绝重复占位（net_id 一一对应）",
		car.enter(ps[0], 3) < 0 and car.rider_count() == 2,
		"riders=%d ids=%s" % [car.rider_count(), str(car.seat_net_ids())])
	var seq := _srv.note_vehicle_seats(car, 0, ps[0].net_id)
	var ids := car.seat_net_ids()
	# 走既有可靠快照通道（客户端侧函数体），不等 unreliable 位姿包。
	# 座位表只是网络包的只读字段，落地前必须从 data 里剥掉，不进 V-07 存档。
	NetService.current = _cli
	var snap := {
		"veh_snapshot_seq": 1,
		"net_seat_ids": ids.duplicate(),
		"net_seat_seq": seq,
	}
	_cli._cli_vehicle_snapshot("PushSeatBus", snap)
	_check("晚加入经可靠快照补齐乘员（乘客数非 0）",
		late.rider_count() == 2 and late.seat_net_ids() == ids,
		"riders=%d ids=%s" % [late.rider_count(), str(late.seat_net_ids())])
	_check("补发字段已从存档包剥离（V-07 快照不含 seats）",
		not snap.has("net_seat_ids") and not snap.has("net_seat_seq"),
		str(snap.keys()))
	_check("重复补发同一序号不会二次挂载",
		not _cli._apply_vehicle_seats(late, ids, seq) and late.rider_count() == 2,
		"riders=%d" % late.rider_count())
	late.queue_free()
	for i in car.seat_count():
		var p := car.rider_at(i)
		if p != null:
			car.exit(p)


# ---------------------------------------------------------------- ⑤ 掉线释放席位

func _test_disconnect_release() -> void:
	var car: Vehicle = _srv.get_meta("car")
	if car == null:
		return
	var ps: Array = _srv.get_meta("ps")
	NetService.current = _srv
	car.enter(ps[0], 0)
	car.enter(ps[1], 1)
	_check("掉线前 2 人在座", car.rider_count() == 2, "%d" % car.rider_count())
	# 模拟 `_cli_despawn`：服务器删替身
	_srv._despawn_avatar(ps[1].net_id)
	var ids := car.seat_net_ids()
	_diag("LAYER5 掉线后座位表 ids=%s riders=%d" % [str(ids), car.rider_count()])
	_check("掉线后原席位被释放（座位表该格为 0）", int(ids[1]) == 0,
		"ids=%s" % str(ids))
	_check("掉线后有效乘员只剩 1 人", car.rider_count() == 1,
		"%d" % car.rider_count())
	var seq := _srv.note_vehicle_seats(car, 2, ps[1].net_id)
	var mirror: Vehicle = _cli.get_meta("mirror")
	if mirror != null:
		NetService.current = _cli
		_cli._apply_vehicle_seats(mirror, ids, seq)
		_check("掉线席位释放同步到客户端", mirror.rider_count() == 1,
			"%d" % mirror.rider_count())
	# 剩余的人还能下车
	car.exit(ps[0])


# ---------------------------------------------------------------- ⑥ 注入自证

func _test_injection_selfcheck() -> void:
	# 人为注回「只广播本地」：服务器只发自己那一格，客户端必须判为不一致
	var car: Vehicle = _srv.get_meta("car")
	var mirror: Vehicle = _cli.get_meta("mirror")
	if car == null or mirror == null:
		return
	var ps: Array = _srv.get_meta("ps")
	NetService.current = _srv
	car.enter(ps[0], 0)
	car.enter(ps[1], 1)
	var truth := car.seat_net_ids()
	var forged: Array = truth.duplicate()
	forged[1] = 0
	NetService.current = _cli
	var inject_seq := int(_cli._veh_seat_applied.get(str(mirror.name), 0)) + 1
	_check("注入包序号大于已落地序号（注入确实生效）",
		_cli._apply_vehicle_seats(mirror, forged, inject_seq), "seq=%d" % inject_seq)
	_check("注入自证：只广播本地会让双端乘客数不一致（断言应 FAIL）",
		mirror.rider_count() != car.rider_count(),
		"cli=%d srv=%d" % [mirror.rider_count(), car.rider_count()])
	# 恢复：重新广播权威全表
	var seq := _srv.note_vehicle_seats(car, 0, ps[0].net_id)
	_cli._veh_seat_applied[str(mirror.name)] = seq - 1
	_cli._apply_vehicle_seats(mirror, car.seat_net_ids(), seq)
	_check("重新广播权威全表后双端恢复一致", mirror.seat_net_ids() == car.seat_net_ids(),
		"cli=%s srv=%s" % [str(mirror.seat_net_ids()), str(car.seat_net_ids())])
	for i in car.seat_count():
		var p := car.rider_at(i)
		if p != null:
			car.exit(p)


# ---------------------------------------------------------------- 工具

func _roles(car: Vehicle) -> Array:
	var out: Array = []
	for i in car.seat_count():
		out.append(car.seat_role(i))
	return out


func _diag(line: String) -> void:
	if DIAG:
		print("[veh-multi-diag] %s" % line)


func _check(what: String, ok: bool, detail := "") -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-56s %s  %s" % [what, "OK " if ok else "BAD", detail])
