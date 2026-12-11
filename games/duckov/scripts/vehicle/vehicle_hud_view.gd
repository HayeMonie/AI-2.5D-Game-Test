extends Control
## 客户端载具仪表与车况展示。所有读数来自现有 Vehicle；此层只有折叠与滚动状态。

const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")

const ART := {
	&"panel": preload("res://games/duckov/art/ui/vehicle_hud/info_panel.png"),
	&"collapsed": preload("res://games/duckov/art/ui/vehicle_hud/info_collapsed.png"),
	&"title": preload("res://games/duckov/art/ui/vehicle_hud/info_title.png"),
	&"card": preload("res://games/duckov/art/ui/vehicle_hud/info_card.png"),
	&"section": preload("res://games/duckov/art/ui/vehicle_hud/section_frame.png"),
	&"section_title": preload("res://games/duckov/art/ui/vehicle_hud/section_title.png"),
	&"dashboard": preload("res://games/duckov/art/ui/vehicle_hud/dashboard.png"),
	&"trim": preload("res://games/duckov/art/ui/vehicle_hud/dashboard_trim.png"),
	&"needle": preload("res://games/duckov/art/ui/vehicle_hud/gauge_needle.png"),
	&"silhouette": preload("res://games/duckov/art/ui/vehicle_hud/car_schematic.png"),
	&"car_ok": preload("res://games/duckov/art/ui/vehicle_hud/car_ok.png"),
	&"car_warn": preload("res://games/duckov/art/ui/vehicle_hud/car_warn.png"),
	&"car_bad": preload("res://games/duckov/art/ui/vehicle_hud/car_critical.png"),
	&"fuel_ok": preload("res://games/duckov/art/ui/vehicle_hud/fuel_ok.png"),
	&"fuel_warn": preload("res://games/duckov/art/ui/vehicle_hud/fuel_warn.png"),
	&"fuel_bad": preload("res://games/duckov/art/ui/vehicle_hud/fuel_critical.png"),
}
const GREEN := Color("#55fa24")
const LIGHT_GREEN := Color("#aade8d")
const AMBER := Color("#ffbb4c")
const RED := Color("#ff6650")
const MUTED := Color("#c8d1c8")
const SECTION_H := 30.0
const ROW_H := 25.0
const SEAT_NAMES := {
	"driver": "驾驶", "gunner": "炮手", "engineer": "工程师",
	"passenger": "乘员", "commander": "车长",
}
const PART_NAMES := {
	"hull": "车体", "engine": "引擎", "fuel_tank": "油箱", "armor": "装甲",
	"tire": "轮胎", "wheel_fl": "左前轮", "wheel_fr": "右前轮",
	"wheel_rl": "左后轮", "wheel_rr": "右后轮", "weapon_mount": "挂点",
	"rotor": "主旋翼", "tail_rotor": "尾桨", "wing": "机翼", "tail": "尾翼",
}
const AIR_PART_NAMES := {"hull": "机身", "engine": "发动机"}

var _vehicle
var _local_seat := -1
var _fuel_flash := false
var _systems: Array[Dictionary] = []
var _air: Array[Dictionary] = []
var _s := 1.0
var _ds := 1.0
var _info := Rect2()
var _dashboard := Rect2()
var _info_header := Rect2()
var _dash_header := Rect2()
var _details_rect := Rect2()
var _details_height := 0.0
var _scroll := 0.0
var _info_open := true
var _dash_open := true
var _info_toggle: Control
var _dash_toggle: Control
var _clip: Control
var _details: Control


func _ready() -> void:
	name = "RidingVehicleHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clip = Control.new()
	_clip.name = "VehicleDetailsScroll"
	_clip.clip_contents = true
	_clip.mouse_force_pass_scroll_events = false
	_clip.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	_clip.gui_input.connect(_detail_input)
	add_child(_clip)
	_details = Control.new()
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.draw.connect(_draw_details)
	_clip.add_child(_details)
	_info_toggle = _make_toggle("VehicleInfoToggle", "展开或收起车辆信息", _toggle_info)
	_dash_toggle = _make_toggle("VehicleDashboardToggle", "展开或收起车载仪表", _toggle_dashboard)
	hide()


func present(vehicle, local_seat: int, flash: bool, systems: Array[Dictionary],
		air: Array[Dictionary]) -> void:
	if _vehicle != vehicle:
		_scroll = 0.0
	_vehicle = vehicle
	_local_seat = local_seat
	_fuel_flash = flash
	_systems = systems
	_air = air
	show()
	_layout()


func dismiss() -> void:
	hide()
	_vehicle = null
	_info = Rect2()
	_dashboard = Rect2()
	_info_header = Rect2()
	_dash_header = Rect2()


func info_bounds() -> Rect2:
	return _info.merge(_info_header) if visible else Rect2()


func dashboard_bounds() -> Rect2:
	return _dashboard.merge(_dash_header) if visible and _dash_open else _dash_header


func _make_toggle(node_name: String, tip: String, action: Callable) -> Control:
	var touch := Button.new()
	touch.name = node_name
	touch.tooltip_text = tip
	touch.focus_mode = Control.FOCUS_NONE
	touch.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		touch.add_theme_stylebox_override(state, empty)
	# 松开左键后再移走热区，炮手按着折叠键时不会把同一次左键交回场景。
	touch.pressed.connect(action)
	add_child(touch)
	return touch


func _toggle_info() -> void:
	_info_open = not _info_open
	_layout()


func _toggle_dashboard() -> void:
	_dash_open = not _dash_open
	_layout()


func _layout() -> void:
	var view := size
	_s = Layout.scale_for(view)
	var edge := Layout.margin(view)
	var panel_size := Vector2(670.0, 479.0 if _info_open else 52.0) * _s
	_info = Rect2(view - panel_size - Vector2(edge, edge), panel_size)
	_info_header = _inside(_info, Rect2(20, 12 if _info_open else 7, 630, 39), _s)
	_info_toggle.position = _info_header.position
	_info_toggle.size = _info_header.size
	# 同一水平线上的仪表和车况在 4:3 下也不碰在一起。
	var space := (_info.position.x - view.x * 0.5 - 8.0 * _s) * 2.0
	_ds = minf(_s, maxf(space / 476.0, 0.34))
	var dash_size := Vector2(476.0, 127.0) * _ds
	_dashboard = Rect2(Vector2((view.x - dash_size.x) * 0.5, view.y - dash_size.y), dash_size)
	var dash_y := _dashboard.position.y - maxf(24.0 * _ds, 20.0) if _dash_open else view.y - maxf(30.0 * _ds, 24.0)
	var caption_w := 222.0 if _vehicle.is_burning() else 135.0
	var dash_header_size := Vector2(maxf(caption_w * _ds, 109.0), maxf(23.0 * _ds, 20.0))
	_dash_header = Rect2(Vector2((view.x - dash_header_size.x) * 0.5, dash_y), dash_header_size)
	_dash_toggle.position = _dash_header.position
	_dash_toggle.size = _dash_header.size
	_details_rect = _inside(_info, Rect2(304, 230, 341, 222), _s)
	_clip.visible = _info_open
	_clip.position = _details_rect.position
	_clip.size = _details_rect.size
	_details.size = _details_rect.size
	queue_redraw()
	_details.queue_redraw()


func _detail_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			_scroll -= ROW_H * 2.0 * _s
		MOUSE_BUTTON_WHEEL_DOWN:
			_scroll += ROW_H * 2.0 * _s
		_:
			return
	_scroll = clampf(_scroll, 0.0, maxf(_details_height - _details_rect.size.y, 0.0))
	_clip.accept_event()
	queue_redraw()
	_details.queue_redraw()


func _draw() -> void:
	if not is_instance_valid(_vehicle) or not _info.has_area():
		return
	_draw_info()
	_draw_dashboard()


func _draw_info() -> void:
	_sprite(self, &"panel" if _info_open else &"collapsed", _info)
	_sprite(self, &"title", _info_header)
	var air: bool = _vehicle.is_aircraft()
	Paint.label(self, _info_header, "飞行器信息" if air else "车辆信息", Paint.font_px(_s, 23.0, 13),
		HORIZONTAL_ALIGNMENT_CENTER, GREEN)
	_arrow(_info_header.get_center() + Vector2(_info_header.size.x * 0.5 - 15.0 * _s, 0.0), _s, _info_open)
	if not _info_open:
		return
	var illustration := _inside(_info, Rect2(48, 94, 216, 326), _s)
	var kind: String = _vehicle.def_id
	var hp := _hp_ratio()
	_draw_schematic(illustration, kind, air, hp)
	var card := _inside(_info, Rect2(304, 84, 341, 135), _s)
	_sprite(self, &"card", card)
	var fs := Paint.font_px(_s, 16.0, 11)
	var name_caption: String = _vehicle.def_name()
	Paint.label(self, _inside(card, Rect2(9, 12, 322, 35), _s), name_caption,
		Paint.font_px(_s, 20.0, 12), HORIZONTAL_ALIGNMENT_CENTER, GREEN)
	var kind_text := "地面载具"
	if air:
		kind_text = "固定翼" if bool(_vehicle.def.get("fixed_wing", false)) else "旋翼机"
	var condition_label := "总体状况" if _s >= 0.72 else "车况"
	var cols: Array[String] = [
		"类型 %s" % kind_text, "席位 %d/%d" % [_vehicle.rider_count(), _vehicle.seat_count()],
		"%s %.1f%%" % [condition_label, hp * 100.0],
		"耐久 %.0f/%.0f" % [_vehicle.hp, float(_vehicle.def.get("hp_max", 1.0))],
	]
	for i in cols.size():
		var rect := _inside(card, Rect2(17 + (i % 2) * 161, 58 + floorf(i * 0.5) * 23.0, 149, 24), _s)
		Paint.label(self, rect, cols[i], fs, HORIZONTAL_ALIGNMENT_LEFT,
			_status_ink(hp) if i == 2 else Paint.TEXT)
	if _vehicle.is_burning():
		var burning := _inside(_info, Rect2(37, 422, 238, 26), _s)
		draw_rect(burning, Color(0.20, 0.036, 0.019, 0.90))
		Paint.label(self, burning, "油箱起火，快弃车  %ds" % ceili(_vehicle.fuse_left()),
			fs, HORIZONTAL_ALIGNMENT_CENTER, RED)
	_draw_scroll_track()


func _draw_scroll_track() -> void:
	if _details_height <= _details_rect.size.y:
		return
	var h := _details_rect.size.y
	var width := maxf(2.0 * _s, 1.0)
	var x := _details_rect.end.x + 7.0 * _s
	var thumb := maxf(h * h / _details_height, 15.0)
	var y := _details_rect.position.y
	draw_rect(Rect2(x, y, width, h), Color(0.80, 0.88, 0.80, 0.26))
	var fraction := clampf(_scroll / maxf(_details_height - h, 1.0), 0.0, 1.0)
	draw_rect(Rect2(x, y + (h - thumb) * fraction, width, thumb), Color(0.83, 0.90, 0.82))


func _draw_details() -> void:
	if not _info_open or not is_instance_valid(_vehicle) or not _details_rect.has_area():
		return
	var chassis: Array[Dictionary] = []
	var running_gear: Array[Dictionary] = []
	var seats: Array[Dictionary] = []
	var air: bool = _vehicle.is_aircraft()
	for part in _vehicle.parts:
		var key := str(part)
		if key == "tire" and _vehicle.parts.has("wheel_fl"):
			continue
		var label := str(PART_NAMES.get(key, key))
		if air:
			label = str(AIR_PART_NAMES.get(key, label))
		var ratio: float = _vehicle.part_ratio(key)
		var level: int = _vehicle.symptom_level(key)
		var row := {"key": label, "value": "%d%%" % roundi(ratio * 100.0),
			"color": RED if level >= 2 else (AMBER if level == 1 else GREEN)}
		if key == "tire" or key.begins_with("wheel_") or key in ["rotor", "tail_rotor", "wing", "tail"]:
			running_gear.append(row)
		else:
			chassis.append(row)
	for i in int(_vehicle.seat_count()):
		var role: String = _vehicle.seat_role(i)
		var used: bool = not _vehicle.is_seat_free(i)
		var caption: String = "本席" if i == _local_seat else ("占用" if used else "空位")
		seats.append({"key": "%d %s" % [i + 1, str(SEAT_NAMES.get(role, role))],
			"value": caption, "color": AMBER if i == _local_seat else (Paint.TEXT if used else MUTED)})
	var left: Array[Dictionary] = [
		{"title": "机体部件" if air else "车身部件", "rows": chassis},
		{"title": "座位", "rows": seats},
	]
	var right: Array[Dictionary] = [
		{"title": "飞行部件" if air else "轮组", "rows": running_gear},
		{"title": "车载系统" if not air else "机载系统", "rows": _systems},
		{"title": "飞行状态", "rows": _air},
	]
	var h := maxf(_sections_height(left), _sections_height(right))
	if h != _details_height:
		_details_height = h
		_scroll = clampf(_scroll, 0.0, maxf(h - _details.size.y, 0.0))
		queue_redraw()
	var gap := 8.0 * _s
	var col_w := (_details.size.x - gap) * 0.5
	_render_sections(left, 0.0, col_w)
	_render_sections(right, col_w + gap, col_w)


func _sections_height(sections: Array[Dictionary]) -> float:
	var height := 0.0
	for section in sections:
		var rows: Array = section["rows"]
		if not rows.is_empty():
			height += (SECTION_H + ROW_H * rows.size() + 9.0) * _s
	return maxf(height - 9.0 * _s, 0.0)


func _render_sections(sections: Array[Dictionary], x: float, w: float) -> void:
	var y := -_scroll
	var fs := Paint.font_px(_s, 14.0, 11)
	for section in sections:
		var rows: Array = section["rows"]
		if rows.is_empty():
			continue
		var h := (SECTION_H + ROW_H * rows.size() + 4.0) * _s
		var section_box := Rect2(x, y, w, h)
		if section_box.end.y > 0.0 and y < _details.size.y:
			_details.draw_rect(section_box, Color(0.016, 0.026, 0.018, 0.40))
			_sprite(_details, &"section", section_box)
			var header := Rect2(x + _s, y + _s, w - 2.0 * _s, SECTION_H * _s)
			_sprite(_details, &"section_title", header)
			Paint.label(_details, header, str(section["title"]), Paint.font_px(_s, 16.0, 11),
				HORIZONTAL_ALIGNMENT_CENTER)
			for i in rows.size():
				var py := y + (SECTION_H + 3.0 + ROW_H * i) * _s
				if py + ROW_H * _s < 0.0 or py >= _details.size.y:
					continue
				var row: Dictionary = rows[i]
				_render_detail_row(row, Rect2(x + 8.0 * _s, py, w - 16.0 * _s, ROW_H * _s), fs)
		y += h + 5.0 * _s


func _render_detail_row(row: Dictionary, box: Rect2, fs: int) -> void:
	var key := str(row.get("key", ""))
	var value := str(row.get("value", ""))
	var col: Color = row.get("color", Paint.TEXT)
	var key_w := minf(Paint.font().get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 5.0, box.size.x * 0.54)
	Paint.label(_details, Rect2(box.position, Vector2(key_w, box.size.y)), key, fs, HORIZONTAL_ALIGNMENT_LEFT, MUTED)
	Paint.label(_details, Rect2(box.position.x + key_w, box.position.y, box.size.x - key_w, box.size.y),
		value, fs, HORIZONTAL_ALIGNMENT_RIGHT, col)
	if row.has("ratio"):
		var ratio := clampf(float(row["ratio"]), 0.0, 1.0)
		_details.draw_rect(Rect2(box.position.x, box.end.y - 2.0 * _s, box.size.x, 2.0 * _s), Color(0.16, 0.22, 0.15))
		_details.draw_rect(Rect2(box.position.x, box.end.y - 2.0 * _s, box.size.x * ratio, 2.0 * _s), col)


func _draw_dashboard() -> void:
	var header := _dash_header
	var burning: bool = _vehicle.is_burning()
	var caption := "油箱起火  %ds" % ceili(_vehicle.fuse_left()) if burning else "车载 HUD"
	draw_rect(header.grow(-1.0), Color(0.045, 0.08, 0.031, 0.60))
	Paint.label(self, Rect2(header.position, header.size - Vector2(16.0 * _ds, 0.0)), caption,
		Paint.font_px(_ds, 15.0, 11), HORIZONTAL_ALIGNMENT_CENTER, RED if burning else Paint.TEXT)
	_arrow(Vector2(header.end.x - 11.0 * _ds, header.get_center().y), _ds, not _dash_open)
	if not _dash_open:
		_sprite(self, &"trim", Rect2(header.position.x, header.end.y, header.size.x, maxf(2.0, 4.0 * _ds)))
		return
	var dash := _dashboard
	_sprite(self, &"dashboard", dash)
	var fuel := clampf(float(_vehicle.fuel) / maxf(float(_vehicle.def.get("fuel_max", 1.0)), 0.001), 0.0, 1.0)
	var hp := _hp_ratio()
	var speed: float = _vehicle.speed_kmh()
	var base_speed := float(_vehicle.def.get("speed", 15.0)) * 3.6
	var auto_scale := maxf(60.0, ceilf(base_speed * 1.15 / 20.0) * 20.0)
	var fuel_tint := Paint.TEXT if fuel > 0.3 else (AMBER if fuel > 0.12 else RED)
	if _fuel_flash:
		fuel_tint = fuel_tint.lerp(Color.WHITE, 0.4)
	var readout := Paint.font_px(_ds, 24.0, 13)
	Paint.label(self, _inside(dash, Rect2(58, 21, 124, 32), _ds), "%.0f L" % _vehicle.fuel,
		readout, HORIZONTAL_ALIGNMENT_CENTER, fuel_tint)
	Paint.label(self, _inside(dash, Rect2(294, 21, 123, 32), _ds), "%.0f km/h" % speed,
		readout, HORIZONTAL_ALIGNMENT_CENTER)
	var fuel_icon := &"fuel_ok" if fuel >= 0.3 else (&"fuel_warn" if fuel >= 0.12 else &"fuel_bad")
	var car_icon := &"car_ok" if hp >= 0.66 else (&"car_warn" if hp >= 0.33 else &"car_bad")
	_sprite(self, fuel_icon, _inside(dash, Rect2(209, 22, 24, 24), _ds))
	_sprite(self, car_icon, _inside(dash, Rect2(245, 22, 24, 24), _ds))
	var mode := VehicleFuel.burn_mode(_vehicle)
	var running: bool = mode != "none" and (not _vehicle.is_seat_free(0) or mode != "idle")
	Paint.label(self, _inside(dash, Rect2(214, 61, 46, 28), _ds), "ON" if running else "OFF",
		Paint.font_px(_ds, 20.0, 11), HORIZONTAL_ALIGNMENT_CENTER, GREEN if running else MUTED)
	_draw_gauge(dash.position + Vector2(119, 119) * _ds, fuel, 100.0, 57.0)
	_draw_gauge(dash.position + Vector2(355, 119) * _ds, absf(speed) / auto_scale, auto_scale, 57.0)


func _draw_gauge(hub: Vector2, ratio: float, maximum: float, radius: float) -> void:
	for i in 5:
		var angle := lerpf(-PI * 0.5, PI * 0.5, i / 4.0)
		var center := hub + Vector2(sin(angle), -cos(angle)) * (radius - 16.0) * _ds
		var box := Rect2(center - Vector2(12, 5) * _ds, Vector2(24, 10) * _ds)
		Paint.label(self, box, str(roundi(maximum * i / 4.0)), Paint.font_px(_ds, 8.0, 7),
			HORIZONTAL_ALIGNMENT_CENTER, MUTED)
	var angle := lerpf(-PI * 0.47, PI * 0.47, clampf(ratio, 0.0, 1.0))
	draw_set_transform(hub + Vector2(0.0, -3.0 * _ds), angle, Vector2.ONE * _ds)
	draw_texture_rect(ART[&"needle"], Rect2(-2, -25, 4, 25), false)
	draw_set_transform(Vector2.ZERO)
	draw_circle(hub - Vector2(0.0, 3.0) * _ds, maxf(2.4 * _ds, 1.6), Color("#d7ddd1"))


func _draw_schematic(rect: Rect2, kind: String, air: bool, hull: float) -> void:
	var tint := Color.WHITE.lerp(_status_ink(hull), 0.23 if hull < 0.66 else 0.0)
	if not air and kind != "vehicle_moto":
		Paint.icon(self, ART[&"silhouette"], rect, tint)
		return
	# 切图只提供汽车俯视图；双轮与飞行器仍用各自的轮廓，避免画错车型。
	var fill := Color("#2b6927").lerp(_status_ink(hull), 0.23)
	var outline := Color("#78bc59")
	var window := Color("#5bddb4")
	var c := rect.get_center()
	if kind == "vehicle_moto":
		_poly(c, PackedVector2Array([Vector2(-9,-132), Vector2(9,-132), Vector2(13,127), Vector2(-13,127)]),
			Color("#14271a"), outline)
		_poly(c, PackedVector2Array([Vector2(-45,-57), Vector2(0,-75), Vector2(45,-57), Vector2(23,-36),
			Vector2(19,70), Vector2(0,101), Vector2(-19,70), Vector2(-23,-36)]), fill, outline)
		_poly(c, PackedVector2Array([Vector2(-18,-51), Vector2(18,-51), Vector2(12,-24), Vector2(-12,-24)]),
			window, outline)
	elif bool(_vehicle.def.get("fixed_wing", false)):
		_poly(c, PackedVector2Array([Vector2(0,-132), Vector2(13,-95), Vector2(17,-15),
			Vector2(88,39), Vector2(88,53), Vector2(20,39), Vector2(13,83), Vector2(43,106),
			Vector2(40,121), Vector2(0,106), Vector2(-40,121), Vector2(-43,106), Vector2(-13,83),
			Vector2(-20,39), Vector2(-88,53), Vector2(-88,39), Vector2(-17,-15), Vector2(-13,-95)]), fill, outline)
		_poly(c, PackedVector2Array([Vector2(0,-93), Vector2(11,-67), Vector2(9,-43), Vector2(-9,-43),
			Vector2(-11,-67)]), window, outline)
	else:
		_poly(c, PackedVector2Array([Vector2(0,-129), Vector2(33,-103), Vector2(39,-48), Vector2(23,12),
			Vector2(9,98), Vector2(22,110), Vector2(22,121), Vector2(-22,121), Vector2(-22,110),
			Vector2(-9,98), Vector2(-23,12), Vector2(-39,-48), Vector2(-33,-103)]), fill, outline)
		_poly(c, PackedVector2Array([Vector2(0,-112), Vector2(25,-88), Vector2(24,-61), Vector2(-24,-61),
			Vector2(-25,-88)]), window, outline)
		draw_line(c + Vector2(-84,-7) * _s, c + Vector2(84,-7) * _s, outline, maxf(3.0 * _s, 1.0), true)
		draw_circle(c + Vector2(0,-7) * _s, 13.0 * _s, fill)


func _poly(center: Vector2, points: PackedVector2Array, fill: Color, outline: Color) -> void:
	var vertices := PackedVector2Array()
	for p in points:
		vertices.append(center + p * _s)
	draw_colored_polygon(vertices, fill)
	vertices.append(vertices[0])
	draw_polyline(vertices, outline, maxf(1.3 * _s, 1.0), true)


func _hp_ratio() -> float:
	return clampf(float(_vehicle.hp) / maxf(float(_vehicle.def.get("hp_max", 1.0)), 0.001), 0.0, 1.0)


func _status_ink(ratio: float) -> Color:
	return LIGHT_GREEN if ratio >= 0.66 else (AMBER if ratio >= 0.33 else RED)


func _arrow(center: Vector2, s: float, up: bool) -> void:
	var sign_y := -1.0 if up else 1.0
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(-7, -2 * sign_y) * s, center + Vector2(7, -2 * sign_y) * s,
		center + Vector2(0, 4 * sign_y) * s,
	]), GREEN)


func _inside(parent: Rect2, part: Rect2, scale_factor: float) -> Rect2:
	return Rect2(parent.position + part.position * scale_factor, part.size * scale_factor)


func _sprite(canvas: CanvasItem, key: StringName, box: Rect2) -> void:
	canvas.draw_texture_rect(ART[key], box, false)
