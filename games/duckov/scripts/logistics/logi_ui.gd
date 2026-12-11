extends Control
class_name LogiPanel
## 后勤面板：站在精炼厂 / 仓库 / 据点前按 E 打开，一个面板顶三种站点。
##
## 和改枪台同一套做法（代码拼 UI，不硬编码任何一种物资）：能下什么单、库里
## 有什么、据点烧多快，全部从 `LogiDefs` / `LogiService` 读，所以以后往
## 配方表里加一条，面板自己多一行。
##
## 面板**不落账**。所有存取都调站点的方法，最终由 `LogiService` 记账——
## 这一层只负责"把按钮点出来的意图翻译成一次搬运"。

## 面板开着的时候鼠标归 UI 用（见 `UiGuard`）
static var is_open := false
## 场上那一个面板。player 按 E 靠它打开，不用满世界找节点
static var current: LogiPanel = null

## 数量档位。-1 就是"最大"：反正 `LogiHaul` 会按手上有多少 / 库里剩多少 /
## 徒步上限逐道夹，这里传个很大的数就行。
const QTY_MAX := 9999

var _player: Node = null
var _site: Node3D = null
var _qty := 5
var _msg := ""

var _title: Label = null
var _status: Label = null
var _rows: VBoxContainer = null
var _msg_label: Label = null
## 底部提示带：文本由 HintBroker 给（logi 上下文）。
var _hint_label: Label = null


func setup(player: Node) -> void:
	_player = player
	current = self
	_register_hints()
	build_ui()
	visible = false


## 据点这一组键位（S4 的 logi 上下文）。
func _register_hints() -> void:
	HintBroker.register(&"logi", HintBroker.Prio.CONTEXT, &"logi", [
		"数量按钮 定批量", "「最大」搬满", "Esc 关闭"])
	HintBroker.register(&"logi", HintBroker.Prio.TUTORIAL, &"logi", [
		"取货 / 送货都按你选的批量走", "搬运要花时间，队列里能看到进度"])


func _process(_delta: float) -> void:
	_sync_hint_band()


func _sync_hint_band() -> void:
	if _hint_label == null:
		return
	if not visible:
		_hint_label.visible = false
		HintBroker.clear_note(&"logi.band")
		return
	var s := HintBroker.text(&"logi", maxf(size.x - 68.0, 0.0))
	_hint_label.text = s
	_hint_label.visible = s != ""
	if s == "":
		HintBroker.clear_note(&"logi.band")
	else:
		var g := _hint_label.get_global_rect()
		HintBroker.note(&"logi.band",
			Rect2(g.position.x, g.position.y, HintBroker.measure(s, 14), g.size.y))


func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.07, 0.84)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 34.0
	root.offset_top = 24.0
	root.offset_right = -34.0
	root.offset_bottom = -28.0
	root.add_theme_constant_override("separation", 9)
	add_child(root)

	_title = _label("后勤", 25)
	root.add_child(_title)

	_status = _label("", 15)
	_status.modulate = Color(0.62, 0.86, 1.0)
	root.add_child(_status)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 4)
	scroll.add_child(_rows)

	_msg_label = _label("", 15)
	_msg_label.modulate = Color(1.0, 0.88, 0.42)
	root.add_child(_msg_label)

	_hint_label = _label("", 14)
	_hint_label.modulate = Color(0.72, 0.75, 0.82)
	_hint_label.name = "LogiHintBand"
	root.add_child(_hint_label)


# ---------------------------------------------------------------- 开关

func open_for(site: Node3D) -> void:
	if site == null:
		return
	_site = site
	_msg = ""
	is_open = true
	visible = true
	_refresh()


func close() -> void:
	is_open = false
	visible = false
	_site = null


## 站在原地时队列进度 / 库存数会自己变，由 player 每 0.5 s 喊一次重画。
## 面板不接服务信号、也不自己开计时器——重画一次就全对，比挑字段更新省心。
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
	_clear(_rows)
	if _site == null or not is_instance_valid(_site):
		_title.text = "后勤"
		return
	_title.text = _site.label() if _site.has_method("label") else str(_site.name)
	_status.text = _status_line()
	_msg_label.text = _msg
	_qty_row()
	if _site is LogiRefinery:
		_fill_refinery(_site as LogiRefinery)
	elif _site is LogiStockpile:
		_fill_pile(_site as LogiStockpile)
	elif _site is LogiOutpost:
		_fill_outpost(_site as LogiOutpost)
	_fill_log()


## 顶上那行状态：徒步还能背多少 + 战地分。三环之外玩家最需要的两个数。
func _status_line() -> String:
	var pack := LogiItems.pack_of(_player)
	var carried := LogiTransport.carried(pack)
	var limit := LogiTransport.foot_limit()
	var s := "徒步 %d/%d" % [carried, limit]
	if carried >= limit:
		s += "（背满了，先卸货或找车）"
	var sc := LogiScore.of(get_tree())
	if sc != null:
		s += "　｜　%s" % sc.label()
	return s


func _qty_row() -> void:
	var h := _row("一次搬多少")
	var hot := Color(1.0, 0.86, 0.36)
	for v in [1, 5, 10]:
		var b := _btn(h, "×%d" % v, _on_qty.bind(v), true)
		if _qty == v:
			b.modulate = hot
	var bm := _btn(h, "最大", _on_qty.bind(QTY_MAX), true)
	if _qty == QTY_MAX:
		bm.modulate = hot


func _fill_refinery(r: LogiRefinery) -> void:
	var svc := LogiService.of(get_tree())
	_section("库存（投料 / 取货）")
	_rows.add_child(_label("  " + _stock_line(r), 15))
	var pack := LogiItems.pack_of(_player)
	for k in LogiDefs.KINDS:
		if not r.takes(k) and r.stock_of(k) <= 0.0:
			continue
		var row := _row("  %s 库内 %.0f · 手上 %d" % [LogiDefs.kind_name(k),
			r.stock_of(k), LogiItems.count_of(pack, k)])
		_btn(row, "投料", _on_store.bind(k), r.takes(k)
			and LogiItems.count_of(pack, k) > 0)
		_btn(row, "取走", _on_fetch.bind(k), r.stock_of(k) > 0.0
			and LogiTransport.foot_room(pack) > 0)

	_section("下单（一批固定投料 / 固定产出）")
	for out in r.order_kinds():
		var rec := LogiDefs.recipe(out)
		if rec.is_empty():
			continue
		# 多输入的配方（装配厂要木板 + 锭）把输入逐个列出来
		var ins: Array[String] = []
		for k in (rec.get("ins", [rec.get("in", "")]) as Array):
			ins.append("%s%.0f" % [LogiDefs.kind_name(str(k)), float(rec["in_cost"])])
		var line := "%s：%s → %.0f 个 · %.0f 秒" % [
			LogiDefs.kind_name(out), " + ".join(ins),
			float(rec["out"]), float(rec["time"])]
		var full := r.queue().size() >= LogiDefs.int_num("refine", "queue_max", 4)
		var ok := not full
		if not r.can_start(out):
			line += "（料不够，到点会等料）"
		var row := _row(line)
		_btn(row, "下单", _on_order.bind(out), ok)

	_section("队列 %d/%d · 当前 %.0f%%" % [r.queue().size(),
		LogiDefs.int_num("refine", "queue_max", 4), r.progress() * 100.0])
	var q := r.queue()
	if q.is_empty():
		_rows.add_child(_label("  空", 15))
	for i in q.size():
		var row := _row("  %d. %s" % [i + 1, LogiDefs.kind_name(q[i])])
		_btn(row, "取消", _on_cancel.bind(i), true)
	if svc == null:
		_rows.add_child(_label("  没有后勤服务在跑", 15))


func _fill_pile(p: LogiStockpile) -> void:
	_section("%s · 单笔上限 %d" % ["安全区总库" if p.safe else "前线库",
		LogiHaul.per_tx()])
	for k in LogiDefs.KINDS:
		var row := _row("%s %.0f/%.0f" % [LogiDefs.kind_name(k), p.stock_of(k),
			p.capacity_of(k)])
		_btn(row, "存", _on_store.bind(k), true)
		_btn(row, "取", _on_fetch.bind(k),
			p.stock_of(k) > 0.0 and LogiTransport.foot_room(LogiItems.pack_of(_player)) > 0)
	_fill_trunk()


## 车停得够近才给"装车 / 卸车"：隔着一栋楼往车里塞货说不过去
func _fill_trunk() -> void:
	var v := LogiTransport.nearest_vehicle(_player.global_position if _player != null
		else Vector3.ZERO)
	if v == null:
		return
	_section("车 %s 后备箱 %d/%d" % [v.def_name(), LogiTransport.trunk_carried(v),
		LogiTransport.trunk_limit(v)])
	for k in LogiDefs.KINDS:
		var mult := LogiDefs.form_mult(k, v.trunk_slots())
		var tail := "" if mult >= 1.0 else (" · %s 拒装" % LogiDefs.form_name(
			LogiDefs.form_of(k)) if mult <= 0.0 else " · %s 打 %.0f 折" % [
			LogiDefs.form_name(LogiDefs.form_of(k)), mult * 10.0])
		var row := _row("  %s（车上 %d）%s" % [LogiDefs.kind_name(k),
			LogiItems.count_of(v.trunk(), k), tail])
		_btn(row, "装车", _on_load.bind(k), mult > 0.0)
		_btn(row, "卸车", _on_unload.bind(k), LogiItems.count_of(v.trunk(), k) > 0)


func _fill_outpost(o: LogiOutpost) -> void:
	_section("据点 %s · %s 满足率 %.0f%%" % [o.site_id,
		LogiDefs.tier_name(o.outpost_tier()), o.ratio() * 100.0])
	for k in LogiDefs.SUPPLY:
		var short := o.shortfall(k)
		var tail := "满供" if short <= 0.0 else "还差 %.0f" % short
		var row := _row("%s %.0f · 烧 %.1f/分钟 · %s" % [LogiDefs.kind_name(k),
			o.stock_of(k), o.rate_per_min(k), tail])
		_btn(row, "投递", _on_deliver.bind(k), true)

	var pile := o.nearest_pile()
	_section("NPC 托运")
	if pile == null:
		_rows.add_child(_label("  附近没有仓库可发货", 15))
		return
	var fog := LogiTransport.haul_fog(pile.global_position, o.global_position)
	var price := o.haul_quote(pile, 5)
	var sc := LogiScore.of(get_tree())
	var afford := sc != null and sc.can_afford(price)
	_rows.add_child(_label("  从 %s 发货 · 距离 %.0f m · 穿雾 %.0f%% · 5 单位约 %.0f 金币" % [
		pile.site_id, pile.global_position.distance_to(o.global_position),
		fog * 100.0, price], 15))
	for k in LogiDefs.SUPPLY:
		var row := _row("  %s（库里 %.0f）" % [LogiDefs.kind_name(k), pile.stock_of(k)])
		_btn(row, "托运", _on_haul.bind(k), afford and pile.stock_of(k) > 0.0)


## 流水：谁在什么时候搬了多少。公共库存没有这条，搬空了都查不出来。
func _fill_log() -> void:
	var svc := LogiService.of(get_tree())
	if svc == null:
		return
	_section("最近流水")
	var lines := svc.log_lines(6)
	if lines.is_empty():
		_rows.add_child(_label("  还没有存取", 14))
		return
	for e in lines:
		_rows.add_child(_label("  %.0fs %s %s %s%.1f %s" % [
			float(e.get("t", 0.0)), str(e.get("site", "")), str(e.get("act", "")),
			"+" if float(e.get("delta", 0.0)) >= 0.0 else "",
			float(e.get("delta", 0.0)), LogiDefs.kind_name(str(e.get("kind", "")))], 14))


func _stock_line(r: LogiRefinery) -> String:
	var parts := PackedStringArray()
	for k in LogiDefs.KINDS:
		parts.append("%s%.0f" % [LogiDefs.kind_name(k), r.stock_of(k)])
	return "  ".join(parts)


# ---------------------------------------------------------------- 操作

func _amount() -> int:
	return _qty


func _say(text: String) -> void:
	_msg = text
	if _msg_label != null:
		_msg_label.text = text


func _on_qty(v: int) -> void:
	_qty = v
	_refresh()


func _on_store(kind: String) -> void:
	var n: int = _site.submit_from(_player, kind, _amount()) if _site != null else 0
	_say("存入 %s x%d" % [LogiDefs.kind_name(kind), n] if n > 0
		else "手上没有 %s" % LogiDefs.kind_name(kind))
	_refresh()


func _on_fetch(kind: String) -> void:
	var n: int = _site.withdraw_to(_player, kind, _amount()) if _site != null else 0
	_say("取到 %s x%d" % [LogiDefs.kind_name(kind), n] if n > 0
		else "取不出来（库里没有 / 背不动了）")
	_refresh()


func _on_order(out: String) -> void:
	var r := _site as LogiRefinery
	if r == null:
		return
	_say("已下单 %s" % LogiDefs.kind_name(out) if r.order(out)
		else "下单失败（队列满了）")
	_refresh()


func _on_cancel(index: int) -> void:
	var r := _site as LogiRefinery
	if r == null:
		return
	r.cancel(index)
	_say("取消了第 %d 单" % (index + 1))
	_refresh()


func _on_load(kind: String) -> void:
	var n := 0
	if _player != null:
		var v := LogiTransport.nearest_vehicle(_player.global_position)
		if v != null:
			n = LogiTransport.load_trunk(v, LogiItems.pack_of(_player), kind, _amount(),
				_player.global_position)
	_say("装车 %s x%d" % [LogiDefs.kind_name(kind), n] if n > 0
		else "装不上（车不在旁边 / 车上没货 / 后备箱满了）")
	_refresh()


func _on_unload(kind: String) -> void:
	var n := 0
	if _player != null:
		var v := LogiTransport.nearest_vehicle(_player.global_position)
		if v != null:
			n = LogiTransport.unload_trunk(v, LogiItems.pack_of(_player), kind, _amount(),
				_player.global_position)
	_say("卸车 %s x%d" % [LogiDefs.kind_name(kind), n] if n > 0
		else "卸不下来（背不动了）")
	_refresh()


func _on_deliver(kind: String) -> void:
	var o := _site as LogiOutpost
	if o == null:
		return
	var n := o.submit_from(_player, kind, _amount())
	_say("投递 %s x%d" % [LogiDefs.kind_name(kind), n] if n > 0
		else "手上没有 %s 或据点装不下了" % LogiDefs.kind_name(kind))
	_refresh()


func _on_haul(kind: String) -> void:
	var o := _site as LogiOutpost
	if o == null:
		return
	var res := o.haul_from(o.nearest_pile(), kind, _amount())
	if not bool(res.get("ok", false)):
		_say("托运没办成：%s" % str(res.get("why", "")))
	else:
		_say("托运 %s x%d 到货，花了 %.0f 金币" % [LogiDefs.kind_name(kind),
			int(res.get("units", 0)), float(res.get("price", 0.0))])
	_refresh()


# ---------------------------------------------------------------- 小工具

func _section(text: String) -> void:
	var l := _label(text, 18)
	l.modulate = Color(1.0, 0.84, 0.30)
	_rows.add_child(l)


func _row(text: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	_rows.add_child(h)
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


func _clear(box: VBoxContainer) -> void:
	for c in box.get_children():
		c.queue_free()
