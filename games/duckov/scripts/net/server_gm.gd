class_name ServerGm
extends Node
## 服务器权威 GM 路由：网页面板（HTTP）与联机客户端（ENet）共用一份执行器。
##
## 所有会改世界的操作都只在这里落地；面板只是"遥控器"。
## 网页操作走 `execute()`，客户端自身向操作走 `execute_client()`，
## 后者额外限制操作白名单，避免客户端跨界改世界。

const GM_CONFIG := preload("res://games/duckov/scripts/net/gm_config.gd")
const GM_HTTP := preload("res://games/duckov/scripts/net/gm_http_server.gd")
const GM_PANEL := preload("res://games/duckov/scripts/gm_panel.gd")

const CLIENT_OPS: Array[String] = [
	"self.teleport",
	"self.god",
	"self.inf_stamina",
	"self.inf_ammo",
	"self.no_weight",
	"self.no_survival",
	"gm.enemy_display",
	"gm.roster",
	"gm.give_item",
	"self.hp",
	## BUG.56：游戏内 GM 面板也要能开新局；权限走 authorize() 的
	## GM enabled / IP 白名单 / (net_id,op) 限速 / 必须有替身四道闸，
	## 与 HTTP 侧的 owner 分级是两条独立入口。
	"raid.new_round",
]

## BUG.53 ｜ 拒绝码 → 可读原因。服务器与 GM 面板共用同一份口径：
## 所有失败回执都带 `result.message`，旧客户端即便没有新字典也能显示中文。
## 权限位定义（唯一裁决顺序，见 `authorize()`）：
##   ① config.enabled（gm_config.json 有效且启用）
##   ② IP 白名单 config.is_allowed(ip)
##   ③ 客户端 op 白名单 CLIENT_OPS
##   ④ (net_id, op) 分桶频率闸门
##   ⑤ 权威替身存在 net.avatar(net_id)
const REASON_CN := {
	"disabled": "服务器没有启用 GM（缺 gm_config.json，或 key / 白名单无效）",
	"ip_not_allowed": "本机 IP 不在服务器 GM 白名单",
	"op_not_allowed_for_client": "该 GM 命令不允许从客户端发起",
	"rate_limited": "操作太快，等一秒再试",
	"no_avatar": "服务器上还没有你的替身，稍等再试",
	"no_net": "联机服务未就绪",
	"downed": "角色已倒地，无法执行 GM 操作",
	"not_connected": "尚未连接服务器",
	"gm_disabled": "服务器没有挂 GM 路由",
	"unknown_op": "未知 GM 命令",
	"empty_op": "GM 命令为空",
	"role_forbidden": "当前角色无权执行该 GM 命令",
	"bad_position": "传送坐标越界或非法",
	"no_clear_landing": "传送落点附近没有净空位置",
	"no_ground": "传送落点下方没有地面",
	"bad_delta": "血量变化值非法",
	"no_item": "物品表里没有这个 ID",
	"bad_amount": "数量不合法",
	"inventory_full": "目标背包已满",
	"layout_rejected": "背包布局校验未通过，已保留你当前的整理，本次发放未改动背包",
	"no_inventory": "目标没有背包",
	"no_such_player": "目标玩家不在线",
	"rejected": "权威侧拒绝了该操作",
}

## BUG.53 ｜ 只读命令不写世界状态，成功时不必强制推权威快照。
const READ_ONLY_OPS: Array[String] = ["gm.roster", "gm.enemy_display"]

const WEB_OPS: Array[String] = [
	"weather.force", "weather.phase", "weather.clear", "weather.hours",
	"weather.storm", "weather.clock",
	"fog.pause", "fog.speed",
	"players.kick",
	"economy.gold_rate", "economy.grant",
	"logi.fill_all",
	"raid.reset",
	## BUG.56：真·开新一局（换局号 / 重建世界 / 断开旧会话）。
	## raid.reset 仍保留给平台重启链路做轻量的核心复位，两者语义不合并。
	"raid.new_round",
	"rust.clear", "rust.reset", "rust.repair_all",
	"gm.enemy_display",
]

## BUG.6：角色分级。observer 只读；admin 管天气 / 雾 / 踢人；
## economy / logi / rust 这类能改账本或清场的 op 留给 owner。
const OP_MIN_ROLE := {
	"players.kick": "admin",
	"weather.force": "admin", "weather.phase": "admin", "weather.clear": "admin",
	"weather.hours": "admin", "weather.storm": "admin", "weather.clock": "admin",
	"fog.pause": "admin", "fog.speed": "admin",
	"economy.gold_rate": "owner", "economy.grant": "owner",
	"logi.fill_all": "owner",
	"raid.reset": "owner",
	"raid.new_round": "owner",
	"rust.clear": "owner", "rust.reset": "owner", "rust.repair_all": "owner",
	"gm.enemy_display": "admin",
}

var net: NetService = null
var config: RefCounted = null
var _http: Node = null
var _recent: Array = []
## BUG.53 ｜ 频率闸门按 (net_id, op) 分桶：五个不同开关连点不再互相挤掉。
var _rate: Dictionary = {}
## BUG.53 ｜ 配置热恢复节流。缺配置时 HTTP 控制口不会建，旧实现里
## `gm_config.gd` 承诺的「改白名单不用重启」对客户端 GM 路径根本不成立。
var _cfg_ms := 0
## BUG.34：网页 / 客户端共用的 GM 敌情显示开关。
var gm_enemy_display := false


func setup(net_service: NetService, cfg: RefCounted) -> void:
	net = net_service
	config = cfg
	# BUG.53：启动时缺配置不等于「永久关闭」。保留 config 引用，
	# 后续每次客户端 GM 请求都会 _sync_config()，补上 gm_config.json 后
	# 立刻恢复（含 HTTP 控制口），不必重开服务器。
	if config == null or not bool(config.get("enabled")):
		print("[gm] 未启用（缺 gm_config.json 或 key/白名单为空）；配置可热恢复")
		return
	_ensure_http()


## BUG.53 ｜ 配置检查：0.5 s 节流重读 mtime，启用了就补建 HTTP 控制口。
func _sync_config() -> void:
	var now := Time.get_ticks_msec()
	if now - _cfg_ms < 500:
		return
	_cfg_ms = now
	if config != null:
		config.call("reload")
	_ensure_http()


func _ensure_http() -> void:
	if config == null or not bool(config.get("enabled")):
		return
	if _http != null and is_instance_valid(_http):
		return
	var node := GM_HTTP.new()
	node.name = "GmHttpServer"
	add_child(node)
	var err: int = node.setup(self, config)
	if err != OK:
		node.queue_free()
		_http = null
		print("[gm] 客户端 GM 已启用；HTTP 控制口监听失败 err=%d" % err)
		return
	_http = node


func http_port() -> int:
	return 0 if _http == null else int(_http.call("bound_port"))


# ---------------------------------------------------------------- 读状态


func state() -> Dictionary:
	var w := WeatherService.of(get_tree())
	var raid := RaidService.of(get_tree())
	var fog := _fog_driver()
	var weather := {
		"key": "", "forced": "", "phase": "", "forced_phase": "",
		"hours": 0.0, "precip": 0.0, "storm": 0, "clock": false,
	}
	if w != null:
		weather = {
			"key": w.current_weather(),
			"forced": w.forced_weather(),
			"phase": w.current_phase(),
			"forced_phase": w.forced_phase(),
			"hours": w.cycle_hours(),
			"precip": w.precipitation(),
			"storm": w.storm_stage(),
			"clock": w.is_enabled(),
		}
	var fog_state := {"paused": false, "speed": 1.0, "blobs": 0}
	if fog != null:
		fog_state = {
			"paused": bool(fog.call("is_paused")),
			"speed": float(fog.call("speed_mult")),
			"blobs": RustFog.blobs().size(),
		}
	return {
		"ok": true,
		"role": "server",
		"protocol": NetDefs.PROTOCOL_VERSION,
		"weather": weather,
		"fog": fog_state,
		"players": net.roster_rows() if net != null else [],
		"economy": {"gold_rate": float(EconomyService.gm_gold_rate)},
		"raid": {} if raid == null else raid.round_state(),
		"core": {} if raid == null else raid.core_state(),
		## BUG.56：局号 / seed / 房间 / 进程身份，开新局前后与客户端对拍用。
		"round": NetSession.call("round_state") \
			if NetSession.has_method("round_state") else {},
		"gm_enemy_display": gm_enemy_display,
		"gm_enemy_viewers": net.gm_enemy_viewers() if net != null else [],
		## BUG.53：取证用 —— 权限位是否启用、配置来源、失败原因一次性可读。
		"gm_authority": authority_state(),
		"recent": _recent_rows(20),
	}


## BUG.53 ｜ 权限位读数：GM 面板 / 网页 / 日志共用，避免「凭感觉判断有没有授权」。
func authority_state() -> Dictionary:
	return {
		"enabled": config != null and bool(config.get("enabled")),
		"source_path": "" if config == null else str(config.get("source_path")),
		"last_error": "" if config == null else str(config.call("last_error")),
		"http_port": http_port(),
		"ops": CLIENT_OPS.duplicate(),
	}


func _recent_rows(limit: int) -> Array:
	var out: Array = []
	var start := maxi(_recent.size() - limit, 0)
	for i in range(start, _recent.size()):
		out.append(_recent[i])
	return out


# ---------------------------------------------------------------- 网页命令


func execute(op: String, args: Dictionary, source_ip: String) -> Dictionary:
	return execute_as(op, args, source_ip, "owner")


func execute_as(op: String, args: Dictionary, source_ip: String,
		role := "owner") -> Dictionary:
	op = op.strip_edges()
	if config == null or not bool(config.get("enabled")):
		return _fail("disabled")
	if op == "":
		return _fail("empty_op")
	if not WEB_OPS.has(op):
		return _fail("unknown_op")
	if not op_allowed(role, op):
		return _fail("role_forbidden")
	var res := _dispatch(op, args, source_ip, 0)
	_note(op, res, source_ip)
	return res


func op_known(op: String) -> bool:
	return WEB_OPS.has(op.strip_edges())


func op_allowed(role: String, op: String) -> bool:
	if role == GmConfig.ROLE_OBSERVER:
		return false
	var need := str(OP_MIN_ROLE.get(op, "admin"))
	return GmConfig.ROLE_RANK.get(role, 0) >= GmConfig.ROLE_RANK.get(need, 0)


## BUG.53 ｜ 客户端 GM 的唯一入口：权限校验与状态写入同帧完成。
## 五个开关（地图传送 / 无敌 / 无限弹药 / 扣血 / 加血）共用这一份裁决，
## 任何拒绝都带 `result.message` 中文原因回写 GM 面板，杜绝静默失败。
func execute_client(net_id: int, source_ip: String, op: String, args: Dictionary) -> Dictionary:
	_sync_config()
	var auth := authorize(net_id, source_ip, op)
	if not bool(auth.get("ok", false)):
		var denied := auth.get("res", {}) as Dictionary
		_note(op, denied, source_ip)
		return denied
	var p := auth.get("player") as Player
	var ctx := auth.get("ctx", {}) as Dictionary
	var res := _dispatch_client(p, op.strip_edges(), args)
	# 命令 → 判定 → 回写三段读数：所有回执统一带 net_id / ip / op / 权威帧。
	var out := res.get("result", {}) as Dictionary
	for k in ctx.keys():
		if not out.has(k):
			out[k] = ctx[k]
	if bool(res.get("ok", false)) and not READ_ONLY_OPS.has(op.strip_edges()):
		# BUG.53：状态 / 位姿写完后同帧推一次权威快照，客户端不等 30 Hz 周期，
		# 也不会被在途旧包覆盖回去。
		if net != null and net.has_method("_broadcast_states"):
			net.call("_broadcast_states")
	_note(op, res, source_ip)
	return res


## BUG.53 ｜ 唯一权限位裁决入口。返回 ok + player + ctx；失败直接给回执。
func authorize(net_id: int, source_ip: String, op: String) -> Dictionary:
	var cmd := op.strip_edges()
	var ctx := {
		"net_id": net_id, "ip": source_ip, "op": cmd,
		"frame": Engine.get_process_frames(),
	}
	if config == null or not bool(config.get("enabled")):
		return _deny("disabled", ctx)
	if not bool(config.call("is_allowed", source_ip)):
		return _deny("ip_not_allowed", ctx)
	if not CLIENT_OPS.has(cmd):
		return _deny("op_not_allowed_for_client", ctx)
	if not _client_rate_ok(net_id, cmd):
		return _deny("rate_limited", ctx)
	if net == null:
		return _deny("no_net", ctx)
	var p := net.avatar(net_id)
	if p == null or not is_instance_valid(p):
		return _deny("no_avatar", ctx)
	return {"ok": true, "player": p, "ctx": ctx}


func _deny(reason: String, ctx: Dictionary) -> Dictionary:
	return {"ok": false, "res": _fail(reason, ctx.duplicate()), "ctx": ctx}


func _dispatch(op: String, args: Dictionary, source_ip: String, _client_id: int) -> Dictionary:
	match op:
		"weather.force":
			var w := WeatherService.of(get_tree())
			if w == null:
				return _fail("no_weather_service")
			var key := str(args.get("key", ""))
			if key != "" and not WeatherDefs.WEATHER_KEYS.has(key):
				return _fail("bad_weather_key")
			w.force_weather(key)
			_broadcast()
			return _ok({"key": w.current_weather(), "forced": w.forced_weather()})
		"weather.phase":
			var w2 := WeatherService.of(get_tree())
			if w2 == null:
				return _fail("no_weather_service")
			var pk := str(args.get("key", ""))
			# BUG.49：线上固定白天。保留 op 兼容旧脚本；只接受 day / 空。
			if pk != "" and pk != "day":
				return _fail("phase_fixed_day")
			w2.force_phase(pk)
			_broadcast()
			return _ok({"phase": w2.current_phase(), "forced": w2.forced_phase()})
		"weather.clear":
			var w3 := WeatherService.of(get_tree())
			if w3 == null:
				return _fail("no_weather_service")
			w3.clear_forced_weather()
			w3.clear_forced_phase()
			_broadcast()
			return _ok({"key": w3.current_weather(), "phase": w3.current_phase()})
		"weather.hours":
			var w4 := WeatherService.of(get_tree())
			if w4 == null:
				return _fail("no_weather_service")
			var h := clampf(float(args.get("hours", 0.0)), 0.0, 24.0)
			w4.set_hours(h)
			_broadcast()
			return _ok({"hours": w4.cycle_hours(), "phase": w4.current_phase()})
		"weather.storm":
			var w5 := WeatherService.of(get_tree())
			if w5 == null:
				return _fail("no_weather_service")
			w5.set_storm_stage(clampi(int(args.get("stage", 0)), 0, 2))
			_broadcast()
			return _ok({"storm": w5.storm_stage(), "key": w5.current_weather()})
		"weather.clock":
			var w6 := WeatherService.of(get_tree())
			if w6 == null:
				return _fail("no_weather_service")
			w6.set_enabled(bool(args.get("on", true)))
			_broadcast()
			return _ok({"clock": w6.is_enabled()})
		"fog.pause":
			var f := _fog_driver()
			if f == null:
				return _fail("no_fog_driver")
			f.call("set_paused", bool(args.get("on", true)))
			return _ok({"paused": bool(f.call("is_paused"))})
		"fog.speed":
			var f2 := _fog_driver()
			if f2 == null:
				return _fail("no_fog_driver")
			f2.call("set_speed_mult", clampf(float(args.get("mult", 1.0)), 0.0, 3.0))
			return _ok({"speed": float(f2.call("speed_mult"))})
		"players.kick":
			if net == null:
				return _fail("no_net")
			var id := int(args.get("id", 0))
			if id <= 1:
				return _fail("bad_player_id")
			if net.avatar(id) == null:
				return _fail("no_such_player")
			net.kick_peer(id)
			return _ok({"id": id})
		"economy.gold_rate":
			var rate := float(args.get("rate", -1.0))
			EconomyService.gm_gold_rate = -1.0 if rate <= 0.0 else rate
			return _ok({"gold_rate": EconomyService.gm_gold_rate})
		"economy.grant":
			if net == null:
				return _fail("no_net")
			var pid := int(args.get("id", 0))
			var amount := int(args.get("amount", 0))
			if pid <= 0 or amount == 0:
				return _fail("bad_args")
			if net.avatar(pid) == null:
				return _fail("no_such_player")
			var bal := Wallet.add(pid, amount)
			net.notify_money(pid, bal)
			return _ok({"id": pid, "balance": bal})
		"logi.fill_all":
			var svc := LogiServiceV2.of(get_tree())
			if svc == null:
				return _fail("no_logi_service")
			for k in LogiMats.RAW:
				svc.gm_fill("refinery_safe", k, LogiMats.cap_of(k))
			for k in LogiMats.MAT:
				svc.gm_fill("fac_safe", k, LogiMats.cap_of(k))
			for k in LogiMats.MAT + LogiMats.SUPPLY:
				svc.gm_fill("depot_safe", k, LogiMats.cap_of(k))
			return _ok({"sites": 3})
		"raid.reset":
			var raid := RaidService.of(get_tree())
			if raid == null:
				return _fail("no_raid_service")
			var reset := raid.reset_round("gm")
			if not bool(reset.get("ok", false)):
				return _fail(str(reset.get("reason", "reset_failed")))
			# BUG.56：回执显式带「局号未变」，让 GM 页面能告诉用户
			# 这不是新局。核心被打爆时只做 gm_repair()，世界仍是上一局。
			reset["new_round"] = false
			reset["round"] = int(NetSession.get("round_index")) \
				if NetSession.has_method("round_state") else 0
			return _ok(reset)
		"raid.new_round":
			# BUG.56：核心复位不是开新局。这里走服务器权威的整局重建，
			# 回执带新局号 / seed / 房间，供 GM 页与 join_game.bat 对拍。
			if net == null:
				return _fail("no_net")
			if not net.has_method("begin_new_round"):
				return _fail("no_new_round_entry")
			var fresh: Dictionary = net.call("begin_new_round", "gm")
			if not bool(fresh.get("ok", false)):
				return _fail(str(fresh.get("reason", "new_round_failed")))
			return _ok(fresh)
		"rust.clear":
			var field := _rust_field()
			if field == null:
				return _fail("no_rust_field")
			var n := int(field.call("clear_all"))
			return _ok({"cleared": n, "paused": true})
		"rust.reset":
			var field2 := _rust_field()
			if field2 == null:
				return _fail("no_rust_field")
			field2.call("resume_all")
			return _ok({"paused": false})
		"rust.repair_all":
			var field3 := _rust_field()
			if field3 == null:
				return _fail("no_rust_field")
			var n2 := int(field3.call("repair_all"))
			return _ok({"repaired": n2})
		"gm.enemy_display":
			var on := bool(args.get("on", not gm_enemy_display))
			gm_enemy_display = on
			if net != null and net.has_method("set_gm_enemy_display"):
				net.call("set_gm_enemy_display", on)
			return _ok({"on": on,
				"viewers": net.gm_enemy_viewers() if net != null else []})
	return _fail("unknown_op")


## BUG.63 r2：把客户端上报的「整理 / 拖放后布局」应用到权威替身背包，再结算发放。
## 只接受「同样的物品、同样的数量，仅位置 / 旋转 / 锁定不同」的布局：
##   ① 逐行校验 id 合法、count∈[1,max_stack]、locked 标记落在有效格；
##   ② 按 id 汇总 count 与权威账本逐类比对守恒（不凭空增减物品 / 重复 id 堆叠）；
##   ③ 用临时 Inventory 复用既有 _footprint_free() / _size_at() / _covered_anchor()
##      逐格校验几何：每个锚点按其 grid_size()（rotated 则宽高互换，与
##      find_spot_for() 的旋转语义一致）确实放得下、不与其它锚点 / 覆盖格重叠。
## 任一不合法即整体拒绝、保持权威账本完全不变（C4）。probe 是一次性校验对象，
## 只读、不写权威账本、不引入新账本写入路径。返回是否真的应用了。
func _apply_client_pack_layout(inv: InventoryComponent, layout: Array) -> bool:
	if inv == null or inv.backpack == null or layout.is_empty():
		return false
	var bp := inv.backpack
	if layout.size() > bp.cells.size():
		return false
	var before: Dictionary = {}
	for i in bp.cells.size():
		var s := bp.get_stack(i)
		if s == null or s.is_empty() or s.data == null:
			continue
		before[s.data.id] = int(before.get(s.data.id, 0)) + s.count
	var parsed: Array = []
	var after: Dictionary = {}
	for row in layout:
		if row == null:
			parsed.append(null)
			continue
		var r := row as Array
		if r == null or r.size() < 4:
			return false
		var d := ItemRegistry.item_by_id(str(r[0]))
		if d == null:
			return false
		var count := int(r[1])
		if count <= 0 or count > maxi(d.max_stack, 1):
			return false
		var rot := bool(r[4]) if r.size() >= 5 else false
		var lock := bool(r[5]) if r.size() >= 6 else false
		after[d.id] = int(after.get(d.id, 0)) + count
		# BUG-241：主 agent 把 _inv_rows() 行尾扩展为
		# [build_id, part_ids, parts_weight, dur_loss]（旧 6 项行按缺省兼容）。
		# 四字段一并解析、重建时原样带回，避免套用玩家布局把枪上配件与累计
		# 维修损耗抹掉；它们不参与下面的守恒 / 几何校验（只看 id / count /
		# grid_size），也不会改变物品集合。
		var part_ids: Dictionary = {}
		if r.size() >= 8 and r[7] is Dictionary:
			part_ids = (r[7] as Dictionary).duplicate(true)
		parsed.append([d, count, float(r[2]), int(r[3]), rot, lock,
			str(r[6]) if r.size() >= 7 else "",
			part_ids,
			float(r[8]) if r.size() >= 9 else 0.0,
			float(r[9]) if r.size() >= 10 else 0.0])
	# ② 守恒：种类数 + 每类数量都必须一致
	if before.size() != after.size():
		return false
	for k in before.keys():
		if int(after.get(k, -1)) != int(before[k]):
			return false
	# ③ 几何：临时 Inventory 逐格放置，复用既有判定，不新写一套规则。
	var probe := Inventory.new(bp.cells.size(), bp.columns)
	var locked: Array[int] = []
	for i in parsed.size():
		var e: Variant = parsed[i]
		if e == null:
			continue
		var info := e as Array
		var piece := info[0] as ItemData
		var rot := bool(info[4])
		var size := piece.grid_size()
		if rot:
			size = Vector2i(size.y, size.x)
		if not probe._footprint_free(i, size):
			return false
		var ns := ItemStack.new(piece, int(info[1]))
		probe.cells[i] = ns
		if rot:
			probe.set_rotated(i, true)
		if bool(info[5]):
			locked.append(i)
	# 全部通过后才按格重建权威账本（位置 / 旋转 / 锁定，物品集合未变）
	var rotated: Dictionary = {}
	for i in parsed.size():
		var e: Variant = parsed[i]
		if e == null:
			bp.cells[i] = null
			continue
		var info := e as Array
		var ns := ItemStack.new(info[0], int(info[1]))
		ns.durability = float(info[2])
		ns.generation = int(info[3])
		# BUG-241：补齐 weapon_build_id / weapon_part_ids / weapon_parts_weight /
		# durability_loss，按格重建布局时不丢枪上配件与累计维修损耗（旧行缺省兼容）。
		ns.weapon_build_id = str(info[6])
		ns.weapon_part_ids = (info[7] as Dictionary).duplicate(true)
		ns.weapon_parts_weight = float(info[8])
		ns.durability_loss = float(info[9])
		bp.cells[i] = ns
		if bool(info[4]):
			rotated[i] = true
	for i in range(parsed.size(), bp.cells.size()):
		bp.cells[i] = null
	bp.rotated = rotated
	bp.locked = locked
	return true


func _dispatch_client(p: Player, op: String, args: Dictionary) -> Dictionary:
	match op:
		"gm.roster":
			if net == null:
				return _fail("no_net")
			return _ok({"players": net.roster_rows()})
		"gm.give_item":
			# G-18：自定义物品发放只由权威侧结算。item_id 在服务器自己的物品表
			# 里解析，数量按 max_stack 分批入包；客户端只拿 pack 快照，不本地预加。
			if net == null:
				return _fail("no_net")
			var item_id := str(args.get("item_id", "")).strip_edges()
			var data := ItemRegistry.item_by_id(item_id)
			if data == null:
				return _fail("no_item", {"item_id": item_id})
			var amount := int(args.get("amount", 0))
			if amount <= 0:
				return _fail("bad_amount", {"amount": amount})
			amount = mini(amount, 9999)
			var target_id := int(args.get("target_id", p.net_id))
			var target := p
			if target_id > 0 and target_id != int(p.net_id):
				target = net.avatar(target_id)
			if target == null or not is_instance_valid(target):
				return _fail("no_such_player", {"target_id": target_id})
			var inv := target.get_node_or_null("InventoryComponent") as InventoryComponent
			if inv == null or inv.backpack == null:
				return _fail("no_inventory", {"target_id": target_id})
			# BUG.63：客户端整理 / 拖放是纯本地写（C4），服务器替身一直停在旧布局，
			# add() 按旧 footprint 找不到连续空位 → 误报「目标背包已满」。
			# 这里按「物品守恒 + 几何」校验后先把玩家上报的实时布局应用到权威替身，再发放；
			# 布局是发起者自己背包的镜像，只有发放给本人时才允许套用（发给别人会串账）。
			# BUG.63 r2：用返回的 bool 明确区分「布局被接受 / 被拒绝」，作为 flush 闸门：
			# 被拒绝时绝不整本 flush（会冲掉玩家整理 / 被 sig 去重吞掉）。
			var layout := args.get("pack_layout", []) as Array
			var has_layout := not layout.is_empty() and int(target.net_id) == int(p.net_id)
			var layout_accepted := false
			if has_layout:
				layout_accepted = _apply_client_pack_layout(inv, layout)
			# 无布局上报（发给别人 / LISTEN / 老客户端）沿用既有 flush 行为；
			# 布局被接受时账本已同源，flush 无害；被拒绝时两处 flush 都不发。
			var safe_to_flush := not has_layout or layout_accepted
			var used_before := inv.backpack.used_count()
			var left := GM_PANEL.give_amount_to(inv, data, amount)
			var given := amount - left
			var tname := _player_name(int(target.net_id))
			var out := {
				"item_id": data.id, "display_name": data.display_name,
				"amount": amount, "given": given, "left": left,
				"target_id": int(target.net_id), "target_name": tname,
				"stacks_before": used_before, "stacks_after": inv.backpack.used_count(),
			}
			if given <= 0:
				# BUG-241：失败路径一律不整本 _flush_packs()（inventory_full 与
				# layout_rejected 两处）。无布局上报时服务器替身仍是旧布局，flush
				# 会把旧布局整本推回客户端、覆盖玩家整理成果，并把「装不下」误报成
				# 「背包已满」。这里只返回可读原因，权威账本保持不变，分叉交给正常
				# 5 Hz 周期快照收敛；成功路径的 flush（见下）保持原样。
				return _fail("layout_rejected" if not safe_to_flush else "inventory_full", out)
			# 成功：仅在安全时整本下发；布局被拒绝时不主动覆盖客户端整理（交 5 Hz 周期）。
			if safe_to_flush and net.has_method("_flush_packs"):
				net.call("_flush_packs")
			print("[gm] give_item target=%d item=%s amount=%d given=%d left=%d" % [
				int(target.net_id), data.id, amount, given, left])
			return _ok(out)
		"gm.enemy_display":
			# 客户端 GM 面板只改自己这一端的显示，不把全图敌情发给别的玩家。
			var on := bool(args.get("on", false))
			if net != null and net.has_method("set_gm_enemy_viewer"):
				net.call("set_gm_enemy_viewer", p.net_id, on)
			return _ok({"on": on, "net_id": p.net_id})
		"self.hp":
			# BUG.48：GM 扣血 / 加血只在权威侧结算。目标 net_id 由服务器自己
			# 解析（自己 / 他人 / 替身都落在 `_avatars` 上），客户端不许直写。
			var hp_raw: Variant = args.get("delta", 0.0)
			if not (hp_raw is float or hp_raw is int):
				return _fail("bad_delta")
			var hp_delta := clampf(float(hp_raw), -9999.0, 9999.0)
			if is_nan(hp_delta) or is_zero_approx(hp_delta):
				return _fail("bad_delta")
			var hp_target_id := int(args.get("target_id", p.net_id))
			var hp_target := p
			if hp_target_id > 0 and hp_target_id != int(p.net_id):
				hp_target = net.avatar(hp_target_id) if net != null else null
			if hp_target == null or not is_instance_valid(hp_target):
				return _fail("no_such_player", {"target_id": hp_target_id})
			var hp_frame := Engine.get_process_frames()
			var hp_res := GM_PANEL.apply_gm_hp_delta(hp_target, hp_delta,
				"client_gm", int(p.net_id), hp_frame)
			if not bool(hp_res.get("ok", false)):
				return _fail(str(hp_res.get("reason", "rejected")), hp_res)
			# 立刻推一帧权威状态：GM 结果不等下一个 30 Hz 周期；客户端没有
			# 本地预测血量，在途的旧状态包也不会把这次结果覆盖回去。
			if net != null and net.has_method("_broadcast_states"):
				net.call("_broadcast_states")
			print("[gm-hp] actor=%d target=%d kind=%s delta=%.1f hp=%.1f->%.1f frame=%d" % [
				int(p.net_id), int(hp_target.net_id), str(hp_res.get("kind", "")),
				hp_delta, float(hp_res.get("before", 0.0)),
				float(hp_res.get("after", 0.0)), hp_frame])
			return _ok(hp_res)
		"self.teleport":
			# BUG.53：落点由服务器净空裁决后再搬人，并把权威位姿随回执带回。
			# 旧实现只查 |x|/|z| 上界，客户端发什么就落什么，地图外 / 别人身上
			# 都照传；GM 看到的是「功能失效」而不是可读的拒绝原因。
			var x := float(args.get("x", 0.0))
			var z := float(args.get("z", 0.0))
			if absf(x) > 10000.0 or absf(z) > 10000.0 or is_nan(x) or is_nan(z) \
					or is_inf(x) or is_inf(z):
				return _fail("bad_position", {"x": x, "z": z})
			var landing := _resolve_landing(p, x, z)
			if not bool(landing.get("ok", false)):
				return _fail(str(landing.get("reason", "no_clear_landing")), landing)
			var lx := float(landing["x"])
			var lz := float(landing["z"])
			GM_PANEL.teleport_to(p, Vector2(lx, lz))
			return _ok({
				"x": lx, "z": lz, "requested": [x, z],
				"adjusted": bool(landing.get("adjusted", false)),
				"ground_y": float(landing.get("ground_y", 0.0)),
				"pos": _vec(p.global_position),
			})
		"self.god":
			var on := bool(args.get("on", true))
			var a := p.get_attributes()
			if a != null:
				a.health.invincible = on
			p.set_gm_flag(Player.GM_GOD, on)
			return _ok({"on": on})
		"self.inf_stamina":
			var on2 := bool(args.get("on", true))
			p.set_gm_flag(Player.GM_INF_STAMINA, on2)
			return _ok({"on": on2})
		"self.inf_ammo":
			var on3 := bool(args.get("on", true))
			p.set_gm_flag(Player.GM_INF_AMMO, on3)
			return _ok({"on": on3})
		"self.no_weight":
			var on4 := bool(args.get("on", true))
			p.set_gm_flag(Player.GM_NO_WEIGHT, on4)
			return _ok({"on": on4})
		"self.no_survival":
			var on5 := bool(args.get("on", true))
			p.set_gm_flag(Player.GM_NO_SURVIVAL, on5)
			return _ok({"on": on5})
		"raid.new_round":
			# BUG.56：客户端 GM 面板只发请求，整局重建必须由服务器裁决。
			# 旧实现直接调客户端 NetService.begin_new_round()，必被
			# not_authority 拒绝，表现为「点了开新一局，重进还是上一局」。
			if net == null:
				return _fail("no_net")
			if not net.has_method("begin_new_round"):
				return _fail("no_new_round_entry")
			var fresh: Dictionary = net.call("begin_new_round", "gm_panel")
			if not bool(fresh.get("ok", false)):
				return _fail(str(fresh.get("reason", "new_round_failed")))
			return _ok(fresh)
	return _fail("unknown_op")


# ---------------------------------------------------------------- 工具


func _fog_driver() -> Node:
	return get_tree().root.find_child("RustFogDriver", true, false)


func _rust_field() -> Node:
	return get_tree().root.find_child("RustField", true, false)


func _broadcast() -> void:
	var sync := get_parent().get_node_or_null("NetSync") if get_parent() != null else null
	if sync != null and sync.has_method("broadcast_now"):
		sync.call("broadcast_now")


## BUG.53 ｜ 服务器净空点裁决：候选点必须「有地面」且「不与其它替身重叠」。
## 被占用时按 0 / 1.5 / 3 / 5 m 三圈外扩，取第一个净空点；全占用明确拒绝。
const LANDING_RADII := [0.0, 1.5, 3.0, 5.0]
const LANDING_DIRS := 8
const LANDING_CLEAR_DIST := 1.2


func _resolve_landing(p: Player, x: float, z: float) -> Dictionary:
	var blocked := false
	for radius in LANDING_RADII:
		var steps := 1 if is_zero_approx(float(radius)) else LANDING_DIRS
		for i in range(steps):
			var angle := 0.0
			if steps > 1:
				angle = TAU * float(i) / float(steps)
			var cx := x + cos(angle) * float(radius)
			var cz := z + sin(angle) * float(radius)
			var hit := _landing_ray(p, Vector2(cx, cz))
			if hit.is_empty():
				continue
			if _landing_occupied(p, Vector2(cx, cz)):
				blocked = true
				continue
			return {
				"ok": true, "x": cx, "z": cz,
				"ground_y": float((hit["position"] as Vector3).y),
				"adjusted": not is_zero_approx(float(radius)),
			}
	return {
		"ok": false,
		"reason": "no_clear_landing" if blocked else "no_ground",
		"x": x, "z": z,
	}


func _landing_ray(p: Player, xz: Vector2) -> Dictionary:
	var world := p.get_world_3d()
	var space := null if world == null else world.direct_space_state
	if space == null:
		return {}
	var top := p.global_position.y + 60.0
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, top, xz.y), Vector3(xz.x, top - 200.0, xz.y))
	q.collide_with_bodies = true
	return space.intersect_ray(q)


func _landing_occupied(p: Player, xz: Vector2) -> bool:
	for raw in get_tree().get_nodes_in_group("player"):
		var other := raw as Player
		if other == null or other == p or not is_instance_valid(other):
			continue
		var at := other.global_position
		if Vector2(at.x - xz.x, at.z - xz.y).length() < LANDING_CLEAR_DIST:
			return true
	return false


## BUG.53：按 (net_id, op) 分桶。旧实现整秒只放行 4 次且全局共用计数，
## 五个开关连点会把第 5 个挤成 rate_limited，看起来像「随机失效」。
func _client_rate_ok(id: int, op: String) -> bool:
	var now := Time.get_ticks_msec()
	var key := "%d|%s" % [id, op]
	var row: Array = _rate.get(key, [0, 0])
	if int(row[1]) <= now - 1000:
		row = [0, now]
	row[0] = int(row[0]) + 1
	_rate[key] = row
	return int(row[0]) <= 4


func _ok(result: Dictionary) -> Dictionary:
	return {"ok": true, "reason": "", "result": result}


## BUG.53：所有拒绝回执统一带 code + message（中文可读原因），
## 客户端旧版没有新字典时也能直接把 message 显示到 GM 面板。
func _fail(reason: String, extra := {}) -> Dictionary:
	var out := extra as Dictionary
	if not out.has("code"):
		out["code"] = reason
	if not out.has("message"):
		out["message"] = str(REASON_CN.get(reason, reason))
	return {"ok": false, "reason": reason, "result": out}


func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


func _player_name(net_id: int) -> String:
	if net != null:
		for raw in net.roster_rows():
			var row := raw as Dictionary
			if int(row.get("id", 0)) == net_id:
				var nm := str(row.get("name", "")).strip_edges()
				if nm != "":
					return nm
	return "玩家 %d" % net_id


func _note(op: String, res: Dictionary, ip: String) -> void:
	var row := {
		"at": Time.get_datetime_string_from_system(false, true),
		"op": op,
		"ok": bool(res.get("ok", false)),
		"reason": str(res.get("reason", "")),
		"ip": ip,
	}
	_recent.append(row)
	if _recent.size() > 50:
		_recent.pop_front()
	print("[gm] %s ip=%s ok=%s %s" % [op, ip, str(row["ok"]), str(row["reason"])])
