extends Node
## BUG.40 ｜ 联机购买 no_item 的离线数据门禁。
##
## 不依赖网络：验证服务器导出的商品目录、客户端镜像、统一购买入口、
## 旧目录签名和可读错误。真实双进程目录同步 / 并发 / 重连在 `mp_smoke`。
##
## godot --headless --path <repo> res://games/duckov/tools/bug40_shop_catalog_gate.tscn

const PurchaseGatewayX := preload("res://games/duckov/scripts/shop/purchase_gateway.gd")

var _asserts := 0
var _fails := 0
var _server_svc: ShopService = null
var _client_svc: ShopService = null
var _inv: InventoryComponent = null
var _inv2: InventoryComponent = null
var _vehicle_svc: VehicleShopService = null
var _logi_svc: LogiServiceV2 = null


func _ready() -> void:
	ItemRegistry.ensure_loaded()
	_server_svc = ShopService.new()
	_server_svc.name = "ServerShopService"
	add_child(_server_svc)
	_client_svc = ShopService.new()
	_client_svc.name = "ClientShopService"
	add_child(_client_svc)
	_inv = InventoryComponent.new()
	_inv.name = "Bug40Inventory"
	add_child(_inv)
	_inv2 = InventoryComponent.new()
	_inv2.name = "Bug40Inventory2"
	add_child(_inv2)
	_vehicle_svc = VehicleShopService.new()
	_vehicle_svc.name = "VehicleShopService"
	VehicleShopService.save_enabled = false
	add_child(_vehicle_svc)
	_logi_svc = LogiServiceV2.new()
	_logi_svc.name = "LogiServiceV2"
	_logi_svc.auto_spawn = false
	add_child(_logi_svc)
	await get_tree().process_frame
	await get_tree().process_frame
	_test_real_catalog()
	_test_client_mirror()
	_test_path_drift_catalog()
	_test_missing_catalog_fallback()
	_test_catalog_row_absence()
	_test_empty_catalog_shelf_fallback()
	_test_degenerate_catalog()
	_test_export_repairs_missing_state()
	_test_zero_entry_terminal_prompt()
	_test_reasons()
	_test_stale_and_unknown()
	_test_last_one_race()
	_test_vehicle_catalog_gate()
	_test_logi_gateway()
	print("[bug40-gate] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_real_catalog() -> void:
	var catalog := _server_svc.export_authoritative_catalog()
	var shops: Dictionary = catalog.get("shops", {}) as Dictionary
	var items: Dictionary = catalog.get("items", {}) as Dictionary
	_check("权威目录覆盖全部商店", shops.size() == ShopRegistry.all().size(),
		"%d / %d" % [shops.size(), ShopRegistry.all().size()])
	_check("权威目录带物品展示字段", items.size() > 0, "%d 件" % items.size())
	_check("物品表正常时目录不标退化", not bool(catalog.get("degraded", true)),
		str(catalog.get("degraded", "missing")))
	_check("目录签名与商店表一致",
		str(catalog.get("sig", "")) == ShopRegistry.signature(), str(catalog.get("sig", "")))
	var missing := 0
	for raw in items.values():
		var row := raw as Dictionary
		if str(row.get("name", "")) == "" or int(row.get("value", 0)) <= 0 \
				or float(row.get("price_factor", 0.0)) <= 0.0:
			missing += 1
	_check("目录每行都有名称 / 价格 / 系数", missing == 0, "%d 行缺字段" % missing)


func _test_client_mirror() -> void:
	var catalog := _server_svc.export_authoritative_catalog()
	_client_svc.apply_authoritative_catalog(catalog)
	_check("客户端已标记收到权威目录", _client_svc.catalog_received)
	_check("客户端签名与服务器一致",
		_client_svc.authoritative_sig == _server_svc._server_catalog_sig,
		"%s / %s" % [_client_svc.authoritative_sig, _server_svc._server_catalog_sig])
	var shop := _pick_shop()
	if shop == null:
		_check("找到有货商店", false)
		return
	var rows := _client_svc.visible_entries(shop)
	_check("客户端货架来自服务器目录", not rows.is_empty(), "%d 行" % rows.size())
	if rows.is_empty():
		return
	var e := rows[0]
	var row := _client_svc._authoritative_row(shop.path_id, e.item_id)
	_check("客户端目录行有服务器展示名", str(row.get("name", "")) != "",
		str(row.get("name", "")))
	# 反向证明：本地注入一份“已售罄”的错误状态，权威目录仍是真源。
	_client_svc._state[shop.path_id] = {e.item_id: {"stock": 0, "show": false}}
	_check("本地注回售罄不覆盖权威目录",
		_client_svc.stock_of(shop.path_id, e.item_id) > 0,
		"stock=%d" % _client_svc.stock_of(shop.path_id, e.item_id))
	_client_svc.apply_authoritative_stock(shop.path_id, e.item_id, 0)
	_check("购买回执库存可更新目录镜像",
		_client_svc.stock_of(shop.path_id, e.item_id) == 0
		and not _client_svc.is_shown(shop.path_id, e.item_id),
		"stock=%d" % _client_svc.stock_of(shop.path_id, e.item_id))


## 主客端商店表版本不同：服务器目录里的 path 全变了，merchant_id 没变。
## 客户端仍要能画出货架，并拿服务器 path 去结算。
func _test_path_drift_catalog() -> void:
	var svc := ShopService.new()
	svc.name = "DriftClientShopService"
	add_child(svc)
	svc.refresh_all()
	var shop := _pick_visible_shop(svc)
	if shop == null:
		_check("path 漂移用例找到本地有货商店", false)
		return
	var before_counts: Dictionary = {}
	for s in ShopRegistry.all():
		if s != null:
			before_counts[s.path_id] = svc.visible_entries(s).size()
	var catalog := _server_svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	var moved: Dictionary = {}
	for key in shops.keys():
		var row := (shops[key] as Dictionary).duplicate(true)
		var old_path := int(row.get("path_id", key))
		var server_path := old_path + 100000
		row["path_id"] = server_path
		moved[str(server_path)] = row
	catalog["shops"] = moved
	svc.apply_authoritative_catalog(catalog)
	var rows := svc.visible_entries(shop)
	_check("path 全漂移后货架仍不空", not rows.is_empty(), "%d 行" % rows.size())
	var lost: Array[String] = []
	var alive := 0
	for s in ShopRegistry.all():
		if s == null:
			continue
		var before := int(before_counts.get(s.path_id, 0))
		var after := svc.visible_entries(s).size()
		if before > 0:
			alive += 1
			if after <= 0:
				lost.append("%s(%d)" % [s.merchant_id, s.path_id])
	_check("path 全漂移后有货商人全部恢复", lost.is_empty(),
		"%d 家 / 丢失 %s" % [alive, str(lost)])
	var server_path := svc.authoritative_path_for(shop.path_id)
	_check("本地 path 映射到服务器 path", server_path == shop.path_id + 100000,
		"%d → %d" % [shop.path_id, server_path])
	if rows.is_empty():
		return
	var e := rows[0]
	var auth_row := svc._authoritative_row(server_path, e.item_id)
	_check("漂移后库存读服务器目录", int(auth_row.get("stock", 0)) > 0
		and svc.stock_of(shop.path_id, e.item_id) == int(auth_row.get("stock", 0)),
		"stock=%d" % svc.stock_of(shop.path_id, e.item_id))
	svc.apply_authoritative_stock(server_path, e.item_id,
		maxi(int(auth_row.get("stock", 1)) - 1, 0))
	var after := svc._authoritative_row(server_path, e.item_id)
	_check("漂移后回执库存写回服务器目录行",
		int(after.get("stock", -1)) == maxi(int(auth_row.get("stock", 1)) - 1, 0),
		"stock=%d" % int(after.get("stock", -1)))
	var local_rows: Dictionary = svc._state.get(shop.path_id, {}) as Dictionary
	var local_row: Dictionary = local_rows.get(e.item_id, {}) as Dictionary
	_check("购买回执同步本地兜底库存",
		int(local_row.get("stock", -1)) == maxi(int(auth_row.get("stock", 1)) - 1, 0),
		"local_stock=%d" % int(local_row.get("stock", -1)))


## BUG.40 新触发条件：权威侧物品表加载失败时，目录是「33 店 / 0 行 /
## 0 件」但每家都带 has_entries=true。旧逻辑把它坐实成全店售罄，实机里
## 56 个有货商人一起显示「暂无货」。退化目录必须只认签名、不认货架。
func _test_degenerate_catalog() -> void:
	var svc := ShopService.new()
	svc.name = "DegenerateClientShopService"
	add_child(svc)
	svc.refresh_all()
	var shop := _pick_visible_shop(svc)
	if shop == null:
		_check("退化目录用例找到本地有货商店", false)
		return
	var before := svc.visible_entries(shop).size()
	var catalog := _server_svc.export_authoritative_catalog()
	catalog["items"] = {}
	catalog["degraded"] = true
	catalog["degraded_reason"] = "item_registry_empty"
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	for key in shops.keys():
		var row: Dictionary = (shops[key] as Dictionary).duplicate(true)
		row["rows"] = {}
		row["has_entries"] = true
		shops[key] = row
	catalog["shops"] = shops
	svc.apply_authoritative_catalog(catalog)
	_check("退化目录被显式标记", svc.catalog_degraded, str(svc.catalog_degraded))
	_check("退化目录不进客户端货架镜像", svc.authoritative_rows.is_empty(),
		"%d 家" % svc.authoritative_rows.size())
	_check("退化目录仍认签名（购买可校验）",
		svc.authoritative_sig == str(catalog.get("sig", "")), svc.authoritative_sig)
	_check("退化目录不让有货商人变成暂无货",
		svc.visible_entries(shop).size() == before,
		"%d → %d 行" % [before, svc.visible_entries(shop).size()])
	_check("退化目录回退后库存可读",
		not svc.visible_entries(shop).is_empty()
			and svc.stock_of(shop.path_id, svc.visible_entries(shop)[0].item_id) > 0,
		"path=%d" % shop.path_id)
	# 老服务端没有 degraded 字段，也要靠「零行 + 本地有商品」兜底判退化。
	var legacy := catalog.duplicate(true)
	legacy.erase("degraded")
	legacy.erase("degraded_reason")
	var svc2 := ShopService.new()
	svc2.name = "LegacyDegenerateClientShopService"
	add_child(svc2)
	svc2.refresh_all()
	svc2.apply_authoritative_catalog(legacy)
	_check("旧服务端零行目录也判退化", svc2.catalog_degraded,
		str(svc2.catalog_degraded))
	_check("旧服务端零行目录不误判售罄",
		svc2.visible_entries(shop).size() == before,
		"%d → %d 行" % [before, svc2.visible_entries(shop).size()])
	# 正常目录必须能把退化状态清掉，防止一次坏目录永久污染客户端。
	svc.apply_authoritative_catalog(_server_svc.export_authoritative_catalog())
	_check("健康目录清除退化标记", not svc.catalog_degraded,
		str(svc.catalog_degraded))
	_check("健康目录恢复权威货架", not svc.authoritative_rows.is_empty(),
		"%d 家" % svc.authoritative_rows.size())


## 服务器目录整家缺项时，不能再把本地货架清空；否则玩家看到场面就是“全暂无货”。
func _test_missing_catalog_fallback() -> void:
	var svc := ShopService.new()
	svc.name = "FallbackClientShopService"
	add_child(svc)
	svc.refresh_all()
	var shop := _pick_visible_shop(svc)
	if shop == null:
		_check("目录缺项用例找到本地有货商店", false)
		return
	var catalog := _server_svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	for key in shops.keys():
		var row := shops[key] as Dictionary
		if str(row.get("merchant_id", "")) == shop.merchant_id:
			shops.erase(key)
	catalog["shops"] = shops
	svc.apply_authoritative_catalog(catalog)
	var rows := svc.visible_entries(shop)
	_check("目录缺整家店时回退本地货架", not rows.is_empty(), "%d 行" % rows.size())
	_check("目录缺项时购买 path 保持本地可识别",
		svc.authoritative_path_for(shop.path_id) == shop.path_id,
		"%d" % svc.authoritative_path_for(shop.path_id))
	if rows.is_empty():
		return
	_check("目录缺项时库存仍读本地兜底",
		svc.stock_of(shop.path_id, rows[0].item_id) > 0,
		"stock=%d" % svc.stock_of(shop.path_id, rows[0].item_id))


## 整家店在目录里时，缺的单行必须保持缺货，不能被本地 _state 重新复活。
func _test_catalog_row_absence() -> void:
	var svc := ShopService.new()
	svc.name = "RowAbsentClientShopService"
	add_child(svc)
	svc.refresh_all()
	var shop := _pick_visible_shop(svc)
	if shop == null:
		_check("目录缺单行用例找到本地有货商店", false)
		return
	var local_rows := svc.visible_entries(shop)
	var item_id := local_rows[0].item_id
	var catalog := _server_svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	var key := str(shop.path_id)
	var shop_row: Dictionary = (shops.get(key, {}) as Dictionary).duplicate(true)
	var server_rows: Dictionary = (shop_row.get("rows", {}) as Dictionary).duplicate(true)
	server_rows.erase(item_id)
	shop_row["rows"] = server_rows
	shops[key] = shop_row
	catalog["shops"] = shops
	svc.apply_authoritative_catalog(catalog)
	_check("目录在售行缺失时不复活本地库存",
		svc.stock_of(shop.path_id, item_id) == 0
		and not svc.is_shown(shop.path_id, item_id),
		"stock=%d" % svc.stock_of(shop.path_id, item_id))
	var still_listed := false
	for e in svc.visible_entries(shop):
		if e.item_id == item_id:
			still_listed = true
			break
	_check("目录在售行缺失时 UI 不画该行", not still_listed, item_id)


## 旧客服端目录可能只发 `rows: {}`，同时本地状态又被清空；有真实商品的
## 商店必须重建本地货架，天然空店（Albert）仍保持空。
func _test_empty_catalog_shelf_fallback() -> void:
	var svc := ShopService.new()
	svc.name = "EmptyShelfClientShopService"
	add_child(svc)
	svc.refresh_all()
	var mud := ShopRegistry.by_path_id(96435)
	if mud == null:
		_check("空状态用例找到泥巴商店", false)
		return
	var catalog := _server_svc.export_authoritative_catalog()
	var shops: Dictionary = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	var mud_key := str(mud.path_id)
	var mud_row: Dictionary = (shops.get(mud_key, {}) as Dictionary).duplicate(true)
	mud_row["rows"] = {}
	mud_row.erase("has_entries")
	shops[mud_key] = mud_row
	catalog["shops"] = shops
	svc._state.clear()
	_check("本地状态丢失且无目录时也能按商店表自愈",
		not svc.visible_entries(mud).is_empty(),
		"%d 行" % svc.visible_entries(mud).size())
	svc.apply_authoritative_catalog(catalog)
	var mud_rows := svc.visible_entries(mud)
	_check("目录状态为空 + 本地状态被清空时重建泥巴货架",
		not mud_rows.is_empty(), "%d 行" % mud_rows.size())
	_check("重建后泥巴库存可读",
		not mud_rows.is_empty() and svc.stock_of(mud.path_id, mud_rows[0].item_id) > 0,
		"stock=%d" % (0 if mud_rows.is_empty()
			else svc.stock_of(mud.path_id, mud_rows[0].item_id)))
	mud_row["has_entries"] = true
	var sold_out_catalog := catalog.duplicate(true)
	(sold_out_catalog["shops"] as Dictionary)[mud_key] = mud_row
	svc.apply_authoritative_catalog(sold_out_catalog)
	_check("新目录明确无在售时泥巴保持空架",
		svc.visible_entries(mud).is_empty(),
		"%d 行" % svc.visible_entries(mud).size())
	var albert := ShopRegistry.by_path_id(4143)
	if albert != null:
		_check("天然空店 Albert 仍保持空架",
			svc.visible_entries(albert).is_empty(),
			"%d 行" % svc.visible_entries(albert).size())


## 服务器自己的状态表被清空时，导出的泥巴目录也不能是空 rows。
func _test_export_repairs_missing_state() -> void:
	var svc := ShopService.new()
	svc.name = "RepairingServerShopService"
	add_child(svc)
	svc.refresh_all()
	var mud := ShopRegistry.by_path_id(96435)
	if mud == null:
		_check("导出自愈用例找到泥巴商店", false)
		return
	svc._state.clear()
	var catalog := svc.export_authoritative_catalog()
	var shops: Dictionary = catalog.get("shops", {}) as Dictionary
	var mud_row := shops.get(str(mud.path_id), {}) as Dictionary
	_check("服务器导出前重建缺失的泥巴状态",
		not (mud_row.get("rows", {}) as Dictionary).is_empty(),
		"%d 行" % (mud_row.get("rows", {}) as Dictionary).size())
	_check("自愈后的目录声明该店有商品",
			bool(mud_row.get("has_entries", false)), str(mud_row.get("has_entries", false)))


func _test_zero_entry_terminal_prompt() -> void:
	var terminal := ShopMerchant.new()
	terminal.path_id = 55747
	terminal.merchant_id = "Merchant_MingChao"
	var prompt := terminal.logi_prompt()
	_check("空货架终端不显示“暂无货”", not prompt.contains("暂无货"), prompt)
	_check("空货架终端仍能识别名称", prompt.contains("材料领取终端"), prompt)
	terminal.free()


func _test_reasons() -> void:
	var no_item := ShopService.reason_text("no_item")
	_check("no_item 有中文可读提示", no_item.contains("无法购买")
		and no_item.contains("联系管理员"), no_item)
	_check("玩家提示不含内部标识 no_item", not no_item.contains("no_item"), no_item)
	var stale := ShopService.reason_text("catalog_stale")
	_check("旧目录有中文重取提示", stale.contains("商品目录已更新")
		and not stale.contains("catalog_stale"), stale)
	var timeout := ShopService.reason_text("timeout")
	_check("超时有中文提示且不泄露 reason", timeout.contains("超时")
		and not timeout.contains("timeout"), timeout)


func _test_stale_and_unknown() -> void:
	var shop := _pick_shop()
	if shop == null or _server_svc.visible_entries(shop).is_empty():
		_check("旧目录用例有货", false)
		return
	var e := _server_svc.visible_entries(shop)[0]
	_inv.money = 100000
	var money0 := _inv.money
	var stock0 := _server_svc.stock_of(shop.path_id, e.item_id)
	var stale := PurchaseGatewayX.shop_buy(get_tree(), shop.path_id, e.item_id, 1,
		e.type_id, "bug40_stale_sig", _inv)
	_check("旧目录签名被服务器拒绝",
		str(stale.get("reason", "")) == "catalog_stale", str(stale))
	_check("旧目录失败不扣钱不扣库存",
		_inv.money == money0 and _server_svc.stock_of(shop.path_id, e.item_id) == stock0,
		"%d / %d" % [_inv.money, _server_svc.stock_of(shop.path_id, e.item_id)])
	var ok := PurchaseGatewayX.shop_buy(get_tree(), shop.path_id, e.item_id, 1,
		e.type_id, _server_svc._server_catalog_sig, _inv)
	_check("统一入口合法购买成功", bool(ok.get("ok", false)), str(ok))
	if bool(ok.get("ok", false)):
		_check("合法购买只发 1 次",
			_inv.backpack.count_of_id(e.item_id) >= int(ok.get("bought", 0)),
			"bought=%d" % int(ok.get("bought", 0)))
		_check("合法购买扣款一次",
			_inv.money == money0 - int(ok.get("price", 0)),
			"%d → %d" % [money0, _inv.money])
	var bad := PurchaseGatewayX.shop_buy(get_tree(), shop.path_id,
		"bug40_missing_item", 1, 0, _server_svc._server_catalog_sig, _inv)
	_check("未知商品内部 reason 仍可定位",
		str(bad.get("reason", "")) == "not_selling", str(bad))
	_check("未知商品玩家提示可读且不含内部码",
		str(bad.get("message", "")) != "" and not str(bad.get("message", "")).contains("no_item"),
		str(bad.get("message", "")))


## 两个请求抢最后 1 件：服务器顺序裁决只能成交一次，库存归零，物品总数 1。
func _test_last_one_race() -> void:
	var shop := _pick_shop()
	if shop == null:
		return
	var rows := _server_svc.visible_entries(shop)
	if rows.is_empty():
		return
	var e := rows[0]
	_server_svc._set_stock(shop.path_id, e.item_id, 1)
	_inv.money = 100000
	_inv2.money = 100000
	var m1 := _inv.money
	var m2 := _inv2.money
	var n1 := _inv.backpack.count_of_id(e.item_id)
	var n2 := _inv2.backpack.count_of_id(e.item_id)
	var a := PurchaseGatewayX.shop_buy(get_tree(), shop.path_id, e.item_id, 1,
		e.type_id, _server_svc._server_catalog_sig, _inv)
	var b := PurchaseGatewayX.shop_buy(get_tree(), shop.path_id, e.item_id, 1,
		e.type_id, _server_svc._server_catalog_sig, _inv2)
	var oks := int(bool(a.get("ok", false))) + int(bool(b.get("ok", false)))
	_check("最后 1 件并发购买只成交一次", oks == 1, "%s / %s" % [str(a), str(b)])
	_check("并发后库存归零", _server_svc.stock_of(shop.path_id, e.item_id) == 0,
		"%d" % _server_svc.stock_of(shop.path_id, e.item_id))
	_check("并发后总发放 1 件",
		_inv.backpack.count_of_id(e.item_id) + _inv2.backpack.count_of_id(e.item_id)
		- n1 - n2 == 1,
		"delta=%d" % (_inv.backpack.count_of_id(e.item_id)
			+ _inv2.backpack.count_of_id(e.item_id) - n1 - n2))
	_check("并发后只扣一份钱",
		(m1 - _inv.money) + (m2 - _inv2.money) == int(a.get("price", 0)) + int(b.get("price", 0))
		and (m1 - _inv.money) + (m2 - _inv2.money) > 0,
		"%d / %d" % [m1 - _inv.money, m2 - _inv2.money])


func _test_vehicle_catalog_gate() -> void:
	var vshop := ShopRegistry.by_path_id(VehicleShopService.VEHICLE_SHOP_PATH)
	if vshop == null:
		_check("找到载具货架", false)
		return
	var res := PurchaseGatewayX.vehicle_buy(get_tree(), vshop.path_id,
		"vehicle_sedan", null, "bug40_stale_sig")
	_check("载具旧目录签名被拒绝",
		str(res.get("reason", "")) == "catalog_stale", str(res))
	_check("载具旧目录提示不含 catalog_stale",
		not str(res.get("message", "")).contains("catalog_stale"), str(res.get("message", "")))


func _test_logi_gateway() -> void:
	var res := PurchaseGatewayX.logi_settle(_logi_svc, "bad_op", [], null, "")
	_check("后勤统一入口拒绝坏操作并可读",
		not bool(res.get("ok", true)) and str(res.get("reason", "")) == "bad_op"
		and str(res.get("message", "")) != "", str(res))
	_check("后勤坏操作不外泄内部码",
		not str(res.get("message", "")).contains("bad_op"), str(res.get("message", "")))


func _pick_shop() -> ShopData:
	for shop in ShopRegistry.all():
		if shop != null and not _server_svc.visible_entries(shop).is_empty():
			return shop
	return null


func _pick_visible_shop(svc: ShopService) -> ShopData:
	for shop in ShopRegistry.all():
		if shop != null and not svc.visible_entries(shop).is_empty():
			return shop
	return null


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug40-gate] %s %s ｜ %s" % ["PASS" if ok else "FAIL", title, detail])
