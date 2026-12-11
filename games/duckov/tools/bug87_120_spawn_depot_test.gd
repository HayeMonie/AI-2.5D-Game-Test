extends Node3D
## BUG-99～104 ｜ 两阵商人排线 / 默认仓库满仓 / 面板中文标题的 headless 回归。
## 用法：godot --headless --path <repo> res://games/duckov/tools/bug87_120_spawn_depot_test.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const PANEL_SCRIPT := "res://games/duckov/scripts/logistics/v2/logi_v2_panel.gd"
const SHOP_LINE_START := Vector2(-42.0, -44.0)
const SHOP_LINE_SPACING := 5.4

var _asserts := 0
var _fails := 0
var _main: Node3D = null
var _svc: LogiServiceV2 = null


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	VehicleShopService.save_enabled = false
	_main = (load(MAIN_SCENE) as PackedScene).instantiate() as Node3D
	add_child(_main)
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		_svc = LogiServiceV2.of(get_tree())
		if _svc != null and _svc.has_site("depot_safe") and not (_main.get("last_shop_audit") as Array).is_empty():
			break
	_check("真实主场景 / v2 账本 / 商人审计就绪",
		_svc != null and _svc.has_site("depot_safe") and HeliPad.pads().size() == 2)
	_test_shop_line()
	await _test_e_interact()
	_test_depot_stock()
	_test_reset_and_mirror()
	_test_panel()
	print("[bug87-120] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_shop_line() -> void:
	var audit := _main.get("last_shop_audit") as Array
	var sites := ShopRegistry.sites()
	_check("shop_sites.tres 可读取", sites != null)
	if sites == null:
		return
	var catalog := _main.call("_shop_catalog", sites) as Dictionary
	var offsets := _main.get("_shop_line_offsets") as Dictionary
	var kinds := {}
	for row in sites.sites:
		var d := row as Dictionary
		if str(d.get("faction", "")) == FactionDefs.ALLY:
			kinds[_main.call("_shop_kind", d)] = true
	var ally_catalog := catalog.get(FactionDefs.ALLY, []) as Array
	var enemy_catalog := catalog.get(FactionDefs.ENEMY, []) as Array
	_check("盘点统一商人 1 类（_shop_kind 固定 unified）、两阵种类数一致且每种一张摊",
		kinds.size() == 1 and ally_catalog.size() == kinds.size()
		and enemy_catalog.size() == ally_catalog.size()
		and audit.size() == ally_catalog.size() * 2,
		"kinds=%d ally=%d enemy=%d audit=%d" % [
			kinds.size(), ally_catalog.size(), enemy_catalog.size(), audit.size()])
	for faction in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var rows: Array[Dictionary] = []
		for entry in audit:
			var row := entry as Dictionary
			if str(row.get("faction", "")) == faction:
				rows.append(row)
		var seen := {}
		var colinear := true
		var spacing_ok := true
		var clear := true
		var inside := true
		var c := FactionDefs.safe_circle(faction)
		var center := Vector2(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
		var radius := float(c.get("r", 0.0))
		var side := 1.0 if faction == FactionDefs.ALLY else -1.0
		var offset := offsets.get(faction, Vector2.ZERO) as Vector2
		for i in rows.size():
			var row := rows[i]
			var kind := str(row.get("kind", ""))
			var at := Vector2(float(row.get("x", 0.0)), float(row.get("z", 0.0)))
			if seen.has(kind):
				_check("%s 每种商人恰好 1 个" % faction, false, kind)
			seen[kind] = true
			var expected: Vector2 = _main.call("_shop_line_at", c, i) \
				+ Vector2(offset.x * side, offset.y)
			if not at.is_equal_approx(expected):
				spacing_ok = false
				print("[bug87-120] 排线坐标不符 faction=%s slot=%d at=%s expected=%s" % [
					faction, i, str(at), str(expected)])
			if not is_equal_approx(at.y, rows[0].get("z", 0.0)):
				colinear = false
			if i > 0:
				var prev := Vector2(float(rows[i - 1].get("x", 0.0)),
					float(rows[i - 1].get("z", 0.0)))
				if not _near(at.distance_to(prev), SHOP_LINE_SPACING, 0.02):
					spacing_ok = false
			if str(row.get("reason", "")) != "ok":
				clear = false
			if at.distance_to(center) + 8.0 > radius:
				inside = false
			if _main.call("_shop_spot_reason", faction, c, at) != "ok":
				clear = false
		_check("%s 摊位数 = 去重种类数" % faction,
			rows.size() == kinds.size() and seen.size() == kinds.size())
		_check("%s 每种恰好 1 个且两阵对称" % faction,
			seen.size() == kinds.size() and _same_kinds(rows, audit, faction))
		_check("%s 摊位共线且间距一致" % faction, colinear and spacing_ok,
			"colinear=%s spacing=%s offset=%s" % [str(colinear), str(spacing_ok), str(offset)])
		_check("%s 位于安全区且逐点复检实地 / 净空 / 避让" % faction,
			inside and clear)
		_check("%s 机坪与车位避让" % faction,
			_shop_clearances(rows))
		var visible := _visible_merchants(faction)
		_check("%s 可见摊位 = 种类数，旧节点已退出交互" % faction,
			visible.size() == kinds.size(), "visible=%d" % visible.size())
		var reachable: Array[ShopMerchant] = []
		for m in visible:
			if m.shop() != null:
				reachable.append(m)
		_check("%s 可见摊位均挂有效货架且 E 半径可用" % faction,
			reachable.size() == visible.size()
			and visible.all(func(m: ShopMerchant) -> bool: return m.reach() >= 5.0))
	var hidden := 0
	for n in get_tree().get_nodes_in_group("vehicle_shop_site"):
		if n is ShopMerchant and (n as ShopMerchant).has_meta("bug99_legacy_garage"):
			hidden += 1
	_check("老车库不再生成独立实体（并入统一商店车库页签）", hidden == 0)
	_check("helipad_spawn_test 场景仍可加载",
		load("res://games/duckov/tools/helipad_spawn_test.tscn") is PackedScene)
	_check("vehicle_shop_test 场景仍可加载",
		load("res://games/duckov/tools/vehicle_shop_test.tscn") is PackedScene)
	_check("机坪现有数量与阵营门禁未被覆盖",
		HeliPad.pads().size() == 2 and HeliPad.pad_for(FactionDefs.ALLY) != null
		and HeliPad.pad_for(FactionDefs.ENEMY) != null)
	var mirrored := true
	for entry in audit:
		var row := entry as Dictionary
		var faction := str(row.get("faction", ""))
		var other := FactionDefs.ENEMY if faction == FactionDefs.ALLY \
			else FactionDefs.ALLY
		var c := FactionDefs.safe_circle(faction)
		var oc := FactionDefs.safe_circle(other)
		var at := Vector2(float(row.get("x", 0.0)), float(row.get("z", 0.0)))
		var rel := at - Vector2(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
		var own_offset := offsets.get(faction, Vector2.ZERO) as Vector2
		var other_offset := offsets.get(other, Vector2.ZERO) as Vector2
		var own_side := 1.0 if faction == FactionDefs.ALLY else -1.0
		var other_side := -own_side
		var mate := Vector2(float(oc.get("x", 0.0)) - rel.x,
			float(oc.get("z", 0.0)) + rel.y)
		var found := false
		for candidate in audit:
			var d := candidate as Dictionary
			if str(d.get("faction", "")) == other \
					and str(d.get("kind", "")) == str(row.get("kind", "")) \
					and mate.is_equal_approx(Vector2(float(d.get("x", 0.0)),
						float(d.get("z", 0.0)))):
				found = true
				break
		if not found:
			mirrored = false
			print("[bug87-120] 镜像未命中 kind=%s at=%s mate=%s" % [
				str(row.get("kind", "")), str(at), str(mate)])
	_check("两阵相对复活点坐标完全对称", mirrored, "offsets=%s" % str(offsets))


func _same_kinds(rows: Array[Dictionary], audit: Array, faction: String) -> bool:
	var other := ""
	if faction == FactionDefs.ALLY:
		other = FactionDefs.ENEMY
	else:
		other = FactionDefs.ALLY
	var left := {}
	var right := {}
	for row in rows:
		left[str(row.get("kind", ""))] = true
	for entry in audit:
		var d := entry as Dictionary
		if str(d.get("faction", "")) == other:
			right[str(d.get("kind", ""))] = true
	return left.keys() == right.keys()


func _shop_clearances(rows: Array[Dictionary]) -> bool:
	for row in rows:
		var at := Vector2(float(row.get("x", 0.0)), float(row.get("z", 0.0)))
		for pad in HeliPad.pads():
			if at.distance_to(Vector2(pad.global_position.x, pad.global_position.z)) \
					< HeliPad.PAD_RADIUS + 3.0:
				return false
		for lot in ParkingLot.lots():
			for i in lot.slot_count():
				var s := lot.slot_position(i)
				if at.distance_to(Vector2(s.x, s.z)) < ParkingLot.SLOT_L * 0.5 + 2.0:
					return false
	return true


func _visible_merchants(faction: String) -> Array[ShopMerchant]:
	var out: Array[ShopMerchant] = []
	for group in ["shop_site", "vehicle_shop_site"]:
		for n in get_tree().get_nodes_in_group(group):
			var m := n as ShopMerchant
			if m != null and m.visible and m.faction == faction \
					and not m.has_meta("bug99_legacy_garage"):
				out.append(m)
	return out


func _test_e_interact() -> void:
	var player := get_tree().get_first_node_in_group("player") as Player
	_check("主场景玩家可用于 E 交互", player != null)
	if player == null:
		return
	var passed := 0
	for faction in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var merchants := _visible_merchants(faction)
		if merchants.is_empty():
			continue
		var m := merchants[0]
		if TraderPanel.is_open and TraderPanel.current != null:
			TraderPanel.current.close()
		await get_tree().physics_frame
		GmPanel.teleport_to(player, Vector2(m.global_position.x, m.global_position.z))
		await get_tree().physics_frame
		player.global_position.y = m.global_position.y + 0.15
		await get_tree().process_frame
		await get_tree().process_frame
		var near := player.call("_logi_near") as Node3D
		if near == m:
			var down := InputEventKey.new()
			down.pressed = true
			down.keycode = KEY_E
			down.physical_keycode = KEY_E
			Input.parse_input_event(down)
			await get_tree().physics_frame
			await get_tree().physics_frame
			var up := InputEventKey.new()
			up.pressed = false
			up.keycode = KEY_E
			up.physical_keycode = KEY_E
			Input.parse_input_event(up)
			await get_tree().physics_frame
			if TraderPanel.is_open:
				passed += 1
				if TraderPanel.current != null:
					TraderPanel.current.close()
				await get_tree().physics_frame
			else:
				print("[bug87-120] E 交互未开面板 faction=%s player=%s merchant=%s" % [
					faction, str(player.global_position), str(m.global_position)])
		else:
			print("[bug87-120] E 交互附近节点不符 faction=%s near=%s merchant=%s player=%s d=%.2f" % [
				faction, str(near), str(m), str(player.global_position),
				player.global_position.distance_to(m.global_position)])
	if TraderPanel.is_open and TraderPanel.current != null:
		TraderPanel.current.close()
	_check("两阵首个可见摊位均可按 E 打开交易面板", passed == 2,
		"passed=%d" % passed)


func _test_depot_stock() -> void:
	for site_id in ["depot_safe", "depot_safe_o"]:
		_check("%s 12 槽开局均为 cap_of 上限" % site_id, _depot_full(site_id),
			_dump_depot(site_id))
		var crates_ok := true
		for kind in LogiMats.SUPPLY:
			var cs := maxi(LogiMats.crate_size(kind), 1)
			var stock := _svc.stock_of(site_id, kind)
			var box := int(floorf(stock / float(cs) + 0.0001))
			if box * cs != int(stock) or box <= 0:
				crates_ok = false
		_check("%s 四条封箱读数与库存一致" % site_id, crates_ok)
	var supply: Array[String] = ["ammo", "repair", "fuel", "shirt"]
	_check("四条封箱种类覆盖 ammo/repair/fuel/shirt",
		LogiMats.SUPPLY == supply)
	_check("缓存 / 前线仓库沿用同一库容口径",
		is_equal_approx(_svc.stock_of("depot_cache", "ammo"),
			_svc.capacity_of("depot_cache", "ammo")))


func _depot_full(site_id: String) -> bool:
	for kind in LogiMats.KINDS:
		if not is_equal_approx(_svc.stock_of(site_id, kind),
				LogiMats.cap_of(kind, _svc.zone_of(site_id) == LogiSitesV2.ZONE_FRONT)):
			return false
	return LogiMats.KINDS.size() == 12


func _dump_depot(site_id: String) -> String:
	var parts := PackedStringArray()
	for kind in LogiMats.KINDS:
		parts.append("%s=%.0f/%.0f" % [kind, _svc.stock_of(site_id, kind),
			_svc.capacity_of(site_id, kind)])
	return " ".join(parts)


func _test_reset_and_mirror() -> void:
	_svc.gm_fill("depot_safe", "ammo", -100.0)
	_check("复位前制造了可验证的库存变化",
		_svc.stock_of("depot_safe", "ammo") < LogiMats.cap_of("ammo"))
	_svc.reset_all()
	_check("reset_all 后 12 槽仍等于上限", _depot_full("depot_safe"))
	var authority := _svc.net_image({})
	var rows: Dictionary = authority.get("sites", {}) as Dictionary
	_check("权威镜像包含 depot_safe", rows.has("depot_safe"))
	var client := Node.new()
	client.set_script(load("res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"))
	client.set("auto_spawn", false)
	add_child(client)
	var mirror := client as LogiServiceV2
	mirror.register_site("depot_safe", LogiSitesV2.ROLE_DEPOT,
		{"zone": LogiSitesV2.ZONE_SAFE, "faction": FactionDefs.ALLY})
	_check("镜像侧本地开局与权威 12 槽一致",
		_depot_full_for(mirror, "depot_safe"))
	NetService.current = _fake_client_service()
	_check("镜像进程识别为客户端",
		not mirror.is_net_authority() and not mirror.has_authoritative_start())
	mirror.net_apply(authority)
	_check("net_apply 后仍为 cap_of 满仓且返回权威标记",
		_depot_full_for(mirror, "depot_safe") and mirror.has_authoritative_start())
	NetService.current = null
	client.queue_free()
	_check("权威侧 reset_all / 镜像接口未改动基地兵员口径",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"),
			LogiMats.num("scale", "shirt_start", 20.0)))


func _depot_full_for(svc: LogiServiceV2, site_id: String) -> bool:
	for kind in LogiMats.KINDS:
		if not is_equal_approx(svc.stock_of(site_id, kind),
				LogiMats.cap_of(kind, svc.zone_of(site_id) == LogiSitesV2.ZONE_FRONT)):
			return false
	return true


func _fake_client_service() -> NetService:
	var n := NetService.new()
	n.role = NetDefs.Role.CLIENT
	return n


func _test_panel() -> void:
	var player := get_tree().get_first_node_in_group("player") as Player
	_check("面板测试能拿到玩家", player != null)
	if player == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "Bug87PanelLayer"
	var panel := Control.new()
	panel.set_script(load(PANEL_SCRIPT))
	layer.add_child(panel)
	add_child(layer)
	var p := panel as LogiV2Panel
	for site_id in ["depot_safe", "depot_safe_o"]:
		var site := _site_node(site_id)
		p.call("_open", site)
		var title := (p.get("_title") as Label).text
		var status := (p.get("_status") as Label).text
		var team := "蓝队" if site_id == "depot_safe" else "橙队"
		_check("%s 中文标题不暴露内部 ID / 英文分区" % team,
			title == "%s后方仓库 · 安全区" % team
			and not title.contains(site_id) and not title.contains("safe")
			and not status.contains("depot_safe") and not status.contains("分区 safe"),
			"%s ｜ %s" % [title, status])
		_check("%s 满仓状态可读、四条封箱含站内箱数与库存" % team,
			status.contains("已满") and _panel_text(p).contains("箱 /")
			and _panel_crate_rows(p) == 4)
	p.call("close")
	_svc.gm_clear_stock()
	p.call("_open", _site_node("depot_safe"))
	var empty_status := (p.get("_status") as Label).text
	_check("清空后空仓状态可读", empty_status.contains("空仓"), empty_status)
	p.call("close")
	_svc.reset_all()
	_check("面板测试后账本仍恢复满仓", _depot_full("depot_safe"))
	layer.queue_free()


func _site_node(site_id: String) -> Node3D:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		if str(n.get("site_id")) == site_id:
			return n as Node3D
	var n := Node3D.new()
	n.name = site_id
	n.set_meta("site_id", site_id)
	add_child(n)
	return n


func _panel_text(p: LogiV2Panel) -> String:
	var parts := PackedStringArray()
	for n in p.find_children("*", "Label", true, false):
		parts.append((n as Label).text)
	return "\n".join(parts)


func _panel_crate_rows(p: LogiV2Panel) -> int:
	var n := 0
	var text := _panel_text(p)
	for kind in LogiMats.SUPPLY:
		if text.contains("%s · 站内" % LogiMats.kind_name(kind)):
			n += 1
	return n


func _check(what: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-52s %s %s" % [what, "OK " if ok else "BAD", detail])


func _near(a: float, b: float, tol := 0.01) -> bool:
	return absf(a - b) <= tol
