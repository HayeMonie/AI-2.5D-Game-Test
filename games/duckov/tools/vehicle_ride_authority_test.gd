extends Node3D
## BUG.23 载具骑乘态一致性自检（NET-15-01～06）。
## 用法: godot --headless --path <repo> res://games/duckov/tools/vehicle_ride_authority_test.tscn
##
## 覆盖：
##   ① 纯客户端本地 E / Z 不再改 `_vehicle` / `_seats`；
##   ② 座位序号仲裁：旧事件 / 旧位姿包的座位表被拒绝；
##   ③ 登车 / 换座事件参数携带递增序号与整张座位表，换座只发一条；
##   ④ 骑乘段跳过本地玩家位置校正；
##   ⑤ HUD 骑乘分支需连续 3 帧一致才切换；
##   ⑥ 存档快照不再携带席位。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const VehicleUIX := preload("res://games/duckov/scripts/vehicle/vehicle_ui.gd")
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")

## 有按键边沿的测试驾驶员（TestDriver 本身不实现 just_pressed）。
class KeyDriver extends TestDriver:
	var pressed := ""

	func just_pressed(action: String) -> bool:
		return action == pressed


## 只记录座位落地的替身车，用来观察 NetService 的序号仲裁。
class SeatSpy extends Node:
	var calls: Array = []

	func net_apply_seats(ids: Array, seq := -1) -> void:
		calls.append({"ids": ids.duplicate(), "seq": seq})


## BUG.43：记下销毁有没有真的把「受伤 / 击倒 / 死亡规则」送到乘员身上。
class TraumaDriver extends TestDriver:
	var impacts: Array = []

	func receive_vehicle_impact(amount: float) -> bool:
		impacts.append(amount)
		return true


## BUG.43 复修 ②：带**真实 HealthComponent** 的乘员替身。TraumaDriver 只在
## 入口处记一笔，验证不到 `HealthComponent._raid_blocked()` 这一层 —— 真机
## 「车炸了人满血」就是从这里漏过去的。这个替身走 apply_vehicle_trauma 的
## fallback 分支（get_attributes），把完整裁决链跑到底。
class CrewHealthHost extends Node3D:
	var hp: HealthComponent = null

	func _ready() -> void:
		hp = HealthComponent.new()
		hp.base_max_health = 200.0
		hp.can_die = false
		add_child(hp)

	func get_attributes() -> Dictionary:
		return {"health": hp}


var _n := 0
var _bad := 0
var _mgr: VehicleManager = null


func _ready() -> void:
	await _run()
	print("[veh-ride] 断言=%d 失败=%d" % [_n, _bad])
	if _bad == 0:
		print("[veh-ride] 全部通过  断言=%d  失败项=0" % _n)
	else:
		print("[veh-ride] 有失败项  断言=%d  失败项=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _run() -> void:
	_mgr = VehicleManager.new()
	add_child(_mgr)
	await get_tree().physics_frame
	_test_client_keys()
	await _test_seat_arbitration()
	await _test_event_seq_and_reconcile()
	_test_hud_gate()
	_test_snapshot_without_seats()
	_test_protocol()
	await _test_destroy_terminal()
	await _test_damage_sync()
	await _test_crew_trauma_raid()
	await _test_safezone_shot()


# ---------------------------------------------------------------- ① 客户端本地按键

func _test_client_keys() -> void:
	var v := _mgr.spawn("vehicle_apc", Vector3(10.0, 0.4, 0.0))
	var d := KeyDriver.new()
	add_child(d)
	d.global_position = v.global_position + Vector3(1.8, 0.0, 0.0)
	d.pressed = "vehicle_interact"
	_mgr._handle_keys(d, null, v, false)
	_check("纯客户端按 E 不本地 mount()", not d.is_riding() and v.rider_count() == 0,
		"riding=%s riders=%d" % [str(d.is_riding()), v.rider_count()])
	# 同一个按键在权威侧必须照常生效，证明上一条不是输入夹具失效。
	d.pressed = ""
	d.pressed = "vehicle_interact"
	_mgr._handle_keys(d, null, v, true)
	_check("权威侧按 E 正常登车（对照）", d.is_riding() and v.seat_of(d) == 0,
		"seat=%d" % v.seat_of(d))
	d.pressed = "vehicle_seat"
	_mgr._handle_keys(d, v, null, false)
	_check("纯客户端按 Z 不本地换座", v.seat_of(d) == 0, "seat=%d" % v.seat_of(d))
	d.pressed = ""
	v.exit(d)
	d.queue_free()
	v.queue_free()


# ---------------------------------------------------------------- ② 序号仲裁

func _test_seat_arbitration() -> void:
	var ns := NetService.new()
	ns.role = NetDefs.Role.CLIENT
	add_child(ns)
	await get_tree().process_frame
	var spy := SeatSpy.new()
	spy.name = "SeatSpy"
	add_child(spy)
	var ok7: bool = ns._apply_vehicle_seats(spy, [1, 0], 7)
	var n7 := spy.calls.size()
	var stale: bool = ns._apply_vehicle_seats(spy, [0, 1], 6)
	var n_stale := spy.calls.size()
	var ok8: bool = ns._apply_vehicle_seats(spy, [0, 0], 8)
	_check("新座位序号落地一次", ok7 and n7 == 1,
		"ok=%s calls=%d" % [str(ok7), n7])
	_check("迟到的旧序号座位表被拒绝（不回退）", not stale and n_stale == n7,
		"stale=%s calls=%d" % [str(stale), n_stale])
	_check("更大的序号仍能继续落地", ok8 and spy.calls.size() == 2
		and int((spy.calls[1] as Dictionary)["seq"]) == 8,
		str(spy.calls))
	# 旧包（seq<=0）不参与仲裁，照旧落地。
	var legacy: bool = ns._apply_vehicle_seats(spy, [0, 1], -1)
	_check("旧包无序号时仍可落地（兼容工具场景）", legacy and spy.calls.size() == 3,
		"calls=%d" % spy.calls.size())
	spy.queue_free()
	ns.queue_free()


# ---------------------------------------------------------------- ③ 事件序号 + ④ reconcile

func _test_event_seq_and_reconcile() -> void:
	var ns := NetService.new()
	add_child(ns)
	await get_tree().process_frame
	var v := _mgr.spawn("vehicle_apc", Vector3(30.0, 0.4, 0.0))
	var p := PLAYER_SCENE.instantiate() as Player
	add_child(p)
	p.set_physics_process(false)
	p.global_position = v.global_position + Vector3(1.8, 0.0, 0.0)
	p.net_id = 1
	var s0 := int(ns.get("_veh_seat_seq"))
	var enter_id := v.enter(p, 0)
	var s1 := int(ns.get("_veh_seat_seq"))
	_check("登车事件分配座位序号", enter_id == 0 and s1 == s0 + 1,
		"enter=%d seq=%d→%d" % [enter_id, s0, s1])
	var args: Array = ns.vehicle_seat_event_args(str(v.name), 1, 1, s1,
		v.seat_net_ids())
	_check("事件参数含 序号 + 整张座位表", args.size() == 5
		and int(args[3]) == s1 and (args[4] as Array)[0] == 1, str(args))
	var swap_ok := v.swap_seat(p, 1)
	var s2 := int(ns.get("_veh_seat_seq"))
	_check("换座成功且只分配一个序号", swap_ok and v.seat_of(p) == 1 and s2 == s1 + 1,
		"ok=%s seat=%d seq=%d→%d" % [str(swap_ok), v.seat_of(p), s1, s2])
	# ④ 骑乘时服务器回显位置只消费历史，不写角色位置。
	ns.set("_local_id", 1)
	ns.set("_avatars", {1: p})
	ns.set("_hist", [{"seq": 9, "pos": p.global_position, "yaw": 0.0}])
	var before := p.global_position
	ns._reconcile(9, before + Vector3(5.0, 0.0, 0.0), 0.0)
	_check("骑乘段跳过位置校正（角色位置不被拉走）",
		p.global_position.distance_to(before) < 0.0001
		and int(ns.get("_reconcile_riding_skips")) == 1,
		"moved=%.4f skips=%d" % [p.global_position.distance_to(before),
			int(ns.get("_reconcile_riding_skips"))])
	v.exit(p)
	p.queue_free()
	v.queue_free()
	ns.queue_free()


# ---------------------------------------------------------------- ⑤ HUD 去抖

func _test_hud_gate() -> void:
	var st := {"on": false, "pending": false, "want": false, "frames": 0}
	var a := VehicleUIX.confirm_ride_state(st, true, 3)
	var b := VehicleUIX.confirm_ride_state(st, true, 3)
	var c := VehicleUIX.confirm_ride_state(st, true, 3)
	_check("单帧 / 两帧抖动不切 HUD 分支", not a and not b, "%s/%s" % [str(a), str(b)])
	_check("连续 3 帧真翻转才切到骑乘分支", c, str(c))
	VehicleUIX.confirm_ride_state(st, false, 3)
	VehicleUIX.confirm_ride_state(st, false, 3)
	var down := VehicleUIX.confirm_ride_state(st, false, 3)
	_check("连续 3 帧下车才切回车况预览", not down, str(down))
	_check("去抖窗口是 3 帧", VehicleUIX.RIDE_CONFIRM_FRAMES == 3,
		str(VehicleUIX.RIDE_CONFIRM_FRAMES))


# ---------------------------------------------------------------- ⑥ 快照不含席位

func _test_snapshot_without_seats() -> void:
	var v := _mgr.spawn("vehicle_apc", Vector3(50.0, 0.4, 0.0))
	var d := KeyDriver.new()
	add_child(d)
	v.enter(d, 0)
	var snap := v.serialize()
	_check("V-07 快照不含 seats 键", not snap.has("seats"), str(snap.keys()))
	var forged := snap.duplicate(true)
	forged["seats"] = [{}, {}, {}, {}, {}, {}]
	v.deserialize(forged)
	_check("夹带 seats 的旧快照不会清空座位", v.rider_at(0) == d,
		"riders=%d" % v.rider_count())
	v.exit(d)
	d.queue_free()
	v.queue_free()


func _test_protocol() -> void:
	_check("协议版本 ≥21（座位序号通道）", NetDefs.PROTOCOL_VERSION >= 21,
		str(NetDefs.PROTOCOL_VERSION))
	_check("E / Z 仍是可上报的载具动作位",
		NetDefs.ACTION_BITS.has("vehicle_interact")
		and NetDefs.ACTION_BITS.has("vehicle_seat"), "")


# ---------------------------------------------------------------- ⑦ BUG.43 销毁终态

## 一台车「销毁终态」是否真的收敛：车毁 + occupant 空 + 乘员全部下车 +
## 残骸外观已刷 + 组关系已切。四条通道（权威销毁 / 可靠事件 / 位姿包 /
## 晚加入快照）共用这一个判据，避免各写一套宽松断言。
func _terminal_ok(v, riders: Array) -> bool:
	if not bool(v.get("destroyed")):
		return false
	if v.rider_count() != 0:
		return false
	for p in riders:
		if p.get_vehicle() != null:
			return false
	if not bool(v.get("_wreck_applied")):
		return false
	return v.is_in_group("wreck") and not v.is_in_group("vehicle")


func _spawn_with_two_riders(pos: Vector3, vname: String) -> Array:
	var v := _mgr.spawn("vehicle_apc", pos)
	v.name = vname
	var a := TraumaDriver.new()
	var b := TraumaDriver.new()
	add_child(a)
	add_child(b)
	# 客户端表现层摆人：不重放权威 mount，直接按座位表挂上去。
	v._seats[0] = a
	v._seats[1] = b
	a.mount(v, 0)
	b.mount(v, 1)
	return [v, a, b]


func _test_destroy_terminal() -> void:
	_mgr.name = "VehicleManager"
	var srv := NetService.new()
	add_child(srv)
	NetService.current = srv
	await get_tree().process_frame
	# ① 权威侧：驾驶位 + 乘客位同时销毁
	var pair := _spawn_with_two_riders(Vector3(80.0, 0.4, 0.0), "Bug43Authority")
	var v: Vehicle = pair[0]
	var d0: TraumaDriver = pair[1]
	var d1: TraumaDriver = pair[2]
	var seq0 := int(srv.get("_veh_seat_seq"))
	VehicleDamageX.destroy(v)
	var seq1 := int(srv.get("_veh_seat_seq"))
	_check("销毁后 occupant 为空且驾驶位 / 乘客位都被踢下车",
		v.rider_count() == 0 and d0.get_vehicle() == null and d1.get_vehicle() == null,
		"riders=%d" % v.rider_count())
	_check("销毁对两名乘员各结算一次创伤（受伤 / 击倒 / 死亡链入口）",
		d0.impacts.size() == 1 and d1.impacts.size() == 1
		and float(d0.impacts[0]) > 0.0,
		"driver=%s passenger=%s" % [str(d0.impacts), str(d1.impacts)])
	_check("销毁递增座位序号（修复前旧座位表会被客户端永久判为迟到）",
		seq1 == seq0 + 1 and int(v.get("net_seat_seq")) == seq1,
		"seq=%d→%d v.seq=%d" % [seq0, seq1, int(v.get("net_seat_seq"))])
	_check("权威快照带 destroyed=true 且转残骸组",
		bool(v.serialize().get("destroyed", false)) and v.is_in_group("wreck"),
		str(v.serialize().get("destroyed", false)))
	_check("销毁后的车不能再上人", v.enter(d0, 0) < 0, "")
	# ② 单机 / 联机共用同一条销毁链：旧内联 _destroy() 只是转发
	var pair2 := _spawn_with_two_riders(Vector3(84.0, 0.4, 0.0), "Bug43Wear")
	var v2: Vehicle = pair2[0]
	var w0: TraumaDriver = pair2[1]
	v2._destroy()
	_check("磨损归零的旧出口也走同一条销毁链（含乘员创伤）",
		v2.destroyed and v2.rider_count() == 0 and w0.impacts.size() == 1,
		"destroyed=%s riders=%d impacts=%s" % [str(v2.destroyed),
			v2.rider_count(), str(w0.impacts)])

	# ③ 客户端三条同步通道：把 current 切到纯客户端后再逐条灌包
	var cli := NetService.new()
	cli.role = NetDefs.Role.CLIENT
	add_child(cli)
	cli._main = self
	NetService.current = cli
	await get_tree().process_frame
	var c1 := _spawn_with_two_riders(Vector3(90.0, 0.4, 0.0), "Bug43Event")
	cli._cli_events(1, [[int(NetDefs.WorldEvent.VEHICLE_EVENT),
		[str((c1[0] as Node).name), 3, 0, 7, [0, 0, 0, 0, 0, 0]]]])
	_check("可靠 VEHICLE_EVENT(verb=3)：乘员全下车 + 残骸终态",
		_terminal_ok(c1[0], [c1[1], c1[2]]),
		"riders=%d" % (c1[0] as Vehicle).rider_count())
	var c2 := _spawn_with_two_riders(Vector3(94.0, 0.4, 0.0), "Bug43Pose")
	var row := [str((c2[0] as Node).name), (c2[0] as Node3D).global_position,
		0.0, 0.0, [0, 0, 0, 0, 0, 0], -1.0, "", "vehicle_apc",
		-1.0, -1.0, 8, 0.0, Vector2.ZERO, true]
	cli._cli_vehicles([row])
	_check("位姿包 [13]=destroyed：旁观者视角也不还原骑乘",
		_terminal_ok(c2[0], [c2[1], c2[2]]),
		"riders=%d" % (c2[0] as Vehicle).rider_count())
	var c3 := _spawn_with_two_riders(Vector3(98.0, 0.4, 0.0), "Bug43Snapshot")
	cli._cli_vehicle_snapshot(str((c3[0] as Node).name),
		{"destroyed": true, "veh_snapshot_seq": 3})
	_check("晚加入 / 重连权威快照：不还原已销毁载具上的乘员",
		_terminal_ok(c3[0], [c3[1], c3[2]]),
		"riders=%d" % (c3[0] as Vehicle).rider_count())
	# 迟到旧座位表也塞不回人：terminal 闸门是最后一道防线
	cli._apply_vehicle_seats(c1[0], [1, 2, 0, 0, 0, 0], 20)
	_check("迟到座位表 / 伪造 net_id 不得把人挂回残骸",
		(c1[0] as Vehicle).rider_count() == 0
		and (c1[1] as TraumaDriver).get_vehicle() == null,
		"riders=%d" % (c1[0] as Vehicle).rider_count())
	# ④ 有效性自证：人为注回「只广播销毁、不解除骑乘」，同一个判据必须 FAIL
	var bad := _spawn_with_two_riders(Vector3(102.0, 0.4, 0.0), "Bug43Injected")
	(bad[0] as Vehicle).destroyed = true
	_check("注入自证 1/1：只标 destroyed 不解除骑乘时断言必须 FAIL",
		not _terminal_ok(bad[0], [bad[1], bad[2]]),
		"terminal_ok=%s" % str(_terminal_ok(bad[0], [bad[1], bad[2]])))
	cli.queue_free()
	srv.queue_free()


# ---------------------------------------------------------------- ⑦ BUG.43 复修：受击状态同步 / 耐久

func _test_damage_sync() -> void:
	_mgr.name = "VehicleManager"
	# ① 权威侧：分区表与车体耐久都必须真的动（真机「一条都不减」的对照）
	var srv := NetService.new()
	srv.role = NetDefs.Role.SERVER
	add_child(srv)
	NetService.current = srv
	await get_tree().process_frame
	var va := _mgr.spawn("vehicle_apc", Vector3(140.0, 0.4, 0.0))
	va.name = "Bug43DmgAuthority"
	await get_tree().physics_frame
	var hp0 := float(va.hp)
	var hull0 := float(va.parts.get("hull", -1.0))
	var info := DamageInfo.new()
	info.damage_value = 90.0
	info.damage_point = va.global_position + Vector3(0.0, 0.5, 0.0)
	va.hurt(info)
	_check("权威侧受击：分区表真的减少", float(va.parts.get("hull", -1.0)) < hull0,
		"hull %.1f -> %.1f" % [hull0, float(va.parts.get("hull", -1.0))])
	_check("权威侧受击：车体耐久不再冻结", float(va.hp) < hp0,
		"hp %.1f -> %.1f" % [hp0, float(va.hp)])

	# ② 客户端：本地 hurt 不许结算（C4）；位姿包 [17]/[18] 必须落地
	var cli := NetService.new()
	cli.role = NetDefs.Role.CLIENT
	add_child(cli)
	cli._main = self
	NetService.current = cli
	await get_tree().process_frame
	var vc := _mgr.spawn("vehicle_apc", Vector3(150.0, 0.4, 0.0))
	vc.name = "Bug43DmgClient"
	await get_tree().physics_frame
	var hp_c0 := float(vc.hp)
	var hull_c0 := float(vc.parts.get("hull", -1.0))
	vc.hurt(info)
	_check("纯客户端 hurt() 不本地结算载具伤害（C4）",
		is_equal_approx(float(vc.hp), hp_c0)
		and is_equal_approx(float(vc.parts.get("hull", -1.0)), hull_c0),
		"hp %.1f hull %.1f" % [float(vc.hp), float(vc.parts.get("hull", -1.0))])

	var want_parts: Dictionary = vc.parts.duplicate()
	want_parts["hull"] = 37.5
	var want_hp := 123.0
	var row := [vc.name, vc.global_position, 0.0, 0.0,
		[0, 0, 0, 0, 0, 0], -1.0, "", "vehicle_apc",
		-1.0, -1.0, 8, 0.0, Vector2.ZERO, false,
		0.0, "", 0, want_hp, want_parts]
	cli._cli_vehicles([row])
	_check("位姿包 [17]/[18]：客户端耐久与分区表跟随权威值",
		is_equal_approx(float(vc.hp), want_hp)
		and is_equal_approx(float(vc.parts.get("hull", -1.0)), 37.5),
		"hp=%.1f hull=%.1f" % [float(vc.hp), float(vc.parts.get("hull", -1.0))])

	# ③ 注入自证：把这两个字段注回「不发」，同一判据必须 FAIL
	vc.hp = hp_c0
	vc.parts["hull"] = hull_c0
	cli._cli_vehicles([row.slice(0, 17)])
	_check("注入自证：不带 [17]/[18] 的旧包不得改动客户端读数",
		is_equal_approx(float(vc.hp), hp_c0)
		and is_equal_approx(float(vc.parts.get("hull", -1.0)), hull_c0),
		"hp=%.1f hull=%.1f" % [float(vc.hp), float(vc.parts.get("hull", -1.0))])

	# ④ 终态优先：残骸不接受「健康」读数
	var vw := _mgr.spawn("vehicle_apc", Vector3(160.0, 0.4, 0.0))
	vw.name = "Bug43DmgWreck"
	await get_tree().physics_frame
	vw.net_apply_destroyed()
	var dead_row := row.duplicate()
	dead_row[0] = vw.name
	dead_row[13] = true
	dead_row[17] = 999.0
	cli._cli_vehicles([dead_row])
	_check("残骸终态优先：销毁包不会被 [17] 把车刷回健康",
		bool(vw.destroyed) and vw.is_in_group("wreck")
		and not is_equal_approx(float(vw.hp), 999.0),
		"destroyed=%s hp=%.1f" % [str(vw.destroyed), float(vw.hp)])
	cli.queue_free()
	srv.queue_free()
	NetService.current = null


# ---------------------------------------------- ⑧ BUG.43 复修 ②：销毁创伤不吃安全区免疫

func _test_crew_trauma_raid() -> void:
	# 上一组把 srv / cli 都 queue_free 了，先放一帧让它们真正出树，
	# 否则 NetService.of(tree) 可能抓到旧实例，simulates() 判据会串。
	await get_tree().process_frame
	var srv := NetService.new()
	srv.role = NetDefs.Role.SERVER
	add_child(srv)
	NetService.current = srv
	await get_tree().process_frame
	# 蓝队出生点 / 停车坪：真机截图里车和人都在这一圈里。
	var safe_pos := Vector3(220.0, 0.0, -620.0)
	var owner := RaidZone.safe_owner_at(safe_pos)
	_check("取证夹具：出生点确实在友方安全区内", owner == FactionDefs.ALLY,
		"owner=%s" % owner)

	var host := CrewHealthHost.new()
	add_child(host)
	await get_tree().process_frame
	host.global_position = safe_pos
	FactionDefs.assign(host, FactionDefs.ALLY)
	var before := float(host.hp.current_health)
	var applied := VehicleCrew.apply_vehicle_trauma(host, 200.0)
	_check("安全区内载具销毁创伤必须真的扣血（不再被「区内不可攻击」吞掉）",
		applied and float(host.hp.current_health) < before,
		"applied=%s hp=%.1f->%.1f" % [str(applied), before,
			float(host.hp.current_health)])

	# 注入自证：把 ignore_raid_rules 注回 false，同一个安全区判据必须 FAIL。
	var host2 := CrewHealthHost.new()
	add_child(host2)
	await get_tree().process_frame
	host2.global_position = safe_pos
	FactionDefs.assign(host2, FactionDefs.ALLY)
	var b2 := float(host2.hp.current_health)
	var plain := DamageInfo.new()
	plain.damage_value = 200.0
	plain.damage_type = DamageInfo.DamageType.REAL
	plain.ignore_armor = true
	var blocked: bool = host2.hp.hurt(plain)
	_check("注入自证：不带 ignore_raid_rules 时安全区仍必须免伤",
		not blocked and is_equal_approx(float(host2.hp.current_health), b2),
		"applied=%s hp=%.1f->%.1f" % [str(blocked), b2,
			float(host2.hp.current_health)])

	# C4：纯客户端连创伤入口都不许结算，血量一律等权威下发。
	var cli := NetService.new()
	cli.role = NetDefs.Role.CLIENT
	add_child(cli)
	NetService.current = cli
	await get_tree().process_frame
	var host3 := CrewHealthHost.new()
	add_child(host3)
	await get_tree().process_frame
	host3.global_position = safe_pos
	FactionDefs.assign(host3, FactionDefs.ALLY)
	var b3 := float(host3.hp.current_health)
	var client_applied := VehicleCrew.apply_vehicle_trauma(host3, 200.0)
	_check("纯客户端载具创伤不结算血量（C4 总闸在区域裁决之前）",
		not client_applied and is_equal_approx(float(host3.hp.current_health), b3),
		"applied=%s hp=%.1f" % [str(client_applied), float(host3.hp.current_health)])

	for h in [host, host2, host3]:
		h.queue_free()
	cli.queue_free()
	srv.queue_free()
	NetService.current = null


# ---------------------------------------------- ⑨ BUG.43 复修 ③：安全区内载具必须能被打

func _test_safezone_shot() -> void:
	# 上一组把 srv / cli 都 queue_free 了；shot_zone_blocks 是纯静态判据，
	# 但仍放一帧，避免 RaidZone 的配表夹具串到上一条的进程状态。
	await get_tree().process_frame
	var safe_pos := Vector3(220.0, 0.0, -620.0)   # 蓝队出生点 / 停车坪
	var wild_pos := Vector3(1000.0, 0.0, 0.0)     # 区外
	var car := Vehicle.new()                       # 只做类型判据，不进树、不跑 _ready
	var facility := Node.new()                     # 模拟 world_hp 设施 / 其它目标
	var src := load("res://games/duckov/scripts/net/net_service.gd") as GDScript

	_check("接线自证：服务器射击链确实调用 shot_zone_blocks(hit_pos, target)",
		src != null and "shot_zone_blocks(hit_pos, target)" in src.source_code)
	_check("区外命中一律放行（原行为不变）",
		not NetService.shot_zone_blocks(wild_pos, car))
	_check("安全区内命中载具必须放行（区内打车不掉血 / 打不爆的修复点）",
		not NetService.shot_zone_blocks(safe_pos, car),
		"owner=%s" % RaidZone.safe_owner_at(safe_pos))
	_check("注入自证：安全区内世界设施仍必须免伤（S-37 没被过修）",
		NetService.shot_zone_blocks(safe_pos, facility))
	_check("注入自证：安全区内静态几何 / 空目标仍按原口径拦截",
		NetService.shot_zone_blocks(safe_pos, null))

	car.free()
	facility.free()


func _check(what: String, ok: bool, detail := "") -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-56s %s  %s" % [what, "OK " if ok else "BAD", detail])
