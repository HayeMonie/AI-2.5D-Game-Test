class_name ShopService
extends Node
## 商店运行时账本（SYS.4 · S-18 / S-19）。
##
## 挂在主场景里的一个纯 Node，和 `LogiService` 一个路子：数据（哪家店卖什么、
## 什么价）在 `ShopRegistry` 读资源，状态（这一家现在还剩几件、哪一行这轮没摇中、
## 哪些任务解锁过）只活在这里，**不写回资源**——重开一局就是新的货架。
##
## 为什么状态不入资源：本体 `StockShop` 的库存是存档级的，而我们这一版没有
## 存档；写回 .tres 会让"上一次跑冒烟刷掉的库存"变成下一次的资源基线。

## BUG-235：统一商人聚合与类别过滤的新引用一律 preload（C1：不新增 class_name）
const ShopRegistryScript := preload("res://games/duckov/scripts/shop/shop_registry.gd")
const ItemDefsScript := preload("res://games/duckov/scripts/item_defs.gd")
const ItemRegistryScript := preload("res://games/duckov/scripts/item_registry.gd")

const GROUP := "shop_service"

## path_id -> { item_id -> {"stock": int, "show": bool} }
var _state: Dictionary = {}
## 被任务奖励 `UnlockStockItem` 打开过的货架（path_id -> true）
var _unlocked: Dictionary = {}
var _ready_done := false
## 联机客户端拿到的**权威货架快照**。非空时，可见行 / 库存 / 报价都以它为准；
## 本地 ShopRegistry 只作为单机与主机自己的表。键是 path_id（int 或 String 均可）。
var authoritative_rows: Dictionary = {}
## 快照里的物品行：item_id -> 展示与结算所需字段。客户端 UI 只读这份，
## 避免本地 ItemRegistry 版本漂移时把服务器真实在售的商品画成缺货 / 空行。
var authoritative_items: Dictionary = {}
## 本地 path_id -> 服务器目录 path_id。主客端商店表版本漂移时，按
## merchant_id 对齐到服务器上同一家商人的货架；没有漂移时就是原值。
var _catalog_path_by_local: Dictionary = {}
var _catalog_missing_logged: Dictionary = {}
var _local_state_repaired: Dictionary = {}
var authoritative_sig := ""
var catalog_received := false
## BUG.40 新触发条件：权威侧物品表没加载出来时，目录会是「33 家店 /
## 0 件商品 / 0 行」，且带 has_entries 标记。若当成真实售罄套到客户端，
## 所有有货商人会一起显示「暂无货」。这类目录只认签名、不认货架。
var catalog_degraded := false
## 权威侧自己最近一次对外发布的商品表签名；客户端请求带旧签名时拒单并让 UI 重取。
var _server_catalog_sig := ""
## 模块件注入是改共享 ShopData 资源的操作；同一进程多个商店服务（自检 /
## 截图工具）不能各注一遍，否则货架会出现同 id 重复行。
static var _modular_injected: Dictionary = {}


func _ready() -> void:
	add_to_group(GROUP)
	# BUG.2：空 id / 未知 id / 同店重复 / 价格缺失在启动时直接报出来。
	# 不阻塞开局，但会进引擎错误日志与 CI 门禁（tools/shop_data_gate.tscn）。
	var problems := ShopRegistry.validate()
	if problems.is_empty():
		print("[shop] 数据门禁通过：path=%d 签名=%s" % [
			ShopRegistry.all().size(), ShopRegistry.signature()])
	else:
		push_error("[shop] 数据门禁失败 %d 条：\n%s" % [
			problems.size(), "\n".join(problems.slice(0, 20))])
	_inject_modular_parts()
	refresh_all()
	_ready_done = true


## 模块化枪械件挂到武器商人的货架上。
## 稀缺件（品质 4：消音器 / 精密托 / 弹鼓 / 4 倍镜）不上架，只能搜刮或从
## Boss 身上拿；其余按品质定价，库存 2~4 件。运行时注入，不改 450 KB 的
## shop_db.tres 本体，重开一局就是新的货架。
const MODULAR_MERCHANT := "Merchant_Weapon"


func _inject_modular_parts() -> void:
	ItemRegistry.ensure_loaded()
	for shop in ShopRegistry.all():
		if shop == null or shop.merchant_id != MODULAR_MERCHANT:
			continue
		if _modular_injected.has(shop.path_id):
			continue
		var have := {}
		for e in shop.entries:
			if e != null:
				have[e.item_id] = true
		var added := 0
		for item in ItemRegistry.items_by_category(ItemDefs.Category.ACCESSORY):
			var d := item as ItemData
			if d == null or d.attachment == null:
				continue
			var att := d.attachment
			if att.node_id == "" or int(d.quality) >= 4:
				continue
			if have.has(d.id):
				continue
			var entry := ShopEntryData.new()
			entry.item_id = d.id
			entry.zh = d.display_name
			entry.max_stock = 4 if int(d.quality) <= 1 else (
				3 if int(d.quality) == 2 else 2)
			entry.price_factor = 1.15
			entry.possibility = 1.0
			entry.force_unlock = true
			shop.entries.append(entry)
			# ItemRegistry 里可能有同 id 的多份资源（导出 / 生成重复）；本店
			# 只允许一行，所以注入后立刻记入去重集合。
			have[d.id] = true
			added += 1
		if added > 0:
			print("[shop] 武器商人上架模块件 %d 条" % added)
		_modular_injected[shop.path_id] = true


## 场景里那一个商店服务；没有就返回 null（工具脚本常常不挂主场景）。
static func of(tree: SceneTree) -> ShopService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as ShopService
		if s != null:
			return s
	return null


# ---------------------------------------------------------------- 货架

## 开局刷一次：本体 `refresh_stock_on_start` 为真的店按 `possibility` 摇一轮，
## 其余店默认"全在架上、库存拉满"（本体 `Entry` 的默认值）。
func refresh_all() -> void:
	for shop in ShopRegistry.all():
		if shop == null:
			continue
		if shop.refresh_stock_on_start:
			refresh(shop.path_id)
		else:
			_fill_full(shop)


func refresh(path_id: int) -> void:
	var shop := ShopRegistry.by_path_id(path_id)
	if shop == null:
		return
	var rows := {}
	for e in shop.entries:
		if e == null or e.item_id == "":
			continue
		var show := ShopDefs.roll_show(e)
		rows[e.item_id] = {
			"stock": e.max_stock if show else 0,
			"show": show,
		}
	_state[path_id] = rows


func _fill_full(shop: ShopData) -> void:
	var rows := {}
	for e in shop.entries:
		if e == null or e.item_id == "":
			continue
		rows[e.item_id] = {"stock": e.max_stock, "show": true}
	_state[shop.path_id] = rows


## 目录已同步且可用时才以服务器货架为准；退化目录只保留签名，
## 读货架一律走本地表，避免「0 行目录」把在售商品画成售罄。
func _catalog_authoritative() -> bool:
	return catalog_received and not catalog_degraded


func stock_of(path_id: int, item_id: String) -> int:
	if _catalog_authoritative():
		var auth_shop := _authoritative_shop(path_id)
		if not auth_shop.is_empty() and auth_shop.has("rows"):
			if _catalog_shelf_missing(auth_shop, path_id):
				_ensure_local_state(path_id)
			else:
				var auth_rows: Dictionary = auth_shop.get("rows", {}) as Dictionary
				var auth_row: Variant = auth_rows.get(item_id)
				if auth_row is Dictionary:
					return int((auth_row as Dictionary).get("stock", 0))
				return 0
	_ensure_local_state(path_id)
	var rows: Dictionary = _state.get(path_id, {}) as Dictionary
	var row: Dictionary = rows.get(item_id, {}) as Dictionary
	return int(row.get("stock", 0))


func is_shown(path_id: int, item_id: String) -> bool:
	if _catalog_authoritative():
		var auth_shop := _authoritative_shop(path_id)
		if not auth_shop.is_empty() and auth_shop.has("rows"):
			if _catalog_shelf_missing(auth_shop, path_id):
				_ensure_local_state(path_id)
			else:
				var auth_rows: Dictionary = auth_shop.get("rows", {}) as Dictionary
				var auth_row: Variant = auth_rows.get(item_id)
				if auth_row is Dictionary:
					var row := auth_row as Dictionary
					return bool(row.get("visible", row.get("show", false))) \
						and int(row.get("stock", 0)) > 0
				return false
	_ensure_local_state(path_id)
	var rows: Dictionary = _state.get(path_id, {}) as Dictionary
	var row: Dictionary = rows.get(item_id, {}) as Dictionary
	return bool(row.get("show", false))


## 这一家现在能买的那些行（有物品 + 这轮摇中了 + 没被任务锁 + 还有货）。
## UI 直接照这个列表画，不用自己再判一遍。
## BUG-235：category >= 0 时只留该 ItemDefs.Category 的行，供统一商店页签过滤；
## -1（默认）保持原行为，单机 / 联机两端口径一致，存量 tools/ 单参调用不受影响。
func visible_entries(shop: ShopData, category := -1) -> Array[ShopEntryData]:
	var out: Array[ShopEntryData] = []
	if shop == null:
		return out
	if _catalog_authoritative():
		var shop_row: Dictionary = _authoritative_shop(shop.path_id)
		# 目录行完整时以目录为准；旧目录的空 rows 或整家店缺失，
		# 继续走下面的本地兜底，避免把“没同步到”误判成“全店售罄”。
		if not shop_row.is_empty() and shop_row.has("rows"):
			if _catalog_shelf_missing(shop_row, shop.path_id):
				_ensure_local_state(shop.path_id)
			else:
				var rows: Dictionary = shop_row.get("rows", {}) as Dictionary
				for raw in rows.values():
					var row := raw as Dictionary
					if int(row.get("stock", 0)) <= 0 or not bool(row.get("visible", row.get("show", true))):
						continue
					if category >= 0 and int(row.get("category", ItemDefsScript.Category.OTHER)) != category:
						continue
					var e := _entry_from_row(row)
					if e != null:
						out.append(e)
				return out
		if not _catalog_missing_logged.has(shop.path_id):
			_catalog_missing_logged[shop.path_id] = true
			print("[shop] 目录缺少商店 path=%d merchant=%s，回退本地货架" % [
				shop.path_id, shop.merchant_id])
	_ensure_local_state(shop.path_id)
	for e in shop.entries:
		if e == null or e.item_id == "":
			continue
		if not ShopDefs.entry_unlocked(shop, e, _unlocked):
			continue
		if stock_of(shop.path_id, e.item_id) <= 0:
			continue
		if category >= 0 and _entry_category(e.item_id) != category:
			continue
		out.append(e)
	return out


## BUG-235 类别过滤：本地物品表能解析就读它的 category，解析不到归为 OTHER，
## 与 trader_ui.gd 的展示兜底口径一致。
func _entry_category(item_id: String) -> int:
	var d := ItemRegistryScript.item_by_id(item_id)
	return ItemDefsScript.Category.OTHER if d == null else int(d.category)


## 任务奖励 `UnlockStockItem` 打开的货架。返回 true = 这一次真的新解锁了。
func unlock_by_quest(path_id: int) -> bool:
	if _unlocked.has(path_id):
		return false
	_unlocked[path_id] = true
	# 解锁之后要能立刻买到，所以顺手把这一家按概率刷一遍（不刷的话
	# 库存还是"全满"，等于白送一货架）。
	refresh(path_id)
	return true


func is_unlocked(path_id: int) -> bool:
	return bool(_unlocked.get(path_id, false))


## 树里那一个经济服务。没有就 null —— 单独跑商店自检时供给系数退成 1.0，
## 价格与从前逐字节一致（见 `ShopDefs.convert_price`）。
func _econ() -> EconomyService:
	return EconomyService.of(get_tree())


# ---------------------------------------------------------------- 交易

## BUG-235：统一商人面板按 item_id 提交时若把「代表店」传进来，按统一 id
## 找到该 item 真正所属的 ShopData，保证账本落在正确 path_id（C4：只改权威账本）。
func _owner_shop_for_item(item_id: String) -> ShopData:
	for s in ShopRegistryScript.by_merchant(ShopRegistryScript.UNIFIED_MERCHANT_ID):
		if s != null and s.entry_for(item_id) != null:
			return s
	return null


## 买。返回 {ok, bought, price, reason}。
## 顺序照本体 `Buy`：有货 → 不可堆叠只买 1 个 → 够量 → 扣钱 → 进包
## → 库存减。包放不下时**整体中止、不扣钱也不扣库存**（本体入包失败直接
## return，钱已经扣了；这里是本项目刻意的改进，免得玩家白丢一次钱）。
func buy(shop: ShopData, inv: InventoryComponent, item_id: String, want := 1,
		type_id := 0, expect_sig := "") -> Dictionary:
	var fail := func(reason: String) -> Dictionary:
		return failure(reason)
	if shop == null or inv == null:
		return fail.call("no_shop")
	# BUG-235：统一商人聚合视图里每行仍属原来的某张货架，购买必须按真实
	# ShopData 结算（库存 / 钱 / 回执 shop_path 都落在权威账本的正确 path_id）。
	if shop.merchant_id == ShopRegistryScript.UNIFIED_MERCHANT_ID:
		var owner_shop := _owner_shop_for_item(item_id)
		if owner_shop != null:
			shop = owner_shop
	if expect_sig != "" and expect_sig != _server_catalog_sig:
		# BUG.40：客户端基于旧货架 / 旧物品表提交时，服务器明确要求重取目录。
		return fail.call("catalog_stale")
	if _catalog_authoritative():
		var auth_shop := _authoritative_shop(shop.path_id)
		if not auth_shop.is_empty() and auth_shop.has("rows"):
			if not _catalog_shelf_missing(auth_shop, shop.path_id):
				var auth := _authoritative_row(shop.path_id, item_id)
				if auth.is_empty():
					return fail.call("not_selling")
				if int(auth.get("stock", 0)) <= 0:
					return fail.call("sold_out")
				if not bool(auth.get("visible", true)):
					return fail.call("locked")
				var auth_item := str(auth.get("item_id", item_id))
				if ItemRegistry.item_by_id(auth_item) == null:
					print("[shop] 购买失败 shop=%d merchant=%s item=%s 解析后=%s 分支=no_item" % [
						shop.path_id, shop.merchant_id, item_id, auth_item])
					return fail.call("no_item")
	var e := shop.entry_for(item_id)
	# BUG.2：item_id 对不上时用本体 TypeID 回退一次。主客端物品表版本一致时
	# 这一行永远走不到；不一致时靠它把内部 no_item 挡在玩家提示之前。
	if e == null and type_id > 0:
		e = shop.entry_for_type(type_id)
	if e == null or e.item_id == "":
		print("[shop] 购买失败 shop=%d merchant=%s item=%s type=%d 分支=not_selling" % [
			shop.path_id, shop.merchant_id, item_id, type_id])
		return fail.call("not_selling")
	if not ShopDefs.entry_unlocked(shop, e, _unlocked):
		return fail.call("locked")
	var d := ItemRegistry.item_by_id(e.item_id)
	if d == null:
		print("[shop] 购买失败 shop=%d merchant=%s item=%s 解析后=%s 分支=no_item" % [
			shop.path_id, shop.merchant_id, item_id, e.item_id])
		return fail.call("no_item")
	var stock := stock_of(shop.path_id, e.item_id)
	if stock <= 0:
		return fail.call("sold_out")
	var amount := mini(ShopDefs.buy_amount(d, want), stock)
	if inv.backpack == null or _room_for(inv.backpack, d) < amount:
		return fail.call("bag_full")
	var price := ShopDefs.convert_price(d.value, amount, e, shop, false)
	if inv.money < price:
		return fail.call("no_money")
	inv.money -= price
	var left := inv.backpack.add(d, amount)
	if left > 0:
		# 理论上到不了这里（`_room_for` 已经算过），真到了就把钱退回去
		inv.money += price
		return fail.call("bag_full")
	_set_stock(shop.path_id, e.item_id, stock - amount)
	inv.changed.emit()
	TutorialBus.fire("shop_buy", {"item": e.item_id, "n": amount})
	return {"ok": true, "bought": amount, "price": price, "reason": "",
		"item_id": e.item_id, "shop_path": shop.path_id,
		"stock_after": stock - amount,
		"message": "买入 %d 个，花了 %d" % [amount, price]}


## 卖。返回 {ok, sold, price, reason}。
## 本体 `Sell`：`sticky`（受保护物品）不给卖；`return_cash` 为真时给现金物品
## 而不是直接进钱袋 —— 那是前线回收口的设定。
func sell(shop: ShopData, inv: InventoryComponent, index: int, want := 0) -> Dictionary:
	var fail := func(reason: String) -> Dictionary:
		return {"ok": false, "sold": 0, "price": 0, "reason": reason}
	if shop == null or inv == null or inv.backpack == null:
		return fail.call("no_shop")
	var s := inv.backpack.get_stack(index)
	if s == null or s.data == null:
		return fail.call("empty")
	var d := s.data
	if d.sticky:
		return fail.call("sticky")
	var n := mini(want if want > 0 else s.count, s.count)
	if n <= 0:
		return fail.call("empty")
	var price := ShopDefs.convert_price(d.value, n, shop.entry_for(d.id), shop, true, d.category)
	inv.backpack.take_from(index, n)
	_pay(inv, shop, price)
	_note_sold(d.category, n)
	inv.changed.emit()
	TutorialBus.fire("shop_sell", {"item": d.id, "n": n})
	# BUG-247：卖出成功回执补 message，与 buy():360 对称。旧回执只有
	# {ok,sold,price,reason} 且带空 reason，联机侧被 UI 买入分支误判成「买入」。
	# 纯新增键，不改 ok/sold/price/reason 数值，也不动账本。
	return {"ok": true, "sold": n, "price": price, "reason": "",
		"message": "卖出 %d 个，获得 %d" % [n, price]}


## 卖出成交后记一笔上市量（§6.2）：同一种东西越卖越便宜，逼玩家轮换目标。
func _note_sold(category: Variant, n: int) -> void:
	var e := _econ()
	if e != null:
		e.note_listed(category, float(n))


## 卖装备栏那一件（和卖背包格一个价，只是来源不同）。
func sell_equipment(shop: ShopData, inv: InventoryComponent, slot: int) -> Dictionary:
	if shop == null or inv == null or inv.equipment == null:
		return {"ok": false, "sold": 0, "price": 0, "reason": "no_shop"}
	var s := inv.equipment.get_stack(slot)
	if s == null or s.data == null:
		return {"ok": false, "sold": 0, "price": 0, "reason": "empty"}
	if s.data.sticky:
		return {"ok": false, "sold": 0, "price": 0, "reason": "sticky"}
	var price := ShopDefs.convert_price(
		s.data.value, s.count, shop.entry_for(s.data.id), shop, true, s.data.category)
	var stack := inv.equipment.unequip(slot)
	if stack == null:
		return {"ok": false, "sold": 0, "price": 0, "reason": "empty"}
	_pay(inv, shop, price)
	_note_sold(s.data.category, s.count)
	inv.changed.emit()
	# BUG-247：装备卖出成功回执同样补 message（与 sell():386、buy():360 一致），
	# 方向为「卖出 / 获得」。纯新增键，stack.count 即实际卖出件数，不动账本。
	return {"ok": true, "sold": stack.count, "price": price, "reason": "",
		"message": "卖出 %d 个，获得 %d" % [stack.count, price]}


## 维修：价格与损耗全在 `InventoryComponent`（那里照搬本体 ItemRepairView），
## 这里只做"得站在商人前才能修"这一层门。
func repair_quote(inv: InventoryComponent, index: int) -> Dictionary:
	if inv == null or inv.backpack == null:
		return {}
	return inv.repair_quote(inv.backpack.get_stack(index))


func repair(inv: InventoryComponent, index: int) -> bool:
	return false if inv == null else inv.repair_cell(index)


func repair_equipment(inv: InventoryComponent, slot: int) -> bool:
	return false if inv == null else inv.repair_equipment(slot)


# ---------------------------------------------------------------- 内部

## `return_cash` 的店给现金物品，其余直接进钱袋。
## 现金物品有自己的单价（`value`）和堆叠上限，所以按"能换几个整的"发，
## 剩下的零头折成钱 —— 不让卖出价被向上 / 向下取整吃掉。
func _pay(inv: InventoryComponent, shop: ShopData, price: int) -> void:
	if price <= 0:
		return
	if not shop.return_cash:
		inv.money += price
		return
	var cash := ShopDefs.cash_item()
	if cash == null:
		inv.money += price
		return
	var per := maxi(cash.value, 1)
	var n_item := price / per
	var rem := price - n_item * per
	while n_item > 0:
		var chunk := mini(n_item, maxi(cash.max_stack, 1))
		var left := inv.backpack.add(cash, chunk)
		if left >= chunk:
			# 包塞不下了，剩下的折成钱，总比凭空没了强
			rem += left * per
			break
		n_item -= chunk - left
	if rem > 0:
		inv.money += rem


## 背包还能再装几个这种东西（可堆叠的算空格 × 堆叠上限 + 已有堆的余量）。
func _room_for(bp: Inventory, d: ItemData) -> int:
	var room := 0
	var per := maxi(d.max_stack, 1)
	for i in bp.capacity:
		var s := bp.get_stack(i)
		if s == null or s.is_empty():
			room += per
		elif s.data != null and s.data.id == d.id:
			room += maxi(per - s.count, 0)
	return room


func _set_stock(path_id: int, item_id: String, stock: int) -> void:
	if not _state.has(path_id):
		_state[path_id] = {}
	var rows: Dictionary = _state[path_id] as Dictionary
	if not rows.has(item_id):
		rows[item_id] = {"stock": 0, "show": true}
	var row: Dictionary = rows[item_id] as Dictionary
	row["stock"] = maxi(stock, 0)
	if int(row["stock"]) <= 0:
		row["show"] = false


# ---------------------------------------------------------------- 权威目录 / 可读错误

## 统一失败形状：reason 留给日志 / 断言，message 给玩家。
## BUG.40：任何 UI 都不准把 no_item 这类内部码拼进提示。
static func failure(reason: String) -> Dictionary:
	return {"ok": false, "bought": 0, "price": 0, "reason": reason,
		"message": reason_text(reason)}


static func reason_text(reason: String) -> String:
	match reason:
		"no_money":
			return "钱不够"
		"bag_full":
			return "背包塞不下"
		"sold_out":
			return "卖光了"
		"locked":
			return "这件商品尚未解锁"
		"not_selling":
			return "这件商品已不在本店货架，请刷新后重试"
		"no_item", "no_item_data":
			return "这件商品暂时无法购买，请联系管理员核对商品数据"
		"no_shop":
			return "这家店暂时无法交易，请稍后重试"
		"no_service":
			return "服务器商店服务未就绪，请稍后重试"
		"catalog_stale":
			return "商品目录已更新，请重新打开商店后再购买"
		"timeout":
			return "服务器结算超时，请重试"
		"disconnected":
			return "连接已断开，请重连后再购买"
		"bad_op":
			return "这笔交易无法处理，请重试"
		"downed":
			return "倒地状态下不能交易"
		"":
			return "购买没有完成，请重试"
	return "购买没有完成，请重试"


## 权威侧导出一份客户端可直接展示的目录：每店只列**当前可见**的行，
## 带展示名 / 类别 / 格子尺寸 / 价格因子与库存。联机时客户端不自己摇库存、
## 不自己解析 item_id。返回的字典带签名，客户端原样保存。
func export_authoritative_catalog() -> Dictionary:
	var shops := {}
	var items := {}
	for shop in ShopRegistry.all():
		if shop == null:
			continue
		var rows := {}
		for e in visible_entries(shop):
			var d := ItemRegistry.item_by_id(e.item_id)
			if d == null:
				continue
			var row := {
				"item_id": d.id, "type_id": e.type_id,
				"name": d.display_label(), "category": int(d.category),
				"grid_w": d.grid_size().x, "grid_h": d.grid_size().y,
				"max_stack": d.max_stack, "value": d.value,
				"price_factor": e.price_factor,
				"stock": stock_of(shop.path_id, e.item_id),
				"visible": true,
			}
			rows[d.id] = row
			if not items.has(d.id):
				items[d.id] = row.duplicate(true)
		var vehicles := {}
		for v in shop.vehicle_entries:
			if v != null and v.vehicle_id != "" and int(v.price) > 0:
				vehicles[v.vehicle_id] = {"vehicle_id": v.vehicle_id,
					"price": int(v.price), "name": VehicleDefs.def_name(v.vehicle_id)}
		shops[str(shop.path_id)] = {
			"merchant_id": shop.merchant_id, "label": shop.label(),
			"sell_factor": shop.sell_factor, "path_id": shop.path_id, "rows": rows,
			"has_entries": not shop.entries.is_empty(), "vehicles": vehicles,
		}
	_server_catalog_sig = ShopRegistry.signature()
	# 导出包里 .tres 被换成 .tres.remap 时，权威侧 ItemRegistry 可能一件都
	# 认不出来：此时 rows / items 全空，但每家店仍写着 has_entries=true。
	# 明确标记退化，客户端就不会把「表没加载出来」误读成「全店售罄」。
	var item_table_empty := ItemRegistry.items().is_empty()
	return {"sig": _server_catalog_sig, "shops": shops, "items": items,
		"protocol": NetDefs.PROTOCOL_VERSION,
		"degraded": item_table_empty,
		"degraded_reason": "item_registry_empty" if item_table_empty else ""}


## 客户端收到权威目录。`sig` 是服务器商品表签名；客户端只保存，不生成。
func apply_authoritative_catalog(catalog: Dictionary) -> void:
	if catalog.is_empty():
		return
	authoritative_sig = str(catalog.get("sig", ""))
	# BUG.40：退化目录不能落地成「全店售罄」。签名照收（购买请求仍可校验），
	# 货架只读本地表；UI 也不会卡在「目录同步中」而拒绝下单。
	if _catalog_is_degenerate(catalog):
		catalog_degraded = true
		authoritative_rows.clear()
		authoritative_items.clear()
		_catalog_path_by_local.clear()
		_catalog_missing_logged.clear()
		_local_state_repaired.clear()
		catalog_received = true
		print("[shop] 权威商品目录退化（%s）：店=%d 行=0，回退本地货架，不判售罄" % [
			str(catalog.get("degraded_reason", "empty_catalog")),
			(catalog.get("shops", {}) as Dictionary).size()])
		return
	catalog_degraded = false
	authoritative_rows = (catalog.get("shops", {}) as Dictionary).duplicate(true)
	authoritative_items = (catalog.get("items", {}) as Dictionary).duplicate(true)
	_catalog_missing_logged.clear()
	_local_state_repaired.clear()
	_rebuild_catalog_path_map()
	catalog_received = true
	# 本地 _state 保留作兜底：服务器目录缺一家店 / 主客端 path 漂移时，
	# 至少还能显示本地货架，而不是让所有商人一起变成“暂无货”。
	print("[shop] 收到权威商品目录 sig=%s 店=%d 物品=%d 对齐=%d" % [
		authoritative_sig, authoritative_rows.size(), authoritative_items.size(),
		_catalog_path_by_local.size()])


## 新服务端显式给 degraded；旧服务端没有这个字段时，用「一张在售行都没有，
## 但本地商店表确实有商品」兜底判退化，避免 `has_entries` 把空表坐实成售罄。
func _catalog_is_degenerate(catalog: Dictionary) -> bool:
	if catalog.has("degraded"):
		return bool(catalog.get("degraded", false))
	var items := catalog.get("items", {}) as Dictionary
	if not items.is_empty():
		return false
	var shops := catalog.get("shops", {}) as Dictionary
	if shops.is_empty():
		return true
	var rows_total := 0
	for key in shops.keys():
		var row := shops[key] as Dictionary
		rows_total += (row.get("rows", {}) as Dictionary).size()
	if rows_total > 0:
		return false
	for shop in ShopRegistry.all():
		if shop != null and not shop.entries.is_empty():
			return true
	return false


func clear_authoritative_catalog() -> void:
	authoritative_rows.clear()
	authoritative_items.clear()
	_catalog_path_by_local.clear()
	_catalog_missing_logged.clear()
	_local_state_repaired.clear()
	authoritative_sig = ""
	catalog_received = false
	catalog_degraded = false


## 购买回执带 `stock_after`：客户端用它更新目录镜像，不必为了一个库存数
## 重新拉整张 33 家店 / 500 件商品的目录。
func apply_authoritative_stock(path_id: int, item_id: String, stock: int) -> void:
	if not catalog_received or item_id == "":
		return
	if catalog_degraded:
		# 退化目录没有可写的权威行，但购买回执仍要同步本地兜底货架。
		_apply_stock_to_local(path_id, item_id, stock)
		return
	var shop_row: Dictionary = _authoritative_shop(path_id)
	if shop_row.is_empty():
		return
	var rows: Dictionary = shop_row.get("rows", {}) as Dictionary
	var row: Dictionary = rows.get(item_id, {}) as Dictionary
	if row.is_empty():
		_apply_stock_to_local(path_id, item_id, stock)
		return
	row["stock"] = maxi(stock, 0)
	row["visible"] = int(row["stock"]) > 0
	rows[item_id] = row
	shop_row["rows"] = rows
	_apply_stock_to_local(path_id, item_id, stock)
	var key: Variant = _catalog_key_for_path(authoritative_path_for(path_id))
	if key == null:
		key = str(path_id)
	authoritative_rows[key] = shop_row


## 客户端本地 path -> 服务器目录 path。主客端用了不同版本的商店表时，
## 同一个 merchant_id 仍然指向同一家商人，购买请求必须带服务器认识的 path。
func authoritative_path_for(path_id: int) -> int:
	if not catalog_received:
		return path_id
	var mapped: Variant = _catalog_path_by_local.get(path_id)
	if mapped != null:
		return int(mapped)
	var shop_row := _authoritative_shop(path_id)
	return _catalog_path_of_shop(shop_row, path_id)


func _authoritative_row(path_id: int, item_id: String) -> Dictionary:
	var shop := _authoritative_shop(path_id)
	var rows: Dictionary = shop.get("rows", {}) as Dictionary
	var row: Variant = rows.get(item_id)
	return row as Dictionary if row is Dictionary else {}


func _authoritative_shop(path_id: int) -> Dictionary:
	var mapped := path_id
	var raw: Variant = _catalog_path_by_local.get(path_id)
	if raw != null:
		mapped = int(raw)
	var shop := _catalog_shop_at(mapped)
	if not shop.is_empty():
		return shop
	# 没建映射（旧目录 / 手写测试快照）时，先试本地 path 本身。
	shop = _catalog_shop_at(path_id)
	if not shop.is_empty():
		return shop
	var local_shop := ShopRegistry.by_path_id(path_id)
	if local_shop != null and local_shop.merchant_id != "":
		for key in authoritative_rows.keys():
			var candidate: Variant = authoritative_rows[key]
			if candidate is Dictionary \
					and str((candidate as Dictionary).get("merchant_id", "")) == local_shop.merchant_id:
				return candidate as Dictionary
	return {}


func _catalog_shop_at(path_id: int) -> Dictionary:
	var shop: Variant = authoritative_rows.get(path_id,
		authoritative_rows.get(str(path_id), {}))
	return shop as Dictionary if shop is Dictionary else {}


func _rebuild_catalog_path_map() -> void:
	_catalog_path_by_local.clear()
	var by_merchant: Dictionary = {}
	var server_paths: Dictionary = {}
	for key in authoritative_rows.keys():
		var shop_row: Variant = authoritative_rows[key]
		if not shop_row is Dictionary:
			continue
		var row := shop_row as Dictionary
		var server_path := _catalog_path_of_shop(row, _path_from_key(key))
		if server_path <= 0:
			continue
		server_paths[str(server_path)] = true
		var merchant_id := str(row.get("merchant_id", ""))
		if merchant_id == "":
			continue
		var list: Array = by_merchant.get(merchant_id, []) as Array
		list.append({"path": server_path, "has_rows":
			not (row.get("rows", {}) as Dictionary).is_empty()})
		by_merchant[merchant_id] = list
	var drifted: Array[String] = []
	for shop in ShopRegistry.all():
		if shop == null:
			continue
		if server_paths.has(str(shop.path_id)):
			_catalog_path_by_local[shop.path_id] = shop.path_id
			continue
		var candidates: Array = by_merchant.get(shop.merchant_id, []) as Array
		var chosen := 0
		for c in candidates:
			var candidate := c as Dictionary
			if chosen <= 0 or bool(candidate.get("has_rows", false)):
				chosen = int(candidate.get("path", 0))
				if bool(candidate.get("has_rows", false)):
					break
		if chosen > 0:
			_catalog_path_by_local[shop.path_id] = chosen
			if drifted.size() < 6:
				drifted.append("%d→%d(%s)" % [shop.path_id, chosen, shop.merchant_id])
	if not drifted.is_empty():
		print("[shop] 权威目录 path 与本地不一致，已按 merchant_id 对齐：%s" % [
			", ".join(drifted)])


func _catalog_path_of_shop(shop_row: Dictionary, fallback: int) -> int:
	if shop_row.is_empty():
		return fallback
	if shop_row.has("path_id"):
		return int(shop_row.get("path_id", fallback))
	for key in authoritative_rows.keys():
		if authoritative_rows[key] == shop_row:
			return _path_from_key(key)
	return fallback


func _catalog_key_for_path(path_id: int) -> Variant:
	for key in authoritative_rows.keys():
		if _path_from_key(key) == path_id:
			return key
	return null


func _path_from_key(key: Variant) -> int:
	if key is int:
		return int(key)
	var text := str(key)
	return int(text) if text.is_valid_int() else 0


## 旧服务端 / 半截目录可能只发 `rows: {}`，把“没同步到状态”误当成“全店售罄”。
## 有真实商品的本地店遇到这种空状态时回退本地货架；Albert 这类本来就没商品的
## 店仍保持空架，不会凭空出现商品。
func _catalog_shelf_missing(shop_row: Dictionary, local_path: int) -> bool:
	if not shop_row.has("rows"):
		return true
	var raw_rows: Variant = shop_row.get("rows")
	if not raw_rows is Dictionary:
		return true
	if not (raw_rows as Dictionary).is_empty():
		return false
	# 新目录带 `has_entries`：空 rows 是真实的“这轮/这店没有在售”，必须尊重。
	# 旧目录没有这个字段，才把空 rows 当成未同步状态回退本地。
	if shop_row.has("has_entries"):
		return false
	var local_shop := ShopRegistry.by_path_id(local_path)
	if local_shop == null:
		var merchant_id := str(shop_row.get("merchant_id", ""))
		if merchant_id != "":
			var candidates := ShopRegistry.by_merchant(merchant_id)
			if not candidates.is_empty():
				local_shop = candidates[0]
	if local_shop == null or local_shop.is_vehicle_shop() or local_shop.entries.is_empty():
		return false
	if not _catalog_missing_logged.has(local_path):
		_catalog_missing_logged[local_path] = true
		print("[shop] 目录商店状态为空 path=%d merchant=%s，回退本地货架并重建状态" % [
			local_path, local_shop.merchant_id])
	return true


## 客户端本地 _state 在旧版本同步时可能被清空。商店表有货但状态表缺失时，
## 按当前商店表重新铺一次；已有状态绝不重置，避免把玩家买掉的库存刷回来。
func _ensure_local_state(path_id: int) -> void:
	var shop := ShopRegistry.by_path_id(path_id)
	if shop == null or shop.entries.is_empty():
		return
	var rows: Dictionary = _state.get(path_id, {}) as Dictionary
	if _state.has(path_id) and not rows.is_empty():
		return
	if _local_state_repaired.has(path_id):
		return
	_local_state_repaired[path_id] = true
	if shop.refresh_stock_on_start:
		refresh(path_id)
	else:
		_fill_full(shop)
	print("[shop] 本地货架状态缺失，已按商店表重建 path=%d merchant=%s 行=%d" % [
		path_id, shop.merchant_id, (_state.get(path_id, {}) as Dictionary).size()])


## 回执里的 `shop_path` 是服务器 path。目录行为空（旧目录）时目录镜像更新不了，
## 至少把本地兜底状态同步到最新，避免客户端买完还显示旧库存。
func _apply_stock_to_local(server_path: int, item_id: String, stock: int) -> void:
	for shop in ShopRegistry.all():
		if shop == null:
			continue
		var local_path := shop.path_id
		if local_path != server_path and authoritative_path_for(local_path) != server_path:
			continue
		var rows: Dictionary = _state.get(local_path, {}) as Dictionary
		if rows.is_empty() and not shop.entries.is_empty():
			_ensure_local_state(local_path)
			rows = _state.get(local_path, {}) as Dictionary
		var row: Dictionary = rows.get(item_id, {}) as Dictionary
		row["stock"] = maxi(stock, 0)
		row["show"] = int(row["stock"]) > 0
		rows[item_id] = row
		_state[local_path] = rows


func _authoritative_stock(path_id: int, item_id: String) -> int:
	return int(_authoritative_row(path_id, item_id).get("stock", 0))


func _entry_from_row(row: Dictionary) -> ShopEntryData:
	var id := str(row.get("item_id", ""))
	if id == "":
		return null
	var e := ShopEntryData.new()
	e.item_id = id
	e.type_id = int(row.get("type_id", 0))
	e.zh = str(row.get("name", id))
	e.max_stock = maxi(int(row.get("stock", 1)), 1)
	e.price_factor = float(row.get("price_factor", 1.0))
	e.possibility = 1.0
	e.force_unlock = true
	return e
