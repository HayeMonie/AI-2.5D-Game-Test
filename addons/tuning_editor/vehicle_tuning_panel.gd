@tool
extends Control
## V-06 ｜ 载具数值面板：`vehicle_parts`（部件血量 / 倍率）与
## `vehicle_defs`（档位表）两张表的可视化编辑 + 热重载。
##
## 挂在编辑器底部面板（和"数值配置"同一栏，见同目录的 `plugin.gd`）。
## 为什么不直接塞进通用的 `games/duckov/tools/tuning_editor.gd`：那张面板的
## 条目是"物品单件 / 枪种分组"，载具这两张表是**按档位 id 覆盖**的，
## 条目语义对不上；单开一页是更省事也更少踩别人脚的做法。
##
## 三种生效方式：
##   1. 「保存」        只落盘 .tres；
##   2. 「应用到数据」  重读两张表 + 推给场上所有载具（`VehicleTuning.apply_all()`）；
##   3. 「热重载：开」  改数值停手 0.5 s 自动 1+2，不重启、不跑生成器。
## 另外 `plugin.gd` 监听磁盘：在外部改了 .tres 也会自动走 2。

const VehicleTuning := preload("res://addons/tuning_editor/vehicle_tuning.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

const T_PARTS := 0
const T_DEFS := 1
## 按档位覆盖（by_id）/ 全局兜底（defaults）
const S_ID := 0
const S_DEFAULTS := 1

const HOT_DELAY := 0.5

var _table_idx := T_PARTS
var _scope_idx := S_ID
var _tier := ""
## 两张表都拿在手里：切表不用重读，改完一次保存两张。
var _parts: TuningTable = null
var _defs: TuningTable = null

var _hot := false
var _dirty := false
var _hot_seq := 0
var _hot_count := 0
var _parts_mtime := 0
var _defs_mtime := 0

var _table_opt: OptionButton = null
var _scope_opt: OptionButton = null
var _tier_opt: OptionButton = null
var _status: Label = null
var _rows: VBoxContainer = null


func _ready() -> void:
	_build()
	_load_all()


# ------------------------------------------------------------------ 界面

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	custom_minimum_size = Vector2(760.0, 420.0)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var top := HBoxContainer.new()
	root.add_child(top)
	_table_opt = OptionButton.new()
	_table_opt.add_item("载具部件")
	_table_opt.add_item("载具档位")
	_table_opt.custom_minimum_size.x = 120.0
	_table_opt.item_selected.connect(_on_table_picked)
	top.add_child(_table_opt)

	top.add_child(_lbl("写入"))
	_scope_opt = OptionButton.new()
	_scope_opt.add_item("按档位（by_id）")
	_scope_opt.add_item("全局兜底（defaults）")
	_scope_opt.custom_minimum_size.x = 150.0
	_scope_opt.item_selected.connect(func(_i: int) -> void:
		_scope_idx = _scope_opt.selected
		_refresh_rows())
	top.add_child(_scope_opt)

	_tier_opt = OptionButton.new()
	_tier_opt.custom_minimum_size.x = 150.0
	_tier_opt.item_selected.connect(_on_tier_picked)
	top.add_child(_tier_opt)

	top.add_child(_btn("保存", _on_save))
	top.add_child(_btn("丢弃改动重读", _on_reload))
	top.add_child(_btn("应用到数据", _on_apply))

	var hot_btn := Button.new()
	hot_btn.toggle_mode = true
	hot_btn.text = "热重载：关"
	hot_btn.tooltip_text = "打开后：改数值停手 %.1f 秒自动保存 + 就地生效。\n" % HOT_DELAY \
		+ "不重启、不跑生成器；场上已在跑的车直接换上新数值。"
	hot_btn.toggled.connect(_on_hot_toggled)
	top.add_child(hot_btn)

	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.y = 30.0
	note.modulate = Color(0.78, 0.82, 0.9)
	note.text = "灰字 = 代码基线（`vehicle_parts.gd` / `vehicle_defs.gd` 里的 BASE_* / DEFS），" \
		+ "改了就盖住它。两张表都不跑生成器：点「应用到数据」立刻生效。"
	root.add_child(note)

	var scroller := ScrollContainer.new()
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroller)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(_rows)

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


# ------------------------------------------------------------------ 读表

func _load_all() -> void:
	VehicleTuning.reload_all()
	_parts = VehicleTuning.parts_table()
	_defs = VehicleTuning.defs_table()
	_parts_mtime = int(FileAccess.get_modified_time(VehicleTuning.parts_path()))
	_defs_mtime = int(FileAccess.get_modified_time(VehicleTuning.defs_path()))
	_tier_opt.clear()
	for t in VehiclePartsX.tier_keys():
		_tier_opt.add_item(VehicleDefsX.group_label(str(t)))
	if _tier == "":
		_tier = str(VehicleDefsX.ORDER_ALL[0])
	_sync_tier_opt()
	_dirty = false
	_refresh_rows()
	_status.text = "已载入 载具部件（by_id %d / defaults %d）｜载具档位（by_id %d / defaults %d）" % [
		_parts.by_id.size(), _parts.defaults.size(),
		_defs.by_id.size(), _defs.defaults.size()]


func _sync_tier_opt() -> void:
	var keys := VehiclePartsX.tier_keys()
	var idx := keys.find(_tier)
	if idx >= 0:
		_tier_opt.selected = idx


func _cur_table() -> TuningTable:
	return _defs if _table_idx == T_DEFS else _parts


func _entry() -> Dictionary:
	var t := _cur_table()
	if t == null:
		return {}
	if _scope_idx == S_DEFAULTS:
		return t.defaults
	if not t.by_id.has(_tier):
		t.by_id[_tier] = {}
	return t.by_id[_tier] as Dictionary


func _field_keys() -> PackedStringArray:
	if _table_idx == T_DEFS:
		return VehicleDefsX.field_keys(_tier)
	return VehiclePartsX.tier_field_keys(_tier)


func _label_of(key: String) -> String:
	if _table_idx == T_DEFS:
		return VehicleDefsX.label_of(key)
	return VehiclePartsX.label_of(key)


## 这一条"没写时的值"：走各表自己的取值入口（含家族键回退 / 按档位配）。
func _inherited(key: String) -> float:
	if _table_idx == T_DEFS:
		return VehicleDefsX.value(_tier, key)
	return VehiclePartsX.value(_tier, key)


# ------------------------------------------------------------------ 字段区

func _refresh_rows() -> void:
	for c in _rows.get_children():
		(c as Node).free()
	var head := Label.new()
	head.text = "%s —— 灰字 = 代码基线，改了就盖住它" % _scope_title()
	head.modulate = Color(0.78, 0.82, 0.9)
	_rows.add_child(head)

	var hdr := HBoxContainer.new()
	for t in ["字段", "当前值", "基线", "状态"]:
		var l := Label.new()
		l.text = t
		l.custom_minimum_size.x = 150.0 if t == "字段" else 110.0
		l.modulate = Color(0.72, 0.78, 0.9)
		hdr.add_child(l)
	_rows.add_child(hdr)

	var entry := _entry()
	for k in _field_keys():
		var key := str(k)
		_rows.add_child(_field_row(key, entry))


func _scope_title() -> String:
	if _scope_idx == S_DEFAULTS:
		return "全局兜底 defaults（六档 + 油罐车都吃）"
	return VehicleDefsX.group_label(_tier)


func _field_row(key: String, entry: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var name_lbl := Label.new()
	name_lbl.text = _label_of(key)
	name_lbl.tooltip_text = "字段名：" + key
	name_lbl.custom_minimum_size.x = 150.0
	row.add_child(name_lbl)

	var base_v := _inherited(key)
	var has_own := entry.has(key)
	var sb := SpinBox.new()
	sb.min_value = -10000.0
	sb.max_value = 10000.0
	sb.step = 0.01
	sb.value = float(entry[key]) if has_own else base_v
	sb.custom_minimum_size.x = 110.0
	sb.value_changed.connect(func(v: float) -> void: _set_field(key, v))
	row.add_child(sb)

	var base_lbl := Label.new()
	base_lbl.text = _fmt(base_v)
	base_lbl.custom_minimum_size.x = 110.0
	base_lbl.modulate = Color(0.72, 0.76, 0.86)
	row.add_child(base_lbl)

	var state := Label.new()
	state.text = "本条已设" if has_own else "继承基线"
	state.custom_minimum_size.x = 110.0
	state.modulate = Color(0.7, 0.75, 0.85)
	row.add_child(state)

	if has_own:
		row.add_child(_btn("清除", func() -> void:
			entry.erase(key)
			_touch()
			_refresh_rows()))
	return row


func _fmt(v: float) -> String:
	return str(snappedf(v, 0.0001))


func _set_field(key: String, value: float) -> void:
	var e := _entry()
	if e.is_empty() and _scope_idx == S_ID:
		return
	e[key] = value
	_status.text = "%s 的 %s = %s（记得保存）" % [_scope_title(), key, _fmt(value)]
	_touch()


# ------------------------------------------------------------------ 保存 / 应用

func _on_save() -> void:
	var e1 := VehicleTuning.save(_parts, VehicleTuning.parts_path())
	var e2 := VehicleTuning.save(_defs, VehicleTuning.defs_path())
	_dirty = false
	_parts_mtime = int(FileAccess.get_modified_time(VehicleTuning.parts_path()))
	_defs_mtime = int(FileAccess.get_modified_time(VehicleTuning.defs_path()))
	if e1 == OK and e2 == OK:
		_status.text = "已保存两张表。要让场上载具吃到新值，点「应用到数据」。"
	else:
		_status.text = "保存失败 parts=%d defs=%d" % [e1, e2]


func _on_reload() -> void:
	_load_all()
	_status.text = "已重新读取磁盘上的配置（未保存的改动丢了）"


func _on_apply() -> void:
	var n := VehicleTuning.apply_all()
	_status.text = "载具数值已重读并推给场上 %d 台车（%d 个档位条目生效）。\n" % [
		n, _defs.by_id.size()] \
		+ "下一次 `get_def()` / `part_hp()` 就是新值；场上车的 def 与部件上限已就地换掉。"
	_hot_count += 1
	print("[tuning_editor] vehicle apply: %d 台车已刷新" % n)


func _on_hot_toggled(on: bool) -> void:
	_hot = on
	if _hot and _dirty:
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
	await tree.create_timer(HOT_DELAY).timeout
	if seq != _hot_seq or not _hot:
		return
	_on_save()
	_on_apply()


## `plugin.gd` 的文件监听回调：磁盘上的两张表被外部改了。
## 用 mtime 判重（编辑器自己保存也会触发 filesystem_changed，别自己刷自己）。
func note_external_change() -> void:
	var pm := int(FileAccess.get_modified_time(VehicleTuning.parts_path()))
	var dm := int(FileAccess.get_modified_time(VehicleTuning.defs_path()))
	if pm == _parts_mtime and dm == _defs_mtime:
		return
	_parts_mtime = pm
	_defs_mtime = dm
	if _hot:
		VehicleTuning.apply_all()
		_hot_count += 1
		_status.text = "检测到磁盘上的载具数值表变了，已自动重读并刷新场上载具。"
	else:
		_status.text = "磁盘上的载具数值表变了：打开「热重载」会自动生效，或点「应用到数据」。"


## 自检用：热重载状态。
func hot_state() -> Dictionary:
	return {"enabled": _hot, "applies": _hot_count, "dirty": _dirty}


# ------------------------------------------------------------------ 事件

func _on_table_picked(idx: int) -> void:
	_table_idx = idx
	_refresh_rows()


func _on_tier_picked(idx: int) -> void:
	var keys := VehiclePartsX.tier_keys()
	if idx < 0 or idx >= keys.size():
		return
	_tier = str(keys[idx])
	_refresh_rows()
