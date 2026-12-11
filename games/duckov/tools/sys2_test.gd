extends Node
## SYS.2 背包与物品 S-06~S-12 的实测自检（headless 跑，不进主场景）。
##
## 只断言"原作有真值"或"本轮补进去的行为"：
##   S-06 网格 / 容量 / 负重 / 锁格语义 / 嵌套容器负重
##   S-07 标记（ItemWishlist）/ 一键存放 / 输入动作
##   S-08 快捷栏（武器排除 + 三分支使用）
##   S-09 使用读条 / 维修公式 / 分解空表
##   S-10 容器只收指定类别 / 搜索计时与逐格显形
##   S-11 掉落数量分布抽样对拍
##   S-12 尸体搜刮 / 换装 / 拖行
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/sys2_test.tscn

var _results: Array = []
var _failed: Array[String] = []


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	_s06_grid()
	_s07_mark_store()
	_s08_quick()
	_s09_use_repair()
	_s10_container_search()
	_s11_loot()
	_s12_corpse()
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[sys2] 断言=%d 失败=%d" % [_results.size(), _results.size() - passed])
	if not _failed.is_empty():
		print("[sys2] 失败项: %s" % "、".join(_failed))
	get_tree().quit(0 if _failed.is_empty() else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_results.append(ok)
	if not ok:
		_failed.append(name)
	print("[sys2] %-34s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _item(id: String) -> ItemData:
	return ItemRegistry.item_by_id(id)


## 一个干净的背包组件；`with_health` 时同挂一个血量组件（回血类物品要用）。
func _new_comp(with_health := false) -> InventoryComponent:
	var holder := Node.new()
	holder.name = "Holder"
	add_child(holder)
	if with_health:
		var hp := HealthComponent.new()
		hp.name = "Health"
		hp.base_max_health = ItemDefs.BASE_MAX_HEALTH
		holder.add_child(hp)
		hp.current_health = 20.0
	var comp := InventoryComponent.new()
	comp.name = "Inv"
	holder.add_child(comp)
	return comp


func _hp(comp: InventoryComponent) -> HealthComponent:
	if comp == null or comp.get_parent() == null:
		return null
	return comp.get_parent().get_node_or_null("Health") as HealthComponent


func _name_of(stack: ItemStack) -> String:
	return "" if stack == null or stack.data == null else stack.data.id


# ---------------------------------------------------------------- S-06

func _s06_grid() -> void:
	var comp := _new_comp(false)
	_check("S-06 起始 10 格", comp.capacity() == 10, "cap=%d" % comp.capacity())
	_check("S-06 负重上限 45kg", is_equal_approx(comp.max_weight(), 45.0),
		"max=%.1f" % comp.max_weight())
	_check("S-06 网格 5 列", comp.backpack.columns == 5, "col=%d" % comp.backpack.columns)
	_check("S-06 快捷栏 4 格", ItemDefs.QUICK_SLOTS == 4, "quick=%d" % ItemDefs.QUICK_SLOTS)
	comp.queue_free()

	var ammo := _item("ammo_ar_1")
	var c := _new_comp(false)
	c.pickup(ammo, 150)
	_check("S-06 150 发占 1 格", c.backpack.used_count() == 1
		and c.backpack.get_stack(0).count == 150,
		"cells=%d n=%d" % [c.backpack.used_count(), c.backpack.get_stack(0).count])
	c.pickup(ammo, 150)
	_check("S-06 300 发占 2 格（首格满堆）",
		c.backpack.used_count() == 2
		and c.backpack.get_stack(0).count == ammo.max_stack
		and c.backpack.get_stack(1).count == 300 - ammo.max_stack,
		"max_stack=%d a=%d b=%d" % [ammo.max_stack, c.backpack.get_stack(0).count,
			c.backpack.get_stack(1).count])
	c.queue_free()

	# 锁 = 只拦整理：并堆 / 排序跳过锁格，拾取与手动搬不受影响
	var c2 := _new_comp(false)
	var apple := _item("food_apple")
	c2.backpack.place_at(0, ItemStack.new(apple, 1))
	c2.backpack.place_at(1, ItemStack.new(apple, 1))
	c2.backpack.set_locked(0, true)
	var merged_locked := c2.backpack.auto_stack()
	_check("S-06 并堆跳过锁格", merged_locked == 0 and c2.backpack.used_count() == 2,
		"merged=%d cells=%d" % [merged_locked, c2.backpack.used_count()])
	c2.backpack.set_locked(0, false)
	var merged_free := c2.backpack.auto_stack()
	_check("S-06 解锁后正常并堆", merged_free == 1 and c2.backpack.used_count() == 1
		and c2.backpack.get_stack(0).count == 2,
		"merged=%d n=%d" % [merged_free, c2.backpack.get_stack(0).count])
	c2.queue_free()

	var c3 := _new_comp(false)
	var bandage := _item("med_bandage")
	var cash := _item("cash")
	c3.backpack.place_at(5, ItemStack.new(bandage, 1))
	c3.backpack.place_at(6, ItemStack.new(cash, 1))
	c3.backpack.set_locked(5, true)
	c3.sort(ItemDefs.SortMode.VALUE)
	_check("S-06 排序不动锁格", _name_of(c3.backpack.get_stack(5)) == "med_bandage"
		and c3.backpack.first_index_of(cash) == 0,
		"cell5=%s cash@%d" % [_name_of(c3.backpack.get_stack(5)),
			c3.backpack.first_index_of(cash)])
	c3.queue_free()

	var c4 := _new_comp(false)
	c4.backpack.set_locked(0, true)
	c4.pickup(bandage, 1)
	var in_locked := c4.backpack.get_stack(0)
	_check("S-06 拾取能进锁格", in_locked != null and not in_locked.is_empty(),
		"cell0=%s" % _name_of(in_locked))
	c4.move_cell(0, 4)
	_check("S-06 手动搬不受锁影响", c4.backpack.is_empty_cell(0)
		and _name_of(c4.backpack.get_stack(4)) == "med_bandage",
		"cell4=%s" % _name_of(c4.backpack.get_stack(4)))
	c4.queue_free()

	# 嵌套容器：负重递归算到容器里面的东西
	var c5 := _new_comp(false)
	var box := _item("container_m")
	c5.pickup(box, 1)
	var bstack := c5.backpack.get_stack(0)
	var inner := c5.container_for(bstack)
	_check("S-06 容器自带 16 格 4 列", inner != null and inner.capacity == 16
		and inner.columns == 4, "cap=%d col=%d" % [inner.capacity, inner.columns])
	inner.add(bandage, 3)
	var want_w := bstack.weight() + inner.total_weight()
	_check("S-06 负重含容器内物品",
		is_equal_approx(c5.total_weight(), want_w)
		and c5.total_weight() > c5.backpack.total_weight(),
		"total=%.3f bag=%.3f" % [c5.total_weight(), c5.backpack.total_weight()])
	c5.queue_free()


# ---------------------------------------------------------------- S-07

func _s07_mark_store() -> void:
	_check("S-07 有 lock_slot 动作", InputMap.has_action("lock_slot"))
	_check("S-07 有 mark_item 动作", InputMap.has_action("mark_item"))
	_check("S-07 有 quick_1..4 动作", InputMap.has_action("quick_1")
		and InputMap.has_action("quick_2") and InputMap.has_action("quick_3")
		and InputMap.has_action("quick_4"))

	ItemWishlist.clear()
	var c := _new_comp(false)
	var bandage := _item("med_bandage")
	c.pickup(bandage, 3)
	var idx := c.backpack.first_index_of(bandage)
	var on1 := c.mark_cell(idx)
	_check("S-07 标记后两处一致", on1 and c.is_marked(idx)
		and ItemWishlist.is_marked("med_bandage"), "size=%d" % ItemWishlist.size())
	var on2 := c.mark_cell(idx)
	_check("S-07 再按一次取消", (not on2) and (not c.is_marked(idx))
		and ItemWishlist.size() == 0)
	ItemWishlist.restore(["med_bandage", "food_apple"])
	_check("S-07 restore 可回填", ItemWishlist.size() == 2 and c.is_marked(idx),
		"ids=%s" % str(ItemWishlist.ids()))
	ItemWishlist.clear()

	var c2 := _new_comp(false)
	var ammo := _item("ammo_ar_1")
	var apple := _item("food_apple")
	c2.pickup(bandage, 1)
	c2.pickup(apple, 1)
	c2.pickup(ammo, 30)
	c2.backpack.set_locked(0, true)
	var stash := Inventory.new(20, 5)
	var moved := c2.store_all(stash)
	_check("S-07 一键存放跳过锁格", moved == 2 and stash.used_count() == 2
		and not c2.backpack.is_empty_cell(0) and c2.backpack.is_empty_cell(1)
		and c2.backpack.is_empty_cell(2),
		"moved=%d stash=%d cell0=%s" % [moved, stash.used_count(),
			_name_of(c2.backpack.get_stack(0))])

	var msgs: Array[String] = []
	c2.notice.connect(func(text: String) -> void: msgs.append(text))
	var moved0 := c2.store_all(null)
	_check("S-07 没有目标时提示", moved0 == 0 and msgs.size() == 1,
		"moved=%d msg=%s" % [moved0, msgs[0] if not msgs.is_empty() else ""])
	c.queue_free()
	c2.queue_free()


# ---------------------------------------------------------------- S-08

func _s08_quick() -> void:
	var c := _new_comp(false)
	var ak := _item("wpn_ak47")
	var bandage := _item("med_bandage")
	c.backpack.place_at(5, ItemStack.new(ak, 1))
	var ok_gun := c.assign_quick(0, 5)
	_check("S-08 武器进不了快捷栏", (not ok_gun) and c.backpack.is_empty_cell(0)
		and _name_of(c.backpack.get_stack(5)) == "wpn_ak47",
		"cell5=%s" % _name_of(c.backpack.get_stack(5)))
	# 第 5 格是那把 AK 的锚点（3×1 占 5~7），绷带另找一格放
	var med_at := 3
	c.backpack.place_at(med_at, ItemStack.new(bandage, 2))
	var ok_med := c.assign_quick(1, med_at)
	# 快捷栏现在是**独立容器 + 引用绑定**：绑定不动背包里的东西，所以第 6 格
	# 仍然是那堆绷带，槽位 1 只是指向它。
	_check("S-08 药品能放快捷栏", ok_med and _name_of(c.quick_stack(1)) == "med_bandage"
		and not c.backpack.is_empty_cell(med_at),
		"slot1=%s cell=%s" % [_name_of(c.quick_stack(1)), _name_of(c.backpack.get_stack(med_at))])
	var ok_bad := c.assign_quick(9, med_at)
	_check("S-08 越界槽位拒绝", not ok_bad)
	c.queue_free()

	# 分支一：可穿戴类（equip_slot >= 0）直接换上。
	# 枪不再走快捷栏（上方已断言），这里用头盔验证"绑进快捷栏的装备能一键穿上"。
	var c2 := _new_comp(false)
	var helmet := _item("helmet_lv2")
	c2.backpack.place_at(2, ItemStack.new(helmet, 1))
	c2.assign_quick(2, 2)
	var ok_use_gun := c2.use_quick(2)
	_check("S-08 快捷栏穿戴直接换上", ok_use_gun
		and _name_of(c2.equipment.get_stack(ItemDefs.EquipSlot.HELMET)) == "helmet_lv2",
		"head=%s" % _name_of(c2.equipment.get_stack(ItemDefs.EquipSlot.HELMET)))
	c2.queue_free()

	# 分支二：现金进钱包
	var c3 := _new_comp(false)
	var cash := _item("cash")
	c3.backpack.place_at(3, ItemStack.new(cash, 120))
	c3.assign_quick(3, 3)
	var ok_cash := c3.use_quick(3)
	_check("S-08 快捷栏现金进钱包", ok_cash and c3.money == cash.value * 120
		and c3.backpack.is_empty_cell(3), "money=%d" % c3.money)
	c3.queue_free()

	# 分支三：可用的走读条
	var c4 := _new_comp(true)
	c4.backpack.place_at(0, ItemStack.new(bandage, 3))
	c4.assign_quick(0, 0)
	var ok_med_use := c4.use_quick(0)
	_check("S-08 快捷栏可用品走读条", ok_med_use and c4.is_using()
		and c4.backpack.get_stack(0).count == 3,
		"using=%s n=%d" % [str(c4.is_using()), c4.backpack.get_stack(0).count])
	c4.queue_free()


# ---------------------------------------------------------------- S-09

func _s09_use_repair() -> void:
	var bandage := _item("med_bandage")
	var c := _new_comp(true)
	c.pickup(bandage, 3)
	var idx := c.backpack.first_index_of(bandage)
	var hp := _hp(c)
	var hp0 := 0.0 if hp == null else hp.current_health
	var began := c.begin_use(idx)
	_check("S-09 按下开始读条", began and c.is_using()
		and is_equal_approx(c.use_progress(), 0.0),
		"progress=%.2f" % c.use_progress())
	var half := c.tick_use(1.0)
	_check("S-09 半途没读完", (not half) and c.is_using()
		and is_equal_approx(c.use_progress(), 1.0 / bandage.use_time),
		"progress=%.2f want=%.2f" % [c.use_progress(), 1.0 / bandage.use_time])
	c.cancel_use()
	_check("S-09 中断不算用过", (not c.is_using())
		and c.backpack.get_stack(idx).count == 3,
		"n=%d" % c.backpack.get_stack(idx).count)
	c.begin_use(idx)
	var done := c.tick_use(bandage.use_time)
	var cost := maxi(bandage.use_cost, 1)
	_check("S-09 读完扣一个", done and (not c.is_using())
		and c.backpack.get_stack(idx).count == 3 - cost,
		"n=%d" % c.backpack.get_stack(idx).count)
	_check("S-09 读完真的回血", hp != null and hp.current_health > hp0,
		"hp=%.0f -> %.0f" % [hp0, 0.0 if hp == null else hp.current_health])
	# AED 改成倒地队友专用：自我使用必须被拒且不回血、不扣数量。
	var aed := _item("med_aed")
	c.pickup(aed, 1)
	var aed_idx := c.backpack.first_index_of(aed)
	var aed_hp := 0.0 if hp == null else hp.current_health
	var aed_self := c.begin_use(aed_idx)
	_check("S-81 除颤仪禁止自我使用",
		(not aed_self) and (not c.is_using())
			and is_equal_approx(hp.current_health, aed_hp)
			and c.backpack.get_stack(aed_idx).count == 1,
		"ok=%s hp=%.1f" % [str(aed_self), hp.current_health])
	c.queue_free()

	# 维修：护甲（value 285 / max_durability 45）
	var armor := _item("armor_lv1")
	var c2 := _new_comp(false)
	c2.money = 10000
	var st := ItemStack.new(armor, 1)
	st.durability = 20.0
	c2.backpack.place_at(0, st)
	_check("S-09 满耐久不可修", not c2.can_repair(ItemStack.new(armor, 1)))
	_check("S-09 掉耐久才可修", c2.can_repair(st))
	var q := c2.repair_quote(st)
	var amount := 45.0 - 20.0
	var loss := amount * 0.14
	var gain := amount - loss
	var price := int(ceil(285.0 * gain / 45.0 * 0.5))
	_check("S-09 维修报价对拍",
		is_equal_approx(float(q.get("amount", -1.0)), amount)
		and is_equal_approx(float(q.get("loss", -1.0)), loss)
		and is_equal_approx(float(q.get("gain", -1.0)), gain)
		and int(q.get("price", -1)) == price,
		"amount=%.2f loss=%.2f gain=%.2f price=%d/%d" % [
			float(q.get("amount", -1.0)), float(q.get("loss", -1.0)),
			float(q.get("gain", -1.0)), int(q.get("price", -1)), price])
	var money0 := c2.money
	var ok_repair := c2.repair_cell(0)
	_check("S-09 维修扣钱补耐久", ok_repair and c2.money == money0 - price
		and is_equal_approx(st.durability, 45.0 - loss)
		and is_equal_approx(st.durability_loss, loss / 45.0),
		"money=%d dur=%.2f loss=%.4f" % [c2.money, st.durability, st.durability_loss])
	_check("S-09 修到当前上限后不修了", (not c2.can_repair(st))
		and is_equal_approx(st.durability_cap(), 45.0 - loss),
		"cap=%.2f dur=%.2f" % [st.durability_cap(), st.durability])
	c2.queue_free()

	# 钱不够
	var c3 := _new_comp(false)
	var st3 := ItemStack.new(armor, 1)
	st3.durability = 20.0
	c3.backpack.place_at(0, st3)
	_check("S-09 钱不够修不动", (not c3.repair_cell(0))
		and is_equal_approx(st3.durability, 20.0) and c3.money == 0,
		"dur=%.2f" % st3.durability)
	c3.queue_free()

	# 武器（value 3550 / max_durability 120）与二次维修
	var ak := _item("wpn_ak47")
	var c4 := _new_comp(false)
	c4.money = 100000
	var sw := ItemStack.new(ak, 1)
	sw.durability = 100.0
	c4.backpack.place_at(0, sw)
	var qw := c4.repair_quote(sw)
	var a2 := 120.0 - 100.0
	var l2 := a2 * 0.14
	var g2 := a2 - l2
	var p2 := int(ceil(3550.0 * g2 / 120.0 * 0.5))
	_check("S-09 武器维修报价对拍", int(qw.get("price", -1)) == p2
		and is_equal_approx(float(qw.get("loss", -1.0)), l2),
		"price=%d/%d loss=%.2f" % [int(qw.get("price", -1)), p2,
			float(qw.get("loss", -1.0))])
	var ok_w := c4.repair_cell(0)
	_check("S-09 武器修后上限下降", ok_w and is_equal_approx(sw.durability, 120.0 - l2)
		and is_equal_approx(sw.durability_cap(), 120.0 - l2)
		and sw.durability_loss > 0.0,
		"dur=%.2f cap=%.2f" % [sw.durability, sw.durability_cap()])
	sw.durability = 90.0
	var q3 := c4.repair_quote(sw)
	var ok_w2 := c4.repair_cell(0)
	_check("S-09 二次维修按新上限补",
		is_equal_approx(float(q3.get("amount", -1.0)), (120.0 - l2) - 90.0)
		and ok_w2 and is_equal_approx(sw.durability_cap(), 120.0 - l2
			- float(q3.get("loss", 0.0))),
		"amount=%.2f cap=%.2f" % [float(q3.get("amount", -1.0)), sw.durability_cap()])

	# 没有 Repairable 标签：有耐久也修不了
	var water := _item("drink_water")
	var sw2 := ItemStack.new(water, 1)
	sw2.durability = water.max_durability * 0.5
	_check("S-09 无 Repairable 不可修", water.max_durability > 0.0
		and (not c4.can_repair(sw2)) and c4.repair_quote(sw2).is_empty(),
		"max_dur=%.0f tags=%s" % [water.max_durability, str(water.tags)])
	c4.queue_free()

	# 分解：解包里没导出公式表 -> 恒不可分解
	var c5 := _new_comp(false)
	c5.pickup(ak, 1)
	var di := c5.backpack.first_index_of(ak)
	_check("S-09 分解表为空时不可拆", (not c5.can_decompose(c5.backpack.get_stack(di)))
		and (not c5.decompose_cell(di)) and c5.backpack.count_of(ak) == 1,
		"n=%d" % c5.backpack.count_of(ak))
	var formulas := 0
	for one in ItemRegistry.items():
		if not (one as ItemData).decompose.is_empty():
			formulas += 1
	print("[sys2] 备注：当前有分解公式的物品 %d 件（真值待补）" % formulas)
	c5.queue_free()


# ---------------------------------------------------------------- S-10

func _s10_container_search() -> void:
	var bandage := _item("med_bandage")
	var c := _new_comp(false)
	var ring := _item("container_key_ring")
	c.pickup(ring, 1)
	var inv := c.container_for(c.backpack.get_stack(0))
	_check("S-10 钥匙包 8 格 4 列只收钥匙", inv != null and inv.capacity == 8
		and inv.columns == 4 and (inv.only_categories as Array).has(12),
		"cap=%d cats=%s" % [inv.capacity, str(inv.only_categories)])
	var key := _item("key_apartment101")
	_check("S-10 收钥匙拒药品", inv.accepts_data(key) and (not inv.accepts_data(bandage)),
		"key_cat=%d" % key.category)
	_check("S-10 类别不符塞不进", inv.add(bandage, 1) == 1 and inv.used_count() == 0)
	_check("S-10 类别不符放不下", not inv.place_at(1, ItemStack.new(bandage, 1)))
	_check("S-10 类别符合能收下", inv.add(key, 1) == 0 and inv.used_count() == 1
		and _name_of(inv.get_stack(0)) == "key_apartment101")

	var ss := SearchState.new()
	add_child(ss)
	ss.base_time = SearchState.TIME_CORPSE
	_check("S-10 搜索常量（2.6m / 2.5 / 1.8 / 1.5 / 0.12 / 0.4）",
		is_equal_approx(SearchState.RANGE, 2.6)
		and is_equal_approx(SearchState.TIME_CORPSE, 2.5)
		and is_equal_approx(SearchState.TIME_WRECK, 1.8)
		and is_equal_approx(SearchState.TIME_CONTAINER, 1.5)
		and is_equal_approx(SearchState.PER_SLOT, 0.12)
		and is_equal_approx(SearchState.MIN_TIME, 0.4))
	_check("S-10 空目标用基础耗时", is_equal_approx(ss.total_time(), 2.5))
	ss.base_time = 0.1
	_check("S-10 最短 0.4s 兜底", is_equal_approx(ss.total_time(), 0.4),
		"t=%.2f" % ss.total_time())
	ss.queue_free()

	var box := _item("container_m")
	var apple := _item("food_apple")
	var lc := LootContainer.spawn(Vector3(0.0, 0.0, 0.0), box,
		[ItemStack.new(bandage, 2), ItemStack.new(apple, 1)])
	_check("S-10 箱子落地可搜", lc != null and lc.can_search()
		and lc.contents.used_count() == 2, "cells=%d" % lc.contents.used_count())
	lc.search.begin()
	_check("S-10 搜索格数 = 非空格数", lc.search.slot_count() == 2)
	_check("S-10 每多一格多 0.12s",
		is_equal_approx(lc.search.total_time(), 1.5 + 0.12 * 2.0),
		"t=%.2f" % lc.search.total_time())
	lc.search.tick(lc.search.total_time() * 0.5)
	_check("S-10 半程只显形一半", lc.search.revealed_count() == 1
		and lc.search.slot_count() == 2, "shown=%d" % lc.search.revealed_count())
	_check("S-10 没摸到的拿不走", not lc.search.take(1, c))
	var got := lc.search.take(0, c)
	_check("S-10 摸到的能拿走", got and c.backpack.count_of(bandage) == 2
		and lc.contents.used_count() == 1,
		"bag=%d left=%d" % [c.backpack.count_of(bandage), lc.contents.used_count()])
	lc.search.tick(10.0)
	_check("S-10 摸完置 searched", lc.search.is_done()
		and lc.search.revealed_count() == 1)
	lc.search.take(0, c)
	_check("S-10 拿空后不再提示", (not lc.can_search())
		and c.backpack.count_of(apple) == 1)
	lc.queue_free()
	c.queue_free()


# ---------------------------------------------------------------- S-11

func _s11_loot() -> void:
	var sizes := LootService.db().sizes()
	_check("S-11 掉落表已生成", not sizes.is_empty(), "sizes=%s" % str(sizes))
	_check("S-11 刷新点条目非空", not (LootService.db().spawners as Array).is_empty(),
		"n=%d" % (LootService.db().spawners as Array).size())

	seed(12345)
	var n := 4000
	_check("S-11 容器件数抽样对拍", _sample_ok(
		LootService.expected_container_items(10), func() -> int:
			return LootService.roll_container_items(10), n, "container10"))
	seed(12345)
	_check("S-11 刷新点件数抽样对拍", _sample_ok(
		LootService.expected_spawner_items(), func() -> int:
			return LootService.roll_spawner_items(), n, "spawner"))
	seed(12345)
	var e_mult := LootService.expected_container_items(10, 1.5)
	_check("S-11 关卡倍率随期望走", _sample_ok(
		e_mult, func() -> int: return LootService.roll_container_items(10, 1.5),
		n, "container10 x1.5"))

	# 钥匙包只摇钥匙：pool_for 按类别过滤
	var ring := _item("container_key_ring")
	var entries := LootService.roll_contents(ring, 3)
	var wrong := 0
	for s in entries:
		var st := s as ItemStack
		if st.data.category != ItemDefs.Category.KEY:
			wrong += 1
	_check("S-11 钥匙包只摇出钥匙", entries.size() == 3 and wrong == 0,
		"n=%d wrong=%d" % [entries.size(), wrong])


## 抽样 n 次的均值与理论期望的相对误差不超过 5%。
func _sample_ok(expected: float, roll: Callable, n: int, tag: String) -> bool:
	if expected <= 0.0:
		print("[sys2] S-11 %s 期望为 0，跳过" % tag)
		return true
	var total := 0
	for _i in n:
		total += roll.call()
	var mean := float(total) / float(n)
	var rel := absf(mean - expected) / expected
	print("[sys2] S-11 %s 抽样 mean=%.4f 期望=%.4f 相对误差=%.2f%%" % [
		tag, mean, expected, rel * 100.0])
	return rel <= 0.05


# ---------------------------------------------------------------- S-12

func _s12_corpse() -> void:
	var ak := _item("wpn_ak47")
	var bandage := _item("med_bandage")
	var armor1 := _item("armor_lv1")
	var armor2 := _item("armor_lv2")
	var list: Array[Dictionary] = [
		{"item_id": "wpn_ak47", "count": 1, "durability": 120.0},
		{"item_id": "med_bandage", "count": 3, "durability": 0.0},
		{"item_id": "armor_lv1", "count": 1, "durability": 45.0},
	]
	var c := Corpse.spawn(Vector3(4.0, 0.0, -2.0), Corpse.Source.PLAYER, list)
	_check("S-12 尸体落地带快照", c.items.size() == 3
		and c.kind == RustWreck.Kind.CORPSE, "n=%d kind=%d" % [c.items.size(), c.kind])
	_check("S-12 有东西就能搜能拖", c.can_search() and c.is_draggable())

	var comp := _new_comp(false)
	c.search.begin()
	_check("S-12 搜索条数与耗时", c.search.slot_count() == 3
		and is_equal_approx(c.search.total_time(), 2.5 + 0.12 * 3.0),
		"slots=%d t=%.2f" % [c.search.slot_count(), c.search.total_time()])
	c.search.tick(c.search.total_time())
	_check("S-12 摸完全显形", c.search.is_done() and c.search.revealed_count() == 3,
		"shown=%d" % c.search.revealed_count())
	var took := c.search.take(0, comp)
	_check("S-12 拿走 AK 进背包", took and comp.backpack.count_of(ak) == 1
		and c.items.size() == 2, "bag=%d left=%d" % [comp.backpack.count_of(ak),
			c.items.size()])
	var ai := comp.backpack.first_index_of(ak)
	_check("S-12 耐久跟着进背包",
		is_equal_approx(comp.backpack.get_stack(ai).durability, 120.0),
		"dur=%.1f" % comp.backpack.get_stack(ai).durability)

	# 换装：尸体上的甲直接穿，槽空则旧装为 null
	var eq_i := -1
	for i in c.search.slot_count():
		if _name_of(c.search.slot_stack(i)) == "med_bandage":
			_check("S-12 药品不能直接穿", not c.can_equip_entry(i))
		elif _name_of(c.search.slot_stack(i)) == "armor_lv1":
			eq_i = i
	_check("S-12 认得出能穿的那件", eq_i >= 0 and c.can_equip_entry(eq_i),
		"i=%d" % eq_i)
	var ok_eq := c.search_equip(eq_i, comp)
	_check("S-12 尸体换装直接穿上", ok_eq
		and _name_of(comp.equipment.get_stack(ItemDefs.EquipSlot.ARMOR)) == "armor_lv1"
		and c.items.size() == 1,
		"armor=%s left=%d" % [
			_name_of(comp.equipment.get_stack(ItemDefs.EquipSlot.ARMOR)), c.items.size()])

	# 槽被占着 = 交换，换下来的那件回背包
	var list2: Array[Dictionary] = [
		{"item_id": "armor_lv2", "count": 1, "durability": armor2.max_durability},
	]
	var c2 := Corpse.spawn(Vector3(-2.0, 0.0, 1.0), Corpse.Source.PLAYER, list2)
	c2.search.begin()
	c2.search.tick(10.0)
	var ok_swap := c2.search_equip(0, comp)
	_check("S-12 换下来的旧甲回背包", ok_swap
		and _name_of(comp.equipment.get_stack(ItemDefs.EquipSlot.ARMOR)) == "armor_lv2"
		and comp.backpack.count_of(armor1) == 1,
		"armor=%s bag_lv1=%d" % [
			_name_of(comp.equipment.get_stack(ItemDefs.EquipSlot.ARMOR)),
			comp.backpack.count_of(armor1)])

	# 拖行：跟在人身后 1.5m，高度不变
	var mover := Node3D.new()
	mover.name = "Mover"
	add_child(mover)
	mover.global_position = Vector3(0.0, 0.0, 0.0)
	c.global_position = Vector3(5.0, 0.25, 5.0)
	c.set_dragged(true, mover)
	_check("S-12 按住键开始拖", c.dragged and c.drag_by == mover)
	c._drag_tick(1.0)
	var want := Vector3(0.0, 0.25, 1.5)
	_check("S-12 拖到人身后 1.5m（y 不变）", c.global_position.distance_to(want) < 0.002,
		"pos=%.3f,%.3f,%.3f" % [c.global_position.x, c.global_position.y,
			c.global_position.z])
	c.set_dragged(false)
	_check("S-12 松手放下", (not c.dragged) and c.drag_by == null)

	# 空了 / 被啃完：拖不动也搜不了
	c2.set_dragged(true, mover)
	_check("S-12 空壳拖不动", (not c2.dragged) and (not c2.is_draggable()))
	var c3 := Corpse.spawn(Vector3(1.0, 0.0, 1.0), Corpse.Source.PLAYER,
		[{"item_id": "med_bandage", "count": 1, "durability": 0.0}])
	c3.consume()
	_check("S-12 啃完装备转手", c3.taken and c3.items.is_empty()
		and (not c3.is_draggable()) and (not c3.can_search())
		and c3.search_invalidated(), "taken=%s" % str(c3.taken))
	c.queue_free()
	c2.queue_free()
	c3.queue_free()
	comp.queue_free()
