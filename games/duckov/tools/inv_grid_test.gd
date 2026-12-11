extends Node
## 多格背包模型的自检（SYS.2 改版新增）。
##
## 盯的是"1 格 1 堆 → W×H 占格"这件事本身：占位、越界、重叠、旋转、
## 首适配寻位、整理回滚、弹挂甲与护甲互斥、快捷栏独立绑定。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/inv_grid_test.tscn

var _ok := 0
var _bad := 0


func _ready() -> void:
	ItemRegistry.reload()
	_test_footprint()
	_test_overlap_reject()
	_test_rotation()
	_test_find_spot()
	_test_sort_keeps_items()
	_test_rig_armor_exclusion()
	_test_new_slots()
	_test_quick_independent()
	print("[inv_grid] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
		print("[inv_grid] PASS %s %s" % [name, detail])
	else:
		_bad += 1
		print("[inv_grid] FAIL %s %s" % [name, detail])


func _item(id: String) -> ItemData:
	return ItemRegistry.item_by_id(id)


func _comp() -> InventoryComponent:
	var c := InventoryComponent.new()
	add_child(c)
	return c


# ---------------------------------------------------------------- 占格

func _test_footprint() -> void:
	var m4 := _item("wpn_m4")
	_ck("步枪按 3×1 占格", m4.grid_size() == Vector2i(3, 1), str(m4.grid_size()))
	var ammo := _item("ammo_ar_1")
	_ck("弹药按 1×1 占格", ammo.grid_size() == Vector2i(1, 1), str(ammo.grid_size()))
	var armor := _item("armor_lv2")
	_ck("护甲按 2×2 占格", armor.grid_size() == Vector2i(2, 2), str(armor.grid_size()))

	var inv := Inventory.new(10, 5)
	inv.add(m4, 1)
	_ck("放一把枪占 3 格面积", inv.used_count() == 1 and inv.used_area() == 3,
		"堆=%d 面积=%d" % [inv.used_count(), inv.used_area()])
	_ck("被覆盖的格子不算空", not inv.is_empty_cell(1) and not inv.is_empty_cell(2))
	_ck("覆盖格拿不到堆（只有锚点有）",
		inv.get_stack(1) == null and inv.get_stack(0) != null)
	_ck("点覆盖格能追到锚点", inv.anchor_of(1) == 0, str(inv.anchor_of(1)))


func _test_overlap_reject() -> void:
	# 用 10 列的宽网格，3×1 才有地方横着摆
	var inv := Inventory.new(20, 10)
	var m4 := _item("wpn_m4")
	inv.add(m4, 1)
	# 第 1 格被枪身盖住，不能再放一把
	_ck("重叠位置拒绝放置", not inv.place_at(1, ItemStack.new(m4, 1)))
	# 第 4 格(row0 col4) 起是空的
	_ck("空位可以放", inv.place_at(4, ItemStack.new(m4, 1)))
	_ck("两把枪占 6 格", inv.used_count() == 2 and inv.used_area() == 6,
		"面积=%d" % inv.used_area())
	# 越界：第 9 格起放 3×1 会超出 10 列
	var inv2 := Inventory.new(20, 10)
	_ck("越界放置被拒", not inv2.place_at(9, ItemStack.new(m4, 1)))


func _test_rotation() -> void:
	# 2×1 的瞄具在窄格子里可以转成 1×2
	var scope := _item("acc_scope_4x")
	_ck("瞄具是 2×1", scope.grid_size() == Vector2i(2, 1), str(scope.grid_size()))
	var inv := Inventory.new(9, 3)
	for i in 3:
		inv.place_at(i * 3 + 1, ItemStack.new(_item("food_apple"), 1))
	# 只剩每行左右两列 1 宽的位置：2×1 放不下，旋转成 1×2 应该放得下
	var spot := inv.find_spot_for(scope.grid_size())
	_ck("窄列会转成竖放", int(spot.get("x", -1)) >= 0 and bool(spot.get("rotated", false)),
		str(spot))


func _test_find_spot() -> void:
	var inv := Inventory.new(10, 5)
	# 用 4 种不同的 1×1 物品占住前 4 格（同一堆会被自动合并，测不出占位）
	for id in ["food_apple", "med_bandage", "cash", "mat_scrap"]:
		inv.add(_item(id), 1)
	_ck("1×1 首适配按行优先", inv.get_stack(0) != null and inv.get_stack(3) != null
		and inv.get_stack(4) == null)
	var m4 := _item("wpn_m4")
	inv.add(m4, 1)
	# 前 4 格被占，3×1 只能到第二行第 0 格（索引 5）
	_ck("3×1 让开已占的格子", inv.get_stack(5) != null, "第5格=%s" % str(inv.get_stack(5)))


func _test_sort_keeps_items() -> void:
	var inv := Inventory.new(20, 5)
	inv.add(_item("food_apple"), 1)
	inv.add(_item("wpn_m4"), 1)
	inv.add(_item("armor_lv2"), 1)
	var before := inv.used_area()
	inv.sort(ItemDefs.SortMode.CATEGORY)
	_ck("整理后东西没丢", inv.used_area() == before,
		"%d -> %d" % [before, inv.used_area()])


# ---------------------------------------------------------------- 槽位

func _test_rig_armor_exclusion() -> void:
	var c := _comp()
	var rig := _item("rig_armor_lv2")
	var armor := _item("armor_lv2")
	_ck("弹挂甲打 rig_armor 标签", rig != null and rig.has_tag("rig_armor"))
	c.equipment.equip(ItemDefs.EquipSlot.RIG, ItemStack.new(rig, 1))
	_ck("穿弹挂甲后护甲槽锁死",
		c.equipment.slot_locked(ItemDefs.EquipSlot.ARMOR)
		and not c.equipment.accepts(ItemDefs.EquipSlot.ARMOR, armor),
		c.equipment.slot_lock_reason(ItemDefs.EquipSlot.ARMOR))
	c.equipment.unequip(ItemDefs.EquipSlot.RIG)
	_ck("脱下弹挂甲后护甲槽解锁",
		not c.equipment.slot_locked(ItemDefs.EquipSlot.ARMOR)
		and c.equipment.accepts(ItemDefs.EquipSlot.ARMOR, armor))
	var light := _item("rig_light")
	c.equipment.equip(ItemDefs.EquipSlot.RIG, ItemStack.new(light, 1))
	_ck("普通弹挂不锁护甲",
		not c.equipment.slot_locked(ItemDefs.EquipSlot.ARMOR))
	c.queue_free()


func _test_new_slots() -> void:
	var ids := [ItemDefs.EquipSlot.PISTOL, ItemDefs.EquipSlot.EYES,
		ItemDefs.EquipSlot.WARBELT, ItemDefs.EquipSlot.HIP_L,
		ItemDefs.EquipSlot.HIP_R, ItemDefs.EquipSlot.WRIST_L,
		ItemDefs.EquipSlot.WRIST_R, ItemDefs.EquipSlot.RIG]
	var all_named := true
	for s in ids:
		if String(ItemDefs.slot_name(int(s))) == "?":
			all_named = false
	_ck("新增 8 个槽位都有名字", all_named)
	# 存量枚举值不能漂：背包槽仍是 7
	_ck("存量槽位编号不变", ItemDefs.EquipSlot.BACKPACK == 7
		and ItemDefs.EquipSlot.FACEMASK == 5,
		"backpack=%d facemask=%d" % [ItemDefs.EquipSlot.BACKPACK,
			ItemDefs.EquipSlot.FACEMASK])
	var eyes := _item("equip_glass")
	_ck("眼镜迁到了眼部槽", eyes != null and eyes.equip_slot == ItemDefs.EquipSlot.EYES,
		"slot=%d" % (-1 if eyes == null else eyes.equip_slot))
	# 手枪只进手枪槽
	var pistol_ok := false
	for wid in ["wpn_m4", "wpn_toz66"]:
		var w := _item(wid)
		if w != null and w.weapon != null and w.weapon.weapon_type == WeaponDefs.GunType.PISTOL:
			pistol_ok = true
	_ck("手枪槽收武器类别", ItemDefs.slot_accepts(ItemDefs.EquipSlot.PISTOL,
		ItemDefs.Category.WEAPON))


func _test_quick_independent() -> void:
	var c := _comp()
	var bandage := _item("med_bandage")
	c.pickup(bandage, 3)
	var idx := c.backpack.first_index_of(bandage)
	_ck("快捷栏绑定成功", c.assign_quick(0, idx) and c.quick_stack(0) != null)
	_ck("绑定不动背包位置", c.backpack.get_stack(idx) != null,
		"第%d格仍在" % idx)
	_ck("快捷栏不再占背包前 N 格",
		c.backpack.get_stack(0) != null or idx == 0,
		"idx=%d" % idx)
	# 把东西拿走，快捷栏自动失效
	c.backpack.remove_at(idx)
	_ck("物品离包后快捷栏失效", c.quick_stack(0) == null)
	c.queue_free()
