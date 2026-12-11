extends Node3D
## BUG.56 ｜ 常驻断言：GM 开新一局必须是服务器权威的「局号 + seed + 房间」三层递增，
## 且客户端收到新局广播后旧会话全部失效。独立工具实例没有真世界，
## 只验边界与裁决这一层；世界重建 / 双端入局由实机三进程验证。

var _checks := 0
var _fails := 0


func _ready() -> void:
	# 工具进程可能被别的用例先动过局号，一律以当前读数为基线。
	var base := int(NetSession.get("round_index"))
	var seed0 := int(NetSession.get("round_seed"))
	var seen_rooms: Array[String] = []
	var seen_seeds: Array[int] = []
	for i in 3:
		var before := int(NetSession.get("round_index"))
		var idx := int(NetSession.call("mark_new_round", "probe"))
		_check("开新局 %d/3 局号递增" % (i + 1), idx == before + 1,
			"before=%d after=%d" % [before, idx])
		var sd := int(NetSession.get("round_seed"))
		_check("开新局 %d/3 seed 换新" % (i + 1),
			sd != seed0 and not seen_seeds.has(sd), "seed=%d" % sd)
		seen_seeds.append(sd)
		var room := str(NetSession.call("new_room"))
		_check("开新局 %d/3 房间不复用" % (i + 1),
			room != "" and not seen_rooms.has(room), "room=%s" % room)
		seen_rooms.append(room)
	_check("连续 3 次开新局 3/3 局号递增",
		int(NetSession.get("round_index")) == base + 3,
		"base=%d final=%d" % [base, int(NetSession.get("round_index"))])

	# 客户端收到广播：旧局令牌 / 快照 / 房间必须全部失效。
	NetSession.call("debug_set_joined_room", "old-room")
	NetSession.set("reconnect_token", "old-token")
	NetSession.set("restore_snapshot", {"hp": 1})
	NetSession.call("note_new_round", base + 7, 424242)
	_check("新局广播清旧重连令牌", str(NetSession.get("reconnect_token")) == "")
	_check("新局广播清旧掉线快照",
		(NetSession.get("restore_snapshot") as Dictionary).is_empty())
	_check("新局广播清旧房间", str(NetSession.get("_server_room")) == "")
	_check("新局广播同步局号", int(NetSession.get("round_index")) == base + 7)
	_check("新局广播置重建标记", bool(NetSession.get("_pending_new_round")))

	# 模拟 reload 后 create_host() → reset()：局号不许被抹掉，房间重新分配。
	var kept := int(NetSession.get("round_index"))
	NetSession.call("reset")
	_check("reload 后局号保留", int(NetSession.get("round_index")) == kept,
		"round=%d" % int(NetSession.get("round_index")))
	_check("reload 后房间清空", str(NetSession.call("authority_room_id")) == "")
	var rs: Dictionary = NetSession.call("round_state")
	_check("局号读数五层齐备", rs.has("round") and rs.has("seed") \
		and rs.has("room") and rs.has("session") \
		and rs.has("pending_new_round"), str(rs))

	# 纯客户端绝不能发起整局重建（C4：改世界状态只在权威侧）。
	var ns := NetService.new()
	ns.name = "Bug56NetService"
	add_child(ns)
	ns.role = NetDefs.Role.CLIENT
	var denied: Dictionary = ns.call("begin_new_round", "probe")
	_check("纯客户端不能开新局",
		not bool(denied.get("ok", false))
		and str(denied.get("reason", "")) == "not_authority", str(denied))
	ns.queue_free()

	# GM 入口必须注册且只给 owner，避免「谁都能把全服踢下线」。
	var gm := ServerGm.new()
	add_child(gm)
	_check("GM 注册 raid.new_round",
		bool(gm.call("op_known", "raid.new_round")))
	_check("GM raid.new_round 仅 owner 可用",
		bool(gm.call("op_allowed", "owner", "raid.new_round"))
		and not bool(gm.call("op_allowed", "observer", "raid.new_round")))
	_check("GM raid.reset 仍保留（平台重启链路）",
		bool(gm.call("op_known", "raid.reset")))
	gm.queue_free()

	# 广播丢失后的自愈：连续两次带旧房间握手都没拿到 welcome，客户端必须
	# 丢掉旧房间 / 旧快照，改报空房间按服务器当前局重新入局。
	NetSession.call("debug_set_joined_room", "old-round-room")
	NetSession.call("debug_arm_rejoin", "127.0.0.1", 21005, 5.0)
	NetSession.set("_rejoin_fail_streak", 0)
	_check("重连首次仍声明旧房间",
		str(NetSession.call("_hello_room")) == "old-round-room")
	NetSession.set("_rejoin_fail_streak", 2)
	_check("连续失败后改报空房间按当前局入局",
		str(NetSession.call("_hello_room")) == "")
	_check("自愈清旧重连房间", str(NetSession.get("_rejoin_room")) == "")
	_check("自愈清客户端旧房间", str(NetSession.get("_server_room")) == "")
	_check("自愈标记丢弃旧局快照",
		bool(NetSession.get("_drop_old_round_on_welcome")))

	# BUG.56 实机回归（用户路径：打爆核心 → GM 开新一局 → 重进仍是旧局）：
	# 根因是「开新一局」按钮实际绑 raid.reset（只做核心复位，不换局号 /
	# 不重建世界），以及客户端 GM 面板本地调 begin_new_round() 被
	# not_authority 拒绝。以下断言把这两条入口钉死，打包产物一并覆盖。
	var pages := [
		"res://deploy/status-page/public/gm.html",
		"res://deploy/_out/v22/status-page/public/gm.html",
		"res://deploy/_out/v23/status-page/public/gm.html",
	]
	for p in pages:
		var txt := FileAccess.get_file_as_string(p)
		_check("GM 页面绑定 raid.new_round：%s" % str(p).get_file(),
			_page_binds_new_round(txt), "bytes=%d" % txt.length())
	_check("客户端 GM 可请求 raid.new_round",
		ServerGm.CLIENT_OPS.has("raid.new_round"))
	var sg_src := FileAccess.get_file_as_string(
		"res://games/duckov/scripts/net/server_gm.gd")
	_check("raid.reset 回执显式标记 new_round=false（语义不合并）",
		sg_src.contains("reset[\"new_round\"] = false"))
	_check("raid.new_round 在客户端分发里有权威分支",
		sg_src.contains("net.call(\"begin_new_round\", \"gm_panel\")"))
	var gp_src := FileAccess.get_file_as_string(
		"res://games/duckov/scripts/gm_panel.gd")
	_check("GM 面板走 request_gm 而非本地 begin_new_round",
		gp_src.contains("request_gm(\"raid.new_round\""))
	_check("自证：把按钮注回 raid.reset 会被判 FAIL",
		not _page_binds_new_round(
			"<button onclick=\"resetCore()\">开新一局</button>\ncmd('raid.reset', {});"))

	# 有效性自证：判据必须能区分「真开新局」与注回的「只改 UI 不重置」。
	_check("自证：真开新局能过局号判据", _round_delta_ok(10, 11))
	_check("自证：注回只改 UI 会被判据 FAIL", not _round_delta_ok(10, 10))

	# 用户实机负反馈后的真正根因：点的是 hdcm.woa.com 上的远端 GM 控制台，
	# 它代理到 21.214.81.190（旧服务端），而 join_game.bat 连本机 21005。
	# GM 与客户端不是同一台权威服，按钮再正确也改不了要重进的那一局。
	# 把「入口同服」钉成常驻判据，并把新入口纳入客户端打包清单。
	var join_bat := FileAccess.get_file_as_string("res://join_game.bat")
	var nr_bat := FileAccess.get_file_as_string("res://deploy/new_round.bat")
	var gc_bat := FileAccess.get_file_as_string("res://deploy/start_gm_console.bat")
	var pack_ps := FileAccess.get_file_as_string("res://deploy/pack_client.ps1")
	_check("join_game.bat 默认连本机 21005",
		join_bat.contains("set \"HOST=127.0.0.1\"")
		and join_bat.contains("set \"PORT=21005\""))
	_check("join_game.bat 打印同服 GM 入口",
		join_bat.contains("new_round.bat")
		and join_bat.contains("start_gm_console.bat"))
	_check("join_game.bat 警告远端 GM 页错服",
		join_bat.contains("hdcm.woa.com GM console controls the ONLINE server"))
	_check("new_round.bat 绑定 raid.new_round 且默认本机 21005",
		nr_bat.contains("raid.new_round") and nr_bat.contains("set \"PORT=21005\""))
	_check("本地 GM 控制台代理与客户端同服（21005 -> 21007）",
		_same_server_entry(join_bat, gc_bat))
	_check("自证：代理改指线上 190 会被判 FAIL",
		not _same_server_entry(join_bat,
			"{\"url\":\"http://21.214.81.190:21007\"}"))
	_check("客户端打包脚本带上同服 GM 入口",
		pack_ps.contains("'new_round.bat'")
		and pack_ps.contains("'start_gm_console.bat'")
		and pack_ps.contains("'status-page'"))

	print("[bug56-new-round] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


## 生产判定口径：局号必须恰好 +1，不多不少。
func _round_delta_ok(before: int, after: int) -> bool:
	return after == before + 1


## GM 页面必须真的存在 newRound() 并调用 raid.new_round。
## 只把按钮文案改成「开新一局」不算修复（用户实机复现的正是这一点）。
func _page_binds_new_round(txt: String) -> bool:
	return txt.contains("function newRound()") \
		and txt.contains("cmd('raid.new_round'")


## 客户端与 GM 入口必须落在同一台权威服：客户端默认 127.0.0.1:21005，
## GM 代理必须是 127.0.0.1:21007（UDP 端口 + 2）。代理指向线上 190 一律 FAIL。
## 用户负反馈的根因正是「GM 点的是远端服，重进的是本地服」。
func _same_server_entry(client_bat: String, gm_entry: String) -> bool:
	# 只认代理的 url 行；注释里提到线上 IP 用于解释问题，不能因此误判。
	return client_bat.contains("set \"HOST=127.0.0.1\"") \
		and client_bat.contains("set \"PORT=21005\"") \
		and gm_entry.contains("\"url\":\"http://127.0.0.1:21007\"") \
		and not gm_entry.contains("\"url\":\"http://21.214.81.190")


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug56-new-round] %s %s %s" % ["PASS" if ok else "FAIL", what, extra])
