extends Control
class_name LogiV2Panel
const LogiFeedbackFx := preload("res://games/duckov/scripts/logistics/v2/logi_feedback_fx.gd")
const UiLayers := preload("res://games/duckov/scripts/ui/ui_layers.gd")
const GridRenderer := preload("res://games/duckov/scripts/ui/inventory_grid_renderer.gd")
## 后勤 v2 设施面板（Factorio 式槽位交互）。
##
## 站在精炼厂 / 兵工厂 / 大库 / 前线基地前按 E 打开：上半是设施区（库存槽 /
## 配方卡片 / 每类别队列与进度），下半是背包栏（后勤物资槽 + 非后勤汇总）。
## 转移走**光标**：左键整组 / 右键一半，Shift 整组直转，Esc 取消归还。
##
## 和 v1 LogiPanel 同一条铁律：**面板不落账**。所有存取都走
## `LogiServiceV2.submit / withdraw / store_from_pack / load_to_pack`，
## 这一层只负责把点出来的意图翻译成搬运，并按"笔"自动分批。
##
## 视觉全部代码绘制（DuckovSkin 一致），槽位图标用 ItemData 的
## icon_color / icon_text —— 不引入任何逆向素材（参考工程仅学布局）。

const SCRIPT_PATH := "res://games/duckov/scripts/logistics/v2/logi_v2_panel.gd"
## 光标从设施槽拾取时的默认抓取量：补给抓 1 箱，散装抓 10
const PICK_BULK := 10.0
## 分区 ID 只留在账本里；玩家在标题 / 状态栏看到的是中文。
const ZONE_LABELS := {
	LogiSitesV2.ZONE_SAFE: "安全区",
	LogiSitesV2.ZONE_CACHE: "缓存区",
	LogiSitesV2.ZONE_FRONT: "前线",
}
const ROLE_LABELS := {
	LogiSitesV2.ROLE_FIELD: "资源田",
	LogiSitesV2.ROLE_REFINERY: "精炼厂",
	LogiSitesV2.ROLE_FACTORY: "兵工厂",
	LogiSitesV2.ROLE_DEPOT: "后方仓库",
	LogiSitesV2.ROLE_BASE: "基地",
	LogiSitesV2.ROLE_TRADER: "回收口",
}

static var is_open := false
static var current: LogiV2Panel = null

var _player: Node = null
var _site_id := ""
var _site: Node3D = null
## 手上的货：kind + units（背包物品 1 件 = 账本 1 单位）
var _cur_kind := ""
var _cur_units := 0
var _cur_from_site := false
var _msg := ""
var _order_public := false
var _factory_cat := 0

var _title: Label = null
var _status: Label = null
var _fac_box: VBoxContainer = null
var _pack_grid: GridContainer = null
var _pack_note: Label = null
var _msg_label: Label = null
var _cursor_label: Label = null
var _grid_renderer: InventoryGridRenderer = null
var _depot_grid: GridContainer = null
var _depot_buttons: Array = []
var _depot_slots: Array[Dictionary] = []
var _pack_buttons: Array = []
var _pack_slots: Array[Dictionary] = []


## 玩家按 E 的入口。面板没建过就现场建一个挂到根上（试炼场 / 真机都一样）。
##
## 全屏面板必须套 `CanvasLayer`：裸 Control 挂在根窗口下是默认画布（层 0），
## 会被 110 的小地图盖住 —— 仓库面板左上角那块小地图就是这么来的。
static func open_for(site: Node3D) -> void:
	if site == null:
		return
	if current == null or not is_instance_valid(current):
		var layer := CanvasLayer.new()
		layer.name = "LogiV2Layer"
		layer.layer = UiLayers.MODAL
		var inst := Control.new()
		inst.name = "LogiV2Panel"
		inst.set_script(load(SCRIPT_PATH))
		layer.add_child(inst)
		site.get_tree().root.add_child.call_deferred(layer)
		current = inst
	current.call_deferred("_open", site)


static func close_current() -> void:
	if current != null and is_instance_valid(current):
		current.close()


## Shift 直转 / 联机点按的公共入口（自检 / 面板都用这两个）。
## 权威侧返回实际搬动数；纯客户端返回 pending 字典，结果走账本镜像刷新。
static func transfer_pack_to_site(site_id: String, kind: String, units: int,
		player: Node) -> Variant:
	if player == null or units <= 0:
		return 0
	var tree := player.get_tree()
	var svc := LogiServiceV2.of(tree)
	if svc == null:
		return 0
	return LogiNet.op(tree, "store_pack", [site_id, kind, units],
		func() -> int:
			return svc.store_from_pack(LogiItemsV2.pack_of(player), site_id, kind, units,
				"panel"), player)


static func transfer_site_to_pack(site_id: String, kind: String, units: int,
		player: Node) -> Variant:
	if player == null or units <= 0:
		return 0
	var tree := player.get_tree()
	var svc := LogiServiceV2.of(tree)
	if svc == null:
		return 0
	return LogiNet.op(tree, "load_pack", [site_id, kind, units],
		func() -> int:
			return svc.load_to_pack(LogiItemsV2.pack_of(player), site_id, kind, units,
				"panel"), player)


func _ready() -> void:
	# 自建实例是挂到 root 上的裸 Control，先铺满屏幕，背板才能整屏变暗
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	build_ui()
	visible = false


func _open(site: Node3D) -> void:
	if site == null:
		return
	if _player == null:
		_player = get_tree().get_first_node_in_group("player")
	_site = site
	_site_id = str(site.get("site_id"))
	is_open = true
	_factory_cat = 0
	visible = true
	_refresh()


func close() -> void:
	# 手上的货先还回去：优先背包，来路是设施且背包放不下就退回设施
	if _cur_units > 0 and _cur_kind != "":
		var pack := LogiItemsV2.pack_of(_player)
		var left := LogiItemsV2.add_to(pack, _cur_kind, _cur_units)
		if left > 0 and _cur_from_site and _site_id != "":
			var svc := LogiServiceV2.of(get_tree())
			if svc != null:
				svc.submit(_site_id, _cur_kind, float(left), "panel")
				left = 0
		if left > 0:
			_msg = "背包塞不下，手里还剩 %d 个 %s（再开一次面板放回）" % [left,
				LogiMats.kind_name(_cur_kind)]
		_cur_kind = ""
		_cur_units = 0
		_cur_from_site = false
	is_open = false
	visible = false
	_site = null
	_site_id = ""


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


func _process(_delta: float) -> void:
	if _cursor_label != null:
		_cursor_label.visible = visible and _cur_units > 0
		if _cursor_label.visible:
			_cursor_label.text = "%s ×%d" % [
				LogiMats.kind_name(_cur_kind) if _cur_kind != "" else "?", _cur_units]
			_cursor_label.position = get_global_mouse_position() + Vector2(14.0, 10.0)


# ---------------------------------------------------------------- 骨架

func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.07, 0.82)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := PanelContainer.new()
	# 以屏幕中心锚点 + 四边对称偏移定位，缺 right/bottom 会让整个面板
	# 挂到屏幕左上角外侧（只露出一角内容）
	root.anchor_left = 0.5
	root.anchor_top = 0.5
	root.anchor_right = 0.5
	root.anchor_bottom = 0.5
	root.custom_minimum_size = Vector2(980.0, 640.0)
	root.offset_left = -490.0
	root.offset_top = -320.0
	root.offset_right = 490.0
	root.offset_bottom = 320.0
	add_child(root)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 14)
	root.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	_title = _label("后勤设施", 24)
	box.add_child(_title)
	_status = _label("", 14)
	_status.modulate = Color(0.62, 0.86, 1.0)
	box.add_child(_status)
	var order_row := HBoxContainer.new()
	order_row.add_theme_constant_override("separation", 8)
	box.add_child(order_row)
	order_row.add_child(_label("下单档位", 14))
	var order_opt := OptionButton.new()
	order_opt.add_item("个人（等本人领取）")
	order_opt.add_item("公共（直入站点库存）")
	order_opt.custom_minimum_size = Vector2(220.0, 0.0)
	order_opt.item_selected.connect(func(idx: int) -> void:
		_order_public = idx == 1
		_refresh())
	order_row.add_child(order_opt)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	box.add_child(split)

	_fac_box = VBoxContainer.new()
	_fac_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fac_box.add_theme_constant_override("separation", 8)
	split.add_child(_fac_box)

	var pack_box := VBoxContainer.new()
	pack_box.custom_minimum_size = Vector2(360.0, 0.0)
	pack_box.add_theme_constant_override("separation", 6)
	split.add_child(pack_box)
	pack_box.add_child(_label("背包（后勤物资可转移）", 15))
	_pack_grid = GridContainer.new()
	_pack_grid.columns = 4
	GridRenderer.configure_grid(_pack_grid)
	pack_box.add_child(_pack_grid)
	_pack_note = _label("", 13)
	_pack_note.modulate = Color(0.72, 0.75, 0.82)
	pack_box.add_child(_pack_note)

	_msg_label = _label("", 14)
	_msg_label.modulate = Color(1.0, 0.88, 0.42)
	_msg_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_msg_label)
	box.add_child(_label("左键 整组 · 右键 一半（箱装按整箱） · Shift 整组直转 · Esc 关闭（手上的货自动归还）", 13))

	var cursor_panel := PanelContainer.new()
	cursor_panel.mouse_filter = MOUSE_FILTER_IGNORE
	cursor_panel.z_index = 100
	_cursor_label = _label("", 14)
	cursor_panel.add_child(_cursor_label)
	add_child(cursor_panel)
	_grid_renderer = GridRenderer.attach(self)


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


# ---------------------------------------------------------------- 刷新

func _refresh() -> void:
	_depot_grid = null
	_depot_buttons.clear()
	_depot_slots.clear()
	_pack_buttons.clear()
	_pack_slots.clear()
	for c in _fac_box.get_children():
		_fac_box.remove_child(c)
		c.queue_free()
	for c in _pack_grid.get_children():
		_pack_grid.remove_child(c)
		c.queue_free()
	if _site == null or not is_instance_valid(_site) or _site_id == "":
		_title.text = "后勤设施"
		_sync_grid_renderer()
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		_title.text = "后勤设施（没有 v2 服务在跑）"
		_sync_grid_renderer()
		return
	var role := svc.role_of(_site_id)
	_title.text = _site_title(svc, role)
	_status.text = _site_status(svc, role)
	_msg_label.text = _msg
	match role:
		LogiSitesV2.ROLE_REFINERY:
			_fill_production(svc, role, LogiMats.RAW, LogiMats.MAT)
		LogiSitesV2.ROLE_FACTORY:
			_fill_production(svc, role, LogiMats.MAT, LogiMats.SUPPLY)
		LogiSitesV2.ROLE_DEPOT:
			_fill_depot(svc)
		LogiSitesV2.ROLE_BASE:
			_fill_base(svc)
		_:
			_fac_box.add_child(_label("这个站点没有设施面板", 15))
	_fill_pack(svc)
	_sync_grid_renderer()


## BUG.32｜仓库库存槽与右下后勤背包共用格子后绘制层，格距 / 外框 / 角标一致。
func _sync_grid_renderer() -> void:
	if _grid_renderer == null or not is_instance_valid(_grid_renderer):
		return
	_grid_renderer.clear_groups()
	GridRenderer.configure_grid(_pack_grid)
	if _depot_grid != null and is_instance_valid(_depot_grid):
		GridRenderer.configure_grid(_depot_grid)
		_grid_renderer.bind_slots("depot", _depot_grid, _depot_buttons,
			_depot_slots, _depot_grid.columns)
	_grid_renderer.bind_slots("logi_pack", _pack_grid, _pack_buttons,
		_pack_slots, _pack_grid.columns)


func _site_title(svc: LogiServiceV2, role: String) -> String:
	var team := svc.faction_of(_site_id)
	if team == "":
		team = FactionDefs.faction_of(_player)
	var prefix := "共享" if team == "" else FactionDefs.display_name(team)
	var role_name := str(ROLE_LABELS.get(role, "后勤设施"))
	var zone_name := str(ZONE_LABELS.get(svc.zone_of(_site_id), "未知区域"))
	return "%s%s · %s" % [prefix, role_name, zone_name]


func _site_status(svc: LogiServiceV2, role: String) -> String:
	var parts := PackedStringArray()
	if role == LogiSitesV2.ROLE_DEPOT:
		var stocked := 0
		var empty := 0
		for k in LogiMats.KINDS:
			var at := svc.stock_of(_site_id, k)
			if at <= 0.0:
				empty += 1
			elif at + 0.0001 >= svc.capacity_of(_site_id, k):
				stocked += 1
		var state := "已满" if stocked == LogiMats.KINDS.size() \
			else ("空仓" if empty == LogiMats.KINDS.size() \
			else "部分库存 %d/%d 槽" % [LogiMats.KINDS.size() - empty,
				LogiMats.KINDS.size()])
		parts.append(state)
		if not svc.has_authoritative_start():
			parts.append("正在等待服务器账本")
	if role == LogiSitesV2.ROLE_BASE:
		if svc.zone_of(_site_id) == LogiSitesV2.ZONE_SAFE:
			parts.append("安全区重生 · 免费保底")
		else:
			parts.append("%s · 兵员补给 %.0f · 可复活 %d 次" % [
				svc.tier_name(svc.base_tier(_site_id)),
				svc.stock_of(_site_id, "shirt"),
				int(floorf(svc.stock_of(_site_id, "shirt") / LogiMats.respawn_cost() + 0.0001))])
	parts.append("%s设施" % str(ZONE_LABELS.get(svc.zone_of(_site_id), "未知区域")))
	return " ｜ ".join(parts)


func _status_line(svc: LogiServiceV2, role: String) -> String:
	var parts := PackedStringArray()
	if role == LogiSitesV2.ROLE_BASE:
		if svc.zone_of(_site_id) == LogiSitesV2.ZONE_SAFE:
			parts.append("安全区重生 · 免费保底")
		else:
			parts.append("%s · 兵员补给 %.0f · 可复活 %d 次" % [
				svc.tier_name(svc.base_tier(_site_id)),
				svc.stock_of(_site_id, "shirt"),
				int(floorf(svc.stock_of(_site_id, "shirt") / LogiMats.respawn_cost() + 0.0001))])
	parts.append("%s设施" % str(ZONE_LABELS.get(svc.zone_of(_site_id), "未知区域")))
	return " ｜ ".join(parts)


# ---------------------------------------------------------------- 设施区（按角色）

func _section(title: String) -> void:
	var l := _label("—— %s ——" % title, 16)
	l.modulate = Color(1.0, 0.84, 0.30)
	_fac_box.add_child(l)




## 槽位统一入口：side = "pack" / "fac"
func _on_slot(side: String, kind: String, btn: int, shift: bool) -> void:
	var svc := LogiServiceV2.of(get_tree())
	if svc == null or _site_id == "":
		return
	# ---- 纯客户端：光标那套会先动本地背包（联机下没有意义，下一次背包增量
	# 就会把数字打回来）。这里点一下就直接搬，Shift = 整组。
	if LogiNet.is_client(get_tree()):
		_remote_move(side, kind, btn, shift)
		return
	var pack := LogiItemsV2.pack_of(_player)
	# ---- Shift 整组直转
	if shift:
		if side == "pack":
			var moved: Variant = transfer_pack_to_site(_site_id, kind,
				LogiItemsV2.count_of(pack, kind), _player)
			_msg = "%s 入库 %d（自动分笔）" % [LogiMats.kind_name(kind), moved] \
				if moved > 0 else "%s 没收下（白名单 / 库容 / 整箱粒度）" % LogiMats.kind_name(kind)
		else:
			var moved2: Variant = transfer_site_to_pack(_site_id, kind,
				int(svc.stock_of(_site_id, kind)), _player)
			_msg = "%s 取出 %d（自动分笔，背包塞不下就停）" % [
				LogiMats.kind_name(kind), moved2] if moved2 > 0 \
				else "背包塞不下或站点没货"
		_refresh()
		return
	# ---- 光标空：拿
	if _cur_units <= 0:
		if side == "pack":
			var count := LogiItemsV2.count_of(pack, kind)
			if count <= 0:
				return
			var take := count if btn == MOUSE_BUTTON_LEFT else int(ceil(count / 2.0))
			LogiItemsV2.consume(pack, kind, take)
			_cur_kind = kind
			_cur_units = take
			_cur_from_site = false
		else:
			var stock := svc.stock_of(_site_id, kind)
			if stock <= 0.0:
				return
			var chunk := _pickup_chunk(kind)
			var want := chunk if (btn == MOUSE_BUTTON_LEFT or LogiMats.is_supply(kind)) \
				else maxi(1, chunk / 2)
			want = mini(want, int(stock))
			if LogiMats.is_supply(kind):
				want = _crate_floor(kind, want)
			if want <= 0:
				_msg = "%s 不足一整箱，取不走" % LogiMats.kind_name(kind)
				return
			var got := int(svc.withdraw(_site_id, kind, float(want), "panel") + 0.0001)
			if got > 0:
				_cur_kind = kind
				_cur_units = got
				_cur_from_site = true
		_refresh()
		return
	# ---- 光标有货
	if _cur_kind != kind:
		_msg = "先放下手里的 %s" % LogiMats.kind_name(_cur_kind)
		return
	if side == "pack":
		_cur_units = LogiItemsV2.add_to(pack, kind, _cur_units)
	else:
		var moved := _deposit(svc, kind, _cur_units)
		_cur_units -= moved
	if _cur_units <= 0:
		_cur_kind = ""
		_cur_from_site = false
	_refresh()


## 纯客户端的一次点按：背包 ↔ 设施直接搬，走意图通道，本地账本只读。
## Shift = 整组；左键 = 一整档，右键 = 半档（箱装按整箱向下取）。
func _remote_move(side: String, kind: String, btn: int, shift: bool) -> void:
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	if side == "pack":
		var have := LogiItemsV2.count_of(LogiItemsV2.pack_of(_player), kind)
		if have <= 0:
			return
		var take := have if (shift or btn == MOUSE_BUTTON_LEFT) \
			else maxi(1, int(ceil(have / 2.0)))
		if LogiMats.is_supply(kind):
			var cs := maxi(LogiMats.crate_size(kind), 1)
			take = int(floor(float(take) / float(cs))) * cs
			if take <= 0:
				_msg = "%s 不足一整箱，存不进去" % LogiMats.kind_name(kind)
				_refresh()
				return
		var res: Variant = transfer_pack_to_site(_site_id, kind, take, _player)
		_msg = _move_msg(res, "入库", kind, take)
	else:
		var stock := int(svc.stock_of(_site_id, kind))
		if stock <= 0:
			return
		var chunk := _pickup_chunk(kind)
		var want := stock if shift else (chunk if btn == MOUSE_BUTTON_LEFT \
			else maxi(1, chunk / 2))
		want = mini(want, stock)
		if LogiMats.is_supply(kind):
			want = _crate_floor(kind, want)
		if want <= 0:
			_msg = "%s 不足一整箱，取不走" % LogiMats.kind_name(kind)
			_refresh()
			return
		var res2: Variant = transfer_site_to_pack(_site_id, kind, want, _player)
		_msg = _move_msg(res2, "取出", kind, want)
	_refresh()


## 意图回执的一句话：已提交 / 做了多少 / 为什么没成。
func _move_msg(res: Variant, verb: String, kind: String, want: int) -> String:
	var kn := LogiMats.kind_name(kind)
	if LogiNet.is_pending(res):
		return "已提交：%s %s ×%d，等服务器确认…" % [verb, kn, want]
	if res == null:
		return "没连上服务器，这一下没发出去"
	var got := int(res)
	if got <= 0:
		return "%s %s 失败（库容 / 整箱粒度 / 背包放不下）" % [verb, kn]
	return "%s %s ×%d" % [verb, kn, got]


## 拿取的默认量：补给 1 箱（crate_size），散装 10
func _pickup_chunk(kind: String) -> int:
	if LogiMats.is_supply(kind):
		var cs := LogiMats.crate_size(kind)
		return cs if cs > 0 else int(PICK_BULK)
	return int(PICK_BULK)


## 补给类按整箱向下取
func _crate_floor(kind: String, units: int) -> int:
	var cs := LogiMats.crate_size(kind)
	if cs <= 0:
		return units
	return int(floor(float(units) / float(cs))) * cs


## 光标整份存入设施：submit 的单笔上限 / 库容 / 整箱粒度都由账本夹，
## 这里按笔循环，返回实际入库量（剩余留在光标里）
func _deposit(svc: LogiServiceV2, kind: String, units: int) -> int:
	var moved := 0
	var left := units
	while left > 0:
		var chunk := mini(left, int(LogiMats.tx_max(LogiMats.is_supply(kind))
			* float(maxi(LogiMats.crate_size(kind), 1))))
		var got := svc.submit(_site_id, kind, float(chunk), "panel")
		var take := int(floorf(got + 0.0001))
		if take <= 0:
			break
		moved += take
		left -= take
	return moved


func _fill_production(svc: LogiServiceV2, role: String, ins: Array[String],
		outs: Array[String]) -> void:
	var shown_outs := outs
	var selected := outs[clampi(_factory_cat, 0, maxi(outs.size() - 1, 0))]
	if role == LogiSitesV2.ROLE_FACTORY:
		var tabs := HBoxContainer.new()
		tabs.add_theme_constant_override("separation", 6)
		_fac_box.add_child(_label("类别页签", 15))
		_fac_box.add_child(tabs)
		shown_outs = [selected] as Array[String]
		for i in outs.size():
			var kind := outs[i]
			var b := Button.new()
			b.text = LogiMats.kind_name(kind)
			b.toggle_mode = true
			b.button_pressed = i == _factory_cat
			b.pressed.connect(func() -> void:
				_factory_cat = i
				_refresh())
			tabs.add_child(b)
	_section("库存槽（点背包拿货 → 点这里放下；Shift 整组直转）")
	var slot_row := HBoxContainer.new()
	slot_row.add_theme_constant_override("separation", 6)
	_fac_box.add_child(slot_row)
	for k in ins + outs:
		var units := int(svc.stock_of(_site_id, k))
		var sub := "" if not LogiMats.is_supply(k) or units <= 0 \
			else "\n%d箱" % int(units / float(maxi(LogiMats.crate_size(k), 1)))
		# 槽位放进行内
		var d := LogiItemsV2.data_for(k)
		var b := Button.new()
		b.custom_minimum_size = Vector2(72.0, 64.0)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.14, 0.16, 0.19) if d == null \
			else d.icon_color.darkened(0.55)
		sb.set_border_width_all(1)
		sb.border_color = Color(1, 1, 1, 0.25)
		sb.set_corner_radius_all(4)
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_stylebox_override("pressed", sb)
		if _slot_icon(b, k):
			_slot_label(b, "%d%s" % [units, sub])
		else:
			b.text = "%s\n%d%s" % ["" if d == null else d.icon_text, units, sub]
		b.add_theme_font_size_override("font_size", 14)
		b.tooltip_text = LogiMats.kind_name(k)
		var kind := k
		b.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed:
				_on_slot("fac", kind, (ev as InputEventMouseButton).button_index,
					(ev as InputEventMouseButton).shift_pressed))
		slot_row.add_child(b)

	_section("配方（点卡片下单；同一类别可连排）")
	for rec in LogiMats.recipes_of_site(role):
		if role == LogiSitesV2.ROLE_FACTORY \
				and str(rec.get("out", "")) != selected:
			continue
		var ins_txt := PackedStringArray()
		for k in (rec.get("ins", {}) as Dictionary):
			ins_txt.append("%s%.0f" % [LogiMats.kind_name(str(k)),
				float((rec.get("ins", {}) as Dictionary).get(k, 0.0))])
		var out := str(rec.get("out", ""))
		var out_n := float(rec.get("out_n", 0.0))
		var out_txt := "%.0f 箱" % (out_n / float(maxi(LogiMats.crate_size(out), 1))) \
			if LogiMats.is_supply(out) else "%.0f" % out_n
		var line := "%s：%s → %s %s · %.0f 秒" % [
			str(rec.get("id", "")), " + ".join(ins_txt), LogiMats.kind_name(out),
			out_txt, float(rec.get("time", 0.0))]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := _label(line, 14)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var b := Button.new()
		b.text = "下单"
		var rid := str(rec.get("id", ""))
		b.pressed.connect(func() -> void:
			var res: Variant = LogiNet.op(get_tree(), "enqueue",
				[_site_id, rid, _order_public],
				func() -> int:
					return svc.enqueue(_site_id, rid,
						"" if _order_public else str(_player.name)), _player)
			if LogiNet.is_pending(res):
				_msg = "已提交下单 %s，等服务器确认…" % rid
			else:
				_msg = "下单 %s %s" % [rid, "成功" if int(res) > 0 \
					else "失败（该类别队列已满）"]
			_refresh())
		row.add_child(b)
		_fac_box.add_child(row)

	_section("队列与进度（每类别独立，上限 %d）" % LogiMats.int_num("scale", "queue_per_kind", 3))
	var any := false
	for out in shown_outs:
		var q := svc.queue_of(_site_id, out)
		if q.is_empty() and svc.progress_of(_site_id, out) <= 0.0:
			continue
		any = true
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := _label("%s %d 单" % [LogiMats.kind_name(out), q.size() + 1
			if svc.progress_of(_site_id, out) > 0.0 else q.size()], 14)
		lbl.custom_minimum_size = Vector2(120.0, 0.0)
		row.add_child(lbl)
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = svc.progress_of(_site_id, out)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(220.0, 16.0)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(bar)
		_fac_box.add_child(row)
	if not any:
		_fac_box.add_child(_label("  空", 14))
	_fill_order_rows(svc)


## 订单区（L-14 / L-15 / L-19 的面板入口）：领取 / 撤单 / 转公共
func _fill_order_rows(svc: LogiServiceV2) -> void:
	var mine := str(_player.name)
	var ids := svc.orders_of_site(_site_id)
	if ids.is_empty():
		return
	_section("订单（个人单等本人领取，超时充公）")
	for oid in ids:
		var o := svc.order_info(oid)
		var st := str(o.get("state", ""))
		var personal := str(o.get("mode", "")) == "personal"
		var own := str(o.get("owner", "")) == mine
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := _label("#%d %s → %s ×%.0f ｜ %s" % [oid, str(o.get("recipe", "")),
			LogiMats.kind_name(str(o.get("out", ""))), float(o.get("units", 0.0)),
			_state_text(o)], 13)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		if st == "done" or st == "expired":
			var b := Button.new()
			b.text = "领取"
			b.pressed.connect(func() -> void:
				var res: Variant = LogiNet.op(get_tree(), "claim", [oid],
					func() -> int:
						return svc.claim_order(oid, LogiItemsV2.pack_of(_player), mine),
					_player)
				if LogiNet.is_pending(res):
					_msg = "#%d 已提交领取，等服务器确认…" % oid
					_refresh()
					return
				var got := int(res)
				if got > 0:
					LogiFeedbackFx.play("arrive", _site.global_position)
				_msg = "#%d 领取 %d %s" % [oid, got, LogiMats.kind_name(str(o.get("out", "")))] \
			if got > 0 else "#%d 领不了（个人单要本人领）" % oid
				_refresh())
			row.add_child(b)
		if personal and own and (st == "queued" or st == "done"):
			var b2 := Button.new()
			b2.text = "转公共"
			b2.pressed.connect(func() -> void:
				var res: Variant = LogiNet.op(get_tree(), "make_public", [oid],
					func() -> bool: return svc.order_make_public(oid, mine), _player)
				_msg = "#%d 已提交转公共，等服务器确认…" % oid if LogiNet.is_pending(res) \
					else "#%d 转公共%s" % [oid, "成功" if bool(res) else "失败"]
				_refresh())
			row.add_child(b2)
		if st == "queued" and (not personal or own):
			var b3 := Button.new()
			b3.text = "撤单"
			b3.pressed.connect(func() -> void:
				var res: Variant = LogiNet.op(get_tree(), "cancel", [oid],
					func() -> bool: return svc.cancel_order(oid, mine), _player)
				_msg = "#%d 已提交撤单，等服务器确认…" % oid if LogiNet.is_pending(res) \
					else "#%d 撤单%s" % [oid, "成功" if bool(res) else "失败"]
				_refresh())
			row.add_child(b3)
		_fac_box.add_child(row)


func _state_text(o: Dictionary) -> String:
	var st := str(o.get("state", ""))
	match st:
		"queued":
			return "排队"
		"running":
			return "在产"
		"done":
			return "完成·等领取" if str(o.get("mode", "")) == "personal" else "完成·入库中"
		"expired":
			return "已充公·可领"
		"claimed":
			return "已领取"
	return st


## 占位图标：IconLib 有这张物资的图就铺满槽位，返回是否加了图
func _slot_icon(b: Button, kind: String) -> bool:
	var tex := IconLib.icon_for(LogiMats.item_id(kind))
	if tex == null:
		return false
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.offset_left = 8.0
	tr.offset_right = -8.0
	tr.offset_top = 8.0
	tr.offset_bottom = -8.0
	b.add_child(tr)
	return true


## 图标模式下的右下角数字角标
func _slot_label(b: Button, text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	lbl.offset_left = 4.0
	lbl.offset_right = -4.0
	lbl.offset_top = 2.0
	lbl.offset_bottom = -2.0
	b.add_child(lbl)


func _fill_depot(svc: LogiServiceV2) -> void:
	var filled := 0
	for k in LogiMats.KINDS:
		if svc.stock_of(_site_id, k) + 0.0001 >= svc.capacity_of(_site_id, k):
			filled += 1
	var state := "已满" if filled == LogiMats.KINDS.size() \
		else ("空仓" if filled <= 0 else "部分库存 %d/%d 槽" % [filled,
			LogiMats.KINDS.size()])
	_section("库存槽 · %s（全收 · Shift 整组直转）" % state)
	var grid := GridContainer.new()
	grid.columns = 6
	GridRenderer.configure_grid(grid)
	_fac_box.add_child(grid)
	_depot_grid = grid
	var buttons: Array = []
	var slots: Array[Dictionary] = []
	for k in LogiMats.KINDS:
		var units := int(svc.stock_of(_site_id, k))
		var cap := int(svc.capacity_of(_site_id, k))
		var d := LogiItemsV2.data_for(k)
		var b := Button.new()
		var status := "空" if units <= 0 else ("满" if float(units) + 0.0001 \
			>= float(cap) else "有货")
		b.tooltip_text = "%s：%d/%d · %s" % [
			LogiMats.kind_name(k), units, cap, status]
		b.custom_minimum_size = Vector2(72.0, 64.0)
		b.text = ""
		b.clip_contents = true
		var sb := StyleBoxFlat.new()
		sb.bg_color = GridRenderer.EMPTY_BG
		sb.border_color = GridRenderer.GRID_LINE
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(0)
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_stylebox_override("pressed", sb)
		var tex := IconLib.icon_for(LogiMats.item_id(k))
		slots.append({"icon": tex, "count": "%d/%d" % [units, cap],
			"label": "" if d == null else d.icon_text,
			"footprint": Vector2i(1, 1)})
		b.add_theme_font_size_override("font_size", 11)
		b.tooltip_text = "%s：%d/%d · %s" % [
			LogiMats.kind_name(k), units, cap, status]
		var kind := k
		b.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed:
				_on_slot("fac", kind, (ev as InputEventMouseButton).button_index,
					(ev as InputEventMouseButton).shift_pressed))
		grid.add_child(b)
		buttons.append(b)
	_depot_buttons = buttons
	_depot_slots = slots

	_fill_crate_actions(svc)
	_fill_log_export(svc)


func _fill_crate_actions(svc: LogiServiceV2) -> void:
	var role := svc.role_of(_site_id)
	if role != LogiSitesV2.ROLE_DEPOT and role != LogiSitesV2.ROLE_FACTORY:
		return
	_section("箱装（装箱由产出自动封箱；开箱只在仓库/工厂）")
	var pack := LogiItemsV2.pack_of(_player)
	var any := false
	for k in LogiMats.SUPPLY:
		var boxes := LogiItemsV2.count_crate_item(pack, k)
		var units := LogiItemsV2.count_unit_item(pack, k)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var stock := svc.stock_of(_site_id, k)
		var crate_size := maxi(LogiMats.crate_size(k), 1)
		var stock_boxes := int(floorf(stock / float(crate_size) + 0.0001))
		var state := "无库存" if stock <= 0.0 else ("满仓" if stock + 0.0001 \
			>= svc.capacity_of(_site_id, k) else "有库存")
		var lbl := _label("%s · 站内 %d 箱 / %.0f 单位（%s） · 背包封箱 %d" % [
			LogiMats.kind_name(k), stock_boxes, stock, state, boxes], 14)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var b := Button.new()
		b.text = "开箱"
		b.disabled = boxes <= 0
		var kind := k
		b.pressed.connect(func() -> void:
			var r := LogiItemsV2.open_crate_item(pack, kind, 1)
			LogiFeedbackFx.play("open", _site.global_position)
			_msg = "%s 开箱 %s" % [LogiMats.kind_name(kind),
				"得到 %d 单位" % int(r.get("units", 0)) if bool(r.get("ok", false))
				else str(r.get("why", "失败"))]
			_refresh())
		row.add_child(b)
		var b2 := Button.new()
		b2.text = "装箱"
		b2.disabled = units < LogiMats.crate_size(k)
		var kind2 := k
		b2.pressed.connect(func() -> void:
			var r := LogiItemsV2.pack_unit_item(pack, kind2, 1)
			LogiFeedbackFx.play("pack", _site.global_position)
			_msg = "%s 装箱 %s" % [LogiMats.kind_name(kind2),
				"成功 %d 箱" % int(r.get("boxes", 0)) if bool(r.get("ok", false))
				else str(r.get("why", "失败"))]
			_refresh())
		row.add_child(b2)
		_fac_box.add_child(row)
		any = true
	if not any:
		_fac_box.add_child(_label("  没有封箱补给", 14))


func _fill_log_export(svc: LogiServiceV2) -> void:
	if svc.role_of(_site_id) != LogiSitesV2.ROLE_DEPOT:
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := _label("存取日志 %d 条" % svc.log_lines(500).size(), 14)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	var b := Button.new()
	b.text = "导出CSV"
	b.pressed.connect(func() -> void:
		var path := "user://logi_v2_stock_log.csv"
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(svc.export_log_csv())
			f.close()
			_msg = "日志已导出：%s" % ProjectSettings.globalize_path(path)
		else:
			_msg = "日志导出失败")
	row.add_child(b)
	_fac_box.add_child(row)


func _fill_base(svc: LogiServiceV2) -> void:
	_section("前线基地 · 按次复活（其余时间不消耗补给）")
	var team := FactionDefs.display_name(FactionDefs.faction_of(_player))
	var safe := svc.zone_of(_site_id) == LogiSitesV2.ZONE_SAFE
	var cost := LogiMats.respawn_cost()
	var shirts := svc.stock_of(_site_id, "shirt")
	var tickets := int(floorf(shirts / cost + 0.0001))
	_fac_box.add_child(_label("  当前状态：%s" % [
		"安全区免费重生" if safe else ("可复活" if svc.respawn_possible(_site_id)
			else "兵员不足 · 前线重生关闭")], 15))
	_fac_box.add_child(_label("  兵员补给 %.0f 份 · %s每次前线复活消耗 %.0f 份 · 可复活 %d 次" % [
		shirts, team, cost, tickets], 14))
	_fac_box.add_child(_label("  不随时间自动消耗；只有%s玩家在此复活时才扣费" % team, 14))
	_fac_box.add_child(_label("  最近存取：%s" % _respawn_log_line(svc), 13))
	if not svc.respawn_possible(_site_id):
		_fac_box.add_child(_label("  最近可重生点：%s" % [
			svc.nearest_respawn_site(_site.global_position,
				FactionDefs.faction_of(_player))], 13))
	_fac_box.add_child(_label("  已入库兵员补给锁定：本面板没有取出入口。", 13))


func _respawn_log_line(svc: LogiServiceV2) -> String:
	for e in svc.log_lines(40):
		if str(e.get("site", "")) == _site_id \
				and str(e.get("act", "")) == "前线重生":
			return "%s 消耗 %.0f 份兵员补给" % [
				FactionDefs.display_name(str(e.get("who", ""))),
				float(e.get("units", 0.0))]
	return "本局尚无前线复活扣费"


func _fill_pack(svc: LogiServiceV2) -> void:
	var pack := LogiItemsV2.pack_of(_player)
	var carried := 0
	for k in LogiMats.KINDS:
		var n := LogiItemsV2.count_of(pack, k)
		carried += n
		var b := _pack_slot(k, n)
		_pack_grid.add_child(b)
		_pack_buttons.append(b)
		_pack_slots.append({"icon": IconLib.icon_for(LogiMats.item_id(k)),
			"count": str(n), "label": LogiMats.kind_name(k),
			"footprint": Vector2i(1, 1)})
	var total := 0
	for c in pack.cells:
		var s := c as ItemStack
		if s != null and not s.is_empty() and s.data != null \
				and not _is_logi_id(s.data.id):
			total += s.count
	_pack_note.text = "非后勤物品 %d 件（背包 Tab 里管理） ｜ 后勤货 %d 件" % [total, carried]


## 这件物品是不是后勤链上的东西（按 id 反查物资表）
func _is_logi_id(item_id: String) -> bool:
	for k in LogiMats.KINDS:
		if LogiMats.item_id(k) == item_id:
			return true
	return false


func _pack_slot(kind: String, n: int) -> Button:
	var d := LogiItemsV2.data_for(kind)
	var b := Button.new()
	b.custom_minimum_size = Vector2(72.0, 64.0)
	b.text = ""
	b.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.bg_color = GridRenderer.EMPTY_BG
	sb.set_border_width_all(1)
	sb.border_color = GridRenderer.GRID_LINE
	sb.set_corner_radius_all(0)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", sb)
	b.add_theme_stylebox_override("pressed", sb)
	b.add_theme_font_size_override("font_size", 11)
	b.tooltip_text = LogiMats.kind_name(kind)
	b.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			_on_slot("pack", kind, (ev as InputEventMouseButton).button_index,
				(ev as InputEventMouseButton).shift_pressed))
	return b
