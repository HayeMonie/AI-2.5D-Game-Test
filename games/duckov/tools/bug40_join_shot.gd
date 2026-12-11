extends Node
## BUG.40 联机实机取证 / 截图。
##
## 两种运行方式：
## 1) 工作区无头诊断（连线上权威服，导出目录与货架读数）：
##    godot --headless --path <repo> --client=<host> --port=<port> --auto-team \
##      res://games/duckov/tools/bug40_join_probe.tscn -- --out=<dir> --phase=before
## 2) 桌面包实机截图：把 project.godot 的 [autoload] 临时加上
##      Bug40Shot="*res://games/duckov/tools/bug40_join_shot.gd"
##    再用 C:\Users\adrianxia\Desktop\warducks\join_game.bat --no-update 启动。
##    环境变量 WARDUCKS_BUG40_OUT / WARDUCKS_BUG40_PHASE 指定输出目录与阶段。
##
## 无头作为 current_scene 时，本脚本自己把主场景挂到 /root/Main —— 联机 RPC
## 依赖节点绝对路径与服务器一致，不能像离线截图工具那样套 SubViewport。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _out_dir := ""
var _phase := "after"
var _gui := false
var _report: Dictionary = {}
var _shop_res: Dictionary = {}
var _shop_req := -1
var _catalog_arrived := false
var _catalog_sig := ""
var _catalog_shops := 0


func _ready() -> void:
	# 作为桌面包 autoload 时默认休眠，避免影响同机其它验证任务；
	# 只有显式 WARDUCKS_BUG40=1 才在 join_game.bat 启动的进程里取证。
	if get_tree().current_scene != self \
			and OS.get_environment("WARDUCKS_BUG40") != "1":
		queue_free()
		return
	_out_dir = OS.get_environment("WARDUCKS_BUG40_OUT")
	_phase = OS.get_environment("WARDUCKS_BUG40_PHASE")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path(
			"res://docs/04_开发报告/BUG40_联机实机截图")
	if _phase == "":
		_phase = "after"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out_dir = a.substr(6)
		elif a.begins_with("--phase="):
			_phase = a.substr(8)
	_gui = DisplayServer.get_name() != "headless"
	DirAccess.make_dir_recursive_absolute(_out_dir)
	if get_tree().current_scene == self:
		# _ready 期间 root 还在挂 current_scene，直接 add_child 会被拒绝。
		_bootstrap_main()
		await get_tree().create_timer(0.3).timeout
	_run()


func _bootstrap_main() -> void:
	var m := (load(MAIN) as PackedScene).instantiate()
	m.name = "Main"
	get_tree().root.add_child.call_deferred(m)


func _run() -> void:
	var joined := await _wait_join()
	_report["joined"] = joined
	if not joined:
		print("[bug40-shot] 未能连上服务器，终止")
		_finish(1)
		return
	await _wait_catalog()
	_collect()
	# 实机截图必须先打开真实交易面板，再提交购买，面板才会显示服务器回执。
	if _gui:
		await _open_shot_scene()
	if OS.get_environment("WARDUCKS_BUG40_NO_BUY") != "1":
		await _try_buy()
		if _gui:
			await _receipt_shot()
	_report["shop_result"] = _shop_res
	_save_report()
	_finish(0)


func _finish(code: int) -> void:
	# 无头诊断要退出；实机窗口留给用户看，不强行关。
	if not _gui:
		await get_tree().create_timer(0.4).timeout
		get_tree().quit(code)
	else:
		print("[bug40-shot] 阶段=%s 取证完成，产物=%s" % [_phase, _out_dir])


func _wait_join() -> bool:
	var deadline := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline:
		# CLI 直连没有 --auto-team 时服务器会弹选队面板；取证进程自己回话。
		_dismiss_team_picks()
		var ns := NetService.of(get_tree())
		if ns != null and NetSession.state == NetSession.State.JOINED \
				and ns.local_player() != null:
			return true
		await get_tree().create_timer(0.25).timeout
	return false


func _dismiss_team_picks() -> void:
	for n in get_tree().get_nodes_in_group("TeamPick"):
		var pick := n as CanvasLayer
		if pick == null or not is_instance_valid(pick):
			continue
		if pick.has_method("_choose"):
			pick.call("_choose", "ally")
		elif pick.has_signal("picked"):
			pick.emit_signal("picked", "ally")
			pick.queue_free()
		else:
			pick.queue_free()


func _wait_catalog() -> void:
	var svc := ShopService.of(get_tree())
	var ns := NetService.of(get_tree())
	if svc == null or ns == null:
		return
	if not ns.shop_catalog_ready.is_connected(_on_catalog):
		ns.shop_catalog_ready.connect(_on_catalog)
	if not svc.catalog_received:
		ns.request_shop_catalog(true)
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline and not svc.catalog_received:
		await get_tree().create_timer(0.25).timeout
	# 目录到位后主场景的商人与面板还要重建一次。
	await get_tree().create_timer(1.5).timeout
	_catalog_arrived = svc.catalog_received


func _on_catalog(sig: String, shop_count: int) -> void:
	_catalog_sig = sig
	_catalog_shops = shop_count


func _collect() -> void:
	var svc := ShopService.of(get_tree())
	if svc == null:
		return
	var auth_shops: Array[Dictionary] = []
	var auth_rows_total := 0
	for key in svc.authoritative_rows.keys():
		var row := svc.authoritative_rows[key] as Dictionary
		var rows := row.get("rows", {}) as Dictionary
		auth_rows_total += rows.size()
		auth_shops.append({
			"key": str(key),
			"path_id": int(row.get("path_id", 0)),
			"merchant_id": str(row.get("merchant_id", "")),
			"rows": rows.size(),
			"has_entries": row.get("has_entries", null),
			"vehicles": (row.get("vehicles", {}) as Dictionary).size(),
		})
	var merchants: Array[Dictionary] = []
	var goods := 0
	var empty := 0
	var terminals := 0
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m):
			continue
		var s := m.shop()
		var vis := 0 if s == null else svc.visible_entries(s).size()
		var prompt := m.logi_prompt()
		if vis > 0:
			goods += 1
		elif s != null and s.entries.is_empty():
			terminals += 1
		else:
			empty += 1
		merchants.append({
			"merchant_id": m.merchant_id, "path_id": m.path_id,
			"local_entries": 0 if s == null else s.entries.size(),
			"visible": vis, "prompt": prompt,
			"mapped_path": 0 if s == null else svc.authoritative_path_for(s.path_id),
		})
	_report = {
		"phase": _phase, "gui": _gui,
		"build": _build_id(),
		"host": "%s:%d" % [NetSession.cli_host(), NetSession.cli_port()],
		"catalog_received": svc.catalog_received,
		"catalog_degraded": svc.catalog_degraded,
		"catalog_sig": svc.authoritative_sig,
		"catalog_signal_sig": _catalog_sig, "catalog_signal_shops": _catalog_shops,
		"catalog_shops": svc.authoritative_rows.size(),
		"catalog_items": svc.authoritative_items.size(),
		"catalog_rows_total": auth_rows_total,
		"local_state_shops": svc._state.size(),
		"local_shop_tables": ShopRegistry.all().size(),
		"merchants_total": merchants.size(),
		"merchants_goods": goods, "merchants_empty": empty,
		"merchants_terminal": terminals,
		"catalog_shops_detail": auth_shops,
		"merchants": merchants,
	}
	print("[bug40-shot] 目录=%s 退化=%s sig=%s 店=%d 物品=%d 行=%d ｜ 商人 有货=%d 暂无货=%d 终端=%d" % [
		str(svc.catalog_received), str(svc.catalog_degraded), svc.authoritative_sig,
		svc.authoritative_rows.size(), svc.authoritative_items.size(),
		auth_rows_total, goods, empty, terminals])


func _build_id() -> String:
	var f := FileAccess.open("res://.warducks/build.json", FileAccess.READ)
	if f == null:
		return "workspace"
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return str((parsed as Dictionary).get("build_id", "unknown"))
	return "unknown"


func _pick_merchant() -> ShopMerchant:
	var svc := ShopService.of(get_tree())
	var want := 0
	var raw := OS.get_environment("WARDUCKS_BUG40_PATH")
	if raw != "" and raw.is_valid_int():
		want = int(raw)
	var fallback: ShopMerchant = null
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m):
			continue
		var s := m.shop()
		if s == null or s.entries.is_empty() or s.is_vehicle_shop():
			continue
		if want > 0 and m.path_id == want:
			return m
		if fallback == null:
			fallback = m
		# 固定到蓝队地摊人，前后截图才是同一家摊位、同一条「按 E」提示。
		# 显式指定 WARDUCKS_BUG40_PATH 时以指定摊位优先，不能被这里截胡。
		if want == 0 and m.path_id == 6836:
			return m
		if svc != null and not svc.visible_entries(s).is_empty():
			fallback = m
	return fallback


func _try_buy() -> void:
	var ns := NetService.of(get_tree())
	var svc := ShopService.of(get_tree())
	var m := _pick_merchant()
	if ns == null or svc == null or m == null:
		return
	var s := m.shop()
	var rows := svc.visible_entries(s)
	var item_id := ""
	var type_id := 0
	if not rows.is_empty():
		item_id = (rows[0] as ShopEntryData).item_id
		type_id = int((rows[0] as ShopEntryData).type_id)
	elif not s.entries.is_empty():
		item_id = (s.entries[0] as ShopEntryData).item_id
		type_id = int((s.entries[0] as ShopEntryData).type_id)
	if item_id == "":
		return
	var path_id := svc.authoritative_path_for(s.path_id)
	var inv := ns.local_player().get_node_or_null("InventoryComponent") as InventoryComponent
	var money_before := 0 if inv == null else inv.money
	var used_before := -1 if inv == null or inv.backpack == null else inv.backpack.used_count()
	if not ns.shop_result.is_connected(_on_shop_result):
		ns.shop_result.connect(_on_shop_result)
	var pending: Variant = ns.request_shop("buy", [path_id, item_id, 1, type_id,
		svc.authoritative_sig if svc.catalog_received else ""])
	if pending is Dictionary:
		_shop_req = int((pending as Dictionary).get("req", -1))
	var deadline := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < deadline and _shop_res.is_empty():
		await get_tree().create_timer(0.2).timeout
	_report["buy_request"] = {
		"merchant": m.merchant_id, "local_path": s.path_id,
		"server_path": path_id, "item_id": item_id, "type_id": type_id,
		"money_before": money_before, "used_before": used_before,
		"visible_rows": rows.size(), "req": _shop_req,
	}
	print("[bug40-shot] 购买 merchant=%s path=%d→%d item=%s 可见行=%d 回执=%s" % [
		m.merchant_id, s.path_id, path_id, item_id, rows.size(), str(_shop_res)])


func _on_shop_result(req: int, res: Dictionary, _money: int) -> void:
	if _shop_req >= 0 and req != _shop_req:
		return
	_shop_res = res.duplicate(true)
	_shop_res["money_after"] = _money


## 候选落点：绕商人一圈，按「离其它交互站点比离本商人远多少」排序。
## 距离口径复刻 player._logi_near()（3D、含地形高度），避免纸面上算赢、
## 游戏里仍被前线基地抢走提示。只返回前 6 个，逐个实测即可。
func _stand_candidates(m: ShopMerchant, player: Player) -> Array[Vector2]:
	var p := m.global_position
	var others: Array[Vector3] = []
	for group in ["shop_site", "vehicle_shop_site", "logi_site", "logi_v2_site"]:
		for n in get_tree().get_nodes_in_group(group):
			var s := n as Node3D
			if s == null or not is_instance_valid(s) or s == m or not s.visible:
				continue
			# v2 trader 棚子只是摆设，_logi_near 也会跳过它。
			var v2s := s as LogiSiteV2
			if v2s != null and v2s.role() == LogiSitesV2.ROLE_TRADER:
				continue
			others.append(s.global_position)
	var reach := 2.0
	if m.has_method("reach"):
		reach = float(m.call("reach"))
	var ats: Array[Vector2] = []
	var margins: Array[float] = []
	for i in range(16):
		var a := TAU * float(i) / 16.0
		for r in [0.4, 0.8, 1.2, 1.6]:
			var cand := Vector2(p.x + cos(a) * r, p.z + sin(a) * r)
			var at := Vector3(cand.x, GmPanel.ground_y(player, cand) + 0.05, cand.y)
			var d_self := at.distance_to(p)
			if d_self > reach - 0.1:
				continue
			var d_other := INF
			for o in others:
				d_other = minf(d_other, at.distance_to(o))
			ats.append(cand)
			margins.append(d_other - d_self)
	var total := ats.size()
	var best_margin := -INF
	for v in margins:
		if v > best_margin:
			best_margin = v
	var out: Array[Vector2] = []
	while out.size() < 6 and not ats.is_empty():
		var bi := 0
		for j in range(1, ats.size()):
			if margins[j] > margins[bi]:
				bi = j
		out.append(ats[bi])
		ats.remove_at(bi)
		margins.remove_at(bi)
	print("[bug40-shot] 候选 path=%d 数=%d 最佳余量=%.2f m" % [
		m.path_id, total, best_margin])
	return out


## 地摊人 6836 压在安全区主基地 base_safe 的交互圈里，游戏自己会优先显示
## 「按 E 打开前线基地」。不隐藏任何场景节点，改挑一家能真实显示交易提示的
## 有货摊位；提示仍由 ShopMerchant.logi_prompt() 原样算出。
func _hint_merchants() -> Array[ShopMerchant]:
	var svc := ShopService.of(get_tree())
	var want := 0
	var raw := OS.get_environment("WARDUCKS_BUG40_PATH")
	if raw != "" and raw.is_valid_int():
		want = int(raw)
	var primary: ShopMerchant = null
	var rest: Array[ShopMerchant] = []
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m) or not m.visible:
			continue
		var s := m.shop()
		if s == null or s.entries.is_empty() or s.is_vehicle_shop():
			continue
		if svc != null and svc.visible_entries(s).is_empty():
			continue
		if want > 0 and m.path_id == want:
			primary = m
		elif m.path_id == 6836 and primary == null:
			primary = m
		else:
			rest.append(m)
	var out: Array[ShopMerchant] = []
	if primary != null:
		out.append(primary)
	out.append_array(rest)
	return out


## 传送是服务器权威的，必须等回包再用 _logi_near() 复核：命中才截图。
func _stand_near(ms: Array[ShopMerchant]) -> ShopMerchant:
	var ns := NetService.of(get_tree())
	if ns == null or ns.local_player() == null:
		return null
	var player := ns.local_player() as Player
	if player == null or not player.has_method("_logi_near"):
		return null
	var deadline := Time.get_ticks_msec() + 30000
	for i in range(min(8, ms.size())):
		var m := ms[i]
		for c in _stand_candidates(m, player):
			if Time.get_ticks_msec() > deadline:
				break
			GmPanel.teleport_to(player, c)
			await get_tree().create_timer(0.5).timeout
			if player.call("_logi_near") == m:
				print("[bug40-shot] 站位命中 %s path=%d (%.1f,%.1f) 提示=%s" % [
					m.merchant_id, m.path_id, c.x, c.y, m.logi_prompt()])
				return m
	var near: Variant = player.call("_logi_near")
	print("[bug40-shot] 站位未命中，最近站点=%s" % [
		"null" if near == null else str(near)])
	return null


func _open_shot_scene() -> void:
	var m := _pick_merchant()
	if m == null:
		print("[bug40-shot] 找不到商人，跳过截图")
		return
	var ns := NetService.of(get_tree())
	if ns == null or ns.local_player() == null:
		return
	# 世界提示由 player._logi_near() 取 3D 距离最近的站点；地摊人 6836 旁边
	# 压着前线基地，固定偏移会被「按 E 打开前线基地」顶掉。这里只挑落点，
	# 传送后逐个用游戏自己的判定复核，不改任何场景状态。
	var hit := await _stand_near(_hint_merchants())
	var shown := m if hit == null else hit
	_report["stand_hit"] = hit != null
	_report["stand_merchant"] = "%s/%d" % [shown.merchant_id, shown.path_id]
	_report["stand_prompt"] = shown.logi_prompt()
	await get_tree().create_timer(0.8).timeout
	_dismiss_team_picks()
	await get_tree().create_timer(0.4).timeout
	_capture("01_商人提示_%s.png" % _phase)
	_dismiss_team_picks()
	var panel := TraderPanel.current
	if panel == null:
		print("[bug40-shot] 交易面板没挂上")
		return
	panel.open_for(shown)
	if panel._merchant == null or not is_instance_valid(panel._merchant):
		panel._merchant = shown
		panel._refresh()
	panel._site_locked = false
	panel.is_open = true
	panel.visible = true
	panel._refresh()
	await get_tree().create_timer(0.8).timeout
	_capture("02_交易面板_%s.png" % _phase)


func _receipt_shot() -> void:
	if not _shop_res.is_empty():
		await get_tree().create_timer(0.6).timeout
		_capture("03_购买回执_%s.png" % _phase)


func _capture(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := _out_dir.path_join(name)
	var err := img.save_png(path)
	print("[bug40-shot] 截图 %s err=%d" % [path, err])


func _save_report() -> void:
	var path := _out_dir.path_join("bug40_join_%s.json" % _phase)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("[bug40-shot] 报告写入失败 %s" % path)
		return
	f.store_string(JSON.stringify(_report, "\t"))
	f.close()
	print("[bug40-shot] 报告 %s" % path)
