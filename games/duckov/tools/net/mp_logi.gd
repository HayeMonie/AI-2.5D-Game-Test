extends Node3D
## NET-16 后勤 v2 账本联机对拍：本进程当主机（LISTEN），拉一个纯客户端子进程。
##
## 用法（headless 可跑）:
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_logi.tscn -- --port=7941
##
## 覆盖：入会全量镜像 / 背包增量 / 存包入库 / 取包出库 / 下单 / 个人单归属 /
## 客户端不推进生产。两端都断言，客户端把结果 RPC 回主机汇总退出码。

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_logi.tscn"
const SITE_ID := "refinery_safe"
const KIND := "scrap"
const OUT_KIND := "bmats"
const RECIPE := "r_bmats"
const WAIT_PEERS := 60.0
const WARMUP_SEC := 18.0
const OP_WAIT := 8.0
const TOTAL_TIMEOUT := 150.0

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _port := 7941
var _asserts := 0
var _fails := 0
## 客户端：req 序号 → 回执
var _results: Dictionary = {}
var _client_peer := 0
var _client_done: Dictionary = {}


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s.begins_with("--port="):
			_port = int(s.split("=", false, 1)[1])
		elif s == "--mp-client":
			_is_client = true
	if _is_client:
		pass
	else:
		sess.call("force_role", NetDefs.Role.LISTEN, _port)
		if not ("--mp-no-child" in OS.get_cmdline_user_args()):
			_spawn_client()
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_net = NetService.of(get_tree())
	if _is_client and _net != null:
		_net.logi_result.connect(_on_logi_result)
	_run()


func _spawn_client() -> void:
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--path", proj, SELF_SCENE, "--", "--mp-client",
		"--client=127.0.0.1", "--port=%d" % _port, "--name=LogiClient"]
	if "--headless" in OS.get_cmdline_args():
		args.push_front("--headless")
	elif DisplayServer.get_name() == "headless":
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[mp-logi] 客户端子进程 pid=%d port=%d" % [pid, _port])


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	var line := "[mp-logi] %s %s %s" % ["OK " if ok else "BAD", title, detail]
	print(line)
	# 子进程的 stdout 不一定接在父进程的重定向句柄上，回传一行保险
	if _is_client:
		_srv_log.rpc_id(1, line)


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	if _is_client:
		return
	print(line)


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _run() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if _net == null:
		print("[mp-logi] 没有 NetService，退出")
		get_tree().quit(1)
		return
	if _is_client:
		await _client_run()
	else:
		await _host_run()


# ================================================================ 客户端

func _client_run() -> void:
	var sess := get_node("/root/NetSession")
	var deadline := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if int(sess.get("local_id")) > 0 and _net.local_player() != null:
			break
		await _settle(0.2)
	var p := _net.local_player()
	_check("客户端：入会拿到替身", p != null)
	if p == null:
		get_tree().quit(1)
		return
	_srv_ready.rpc_id(1, p.net_id)
	# 冷启动：主场景要摆完 22 个站点 + 等第一条全量镜像
	await _settle(WARMUP_SEC)
	var svc := LogiServiceV2.of(get_tree())
	_check("客户端：场景里有 v2 账本节点", svc != null)
	if svc == null:
		get_tree().quit(1)
		return
	_check("客户端：账本不是权威侧（只读镜像）", not svc.is_net_authority())
	_check("客户端：账本镜像里有精炼厂", svc.has_site(SITE_ID), SITE_ID)
	# ① 服务器塞 20 锈料到客户端替身的背包 → 背包增量到
	# 开局背包本来就可能有零星物资，这里一律按"增量"对拍，不写死绝对值
	var pack0 := LogiItemsV2.count_of(LogiItemsV2.pack_of(p), KIND)
	_srv_seed.rpc_id(1, KIND, 20)
	var pack_ok := await _wait_pack(p, KIND, pack0 + 20, 8.0)
	_check("客户端：背包增量同步（服务器 → 客户端）", pack_ok,
		"%d → %d" % [pack0, LogiItemsV2.count_of(LogiItemsV2.pack_of(p), KIND)])
	# ② 存包入库：走面板同一条 LogiNet 意图通道
	var before := svc.stock_of(SITE_ID, KIND)
	var res: Variant = LogiV2Panel.transfer_pack_to_site(SITE_ID, KIND, 20, p)
	_check("客户端：存包返回 pending（本地不落账）", LogiNet.is_pending(res), str(res))
	var r1 := await _wait_op(_req_of(res))
	_check("客户端：存包回执 ok", bool(r1.get("ok", false)), str(r1))
	var after := svc.stock_of(SITE_ID, KIND)
	_check("客户端：入库后镜像 +20", is_equal_approx(after, before + 20.0),
		"%.0f → %.0f" % [before, after])
	_srv_report.rpc_id(1, "stored", {"before": before, "after": after})
	var drained := await _wait_pack(p, KIND, pack0, 6.0)
	_check("客户端：入库后背包同步扣掉 20", drained,
		"count=%d" % LogiItemsV2.count_of(LogiItemsV2.pack_of(p), KIND))
	# ③ 取回背包
	var res2: Variant = LogiV2Panel.transfer_site_to_pack(SITE_ID, KIND, 20, p)
	_check("客户端：取包返回 pending", LogiNet.is_pending(res2), str(res2))
	var r2 := await _wait_op(_req_of(res2))
	_check("客户端：取包回执 ok", bool(r2.get("ok", false)), str(r2))
	var back := svc.stock_of(SITE_ID, KIND)
	_check("客户端：取出后镜像回到原值", is_equal_approx(back, before),
		"%.0f → %.0f" % [after, back])
	var pack_back := await _wait_pack(p, KIND, pack0 + 20, 8.0)
	_check("客户端：取出后背包补偿回 20", pack_back,
		"count=%d" % LogiItemsV2.count_of(LogiItemsV2.pack_of(p), KIND))
	_srv_report.rpc_id(1, "loaded", {"before": before, "after": back})
	# ③b 面板入口：纯客户端没有光标，点一下背包槽 = 直接入库
	var site := _find_site(SITE_ID)
	if site != null:
		LogiV2Panel.open_for(site)
		await _settle(0.6)
		var panel := LogiV2Panel.current
		var before_ui := svc.stock_of(SITE_ID, KIND)
		if panel != null:
			panel._on_slot("pack", KIND, MOUSE_BUTTON_LEFT, false)
		var ui_deadline := Time.get_ticks_msec() + 4000
		while Time.get_ticks_msec() < ui_deadline \
				and svc.stock_of(SITE_ID, KIND) <= before_ui:
			await _settle(0.2)
		var after_ui := svc.stock_of(SITE_ID, KIND)
		_check("客户端：面板点背包槽走意图直接入库",
			panel != null and after_ui > before_ui, "%.0f → %.0f" % [before_ui, after_ui])
		if panel != null:
			LogiV2Panel.close_current()
	else:
		_check("客户端：场上有精炼厂实体", false)
	# ④ 下单：公共单直入队列
	var res3: Variant = _net.request_logi("enqueue", [SITE_ID, RECIPE, true])
	var r3 := await _wait_op(_req_of(res3))
	_check("客户端：下单回执 ok", bool(r3.get("ok", false)), str(r3))
	var q := svc.orders_of_site(SITE_ID)
	_check("客户端：下单后镜像里有这单（排队或已开工）", q.size() >= 1,
		"orders=%d queue=%d progress=%.2f" % [q.size(),
			svc.queue_of(SITE_ID, OUT_KIND).size(), svc.progress_of(SITE_ID, OUT_KIND)])
	_srv_report.rpc_id(1, "queued", {"orders": q.size()})
	# ⑤ 个人单归属：服务器记的 owner 要等于客户端替身的节点名
	var res4: Variant = _net.request_logi("enqueue", [SITE_ID, RECIPE, false])
	var r4 := await _wait_op(_req_of(res4))
	var oid := int(r4.get("value", 0))
	var info := svc.order_info(oid) if oid > 0 else {}
	_check("客户端：个人单归属 = 本机替身名", oid > 0 \
		and str(info.get("owner", "")) == str(p.name), "oid=%d owner=%s" % [
			oid, str(info.get("owner", ""))])
	_srv_report.rpc_id(1, "owner", {"owner": str(info.get("owner", "")), "who": str(p.name)})
	# ⑥ 客户端不推进生产：镜像里的时钟由服务器给，自己不会走
	var clock_a := svc._clock
	await _settle(1.5)
	_check("客户端：账本时钟只跟着服务器走", svc._clock >= clock_a,
		"%.1f → %.1f" % [clock_a, svc._clock])
	_srv_done.rpc_id(1, _asserts, _fails)
	print("[mp-logi] 客户端断言=%d 失败=%d" % [_asserts, _fails])
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _on_logi_result(req: int, res: Dictionary) -> void:
	_results[req] = res


func _find_site(sid: String) -> Node3D:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and is_instance_valid(s) and str(s.get("site_id")) == sid:
			return s
	return null


func _req_of(res: Variant) -> int:
	if res is Dictionary:
		return int((res as Dictionary).get("req", 0))
	return 0


func _wait_op(req: int) -> Dictionary:
	if req <= 0:
		return {}
	var deadline := Time.get_ticks_msec() + int(OP_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _results.has(req):
			return _results[req] as Dictionary
		await _settle(0.1)
	return {}


func _wait_pack(p: Player, kind: String, want: int, sec: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if LogiItemsV2.count_of(LogiItemsV2.pack_of(p), kind) == want:
			return true
		await _settle(0.15)
	return LogiItemsV2.count_of(LogiItemsV2.pack_of(p), kind) == want


# ================================================================ 主机

func _host_run() -> void:
	var deadline := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _client_peer > 0:
			break
		await _settle(0.2)
	_check("主机：客户端报到", _client_peer > 0, "peer=%d" % _client_peer)
	var svc := LogiServiceV2.of(get_tree())
	_check("主机：本进程是账本权威", svc != null and svc.is_net_authority())
	var wait := Time.get_ticks_msec() + int(TOTAL_TIMEOUT * 1000.0)
	while Time.get_ticks_msec() < wait and _client_done.is_empty():
		await _settle(0.3)
	_check("主机：客户端跑完并回传结果", not _client_done.is_empty(), str(_client_done))
	var ca := int(_client_done.get("asserts", 0))
	var cf := int(_client_done.get("fails", 1))
	_asserts += ca
	_fails += cf
	print("[mp-logi] 断言=%d 失败=%d（客户端 %d/%d）" % [_asserts, _fails, ca, cf])
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


## 服务器：给请求者的替身塞点后勤物资（模拟"从车上卸下来"）。
@rpc("any_peer", "call_remote", "reliable")
func _srv_seed(kind: String, n: int) -> void:
	if _is_client:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _net.avatar(id)
	if p == null:
		return
	LogiItemsV2.add_to(LogiItemsV2.pack_of(p), kind, n)
	print("[mp-logi] 服务器给 id=%d 塞了 %d %s" % [id, n, kind])


@rpc("any_peer", "call_remote", "reliable")
func _srv_ready(net_id: int) -> void:
	if _is_client:
		return
	_client_peer = multiplayer.get_remote_sender_id()
	_check("主机：客户端报到（net_id=%d）" % net_id, net_id > 0)


## 客户端把观察到的数字报回来，主机拿自己的权威账本对拍。
@rpc("any_peer", "call_remote", "reliable")
func _srv_report(tag: String, data: Dictionary) -> void:
	if _is_client:
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	match tag:
		"stored":
			var server := svc.stock_of(SITE_ID, KIND)
			_check("主机：存包后服务器库存与客户端镜像一致",
				is_equal_approx(server, float(data.get("after", -1.0))),
				"server=%.0f client=%.0f" % [server, float(data.get("after", -1.0))])
			_check("主机：存包后服务器库存 = 原值 + 20",
				is_equal_approx(server, float(data.get("before", -1.0)) + 20.0),
				"server=%.0f" % server)
		"loaded":
			var server2 := svc.stock_of(SITE_ID, KIND)
			_check("主机：取回后服务器库存与客户端镜像一致",
				is_equal_approx(server2, float(data.get("after", -1.0))),
				"server=%.0f client=%.0f" % [server2, float(data.get("after", -1.0))])
		"queued":
			_check("主机：服务器有这单（排队或已开工）",
				svc.orders_of_site(SITE_ID).size() >= 1,
				"server_orders=%d queue=%d" % [svc.orders_of_site(SITE_ID).size(),
					svc.queue_of(SITE_ID, OUT_KIND).size()])
		"owner":
			_check("主机：个人单归属 = 客户端替身名",
				str(data.get("owner", "")) == str(data.get("who", "")) \
				and str(data.get("owner", "")) != "",
				"owner=%s who=%s" % [str(data.get("owner", "")), str(data.get("who", ""))])


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(asserts: int, fails: int) -> void:
	_client_done = {"asserts": asserts, "fails": fails}
