extends Node3D
## SYS.4 商店与经济（S-18 / S-19）真机烟雾测试。
##
## 不搭替身：跑**真实主场景**（真地形 + 真玩家 + 真 ShopService + 真
## 商人实体 + 真 TraderPanel），只做三件事：
##   ① 导表数字对不对（33 家店 / 2293 行物品货架 / 66 个摆点 / 2 个统一商人实体）
##   ② 成交价是不是照搬本体的 floor(原价 × 系数)，不掺通胀调节
##   ③ 买 / 卖 / 拒售受保护物品 / 修 / 刷新这一圈账走得通
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/sys4_shop_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
## 导表验收数字（gen_shop_data.gd 跑出来的真实值）
const WANT_SHOPS := 33
## BUG.2 之后，导表不再把 372 条“本作没有对应物品资源”的行写成空 item_id；
## 仓库表本体是 1921 行。BUG.40 修复模块件重复注入后，三处武器商各注入
## 61 个唯一配件（不是 109 个含重复 id），运行时总行数为 1921 + 183 = 2104。
const WANT_ENTRIES := 2104
const WANT_SITES := 66
## BUG-235：世界商人实体按阵营合并成 1 个统一商人（每阵营 1 个，共 2 个）；
## 摆点表 sites 仍是 66 条记录，只是运行时不再为每个 site 生成实体。
const WANT_WORLD_MERCHANTS := 2
## 对拍抽样条数
const PRICE_SAMPLES := 20
## BUG-235：统一商人的 merchant_id 统一为 Merchant_Unified，label() 取货架中文名，
## 不再有"查不到中文名就回退原文 id"的旧店，故回退白名单为空（其余仍按
## 用户锁定的还原口径：查不到就显示原文 id，不瞎编中文名）。
const FALLBACK_MERCHANTS: Array[String] = []

var _asserts := 0
var _fails := 0
var _player: Player = null
var _svc: ShopService = null
var _inv: InventoryComponent = null
var _merchant: ShopMerchant = null
## 有货的商人（前几个）。④ 里挨个试：有的摆点会和补给点/箱子挨在一起，
## E 被别的交互吃掉不算 bug，换一家再试，全试不出来才是真坏了。
var _candidates: Array[ShopMerchant] = []


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	# 主场景要几帧才把玩家、商人、面板都挂好
	await _sec(3.0)
	if not _gather():
		get_tree().quit(1)
		return
	_phase_table()
	_phase_world()
	_phase_price()
	await _phase_panel()
	_phase_trade()
	_phase_no_item()
	_phase_repair()
	_phase_refresh()
	print("[sys4-shop-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = ShopService.of(get_tree())
	if _player != null:
		_inv = _player.get_inventory()
	var sites := get_tree().get_nodes_in_group("shop_site")
	for n in sites:
		var m := n as ShopMerchant
		if m == null or m.shop() == null:
			continue
		# 本体里有 4 家是空货架（Albert / Merchant_Test / Tomson /
		# Merchant_MingChao），拿它们测不了买卖，所以要挑一家真有货的
		if _svc != null and _svc.visible_entries(m.shop()).is_empty():
			continue
		if _candidates.size() < 8:
			_candidates.append(m)
	if not _candidates.is_empty():
		_merchant = _candidates[0]
	print("[sys4-shop-smoke] 捞到：玩家=%s 背包=%s ShopService=%s 商人=%s"
		% [str(_player != null), str(_inv != null), str(_svc != null),
			str(_merchant != null)])
	if _player == null or _inv == null or _svc == null or _merchant == null:
		print("[sys4-shop-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- ① 导表

func _phase_table() -> void:
	print("[sys4-shop-smoke] --- ① 导表数字 ---")
	var shops := ShopRegistry.all()
	var n := 0
	for s in shops:
		if s != null:
			n += 1
	_check("商店 %d 家" % WANT_SHOPS, n == WANT_SHOPS, "实际 %d" % n)
	var entries := ShopRegistry.entry_count()
	_check("货架 %d 行" % WANT_ENTRIES, entries == WANT_ENTRIES,
		"实际 %d" % entries)
	var sites := ShopRegistry.sites()
	var ns := 0 if sites == null else sites.sites.size()
	_check("摆点 %d 个（两安全区各一套）" % WANT_SITES, ns == WANT_SITES,
		"实际 %d" % ns)


# ---------------------------------------------------------------- ② 世界实体

func _phase_world() -> void:
	print("[sys4-shop-smoke] --- ② 世界商人实体 ---")
	var all := get_tree().get_nodes_in_group("shop_site")
	_check("场上统一商人实体 %d 个" % WANT_WORLD_MERCHANTS,
		all.size() == WANT_WORLD_MERCHANTS,
		"实际 %d" % all.size())
	# BUG-235：每阵营只建 1 个统一商人实体，按阵营分组应各 1 个、共 2 个。
	var per: Dictionary = {}
	for n in all:
		var m := n as ShopMerchant
		if m == null:
			continue
		per[m.faction] = int(per.get(m.faction, 0)) + 1
	_check("两阵营各 1 个统一商人实体（共 2 个）",
		per.size() == WANT_WORLD_MERCHANTS
			and per.values().all(func(v): return int(v) == 1),
		"%d 个阵营 ｜ 每阵营 %s 个" % [per.size(), str(per.values())])
	var named := 0
	var fallback: Array[String] = []
	for n in all:
		var m := n as ShopMerchant
		if m == null:
			continue
		if m.label() != "" and m.label() != m.merchant_id:
			named += 1
		else:
			# 回退成原文 id 的必须是审计记录过的那几家，多一家都算漏翻
			if not fallback.has(m.merchant_id):
				fallback.append(m.merchant_id)
	fallback.sort()
	var want := FALLBACK_MERCHANTS.duplicate()
	want.sort()
	_check("%d/%d 商人有中文名，其余回退原文 id 且都在审计里"
		% [all.size() - 2 * FALLBACK_MERCHANTS.size(), all.size()],
		named == all.size() - 2 * FALLBACK_MERCHANTS.size()
			and fallback == want,
		"%d/%d 有名字 ｜ 回退 %s" % [named, all.size(), str(fallback)])


# ---------------------------------------------------------------- ③ 价格对拍

## 随机抽 20 行，把 `ShopDefs.convert_price` 的结果和"照本体公式手算一遍"
## 对拍。用户锁定"价格照搬 IL、不做 S-20 通胀调节"，所以两边必须逐元相等。
func _phase_price() -> void:
	print("[sys4-shop-smoke] --- ③ 价格对拍（%d 行） ---" % PRICE_SAMPLES)
	var rows: Array = []
	for s in ShopRegistry.all():
		if s == null:
			continue
		for e in s.entries:
			var ent := e as ShopEntryData
			if ent == null or ent.item_id == "":
				continue
			if ItemRegistry.item_by_id(ent.item_id) == null:
				continue
			rows.append([s, ent])
	_check("能拿来算价的行 > 0", rows.size() > 0, "%d 行" % rows.size())
	var bad := 0
	var sample := ""
	for k in PRICE_SAMPLES:
		if rows.is_empty():
			break
		var pick: Array = rows[randi() % rows.size()] as Array
		var shop := pick[0] as ShopData
		var ent := pick[1] as ShopEntryData
		var d := ItemRegistry.item_by_id(ent.item_id)
		var cnt := 1 + randi() % 3
		var got_buy := ShopDefs.convert_price(d.value, cnt, ent, shop, false)
		var want_buy := int(floor(float(d.value * cnt) * ent.price_factor))
		var got_sell := ShopDefs.convert_price(
			d.value, cnt, shop.entry_for(d.id), shop, true)
		var want_sell := int(floor(float(d.value * cnt) * shop.sell_factor))
		if got_buy != want_buy or got_sell != want_sell:
			bad += 1
		if k == 0:
			sample = "%s ×%d：买 %d / 卖 %d（原价 %d，行系数 %.2f，店回收 %.2f）" % [
				d.display_name, cnt, got_buy, got_sell, d.value,
				ent.price_factor, shop.sell_factor]
	_check("买价 = floor(原价 × 行系数)、卖价 = floor(原价 × 店回收系数)",
		bad == 0, "%d/%d 行不一致 ｜ 例：%s" % [bad, PRICE_SAMPLES, sample])
	_check("好感度开关默认关，系数恒 1.0", ShopDefs.favor_factor() == 1.0,
		"%.2f" % ShopDefs.favor_factor())


# ---------------------------------------------------------------- ④ 面板开关

func _phase_panel() -> void:
	print("[sys4-shop-smoke] --- ④ 站在商人前按 E ---")
	var opened := false
	var near_ok := false
	var tries := 0
	for m in _candidates:
		tries += 1
		_merchant = m
		var p := m.global_position
		GmPanel.teleport_to(_player, Vector2(p.x + 2.0, p.z + 2.0))
		await _sec(0.8)
		var d := _player.global_position.distance_to(m.global_position)
		if d > m.reach():
			continue
		near_ok = true
		Input.action_press("interact")
		await get_tree().process_frame
		await get_tree().process_frame
		Input.action_release("interact")
		await get_tree().process_frame
		if TraderPanel.is_open and TraderPanel.current != null:
			opened = true
			break
		# 这一下 E 被别的近处交互（补给点/箱子）吃掉了，换一家
		print("  （%s 这一下 E 没落到交易上，换一家；近处站点=%s）"
			% [m.label(), str(_player.call("_logi_near"))])
	_check("传送到商人跟前（够得着 %.0f m）" % (_merchant.reach()
		if _merchant != null else 0.0), near_ok, "试了 %d 家" % tries)
	_check("按 E 打开商人面板（默认落在交易页）",
		opened and TraderPanel.current != null,
		"is_open=%s" % str(TraderPanel.is_open))
	if TraderPanel.current != null:
		_check("面板认到了这一家店",
			TraderPanel.current.title_text().contains(_merchant.label()),
			TraderPanel.current.title_text())
		TraderPanel.current.open_quests()
		_check("页签切到任务板不塌", TraderPanel.is_open,
			TraderPanel.current.title_text())
		TraderPanel.current.close()
	_check("再按一次 E 关面板", not TraderPanel.is_open, "")


# ---------------------------------------------------------------- ⑤ 买卖

func _phase_trade() -> void:
	print("[sys4-shop-smoke] --- ⑤ 买 / 卖 / 受保护物品 ---")
	var shop := _merchant.shop()
	var rows := _svc.visible_entries(shop)
	_check("这一家有货在架", rows.size() > 0, "%d 件" % rows.size())
	# 挑一件买得起、包里放得下的
	_inv.money = 1000000
	var target := ""
	var price := 0
	var stock_before := 0
	for e in rows:
		var ent := e as ShopEntryData
		var d := ItemRegistry.item_by_id(ent.item_id)
		if d == null or d.sticky:
			continue
		var st := _svc.stock_of(shop.path_id, ent.item_id)
		if st <= 0:
			continue
		target = ent.item_id
		price = ShopDefs.convert_price(d.value, 1, ent, shop, false)
		stock_before = st
		break
	_check("挑到一件能买的货", target != "", target)
	if target == "":
		return
	var money_before := _inv.money
	var have_before := _inv.backpack.count_of_id(target)
	var res := _svc.buy(shop, _inv, target, 1)
	_check("买入成功", bool(res.get("ok", false)), str(res))
	if not bool(res.get("ok", false)):
		return
	_check("扣钱 = 成交价 %d" % int(res.get("price", 0)),
		_inv.money == money_before - int(res.get("price", 0)),
		"%d → %d" % [money_before, _inv.money])
	_check("进包 1 个",
		_inv.backpack.count_of_id(target) == have_before
			+ int(res.get("bought", 0)),
		"%d → %d" % [have_before, _inv.backpack.count_of_id(target)])
	_check("库存减 1",
		_svc.stock_of(shop.path_id, target) == stock_before
			- int(res.get("bought", 0)),
		"%d → %d" % [stock_before, _svc.stock_of(shop.path_id, target)])
	_check("成交价就是对拍出来的那个数", int(res.get("price", 0)) == price,
		"%d vs %d" % [int(res.get("price", 0)), price])

	# 卖回去：先找到它落在哪一格
	var idx := -1
	for i in _inv.backpack.capacity:
		var s := _inv.backpack.get_stack(i)
		if s != null and s.data != null and s.data.id == target:
			idx = i
			break
	_check("买进来的东西找得到", idx >= 0, "格 %d" % idx)
	if idx < 0:
		return
	var m2 := _inv.money
	var sell_res := _svc.sell(shop, _inv, idx, 0)
	_check("卖出成功", bool(sell_res.get("ok", false)), str(sell_res))
	_check("卖出按店回收系数折价进账",
		_inv.money == m2 + int(sell_res.get("price", 0))
		and int(sell_res.get("price", 0)) <= price,
		"买 %d → 卖 %d" % [price, int(sell_res.get("price", 0))])

	# 受保护物品：本体 `Sell` 里 sticky 直接拒
	var sticky_data: ItemData = null
	for d in ItemRegistry.items():
		if d != null and d.sticky:
			sticky_data = d
			break
	if sticky_data != null:
		var left := _inv.backpack.add(sticky_data, 1)
		if left == 0:
			var si := -1
			for i in _inv.backpack.capacity:
				var s := _inv.backpack.get_stack(i)
				if s != null and s.data != null and s.data.id == sticky_data.id:
					si = i
					break
			if si >= 0:
				var r := _svc.sell(shop, _inv, si, 0)
				_check("受保护物品（%s）卖不掉" % sticky_data.display_name,
					not bool(r.get("ok", false))
					and str(r.get("reason", "")) == "sticky", str(r))
				_inv.backpack.take_from(si, 1)
		else:
			print("  （包塞不下，跳过受保护物品那条）")
	else:
		print("  （物品表里没有受保护物品，跳过那条）")


# ---------------------------------------------------------------- ⑤b no_item 注入

## BUG.2：真表 0 问题；再往一张合成坏表里注入未知 id / 空 id，
## 确认购买分支给出 `no_item` 且钱包、库存逐项守恒。
func _phase_no_item() -> void:
	print("[sys4-shop-smoke] --- ⑤b no_item 门禁与守恒 ---")
	var problems := ShopRegistry.validate()
	_check("真商店表 0 条空 / 未知 / 重复 / 缺价", problems.is_empty(),
		str(problems.slice(0, 6)))
	var item: ItemData = null
	for d in ItemRegistry.items():
		if d != null and not d.sticky:
			item = d
			break
	if item == null:
		_check("物品表有可用物品", false)
		return
	var bad := ShopData.new()
	bad.path_id = 999998
	bad.merchant_id = "NoItemInject"
	var missing := ShopEntryData.new()
	missing.item_id = "missing_bug2_item"
	missing.type_id = 900099
	missing.max_stock = 1
	missing.price_factor = 1.0
	bad.entries.append(missing)
	_svc._fill_full(bad)
	_inv.money = 100000
	var money0 := _inv.money
	var stock0 := _svc.stock_of(bad.path_id, missing.item_id)
	var res := _svc.buy(bad, _inv, missing.item_id, 1)
	_check("未知商品返回 no_item", not bool(res.get("ok", false))
		and str(res.get("reason", "")) == "no_item", str(res))
	_check("no_item 不扣钱", _inv.money == money0, "%d → %d" % [money0, _inv.money])
	_check("no_item 不扣库存", _svc.stock_of(bad.path_id, missing.item_id) == stock0,
		"%d → %d" % [stock0, _svc.stock_of(bad.path_id, missing.item_id)])
	var miss := _svc.buy(_merchant.shop(), _inv, "not_in_this_shop", 1)
	_check("不在本店返回可读分支 not_selling",
		not bool(miss.get("ok", false))
		and str(miss.get("reason", "")) == "not_selling", str(miss))


# ---------------------------------------------------------------- ⑥ 维修

func _phase_repair() -> void:
	print("[sys4-shop-smoke] --- ⑥ 维修 ---")
	var idx := -1
	for i in _inv.backpack.capacity:
		var s := _inv.backpack.get_stack(i)
		if s == null or s.data == null:
			continue
		if _inv.can_repair(s):
			idx = i
			break
	# 起步包里不一定有带耐久的东西（⑤ 买的那件多半是一次性杂物），
	# 那就自己去货架上挑一件能修的买下来，别把维修整段跳过
	if idx < 0:
		idx = _buy_repairable()
	if idx < 0:
		print("  （货架上没有带耐久的东西，跳过）")
		return
	var s := _inv.backpack.get_stack(idx)
	s.durability = s.durability_cap() * 0.5
	_inv.money = 1000000
	var q := _svc.repair_quote(_inv, idx)
	var need := int(q.get("price", 0))
	var m_before := _inv.money
	_check("有损耗就有报价", need > 0, "修 %.0f/%.0f 要 %d" % [
		s.durability, s.durability_cap(), need])
	var ok := _svc.repair(_inv, idx)
	_check("修得动", ok, "")
	if ok:
		_check("花钱 = 报价", _inv.money == m_before - need,
			"%d → %d" % [m_before, _inv.money])
	_check("耐久修回来了（不再按原价算损耗）",
		_inv.backpack.get_stack(idx).durability > s.durability_cap() * 0.5,
		"%.1f / %.1f" % [_inv.backpack.get_stack(idx).durability,
			s.durability_cap()])


## 从任意一家有货的店里买一件带耐久的东西（枪/甲/近战），返回它落在哪一格。
func _buy_repairable() -> int:
	_inv.money = 1000000
	for shop in ShopRegistry.all():
		if shop == null:
			continue
		for e in _svc.visible_entries(shop):
			var ent := e as ShopEntryData
			if ent == null:
				continue
			var d := ItemRegistry.item_by_id(ent.item_id)
			if d == null or d.max_durability <= 0.0:
				continue
			var r := _svc.buy(shop, _inv, ent.item_id, 1)
			if not bool(r.get("ok", false)):
				continue
			for i in _inv.backpack.capacity:
				var s := _inv.backpack.get_stack(i)
				if s != null and s.data != null and s.data.id == d.id:
					return i
	return -1


# ---------------------------------------------------------------- ⑦ 刷新

func _phase_refresh() -> void:
	print("[sys4-shop-smoke] --- ⑦ 刷新 ---")
	var shop := _merchant.shop()
	var target := ""
	for e in _svc.visible_entries(shop):
		var ent := e as ShopEntryData
		if ent != null and _svc.stock_of(shop.path_id, ent.item_id) > 0:
			target = ent.item_id
			break
	if target == "":
		print("  （架上没东西可清，跳过）")
		return
	# 买空用例先把包腾空：前几段买/卖/修可能已经把格子塞满，
	# `buy(..., 9999)` 会因 bag_full 提前返回，库存当然归不了零。
	for i in _inv.backpack.capacity:
		var s := _inv.backpack.get_stack(i)
		if s != null and not s.is_empty():
			_inv.backpack.take_from(i, s.count)
	# 不可堆叠物品每次只能买 1 个，买空用例要反复买直到库存为 0；
	# 每次买前腾一格，避免非堆叠货把 9999 的数量夹成 1 后卡在 bag_full。
	for _k in 8:
		if _svc.stock_of(shop.path_id, target) <= 0:
			break
		for i in _inv.backpack.capacity:
			var s2 := _inv.backpack.get_stack(i)
			if s2 != null and not s2.is_empty():
				_inv.backpack.take_from(i, s2.count)
		_svc.buy(shop, _inv, target, 9999)
	_check("买空之后库存归零", _svc.stock_of(shop.path_id, target) == 0,
		"%d" % _svc.stock_of(shop.path_id, target))
	_svc.refresh(shop.path_id)
	_check("刷新把货架摆回来", _svc.stock_of(shop.path_id, target) > 0,
		"%d" % _svc.stock_of(shop.path_id, target))
	_svc.refresh_all()
	_check("全量刷新之后这家还有货",
		_svc.visible_entries(shop).size() > 0,
		"%d 件" % _svc.visible_entries(shop).size())


# ---------------------------------------------------------------- 小工具

func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
