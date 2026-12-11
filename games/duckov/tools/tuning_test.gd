extends Node
## 数值配置（data/tuning/*.tres）的自检：
##   1. 八张表都能读到；
##   2. 已经生成的 .tres 里的数值 == 配置里的数值（说明"配置说了算"真的成立）；
##   3. 改配置 -> apply_* 之后数值真的变了（说明以后调数值不用改代码）。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/tuning_test.tscn

var _results: Array = []


func _ready() -> void:
	ItemRegistry.reload()
	WeaponRegistry.reload()
	ItemTuning.reload()
	_test_tables()
	_test_armor()
	_test_backpack()
	_test_container()
	_test_use()
	_test_ammo()
	_test_weapon_knobs()
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[tuning] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0 if passed == _results.size() else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_results.append(ok)
	print("[tuning] %-40s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _test_tables() -> void:
	for n in ItemTuning.NAMES:
		var t := ItemTuning.table(String(n))
		_check("配置表能读到：%s" % String(n), t != null and t.title != "",
			"" if t == null else "%s（%d 条）" % [t.title, t.entry_count()])


## 护甲 / 头盔：资源里的护甲值和耐久必须等于配置（by_id 优先，否则按等级梯度）。
func _test_armor() -> void:
	for pair in [[ItemDefs.Category.ARMOR, ItemTuning.ARMOR, "护甲"],
			[ItemDefs.Category.HELMET, ItemTuning.HELMET, "头盔"]]:
		var cat := int((pair as Array)[0])
		var name := String((pair as Array)[1])
		var label := String((pair as Array)[2])
		var t := ItemTuning.table(name)
		var bad := 0
		var n := 0
		for d in ItemRegistry.items_by_category(cat):
			var it := d as ItemData
			var lv := ItemTuning.level_of(it.id)
			if lv < 0 or not t.has_entry(it.id, lv, String(label)):
				continue
			var m := t.merged(it.id, lv, "")
			n += 1
			if m.has("armor") and not is_equal_approx(it.armor_value, float(m["armor"])):
				bad += 1
			if m.has("durability") and not is_equal_approx(it.max_durability, float(m["durability"])):
				bad += 1
		_check("%s 的护甲值 / 耐久与配置一致" % label, bad == 0,
			"checked=%d bad=%d" % [n, bad])


func _test_backpack() -> void:
	var t := ItemTuning.table(ItemTuning.BACKPACK)
	var bad := 0
	for d in ItemRegistry.items_by_category(ItemDefs.Category.BACKPACK):
		var it := d as ItemData
		var lv := ItemTuning.level_of(it.id)
		if lv < 0 or not t.has_entry(it.id, lv, ""):
			continue
		var m := t.merged(it.id, lv, "")
		if m.has("capacity") and it.capacity_bonus != int(m["capacity"]):
			bad += 1
		if m.has("weight_bonus") and not is_equal_approx(it.weight_bonus, float(m["weight_bonus"])):
			bad += 1
	_check("背包的格数 / 负重上限与配置一致", bad == 0, "bad=%d" % bad)


func _test_container() -> void:
	var t := ItemTuning.table(ItemTuning.CONTAINER)
	var bad := 0
	var n := 0
	for d in ItemRegistry.items_by_category(ItemDefs.Category.CONTAINER):
		var it := d as ItemData
		var m := t.merged(it.id, -1, "")
		if m.is_empty():
			continue
		n += 1
		if it.container_capacity != int(m.get("capacity", it.container_capacity)):
			bad += 1
		if it.container_columns != int(m.get("columns", it.container_columns)):
			bad += 1
		var want := ItemTuning._categories(m.get("categories", []))
		if want != it.container_categories:
			bad += 1
	_check("容器的格数 / 列数 / 类别白名单与配置一致", bad == 0, "checked=%d bad=%d" % [n, bad])


func _test_use() -> void:
	for pair in [[ItemDefs.Category.FOOD, ItemTuning.FOOD, "食物"],
			[ItemDefs.Category.MEDIC, ItemTuning.MEDIC, "药品"]]:
		var cat := int((pair as Array)[0])
		var name := String((pair as Array)[1])
		var label := String((pair as Array)[2])
		var t := ItemTuning.table(name)
		var bad := 0
		for d in ItemRegistry.items_by_category(cat):
			var it := d as ItemData
			var m := t.merged(it.id, -1, "")
			if m.is_empty():
				continue
			if not is_equal_approx(it.use_heal, float(m.get("heal", it.use_heal))) \
					or not is_equal_approx(it.use_energy, float(m.get("energy", it.use_energy))) \
					or not is_equal_approx(it.use_water, float(m.get("water", it.use_water))):
				bad += 1
		_check("%s 的使用效果与配置一致" % label, bad == 0, "bad=%d" % bad)


func _test_ammo() -> void:
	var t := ItemTuning.table(ItemTuning.AMMO)
	var bad := 0
	var n := 0
	for a in WeaponRegistry.all_ammo():
		var am := a as AmmoData
		var key := ItemTuning.ammo_tier_key(am.tier)
		var m := t.merged(am.id, -1, key)
		if m.is_empty():
			continue
		n += 1
		if not is_equal_approx(am.damage_multiplier, float(m.get("dmg", am.damage_multiplier))) \
				or not is_equal_approx(am.armor_piercing, float(m.get("ap", am.armor_piercing))) \
				or not is_equal_approx(am.armor_break, float(m.get("brk", am.armor_break))) \
				or not is_equal_approx(am.penetrate, float(m.get("pen", am.penetrate))):
			bad += 1
	_check("子弹的伤害倍率 / 穿甲与配置一致", bad == 0, "checked=%d bad=%d" % [n, bad])
	# 同一档位的弹必须同参数（否则配置里 by_key 改一批会连带改到不该改的）
	var mixed := 0
	for tier in ItemTuning.AMMO_TIER_KEYS:
		var key := String(ItemTuning.AMMO_TIER_KEYS[tier])
		if not t.by_key.has(key):
			continue
		var ref := t.by_key[key] as Dictionary
		for a in WeaponRegistry.all_ammo():
			var am := a as AmmoData
			if am.tier != int(tier) or t.by_id.has(am.id):
				continue
			if not is_equal_approx(am.damage_multiplier, float(ref.get("dmg", 1.0))):
				mixed += 1
	_check("同一弹种档位内的弹参数一致", mixed == 0, "mixed=%d" % mixed)


## 改配置 -> 立刻生效（只改内存里的副本，不落盘）。
func _test_weapon_knobs() -> void:
	var gun := WeaponRegistry.weapon_by_id("m4")
	if gun == null:
		for w in WeaponRegistry.weapons():
			if (w as WeaponData).id == "m4":
				gun = w as WeaponData
				break
	if gun == null:
		_check("找得到 M4 做旋钮测试", false)
		return
	var t := ItemTuning.table(ItemTuning.WEAPON)
	var base_dmg := gun.base_stats.damage
	var base_rpm := gun.base_stats.rpm

	# 1) by_id 绝对值
	t.by_id["m4"] = {"damage": 123.0}
	var copy := gun.duplicate(true) as WeaponData
	ItemTuning.apply_weapon(copy)
	_check("by_id 能直接改伤害", is_equal_approx(copy.base_stats.damage, 123.0),
		"%.1f -> %.1f" % [base_dmg, copy.base_stats.damage])

	# 2) by_key 乘区（按枪种改一批）
	t.by_id.erase("m4")
	t.by_key["AR"] = {"rpm_mul": 2.0, "damage_mul": 0.5}
	var copy2 := gun.duplicate(true) as WeaponData
	ItemTuning.apply_weapon(copy2)
	_check("by_key 乘区能改射速和伤害",
		is_equal_approx(copy2.base_stats.rpm, base_rpm * 2.0)
		and is_equal_approx(copy2.base_stats.damage, base_dmg * 0.5),
		"rpm %.0f -> %.0f  dmg %.1f -> %.1f" % [
			base_rpm, copy2.base_stats.rpm, base_dmg, copy2.base_stats.damage])

	# 3) 绝对值和乘区同时给：先绝对后乘
	t.by_id["m4"] = {"damage": 100.0}
	var copy3 := gun.duplicate(true) as WeaponData
	ItemTuning.apply_weapon(copy3)
	_check("绝对值 + 乘区同时给时先绝对后乘",
		is_equal_approx(copy3.base_stats.damage, 50.0), "%.1f" % copy3.base_stats.damage)

	# 还原，别把后面的用例带歪
	t.by_id.erase("m4")
	t.by_key["AR"] = {}

	# 4) 子弹：爆炸参数走 modifiers
	var t2 := ItemTuning.table(ItemTuning.AMMO)
	var he: AmmoData = null
	for a in WeaponRegistry.all_ammo():
		if (a as AmmoData).id == "thr_he":
			he = a as AmmoData
			break
	if he == null:
		_check("找得到手雷弹做爆炸参数测试", false)
		return
	var saved: Dictionary = t2.by_id.get("thr_he", {}) as Dictionary
	t2.by_id["thr_he"] = {"boom": 999.0, "radius": 12.0, "fuse": 4.0}
	var he_copy := he.duplicate(true) as AmmoData
	ItemTuning.apply_ammo(he_copy)
	var got := {"boom": 0.0, "radius": 0.0, "fuse": 0.0}
	for sm in he_copy.modifiers:
		var m := sm as StatMod
		match String(m.stat):
			"explosion_damage":
				got["boom"] = m.value
			"explosion_range":
				got["radius"] = m.value
			"fuse_time":
				got["fuse"] = m.value
	_check("子弹的爆炸伤害 / 半径 / 引信能配置",
		is_equal_approx(float(got["boom"]), 999.0)
		and is_equal_approx(float(got["radius"]), 12.0)
		and is_equal_approx(float(got["fuse"]), 4.0), str(got))
	if saved.is_empty():
		t2.by_id.erase("thr_he")
	else:
		t2.by_id["thr_he"] = saved
