extends Control
class_name TraderPanel
const PURCHASE_GATEWAY := preload("res://games/duckov/scripts/shop/purchase_gateway.gd")
## BUG-235：统一商人聚合与类别页签的新引用一律 preload（C1：不新增 class_name）
const ShopRegistryScript := preload("res://games/duckov/scripts/shop/shop_registry.gd")
const ItemDefsScript := preload("res://games/duckov/scripts/item_defs.gd")
const ItemTip := preload("res://games/duckov/scripts/ui/tooltip.gd")
## 商人面板：一个面板管两件事 —— 交易（SYS.4 · S-18 / S-19）和任务（SYS.5）。
##
## 站在 `ShopMerchant` 前按 E 打开，默认落在交易页；顶上两个页签切到任务页
## （任务板：按发布者分组，只列当前接得到的）。野外按 J 打开同一块面板的任务
## 日志页（进行中 / 已完成 / 已失败），这时候面板不跟着"走开就收"。
##
## VEH.4：站在**车库**（`ShopMerchant.kind == KIND_VEHICLE`）前按 E，默认落在
## 车库页 —— 提车页不是"多一行货架"，成交结果不是进背包而是场上多一台车，
## 所以它是第三个页签，而不是塞进交易页。
##
## 面板自己不落账：买 / 卖 / 修全走 `ShopService`，接 / 交 / 放弃全走
## `QuestService`，提车走 `VehicleShopService`。和 `LogiPanel` 一样是代码拼 UI，
## 货架上多一行、任务表里多一条、车库里多一档，面板自己就多一行。

## 面板开着时鼠标归 UI 用（见 `UiGuard`）
static var is_open := false
## 场上那一个面板。player 按 E / J 靠它打开，不用满世界找节点
static var current: TraderPanel = null

## 买入档位；QTY_MAX = "能买多少买多少"（钱和库存自己夹）
const QTY_MAX := 9999

const TAB_TRADE := 0
const TAB_QUEST := 1
const TAB_VEHICLE := 2
## BUG-235：物品类型页签；CAT_ALL = 不过滤（显示统一商店全部货架）
const CAT_ALL := -1

var _player: Node = null
var _merchant: ShopMerchant = null
var _tab := TAB_TRADE
## BUG-235：当前选中的物品类型页签；CAT_ALL = 全部
var _category := CAT_ALL
var _qty := 1
var _msg := ""
## 任务页里选中那一条；-1 = 还没挑
var _sel := -1
## 车库页里选中那一档；"" = 只看不挑
var _vsel := ""
## 任务页两种内容：true = 任务板（可接，按发布者分组），false = 任务日志
var _board := true
## 打开时是不是贴着某个商人。贴着才"走开自动收"；J 开的日志页不收
var _site_locked := false

var _title: Label = null
var _status: Label = null
var _tabs: HBoxContainer = null
## 面板内容根（避让小地图时改的就是它的左偏移）
var _root: VBoxContainer = null
var _left: VBoxContainer = null
var _right: VBoxContainer = null
var _msg_label: Label = null
## BUG.40：联机客户端入店先取一次服务器商品目录；目录回来之前点的购买
## 先排队，目录落地后自动重放一次，玩家不用再点第二下。
var _pending_buy: Array = []
var _catalog_wait := false


func setup(player: Node) -> void:
	DuckovSkin.apply(self)
	_player = player
	current = self
	build_ui()
	visible = false


func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.07, 0.86)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 34.0
	root.offset_top = 20.0
	root.offset_right = -34.0
	root.offset_bottom = -24.0
	root.add_theme_constant_override("separation", 8)
	# 面板是 CanvasLayer 130、小地图是 110：地图压在面板下面，内容不用再给
	# 左上角让位（旧版 `UiSafeArea` 的 208 px 空档已经去掉）。
	_root = root
	add_child(root)

	_title = _label("商人", 24)
	root.add_child(_title)

	_status = _label("", 15)
	_status.modulate = Color(0.62, 0.86, 1.0)
	root.add_child(_status)

	# BUG-235：页签改成「全部 + ItemDefs.Category 物品类型 + 任务 / 车库」；
	# 按钮在 _refresh() 里按当前在架类别动态重建，切换后货架内容随之变化。
	# C7：任务 / 车库两个旧入口原样保留为页签，不删功能。
	_tabs = HBoxContainer.new()
	_tabs.add_theme_constant_override("separation", 8)
	root.add_child(_tabs)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	root.add_child(body)

	# 左列宽、右列窄：左边是"能买什么 / 有什么任务"，右边是"我身上有什么 / 细节"
	var ls := ScrollContainer.new()
	ls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ls.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(ls)
	_left = _vbox()
	ls.add_child(_left)

	var rs := ScrollContainer.new()
	rs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rs.custom_minimum_size = Vector2(430.0, 0.0)
	body.add_child(rs)
	_right = _vbox()
	rs.add_child(_right)

	_msg_label = _label("", 15)
	_msg_label.modulate = Color(1.0, 0.88, 0.42)
	root.add_child(_msg_label)


# ---------------------------------------------------------------- 开关

## 站在商人前按 E：进交易页。
func open_for(site: Node3D) -> void:
	if site == null:
		return
	_merchant = site as ShopMerchant
	_tab = TAB_VEHICLE if _is_vehicle_shop() else TAB_TRADE
	# BUG-235：按 E 打开统一商店时先落在「全部」类别页签。
	_category = CAT_ALL
	_site_locked = _merchant != null
	_sel = -1
	_msg = ""
	is_open = true
	visible = true
	_ensure_catalog()
	_refresh()


## 任务板：商人面前点页签进来（面对面的"接活"）。
func open_quests() -> void:
	_tab = TAB_QUEST
	_board = true
	_site_locked = _merchant != null
	_msg = ""
	is_open = true
	visible = true
	_refresh()


## 任务日志：野外按 J。日志页不该因为走开就消失，所以 `_site_locked = false`。
func open_journal() -> void:
	_tab = TAB_QUEST
	_board = false
	_site_locked = false
	_sel = -1
	_msg = ""
	is_open = true
	visible = true
	_refresh()


func close() -> void:
	is_open = false
	visible = false
	_merchant = null
	_site_locked = false


## 走开自动收只发生在"贴着商人打开"的那一次（见 `player._logi_tick`）。
func closes_on_walk_away() -> bool:
	return _site_locked


## 当前标题。冒烟测试靠它确认"面板认到的是哪一家店"。
func title_text() -> String:
	return _title.text if _title != null else ""


## 当前页签（冒烟 / 验收工具用；面板内部用 `_tab`）。
func current_tab() -> int:
	return _tab


## 内容左偏移（自检 / 交付用）。二级界面已经压过小地图，不再额外避让。
func content_left() -> float:
	return 0.0 if _root == null else _root.offset_left


## 车库页现在列几款车（自检 / 截图工具用）。
func vehicle_offer_count() -> int:
	return _vehicle_offer_ids().size()


## 站着不动时库存在变、任务进度也在变，由 player 每 0.5 s 喊一次重画。
func refresh() -> void:
	if visible:
		_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 内容

func _refresh() -> void:
	_clear(_left)
	_clear(_right)
	_clear(_tabs)
	_title.text = _title_text()
	_status.text = _status_text()
	_msg_label.text = _msg
	var vehicle := _is_vehicle_shop()
	# 老车商（若 GM 摆摊）仍没有物品货架：面板固定落在车库页。
	if vehicle and _tab == TAB_TRADE:
		_tab = TAB_VEHICLE
	# BUG-235：物品类型页签按 ItemDefs.Category 过滤统一商店货架。
	# 选中项高亮，切换后左栏货架内容、标题、在架件数一起变化（画面可见）。
	var hot := Color(1.0, 0.86, 0.36)
	var all_btn := _btn(_tabs, "全部", _on_category.bind(CAT_ALL), true)
	if _tab == TAB_TRADE and _category == CAT_ALL:
		all_btn.modulate = hot
	for cat in _available_categories():
		var b := _btn(_tabs, ItemDefsScript.category_name(cat),
			_on_category.bind(cat), true)
		if _tab == TAB_TRADE and _category == cat:
			b.modulate = hot
	# C7：任务 / 车库入口原样保留为页签，不删功能。
	var q := _btn(_tabs, "任务", _on_tab.bind(TAB_QUEST), true)
	if _tab == TAB_QUEST:
		q.modulate = hot
	var g := _btn(_tabs, "车库", _on_tab.bind(TAB_VEHICLE), true)
	if _tab == TAB_VEHICLE:
		g.modulate = hot
	if _tab == TAB_VEHICLE:
		_fill_vehicle_left()
		_fill_vehicle_right()
	elif _tab == TAB_TRADE:
		_fill_trade_left()
		_fill_trade_right()
	else:
		_fill_quest_left()
		_fill_quest_right()


## 面前这家是车库吗。两条载具线并存：老车库没有货架表，认 `kind`；
## 商店表里的「载具商人」（path 900001）认 `ShopData.is_vehicle_shop()`。
func _is_vehicle_shop() -> bool:
	if _merchant == null or not is_instance_valid(_merchant):
		return false
	if _merchant.kind == ShopMerchant.KIND_VEHICLE:
		return true
	var shop := _shop()
	return shop != null and shop.is_vehicle_shop()


func _title_text() -> String:
	if _tab == TAB_QUEST and not _board:
		return "任务日志"
	# BUG-235：统一商店标题随类别 / 页签变化，切换在画面上可见。
	if _merchant != null and is_instance_valid(_merchant) \
			and _merchant.merchant_id == ShopRegistryScript.UNIFIED_MERCHANT_ID:
		var head := "统一商店（%s）" % FactionDefs.display_name(_merchant.faction)
		if _tab == TAB_VEHICLE:
			return "%s · 车库" % head
		if _tab == TAB_QUEST:
			return "%s · 任务" % head
		return "%s · %s" % [head, _category_label()]
	if _merchant != null and is_instance_valid(_merchant):
		if _tab == TAB_VEHICLE:
			return "%s（车库）" % _merchant.label()
		var shop := _shop()
		if shop != null and shop.entries.is_empty():
			return "%s（终端）" % _merchant.label()
		return "%s（%s）" % [_merchant.label(),
			"贩卖" if shop != null else "这家没有货架表"]
	if _tab == TAB_VEHICLE:
		return "车库"
	return "任务" if _tab == TAB_QUEST else "商人"


func _status_text() -> String:
	var inv := _inv()
	var money := 0 if inv == null else inv.money
	var s := "金币 %d" % money
	if _tab == TAB_VEHICLE:
		var svc := VehicleShopService.of(get_tree())
		var team := FactionDefs.faction_of(_player)
		s += "　｜　在售 %d 款" % _vehicle_offer_ids().size()
		s += "　｜　车库 %d 台" % (0 if svc == null else svc.owned_count(team))
		if _vsel != "":
			s += "　｜　%s" % ("落在机坪" if VehicleShopService.is_flight(_vsel) else "停在车位")
	elif _tab == TAB_TRADE:
		# BUG-235：在架件数按当前类别页签、跨统一商店聚合的全部货架统计。
		var shops := _unified_shops()
		if shops.is_empty():
			s += "　｜　没有可交易的货架"
		else:
			var svc := ShopService.of(get_tree())
			var ns_sync := NetService.of(get_tree())
			var syncing := svc != null and ns_sync != null \
				and not NetDefs.simulates(ns_sync.role) and not svc.catalog_received
			var total := 0
			if svc != null:
				for one in shops:
					total += svc.visible_entries(one, _category).size()
			s += "　｜　%s（%s）" % [(("商品目录同步中…" if _catalog_wait
				else "商品目录同步失败") if syncing
				else "在架 %d 件" % total), _category_label()]
			var ref := shops[0] as ShopData
			s += "　｜　卖出 %.0f 折" % (ref.sell_factor * 10.0)
	else:
		var qs := QuestService.of(get_tree())
		if qs != null:
			s += "　｜　可接 %d　进行中 %d　已完成 %d" % [
				qs.available().size(), qs.active().size(),
				qs.quests_in(QuestDefs.State.COMPLETED).size()]
	return s


## ---------------- 交易页 ----------------

## BUG-235：统一商店的商品来自 UNIFIED_MERCHANT_ID 聚合的多张货架，
## 每行记住自己所属的 ShopData（购买要按它的 path_id 落权威账本）。
## _category 为选中类别时只显示该类别，CAT_ALL 显示全部。
func _fill_trade_left() -> void:
	var svc := ShopService.of(get_tree())
	if svc == null:
		_section(_left, "货架")
		_left.add_child(_label("  没有商店服务在跑", 15))
		return
	var shops := _unified_shops()
	if shops.is_empty():
		_section(_left, "货架")
		_left.add_child(_label("  这家没有货架表（path_id 没对上）", 15))
		return
	var ns_sync := NetService.of(get_tree())
	if ns_sync != null and not NetDefs.simulates(ns_sync.role) and not svc.catalog_received:
		_section(_left, "货架")
		_left.add_child(_label("  正在同步服务器商品目录，请稍候…" if _catalog_wait
			else "  商品目录同步失败，请确认服务器已更新后重试", 15))
		return
	var rows: Array[Dictionary] = []
	for one in shops:
		for e in svc.visible_entries(one, _category):
			rows.append({"entry": e, "shop": one})
	_section(_left, "货架 %d 件（%s · 买价 = 原价 × 各行系数）" % [
		rows.size(), _category_label()])
	_qty_row(_left)
	if rows.is_empty():
		_left.add_child(_label("  这一轮没货，等刷新", 15))
		return
	for r in rows:
		var ent := r["entry"] as ShopEntryData
		var shop := r["shop"] as ShopData
		# BUG.40：联机客户端以服务器目录为准；本地物品表缺失不影响展示与购买。
		var view := _item_view(svc, shop, ent.item_id)
		if view.is_empty():
			continue
		var stock := svc.stock_of(shop.path_id, ent.item_id)
		var price := _item_price(view, ent, shop)
		var tail := "" if ent.max_stock <= 1 else " · 每格 %d" % ent.max_stock
		var row := _row(_left, "%s　单价 %d　库存 %d%s" % [
			str(view.get("name", ent.item_id)), price, stock, tail],
			IconLib.for_item(ent.item_id, int(view.get("category", ItemDefsScript.Category.OTHER))))
		# U-05：货架行悬停出完整物品信息（价格 / 重量 / 效果）
		var d := ItemRegistry.item_by_id(ent.item_id)
		if d != null:
			row.mouse_entered.connect(func() -> void:
				ItemTip.show_item(get_tree(), d, [], row))
			row.mouse_exited.connect(func() -> void:
				ItemTip.hide_tip(get_tree()))
		_btn(row, "买入", _on_buy.bind(ent.item_id, ent.type_id, shop.path_id),
			stock > 0 and (_inv() != null and _inv().money >= price))


func _fill_trade_right() -> void:
	var inv := _inv()
	if inv == null or inv.backpack == null:
		return
	var shop := _shop()
	_section(_right, "背包 %d/%d 格" % [_used_cells(inv), inv.backpack.capacity])
	if shop == null:
		_right.add_child(_label("  没有商人，卖不了也修不了", 15))
		return
	var empty := true
	for i in inv.backpack.capacity:
		var s := inv.backpack.get_stack(i)
		if s == null or s.is_empty():
			continue
		empty = false
		var d := s.data
		var price := ShopDefs.convert_price(d.value, s.count,
			shop.entry_for(d.id), shop, true)
		var tail := "　卖 %d" % price
		# 耐久上限在 ItemData 上（`ItemStack` 只有当前值和累计损耗），
		# 而现在能修到的上限要扣掉损耗，显示 cap 而不是图纸上限，
		# 否则玩家会以为能修回满。
		if d.max_durability > 0.0:
			tail += "　耐久 %.0f/%.0f" % [s.durability, s.durability_cap()]
		var row := _row(_right, "%s x%d%s" % [d.display_name, s.count, tail],
			IconLib.for_item(d.id, d.category))
		if d.sticky:
			_right.add_child(_label("    受保护：卖不掉", 13))
		else:
			_btn(row, "卖出", _on_sell.bind(i), true)
		var q := inv.repair_quote(s)
		if not q.is_empty() and int(q.get("price", 0)) > 0:
			_btn(row, "修 %d" % int(q.get("price", 0)), _on_repair.bind(i),
				inv.money >= int(q.get("price", 0)))
	if empty:
		_right.add_child(_label("  包里是空的", 15))


func _qty_row(box: VBoxContainer) -> void:
	var h := _row(box, "一次买多少个（不可堆叠的一律 1 个）")
	var hot := Color(1.0, 0.86, 0.36)
	for v in [1, 5, 10]:
		var b := _btn(h, "×%d" % v, _on_qty.bind(v), true)
		if _qty == v:
			b.modulate = hot
	var bm := _btn(h, "最大", _on_qty.bind(QTY_MAX), true)
	if _qty == QTY_MAX:
		bm.modulate = hot


## ---------------- 任务页 ----------------

func _fill_quest_left() -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		_section(_left, "任务")
		_left.add_child(_label("  没有任务服务在跑", 15))
		return
	var h := _row(_left, "")
	_btn(h, "任务板（可接）", _on_board.bind(true), true)
	_btn(h, "任务日志", _on_board.bind(false), true)
	if _board:
		_fill_board(qs)
	else:
		_fill_journal(qs)


## 任务板：按发布者分组。发布者名单来自 relations 图（`GiverTable`），
## 谁发过任务谁就有一段，一个"无名"的发布者也有。
func _fill_board(qs: QuestService) -> void:
	var total := 0
	for gid in QuestRegistry.giver_ids():
		var list := qs.available_from(int(gid))
		if list.is_empty():
			continue
		total += list.size()
		_section(_left, "%s（%d）" % [QuestRegistry.giver_name(int(gid)), list.size()])
		for q in list:
			var row := _row(_left, "  #%d %s" % [q.id, q.label()])
			_btn(row, "看", _on_select.bind(q.id), true)
			_btn(row, "接取", _on_accept.bind(q.id), true)
	if total == 0:
		_left.add_child(_label("  现在没有能接的任务（前置还没做完）", 15))


func _fill_journal(qs: QuestService) -> void:
	var groups := [
		[QuestDefs.State.ACTIVE, "进行中"],
		[QuestDefs.State.COMPLETED, "已完成"],
		[QuestDefs.State.FAILED, "已失败"],
		[QuestDefs.State.ABANDONED, "已放弃"],
	]
	var any := false
	for g in groups:
		var st: int = int((g as Array)[0])
		var list := qs.quests_in(st)
		if list.is_empty():
			continue
		any = true
		_section(_left, "%s（%d）" % [str((g as Array)[1]), list.size()])
		for q in list:
			var l := _label("  #%d %s" % [q.id, q.label()], 15)
			l.modulate = QuestDefs.state_color(st)
			var row := _row(_left, "")
			row.add_child(l)
			_btn(row, "看", _on_select.bind(q.id), true)
	if not any:
		_left.add_child(_label("  还没有接过任务", 15))


func _fill_quest_right() -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		return
	var q := QuestRegistry.by_id(_sel)
	if q == null:
		_section(_right, "任务详情")
		_right.add_child(_label("  左边挑一条看看", 15))
		return
	var st := qs.state_of(q.id)
	_section(_right, "#%d %s" % [q.id, q.label()])
	var head := _label("  %s　发布者：%s" % [QuestDefs.state_name(st),
		QuestRegistry.giver_name(q.giver_id)], 15)
	head.modulate = QuestDefs.state_color(st)
	_right.add_child(head)
	if q.description != "":
		var desc := _label("  " + q.description, 14)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_right.add_child(desc)
	if q.require_level > 0:
		_right.add_child(_label("  要求等级 %d（本版只记录不门禁）" % q.require_level, 13))
	if q.lock_in_demo:
		_right.add_child(_label("  本体里这一条要求等级 9999，demo 锁住", 13))

	_section(_right, "目标")
	if q.tasks.is_empty():
		_right.add_child(_label("  （导表里没写目标）", 14))
	for i in q.tasks.size():
		var t: Dictionary = q.tasks[i] as Dictionary
		var line := "  " + QuestDefs.task_line(t, qs.progress_of(q.id, i))
		if not bool(t.get("auto", true)) and qs.forced_of(q.id, i):
			line += "　[已交付]"
		var l := _label(line, 14)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_right.add_child(l)

	_section(_right, "奖励")
	if q.rewards.is_empty():
		_right.add_child(_label("  （无）", 14))
	for r in q.rewards:
		var l := _label("  " + QuestDefs.reward_line(r as Dictionary), 14)
		_right.add_child(l)

	if q.next_ids.size() > 0:
		_right.add_child(_label("  完成后解锁 %d 条后续" % q.next_ids.size(), 13))

	var ops := _row(_right, "")
	if st == QuestDefs.State.AVAILABLE or st == QuestDefs.State.ABANDONED \
			or st == QuestDefs.State.FAILED:
		_btn(ops, "接取", _on_accept.bind(q.id), true)
	if st == QuestDefs.State.ACTIVE:
		_btn(ops, "提交", _on_submit.bind(q.id), qs.can_submit(q.id))
		# 小游戏 / 到达地点这类本版判不了的条件，留一个"手动交付"的口子，
		# 免得任务永远卡在链子上（S-23 只做门禁查询，不改关卡几何）
		_btn(ops, "手动交付", _on_force.bind(q.id), q.has_manual_task())
		_btn(ops, "放弃", _on_abandon.bind(q.id), true)


# ---------------------------------------------------------------- 操作

## BUG-235：切到某个物品类型页签；落在交易页并按该类别过滤货架。
## 切页后 _refresh() 重建货架行与标题，画面上直接可见内容变化。
func _on_category(cat: int) -> void:
	_category = cat
	_tab = TAB_TRADE
	_refresh()


func _on_tab(t: int) -> void:
	_tab = t
	if t == TAB_QUEST:
		_board = true
	_refresh()


func _on_vselect(def_id: String) -> void:
	_vsel = def_id
	_refresh()


func _on_board(board: bool) -> void:
	_board = board
	_refresh()


func _on_qty(v: int) -> void:
	_qty = v
	_refresh()


func _on_select(id: int) -> void:
	_sel = id
	_refresh()


func _on_buy(item_id: String, type_id := 0, path_id := 0) -> void:
	var svc := ShopService.of(get_tree())
	if svc == null:
		return
	# BUG-235：统一商店每行带自己所属货架的 path_id；缺省时退回代表店，
	# 兼容旧商人 / GM 摆摊的调用。购买通道仍是 purchase_gateway / _srv_shop（C3），
	# 方法表两端不变，只把 server_path 换成行所属货架，账本落在正确 path_id（C4）。
	var local_path := path_id
	if local_path <= 0:
		var shop := _shop()
		local_path = 0 if shop == null else shop.path_id
	if local_path <= 0:
		return
	# NET-13：纯客户端不落账，转「请求-结算」—— 服务器按到达顺序裁决，
	# 两个人同时买最后一件只有一份成交（不超卖）。
	var ns := NetService.of(get_tree())
	if ns != null and not NetDefs.simulates(ns.role) and not svc.catalog_received:
		_pending_buy = [item_id, type_id, local_path]
		_catalog_wait = true
		_say("正在同步服务器商品目录…")
		ns.request_shop_catalog(true)
		_refresh()
		return
	var server_path := svc.authoritative_path_for(local_path)
	if ns != null and ns.request_shop("buy",
			[server_path, item_id, _qty, type_id,
				svc.authoritative_sig if svc.catalog_received else ""]) != null:
		_say("已提交请求，等服务器结算…")
		return
	if ns != null and not NetDefs.simulates(ns.role):
		_say(ShopService.reason_text("disconnected"))
		return
	var res := PURCHASE_GATEWAY.shop_buy(get_tree(), server_path, item_id, _qty,
		type_id, svc.authoritative_sig if svc.catalog_received else "", _inv())
	_say(_buy_text(res))
	_refresh()


func _buy_text(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		var msg := str(res.get("message", ""))
		return msg if msg != "" else ShopService.reason_text(str(res.get("reason", "")))
	return "买入 %d 个，花了 %d" % [int(res.get("bought", 0)), int(res.get("price", 0))]


## BUG-247：卖出成交专用文案，与买入 _buy_text 彻底分开，杜绝方向混淆。
## 根因：卖出回执带空 `reason` 键（shop_service.sell 返回 {ok,sold,price,reason:""}），
## 旧 _on_shop_result 的买入分支 `res.has("bought") or res.has("reason")` 会先命中，
## 再被 _buy_text 读成「买入 0 个，花了 xxxx」。
## 失败优先用服务器 message，否则「卖不掉：原因」+ _sell_reason；成功读 sold / price 报「获得」。
## _on_sell（本地结算）与 _on_shop_result（联机回执）共用此函数，消除两处文案维护。
func _sell_text(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		var msg := str(res.get("message", ""))
		return msg if msg != "" else "卖不掉：%s" % _sell_reason(str(res.get("reason", "")))
	return "卖出 %d 个，获得 %d" % [int(res.get("sold", 0)), int(res.get("price", 0))]


## 联机客户端用服务器目录里的展示字段；单机 / 主机仍读真实 ItemData。
## 两者都缺时返回空，调用方跳过这一行，避免再出现“有货但界面空白”。
func _item_view(svc: ShopService, shop: ShopData, item_id: String) -> Dictionary:
	if svc != null and svc.catalog_received:
		var auth: Dictionary = (svc.authoritative_items.get(item_id, {}) as Dictionary)
		if not auth.is_empty():
			return auth
		var row: Dictionary = svc._authoritative_row(shop.path_id, item_id)
		if not row.is_empty():
			return row
	var d := ItemRegistry.item_by_id(item_id)
	if d == null:
		return {}
	return {"name": d.display_label(), "category": int(d.category),
		"value": d.value, "price_factor": 1.0}


func _item_price(view: Dictionary, entry: ShopEntryData, shop: ShopData) -> int:
	var value := int(view.get("value", 1))
	var factor := float(view.get("price_factor",
		entry.price_factor if entry != null else 1.0))
	return int(floor(float(value) * factor))


## ---------------- 车库页（VEH.4）----------------

func _fill_vehicle_left() -> void:
	var svc := VehicleShopService.of(get_tree())
	var ids := _vehicle_offer_ids()
	_section(_left, "可提车辆 %d 款" % ids.size())
	if svc == null:
		_left.add_child(_label("  （场景里没有车库服务）", 14))
		return
	if not _can_trade_here():
		_left.add_child(_label("  这是%s的商人，不能交易" % FactionDefs.display_name(
			_merchant_faction()), 15))
	var team := FactionDefs.faction_of(_player)
	if ids.is_empty():
		_left.add_child(_label("  这一轮没有可提车辆", 14))
	else:
		for id in ids:
			var d := VehicleDefs.get_def(id)
			if d.is_empty():
				continue
			var seats := (d.get("seats", []) as Array).size()
			var line := "  %s　座 %d　箱 %d　%d 金币" % [
				VehicleDefs.def_name(id), seats, int(d.get("trunk", 0)),
				_vehicle_price(id)]
			var n := svc.owned_count(team, id)
			if n > 0:
				line += "　本队 %d 台" % n
			var row := _row(_left, line)
			_btn(row, "看", _on_vselect.bind(id), true)
			_btn(row, "提车", _on_vehicle_buy.bind(id), _can_trade_here())
	# C3 ｜ 折价卖出：本队名下的活车一行一台，和提车目录同一块车库页。
	# 避让小地图由 UiSafeArea.apply_full_rect(root) 统一处理，这里只加行。
	var mine := svc.owned(team)
	_section(_left, "本队车辆（折价回收 %d 台）" % mine.size())
	if mine.is_empty():
		_left.add_child(_label("  （还没有本队的车）", 14))
	for v in mine:
		var did := str(v.get("def_id"))
		var paid := int(v.get_meta(VehicleShopService.META_BUY_PRICE,
			VehicleShopService.price_for(did)))
		var refund := int(floor(float(paid) * LogiVehicleBridge.SALVAGE_RATIO))
		var row2 := _row(_left, "  %s　折价 %d 金币" % [
			VehicleDefs.def_name(did), refund])
		_btn(row2, "折价卖出", _on_vehicle_sell.bind(v),
			_can_trade_here() and _sell_allowed())


func _fill_vehicle_right() -> void:
	_section(_right, "提车")
	var svc := VehicleShopService.of(get_tree())
	if svc == null:
		return
	if _vsel == "":
		_right.add_child(_label("  左边点「看」，再看这一档的细节。", 14))
	else:
		var d := VehicleDefs.get_def(_vsel)
		var l := _label("  %s" % VehicleDefs.def_name(_vsel), 16)
		_right.add_child(l)
		_right.add_child(_label("  价 %d 金币" % _vehicle_price(_vsel), 14))
		_right.add_child(_label("  落点：%s" % ("安全区机坪（坪上有人就提不出来）"
			if VehicleShopService.is_flight(_vsel) else "安全区车位（位满就提不出来）"), 14))
		_right.add_child(_label("  归属：队伍资产，同阵营都能开", 14))
		var ops := _row(_right, "")
		_btn(ops, "提这一台", _on_vehicle_buy.bind(_vsel), _can_trade_here())
	if not _can_trade_here():
		_right.add_child(_label("  只在本阵营的商人处提车。", 14))
	# 这台车不是物品：买了不进背包，直接落在安全区里
	_right.add_child(_label("  钱走金币账户（死亡不清零），这一局的车不跨局。", 13))


func _on_vehicle_buy(def_id: String) -> void:
	var svc := VehicleShopService.of(get_tree())
	if svc == null or _player == null:
		return
	if not _can_trade_here():
		_say("这是%s的商人，不能交易" % FactionDefs.display_name(_merchant_faction()))
		return
	# BUG-235：统一商店的「车库」页签也要找到 900001 载具货架，
	# 让提车价 / 结算仍走 buy_from_shop 的真源（C1 / C7 保留车库功能）。
	var shop := _shop()
	for one in _unified_shops():
		if one != null and one.is_vehicle_shop():
			shop = one
			break
	var shop_path := 0
	if shop != null and shop.is_vehicle_shop():
		var shop_svc := ShopService.of(get_tree())
		if shop_svc != null:
			shop_path = shop_svc.authoritative_path_for(shop.path_id)
		else:
			shop_path = shop.path_id
	# NET-13：纯客户端不落账 —— 提车要在权威侧刷，否则两个人各刷一台。
	var ns := NetService.of(get_tree())
	var vshop_svc := ShopService.of(get_tree())
	var vsig := vshop_svc.authoritative_sig \
		if vshop_svc != null and vshop_svc.catalog_received else ""
	if ns != null and ns.request_shop("vehicle_buy", [def_id, shop_path, vsig]) != null:
		_say("已提交提车请求，等服务器结算…")
		return
	if ns != null and not NetDefs.simulates(ns.role):
		_say(ShopService.reason_text("disconnected"))
		return
	# C1：货架摊 / 老车库只是两个入口，服务侧都收敛到同一个 `_settle()`
	# （同一货架价、同一账本、同一归属 meta、同一次落盘）。
	var ssvc := ShopService.of(get_tree())
	var sig := ssvc.authoritative_sig if ssvc != null and ssvc.catalog_received else ""
	var res := PURCHASE_GATEWAY.vehicle_buy(get_tree(), shop_path, def_id, _player,
		sig)
	_say(_vehicle_text(res))
	_refresh()


## C3 ｜ 折价卖出：按钮只出现在车库页的本队车辆行里，账 / 车 / 钱由服务收口。
func _on_vehicle_sell(v: Node) -> void:
	var svc := VehicleShopService.of(get_tree())
	if svc == null or _player == null:
		return
	if not _can_trade_here():
		_say("这是%s的商人，不能交易" % FactionDefs.display_name(_merchant_faction()))
		return
	if not _sell_allowed():
		_say("联机折价卖出暂未接入，回单机 / 主机再卖")
		return
	_say(_vehicle_sell_text(svc.sell(v, _player)))
	_refresh()


## 联机纯客户端先禁用：NET-13 还没有 vehicle_sell 分支，本地卖会造成两端账不一致。
func _sell_allowed() -> bool:
	var ns := NetService.of(get_tree())
	return ns == null or bool(NetDefs.simulates(ns.role))


func _vehicle_sell_text(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		return VehicleShopService.reason_text(str(res.get("reason", "")))
	return "折价卖出%s，收回 %d" % [
		VehicleDefs.def_name(str(res.get("def_id", ""))), int(res.get("price", 0))]


func _vehicle_text(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		return VehicleShopService.reason_text(str(res.get("reason", "")))
	var head := "提走%s，花了 %d" % [
		VehicleDefs.def_name(str(res.get("def_id", ""))), int(res.get("price", 0))]
	# BUG.54 ｜ 服务器回执带刷新点条目与实际坐标时，把「车停在哪」直接写出来；
	# 老服不带这些键时保持原文案，混版联机不报错。
	var sid := str(res.get("spot_id", ""))
	if sid == "":
		return head
	var p := res.get("pos", Vector3.ZERO) as Vector3
	var off := float(res.get("offset_m", 0.0))
	return "%s｜刷新点 %s：(%.0f, %.0f)，距提车位约 %.0f m%s" % [
		head, sid, p.x, p.z, off,
		"（首选点被占，已改停）" if bool(res.get("relocated", false)) else ""]


func _on_sell(index: int) -> void:
	var svc := ShopService.of(get_tree())
	var shop := _shop()
	if svc == null or shop == null:
		return
	var inv := _inv()
	var want := 0
	var s := inv.backpack.get_stack(index)
	if s != null:
		want = s.count if _qty == QTY_MAX else mini(_qty, s.count)
	var ns := NetService.of(get_tree())
	var server_path := svc.authoritative_path_for(shop.path_id)
	if ns != null and ns.request_shop("sell", [server_path, index, want]) != null:
		_say("已提交请求，等服务器结算…")
		return
	# BUG-247：本地结算与联机回执共用 _sell_text，卖出统一报「卖出 N 个，获得 X」。
	var res := svc.sell(shop, inv, index, want)
	_say(_sell_text(res))
	_refresh()


func _sell_reason(why: String) -> String:
	match why:
		"sticky":
			return "受保护物品不能卖"
		"empty":
			return "这一格是空的"
	return why


func _on_repair(index: int) -> void:
	var svc := ShopService.of(get_tree())
	if svc == null:
		return
	var ns := NetService.of(get_tree())
	if ns != null and ns.request_shop("repair", [index]) != null:
		_say("已提交请求，等服务器结算…")
		return
	_say("修好了" if svc.repair(_inv(), index) else "修不了（钱不够 / 没得修）")
	_refresh()


func _ready() -> void:
	# NET-13：服务器结算回执 → 刷新货架 / 钱数（请求的按钮反馈已在提交时给过）。
	var ns := NetService.of(get_tree())
	if ns != null:
		ns.shop_result.connect(_on_shop_result)
		ns.shop_catalog_ready.connect(_on_shop_catalog)


func _on_shop_result(_req: int, res: Dictionary, _money: int) -> void:
	if not is_visible_in_tree() or res.is_empty():
		return
	if str(res.get("reason", "")) == "catalog_stale":
		_say(ShopService.reason_text("catalog_stale"))
		var ns := NetService.of(get_tree())
		if ns != null:
			ns.request_shop_catalog(true)
		return
	# 提车回执带 `def_id`（道具 / 维修都不带），认这个键，不要靠判断当前页签 ——
	# 服务器回执可能比玩家切页晚一帧。
	if res.has("def_id"):
		_say(_vehicle_text(res))
		_refresh()
		return
	# BUG-247：卖出回执带空 `reason` 键（shop_service.sell 的 {ok,sold,price,reason:""}），
	# 旧顺序里买入分支 `res.has("bought") or res.has("reason")` 会先把卖出吃掉，
	# 再被 _buy_text 读成「买入 0 个，花了 xxxx」。故卖出分支必须排在买入之前；
	# 买入（带 bought）、维修（仅带 ok）都不带 sold，前移不会截走它们。
	if res.has("sold"):
		_say(_sell_text(res))
	elif res.has("bought") or res.has("reason"):
		if res.has("stock_after") and res.has("shop_path"):
			var svc := ShopService.of(get_tree())
			if svc != null:
				svc.apply_authoritative_stock(int(res.get("shop_path", 0)),
					str(res.get("item_id", "")), int(res.get("stock_after", 0)))
		_say(_buy_text(res))
	elif res.has("ok"):
		_say("修好了" if bool(res.get("ok", false)) else "修不了（钱不够 / 没得修）")
	_refresh()


func _ensure_catalog() -> void:
	var ns := NetService.of(get_tree())
	var svc := ShopService.of(get_tree())
	if ns == null or svc == null or NetDefs.simulates(ns.role):
		_catalog_wait = false
		return
	if svc.catalog_received:
		_catalog_wait = false
		return
	_catalog_wait = true
	_say("正在同步服务器商品目录…")
	ns.request_shop_catalog(true)


func _on_shop_catalog(_sig: String, _shop_count: int) -> void:
	_catalog_wait = false
	if _sig == "":
		_pending_buy.clear()
		_say("商品目录同步失败，请确认服务器已更新后重试")
		_refresh()
		return
	if not _pending_buy.is_empty():
		var pending := _pending_buy.duplicate()
		_pending_buy.clear()
		call_deferred("_on_buy", str(pending[0]), int(pending[1]),
			int(pending[2]) if pending.size() > 2 else 0)
	_refresh()


func _on_accept(id: int) -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		return
	var q := QuestRegistry.by_id(id)
	if qs.accept(id):
		_sel = id
		_say("接下了「%s」" % q.label())
	else:
		_say("接不了（还没解锁 / 已经在跑了）")
	_refresh()


func _on_submit(id: int) -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		return
	var q := QuestRegistry.by_id(id)
	var res := qs.submit(id)
	if bool(res.get("ok", false)):
		_say("「%s」完成，奖励已发" % q.label())
	else:
		_say("交不了：%s" % str(res.get("why", "")))
	_refresh()


func _on_force(id: int) -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		return
	var q := QuestRegistry.by_id(id)
	var res := qs.force_complete(id)
	if bool(res.get("ok", false)):
		_say("「%s」手动交付完成" % q.label())
	else:
		_say("交不了：%s" % str(res.get("why", "")))
	_refresh()


func _on_abandon(id: int) -> void:
	var qs := QuestService.of(get_tree())
	if qs == null:
		return
	var q := QuestRegistry.by_id(id)
	_say("放弃了「%s」（可以再接）" % q.label() if qs.abandon(id) else "放弃失败")
	_refresh()


func _say(text: String) -> void:
	_msg = text
	if _msg_label != null:
		_msg_label.text = text


# ---------------------------------------------------------------- 小工具

## BUG-235：统一商人 -> 全部货架（ShopRegistry.by_merchant 的 unified 分支）；
## 老商人 / GM 摆摊 / 自检替身仍是单店，走原来的 _shop()，不破坏既有入口。
func _unified_shops() -> Array[ShopData]:
	if _merchant != null and is_instance_valid(_merchant) \
			and _merchant.merchant_id == ShopRegistryScript.UNIFIED_MERCHANT_ID:
		return ShopRegistryScript.by_merchant(ShopRegistryScript.UNIFIED_MERCHANT_ID)
	var one := _shop()
	var out: Array[ShopData] = []
	if one != null:
		out.append(one)
	return out


## BUG-235：类别页签清单 —— 取统一商店当前在架商品实际出现的
## ItemDefs.Category，按枚举顺序排列；联机客户端以权威目录的 category 为准。
func _available_categories() -> Array[int]:
	var svc := ShopService.of(get_tree())
	var seen := {}
	if svc != null:
		for one in _unified_shops():
			for e in svc.visible_entries(one):
				var view := _item_view(svc, one, e.item_id)
				seen[int(view.get("category", ItemDefsScript.Category.OTHER))] = true
	var out: Array[int] = []
	for cat in ItemDefsScript.CATEGORY_NAMES.keys():
		if seen.has(int(cat)):
			out.append(int(cat))
	return out


## BUG-235：当前类别页签的显示名（标题 / 货架抬头 / 状态栏共用）。
func _category_label() -> String:
	if _category == CAT_ALL:
		return "全部物品"
	return ItemDefsScript.category_name(_category)


func _shop() -> ShopData:
	if _merchant == null or not is_instance_valid(_merchant):
		return null
	return _merchant.shop()


## 摊子属于哪边；空串 = 不限阵营（老车库 / GM 摆的摊）。
func _merchant_faction() -> String:
	if _merchant == null or not is_instance_valid(_merchant):
		return ""
	return _merchant.faction


## 本阵营才能在本阵营车商处提车；没有阵营的人（GM / 自检替身）不拦。
func _can_trade_here() -> bool:
	var theirs := _merchant_faction()
	if theirs == "":
		return true
	var mine := FactionDefs.faction_of(_player)
	return mine == "" or mine == theirs


## C1 ｜ 车库页目录只认服务全集 `VehicleShopService.catalog()`：货架车商和
## 老车库两套摆点看到的是同一份清单，不再各读一张表。
func _vehicle_offer_ids() -> Array[String]:
	var out: Array[String] = []
	for id in VehicleShopService.catalog():
		if not VehicleDefs.get_def(id).is_empty():
			out.append(id)
	return out


## C1 ｜ 展示价与结算价同走 `price_for()`：900001 货架的 vehicle_entries
## 是价格真源，货架没列的新档位才由服务价目表兜底，不可能显示一套、扣另一套。
func _vehicle_price(def_id: String) -> int:
	var ssvc := ShopService.of(get_tree())
	if ssvc != null and ssvc.catalog_received \
			and ssvc.authoritative_rows.has(str(VehicleShopService.VEHICLE_SHOP_PATH)):
		var row: Dictionary = ssvc.authoritative_rows.get(
			str(VehicleShopService.VEHICLE_SHOP_PATH), {}) as Dictionary
		var vehicles: Dictionary = row.get("vehicles", {}) as Dictionary
		var v: Dictionary = vehicles.get(def_id, {}) as Dictionary
		if int(v.get("price", 0)) > 0:
			return int(v.get("price", 0))
	return VehicleShopService.price_for(def_id)


func _inv() -> InventoryComponent:
	if _player == null or not is_instance_valid(_player):
		return null
	if _player.has_method("get_inventory"):
		return _player.get_inventory() as InventoryComponent
	return null


func _used_cells(inv: InventoryComponent) -> int:
	var n := 0
	for i in inv.backpack.capacity:
		var s := inv.backpack.get_stack(i)
		if s != null and not s.is_empty():
			n += 1
	return n


func _vbox() -> VBoxContainer:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 4)
	return v


func _section(box: VBoxContainer, text: String) -> void:
	var l := _label(text, 18)
	l.modulate = Color(1.0, 0.84, 0.30)
	box.add_child(l)


func _row(box: VBoxContainer, text: String, tex: Texture2D = null) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	box.add_child(h)
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.custom_minimum_size = Vector2(22.0, 22.0)
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		h.add_child(pic)
	if text == "":
		return h
	var l := _label(text, 15)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.add_child(l)
	return h


func _btn(parent: Node, text: String, cb: Callable, enabled := true) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 14)
	b.disabled = not enabled
	if enabled:
		b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


func _clear(box: Node) -> void:
	if box == null:
		return
	for c in box.get_children():
		c.queue_free()
