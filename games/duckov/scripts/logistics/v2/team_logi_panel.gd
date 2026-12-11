extends CanvasLayer
class_name TeamLogiPanel
## 队伍物资总览（只读）。L 键随时打开，Esc / 再按 L 收起。
##
## 面板不落账、不发意图：所有数字都从 `LogiServiceV2` 与 `LogiDemandV2` 现读，
## 每 0.5 秒重建一次。真正的存取 / 下单仍然走设施面板（按 E）。
##
## 只显示**本队**数据：阵营取自 `FactionDefs.faction_of(player)`（单机恒为蓝队）。
## 橙队站点不进这块面板，也不进地图图标（`map_ui._draw_logi_sites_*` 同一个口径）。

const SCRIPT_PATH := "res://games/duckov/scripts/logistics/v2/team_logi_panel.gd"
const UiLayers := preload("res://games/duckov/scripts/ui/ui_layers.gd")
## 刷新间隔：库存 / 队列都在变，0.5 s 既不闪也不滞后
const REFRESH := 0.5
const PANEL_SIZE := Vector2(1120.0, 680.0)
## 图层要压过小地图 / 大地图（MapHud 的 CanvasLayer 是 110），否则左上角
## 那块小地图会盖在面板的物资列表上。数值约定见 `scripts/ui/ui_layers.gd`。
const LAYER := UiLayers.MODAL

static var is_open := false
static var current: TeamLogiPanel = null

var _player: Node = null
var _acc := 0.0
var _title: Label = null
var _status: Label = null
var _left: VBoxContainer = null
var _right: VBoxContainer = null


## L 键入口：开着就关，没开就现场建一个（和 LogiV2Panel 同一套懒建法）。
static func toggle(player: Node) -> void:
	if is_open:
		close_current()
		return
	if player == null or not is_instance_valid(player):
		return
	if UiGuard.mouse_taken():
		# 别的全屏面板开着：先让玩家把手上的面板收了，别叠两块
		return
	if current == null or not is_instance_valid(current):
		# 本面板是 CanvasLayer（压过小地图），所以这里建 CanvasLayer 再挂脚本
		var inst := CanvasLayer.new()
		inst.name = "TeamLogiPanel"
		inst.set_script(load(SCRIPT_PATH))
		player.get_tree().root.add_child.call_deferred(inst)
		current = inst
	current.call_deferred("_open", player)


static func close_current() -> void:
	if current != null and is_instance_valid(current):
		current.close()


func _ready() -> void:
	layer = LAYER
	build_ui()
	visible = false


func _open(player: Node) -> void:
	_player = player
	is_open = true
	visible = true
	_acc = 0.0
	_refresh()


func close() -> void:
	is_open = false
	visible = false
	_player = null


func _process(delta: float) -> void:
	if not visible:
		return
	_acc += delta
	if _acc < REFRESH:
		return
	_acc = 0.0
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 骨架

func build_ui() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.07, 0.82)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)

	var root := PanelContainer.new()
	root.anchor_left = 0.5
	root.anchor_top = 0.5
	root.anchor_right = 0.5
	root.anchor_bottom = 0.5
	root.custom_minimum_size = PANEL_SIZE
	root.offset_left = -PANEL_SIZE.x * 0.5
	root.offset_top = -PANEL_SIZE.y * 0.5
	root.offset_right = PANEL_SIZE.x * 0.5
	root.offset_bottom = PANEL_SIZE.y * 0.5
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.10, 0.11, 0.14, 0.97)
	sb.border_color = Color(0.62, 0.50, 0.28, 0.9)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	root.add_theme_stylebox_override("panel", sb)
	add_child(root)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	root.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	_title = _label("队伍物资", 24, Color(0.96, 0.93, 0.86))
	box.add_child(_title)
	_status = _label("", 14, Color(0.62, 0.86, 1.0))
	box.add_child(_status)
	box.add_child(_label("只读总览 ｜ 存取 / 下单请到设施按 E ｜ L 或 Esc 关闭 ｜ 每 0.5 秒刷新",
		13, Color(0.66, 0.68, 0.74)))

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 18)
	box.add_child(split)

	var left_scroll := ScrollContainer.new()
	left_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(left_scroll)
	_left = VBoxContainer.new()
	_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_left.add_theme_constant_override("separation", 4)
	left_scroll.add_child(_left)

	var right_scroll := ScrollContainer.new()
	right_scroll.custom_minimum_size = Vector2(400.0, 0.0)
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(right_scroll)
	_right = VBoxContainer.new()
	_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right.add_theme_constant_override("separation", 4)
	right_scroll.add_child(_right)


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _section(parent: VBoxContainer, title: String) -> void:
	var l := _label("—— %s ——" % title, 16, Color(1.0, 0.84, 0.30))
	parent.add_child(l)


func _body(parent: VBoxContainer, text: String, col := Color(0.80, 0.82, 0.86)) -> void:
	parent.add_child(_label(text, 14, col))


# ---------------------------------------------------------------- 取数

func _faction() -> String:
	var f := FactionDefs.faction_of(_player) if _player != null else ""
	return f if f != "" else FactionDefs.ALLY


func _svc() -> LogiServiceV2:
	return LogiServiceV2.of(get_tree())


func _refresh() -> void:
	for c in _left.get_children():
		_left.remove_child(c)
		c.queue_free()
	for c in _right.get_children():
		_right.remove_child(c)
		c.queue_free()
	var f := _faction()
	var fname := FactionDefs.display_name(f)
	_title.text = "%s · 队伍物资" % fname
	var svc := _svc()
	if svc == null:
		_status.text = "没有后勤 v2 服务在跑"
		_body(_left, "这局没有后勤账本（GM 里把 LOGI_V2 打开或检查 LogiServiceV2 节点）",
			Color(1.0, 0.72, 0.45))
		return
	var sites := svc.sites_of(f)
	if sites.is_empty():
		_status.text = "%s 暂无专属后勤站点" % fname
		_body(_left, "本队还没有自己的厂区 / 中转仓 / 前线基地；资源田是全图共享，"
			+ "可以先去采集。", Color(1.0, 0.72, 0.45))
		_fill_fields(svc)
		return
	var bases := svc.team_bases(f)
	var gaps := _gaps(svc, bases)
	var ready := 0
	for b in bases:
		if svc.respawn_possible(b):
			ready += 1
	_status.text = "前线 %d/%d 可复活 ｜ 兵员缺口 %d 项 ｜ 本队站点 %d 个 ｜ 共享资源田 %d 块" % [
		ready, bases.size(), gaps.size(), sites.size(), svc.shared_sites(LogiSitesV2.ROLE_FIELD).size()]

	_fill_stock(svc, f)
	_fill_bases(svc, bases)
	_fill_gaps(gaps)
	_fill_prod(svc, f)
	_fill_fields(svc)


## 12 类物资：本队总量 / 总库容 + 分仓小计
func _fill_stock(svc: LogiServiceV2, faction: String) -> void:
	_section(_left, "本队物资")
	for kind in LogiMats.KINDS:
		var total := svc.team_stock(faction, kind)
		var cap := svc.team_capacity(faction, kind)
		var head := "%s %s" % [LogiMats.kind_name(str(kind)), _fmt(total)]
		if cap > 0.0:
			head += " / %s" % _fmt(cap)
		_body(_left, head + "　" + _breakdown(svc, faction, str(kind)),
			Color(0.72, 0.78, 0.88))


## "大库 120 · 中转 40 · 前线 0" —— 只列有数的桶，全空写一个 —
func _breakdown(svc: LogiServiceV2, faction: String, kind: String) -> String:
	var buckets := {
		"大库": ["depot", LogiSitesV2.ZONE_SAFE],
		"中转": ["depot", LogiSitesV2.ZONE_CACHE],
		"前线": ["base", LogiSitesV2.ZONE_FRONT],
		"主基地": ["base", LogiSitesV2.ZONE_SAFE],
	}
	var parts := PackedStringArray()
	for key_lbl in buckets.keys():
		var spec: Array = buckets[key_lbl]
		var sum := 0.0
		for id in svc.sites_of(faction, str(spec[0])):
			if svc.zone_of(id) != str(spec[1]):
				continue
			sum += svc.stock_of(id, kind)
		if sum > 0.0:
			parts.append("%s %s" % [key_lbl, _fmt(sum)])
	return "·".join(parts) if not parts.is_empty() else "—"


func _fill_bases(svc: LogiServiceV2, bases: Array[String]) -> void:
	_section(_left, "前线基地")
	if bases.is_empty():
		_body(_left, "本队没有前线基地", Color(0.95, 0.62, 0.45))
		return
	var cost := LogiMats.respawn_cost()
	for id in bases:
		var safe := svc.zone_of(id) == LogiSitesV2.ZONE_SAFE
		var possible := svc.respawn_possible(id)
		var col := Color(0.92, 0.94, 0.98) if possible else Color(1.0, 0.45, 0.42)
		var shirts := svc.stock_of(id, "shirt")
		var tickets := int(floorf(shirts / cost + 0.0001))
		_body(_left, "%s　%s · 兵员补给 %.0f · 可复活 %d 次" % [
			id, "安全区免费" if safe else svc.tier_name(svc.base_tier(id)),
			shirts, tickets], col)
		_body(_left, "　　不随时间消耗 · 每次本队复活 %.0f 份" % cost,
			Color(0.74, 0.78, 0.84))
		var tail := "重生 %s" % ("可用" if possible else "关闭")
		if not svc.respawn_possible(id):
			tail += " → 最近 %s" % svc.nearest_respawn_site(
				_node_pos(id) if _node_pos(id) != Vector3.ZERO else Vector3.ZERO,
				_faction())
		_body(_left, "　　" + tail, Color(0.74, 0.78, 0.84))


func _node_pos(site_id: String) -> Vector3:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and str(s.get("site_id")) == site_id:
			return s.global_position
	return Vector3.ZERO


## 缺口榜：跨基地汇总，按紧急度降序
func _gaps(svc: LogiServiceV2, bases: Array[String]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for b in bases:
		for d in LogiDemandV2.demand_of(svc, b):
			var row := (d as Dictionary).duplicate()
			row["base"] = b
			out.append(row)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("urgency", 0.0)) > float(b.get("urgency", 0.0)))
	return out


func _fill_gaps(gaps: Array[Dictionary]) -> void:
	_section(_right, "兵员补给缺口榜（紧急度降序）")
	if gaps.is_empty():
		_body(_right, "本队前线兵员补给充足", Color(0.55, 0.88, 0.62))
		return
	for i in mini(gaps.size(), 8):
		var g := gaps[i] as Dictionary
		var col := Color(0.98, 0.62, 0.36)
		if float(g.get("urgency", 1.0)) >= 2.0:
			col = Color(1.0, 0.42, 0.40)
		_body(_right, "%s　%s 缺 %d 箱（紧急 %.1f）" % [
			str(g.get("base", "")), LogiMats.kind_name(str(g.get("kind", ""))),
			int(g.get("gap_crates", 0)), float(g.get("urgency", 1.0))], col)


func _fill_prod(svc: LogiServiceV2, faction: String) -> void:
	_section(_right, "生产队列")
	var any := false
	for id in svc.sites_of(faction):
		var role := svc.role_of(id)
		if role != LogiSitesV2.ROLE_REFINERY and role != LogiSitesV2.ROLE_FACTORY:
			continue
		for out in svc.produces_of(id):
			var p := svc.progress_of(id, str(out))
			var q := svc.queue_of(id, str(out)).size()
			if p <= 0.0 and q <= 0:
				continue
			any = true
			_body(_right, "%s　%s %d%% · 排队 %d" % [
				id, LogiMats.kind_name(str(out)), int(p * 100.0), q],
				Color(0.76, 0.82, 0.90))
	if not any:
		_body(_right, "厂区空闲（到精炼厂 / 兵工厂按 E 下单）", Color(0.70, 0.72, 0.78))
	if svc.auto_enabled():
		_body(_right, "后方自动底盘：需求 %.0f%%（只产材料）" % (svc.auto_rate() * 100.0),
			Color(0.66, 0.74, 0.84))


func _fill_fields(svc: LogiServiceV2) -> void:
	_section(_right, "共享资源田（全图争夺 · 暂不枯竭）")
	var ids := svc.shared_sites(LogiSitesV2.ROLE_FIELD)
	if ids.is_empty():
		_body(_right, "没有共享资源田", Color(0.70, 0.72, 0.78))
		return
	var parts := PackedStringArray()
	for id in ids:
		var kind := svc.field_kind(id)
		if kind == "":
			continue
		parts.append("%s ∞" % LogiMats.kind_name(kind))
	_body(_right, " · ".join(parts), Color(0.66, 0.86, 0.70))


func _fmt(v: float) -> String:
	return "%.0f" % v if absf(v) >= 10.0 or is_equal_approx(v, roundf(v)) else "%.1f" % v
