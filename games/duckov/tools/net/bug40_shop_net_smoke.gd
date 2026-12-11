extends Node3D
## BUG.40 三进程联机购买回归：1 个 LISTEN 主机 + 2 个纯客户端。
##
## 两个客户端同时抢最后 1 件商品，服务器只成交一次；随后重复一次非法 ID，
## 两端都必须拿到中文提示且不泄内部码。商品/物品目录由服务器下发。
##
## godot --headless --path <repo> res://games/duckov/tools/net/bug40_shop_net_smoke.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SELF := "res://games/duckov/tools/net/bug40_shop_net_smoke.tscn"
const PORT := 7951

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _tag := "host"
var _asserts := 0
var _fails := 0
var _ready_sigs: Dictionary = {}
var _race_reports: Dictionary = {}
var _bad_reports: Dictionary = {}
var _race_req := 0
var _bad_req := 0
var _race_res := {}
var _bad_res := {}
var _race_done := false
var _bad_done := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_is_client = "--bug40-client" in args
	_tag = "client" if _is_client else "host"
	if not _is_client:
		var sess := get_node("/root/NetSession")
		sess.call("force_role", NetDefs.Role.LISTEN, PORT)
		_spawn_clients()
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	await get_tree().process_frame
	_net = NetService.of(get_tree())
	if _net == null:
		print("[bug40-net] NetService 没起来")
		get_tree().quit(1)
		return
	_net.shop_result.connect(_on_shop_result)
	if _is_client:
		await _client_flow()
	else:
		await _host_flow()


func _spawn_clients() -> void:
	var proj := ProjectSettings.globalize_path("res://")
	for pair in [["Bug40A", "ally"], ["Bug40B", "enemy"]]:
		var name := str((pair as Array)[0])
		var team := str((pair as Array)[1])
		var args := ["--path", proj, SELF, "--", "--bug40-client",
			"--client=127.0.0.1", "--port=%d" % PORT, "--name=%s" % name,
			"--auto-team", "--team=%s" % team]
		if "--headless" in OS.get_cmdline_args():
			args.push_front("--headless")
		var pid := OS.create_process(OS.get_executable_path(), args)
		print("[bug40-net] 客户端 %s pid=%d team=%s" % [name, pid, team])


func _client_flow() -> void:
	var sess := get_node("/root/NetSession")
	var deadline := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline:
		if _net.local_player() != null and _net.shop_catalog_version >= 1:
			break
		await get_tree().create_timer(0.25).timeout
	var p := _net.local_player()
	var svc := ShopService.of(get_tree())
	_check("客户端拿到替身与权威商品目录", p != null and svc != null
		and svc.catalog_received, "catalog=%s" % str(svc != null
			and svc.catalog_received))
	if p == null or svc == null:
		get_tree().quit(1)
		return
	var mud := ShopRegistry.by_path_id(96435)
	_check("客户端：找到泥巴商店表", mud != null, "path=96435")
	if mud != null:
		var mud_shop_row := svc._authoritative_shop(mud.path_id)
		var mud_rows: Dictionary = mud_shop_row.get("rows", {}) as Dictionary
		var mud_visible := svc.visible_entries(mud).size()
		var mud_prompt := ""
		for n in get_tree().get_nodes_in_group("shop_site"):
			var m := n as ShopMerchant
			if m != null and m.path_id == mud.path_id:
				mud_prompt = m.logi_prompt()
				break
		_check("客户端：泥巴摊位在权威目录里有货", mud_visible > 0,
			"local=%d auth=%d rows=%d visible=%d mapped=%d prompt=%s" % [
				svc._state.get(mud.path_id, {}).size(), mud_shop_row.size(),
				mud_rows.size(), mud_visible, svc.authoritative_path_for(mud.path_id),
				mud_prompt])
	_srv_ready.rpc_id(1, p.net_id, svc.authoritative_sig)
	# 主机同时给两个客户端发抢购；本端只负责发意图、等回执。
	var t0 := Time.get_ticks_msec()
	while not _race_done and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().create_timer(0.1).timeout
	_check("客户端收到抢购回执", _race_done, str(_race_res))
	var b0 := Time.get_ticks_msec()
	while not _bad_done and Time.get_ticks_msec() - b0 < 20000:
		await get_tree().create_timer(0.1).timeout
	_check("客户端非法商品回执可读",
		_bad_done and str(_bad_res.get("message", "")) != ""
		and not str(_bad_res.get("message", "")).contains("no_item"),
		str(_bad_res))
	_srv_done.rpc_id(1, _asserts, _fails)
	await get_tree().create_timer(0.3).timeout
	get_tree().quit(0 if _fails == 0 else 1)


func _host_flow() -> void:
	var peers := await _wait_peers(2, 90.0)
	_check("主机：两个客户端入会", peers.size() == 2, str(peers))
	if peers.size() < 2:
		_finish()
		return
	var svc := ShopService.of(get_tree())
	var shop := _shop_with_stock(svc)
	if svc == null or shop == null:
		_check("主机：商店有可售商品", false)
		_finish()
		return
	var e := svc.visible_entries(shop)[0]
	svc.export_authoritative_catalog()
	var sig := svc._server_catalog_sig
	svc._set_stock(shop.path_id, e.item_id, 1)
	var before: Dictionary = {}
	var money0: Dictionary = {}
	for raw in peers:
		var id := int(raw)
		var inv := _inv_of(id)
		before[id] = 0 if inv == null else inv.backpack.count_of_id(e.item_id)
		money0[id] = -1 if inv == null else inv.money
	for raw in peers:
		_cli_race.rpc_id(int(raw), shop.path_id, e.item_id, e.type_id, sig)
	var deadline := Time.get_ticks_msec() + 30000
	while _race_reports.size() < 2 and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.15).timeout
	_check("主机：两个客户端都回了抢购回执", _race_reports.size() == 2,
		str(_race_reports.keys()))
	var oks := 0
	var sold_out := 0
	for raw in _race_reports.values():
		var res := raw as Dictionary
		if bool(res.get("ok", false)):
			oks += 1
		elif str(res.get("reason", "")) == "sold_out":
			sold_out += 1
	_check("最后 1 件只成交一次", oks == 1 and sold_out == 1,
		"ok=%d sold_out=%d" % [oks, sold_out])
	_check("成交后库存归零", svc.stock_of(shop.path_id, e.item_id) == 0,
		str(svc.stock_of(shop.path_id, e.item_id)))
	var delta := 0
	var paid := 0
	for raw in peers:
		var id := int(raw)
		var inv := _inv_of(id)
		if inv != null:
			delta += inv.backpack.count_of_id(e.item_id) - int(before.get(id, 0))
			paid += int(money0.get(id, 0)) - inv.money
	_check("三进程总发放 1 件", delta == 1, "delta=%d" % delta)
	var win_price := 0
	for raw in _race_reports.values():
		var res := raw as Dictionary
		if bool(res.get("ok", false)):
			win_price = int(res.get("price", 0))
	_check("三进程只扣一份钱", paid == win_price and paid > 0,
		"paid=%d price=%d" % [paid, win_price])
	if not peers.is_empty():
		_cli_invalid.rpc_id(int(peers[0]), shop.path_id, sig)
	var bdeadline := Time.get_ticks_msec() + 20000
	while _bad_reports.size() < 1 and Time.get_ticks_msec() < bdeadline:
		await get_tree().create_timer(0.15).timeout
	var bad: Dictionary = _bad_reports.values()[0] as Dictionary if not _bad_reports.is_empty() else {}
	_check("三进程非法 ID 回执可读",
		not bad.is_empty() and str(bad.get("message", "")) != ""
		and not str(bad.get("message", "")).contains("no_item"), str(bad))
	_finish()


func _shop_with_stock(svc: ShopService) -> ShopData:
	if svc == null:
		return null
	for shop in ShopRegistry.all():
		if shop != null and not shop.is_vehicle_shop() and not svc.visible_entries(shop).is_empty():
			return shop
	return null


func _inv_of(id: int) -> InventoryComponent:
	var p := _net.avatar(id) as Player
	return null if p == null else p.get_node_or_null("InventoryComponent") as InventoryComponent


func _wait_peers(want: int, timeout_sec: float) -> Array:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		var ids: Array = []
		for id in multiplayer.get_peers():
			if _net.avatar(int(id)) != null:
				ids.append(int(id))
		if ids.size() >= want:
			ids.sort()
			return ids
		await get_tree().create_timer(0.25).timeout
	return []


func _on_shop_result(req: int, res: Dictionary, _money: int) -> void:
	if req == _race_req:
		_race_res = res
		_race_done = true
		_srv_race_report.rpc_id(1, res)
	elif req == _bad_req:
		_bad_res = res
		_bad_done = true
		_srv_bad_report.rpc_id(1, res)


@rpc("authority", "call_remote", "reliable")
func _cli_race(path_id: int, item_id: String, type_id: int, sig: String) -> void:
	var req: Variant = _net.request_shop("buy", [path_id, item_id, 1, type_id, sig])
	if req is Dictionary:
		_race_req = int((req as Dictionary).get("req", 0))


@rpc("authority", "call_remote", "reliable")
func _cli_invalid(path_id: int, sig: String) -> void:
	var req: Variant = _net.request_shop("buy",
		[path_id, "bug40_three_process_missing", 1, 0, sig])
	if req is Dictionary:
		_bad_req = int((req as Dictionary).get("req", 0))


@rpc("any_peer", "call_remote", "reliable")
func _srv_ready(id: int, sig: String) -> void:
	_ready_sigs[id] = sig


@rpc("any_peer", "call_remote", "reliable")
func _srv_race_report(res: Dictionary) -> void:
	_race_reports[multiplayer.get_remote_sender_id()] = res


@rpc("any_peer", "call_remote", "reliable")
func _srv_bad_report(res: Dictionary) -> void:
	_bad_reports[multiplayer.get_remote_sender_id()] = res


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(asserts: int, fails: int) -> void:
	print("[bug40-net] client asserts=%d fails=%d" % [asserts, fails])


func _finish() -> void:
	print("[bug40-net] %s 断言=%d 失败=%d" % [_tag, _asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug40-net] %s %s ｜ %s" % ["OK" if ok else "BAD", title, detail])
