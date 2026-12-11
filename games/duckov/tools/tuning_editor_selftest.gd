extends Node
## 数值配置面板的自检（headless 跑）：
##   1. 面板能构建出来，八张表都能载入并列出条目；
##   2. 选中条目 -> 改字段 -> 字段真的写进配置字典，清除能退回去；
##   3. 新建 / 删除条目可用；
##   4. 保存能落盘再读回来（用临时文件，不碰真配置）；
##   5. 面板里改的数，经 apply_weapon / apply_ammo 真的改变枪械和弹药；
##   6. 第九张表"锈潮敌人"能载入、能改、改完合并进 RustDefs（不跑生成器）。
##   7. R-24：三列视图有参照值列与偏差%，「只看超差」能过滤；
##   8. R-24：热重载打开后改数值停手即生效，注册表里的资源当场吃到新值。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/tuning_editor_selftest.tscn

const TMP := "res://games/duckov/data/tuning/_selftest.tres"
const PANEL := preload("res://games/duckov/tools/tuning_editor.gd")
const _Ref := preload("res://games/duckov/scripts/tuning_ref.gd")

var _ok := 0
var _total := 0
var _panel = null


func _ready() -> void:
	ItemRegistry.reload()
	WeaponRegistry.reload()
	_panel = PANEL.new()
	add_child(_panel)

	_test_build()
	_test_all_tables()
	_test_rust_table()
	_test_edit_armor()
	_test_add_delete()
	_test_id_picker()
	_test_save_roundtrip()
	_test_weapon_knob()
	_test_ammo_knob()
	_test_apply_button()
	_test_ref_column()
	await _test_hot_reload()

	print("[tuning_ui] result: %d/%d passed" % [_ok, _total])
	get_tree().quit(0 if _ok == _total else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_total += 1
	if ok:
		_ok += 1
	print("[tuning_ui] %-38s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _test_build() -> void:
	var tree := _find(_panel, "Tree") as Tree
	_check("面板能构建（有条目树）", tree != null)
	_check("面板有字段编辑区", _find(_panel, "ScrollContainer") != null)
	var buttons := 0
	for n in _all(_panel):
		if n is Button:
			buttons += 1
	_check("顶栏按钮都在（保存 / 重读 / 应用）", buttons >= 6, "buttons=%d" % buttons)


func _test_all_tables() -> void:
	for n in ItemTuning.NAMES:
		var name := str(n)
		_panel._load_table(name)
		var tree := _find(_panel, "Tree") as Tree
		var count := _count_leaves(tree)
		_check("载入 %s 并列出条目" % name,
			_panel._table != null and count > 0, "条目=%d" % count)


func _test_edit_armor() -> void:
	_panel._load_table(ItemTuning.ARMOR)
	_pick_entry(_panel, "by_id", "armor_lv4_snow")
	var entry: Dictionary = _panel._entry_dict()
	_check("能选中单件条目 armor_lv4_snow", not entry.is_empty(), str(entry))

	var spin := _spin_for(_panel, "护甲值")
	if spin == null:
		_check("找得到护甲值那个输入框", false)
		return
	_check("护甲值输入框显示的是配置里的值",
		is_equal_approx(spin.value, float(entry.get("armor", 0.0))),
		"%.2f" % spin.value)

	spin.value = 7.5
	spin.value_changed.emit(7.5)
	_check("改输入框 -> 写进配置字典",
		is_equal_approx(float(_panel._entry_dict().get("armor", -1.0)), 7.5),
		str(_panel._entry_dict()))

	# 改完要真的影响最终物品：拿一件护甲跑一遍 apply_item
	var probe := ItemData.new()
	probe.id = "armor_lv4_snow"
	probe.category = ItemDefs.Category.ARMOR
	ItemTuning.apply_item(probe)
	_check("改完 -> 物品的护甲值跟着变",
		is_equal_approx(probe.armor_value, 7.5), "armor=%.2f" % probe.armor_value)

	_panel._clear_field("armor")
	_check("清除 -> 退回上层继承的值", not _panel._entry_dict().has("armor"))


func _test_add_delete() -> void:
	_panel._load_table(ItemTuning.FOOD)
	_panel._id_edit.text = "selftest_food"
	_panel._on_add_id()
	_check("能新建单件条目", _panel._table.by_id.has("selftest_food"))
	_panel._set_field("energy", 33.0)
	_check("新条目能写字段",
		is_equal_approx(float((_panel._table.by_id["selftest_food"] as Dictionary).get("energy", 0.0)), 33.0))
	_panel._on_delete()
	_check("能删掉条目", not _panel._table.by_id.has("selftest_food"))
	_panel._id_edit.text = ""


func _test_save_roundtrip() -> void:
	var t := TuningTable.new()
	t.title = "自检"
	t.by_id = {"x": {"armor": 9.0}}
	var err := ResourceSaver.save(t, TMP)
	var back := load(TMP) as TuningTable
	var got := -1.0
	if back != null:
		got = float((back.by_id["x"] as Dictionary).get("armor", -1.0))
	_check("保存 -> 再读回来值不变", err == OK and is_equal_approx(got, 9.0),
		"err=%d got=%.2f" % [err, got])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


## "从已有里挑一件"那个下拉，靠扫目录拿到 id 列表。
func _test_id_picker() -> void:
	for pair in [[ItemTuning.FOOD, 50], [ItemTuning.WEAPON, 20], [ItemTuning.AMMO, 50]]:
		var name := str((pair as Array)[0])
		var at_least := int((pair as Array)[1])
		_panel._load_table(name)
		_panel._fill_ids()
		var n := int(_panel._id_opt.item_count)
		_check("“挑一件”下拉能列出 %s 的 id" % name, n > at_least, "可选=%d" % n)


## "应用到数据"按钮：真去跑两个生成器。配置没动，跑完数据应和原来一样。
func _test_apply_button() -> void:
	_panel._on_reload()
	_panel._on_apply()
	var txt := str(_panel._status.text)
	_check("“应用到数据”能跑通两个生成器",
		txt.contains("gen_weapon_data.gd") and txt.contains("gen_item_data.gd")
		and txt.contains("exit 0"),
		txt.substr(0, mini(txt.length(), 160)).replace("\n", " | "))


## 第九张表"锈潮敌人"：不是物品表，所以不显示等级 / 单件，也不跑生成器。
func _test_rust_table() -> void:
	_check("锈潮表 不按等级建条目", not TuningSchema.supports_level(RustTuning.TABLE))
	_check("锈潮表 不共用物品字段（value / weight …）",
		TuningSchema.fields(RustTuning.TABLE).is_empty())
	# 分组数跟着 `RustDefs.GROUPS` 走：S1 加了 `zone`、S3 加了 `rust_downstream`、
	# S2 加了 `fog`，写死 18 会让这条一直红，红的又不是真的坏了
	_check("锈潮表 分组下拉的分组数 == RustDefs.GROUPS",
		TuningSchema.group_keys(RustTuning.TABLE).size() == RustDefs.GROUPS.size(),
		"%d 个" % TuningSchema.group_keys(RustTuning.TABLE).size())
	# 表数跟着 ItemTuning.NAMES + 锈潮 + 后勤 走：写死 9 会在加表后一直红，
	# 红的又不是面板坏了（与上面分组数同理）
	_check("面板 表下拉里能选到锈潮敌人",
		_panel._table_opt.item_count == _panel._table_names().size()
		and _panel._table_names().has(RustTuning.TABLE),
		"%d 张表" % _panel._table_opt.item_count)

	_panel._load_table(RustTuning.TABLE)
	_check("锈潮表 能载入并列出全部分组", _panel._table != null
		and _count_leaves(_find(_panel, "Tree") as Tree) == RustDefs.GROUPS.size(),
		"条目=%d" % _count_leaves(_find(_panel, "Tree") as Tree))
	_check("锈潮表 隐藏单件 / 等级控件",
		not _panel._id_edit.visible and not _panel._level_spin.visible)

	_pick_entry(_panel, "by_key", "swarm")
	var base := RustDefs.num("swarm", "speed_patrol")
	_check("锈潮表 灰字显示的是策划案基线", base > 0.0, "%.2f m/s" % base)

	_panel._set_field("speed_patrol", 9.9)
	_panel._on_apply()
	var txt := str(_panel._status.text)
	_check("锈潮表 改完 apply -> 立刻合并进 RustDefs（不跑生成器）",
		is_equal_approx(RustDefs.num("swarm", "speed_patrol"), 9.9)
		and not txt.contains("gen_weapon_data.gd") and txt.contains("RustDefs"),
		"%.2f | %s" % [RustDefs.num("swarm", "speed_patrol"),
			txt.substr(0, mini(txt.length(), 60)).replace("\n", " / ")])

	_panel._clear_field("speed_patrol")
	_panel._on_apply()
	_check("锈潮表 清除 -> 回到策划案基线",
		is_equal_approx(RustDefs.num("swarm", "speed_patrol"), base),
		"%.2f" % RustDefs.num("swarm", "speed_patrol"))


## 面板里改枪械乘区，最终 WeaponStats 要跟着变。
func _test_weapon_knob() -> void:
	_panel._load_table(ItemTuning.WEAPON)
	_pick_entry(_panel, "by_key", "AR")
	_panel._set_field("damage_mul", 2.0)
	var gun := _first_gun_of_type(WeaponDefs.GunType.AR)
	if gun == null:
		_check("找得到一把 AR 验证乘区", false)
		return
	var base := gun.base_stats.damage
	var copy := gun.duplicate(true) as WeaponData
	ItemTuning.apply_weapon(copy)
	_check("面板改乘区 -> 枪械伤害翻倍",
		is_equal_approx(copy.base_stats.damage, base * 2.0),
		"%.1f -> %.1f" % [base, copy.base_stats.damage])
	_panel._clear_field("damage_mul")


## 面板里改子弹档位，最终 AmmoData 要跟着变。
func _test_ammo_knob() -> void:
	_panel._load_table(ItemTuning.AMMO)
	_pick_entry(_panel, "by_key", "NORMAL")
	var before := float((_panel._table.by_key["NORMAL"] as Dictionary).get("dmg", 0.0))
	_panel._set_field("dmg", before + 1.0)
	var am := _first_ammo_of_tier(WeaponDefs.AmmoTier.NORMAL)
	if am == null:
		_check("找得到一发普通弹验证", false)
		return
	var copy := am.duplicate(true) as AmmoData
	ItemTuning.apply_ammo(copy)
	_check("面板改子弹 -> 弹药伤害倍率跟着变",
		is_equal_approx(copy.damage_multiplier, before + 1.0),
		"%.2f -> %.2f" % [before, copy.damage_multiplier])
	_panel._set_field("dmg", before)


# ------------------------------------------------------------------ 工具

## R-24：三列视图（当前值 / 参照值 / 偏差%）+ 只看超差。
func _test_ref_column() -> void:
	_panel._load_table(ItemTuning.ARMOR)
	_pick_entry(_panel, "by_id", "armor_lv4_snow")
	var src := _Ref.source_label()
	var header := false
	for n in _all(_panel):
		if n is Label and (n as Label).text == src:
			header = true
	_check("三列表头写的是当前参照口径「%s」" % src, header)

	var ok_math := absf(float(_Ref.dev_pct(100.0, 110.0)) - 10.0) < 0.001 \
		and _Ref.dev_pct(0.0, 5.0) == null \
		and _Ref.dev_pct("x", 1.0) == null
	_check("偏差口径 (当前-参照)/参照；参照为 0 或非数值时不算", ok_math)
	_check("超容差打感叹号、容差内不打",
		_Ref.dev_text(12.0, 5.0).contains("!") \
		and not _Ref.dev_text(1.0, 5.0).contains("!"))

	var all_rows := _count_rows()
	_panel._over_chk.button_pressed = true
	_panel._tol_spin.value = 0.0
	_panel._tol_spin.value_changed.emit(0.0)
	var over_rows := _count_rows()
	_panel._over_chk.button_pressed = false
	_panel._tol_spin.value = 5.0
	_panel._refresh_fields()
	_check("「只看超差」能过滤字段行", over_rows <= all_rows and over_rows >= 1,
		"全部=%d 超差=%d" % [all_rows, over_rows])


## R-24：热重载 —— 改完停手就自动保存 + 就地写回，不重启、不跑生成器。
func _test_hot_reload() -> void:
	_panel._load_table(ItemTuning.ARMOR)
	_pick_entry(_panel, "by_id", "armor_lv4_snow")
	var it := ItemRegistry.item_by_id("armor_lv4_snow")
	if it == null:
		_check("注册表里有 armor_lv4_snow 这件护甲", false)
		return
	var spin := _spin_for(_panel, "护甲值")
	if spin == null:
		_check("找得到护甲值输入框（热重载用）", false)
		return
	var orig := float(spin.value)
	var before := int(_panel.hot_state()["applies"])
	# 存到临时文件，别把真配置改了
	_panel._save_override = TMP
	_panel._on_hot_toggled(true)
	_check("热重载能打开", bool(_panel.hot_state()["enabled"]))

	spin.value = orig + 3.0
	spin.value_changed.emit(orig + 3.0)
	await get_tree().create_timer(0.9).timeout
	var st: Dictionary = _panel.hot_state()
	_check("改完停手 -> 自动 apply 了一遍", int(st["applies"]) == before + 1,
		"applies=%d log=%s" % [int(st["applies"]), str(st["log"])])
	_check("热重载：注册表里那件护甲当场吃到新值（没重启、没跑生成器）",
		is_equal_approx(it.armor_value, orig + 3.0),
		"%.2f -> %.2f" % [orig, it.armor_value])

	spin.value = orig
	spin.value_changed.emit(orig)
	await get_tree().create_timer(0.9).timeout
	_check("热重载：改回去也立即生效", is_equal_approx(it.armor_value, orig),
		"%.2f" % it.armor_value)

	_panel._on_hot_toggled(false)
	_panel._save_override = ""
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func _pick_entry(panel, scope: String, key: String) -> void:
	var tree := _find(panel, "Tree") as Tree
	var root := tree.get_root()
	for g in root.get_children():
		for it in (g as TreeItem).get_children():
			if str((it as TreeItem).get_metadata(0)) == scope \
					and str((it as TreeItem).get_metadata(1)) == key:
				(it as TreeItem).select(0)
				panel._on_entry_selected()
				return


func _spin_for(panel, field_label: String) -> SpinBox:
	for n in _all(panel):
		if not (n is Label):
			continue
		if (n as Label).text != field_label:
			continue
		var row := (n as Node).get_parent()
		for c in row.get_children():
			if c is SpinBox:
				return c as SpinBox
	return null


func _first_gun_of_type(t: int) -> WeaponData:
	for w in WeaponRegistry.weapons():
		var g := w as WeaponData
		if g.weapon_type == t:
			return g
	return null


func _first_ammo_of_tier(t: int) -> AmmoData:
	for a in WeaponRegistry.all_ammo():
		var am := a as AmmoData
		if am.tier == t:
			return am
	return null


func _count_leaves(tree: Tree) -> int:
	var n := 0
	var root := tree.get_root()
	if root == null:
		return 0
	for g in root.get_children():
		n += (g as TreeItem).get_child_count()
	return n


## 字段区里的行数（表头 + 每行字段都是 HBoxContainer）。
func _count_rows() -> int:
	var n := 0
	if _panel._fields == null:
		return 0
	for c in (_panel._fields as Node).get_children():
		if c is HBoxContainer:
			n += 1
	return n


func _find(root: Node, cls: String) -> Node:
	if root.get_class() == cls:
		return root
	for c in root.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _all(root: Node) -> Array:
	var out: Array = [root]
	for c in root.get_children():
		out.append_array(_all(c))
	return out
