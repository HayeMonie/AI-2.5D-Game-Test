class_name NetSync
extends Node
## 世界摘要与天气同步（NET-11 / NET-12），由 `NetService.boot` 挂为子节点。
##
## 权威侧每 5 s 把世界摘要（天气相位 / 风暴 / 核心归属）广播一遍，客户端只读
## 不推进 —— 天气的昼夜小时数、噪声与风暴曲线全停在权威发来的读数上。
## 存档（S-32）落地后，"写档"也只允许发生在这一侧（见 docs/联机_架构_v1.md），
## 客户端进程不落任何世界文件。

const DIGEST_INTERVAL := 5.0
## 2026-11-17：核心归属的权威读数统一走定位器（那一格 ItemStack）。
## 摘要字段位置 / 语义全部保持不变，只在尾部追加四态字符串。
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")

var _net: NetService = null
var _t := 0.0
var _last_storm := 0


func _ready() -> void:
	_net = get_parent() as NetService
	if _net != null:
		_net.event_received.connect(_on_event)


## 客户端：核心归属 / 结算这类"状态跃迁"走事件通道即时校正，
## 不等 5 s 摘要（截胡 / 送达是全场最关心的一帧）。
func _on_event(kind: int, args: Array) -> void:
	if NetDefs.simulates(_net.role):
		return
	match kind:
		NetDefs.WorldEvent.CORE_CARRIED:
			var core := RustCore.first()
			if core != null and args.size() >= 1:
				var c: Node = get_tree().root.find_child(str(args[0]), true, false)
				# args[0]/[1] 保持旧语义；[2] 四态 / [3] 落点供背包镜像对齐。
				var in_trunk: Variant = bool(args[1]) if args.size() >= 2 else null
				var st := str(args[2]) if args.size() >= 3 else ""
				var at: Vector3 = args[3] as Vector3 if args.size() >= 4 \
					else core.global_position
				core.net_apply_state(bool(core.get("destroyed")), c, at, "",
					in_trunk, st, str(args[0]))
		NetDefs.WorldEvent.CORE_DROPPED, NetDefs.WorldEvent.CORE_DESTROYED:
			var core := RustCore.first()
			if core != null:
				var pos := args[0] as Vector3 if args.size() >= 1 else core.global_position
				var st := str(args[1]) if args.size() >= 2 else CoreLocatorX.STATE_WORLD
				core.net_apply_state(true, null, pos, "", false, st, "")
		NetDefs.WorldEvent.RAID_RESOLVED:
			var raid := RaidService.of(get_tree())
			if raid != null and args.size() >= 2:
				raid.apply_remote_resolved(str(args[0]), args[1] as Dictionary)
		NetDefs.WorldEvent.NEW_ROUND:
			# BUG.56：服务器裁决了新局。客户端清旧会话并重载主场景重新入局，
			# 不靠 60 s 重连窗口（那扇门只会拿旧房间令牌去撞新服务器）。
			if args.size() >= 2:
				var idx := int(args[0])
				var sd := int(args[1])
				if NetSession.has_method("note_new_round"):
					NetSession.call("note_new_round", idx, sd)
				NetSession.call("force_role", NetDefs.Role.CLIENT, NetSession.cli_port())
				var ns := NetService.of(get_tree())
				if ns != null and ns.has_method("_reload_client_for_new_round"):
					ns.call_deferred("_reload_client_for_new_round")
				print("[net-room] 收到服务器新局 #%d｜客户端重建入局" % idx)


func _physics_process(delta: float) -> void:
	if _net == null or not NetDefs.simulates(_net.role):
		return
	var w := WeatherService.of(get_tree())
	if w != null and w.storm_stage() != _last_storm:
		# 风暴升档是一次世界事件：全服预警（NET-18），降档只更新摘要。
		if w.storm_stage() > _last_storm:
			_net.note_event(NetDefs.WorldEvent.STORM_WARN, [w.storm_stage()])
		_last_storm = w.storm_stage()
	_t += delta
	if _t < DIGEST_INTERVAL:
		return
	_t = 0.0
	_broadcast_digest()


## 权威侧：把世界摘要打成下发包。
func _broadcast_digest() -> void:
	var w := WeatherService.of(get_tree())
	if w == null:
		print("[net-sync] 服务器找不到 WeatherService，摘要发不出去")
		return
	var s := CoreLocatorX.scan(get_tree())
	var holder := s["holder"] as Node
	var carrier_name := "" if holder == null else str(holder.name)
	var destroyed := not bool(s["installed"])
	var core_pos := s["pos"] as Vector3
	var core_zone := ""
	var core_in_trunk := str(s["state"]) == CoreLocatorX.STATE_TRUNK
	var core := RustCore.first()
	if core != null:
		core_zone = str(core.zone_id)
	var room := ""
	if NetSession.has_method("authority_room_id"):
		room = str(NetSession.call("authority_room_id"))
	var raid := RaidService.of(get_tree())
	_net.note_digest([
		w.cycle_hours(),
		w.current_weather(),
		w.storm_stage(),
		destroyed,
		carrier_name,
		core_pos,
		raid.phase if raid != null else "",
		w.current_phase(),
		raid.resolved if raid != null else false,
		raid.winner if raid != null else "",
		core_zone,
		room,
		# BUG.44 ｜ [12] 核心是否在载具后备箱。数组尾部追加，旧客户端忽略多余项，
		# 旧服务器不带这项时新客户端按「保持本地读数」处理，协议版本无需升级。
		core_in_trunk,
		# [13] 四态（installed/backpack/trunk/world/lost）。旧客户端忽略多余项，
		# 旧服务器不带这项时新客户端按前三字段反推，协议版本无需升级。
		str(s["state"]),
		# BUG.56 ｜ [14] 服务器局号。客户端只当读数，不参与裁决；
		# 旧服务器不带这项时新客户端保持本地局号，协议版本无需升级。
		int(NetSession.get("round_index")) \
			if NetSession.has_method("round_state") else 0,
	])


## GM 改完天气 / 相位后立刻广播一次，客户端不用等下一个 5 s 窗口。
func broadcast_now() -> void:
	if _net == null or not NetDefs.simulates(_net.role):
		return
	_broadcast_digest()


## 客户端：应用世界摘要。天气小时数直接拨表（WeatherService 冻结自推进），
## 核心归属 / 阶段对不上的就地修正 —— 对得上的不动，避免无谓的表现抖动。
func apply_digest(d: Array) -> void:
	if d.size() < 7:
		return
	# BUG.19：摘要尾部的房间 ID 用来丢弃旧局迟到包；旧协议没有这两个字段时按本房间处理。
	var room := str(d[11]) if d.size() >= 12 else ""
	var mine := ""
	if NetSession.has_method("room_id"):
		mine = str(NetSession.call("room_id"))
	if room != "" and mine != "" and room != mine:
		print("[net-room] 丢弃旧局世界摘要 got=%s mine=%s" % [room, mine])
		return
	if room != "" and NetSession.has_method("set_server_room_id"):
		NetSession.call("set_server_room_id", room)
	# BUG.56：尾部的服务器局号只用于「双端局号一致」对拍，客户端不裁决世界。
	if d.size() >= 15 and NetSession.has_method("round_state"):
		var server_round := int(d[14])
		var mine_round := int(NetSession.get("round_index"))
		if server_round > 0 and server_round > mine_round:
			NetSession.set("round_index", server_round)
			print("[net-room] 客户端同步服务器局号 #%d → #%d" % [
				mine_round, server_round])
	var w := WeatherService.of(get_tree())
	if w != null:
		w.net_set_clock(float(d[0]), str(d[1]), int(d[2]),
			str(d[7]) if d.size() >= 8 else "")
	var core := RustCore.first()
	if core == null:
		var main := _net.get("_main") as Node
		if main != null and main.has_method("ensure_core"):
			main.call("ensure_core")
			core = RustCore.first()
	if core != null:
		var carrier: Node = null
		var cname := str(d[4])
		if cname != "":
			carrier = get_tree().root.find_child(cname, true, false)
		var trunk_flag: Variant = bool(d[12]) if d.size() >= 13 else null
		var st := str(d[13]) if d.size() >= 14 else ""
		core.net_apply_state(bool(d[3]), carrier, d[5] as Vector3,
			str(d[10]) if d.size() >= 11 else "", trunk_flag, st, str(d[4]))
	var raid := RaidService.of(get_tree())
	if raid != null and str(d[6]) != "" and raid.phase != str(d[6]):
		raid.advance_to(str(d[6]))
	# v18 向后兼容：摘要尾部追加 resolved / winner，旧客户端忽略多出的两项。
	# 服务器开新一局时客户端会把结算面板收掉；中途加入已结束的局则补一次结算。
	if raid != null and d.size() >= 9:
		var server_resolved := bool(d[8])
		if not server_resolved and raid.resolved:
			raid.apply_remote_reset()
		elif server_resolved and not raid.resolved:
			raid.apply_remote_resolved(str(d[9]) if d.size() >= 10 else "", {})
