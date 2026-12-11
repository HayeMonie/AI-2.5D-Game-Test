class_name VehicleUI
extends CanvasLayer
const RidingHud := preload("res://games/duckov/scripts/vehicle/vehicle_hud_view.gd")
const RaidHudLayout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const RaidHudPaint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const LogiFeedbackFx := preload("res://games/duckov/scripts/logistics/v2/logi_feedback_fx.gd")
const AmmoPresentationX := preload("res://games/duckov/scripts/ammo_presentation.gd")
const GridRenderer := preload("res://games/duckov/scripts/ui/inventory_grid_renderer.gd")
const TrunkView := preload("res://games/duckov/scripts/vehicle/vehicle_trunk_view.gd")
const InventorySkinX := preload("res://games/duckov/scripts/ui/inventory_skin.gd")
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")
## 保留验收探针对面板部件命名的读取接口。
const PART_CN := RidingHud.PART_NAMES
const AIR_PART_CN := RidingHud.AIR_PART_NAMES
## 载具 HUD：车速 / 油量 / 耐久 / 座位 / 车载弹仓 + 交互提示 + 补给读条，
## 以及按 X 打开的后备箱面板（左边背包、右边后备箱，点一下就搬过去）。

## 后备箱打开时禁掉开火，免得点按钮的同时把手里的枪打了出去
static var trunk_open := false

const PANEL_W := 300.0
const BAR_X := 118.0
const BAR_W := 160.0
const BAR_H := 13.0
const PROMPT_Y := 96.0
## BUG.23 ｜ 骑乘态 HUD 去抖：状态要连续这么多帧一致才切分支。座位表单帧
## 抖动（迟到包 / 换座中间态）不会让整块 HUD 在「载具读数 / 车况预览」间闪。
const RIDE_CONFIRM_FRAMES := 3

## 用 Node：HUD 只读角色的骑乘状态与背包，不绑死 Player 脚本
var _player: Node = null
var _manager: VehicleManager = null
var _panel: Control = null
var _ride_view: RidingHud = null
var _prompt := ""
var _jet_hints := false
var _supply_text := ""
var _supply_ratio := 0.0
var _supply_until := 0.0
var _ride_visible := false
var _ride_gate: Dictionary = {"on": false, "pending": false, "want": false, "frames": 0}

var _trunk_root: TrunkView = null
var _trunk_panel: PanelContainer = null
var _trunk_vehicle: Vehicle = null
var _trunk_grid_renderer: InventoryGridRenderer = null
var _trunk_bindings: Array[Dictionary] = []
var _display_seq := 0
var _snapshot_bridge: Node = null
var _core_trunk_result_seq := 0
var _core_wait_until := 0
var _cargo_vehicle: Vehicle = null
var _cargo_status_vehicle: Vehicle = null
var _cargo_request := -1
var _cargo_wait_until := 0
var _cargo_src := ""
var _cargo_index := -1
var _cargo_dest := ""
var _cargo_caption := "可装卸"
var _cargo_detail := "点击占用格，整堆在背包与车辆之间转移"
var _cargo_ratio := -1.0
var _cargo_remaining := 0.0
var _cargo_color := InventorySkinX.MUTED
var _cargo_toast_until := 0
## BUG.51 ｜ HUD 订阅 `Vehicle.fuel_changed`：权威油量一到就亮一下并重绘，
## 不再只靠 `_process` 每帧轮询一个永远不变的客户端镜像值。
var _fuel_flash := 0.0
var _fuel_bound: Vehicle = null

## 乙线模块（preload，不依赖全局类缓存）
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehicleHose := preload("res://games/duckov/scripts/vehicle/vehicle_hose.gd")
const VehicleCoreMount := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")
## BUG.55 ｜ 核心是 energy_core 这一格真实 ItemStack，直接进 / 出 v.trunk()。
## 面板状态文字、按钮显隐、HUD 挂载指示一律读同一份权威栈（CoreLocator），
## 禁止「已挂载」与「未入箱」同时出现；规则与权威意图链都在这个模块里。
const VehicleCoreCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_core_cargo.gd")
const VehicleMedevac := preload("res://games/duckov/scripts/vehicle/vehicle_medevac.gd")
const LogiVehicleBridgeX := preload("res://games/duckov/scripts/logistics/v2/logi_vehicle_bridge.gd")
const VehicleFlightX := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
const ItemDefsX := preload("res://games/duckov/scripts/item_defs.gd")
const SnapshotBridgeX := preload("res://games/duckov/scripts/vehicle/vehicle_snapshot_bridge.gd")

## BUG-124～126 ｜ 背包 B / 后备箱 T / 专属弹槽 A，三栏序号互不重复。
const ROW_PREFIX_PLAYER := "B"
const ROW_PREFIX_TRUNK := "T"
const ROW_PREFIX_BAY := "A"
const LOCK_TOOLTIP := "此格已锁定：整理时不会移动；装卸仍按服务器权威状态结算。"

## BUG-105～107 ｜ 后备箱行的弹药文案：保留 ItemData 名称，补上具体口径与
## 弹种，AR / 霰弹 / S 三种"普通弹"绝不再只显示同一段名称。
static func ammo_display_name(item: ItemData) -> String:
	return AmmoPresentationX.display_name(item)


## 非弹药物品继续用 ItemData 的原名；弹药走上面的唯一文案入口。
static func item_display_name(item: ItemData) -> String:
	return "" if item == null else item.display_label()


static func ammo_color(item: ItemData) -> Color:
	return AmmoPresentationX.color(item)


static func ammo_shape(item: ItemData) -> String:
	return AmmoPresentationX.shape(item)


func _ready() -> void:
	_panel = Control.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)
	DuckovSkin.apply(_panel)
	_panel.draw.connect(_on_draw)
	_ride_view = RidingHud.new()
	_panel.add_child(_ride_view)
	_ride_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func setup(player: Node, manager: VehicleManager) -> void:
	_player = player
	_manager = manager
	_register_hints()
	_snapshot_bridge = get_tree().get_first_node_in_group("vehicle_snapshot_bridge")
	if _snapshot_bridge == null:
		_snapshot_bridge = Node.new()
		_snapshot_bridge.name = "VehicleSnapshotBridge"
		_snapshot_bridge.add_to_group("vehicle_snapshot_bridge")
		_snapshot_bridge.set_script(SnapshotBridgeX)
		var root := get_tree().root
		if root.is_node_ready():
			root.add_child(_snapshot_bridge)
		else:
			root.call_deferred("add_child", _snapshot_bridge)
	if _snapshot_bridge.has_signal("snapshot_applied") \
			and not _snapshot_bridge.is_connected("snapshot_applied", _on_vehicle_snapshot):
		_snapshot_bridge.connect("snapshot_applied", _on_vehicle_snapshot)
	if _snapshot_bridge.has_signal("cargo_feedback") \
			and not _snapshot_bridge.is_connected("cargo_feedback", _on_cargo_feedback):
		_snapshot_bridge.connect("cargo_feedback", _on_cargo_feedback)
	manager.prompt_changed.connect(func(text: String) -> void:
		_prompt = text
		# 居中提示归 HUD 独占（S6）。载具只把它交给 Broker，自己不再画一遍，
		# 否则"E 下车 Z 换座"会在屏幕上出现两回。
		HintBroker.set_interact(&"vehicle", text, 0))
	manager.supply_changed.connect(func(text: String, ratio: float) -> void:
		_supply_text = text
		_supply_ratio = ratio
		_supply_until = 1.2 if text != "" else 0.0)


## 地面驾驶 / 飞行驾驶 / 后备箱三组键位（S4 的 driving / flying / trunk 上下文）。
## 上下车这种一次性交互走 S6，不进这一组 —— 靠不近车的时候铺出来是噪声。
func _register_hints() -> void:
	HintBroker.register(&"vehicle", HintBroker.Prio.CONTEXT, &"driving", [
		"W/S 油门刹车", "A/D 转向", "E 下车", "Z 换座", "X 后备箱"])
	# V-63 ｜ 飞行器单独一组：升降键放最前。驾驶时 S6 一直有交互提示，S4 会进
	# 精简档只显示前三条 —— 正好是「上升 / 下降 / 悬停」，玩家一上车就看得见。
	# 「空格 手刹」是过时文案（地面档位根本没有手刹逻辑），已从 driving 组删掉。
	HintBroker.register(&"vehicle", HintBroker.Prio.CONTEXT, &"flying", [
		"空格 上升", "C 下降", "松开 悬停", "W/S 前飞后退", "A/D 转向",
		"E 下车", "Z 换座", "X 后备箱"])
	# v1：方向由格子所在栏决定，左右键提示是旧实现的死文案。
	HintBroker.register(&"vehicle", HintBroker.Prio.CONTEXT, &"trunk", [
		"左键 点哪栏就从哪栏转移", "X / Esc 关闭"])


func _process(delta: float) -> void:
	var want_ride := _player != null and _player.has_method("is_riding") \
		and bool(_player.call("is_riding"))
	_ride_visible = confirm_ride_state(_ride_gate, want_ride, RIDE_CONFIRM_FRAMES)
	if _ride_visible and _player != null and _player.has_method("get_vehicle"):
		var riding = _player.call("get_vehicle")
		var jet := riding != null and bool(riding.def.get("fixed_wing", false))
		if jet != _jet_hints:
			_jet_hints = jet
			HintBroker.register(&"vehicle", HintBroker.Prio.CONTEXT, &"flying", flight_hints(jet))
	if _supply_until > 0.0:
		_supply_until -= delta
		if _supply_until <= 0.0:
			_supply_text = ""
			_supply_ratio = 0.0
	_tick_xfer()
	_poll_core_trunk()
	if trunk_open:
		_trunk_root.update_key()
	# BUG.51：权威油量到达后的高亮倒计时 + 订阅当前骑乘车辆（换车要重连信号）。
	if _fuel_flash > 0.0:
		_fuel_flash = maxf(_fuel_flash - delta, 0.0)
	_bind_fuel_signal()
	# v1：Esc 与 X、点击遮罩同为关闭入口；面板互斥，不会和别的全屏面板抢键。
	if trunk_open and Input.is_action_just_pressed("ui_cancel"):
		close_trunk()
	if trunk_open and _trunk_vehicle != null and is_instance_valid(_trunk_vehicle):
		# 快照 / 本地装卸都可能改 Inventory.cells；用真实格内容签名驱动刷新。
		var sig := trunk_signature(_trunk_vehicle, _player)
		if sig != _display_seq:
			_display_seq = sig
			_refresh_trunk()
	_sync_hint_band()
	_sync_riding_hud()
	_panel.queue_redraw()


## HUD 分支去抖：单帧翻转只记 pending，连续 `frames_needed` 帧同向才提交。
## 返回提交后的状态（仍为旧值表示这次翻转还在确认中）。
static func confirm_ride_state(state: Dictionary, want: bool, frames_needed: int) -> bool:
	var on := bool(state.get("on", false))
	if want == on:
		state["pending"] = false
		state["frames"] = 0
		return on
	if bool(state.get("pending", false)) and bool(state.get("want", false)) == want:
		state["frames"] = int(state.get("frames", 0)) + 1
	else:
		state["pending"] = true
		state["want"] = want
		state["frames"] = 1
	if int(state.get("frames", 0)) >= maxi(frames_needed, 1):
		state["on"] = want
		state["pending"] = false
		state["frames"] = 0
	return bool(state.get("on", false))


## 门禁 / 截图夹具读这一份已提交的 HUD 状态。
func riding_hud_visible() -> bool:
	return _ride_visible


## HUD的flying上下文复用，切换固定翼时替换本载具组，不改全局HUD路由。
static func flight_hints(jet: bool) -> Array[String]:
	if jet:
		return ["W/S 油门保持/制动", "空格 滑跑35m到速后拉杆", "C 推杆下降",
			"A/D 压坡度转弯", "松方向 改平", "E 离机（有受伤风险）"]
	return ["空格 上升", "C 下降", "松开 悬停", "W/S 前飞后退", "A/D 转向",
		"E 下车", "Z 换座", "X 后备箱"]


func _sync_hint_band() -> void:
	if not trunk_open or not is_instance_valid(_trunk_root):
		HintBroker.clear_note(&"vehicle.trunk")
		return
	HintBroker.note(&"vehicle.trunk", _trunk_root.status_text.get_global_rect())


func _on_draw() -> void:
	# 全屏界面接管鼠标时，驾驶与附近车辆提示都让位。
	if UiGuard.mouse_taken():
		HintBroker.clear_note(&"vehicle.panel")
		HintBroker.clear_note(&"vehicle.supply")
		HintBroker.clear_note(&"vehicle.cargo_entry")
		return
	HintBroker.clear_note(&"vehicle.cargo_entry")
	var font := _panel.get_theme_default_font()
	var size := _panel.size
	var px := size.x - HintBroker.S5_W - HintBroker.BAND_GAP
	if not _ride_visible:
		var near: Vehicle = null
		if _player != null and _manager != null and not _manager.vehicles().is_empty():
			near = _manager.nearest_vehicle(_player)
		if near != null:
			var preview_y := RaidHudLayout.weapon_area(size).position.y - 86.0
			_draw_box(px, preview_y, 76.0)
			HintBroker.note(&"vehicle.panel", Rect2(px, preview_y, PANEL_W, 76.0))
			_row(font, px, preview_y + 12.0, _t("VehicleNearPrefix", "附近：") + near.def_name(),
				"", Color(0.9, 0.9, 0.95), -1.0)
			_row(font, px, preview_y + 36.0, _t("VehicleFuel", "油量"), fuel_value(near),
				Color(0.95, 0.72, 0.28),
				clampf(near.fuel / maxf(float(near.def.get("fuel_max", 1.0)), 0.001), 0.0, 1.0))
			if near.has_trunk() and not _prompt.is_empty():
				_draw_cargo_entry(near)
		else:
			HintBroker.clear_note(&"vehicle.panel")
	if _draw_cargo_toast():
		return
	if font != null and _supply_text != "":
		var s := RaidHudLayout.scale_for(size)
		var font_px := RaidHudPaint.font_px(s, 17.0)
		var text_h := ceilf(font.get_height(font_px)) + 5.0
		var text_w := font.get_string_size(_supply_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
		var sy := size.y - PROMPT_Y - 36.0
		var dashboard := _ride_view.dashboard_bounds()
		var edge := RaidHudLayout.margin(size)
		var right := size.x - edge
		if dashboard.has_area():
			# 进度槽底也要位于驾驶快捷提示上方；绘制顺序不同的首帧仍有安全间距。
			sy = minf(sy, dashboard.position.y - maxf(76.0 * s, 55.0))
			var driving_band: Rect2 = HintBroker.notes().get(&"hud.band", Rect2())
			if driving_band.has_area():
				sy = minf(sy, driving_band.position.y - 18.0)
			var details := _ride_view.info_bounds()
			if details.has_area() and sy + 10.0 > details.position.y and sy - text_h - 3.0 < details.end.y:
				right = minf(right, details.position.x - 10.0)
		var w := minf(maxf(text_w + 12.0, 180.0), minf(right - edge, size.x * 0.65))
		var x := clampf((size.x - w) * 0.5, edge, maxf(edge, right - w))
		var text_box := Rect2(x, sy - text_h - 3.0, w, text_h)
		var bar_w := minf(w, 180.0)
		var bar_box := Rect2(text_box.get_center().x - bar_w * 0.5, sy, bar_w, 10.0)
		RaidHudPaint.label(_panel, text_box.grow(-2.0), _supply_text, font_px, HORIZONTAL_ALIGNMENT_CENTER)
		_bar(bar_box.position.x, bar_box.position.y, bar_box.size.x, bar_box.size.y, _supply_ratio, RidingHud.GREEN)
		HintBroker.note(&"vehicle.supply", text_box.merge(bar_box))
	else:
		HintBroker.clear_note(&"vehicle.supply")


func _draw_cargo_entry(near: Vehicle) -> void:
	var camera := get_viewport().get_camera_3d()
	var world := near.global_position + Vector3.UP * 0.6
	if camera == null or camera.is_position_behind(world):
		return
	var point := camera.unproject_position(world)
	var view := _panel.size
	var s := RaidHudLayout.scale_for(view)
	var scale_px := RaidHudPaint.font_px(s, 15.0)
	var width := maxf(206.0 * s, 168.0)
	var box := Rect2(point + Vector2(-width * 0.5, maxf(31.0 * s, 24.0)),
		Vector2(width, maxf(51.0 * s, 39.0)))
	if not Rect2(Vector2.ZERO, view).grow(-8.0).encloses(box):
		return
	for id in [&"hud.prompt", &"vehicle.panel", &"hud.band"]:
		var occupied: Rect2 = HintBroker.notes().get(id, Rect2())
		if occupied.has_area() and box.intersects(occupied):
			return
	var why := VehicleCargo.handle_block(near)
	var key := RaidHudPaint.key_text(&"vehicle_trunk", "")
	var inset := 10.0
	_panel.draw_rect(box, Color(0.057, 0.089, 0.063, 0.94))
	_panel.draw_rect(box, TrunkView.EDGE, false, 1.0)
	if why == "" and key != "":
		var unit := maxf(27.0 * s, 21.0)
		var key_width := maxf(unit, ceilf(RaidHudPaint.font().get_string_size(
			key, HORIZONTAL_ALIGNMENT_LEFT, -1, scale_px - 1).x + 10.0))
		var chip := RaidHudPaint.hint_keycap(_panel, Vector2(box.position.x + 8.0 + key_width,
			box.get_center().y), key, unit, scale_px - 1)
		inset = chip.end.x - box.position.x + 8.0
	var detail := near.def_name() + (" · 已停车" if why == "" else "")
	var height := box.size.y * 0.38
	var text_width := box.size.x - inset - 7.0
	RaidHudPaint.label(_panel, Rect2(box.position + Vector2(inset, 4), Vector2(text_width, height)),
		"打开后备箱" if why == "" else why, scale_px, HORIZONTAL_ALIGNMENT_LEFT,
		InventorySkinX.PAPER if why == "" else TrunkView.AMBER)
	RaidHudPaint.label(_panel, Rect2(box.position + Vector2(inset, height + 4), Vector2(text_width, height)),
		detail, RaidHudPaint.font_px(s, 12.0, 11), HORIZONTAL_ALIGNMENT_LEFT, InventorySkinX.MUTED)
	HintBroker.note(&"vehicle.cargo_entry", box)


func _draw_cargo_toast() -> bool:
	if trunk_open or Time.get_ticks_msec() >= _cargo_toast_until:
		return false
	var view := _panel.size
	var s := RaidHudLayout.scale_for(view)
	var lane := RaidHudLayout.action_lane(view)
	var height := maxf(59.0 * s, 47.0)
	var width := minf(lane.size.x, maxf(480.0 * s, 330.0))
	var box := Rect2((view.x - width) * 0.5, lane.position.y + 6.0, width, height)
	var dash := _ride_view.dashboard_bounds()
	var info := _ride_view.info_bounds()
	for area in [dash, info]:
		if area.has_area() and box.intersects(area):
			box.position.y = area.position.y - height - 8.0
	var entry: Rect2 = HintBroker.notes().get(&"vehicle.cargo_entry", Rect2())
	if entry.has_area() and box.intersects(entry):
		box.position.y = entry.position.y - height - 8.0
	_panel.draw_rect(box, Color(0.057, 0.089, 0.063, 0.96))
	_panel.draw_rect(box, TrunkView.EDGE, false, 1.0)
	_panel.draw_rect(Rect2(box.position + Vector2(9, 7), Vector2(3, height - 14)), _cargo_color)
	var number := ("%d%% · %.1f 秒" % [roundi(_cargo_ratio * 100.0), _cargo_remaining]) if _cargo_ratio >= 0.0 else ""
	var fs := RaidHudPaint.font_px(s, 15.0)
	var row_h := maxf(19.0 * s, 16.0)
	var first := Rect2(box.position + Vector2(19, 4), Vector2(width - 28, row_h))
	RaidHudPaint.label(_panel, first, _cargo_caption, fs, HORIZONTAL_ALIGNMENT_LEFT, _cargo_color)
	RaidHudPaint.label(_panel, first, number, fs, HORIZONTAL_ALIGNMENT_RIGHT, _cargo_color)
	RaidHudPaint.label(_panel, Rect2(first.position + Vector2(0, row_h), first.size),
		_cargo_detail, RaidHudPaint.font_px(s, 12.0, 11), HORIZONTAL_ALIGNMENT_LEFT, InventorySkinX.MUTED)
	if _cargo_ratio >= 0.0:
		RaidHudPaint.bar(_panel, Rect2(box.position.x + 19, box.end.y - 9, width - 28, 4), _cargo_ratio, &"bar_amber")
	HintBroker.note(&"vehicle.supply", box)
	return true


func _sync_riding_hud() -> void:
	var v: Vehicle = null
	if _ride_visible and is_instance_valid(_player) and not UiGuard.mouse_taken():
		v = _player.get_vehicle()
	if not is_instance_valid(v):
		_ride_view.dismiss()
		HintBroker.clear_note(&"vehicle.cluster")
		HintBroker.clear_note(&"vehicle.panel")
		return
	var fuel_kind := "空" if VehicleFuel.is_empty(v) else VehicleFuel.type_name(VehicleFuel.type_of(v))
	var systems: Array[Dictionary] = [
		_hud_row("燃油", fuel_kind, RidingHud.AMBER if v.fuel_type == VehicleFuel.OCTANE else RidingHud.LIGHT_GREEN),
		_hud_row("运行", VehicleFuel.mode_label(VehicleFuel.burn_mode(v))),
	]
	if v.has_hardpoint():
		systems.append(_hud_row(_t("VehicleHardpoint", "车炮"),
			"%d/%d" % [v.hardpoint_ammo(), v.hardpoint_mag_size()],
			RidingHud.AMBER if v.is_gripped() else RidingHud.MUTED))
		if VehicleCargo.has_bay(v):
			systems.append(_hud_row("弹槽", "%d 箱" % VehicleCargo.bay_boxes(v)))
			systems.append(_hud_row("备弹", str(v.hardpoint_reserve())))
		if v.is_gripped():
			systems.append(_hud_row("炮位", "瞄准中", RidingHud.AMBER))
	if v.has_hose():
		systems.append(_hud_row(_t("VehicleHose", "软管"), hose_value(v),
			RidingHud.AMBER if v.hose_connected() else RidingHud.MUTED))
	if VehicleCoreMount.is_mounted(v):
		systems.append(_hud_row(_t("VehicleCore", "核心"), "已在后备箱", RidingHud.AMBER))
	var cr := VehicleCoreMount.ratio(v)
	if cr >= 0.0:
		systems.append(_hud_row(_t("VehicleCoreMove", "搬运"), "%d%%" % int(cr * 100.0), RidingHud.AMBER, cr))
	var seat := v.seat_of(_player)
	_ride_view.present(v, seat, _fuel_flash > 0.0, systems, _flight_readings(v, seat))
	HintBroker.note(&"vehicle.panel", _ride_view.info_bounds())
	HintBroker.note(&"vehicle.cluster", _ride_view.dashboard_bounds())


func _flight_readings(v: Vehicle, seat: int) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if not v.is_aircraft():
		return rows
	rows.append(_hud_row(_t("VehicleAlt", "高度"), "%.0f m" % v.altitude()))
	rows.append(_hud_row("阶段", _flight_phase_text(v)))
	rows.append(_hud_row(_t("VehicleVario", "升降"), "%+.1f m/s" % v.climb_rate()))
	var throttle := VehicleFlightX.throttle_now(v)
	if throttle >= 0.0:
		rows.append(_hud_row("油门", "%d%%" % roundi(throttle * 100.0), RidingHud.LIGHT_GREEN))
		if VehicleFlightX.stalled_now(v):
			rows.append(_hud_row("警报", "失速！", RidingHud.RED))
	rows.append(_hud_row(_t("VehiclePax", "乘客"), "%d/%d" % [
		maxi(v.rider_count() - 1, 0), v.seat_count() - 1]))
	rows.append(_hud_row(_t("VehicleCargo", "货舱"), "%d/%d 箱" % [
		LogiVehicleBridgeX.crate_count(v), LogiVehicleBridgeX.crate_cap(v)]))
	# can_land 只提供落点建议，驾驶层的真实按键行为保持不变。
	var land := v.can_land()
	if v.flight_grounded():
		rows.append(_hud_row(_t("VehicleLand", "落地"), _t("VehicleGrounded", "已接地")))
	elif bool(land.get("ok", false)):
		rows.append(_hud_row(_t("VehicleLand", "落地"), "可落地", RidingHud.LIGHT_GREEN))
	else:
		rows.append(_hud_row("落点不宜", str(land.get("why", "")), RidingHud.AMBER))
	var wounded := VehicleMedevac.patient_count(v)
	if wounded > 0:
		rows.append(_hud_row(_t("VehicleWounded", "伤员"), "%d 人" % wounded, RidingHud.AMBER))
	if seat > 0:
		rows.append(_hud_row("离机", "空中禁止" if v.is_airborne() else "接地可离机"))
		rows.append(_hud_row("开火", "禁火"))
	return rows


func _hud_row(key: String, value: String, color: Color = RidingHud.MUTED, ratio := -1.0) -> Dictionary:
	var row := {"key": key, "value": value, "color": color}
	if ratio >= 0.0:
		row["ratio"] = ratio
	return row


func _draw_box(x: float, top: float, height: float) -> void:
	var sb := DuckovSkin.style(&"panel")
	if sb != null:
		sb.draw(_panel.get_canvas_item(), Rect2(x, top, PANEL_W, height))
	else:
		_panel.draw_rect(Rect2(x, top, PANEL_W, height), Color(0.05, 0.06, 0.09, 0.55))


## 小进度条（油量 / 耐久）：槽用九宫格，填充仍是各行的语义色。
func _bar(x: float, y: float, w: float, h: float, ratio: float, color: Color) -> void:
	var sb := DuckovSkin.style(&"bar")
	if sb != null:
		sb.draw(_panel.get_canvas_item(), Rect2(x, y, w, h))
	else:
		_panel.draw_rect(Rect2(x, y, w, h), Color(0.0, 0.0, 0.0, 0.45))
	_panel.draw_rect(Rect2(x, y, w * clampf(ratio, 0.0, 1.0), h), color)


func _row(font: Font, x: float, y: float, key: String, value: String, color: Color, ratio: float) -> void:
	if font != null:
		_panel.draw_string(font, Vector2(x + 12.0, y + 13.0), key,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.78, 0.80, 0.85))
		if value != "":
			_panel.draw_string(font, Vector2(x + BAR_X, y + 13.0), value,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.92, 0.94, 0.98))
	if ratio < 0.0:
		return
	_bar(x + BAR_X, y + 17.0, BAR_W, BAR_H * 0.55, ratio, color)


# ---------------------------------------------------------------- V-42 HUD 重做的 helpers

## 文案走本地化表（Loc 是全项目唯一读入口）；键没有就回退中文兜底
func _t(key: String, fallback: String) -> String:
	return Loc.t(key, fallback)


## V-42 ｜ 油量行：「 96 / 140 普通燃油」；见底显示"空"（之后什么油都能加）
static func fuel_value(v: Vehicle) -> String:
	var kind := "空" if VehicleFuel.is_empty(v) else VehicleFuel.type_name(VehicleFuel.type_of(v))
	return "%4.0f / %.0f %s" % [v.fuel, float(v.def.get("fuel_max", 1.0)), kind]


## BUG.51 ｜ HUD 专用：在原有读数后标出当前油耗档位口径。
## `fuel_value()` 保持字面不变（`vehicle_logistics_test` 的文案断言不受影响）。
static func fuel_row_value(v: Vehicle) -> String:
	return "%s · %s" % [fuel_value(v), VehicleFuel.mode_label(VehicleFuel.burn_mode(v))]


## 骑乘车辆会换，订阅也要跟着换；断开时先判有效，避免残骸节点已释放。
func _bind_fuel_signal() -> void:
	if _player == null or not _player.has_method("get_vehicle"):
		return
	var v := _player.call("get_vehicle") as Vehicle
	if v == _fuel_bound:
		return
	if _fuel_bound != null and is_instance_valid(_fuel_bound) \
			and _fuel_bound.is_connected("fuel_changed", _on_fuel_changed):
		_fuel_bound.disconnect("fuel_changed", _on_fuel_changed)
	_fuel_bound = v
	if v != null and v.has_signal("fuel_changed") \
			and not v.is_connected("fuel_changed", _on_fuel_changed):
		v.connect("fuel_changed", _on_fuel_changed)


func _on_fuel_changed(_v: Vehicle, _fuel: float, _mode: String, _seq: int) -> void:
	_fuel_flash = 0.6
	if _panel != null:
		_panel.queue_redraw()


## V-36 ｜ 软管行：「→ 皮卡」/「未连接」/ 刚断开时是断开原因
static func hose_value(v: Vehicle) -> String:
	var tgt := v.hose_target()
	if tgt != null:
		return "→ %s" % VehicleHose.name_of(tgt)
	var why := v.hose_note()
	return why if why != "" else "未连接"


## V-42 ｜ 车炮行：「弹仓 / 容量 + 专属弹槽备弹」（没有弹槽的档位不显示备弹）
static func ammo_value(v: Vehicle) -> String:
	var s := "%d/%d" % [v.hardpoint_ammo(), v.hardpoint_mag_size()]
	if VehicleCargo.has_bay(v):
		s += " 槽%d 备%d" % [VehicleCargo.bay_boxes(v), v.hardpoint_reserve()]
	return s


## V-60 ｜ 飞行阶段的中文短标签（HUD 一行放得下的那种）
func _flight_phase_text(v: Vehicle) -> String:
	match v.flight_phase():
		"takeoff": return _t("FlightTakeoff", "起飞准备")
		"climb": return _t("FlightClimb", "爬升")
		"cruise": return _t("FlightCruise", "巡航")
		"descend": return _t("FlightDescend", "下降")
		"touchdown": return _t("FlightTouchdown", "接地中")
	return _t("FlightGrounded", "接地")


# ---------------------------------------------------------------- 后备箱

func is_trunk_open() -> bool:
	return trunk_open


func open_trunk(v: Vehicle) -> void:
	if v == null or not v.has_trunk():
		return
	_trunk_vehicle = v
	if _trunk_root == null:
		_build_trunk()
	trunk_open = true
	_trunk_root.show()
	_trunk_root.scroll.scroll_vertical = 0
	_fit_trunk_panel()
	_trunk_root.inspect("物品一览", "将鼠标移到物品上查看装卸去向", "")
	if _cargo_status_vehicle == v and Time.get_ticks_msec() < _cargo_toast_until:
		_apply_cargo_status()
	else:
		_trunk_root.present_status("可装卸", "点击占用格，整堆在背包与车辆之间转移",
			-1.0, 0.0, InventorySkinX.MUTED)
	_refresh_trunk()


func close_trunk() -> void:
	trunk_open = false
	_trunk_vehicle = null
	if is_instance_valid(_trunk_root):
		_trunk_root.hide()
	HintBroker.clear_note(&"vehicle.trunk")


func _build_trunk() -> void:
	_trunk_root = TrunkView.new()
	add_child(_trunk_root)
	_trunk_root.build(close_trunk, _on_core_trunk_pressed)
	_trunk_panel = _trunk_root.panel
	_trunk_grid_renderer = GridRenderer.attach(_trunk_root)
	_trunk_grid_renderer.apply_panel_skin(InventorySkinX.art("slot_empty"),
		InventorySkinX.quality_textures(), TrunkView.AMBER, true)
	var viewport := get_viewport()
	if not viewport.size_changed.is_connected(_fit_trunk_panel):
		viewport.size_changed.connect(_fit_trunk_panel)


func _fit_trunk_panel() -> void:
	if not is_instance_valid(_trunk_root):
		return
	var viewport_size := get_viewport().get_visible_rect().size
	_trunk_root.fit(viewport_size)
	if is_instance_valid(_trunk_vehicle) and _player != null:
		var pack := VehicleItems.pack_of(_player)
		var trunk := _trunk_vehicle.trunk()
		var bay := _trunk_vehicle.ammo_bay()
		if pack != null and trunk != null:
			var px := _trunk_root.cell_size(viewport_size, pack.columns,
				maxi(trunk.columns, bay.columns if bay != null else 0))
			for binding in _trunk_bindings:
				for button: Button in binding["buttons"]:
					if is_instance_valid(button):
						button.custom_minimum_size = Vector2(px, px)


## 装卸中和结果共用视图；关面板后同一份文案接进驾驶 HUD。
func _set_trunk_status(text: String, ratio := -1.0, warn := false) -> void:
	if is_instance_valid(_trunk_vehicle):
		_cargo_status_vehicle = _trunk_vehicle
	_show_cargo_status("操作未完成" if warn else "操作结果", text, ratio, 0.0,
		TrunkView.RED if warn else TrunkView.GREEN)


func _show_cargo_status(title: String, detail: String, ratio: float,
		remaining: float, tint: Color) -> void:
	_cargo_caption = title
	_cargo_detail = detail
	_cargo_ratio = ratio
	_cargo_remaining = remaining
	_cargo_color = tint
	_cargo_toast_until = Time.get_ticks_msec() + (3500 if ratio < 0.0 else 1800)
	_apply_cargo_status()


func _apply_cargo_status() -> void:
	if not is_instance_valid(_trunk_root):
		return
	if _trunk_vehicle != _cargo_status_vehicle:
		return
	_trunk_root.present_status(_cargo_caption, _cargo_detail, _cargo_ratio,
		_cargo_remaining, _cargo_color)


func _refresh_trunk() -> void:
	if not is_instance_valid(_trunk_vehicle) or _player == null or _trunk_root == null:
		return
	var pack := VehicleItems.pack_of(_player)
	var v := _trunk_vehicle
	var trunk := v.trunk()
	var bay := v.ammo_bay()
	if pack == null or trunk == null:
		return
	_trunk_root.present_vehicle(v.def_name(), VehicleCargo.load_ratio(v),
		LogiVehicleBridgeX.crate_count(v), LogiVehicleBridgeX.crate_cap(v),
		VehicleCargo.handle_block(v) == "")
	_trunk_grid_renderer.clear_groups()
	_trunk_bindings.clear()
	for col in [_trunk_root.pack_col, _trunk_root.trunk_col, _trunk_root.bay_col]:
		for child in col.get_children():
			col.remove_child(child)
			child.queue_free()
	var px := _trunk_root.cell_size(get_viewport().get_visible_rect().size, pack.columns,
		maxi(trunk.columns, bay.columns if bay != null else 0))
	_fill(_trunk_root.pack_col, pack, ROW_PREFIX_PLAYER, px)
	_fill(_trunk_root.trunk_col, trunk, ROW_PREFIX_TRUNK, px)
	_trunk_root.present_section(ROW_PREFIX_PLAYER, pack.used_area(), pack.cells.size())
	_trunk_root.present_section(ROW_PREFIX_TRUNK, trunk.used_area(), trunk.cells.size())
	if bay != null:
		_fill(_trunk_root.bay_col, bay, ROW_PREFIX_BAY, px)
		_trunk_root.present_section(ROW_PREFIX_BAY, bay.used_area(), bay.cells.size(), v.hardpoint_reserve())
	else:
		_trunk_root.present_section(ROW_PREFIX_BAY, 0, 0)
	_display_seq = trunk_signature(v, _player)
	_refresh_core_slot()
	_highlight_cargo()


func _refresh_core_slot() -> void:
	if not is_instance_valid(_trunk_root) or not is_instance_valid(_trunk_vehicle):
		return
	var v := _trunk_vehicle
	var stored := VehicleCoreCargoX.is_stowed(v)
	var pack := VehicleItems.pack_of(_player)
	var carries := pack != null and pack.count_of_id(CoreLocatorX.CORE_ID) > 0
	var label := "已装车 · 占用 2×2" if stored else ("未入箱 · 已携带" if carries else "未入箱 · 未携带")
	_trunk_root.core_text.text = "%s / 货舱剩 %d 格" % [label, v.trunk().cells.size() - v.trunk().used_area()]
	_trunk_root.core_button.text = VehicleCoreCargoX.button_text(v)


## CoreTrunkBar / CoreTrunkButton 的请求与回执仍使用既有核心意图。
func _on_core_trunk_pressed() -> void:
	if not is_instance_valid(_trunk_vehicle) or _player == null:
		return
	if is_instance_valid(_cargo_vehicle) or _core_wait_until > 0:
		return
	var load_core := not VehicleCoreCargoX.is_stowed(_trunk_vehicle)
	var why := VehicleCoreCargoX.request(_trunk_vehicle, _player, load_core)
	if why != "":
		_set_trunk_status(why, -1.0, true)
		return
	_core_wait_until = Time.get_ticks_msec() + 8000
	_cargo_status_vehicle = _trunk_vehicle
	_show_cargo_status("等待服务器确认", "正在申请放入能量核心" if load_core else "正在申请取出能量核心",
		-1.0, 0.0, TrunkView.AMBER)


func _poll_core_trunk() -> void:
	var r := VehicleCoreCargoX.take_result(_core_trunk_result_seq)
	if not r.is_empty():
		_core_trunk_result_seq = int(r.get("seq", 0))
		if _core_wait_until == 0:
			return
		_core_wait_until = 0
		var ok := bool(r.get("ok", false))
		var text := str(r.get("why", ""))
		_set_trunk_status(text, -1.0, not ok)
		if trunk_open:
			_refresh_trunk()
	elif _core_wait_until > 0 and Time.get_ticks_msec() >= _core_wait_until:
		_core_wait_until = 0
		_set_trunk_status("未收到核心操作回执，请重新查看车内状态", -1.0, true)


## 三处读数 + 每格内容一起做签名；同一个数字但换了物品也能触发刷新。
static func trunk_signature(v: Vehicle, player: Node) -> int:
	if not is_instance_valid(v) or v.trunk() == null:
		return 0
	var text := "%d|%d|%d|%d|%d" % [v.trunk().used_count(),
		VehicleCargo.bay_boxes(v), int(v._hp_ammo), int(v._hp_loose),
		int(v._hp_mag)]
	for inv in [VehicleItems.pack_of(player), v.trunk(), v.ammo_bay()]:
		if inv == null:
			text += "|null"
			continue
		text += "|cols:%d" % inv.columns
		for i in inv.cells.size():
			var s := inv.cells[i] as ItemStack
			text += "|%d:%s:%d:%d:%d" % [i,
				"" if s == null or s.is_empty() or s.data == null else s.data.id,
				0 if s == null or s.is_empty() else s.count,
				int(inv.is_locked(i)), int(inv.is_rotated(i))]
	return text.hash()


func _on_vehicle_snapshot(vehicle_name: String, _seq: int) -> void:
	if trunk_open and is_instance_valid(_trunk_vehicle) and str(_trunk_vehicle.name) == vehicle_name \
			and trunk_signature(_trunk_vehicle, _player) != _display_seq:
		_refresh_trunk()


func _fill(col: VBoxContainer, inv: Inventory, tag: String, px: float) -> void:
	var grid := GridContainer.new()
	grid.name = "TrunkGrid_%s" % tag
	grid.columns = maxi(inv.columns, 1)
	grid.add_theme_constant_override("h_separation", 0)
	grid.add_theme_constant_override("v_separation", 0)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_child(grid)
	var buttons: Array[Button] = []
	var empty := StyleBoxEmpty.new()
	for i in inv.cells.size():
		var anchor := inv.anchor_of(i)
		var stack := inv.get_stack(anchor)
		var b := Button.new()
		b.custom_minimum_size = Vector2(px, px)
		b.clip_contents = true
		for style in ["normal", "hover", "pressed", "disabled", "focus", "hover_pressed"]:
			b.add_theme_stylebox_override(style, empty)
		b.disabled = stack == null or stack.is_empty() or stack.data == null \
			or stack.data.id == CoreLocatorX.CORE_ID
		var coordinate := _cell_code(tag, i)
		if stack != null and not stack.is_empty() and stack.data != null:
			b.tooltip_text = "%s · %s" % [_cell_code(tag, anchor), item_display_name(stack.data)]
			if inv.is_locked(anchor):
				b.tooltip_text += "\n" + LOCK_TOOLTIP
			b.mouse_entered.connect(_inspect_cargo.bind(inv, anchor, tag))
			b.focus_entered.connect(_inspect_cargo.bind(inv, anchor, tag))
			if not b.disabled:
				if tag == ROW_PREFIX_PLAYER:
					b.pressed.connect(_move_player_to_trunk.bind(anchor))
				else:
					b.pressed.connect(_move_from_section.bind(anchor, tag))
		else:
			b.tooltip_text = coordinate + " · 空格"
		b.accessibility_name = b.tooltip_text
		grid.add_child(b)
		buttons.append(b)
	_trunk_bindings.append({"buttons": buttons})
	var id := "trunk_" + tag
	_trunk_grid_renderer.bind_inventory(id, grid, buttons, inv)
	_trunk_grid_renderer.set_index_prefix(id, tag)
	_trunk_grid_renderer.clip_group(id, _trunk_root.scroll)


func _inspect_cargo(inv: Inventory, index: int, tag: String) -> void:
	var stack := inv.get_stack(index)
	if not is_instance_valid(_trunk_vehicle) or stack == null or stack.is_empty():
		return
	var dest := ROW_PREFIX_PLAYER
	if tag == ROW_PREFIX_PLAYER:
		dest = _cargo_tag(_trunk_vehicle, VehicleCargo.dest_for(_trunk_vehicle, stack.data))
	var route := "%s → %s · %s" % [_cell_code(tag, index), dest, _cargo_zone(dest)]
	if stack.data.id == CoreLocatorX.CORE_ID:
		route = "使用下方核心操作 · 占用 2×2"
	_trunk_root.inspect(item_display_name(stack.data) + (" ×%d" % stack.count if stack.count > 1 else ""),
		stack.data.description, route)


static func _cell_code(tag: String, index: int) -> String:
	return "%s%02d" % [tag, index + 1]


static func _cargo_zone(tag: String) -> String:
	match tag:
		ROW_PREFIX_TRUNK: return "通用货舱"
		ROW_PREFIX_BAY: return "专属弹槽"
		_: return "随身背包"


static func _cargo_tag(v: Vehicle, inv: Inventory) -> String:
	if inv == v.trunk():
		return ROW_PREFIX_TRUNK
	if inv != null and inv == v.ammo_bay():
		return ROW_PREFIX_BAY
	return ROW_PREFIX_PLAYER


## V-32 ｜ 搬运不再是"点一下就过去"：每次起一条 1.5s 装卸读条（停车才行、受击打断），
## 读条走完才真的搬（`VehicleCargo`）。弹药箱装车优先进专属弹槽。
func _move_player_to_trunk(index: int) -> void:
	if _trunk_vehicle == null or _player == null:
		return
	var inv := VehicleItems.pack_of(_player)
	var s := inv.get_stack(index)
	if s == null or s.is_empty():
		return
	var kind := LogiItemsV2.kind_for_item_id(s.data.id)
	if kind != "":
		var cs := maxi(LogiMats.crate_size(kind), 1)
		var boxes := s.count if LogiMats.is_supply(kind) else 1
		if not LogiVehicleBridgeX.can_load(_trunk_vehicle, kind, boxes * cs):
			_set_trunk_status("后勤箱超出容量或此车不收这类物资", -1.0, true)
			return
	_begin_xfer(inv, index, VehicleCargo.dest_for(_trunk_vehicle, s.data))


func _move_trunk_to_player(index: int, src: Inventory = null) -> void:
	if _trunk_vehicle == null or _player == null:
		return
	_begin_xfer(src if src != null else _trunk_vehicle.trunk(), index, VehicleItems.pack_of(_player))


func _move_from_section(index: int, tag: String) -> void:
	if not is_instance_valid(_trunk_vehicle):
		return
	var src := _trunk_vehicle.ammo_bay() if tag == ROW_PREFIX_BAY else _trunk_vehicle.trunk()
	if src != null:
		_move_trunk_to_player(index, src)


func _begin_xfer(src: Inventory, index: int, dst: Inventory) -> void:
	if is_instance_valid(_cargo_vehicle) or _core_wait_until > 0:
		return
	var v := _trunk_vehicle
	var why := VehicleCargo.request_transfer(v, _player, src, index, dst)
	if why != "":
		_set_trunk_status(why, -1.0, true)
		return
	_cargo_vehicle = v
	_cargo_status_vehicle = v
	_cargo_src = _cargo_tag(v, src)
	_cargo_index = index
	_cargo_dest = _cargo_tag(v, dst)
	_highlight_cargo()
	if VehicleCargo.is_authority(v):
		_cargo_request = -1
		_show_cargo_status("装卸中", _cargo_route(), VehicleCargo.progress(v),
			float(v._xfer.get("t", 0.0)), TrunkView.AMBER)
	else:
		var service := VehicleCargo._net_service(v)
		_cargo_request = int(service.call("vehicle_transfer_request_id")) if service != null \
			and service.has_method("vehicle_transfer_request_id") else 0
		_cargo_wait_until = Time.get_ticks_msec() + 8000
		_show_cargo_status("等待服务器确认", _cargo_route(), -1.0, 0.0, TrunkView.AMBER)


func _cargo_route() -> String:
	return "%s → %s %s" % [_cell_code(_cargo_src, _cargo_index), _cargo_dest, _cargo_zone(_cargo_dest)]


func _highlight_cargo() -> void:
	if not is_instance_valid(_trunk_root):
		return
	var active := is_instance_valid(_cargo_vehicle) and _cargo_vehicle == _trunk_vehicle
	_trunk_root.show_destination(_cargo_dest if active else "")
	for lane in [ROW_PREFIX_PLAYER, ROW_PREFIX_TRUNK, ROW_PREFIX_BAY]:
		_trunk_grid_renderer.select_cell("trunk_" + lane, _cargo_index if active and _cargo_src == lane else -1)


func _finish_cargo(title: String, text: String, ok: bool) -> void:
	_cargo_index = -1
	_cargo_vehicle = null
	_cargo_request = -1
	_cargo_wait_until = 0
	_highlight_cargo()
	_show_cargo_status(title, text, -1.0, 0.0, TrunkView.GREEN if ok else TrunkView.RED)


func _on_cargo_feedback(vehicle_name: String, update: Dictionary) -> void:
	if not is_instance_valid(_cargo_vehicle) or str(_cargo_vehicle.name) != vehicle_name \
			or _cargo_request != int(update.get("request", -2)):
		return
	var phase := str(update.get("phase", ""))
	if phase == "progress":
		_cargo_dest = str(update.get("destination", _cargo_dest))
		_cargo_wait_until = Time.get_ticks_msec() + 8000
		_highlight_cargo()
		_show_cargo_status("装卸中", _cargo_route(), float(update.get("ratio", 0.0)),
			float(update.get("remaining", 0.0)), TrunkView.AMBER)
	elif phase == "success":
		_cargo_dest = str(update.get("destination", _cargo_dest))
		_finish_cargo("装卸完成", _cargo_route() + " · " + str(update.get("text", "")), true)
	elif phase == "rejected" or phase == "interrupted":
		_finish_cargo("装卸中断" if phase == "interrupted" else "装卸未开始",
			str(update.get("text", "装卸未完成")), false)


func _tick_xfer() -> void:
	var open_vehicle := _trunk_vehicle
	if trunk_open:
		var why := VehicleCargo.handle_block(open_vehicle if is_instance_valid(open_vehicle) else null)
		if why != "":
			if not is_instance_valid(_cargo_vehicle) or _cargo_vehicle != open_vehicle:
				_cargo_status_vehicle = open_vehicle
				_show_cargo_status("后备箱已关闭", why, -1.0, 0.0, TrunkView.RED)
			close_trunk()
	if not is_instance_valid(_cargo_vehicle):
		if _cargo_index >= 0:
			_cargo_index = -1
			_finish_cargo("装卸中断", "载具已不可用", false)
		return
	if _cargo_request >= 0:
		if Time.get_ticks_msec() >= _cargo_wait_until:
			_finish_cargo("未收到装卸结果", "请再次打开后备箱查看车辆和背包", false)
		else:
			_cargo_toast_until = Time.get_ticks_msec() + 1800
		return
	var v := _cargo_vehicle
	if VehicleCargo.busy(v) and v._xfer.get("who") == _player:
		_show_cargo_status("装卸中", _cargo_route(), VehicleCargo.progress(v),
			maxf(float(v._xfer.get("t", 0.0)), 0.0), TrunkView.AMBER)
	else:
		var note := str(v._xfer_note)
		var ok := note == "装卸完成" or (note.begins_with("放不下，搬了 ") and note != "放不下，搬了 0 件")
		var title := "装卸完成" if ok else "装卸中断"
		_finish_cargo(title, _cargo_route() + " · " + note, ok)
		if trunk_open:
			_refresh_trunk()
