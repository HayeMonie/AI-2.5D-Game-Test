extends Node
## BUG.2 商店数据门禁 + 购买失败守恒回归。
##
## 真表必须 0 条空 id / 未知 id / 同店重复 / 缺价；再用一张合成坏表
## 反向证明门禁真的会红，并验证 `buy()` 的 `no_item` / `not_selling`
## 分支不动钱、不动库存。

var _checks := 0
var _fails := 0
var _svc: ShopService = null
var _inv: InventoryComponent = null


func _ready() -> void:
	ItemRegistry.ensure_loaded()
	var svc_node := ShopService.new()
	svc_node.name = "ShopService"
	add_child(svc_node)
	_svc = svc_node
	var inv_node := InventoryComponent.new()
	inv_node.name = "TestInventory"
	add_child(inv_node)
	_inv = inv_node
	await get_tree().process_frame
	_test_real_table()
	_test_bad_table()
	await _test_buy_reasons()
	print("[shop-gate] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_real_table() -> void:
	var problems := ShopRegistry.validate()
	_check("真表 0 条门禁问题", problems.is_empty(), str(problems.slice(0, 8)))
	var entries := 0
	var empty := 0
	for shop in ShopRegistry.all():
		entries += shop.entries.size()
		for e in shop.entries:
			if e != null and e.item_id == "":
				empty += 1
	_check("真表无空 item_id", empty == 0, "%d 空 / %d 行" % [empty, entries])
	_check("真表签名可复现", ShopRegistry.signature() != ""
		and ShopRegistry.signature() == ShopRegistry.signature(),
		ShopRegistry.signature())


func _valid_item() -> ItemData:
	for d in ItemRegistry.items():
		if d != null and not d.sticky:
			return d
	return null


func _entry(item_id: String, type_id: int, stock: int, price: float) -> ShopEntryData:
	var e := ShopEntryData.new()
	e.item_id = item_id
	e.type_id = type_id
	e.max_stock = stock
	e.price_factor = price
	return e


func _bad_shop(item: ItemData) -> ShopData:
	var s := ShopData.new()
	s.path_id = 999999
	s.merchant_id = "GateTest"
	s.entries.append(_entry(item.id, 900001, 1, 1.0))
	var empty := ShopEntryData.new()
	empty.type_id = 900002
	s.entries.append(empty)
	s.entries.append(_entry("no_such_item_bug2", 900003, 1, 1.0))
	s.entries.append(_entry(item.id, 900001, 1, 1.0))
	s.entries.append(_entry(item.id, 900004, 1, 0.0))
	var v := VehicleShopEntryData.new()
	v.vehicle_id = ""
	v.price = 0
	s.vehicle_entries.append(v)
	var v2 := VehicleShopEntryData.new()
	v2.vehicle_id = "vehicle_sedan"
	v2.price = 0
	s.vehicle_entries.append(v2)
	return s


func _test_bad_table() -> void:
	var item := _valid_item()
	if item == null:
		_check("物品表有可用物品", false)
		return
	var s := _bad_shop(item)
	var errs := ShopRegistry.validate_one(s)
	var joined := "\n".join(errs)
	_check("空 item_id 被门禁抓到", joined.contains("item_id 为空"), joined)
	_check("未知 item_id 被门禁抓到", joined.contains("未知"), joined)
	_check("同店重复 item_id 被门禁抓到", joined.contains("item_id 重复"), joined)
	_check("价格缺失被门禁抓到", joined.contains("price_factor 缺失"), joined)
	_check("载具空 id / 缺价同样被抓到",
		joined.contains("vehicle_id 为空") and joined.contains("价格缺失"), joined)
	_check("TypeID 回退能找到同一行",
		s.entry_for_type(900001) != null
		and s.entry_for_type(900001).item_id == item.id, "")


func _test_buy_reasons() -> void:
	var item := _valid_item()
	var shop := _bad_shop(item)
	_svc._fill_full(shop)
	_inv.money = 100000
	var money0 := _inv.money
	var stock0 := _svc.stock_of(shop.path_id, item.id)
	var res := _svc.buy(shop, _inv, "no_such_item_bug2", 1)
	_check("未知 id 返回 no_item",
		not bool(res.get("ok", false)) and str(res.get("reason", "")) == "no_item",
		str(res))
	_check("no_item 不扣钱", _inv.money == money0,
		"%d → %d" % [money0, _inv.money])
	_check("no_item 不扣库存", _svc.stock_of(shop.path_id, item.id) == stock0,
		"%d → %d" % [stock0, _svc.stock_of(shop.path_id, item.id)])
	var miss := _svc.buy(shop, _inv, "definitely_not_in_shop", 1)
	_check("不在本店返回 not_selling",
		not bool(miss.get("ok", false))
		and str(miss.get("reason", "")) == "not_selling", str(miss))
	_check("not_selling 不扣钱 / 不扣库存",
		_inv.money == money0 and _svc.stock_of(shop.path_id, item.id) == stock0,
		"%d / %d" % [_inv.money, _svc.stock_of(shop.path_id, item.id)])
	var ok := _svc.buy(shop, _inv, "stale_client_id", 1, 900001)
	_check("客户端 id 漂移时按 TypeID 成交", bool(ok.get("ok", false)), str(ok))
	await get_tree().process_frame


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[shop-gate] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
