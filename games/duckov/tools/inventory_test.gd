extends Node
## 背包系统的纯数据自检（不跑主场景，headless 秒过）。
##
## 断言的基准是逃离鸭科夫本体解出来的逻辑：
##   * `Inventory.cs`         -> 容量 = 格数、`lockedIndexes` 只影响 Sort()
##   * `ItemUtilities.cs`     -> AddAndMerge：先并同类堆，再占第一个空格
##   * `InventoryDisplay.cs`  -> 5 列网格
##   * `SlotCollection`       -> 主/副武器 + 独立近战槽
##   * `Item.cs`              -> RecalculateTotalWeight 把容器里的东西也算负重
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/inventory_test.tscn

var _results: Array = []


func _ready() -> void:
	ItemRegistry.reload()
	_test_registry()
	_test_grid()
	_test_lock()
	_test_split()
	_test_equipment()
	_test_container()
	_test_weight()
	_test_use()
	_test_starting_kit()
	_test_with_attributes()
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[inv] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0 if passed == _results.size() else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_results.append(ok)
	print("[inv] %-38s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _item(id: String) -> ItemData:
	return ItemRegistry.item_by_id(id)


# ---------------------------------------------------------------- 目录

func _test_registry() -> void:
	var all := ItemRegistry.items()
	_check("扫描到物品", all.size() >= 800, "items=%d" % all.size())
	var seen: Dictionary = {}
	var dup := 0
	var no_name := 0
	for i in all:
		var d := i as ItemData
		if seen.has(d.id):
			dup += 1
		seen[d.id] = true
		if d.display_name == "":
			no_name += 1
	_check("物品 id 不重复", dup == 0, "dup=%d" % dup)
	_check("每件物品都有名字", no_name == 0, "bad=%d" % no_name)
	var missing := 0
	for c in ItemDefs.CATEGORY_NAMES:
		if ItemRegistry.items_by_category(int(c)).is_empty():
			missing += 1
	_check("15 个分类都有物品", missing == 0, "empty=%d" % missing)
	var w := 0
	var a := 0
	var t := 0
	for i in all:
		var d := i as ItemData
		if d.weapon != null:
			w += 1
		if d.ammo != null:
			a += 1
		if d.attachment != null:
			t += 1
	_check("枪械物品挂着 WeaponData", w >= 40, "weapon=%d" % w)
	_check("弹药物品挂着 AmmoData", a >= 60, "ammo=%d" % a)
	_check("配件物品挂着 AttachmentData", t >= 60, "attachment=%d" % t)
	var m4 := _item("wpn_m4")
	_check("示例：M4 能反查到枪械数据", m4 != null and m4.weapon != null,
		"" if m4 == null else m4.display_name)


# ---------------------------------------------------------------- 网格 / 拾取

func _test_grid() -> void:
	var inv := Inventory.new()
	_check("背包基准 10 格 5 列 2 排",
		inv.capacity == ItemDefs.BASE_CAPACITY and inv.columns == ItemDefs.GRID_COLUMNS
		and inv.rows() == 2,
		"cap=%d col=%d rows=%d" % [inv.capacity, inv.columns, inv.rows()])
	_check("默认不锁任何格子（对齐 lockedIndexes 初值）", inv.locked.is_empty())

	var ammo := _item("ammo_ar_1")
	var left := inv.add(ammo, 150)
	_check("拾取 150 发只占一格", left == 0 and inv.used_count() == 1,
		"left=%d used=%d count=%d" % [left, inv.used_count(), inv.count_of(ammo)])
	# 上限 240：300 发要拆成 240 + 60 两格
	var inv2 := Inventory.new()
	var left2 := inv2.add(ammo, 300)
	_check("超过堆叠上限会多占一格",
		left2 == 0 and inv2.used_count() == 2 and inv2.get_stack(0).count == ammo.max_stack,
		"max=%d used=%d" % [ammo.max_stack, inv2.used_count()])
	# 满了以后 add 返回塞不下的部分
	var inv3 := Inventory.new()
	var guns := 0
	for i in inv3.capacity:
		if inv3.add(_item("wpn_m4"), 1) == 0:
			guns += 1
	var over := inv3.add(_item("wpn_m4"), 1)
	# 多格模型下一把枪占 3×1，所以"装满"不等于"格数把枪"，只要再也塞不进一把
	# 并且 add 把塞不下的那份原样退回来，语义就算对。
	_check("背包满了会返回塞不下的数量",
		guns > 0 and over == 1 and inv3.find_spot_size(_item("wpn_m4").grid_size()).x < 0,
		"guns=%d over=%d" % [guns, over])
	# 填充顺序：鸭科夫 GetFirstEmptyPosition(0) 从头扫
	var inv4 := Inventory.new()
	inv4.add(_item("food_apple"), 1)
	_check("拾取从第一格开始占", inv4.get_stack(0) != null and inv4.get_stack(0).data.id == "food_apple")
	# 同类堆会先合并
	var inv5 := Inventory.new()
	inv5.add(ammo, 30)
	inv5.add(_item("med_bandage"), 1)
	inv5.add(ammo, 30)
	_check("同类物品会自动并堆",
		inv5.count_of(ammo) == 60 and inv5.used_count() == 2,
		"ammo=%d used=%d" % [inv5.count_of(ammo), inv5.used_count()])


# ---------------------------------------------------------------- 锁格

func _test_lock() -> void:
	var inv := Inventory.new()
	var apple := _item("food_apple")
	var bandage := _item("med_bandage")
	inv.add(bandage, 3)
	inv.add(apple, 2)
	for i in inv.capacity - 2:
		inv.add(_item("mat_scrap"), 1)
	var before := inv.get_stack(0)
	inv.set_locked(0, true)
	_check("能锁住某一格", inv.is_locked(0))
	inv.auto_stack()
	inv.sort(ItemDefs.SortMode.CATEGORY)
	_check("整理不会动锁住的格子", inv.get_stack(0) == before,
		"" if before == null or before.data == null else before.data.display_name)
	# 本体里手动拖放完全不受锁影响（锁只拦 Sort）
	var moved := inv.move(0, 5)
	_check("锁住的格子仍能手动搬走", moved and inv.is_empty_cell(0), "moved=%s" % str(moved))
	inv.set_locked(0, true)
	var off := inv.toggle_lock(0)
	var on := inv.toggle_lock(0)
	_check("toggle_lock 能来回切", not off and on, "off=%s on=%s" % [str(off), str(on)])
	# 拾取也不看锁：锁着空格照样会被塞满
	var inv2 := Inventory.new(2, 2)
	inv2.set_locked(0, true)
	inv2.add(apple, 1)
	_check("拾取不理会锁（对齐 AddAndMerge）", inv2.get_stack(0) != null)


# ---------------------------------------------------------------- 拆分

func _test_split() -> void:
	var inv := Inventory.new()
	var scrap := _item("mat_scrap")
	inv.add(scrap, 10)
	var at := inv.split_half(0)
	_check("对半拆分", at > 0 and inv.get_stack(0).count == 5 and inv.get_stack(at).count == 5,
		"at=%d a=%d" % [at, 0 if inv.get_stack(0) == null else inv.get_stack(0).count])
	var inv2 := Inventory.new(1, 1)
	inv2.add(scrap, 10)
	_check("没空格时拆不动", inv2.split_half(0) == -1)
	var comp := InventoryComponent.new()
	add_child(comp)
	comp.pickup(scrap, 8)
	var idx := comp.backpack.first_index_of(scrap)
	var at2 := comp.split_stack(comp.backpack, idx, 0)
	_check("组件接口能拆分", at2 > 0 and comp.backpack.count_of(scrap) == 8,
		"at=%d total=%d" % [at2, comp.backpack.count_of(scrap)])
	comp.queue_free()


# ---------------------------------------------------------------- 装备槽

func _test_equipment() -> void:
	var eq := Equipment.new()
	var m4 := _item("wpn_m4")
	var knife := _item("wpn_butcher_knife")
	_check("步枪能进主 / 副武器",
		eq.accepts(ItemDefs.EquipSlot.PRIMARY, m4)
		and eq.accepts(ItemDefs.EquipSlot.SECONDARY, m4))
	_check("步枪进不了近战槽", not eq.accepts(ItemDefs.EquipSlot.MELEE, m4))
	_check("近战武器只进近战槽",
		eq.accepts(ItemDefs.EquipSlot.MELEE, knife)
		and not eq.accepts(ItemDefs.EquipSlot.PRIMARY, knife))
	var armor := _item("armor_lv2")
	var helmet := _item("helmet_lv2")
	var pack := _item("backpack_lv3")
	_check("护甲只进护甲槽",
		eq.accepts(ItemDefs.EquipSlot.ARMOR, armor)
		and not eq.accepts(ItemDefs.EquipSlot.HELMET, armor))
	_check("头盔只进头盔槽",
		eq.accepts(ItemDefs.EquipSlot.HELMET, helmet)
		and not eq.accepts(ItemDefs.EquipSlot.ARMOR, helmet))
	_check("背包只进背包槽",
		eq.accepts(ItemDefs.EquipSlot.BACKPACK, pack)
		and not eq.accepts(ItemDefs.EquipSlot.ARMOR, pack))
	_check("护甲自带耐久", armor.max_durability > 0.0, "dur=%.0f" % armor.max_durability)
	var stack := ItemStack.new(armor, 1)
	_check("新护甲的耐久是满的", stack.durability == armor.max_durability,
		"%.0f/%.0f" % [stack.durability, armor.max_durability])

	# 换背包：格数跟着变（鸭科夫 InventoryCapacity 由背包那件提供）
	var comp := InventoryComponent.new()
	add_child(comp)
	var base_cap := comp.capacity()
	comp.pickup(pack, 1)
	var idx := comp.backpack.first_index_of(pack)
	var ok_equip := comp.equip_cell(idx, ItemDefs.EquipSlot.BACKPACK)
	_check("装上背包后格数变大",
		ok_equip and comp.capacity() == base_cap + pack.capacity_bonus,
		"%d -> %d (+%d)" % [base_cap, comp.capacity(), pack.capacity_bonus])
	var ok_off := comp.unequip(ItemDefs.EquipSlot.BACKPACK)
	_check("卸下背包后格数还原", ok_off and comp.capacity() == base_cap,
		"cap=%d" % comp.capacity())
	comp.queue_free()


# ---------------------------------------------------------------- 容器

func _test_container() -> void:
	var bag := _item("container_injection_bag")
	_check("注射器收纳包是容器",
		bag != null and bag.is_container() and bag.container_capacity == 6
		and bag.container_columns == 3,
		"" if bag == null else "%d 格 / %d 列" % [bag.container_capacity, bag.container_columns])
	var comp := InventoryComponent.new()
	add_child(comp)
	comp.pickup(bag, 1)
	var idx := comp.backpack.first_index_of(bag)
	var stack := comp.backpack.get_stack(idx)
	var inv := comp.container_for(stack)
	_check("容器第一次打开才建格", inv != null and inv.capacity == 6 and inv.used_count() == 0)
	_check("同一个容器复用同一份格子", comp.container_for(stack) == inv)
	var bandage := _item("med_bandage")
	var ammo := _item("ammo_ar_1")
	_check("收纳包收药品", inv.add(bandage, 2) == 0, "used=%d" % inv.used_count())
	_check("收纳包不收子弹", inv.add(ammo, 10) == 10 and inv.count_of(ammo) == 0)
	var before_w := comp.total_weight()
	inv.add(bandage, 4)
	var gained := comp.total_weight() - before_w
	_check("容器里的东西也算负重（对齐 RecalculateTotalWeight）",
		gained > 0.0, "+%.2f kg" % gained)
	comp.queue_free()


# ---------------------------------------------------------------- 负重分档

func _test_weight() -> void:
	_check("负重分档阈值（鸭科夫 UpdateWeightState）",
		ItemDefs.weight_tier_of(0.1) == ItemDefs.WeightTier.LIGHT
		and ItemDefs.weight_tier_of(0.5) == ItemDefs.WeightTier.NORMAL
		and ItemDefs.weight_tier_of(0.9) == ItemDefs.WeightTier.HEAVY
		and ItemDefs.weight_tier_of(1.2) == ItemDefs.WeightTier.OVERWEIGHT)
	_check("负重上限基准 45 kg", ItemDefs.BASE_MAX_WEIGHT == 45.0)
	var comp := InventoryComponent.new()
	add_child(comp)
	_check("空包是轻盈档", comp.weight_tier() == ItemDefs.WeightTier.LIGHT,
		"%.1f kg" % comp.total_weight())
	comp.pickup(_item("wpn_m4"), 1)
	_check("捡东西后负重上涨", comp.total_weight() > 0.0 and comp.weight_ratio() > 0.0,
		"%.2f kg" % comp.total_weight())
	comp.queue_free()


# ---------------------------------------------------------------- 使用

func _test_use() -> void:
	var comp := InventoryComponent.new()
	add_child(comp)
	var hp := HealthComponent.new()
	hp.name = "Health"
	hp.base_max_health = ItemDefs.BASE_MAX_HEALTH
	add_child(hp)
	hp.current_health = 20.0
	var kit := _item("med_medkit")
	comp.pickup(kit, 1)
	var idx := comp.backpack.first_index_of(kit)
	var ok := comp.use_cell(idx)
	_check("用急救箱回血", ok and hp.current_health > 20.0,
		"hp=%.0f/%.0f" % [hp.current_health, hp.max_health()])
	_check("用掉一个就没了", comp.backpack.count_of(kit) == 0)

	comp.vitals.energy = 40.0
	var apple := _item("food_apple")
	comp.pickup(apple, 2)
	var ai := comp.backpack.first_index_of(apple)
	var ok2 := comp.use_cell(ai)
	_check("吃苹果回能量", ok2 and comp.vitals.energy > 40.0,
		"energy=%.0f" % comp.vitals.energy)

	var cash := _item("cash")
	comp.pickup(cash, 500)
	var ci := comp.backpack.first_index_of(cash)
	var want := cash.value * 500
	var ok3 := comp.use_cell(ci)
	_check("现金进钱包", ok3 and comp.money == want, "money=%d" % comp.money)

	# 弹药：射击系统通过背包扣子弹
	var ammo := _item("ammo_ar_1")
	comp.pickup(ammo, 120)
	_check("背包里的子弹能被统计", comp.ammo_count(ammo.ammo) == 120,
		"n=%d" % comp.ammo_count(ammo.ammo))
	_check("开火按发数扣子弹", comp.consume_ammo(ammo.ammo, 30) == 30
		and comp.ammo_count(ammo.ammo) == 90,
		"left=%d" % comp.ammo_count(ammo.ammo))
	comp.queue_free()


# ---------------------------------------------------------------- 开局套件

func _test_starting_kit() -> void:
	var ids := ["wpn_m4", "wpn_toz66", "wpn_butcher_knife", "backpack_lv4", "armor_lv2",
		"helmet_lv2", "ammo_ar_1", "ammo_sht_1", "ammo_smg_1", "med_bandage", "med_medkit",
		"food_apple", "drink_water", "mat_scrap", "cash", "acc_muzzle_ar_sil_1",
		"acc_scope_4x", "acc_magazine_ar_cap_2", "container_injection_bag",
		"key_groundzero_storage"]
	var missing: Array[String] = []
	for id in ids:
		if _item(id as String) == null:
			missing.append(id as String)
	_check("开局套件里的 id 都存在", missing.is_empty(), "missing=%s" % str(missing))

	# 完整走一遍 main.gd 的开局流程：先穿背包，再塞东西，再上身，再摆快捷栏。
	# 这段本来会暴露两个 bug：背包没先穿（10 格塞 20 堆）和快捷栏被锁（拖不进去）。
	var comp := InventoryComponent.new()
	add_child(comp)
	var notices: Array[String] = []
	comp.notice.connect(func(t: String) -> void: notices.append(t))
	var kit := {
		"wpn_m4": 1, "wpn_toz66": 1, "wpn_butcher_knife": 1, "backpack_lv4": 1,
		"armor_lv2": 1, "helmet_lv2": 1, "ammo_ar_1": 150, "ammo_sht_1": 40,
		"ammo_smg_1": 120, "med_bandage": 3, "med_medkit": 1, "food_apple": 2,
		"drink_water": 2, "mat_scrap": 6, "cash": 500, "acc_muzzle_ar_sil_1": 1,
		"acc_scope_4x": 1, "acc_magazine_ar_cap_2": 1, "container_injection_bag": 1,
		"key_groundzero_storage": 1,
	}
	var pack := _item("backpack_lv4")
	comp.pickup(pack, 1)
	comp.equip_cell(comp.backpack.first_index_of(pack), ItemDefs.EquipSlot.BACKPACK)
	for id in kit:
		if id as String == "backpack_lv4":
			continue
		comp.pickup(_item(id as String), kit[id] as int)
	var full := false
	for t in notices:
		if (t as String).contains("满"):
			full = true
	_check("开局 20 堆东西装得下（没有塞不下的提示）", not full, "notice=%s" % str(notices))
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
			ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.ARMOR, ItemDefs.EquipSlot.HELMET]:
		for i in comp.backpack.cells.size():
			var s := comp.backpack.get_stack(i)
			if s == null or s.data == null:
				continue
			if comp.equipment.accepts(slot, s.data):
				comp.equip_cell(i, slot)
				break
	var equipped := 0
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
			ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.ARMOR, ItemDefs.EquipSlot.HELMET,
			ItemDefs.EquipSlot.BACKPACK]:
		if not comp.equipment.is_empty(slot):
			equipped += 1
	_check("枪 / 甲 / 盔 / 包都上了身", equipped == 6, "equipped=%d cap=%d" % [
		equipped, comp.capacity()])
	var quick_ids := ["med_bandage", "med_medkit", "food_apple", "drink_water"]
	for k in quick_ids.size():
		for i in comp.backpack.cells.size():
			var s := comp.backpack.get_stack(i)
			if s != null and s.data != null and s.data.id == quick_ids[k]:
				comp.assign_quick(k, i)
				break
	var quick_ok := true
	var quick_text := ""
	for k in quick_ids.size():
		var s2 := comp.quick_stack(k)
		if s2 == null or s2.data == null or s2.data.id != quick_ids[k]:
			quick_ok = false
		else:
			quick_text += "%d:%s " % [k + 4, s2.data.display_name]
	_check("药品和食物能摆进快捷栏", quick_ok)
	var q1 := comp.quick_stack(1)
	_check("快捷栏能直接用", q1 != null and q1.data != null,
		"" if q1 == null or q1.data == null else q1.data.display_name)
	comp.queue_free()


## 接上属性系统（角色身上真正的接法，见 player.gd）再走一遍开局流程。
## 这一段专门盯两个翻倍 bug：背包格数被属性表和组件各算一遍、
## 以及 set_load 把"含加成的负重上限"回写成基准值导致上限一路涨。
func _test_with_attributes() -> void:
	var root := Node.new()
	add_child(root)
	var attr := AttributesComponent.new()
	attr.name = "Attributes"
	root.add_child(attr)
	var comp := InventoryComponent.new()
	comp.name = "Inventory"
	root.add_child(comp)
	comp.attributes = attr
	comp.changed.connect(func() -> void: attr.set_load(comp.total_weight()))
	comp.equipment.changed.connect(func() -> void: attr.sync_equipment(comp.equipment))
	attr.sync_equipment(comp.equipment)
	attr.set_load(comp.total_weight())

	var kit := {
		"wpn_m4": 1, "wpn_toz66": 1, "wpn_butcher_knife": 1, "backpack_lv4": 1,
		"armor_lv2": 1, "helmet_lv2": 1, "ammo_ar_1": 150, "ammo_sht_1": 40,
		"ammo_smg_1": 120, "med_bandage": 3, "med_medkit": 1, "food_apple": 2,
		"drink_water": 2, "mat_scrap": 6, "cash": 500, "acc_muzzle_ar_sil_1": 1,
		"acc_scope_4x": 1, "acc_magazine_ar_cap_2": 1, "container_injection_bag": 1,
		"key_groundzero_storage": 1,
	}
	var pack := _item("backpack_lv4")
	comp.pickup(pack, 1)
	comp.equip_cell(comp.backpack.first_index_of(pack), ItemDefs.EquipSlot.BACKPACK)
	for id in kit:
		if id as String == "backpack_lv4":
			continue
		comp.pickup(_item(id as String), kit[id] as int)
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
			ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.ARMOR, ItemDefs.EquipSlot.HELMET]:
		for i in comp.backpack.cells.size():
			var s := comp.backpack.get_stack(i)
			if s == null or s.data == null:
				continue
			if comp.equipment.accepts(slot, s.data):
				comp.equip_cell(i, slot)
				break
	# 20 堆东西里 6 堆上了身，剩下 14 堆在格子里
	_check("接上属性表后格数不翻倍", comp.capacity() == ItemDefs.BASE_CAPACITY
		+ pack.capacity_bonus, "cap=%d used=%d" % [comp.capacity(), comp.backpack.used_count()])
	var lost: Array[String] = []
	for id in kit:
		if id as String == "backpack_lv4":
			continue
		if comp.backpack.count_of_id(id as String) > 0:
			continue
		var worn := false
		for slot in comp.equipment.slots:
			var s := comp.equipment.get_stack(int(slot))
			if s != null and s.data != null and s.data.id == (id as String):
				worn = true
				break
		if not worn:
			lost.append(id as String)
	_check("换装备的过程中一件都没丢", lost.is_empty(),
		"lost=%s used=%d" % [str(lost), comp.backpack.used_count()])
	_check("负重上限 = 45 + 背包加成，不会越滚越大",
		is_equal_approx(comp.max_weight(), ItemDefs.BASE_MAX_WEIGHT + pack.weight_bonus),
		"max=%.1f" % comp.max_weight())
	# 反复换背包 / 换装备，上限必须稳定
	for i in 6:
		comp.changed.emit()
	_check("反复同步后负重上限稳定",
		is_equal_approx(comp.max_weight(), ItemDefs.BASE_MAX_WEIGHT + pack.weight_bonus),
		"max=%.1f" % comp.max_weight())
	_check("负重分档跟着走", comp.weight_tier() == ItemDefs.weight_tier_of(
		comp.total_weight() / comp.max_weight()),
		"%.1f/%.1f %s" % [comp.total_weight(), comp.max_weight(), comp.weight_tier_name()])
	root.queue_free()
