extends Control
## BUG-224 ｜ 补给领取界面（纯代码构建，不新增 .tscn / .tres）。
##
## 交互链（C4）：本面板**不落账**。
##   · 本机即权威（单机 / 内嵌服务器 / 专用服务器本机）：直接调
##     `SignalSource.authoritative_claim()` 完成扣库存 + 入背包；
##   · 纯客户端：只发 `NetService.request_supply_claim()` 意图，等
##     `supply_claim_result` 回执后刷新界面，绝不本地改背包。
## 领取状态的世界真值在 `SignalSource.claimed` 上，权威结算后由
## `NetService.note_event()` 走既有事件通道广播给所有端（C3：方法表不变）。
##
## C1：本脚本内部引用其它脚本一律 preload，不声明全局类名。
## 自身实例化沿用 `LogiV2Panel.open_for()` 的 `set_script(load(SCRIPT_PATH))`
## 范式：不依赖全局类缓存，导出 .pck 无 .tres.remap 风险（C5）。

const NetServiceX := preload("res://games/duckov/scripts/net/net_service.gd")
const UiLayersX := preload("res://games/duckov/scripts/ui/ui_layers.gd")
const SCRIPT_PATH := "res://games/duckov/scripts/ui/supply_ui.gd"

## 场上唯一面板实例（不用全局类名作类型，退到 Control）。
static var current: Control = null
static var is_open := false

var _player: Node = null
var _source: Node = null
var _busy := false
## 「全部领取」的待领队列：_busy 闩由 _on_result 解除后再逐项推进，
## 避免客户端异步回执期间快速连发 _claim 互相覆盖（C4：仍走 _claim 的权威链）。
var _claim_queue: Array = []
var _built := false
var _wired := false

var _title: Label = null
var _sub: Label = null
var _list: VBoxContainer = null
var _status: Label = null
var _take_all_btn: Button = null


# ---------------------------------------------------------------- 对外接口

## interaction-dev 的调用点：由 player.gd 预加载本脚本后调
##   `SupplyUIX.open_for(player, source)`。
## `source` 为补给点本体（`SignalSource`，在 "signal_source" 组里）。
static func open_for(player: Node, source: Node) -> void:
	if player == null or not is_instance_valid(player) \
			or source == null or not is_instance_valid(source):
		return
	if current == null or not is_instance_valid(current):
		var layer := CanvasLayer.new()
		layer.name = "SupplyUILayer"
		layer.layer = UiLayersX.MODAL
		var inst := Control.new()
		inst.name = "SupplyUI"
		# BUG 11.19：根 Control 必须铺满视口，子面板居中预设才有正确参照，
		# 否则窗口中心算在 (0,0) 跑到屏幕左上角、只剩零星文字露出。
		inst.set_anchors_preset(Control.PRESET_FULL_RECT)
		inst.set_script(load(SCRIPT_PATH))
		layer.add_child(inst)
		player.get_tree().root.add_child.call_deferred(layer)
		current = inst
	current.call_deferred("_open", player, source)


## 只读查询接口（给 map-dev，map_ui.gd 侧由 map-dev 自己接线）。
## 返回该补给点是否已完成领取（库存领空 / 已被权威标记领取）。
## `categorized_markers():973-984` 的 lit_sources() 循环可用它把已领取的
## 补给点从蓝叉里过滤掉，保证地图标记与领取状态同源；本脚本不改 map_ui.gd。
## 未知节点 / 无 claimed 字段一律返回 false（不误伤其它地标）。
static func is_claimed(source: Node) -> bool:
	if source == null or not is_instance_valid(source):
		return false
	return bool(source.get("claimed"))


static func close_current() -> void:
	if current != null and is_instance_valid(current):
		current.call("close")


# ---------------------------------------------------------------- 生命周期

func _open(player: Node, source: Node) -> void:
	_player = player
	_source = source
	_busy = false
	_claim_queue.clear()
	# 布局时序双保险：本回调是 call_deferred 进来的（节点已入树），
	# 再铺一次 FULL_RECT，确保 PRESET_CENTER 的子面板拿到正确的视口参照。
	set_anchors_preset(Control.PRESET_FULL_RECT)
	if not _built:
		_build_ui()
		_built = true
	_wire_signals()
	visible = true
	is_open = true
	if _status != null:
		_status.text = ""
	_refresh()


func _wire_signals() -> void:
	if _wired:
		return
	var ns := NetServiceX.of(get_tree())
	if ns == null:
		return
	if ns.has_signal("event_received") \
			and not ns.is_connected("event_received", Callable(self, "_on_event")):
		ns.connect("event_received", Callable(self, "_on_event"))
	if ns.has_signal("supply_claim_result") \
			and not ns.is_connected("supply_claim_result", Callable(self, "_on_claim_result")):
		ns.connect("supply_claim_result", Callable(self, "_on_claim_result"))
	_wired = true


func _exit_tree() -> void:
	var ns := NetServiceX.of(get_tree())
	if ns != null:
		if ns.has_signal("event_received") \
				and ns.is_connected("event_received", Callable(self, "_on_event")):
			ns.disconnect("event_received", Callable(self, "_on_event"))
		if ns.has_signal("supply_claim_result") \
				and ns.is_connected("supply_claim_result", Callable(self, "_on_claim_result")):
			ns.disconnect("supply_claim_result", Callable(self, "_on_claim_result"))
	_wired = false
	if current == self:
		current = null
	is_open = false


func close() -> void:
	visible = false
	is_open = false
	_busy = false
	_claim_queue.clear()
	_source = null
	# 关窗即清静态引用：避免上一局的 is_open/current 残留吞掉下一局的 E
	if current == self:
		current = null
	var layer := get_parent()
	if layer != null and is_instance_valid(layer):
		layer.queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 搭界面

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.05, 0.07, 0.86)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -270.0
	panel.offset_right = 270.0
	panel.offset_top = -230.0
	panel.offset_bottom = 230.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.10, 0.12, 0.15, 0.97)
	bg.border_color = Color(0.55, 0.72, 0.90)
	bg.set_border_width_all(2)
	bg.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)

	_title = _label("补给领取", 22)
	_title.modulate = Color(0.62, 0.82, 0.98)
	root.add_child(_title)
	_sub = _label("", 14)
	_sub.modulate = Color(0.72, 0.76, 0.82)
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_sub)

	var head := _label("可领物资", 17)
	head.modulate = Color(1.0, 0.84, 0.36)
	root.add_child(head)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	root.add_child(scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)

	_status = _label("", 16)
	_status.modulate = Color(1.0, 0.86, 0.42)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status)

	var hint := _label("提示：选中物资点「领取 1 件」逐项领取，或点「全部领取」一次取完；按 Esc 关闭。", 13)
	hint.modulate = Color(0.62, 0.68, 0.76)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_take_all_btn = _button("全部领取", func() -> void: _claim_all())
	row.add_child(_take_all_btn)
	row.add_child(_button("关闭（Esc）", func() -> void: close()))
	root.add_child(row)


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 16)
	b.pressed.connect(cb)
	return b


# ---------------------------------------------------------------- 刷新

func _refresh() -> void:
	if _source == null or not is_instance_valid(_source):
		_title.text = "补给领取"
		_sub.text = "补给点已不存在"
		_clear(_list)
		_status.text = ""
		_take_all_btn.disabled = true
		return
	var nm := str(_source.name)
	var title_text := nm
	if _source.has_method("label"):
		title_text = str(_source.call("label"))
	_title.text = "补给领取 · %s" % title_text
	var claimed := is_claimed(_source)
	_sub.text = "点位：%s ｜ 状态：%s" % [nm, "已领取" if claimed else "可领取"]
	_clear(_list)
	var items: Array = []
	if _source.has_method("supply_items"):
		items = _source.call("supply_items")
	var any := false
	# BUG-239：已领取态列表只留一行明确文案，不再渲染「× 0 / 领取 1 件」按钮。
	if claimed:
		_list.add_child(_label("（本补给点已领取完毕）", 15))
	else:
		for raw in items:
			var row := raw as Dictionary
			if row.is_empty():
				continue
			var left := int(row.get("left", 0))
			_add_item_row(str(row.get("id", "")), str(row.get("name", "")),
				left, claimed)
			if left > 0:
				any = true
		if items.is_empty():
			_list.add_child(_label("（暂无可领物资）", 15))
	_take_all_btn.disabled = not any or _busy
	_take_all_btn.text = "已领取" if claimed else "全部领取"


## 循环变量不能直接进 lambda（GDScript 闭包捕获的是同一份变量），
## 拆成按参数独立的函数，每行的「领取 1 件」各自绑定自己的 item_id。
func _add_item_row(item_id: String, name_text: String, left: int,
		claimed: bool) -> void:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	var lab := _label("%s × %d" % [name_text, left], 16)
	lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(lab)
	var one := _button("已领取" if claimed else "领取 1 件",
		func() -> void: _claim(item_id, 1))
	one.disabled = claimed or left <= 0 or _busy
	line.add_child(one)
	_list.add_child(line)


func _clear(box: Container) -> void:
	if box == null:
		return
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


# ---------------------------------------------------------------- 领取

func _claim(item_id: String, count: int) -> void:
	if _busy or _source == null or not is_instance_valid(_source) or item_id == "":
		return
	_busy = true
	_status.text = "领取中…"
	_refresh()
	var tree := _player.get_tree()
	var ns := NetServiceX.of(tree)
	var nm := str(_source.name)
	if NetServiceX.simulates(tree):
		# C4：本机即权威，直接落账；无联机服务时 simulates() 仍为 true（兜底）。
		if not _source.has_method("authoritative_claim"):
			_on_result({"ok": false, "reason": "bad_source", "supply_claim": true})
			return
		var res := _source.call("authoritative_claim", _player, item_id, count) as Dictionary
		_on_result(res)
		if ns != null and bool(res.get("ok", false)):
			_broadcast_claim(ns, res)
	elif ns != null:
		# C4：纯客户端只发意图，等回执，不碰任何世界状态。
		ns.call("request_supply_claim", nm, item_id, count)
	else:
		_on_result({"ok": false, "reason": "no_service", "supply_claim": true})


func _claim_all() -> void:
	if _source == null or not is_instance_valid(_source):
		return
	if _busy:
		return
	var items: Array = []
	if _source.has_method("supply_items"):
		items = _source.call("supply_items")
	_claim_queue.clear()
	for raw in items:
		var row := raw as Dictionary
		if row.is_empty():
			continue
		var item_id := str(row.get("id", ""))
		var left := int(row.get("left", 0))
		# 只排 left>0 且 id 有效的行；id 空会让 _claim 早退而不触发回执，
		# 那样队列就卡死在这里，所以建队时就过滤掉。
		if item_id == "" or left <= 0:
			continue
		_claim_queue.append({"id": item_id, "count": left})
	_pump_claim_queue()


## 逐项推进「全部领取」队列。_busy 闩在 _on_result 里清掉后才动下一件，
## 于是纯客户端下每一件都等自己的 supply_claim_result 回执再发下一件，
## 不会被 _busy 挡掉也不会互相覆盖；本机权威模式下 _on_result 同步返回，
## 队列会在同一次调用里连续跑完（等价于逐项点击领取，仍走 _claim 的权威链）。
func _pump_claim_queue() -> void:
	if _busy or _claim_queue.is_empty():
		return
	if _source == null or not is_instance_valid(_source):
		_claim_queue.clear()
		return
	var next: Dictionary = _claim_queue.pop_front()
	_claim(str(next.get("id", "")), int(next.get("count", 0)))


## 权威侧结算成功后广播领取状态（复用既有 note_event 通道，C3）。
## 带上落点，客户端按名字定位不到时按位置就近兜底。
func _broadcast_claim(ns: Node, res: Dictionary) -> void:
	var pos := Vector3.ZERO
	var s3 := _source as Node3D
	if s3 != null:
		pos = s3.global_position
	ns.call("note_event", NetServiceX.SUPPLY_CLAIM_EVENT,
		[str(res.get("source", "")), bool(res.get("claimed", false)),
			int(res.get("left", 0)), pos.x, pos.z])


## 领取后状态：已领取 / 库存不足 / 背包满 / 拒绝提示，统一在这里落文案。
func _on_result(res: Dictionary) -> void:
	_busy = false
	var ok := bool(res.get("ok", false))
	var got := int(res.get("got", 0))
	var left := int(res.get("left", 0))
	var all_claimed := bool(res.get("claimed", false))
	var reason := str(res.get("reason", ""))
	if ok:
		# BUG-239：领取后文案区分「部分领取 / 领空」，物资状态随回执同步刷新。
		if all_claimed:
			_status.text = "已领取 %d 件 · 补给已领空" % got
		else:
			_status.text = "已领取 %d 件 · 剩余 %d" % [got, left]
	elif reason == "no_stock" or reason == "claimed":
		_status.text = "已领取 / 库存不足"
	elif reason == "no_space":
		_status.text = "背包已满，无法领取"
	elif reason == "out_of_reach":
		_status.text = "拒绝：离补给点太远"
	elif reason == "downed":
		_status.text = "拒绝：倒地状态不可领取"
	elif reason == "timeout" or reason == "disconnected":
		_status.text = "拒绝：服务器未响应，请重试"
	elif reason == "bad_item":
		_status.text = "拒绝：无效的物资"
	elif reason != "":
		_status.text = "拒绝：%s" % reason
	else:
		_status.text = "领取未受理"
	_refresh()
	# 上一件回执已到、_busy 已清：接着领「全部领取」队列里的下一件。
	_pump_claim_queue()


func _on_claim_result(_req: int, res: Dictionary) -> void:
	if not bool(res.get("supply_claim", false)):
		return
	_on_result(res)


## note_event 广播到达（两端都会 emit）：本地 source 的 claimed / amount 已由
## NetService._cli_events 应用，这里只按同名点位刷新界面，保证与地图蓝叉同源。
func _on_event(kind: int, args: Array) -> void:
	if kind != NetServiceX.SUPPLY_CLAIM_EVENT or args.size() < 1:
		return
	if _source == null or not is_instance_valid(_source):
		return
	if str(args[0]) == str(_source.name):
		_refresh()
