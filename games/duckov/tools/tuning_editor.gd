@tool
class_name TuningEditorPanel
extends Control

## 用 preload 而不是全局类名：headless `--script` 启动时全局类缓存还没刷到新文件，
## 依赖类名会在 CI 里随机炸。preload 是显式的，什么时候都成立。
const _Ref := preload("res://games/duckov/scripts/tuning_ref.gd")
const _LogiMatsTuning := preload("res://games/duckov/scripts/logistics/v2/logi_mats_tuning.gd")
## 数值配置表（data/tuning/*.tres）的可视化编辑面板。
##
## 两种用法：
##   1. 编辑器里：addons/tuning_editor 把它挂到底部面板（和"输出"同一栏），
##      打开项目就能点"数值配置"改，改完点"保存"，再点"应用到数据"重跑生成器。
##   2. 独立跑：godot --path <proj> res://games/duckov/tools/tuning_editor.tscn
##
## 面板只改那八张 .tres，不直接改物品资源；真正落到物品上要重跑
## gen_weapon_data.gd（枪械 / 子弹）和 gen_item_data.gd（其余六类）。
##
## 第九张表 `rust`（锈潮敌人）不是物品表：它的数值运行时从 RustDefs 读，
## 所以"应用到数据"不跑生成器，只把表合并进 RustDefs 的运行时字典。
##
## R-24 加了两件事：
##   1. 三列视图：字段一行里同时给「当前值 / 参照值 / 偏差%」，参照口径见
##      TuningRef（原作真值 -> 基线快照 -> 继承基线，降级会写在列头上）；
##   2. 热重载：打开顶栏「热重载」后，改数值停手 0.5 秒就自动保存 + 就地写回
##      已加载资源，不重启编辑器、不重跑生成器。锈潮 / 后勤就地合并进
##      RustDefs / LogiDefs，物品 / 枪械 / 弹药就地 apply 一遍。

const _SCOPE_LEVEL := "by_level"
const _SCOPE_KEY := "by_key"
const _SCOPE_ID := "by_id"

const _HOT_DELAY := 0.5

var _table_name := ItemTuning.ARMOR
var _table: TuningTable = null
var _scope := ""
var _key: Variant = null
var _dirty := false
var _ids_loaded := false
var _hot := false
var _hot_seq := 0
var _hot_count := 0
var _hot_log := ""

var _table_opt: OptionButton = null
var _search: LineEdit = null
var _note: Label = null
var _tree: Tree = null
var _fields: VBoxContainer = null
var _status: Label = null
var _id_edit: LineEdit = null
var _id_opt: OptionButton = null
var _key_opt: OptionButton = null
var _level_spin: SpinBox = null
var _add_id_btn: Button = null
var _add_level_btn: Button = null
var _add_key_btn: Button = null
var _del_btn: Button = null
var _hot_btn: Button = null
var _tol_spin: SpinBox = null
var _over_chk: CheckBox = null
## 自检用：非空时「保存」写到这个路径，避免测试把真配置改了。
var _save_override := ""


# ------------------------------------------------------------------ 界面

func _ready() -> void:
	_build()
	_load_table(ItemTuning.ARMOR)


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	custom_minimum_size = Vector2(900.0, 460.0)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	# 顶栏：选表 / 搜索 / 保存 / 重载 / 应用
	var top := HBoxContainer.new()
	root.add_child(top)
	top.add_child(_lbl("配置表"))
	_table_opt = OptionButton.new()
	for n in _table_names():
		_table_opt.add_item(_table_label(str(n)))
	_table_opt.custom_minimum_size.x = 110.0
	_table_opt.item_selected.connect(_on_table_picked)
	top.add_child(_table_opt)
	top.add_child(_lbl("搜索"))
	_search = LineEdit.new()
	_search.custom_minimum_size.x = 150.0
	_search.placeholder_text = "筛条目名"
	_search.text_changed.connect(_on_search_changed)
	top.add_child(_search)
	top.add_child(_btn("保存", _on_save))
	top.add_child(_btn("丢弃改动重读", _on_reload))
	top.add_child(_btn("应用到数据", _on_apply))
	_hot_btn = Button.new()
	_hot_btn.toggle_mode = true
	_hot_btn.text = "热重载：关"
	_hot_btn.tooltip_text = "打开后：改数值停手 %.1f 秒自动保存并就地生效。\n" % _HOT_DELAY \
		+ "锈潮 / 后勤 -> 合并进 RustDefs / LogiDefs；\n" \
		+ "物品 / 枪械 / 弹药 -> 就地写回注册表里已加载的资源。\n" \
		+ "不重启、不跑生成器；要落盘成 .tres 仍按「应用到数据」。"
	_hot_btn.toggled.connect(_on_hot_toggled)
	top.add_child(_hot_btn)
	top.add_child(_lbl("偏差容差%"))
	_tol_spin = SpinBox.new()
	_tol_spin.min_value = 0.0
	_tol_spin.max_value = 100.0
	_tol_spin.step = 0.5
	_tol_spin.value = 5.0
	_tol_spin.custom_minimum_size.x = 64.0
	_tol_spin.tooltip_text = "偏差% 超过它就算超差：标黄加「!」，勾「只看超差」时只留这些行"
	_tol_spin.value_changed.connect(func(_v: float) -> void: _refresh_fields())
	top.add_child(_tol_spin)
	_over_chk = CheckBox.new()
	_over_chk.text = "只看超差"
	_over_chk.tooltip_text = "只显示偏差超过容差的字段"
	_over_chk.toggled.connect(func(_b: bool) -> void: _refresh_fields())
	top.add_child(_over_chk)

	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size.y = 34.0
	_note.modulate = Color(0.78, 0.82, 0.9)
	root.add_child(_note)

	# 中间：左边条目列表，右边字段
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 60
	root.add_child(split)

	var left := VBoxContainer.new()
	split.add_child(left)
	var add_bar := HBoxContainer.new()
	left.add_child(add_bar)
	_id_edit = LineEdit.new()
	_id_edit.custom_minimum_size.x = 130.0
	_id_edit.placeholder_text = "单件 id"
	_id_edit.tooltip_text = "填物品 / 武器 / 弹药的 id，或右边下拉里选一件"
	add_bar.add_child(_id_edit)
	_id_opt = OptionButton.new()
	_id_opt.custom_minimum_size.x = 150.0
	_id_opt.add_item("从已有里挑一件…")
	_id_opt.item_selected.connect(_on_id_picked)
	add_bar.add_child(_id_opt)
	_add_id_btn = _btn("+ 单件", _on_add_id)
	add_bar.add_child(_add_id_btn)
	_key_opt = OptionButton.new()
	add_bar.add_child(_key_opt)
	_add_key_btn = _btn("+ 分组", _on_add_key)
	add_bar.add_child(_add_key_btn)
	_level_spin = SpinBox.new()
	_level_spin.min_value = 1.0
	_level_spin.max_value = 12.0
	_level_spin.step = 1.0
	_level_spin.value = 1.0
	_level_spin.custom_minimum_size.x = 60.0
	add_bar.add_child(_level_spin)
	_add_level_btn = _btn("+ 等级", _on_add_level)
	add_bar.add_child(_add_level_btn)
	_del_btn = _btn("删除选中", _on_delete)
	add_bar.add_child(_del_btn)

	_tree = Tree.new()
	_tree.columns = 2
	_tree.hide_root = true
	_tree.set_column_titles_visible(true)
	_tree.set_column_title(0, "条目")
	_tree.set_column_title(1, "已设字段")
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, 220)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.custom_minimum_size.x = 330.0
	_tree.item_selected.connect(_on_entry_selected)
	left.add_child(_tree)

	var right := VBoxContainer.new()
	split.add_child(right)
	var scroller := ScrollContainer.new()
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(scroller)
	_fields = VBoxContainer.new()
	_fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(_fields)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.y = 30.0
	root.add_child(_status)


func _lbl(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


func _table_label(name: String) -> String:
	match name:
		RustTuning.TABLE:
			return "锈潮敌人"
		LogiTuning.TABLE:
			return "后勤"
		WeatherTuning.TABLE:
			return "天气"
		_LogiMatsTuning.TABLE:
			return "后勤 v2"
		EconomyTuning.TABLE:
			return "经济"
		ItemTuning.ARMOR:
			return "护甲"
		ItemTuning.HELMET:
			return "头盔"
		ItemTuning.BACKPACK:
			return "背包"
		ItemTuning.CONTAINER:
			return "容器"
		ItemTuning.FOOD:
			return "食物 / 水"
		ItemTuning.MEDIC:
			return "药品"
		ItemTuning.WEAPON:
			return "枪械"
		ItemTuning.AMMO:
			return "子弹"
	return name


## 下拉里能选的表：八张物品表 + 锈潮敌人 + 后勤。
func _table_names() -> Array:
	var out: Array = []
	for n in ItemTuning.NAMES:
		out.append(str(n))
	out.append(RustTuning.TABLE)
	out.append(LogiTuning.TABLE)
	out.append(EconomyTuning.TABLE)
	out.append(WeatherTuning.TABLE)
	out.append(_LogiMatsTuning.TABLE)
	return out


## 锈潮 / 后勤两张表都没有"单件"这个概念：只有分组。
func _is_group_only() -> bool:
	return _table_name == RustTuning.TABLE or _table_name == LogiTuning.TABLE \
		or _table_name == EconomyTuning.TABLE or _table_name == WeatherTuning.TABLE \
		or _table_name == _LogiMatsTuning.TABLE


# ------------------------------------------------------------------ 读表

func _load_table(name: String) -> void:
	_table_name = name
	if _table_opt != null:
		var idx := _table_names().find(name)
		if idx >= 0:
			_table_opt.selected = idx
	if name == RustTuning.TABLE:
		RustTuning.reload()
		_table = RustTuning.table()
	elif name == LogiTuning.TABLE:
		LogiTuning.reload()
		_table = LogiTuning.table()
	elif name == EconomyTuning.TABLE:
		EconomyTuning.reload()
		_table = EconomyTuning.table()
	elif name == WeatherTuning.TABLE:
		WeatherTuning.reload()
		_table = WeatherTuning.table()
	elif name == _LogiMatsTuning.TABLE:
		_LogiMatsTuning.reload()
		_table = _LogiMatsTuning.table()
	else:
		ItemTuning.reload()
		_table = ItemTuning.table(name)
	_scope = ""
	_key = null
	_dirty = false
	_ids_loaded = false
	_id_opt.clear()
	_id_opt.add_item("从已有里挑一件…")
	var group_only := _is_group_only()
	_id_edit.visible = not group_only
	_id_opt.visible = not group_only
	_add_id_btn.visible = not group_only
	# 分组下拉：枪械填枪种，子弹填弹种档位
	_key_opt.clear()
	var keys := TuningSchema.group_keys(name)
	for k in keys:
		_key_opt.add_item(str(k))
	_key_opt.visible = keys.size() > 0
	_add_key_btn.visible = keys.size() > 0
	_note.text = "%s\n%s" % [_table.note, _Ref.source_note()]
	var can_level := TuningSchema.supports_level(name)
	_level_spin.visible = can_level
	_add_level_btn.visible = can_level
	_refresh_tree()
	_refresh_fields()
	_status.text = "已载入 %s：%d 条（by_id %d / by_key %d / 等级 %d）" % [
		_table.title, _table.entry_count(), _table.by_id.size(),
		_table.by_key.size(), _table.by_level.size()]


func _refresh_tree() -> void:
	if _table == null:
		return
	_tree.clear()
	var root := _tree.create_item()
	var want := _search.text.strip_edges().to_lower()
	var selected: TreeItem = null
	for group in [_SCOPE_LEVEL, _SCOPE_KEY, _SCOPE_ID]:
		var src := _dict_of(group)
		if src.is_empty():
			continue
		var header := root.create_child()
		header.set_text(0, _group_title(group))
		header.set_selectable(0, false)
		header.collapsed = false
		var names := src.keys()
		names.sort()
		for k in names:
			var label := _entry_label(group, k)
			if want != "" and not label.to_lower().contains(want):
				continue
			var it := header.create_child()
			it.set_text(0, label)
			it.set_text(1, _entry_summary(src[k] as Dictionary))
			it.set_metadata(0, group)
			it.set_metadata(1, k)
			if group == _scope and str(k) == str(_key):
				selected = it
	if selected != null:
		selected.select(0)
		_tree.scroll_to_item(selected)
		_on_entry_selected()


func _group_title(group: String) -> String:
	match group:
		_SCOPE_LEVEL:
			return "按等级（改一件 = 改同等级所有件）"
		_SCOPE_KEY:
			return "按分组（枪种 / 弹种档位）"
	return "按单件（优先级最高）"


func _entry_label(group: String, k: Variant) -> String:
	match group:
		_SCOPE_LEVEL:
			return "等级 %d" % int(k)
		_SCOPE_KEY:
			return "分组 %s" % str(k)
	return str(k)


func _entry_summary(d: Dictionary) -> String:
	if d.is_empty():
		return "（空，走上层）"
	var parts: PackedStringArray = []
	for k in d.keys():
		parts.append("%s=%s" % [str(k), _fmt(d[k])])
		if parts.size() >= 4:
			break
	var s := ", ".join(parts)
	return s if d.size() <= 4 else s + " …共%d项" % d.size()


func _fmt(v: Variant) -> String:
	if v is float:
		return str(snappedf(float(v), 0.0001))
	if v is Array:
		var out: PackedStringArray = []
		for e in (v as Array):
			out.append(str(e))
		return "[" + ",".join(out) + "]"
	return str(v)


func _dict_of(group: String) -> Dictionary:
	match group:
		_SCOPE_LEVEL:
			return _table.by_level
		_SCOPE_KEY:
			return _table.by_key
	return _table.by_id


func _entry_dict() -> Dictionary:
	if _scope == "" or _table == null:
		return {}
	var d: Variant = _dict_of(_scope).get(_key, null)
	return {} if d == null else d as Dictionary


## 这一条目"继承完以后"的最终值，用来当控件的灰字初值。
func _preview() -> Dictionary:
	if _table_name == RustTuning.TABLE:
		# 锈潮：上层 = rust_defs.gd 里的策划案基线
		return RustDefs.effective(str(_key)) if _scope == _SCOPE_KEY else {}
	if _table_name == LogiTuning.TABLE:
		# 后勤：上层 = logi_defs.gd 里的策划案基线
		return LogiDefs.effective(str(_key)) if _scope == _SCOPE_KEY else {}
	if _table_name == WeatherTuning.TABLE:
		# 天气：上层 = weather_defs.gd 里的策划案基线
		return WeatherDefs.effective(str(_key)) if _scope == _SCOPE_KEY else {}
	if _table_name == _LogiMatsTuning.TABLE:
		# v2 后勤：上层 = logi_mats.gd 的出厂基线
		return LogiMats.base_group(str(_key)).duplicate() if _scope == _SCOPE_KEY else {}
	if _scope == _SCOPE_ID:
		return _table.merged(str(_key), ItemTuning.level_of(str(_key)), "")
	if _scope == _SCOPE_KEY:
		return _table.merged("", -1, str(_key))
	if _scope == _SCOPE_LEVEL:
		return _table.merged("", int(_key), "")
	return {}


# ------------------------------------------------------------------ 字段区

func _refresh_fields() -> void:
	for c in _fields.get_children():
		(c as Node).free()
	if _scope == "":
		var hint := Label.new()
		hint.text = "左边选一条开始改；没有就按需求点「+ 单件 / + 分组 / + 等级」。\n" \
			+ "优先级：兜底 defaults → 等级 → 分组 → 单件，下面的盖上面的。"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_fields.add_child(hint)
		return

	var entry := _entry_dict()
	var prev := _preview()
	var shown: Array = []
	var seen: Dictionary = {}
	for f in TuningSchema.fields(_table_name):
		var fd := (f as Dictionary).duplicate()
		shown.append(fd)
		seen[str(fd["key"])] = true
	# 条目里已经写了、但不在固定清单里的字段（枪械表尤其多），照样渲染出来
	for k in entry.keys():
		var ks := str(k)
		if seen.has(ks):
			continue
		var meta := TuningSchema.find(_table_name, ks)
		if meta.is_empty():
			meta = TuningSchema.fallback_field(ks)
		shown.append(meta)
		seen[ks] = true
	# 锈潮 / 后勤表：这个分组能调的字段全部列出来，灰字 = 当前基线，改一下就盖住
	if _is_group_only():
		var gkeys: PackedStringArray
		if _table_name == RustTuning.TABLE:
			gkeys = RustTuning.field_keys(str(_key))
		elif _table_name == _LogiMatsTuning.TABLE:
			gkeys = _LogiMatsTuning.field_keys(str(_key))
		elif _table_name == WeatherTuning.TABLE:
			gkeys = WeatherTuning.field_keys(str(_key))
		else:
			gkeys = LogiTuning.field_keys(str(_key))
		for k in gkeys:
			var ks := str(k)
			if seen.has(ks):
				continue
			var meta := TuningSchema.find(_table_name, ks)
			if meta.is_empty():
				meta = TuningSchema.fallback_field(ks)
			shown.append(meta)
			seen[ks] = true

	var head := Label.new()
	head.text = _entry_label(_scope, _key) + " —— 灰字 = 从上层继承，改了就写进这一条"
	if _table_name == RustTuning.TABLE:
		head.text = "%s（%s） —— 灰字 = 策划案基线，改了就盖住它" % [
			RustTuning.group_label(str(_key)), str(_key)]
	elif _table_name == LogiTuning.TABLE:
		head.text = "%s（%s） —— 灰字 = 策划案基线，改了就盖住它" % [
			LogiTuning.group_label(str(_key)), str(_key)]
	elif _table_name == WeatherTuning.TABLE:
		head.text = "%s（%s） —— 灰字 = 策划案基线，改了就盖住它" % [
			WeatherTuning.group_label(str(_key)), str(_key)]
	elif _table_name == _LogiMatsTuning.TABLE:
		head.text = "%s（%s） —— 灰字 = v2 出厂基线，改了就盖住它" % [
			_LogiMatsTuning.group_label(str(_key)), str(_key)]
	head.modulate = Color(0.78, 0.82, 0.9)
	_fields.add_child(head)

	_col_header()
	# 先把每行的偏差算出来：勾了「只看超差」就好整行跳过，不用建了再删
	var over_only := _over_chk != null and _over_chk.button_pressed
	var rows: Array = []
	for f in shown:
		var fd := f as Dictionary
		var k := str(fd["key"])
		var ref := _ref_pair(k, prev)
		var cur: Variant = entry[k] if entry.has(k) else prev.get(k, null)
		var ref_v: Variant = ref.get("value", null) if not ref.is_empty() else null
		var dev: Variant = _Ref.dev_pct(ref_v, cur)
		if over_only and (dev == null or absf(float(dev)) <= _tol()):
			continue
		rows.append([fd, ref, dev])
	if rows.is_empty() and over_only:
		var none := Label.new()
		none.text = "没有偏差超过 %.1f%% 的字段。" % _tol()
		none.modulate = Color(0.7, 0.75, 0.85)
		_fields.add_child(none)
	for r in rows:
		_fields.add_child(_field_row_ex(r[0] as Dictionary, entry, prev,
				r[1] as Dictionary, r[2]))

	if _table_name == ItemTuning.WEAPON or _is_group_only():
		_fields.add_child(_add_field_row(entry))


## 三列表头：字段 / 当前值 / 参照值 / 偏差% / 状态
func _col_header() -> void:
	var hdr := HBoxContainer.new()
	var widths := {
		"字段": 190.0, "当前值": 130.0,
		_Ref.source_label(): 104.0, "偏差%": 96.0, "状态": 150.0,
	}
	for t in ["字段", "当前值", _Ref.source_label(), "偏差%", "状态"]:
		var l := Label.new()
		l.text = str(t)
		l.custom_minimum_size.x = float(widths[t])
		l.modulate = Color(0.72, 0.78, 0.9)
		hdr.add_child(l)
	_fields.add_child(hdr)


## 参照值：优先原作真值 / 基线快照，都没有就退回「不覆盖时的继承值」。
func _ref_pair(key: String, prev: Dictionary) -> Dictionary:
	var id := str(_key) if _scope == _SCOPE_ID else ""
	var r := _Ref.ref_value(_table_name, id, key)
	if not r.is_empty():
		return r
	if prev.has(key):
		return {"value": prev[key], "source": _Ref.S_INHERIT}
	return {}


func _tol() -> float:
	return float(_tol_spin.value) if _tol_spin != null else 5.0


func _field_row(fd: Dictionary, entry: Dictionary, prev: Dictionary) -> Control:
	var key := str(fd["key"])
	var ref := _ref_pair(key, prev)
	var cur: Variant = entry[key] if entry.has(key) else prev.get(key, null)
	var ref_v: Variant = ref.get("value", null) if not ref.is_empty() else null
	return _field_row_ex(fd, entry, prev, ref, _Ref.dev_pct(ref_v, cur))


func _field_row_ex(fd: Dictionary, entry: Dictionary, prev: Dictionary,
		ref: Dictionary, dev: Variant) -> Control:
	var key := str(fd["key"])
	var type := str(fd["type"])
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var name_lbl := Label.new()
	name_lbl.text = str(fd["label"])
	name_lbl.tooltip_text = str(fd.get("hint", "")) + "\n字段名：" + key
	name_lbl.custom_minimum_size.x = 190.0
	row.add_child(name_lbl)

	var has_own := entry.has(key)
	var value: Variant = entry[key] if has_own else prev.get(key, null)
	var ctl: Control = null
	match type:
		TuningSchema.T_ENUM:
			var ob := OptionButton.new()
			for e in TuningSchema.ELEMENTS:
				ob.add_item(str(e))
			ob.selected = maxi(TuningSchema.ELEMENTS.find(str(value).to_upper()), 0)
			ob.custom_minimum_size.x = 130.0
			ob.item_selected.connect(func(idx: int) -> void:
				_set_field(key, str(TuningSchema.ELEMENTS[idx])))
			ctl = ob
		TuningSchema.T_STRING:
			var le := LineEdit.new()
			le.text = "" if value == null else str(value)
			le.custom_minimum_size.x = 260.0
			le.text_changed.connect(func(t: String) -> void: _set_field(key, t))
			ctl = le
		TuningSchema.T_CATEGORIES:
			var le2 := LineEdit.new()
			le2.text = _cat_text(value)
			le2.placeholder_text = "留空 = 什么都收"
			le2.custom_minimum_size.x = 260.0
			le2.tooltip_text = str(fd.get("hint", ""))
			le2.text_changed.connect(func(t: String) -> void: _set_cat_field(key, t))
			ctl = le2
		TuningSchema.T_INT:
			var sb := SpinBox.new()
			sb.min_value = float(fd["min"])
			sb.max_value = float(fd["max"])
			sb.step = float(fd["step"])
			sb.value = 0.0 if value == null else float(value)
			sb.custom_minimum_size.x = 130.0
			sb.value_changed.connect(func(v: float) -> void: _set_field(key, int(round(v))))
			ctl = sb
		_:
			var sb2 := SpinBox.new()
			sb2.min_value = float(fd["min"])
			sb2.max_value = float(fd["max"])
			sb2.step = float(fd["step"])
			sb2.value = 0.0 if value == null else float(value)
			sb2.custom_minimum_size.x = 130.0
			sb2.value_changed.connect(func(v: float) -> void: _set_field(key, v))
			ctl = sb2
	if not has_own:
		ctl.modulate = Color(0.7, 0.72, 0.78)
	row.add_child(ctl)

	var ref_lbl := Label.new()
	ref_lbl.custom_minimum_size.x = 104.0
	ref_lbl.text = "—" if ref.is_empty() else _fmt(ref.get("value", null))
	ref_lbl.tooltip_text = "参照口径：" + str(ref.get("source", "无参照"))
	ref_lbl.modulate = Color(0.72, 0.76, 0.86)
	row.add_child(ref_lbl)

	var dev_lbl := Label.new()
	dev_lbl.custom_minimum_size.x = 96.0
	dev_lbl.text = _Ref.dev_text(dev, _tol())
	if dev == null:
		dev_lbl.modulate = Color(0.7, 0.72, 0.78)
	elif absf(float(dev)) > _tol():
		dev_lbl.modulate = Color(1.0, 0.72, 0.42)
	else:
		dev_lbl.modulate = Color(0.62, 0.86, 0.66)
	dev_lbl.tooltip_text = "" if dev == null else "（当前 − 参照）/ 参照 × 100%"
	row.add_child(dev_lbl)

	var state := Label.new()
	state.text = "本条已设" if has_own else (
		"继承 %s" % _fmt(prev[key]) if prev.has(key) else "未设（用生成器原值）")
	state.custom_minimum_size.x = 150.0
	state.modulate = Color(0.7, 0.75, 0.85)
	row.add_child(state)

	if has_own:
		row.add_child(_btn("清除", func() -> void: _clear_field(key)))
	return row


func _cat_text(v: Variant) -> String:
	if v == null:
		return ""
	if v is Array:
		var out: PackedStringArray = []
		for e in (v as Array):
			out.append(str(e))
		return ",".join(out)
	return str(v)


## 枪械字段太多，用下拉按需往条目里加。
func _add_field_row(entry: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_child(_lbl("加字段"))
	var ob := OptionButton.new()
	ob.custom_minimum_size.x = 260.0
	var opts := TuningSchema.optional(_table_name, str(_key) if _is_group_only() else "")
	for o in opts:
		var od := o as Dictionary
		ob.add_item(str(od["label"]))
	row.add_child(ob)
	var b := _btn("添加", func() -> void:
		var idx := ob.selected
		if idx < 0 or idx >= opts.size():
			return
		var od := opts[idx] as Dictionary
		var key := str(od["key"])
		if not entry.has(key):
			if _table_name == RustTuning.TABLE:
				# 初值取当前基线，免得一加进来就把速度 / 血量写成 0
				entry[key] = RustDefs.num(str(_key), key)
			elif _table_name == LogiTuning.TABLE:
				# 同上：初值取当前基线，免得一加进来就把产能 / 存量写成 0
				entry[key] = LogiDefs.num(str(_key), key)
			elif _table_name == WeatherTuning.TABLE:
				# 同上：初值取当前基线，免得一加进来就把阈值 / 乘区写成 0
				entry[key] = WeatherDefs.num(str(_key), key)
			elif _table_name == _LogiMatsTuning.TABLE:
				entry[key] = LogiMats.base_group(str(_key)).get(key, 0.0)
			else:
				match str(od["type"]):
					TuningSchema.T_ENUM:
						entry[key] = "NONE"
					_:
						entry[key] = 1.0 if key.ends_with("_mul") else 0.0
			_dirty = true
		_refresh_fields()
		_status.text = "已加字段 %s" % key)
	row.add_child(b)
	return row


func _set_field(key: String, value: Variant) -> void:
	var e := _entry_dict()
	if e.is_empty() and _scope == "":
		return
	e[key] = value
	_status.text = "%s 的 %s = %s（记得保存）" % [
		_entry_label(_scope, _key), key, _fmt(value)]
	_touch()


func _set_cat_field(key: String, text: String) -> void:
	var parts := text.split(",", false)
	var arr: Array[String] = []
	for p in parts:
		arr.append(str(p).strip_edges())
	_set_field(key, arr)


func _clear_field(key: String) -> void:
	var e := _entry_dict()
	e.erase(key)
	_refresh_fields()
	_status.text = "已清除 %s 的 %s，回到上层的值" % [_entry_label(_scope, _key), key]
	_touch()


## 任何一次改动都走这里：标脏，热重载开着就排一次延迟生效。
## 用 seq 做取消：连着敲键盘只有最后一次会真的生效。
func _touch() -> void:
	_dirty = true
	if not _hot:
		return
	var tree := get_tree()
	if tree == null:
		return
	_hot_seq += 1
	var seq := _hot_seq
	await tree.create_timer(_HOT_DELAY).timeout
	if seq != _hot_seq or not _hot:
		return
	_hot_fire()


func _on_hot_toggled(on: bool) -> void:
	_hot = on
	if _hot_btn != null:
		_hot_btn.text = "热重载：开" if on else "热重载：关"
	if on and _dirty:
		_hot_seq += 1
		var seq := _hot_seq
		var tree := get_tree()
		if tree == null:
			return
		await tree.create_timer(_HOT_DELAY).timeout
		if seq == _hot_seq and _hot:
			_hot_fire()


## 热重载真正干的事：先落盘，再把值就地推给已经加载的资源 / 运行时字典。
func _hot_fire() -> void:
	_on_save()
	if _is_group_only():
		if _table_name == RustTuning.TABLE:
			RustTuning.apply()
			_hot_log = "热重载：锈潮 %d 个分组已合并进 RustDefs（场上单位下一次决策生效）" \
				% RustTuning.table().by_key.size()
		elif _table_name == WeatherTuning.TABLE:
			WeatherTuning.apply()
			_hot_log = "热重载：天气 %d 个分组已合并进 WeatherDefs（下一个 _process 就生效）" \
				% WeatherTuning.table().by_key.size()
		elif _table_name == _LogiMatsTuning.TABLE:
			_LogiMatsTuning.apply()
			_hot_log = "热重载：后勤 v2 %d 个分组已合并进 LogiMats（下一次采集 / 生产生效）" \
				% _LogiMatsTuning.table().by_key.size()
		else:
			LogiTuning.apply()
			_hot_log = "热重载：后勤 %d 个分组已合并进 LogiDefs（下一次结算生效）" \
				% LogiTuning.table().by_key.size()
	else:
		var n := _apply_loaded()
		_hot_log = "热重载：已就地写回 %d 个已加载资源（不重启、不跑生成器）" % n
	_hot_count += 1
	_status.text = _hot_log
	print("[tuning_editor] " + _hot_log)


## 把当前表的值就地 apply 到注册表里已加载的枪 / 弹 / 物品上。
## 枪械与弹药的分组键要按生成器那套传（枪种 / 口径），否则分组条目吃不到。
func _apply_loaded() -> int:
	var n := 0
	WeaponRegistry.ensure_loaded()
	ItemRegistry.ensure_loaded()
	for w in WeaponRegistry.weapons():
		var wd := w as WeaponData
		if wd == null:
			continue
		ItemTuning.apply_weapon(wd)
		n += 1
		var it := ItemRegistry.item_for_weapon(wd)
		if it != null:
			ItemTuning.apply_item(it, ItemTuning.gun_type_key(wd.weapon_type))
			n += 1
	for a in WeaponRegistry.all_ammo():
		var ad := a as AmmoData
		if ad == null:
			continue
		ItemTuning.apply_ammo(ad)
		n += 1
		var it2 := ItemRegistry.item_for_ammo(ad)
		if it2 != null:
			ItemTuning.apply_item(it2, "" if ad.caliber == null else String(ad.caliber.id))
			n += 1
	for it3 in ItemRegistry.items():
		var d := it3 as ItemData
		if d == null:
			continue
		if d.category == ItemDefs.Category.WEAPON \
				or d.category == ItemDefs.Category.BULLET:
			continue  # 上面按枪 / 弹已经带着分组键处理过
		ItemTuning.apply_item(d)
		n += 1
	return n


## 给自检和脚本用：热重载的状态。
func hot_state() -> Dictionary:
	return {
		"enabled": _hot,
		"applies": _hot_count,
		"touched": _hot_seq,
		"log": _hot_log,
		"source": _Ref.source_label(),
		"tol": _tol(),
		"dirty": _dirty,
	}


# ------------------------------------------------------------------ 事件

func _on_table_picked(idx: int) -> void:
	var names := _table_names()
	if idx < 0 or idx >= names.size():
		return
	_load_table(str(names[idx]))


func _on_search_changed(_t: String) -> void:
	_refresh_tree()


func _on_entry_selected() -> void:
	var it := _tree.get_selected()
	if it == null:
		_scope = ""
		_key = null
		_refresh_fields()
		return
	var g := str(it.get_metadata(0))
	if g == "":
		return
	_scope = g
	_key = it.get_metadata(1)
	_refresh_fields()


func _on_id_picked(idx: int) -> void:
	if idx <= 0:
		return
	_id_edit.text = _id_opt.get_item_text(idx)


func _fill_ids() -> void:
	if _ids_loaded:
		return
	_ids_loaded = true
	# 锈潮 / 后勤两张表没有物品目录可扫
	if _is_group_only():
		return
	var ids: PackedStringArray = []
	# 直接扫目录拿文件名：编辑器里资源会变成 placeholder，读 id 不可靠，
	# 而物品 id 本来就等于文件名，扫目录又快又准。
	var dirs: Array[String] = []
	match _table_name:
		ItemTuning.WEAPON:
			dirs = [WeaponRegistry.DIR_WEAPONS]
		ItemTuning.AMMO:
			dirs = [WeaponRegistry.DIR_AMMO]
		_:
			dirs = ["res://games/duckov/data/items/%s" % _table_name]
	for d in dirs:
		_collect_ids(str(d), ids)
	ids.sort()
	for i in ids:
		_id_opt.add_item(str(i))


func _collect_ids(dir: String, sink: PackedStringArray) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	for f in da.get_files():
		if str(f).ends_with(".tres") and not str(f).begins_with("_"):
			sink.append(str(f).get_basename())
	for sub in da.get_directories():
		_collect_ids(dir + "/" + str(sub), sink)


func _on_add_id() -> void:
	var id := _id_edit.text.strip_edges()
	if id == "":
		_fill_ids()
		_status.text = "先填 id，或在右边下拉里挑一件（下拉第一次点开会读全部物品）"
		return
	if not _table.by_id.has(id):
		_table.by_id[id] = {}
	_dirty = true
	_scope = _SCOPE_ID
	_key = id
	_refresh_tree()
	_refresh_fields()
	_status.text = "已新建单件条目 %s" % id


func _on_add_key() -> void:
	var idx := _key_opt.selected
	if idx < 0:
		return
	var k := _key_opt.get_item_text(idx)
	if not _table.by_key.has(k):
		_table.by_key[k] = {}
	_dirty = true
	_scope = _SCOPE_KEY
	_key = k
	_refresh_tree()
	_refresh_fields()


func _on_add_level() -> void:
	var lv := int(_level_spin.value)
	if not _table.by_level.has(lv):
		_table.by_level[lv] = {}
	_dirty = true
	_scope = _SCOPE_LEVEL
	_key = lv
	_refresh_tree()
	_refresh_fields()


func _on_delete() -> void:
	if _scope == "":
		return
	_dict_of(_scope).erase(_key)
	_dirty = true
	_scope = ""
	_key = null
	_refresh_tree()
	_refresh_fields()
	_status.text = "已删除条目"


func _on_save() -> void:
	if _table == null:
		return
	var dir := ItemTuning.DIR
	if _table_name == RustTuning.TABLE:
		dir = RustTuning.DIR
	elif _table_name == _LogiMatsTuning.TABLE:
		dir = _LogiMatsTuning.DIR
	elif _table_name == LogiTuning.TABLE:
		dir = LogiTuning.DIR
	elif _table_name == WeatherTuning.TABLE:
		dir = WeatherTuning.DIR
	var path := _save_override if _save_override != "" else "%s/%s.tres" % [dir, _table_name]
	var err := ResourceSaver.save(_table, path)
	_dirty = false
	if err == OK:
		if _table_name == RustTuning.TABLE:
			_status.text = "已保存到 %s。点「应用到数据」合并进 RustDefs（不跑生成器）。" % path
		elif _table_name == WeatherTuning.TABLE:
			_status.text = "已保存到 %s。点「应用到数据」合并进 WeatherDefs（不跑生成器）。" % path
		elif _table_name == LogiTuning.TABLE:
			_status.text = "已保存到 %s。点「应用到数据」合并进 LogiDefs（不跑生成器）。" % path
		elif _table_name == _LogiMatsTuning.TABLE:
			_status.text = "已保存到 %s。点「应用到数据」合并进 LogiMats（不跑生成器）。" % path
		else:
			_status.text = "已保存到 %s。要让物品真的变，点「应用到数据」重跑生成器。" % path
	else:
		_status.text = "保存失败 err=%d" % err


func _on_reload() -> void:
	_load_table(_table_name)
	_status.text = "已重新读取磁盘上的配置（未保存的改动丢了）"


## 调两个生成器把配置写回物品 / 枪械 / 弹药。编辑器里会卡几秒，属正常。
func _on_apply() -> void:
	# 锈潮不走生成器：数值本来就是运行时读的，合并一次即可
	if _table_name == RustTuning.TABLE:
		RustTuning.apply()
		var n := RustTuning.table().by_key.size()
		_status.text = "锈潮数值已合并进 RustDefs（%d 个分组）。\n" % n \
			+ "场上单位下一次决策就吃到新值：蜂群 0.5 s 一次，屠夫每帧。"
		print("[tuning_editor] rust apply: " + _status.text)
		return
	# 后勤同理：采集 / 精炼 / 据点结算每帧从 LogiDefs 读，合并一次即可
	if _table_name == LogiTuning.TABLE:
		LogiTuning.apply()
		var n2 := LogiTuning.table().by_key.size()
		_status.text = "后勤数值已合并进 LogiDefs（%d 个分组）。\n" % n2 \
			+ "下一个采集读条 / 精炼批次 / 据点结算就吃到新值。"
		print("[tuning_editor] logi apply: " + _status.text)
		return
	# 天气同理：NoiseBus / 感知 / 载具 / 卡壳每帧从 WeatherDefs 读，合并一次即可
	if _table_name == WeatherTuning.TABLE:
		WeatherTuning.apply()
		var n3 := WeatherTuning.table().by_key.size()
		_status.text = "天气数值已合并进 WeatherDefs（%d 个分组）。\n" % n3 \
			+ "下一个 _process 就吃到新值。"
		print("[tuning_editor] weather apply: " + _status.text)
		return
	if _table_name == _LogiMatsTuning.TABLE:
		_LogiMatsTuning.apply()
		var n4 := _LogiMatsTuning.table().by_key.size()
		_status.text = "后勤 v2 数值已合并进 LogiMats（%d 个分组）。\n" % n4 \
			+ "下一次采集读条 / 精炼批次 / 订单推进就吃到新值。"
		print("[tuning_editor] logi-v2 apply: " + _status.text)
		return
	var exe := OS.get_executable_path()
	var proj := ProjectSettings.globalize_path("res://")
	var scripts := [
		"res://games/duckov/tools/gen_weapon_data.gd",
		"res://games/duckov/tools/gen_item_data.gd",
	]
	var lines: PackedStringArray = []
	for s in scripts:
		var out: Array = []
		var code := OS.execute(exe, ["--headless", "--path", proj, "--script", str(s)], out)
		lines.append("%s -> exit %d" % [str(s).get_file(), code])
		for l in out:
			var t := str(l).strip_edges()
			if t != "":
				lines.append("  " + t)
	_status.text = "\n".join(lines)
	print("[tuning_editor] apply:\n" + _status.text)
