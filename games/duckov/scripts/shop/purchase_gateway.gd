extends RefCounted
## BUG.40 ｜ 购买结算的唯一入口。
##
## 商店物品、载具商人、后勤下单 / 存取都从这里分发到各自的账本服务。
## 联机的 `_srv_shop` / `_srv_logi` 与单机按钮调用同一个函数；客户端的请求
## 不直接改账，只提交意图，由权威侧 `settle_*` 校验商品、物品、库存、钱和目录签名。

static func shop_buy(tree: SceneTree, path_id: int, item_id: String, want: int,
		type_id: int, expect_sig: String, inv: InventoryComponent) -> Dictionary:
	var svc := ShopService.of(tree)
	if svc == null:
		return ShopService.failure("no_service")
	var shop := ShopRegistry.by_path_id(path_id)
	if shop == null:
		return ShopService.failure("no_shop")
	return svc.buy(shop, inv, item_id, maxi(want, 1), type_id, expect_sig)


static func vehicle_buy(tree: SceneTree, shop_path: int, def_id: String,
		who: Node, expect_sig := "") -> Dictionary:
	var vsvc := VehicleShopService.of(tree)
	if vsvc == null:
		return {"ok": false, "bought": 0, "price": 0, "def_id": def_id,
			"pos": Vector3.ZERO, "reason": "no_service",
			"message": "提车服务未就绪，请稍后重试"}
	if shop_path > 0:
		var shop := ShopRegistry.by_path_id(shop_path)
		return vsvc.buy_from_shop(shop, def_id, who, expect_sig)
	return vsvc.buy(def_id, who)


## 后勤交易统一分发。`svc` 必须是当前进程的 LogiServiceV2；纯客户端不应
## 调到这里（客户端只发 `request_logi`）。
static func logi_settle(svc: Node, op_name: String, args: Array,
		inv: Variant, who: String) -> Dictionary:
	if svc == null:
		return {"ok": false, "reason": "no_service",
			"message": "后勤服务未就绪，请稍后重试"}
	var pack: Inventory = null
	if inv is Inventory:
		pack = inv as Inventory
	elif inv is InventoryComponent:
		pack = (inv as InventoryComponent).backpack
	match op_name:
		"submit":
			var got: float = float(svc.call("submit", str(args[0]), str(args[1]),
				float(args[2]), who,
				str(args[3]) if args.size() > 3 else ""))
			return _logi_result(got > 0.0, got, str(args[0]))
		"withdraw":
			var got2: float = float(svc.call("withdraw", str(args[0]), str(args[1]),
				float(args[2]), who,
				str(args[3]) if args.size() > 3 else ""))
			return _logi_result(got2 > 0.0, got2, str(args[0]))
		"store_pack":
			var got3: int = int(svc.call("store_from_pack", pack, str(args[0]),
				str(args[1]), int(args[2]), "panel"))
			return _logi_result(got3 > 0, got3, str(args[0]))
		"load_pack":
			var got4: int = int(svc.call("load_to_pack", pack, str(args[0]),
				str(args[1]), int(args[2]), "panel"))
			return _logi_result(got4 > 0, got4, str(args[0]))
		"enqueue":
			var is_public := bool(args[2]) if args.size() > 2 else false
			var oid: int = int(svc.call("enqueue", str(args[0]), str(args[1]),
				"" if is_public else who))
			return _logi_result(oid > 0, oid, str(args[0]))
		"claim":
			var n: int = int(svc.call("claim_order", int(args[0]), pack, who))
			return _logi_result(n > 0, n,
				str(args[0]) if args.size() > 1 else "")
		"cancel":
			var cancelled: bool = bool(svc.call("cancel_order", int(args[0]), who))
			return _logi_result(cancelled, cancelled, "")
		"make_public":
			var made_public: bool = bool(svc.call("order_make_public", int(args[0]), who))
			return _logi_result(made_public, made_public, "")
		"reserve":
			svc.call("set_reserve", str(args[0]), str(args[1]), float(args[2]))
			return _logi_result(true, true, str(args[0]))
		"auto":
			svc.call("set_auto", bool(args[0]))
			if args.size() > 1:
				svc.call("set_auto_rate", float(args[1]))
			return _logi_result(true, true, "")
		"garrison":
			var restocked: bool = bool(svc.call("garrison_restock", str(args[0])))
			return _logi_result(restocked, restocked, str(args[0]))
		"special":
			var r: Dictionary = svc.call("deliver_special", str(args[0]),
				str(args[1]), float(args[2]), who) as Dictionary
			var out := _logi_result(bool(r.get("ok", false)), r, str(args[0]))
			out["value"] = r
			return out
		"haul":
			var r2: Dictionary = svc.call("haul_boxes", str(args[0]), str(args[1]),
				str(args[2]), int(args[3]), who) as Dictionary
			var out2 := _logi_result(bool(r2.get("ok", false)), r2, str(args[1]))
			out2["value"] = r2
			return out2
	return {"ok": false, "reason": "bad_op",
		"message": "这笔后勤请求无法处理，请重试"}


static func _logi_result(ok: bool, value: Variant, site: String) -> Dictionary:
	return {"ok": ok, "value": value, "site": site,
		"reason": "" if ok else "rejected",
		"message": "" if ok else "后勤请求未通过校验，请检查库存和队列后重试"}
