extends Control
class_name VitalsHud
## 对局体征、耐力和快捷栏；所有读数来自本机角色的现有状态。

const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const Art := preload("res://games/duckov/scripts/ui/raid_hud_art.gd")
const Icons := preload("res://games/duckov/scripts/ui/icon_lib.gd")
const Items := preload("res://games/duckov/scripts/item_defs.gd")
const Buffs := preload("res://games/duckov/scripts/buff_data.gd")
const Tuning := preload("res://games/duckov/scripts/feel_tuning.gd")
const Broker := preload("res://games/duckov/scripts/ui/hint_broker.gd")
const Guard := preload("res://games/duckov/scripts/ui_guard.gd")
const MedicalLock := preload("res://games/duckov/scripts/medical/player_medical_lock.gd")
const BodyHealth := preload("res://games/duckov/scripts/medical/body_health.gd")

## 显示顺序与 BodyHealth.Part 一致；轮廓、名称与数字共用同一份读数。
const BODY_PARTS := [
	[&"body_head", Vector2(43.0, 22.0), "头部"],
	[&"body_chest", Vector2(53.5, 62.0), "躯干"],
	[&"body_belly", Vector2(53.5, 84.0), "腹部"],
	[&"body_left_arm", Vector2(30.0, 68.0), "左手"],
	[&"body_right_arm", Vector2(75.0, 68.0), "右手"],
	[&"body_left_leg", Vector2(46.0, 107.0), "左腿"],
	[&"body_right_leg", Vector2(66.0, 107.0), "右腿"],
]
const HEALTHY := Color(0.34, 1.0, 0.26)
const WOUNDED := Color(1.0, 0.82, 0.20)
const CRITICAL := Color(1.0, 0.29, 0.20)
const EMPTY := Color(0.07, 0.08, 0.075)

var _attributes: AttributesComponent = null
var _inventory: Node = null


func setup(attributes: AttributesComponent, inventory: Node = null) -> void:
	_attributes = attributes
	_inventory = inventory
	mouse_filter = MOUSE_FILTER_IGNORE
	queue_redraw()


func _process(_delta: float) -> void:
	var actor := _attributes.get_parent() if _attributes != null else null
	var riding := actor != null and actor.has_method("is_riding") and bool(actor.call("is_riding"))
	visible = _attributes != null and not riding and not Guard.mouse_taken() and not MedicalLock.is_locked()
	if visible:
		queue_redraw()
	else:
		_clear_layout_notes()


func _exit_tree() -> void:
	_clear_layout_notes()


func _clear_layout_notes() -> void:
	for k in [&"vitals", &"vitals.body", &"vitals.parts", &"vitals.quick", &"vitals.stamina"]:
		Broker.clear_note(k)


func _draw() -> void:
	if _attributes == null or _attributes.health == null or _attributes.vitals == null:
		return
	var s := Layout.scale_for(size)
	_draw_body(s)
	_draw_status(s)
	_draw_quick(s)
	_draw_stamina(s)


func _draw_body(s: float) -> void:
	var box := Layout.body_rect(size)
	Paint.label(self, Rect2(box.position + Vector2(7.0, 2.0) * s, Vector2(box.size.x - 14.0 * s, 19.0 * s)),
		"体征", Paint.font_px(s, 15.0))
	var health := _attributes.health.body_health
	var rows := Layout.body_readout_rect(size)
	var row_h := rows.size.y / BodyHealth.COUNT
	var fs := Paint.font_px(s, 15.0)
	for i in BodyHealth.COUNT:
		var part: Array = BODY_PARTS[i]
		var current := health.current(i) if health != null else 0.0
		var limit := health.capacity(i) if health != null else 0.0
		var color := _part_color(current / maxf(limit, 0.001)) if health != null else Paint.MUTED
		var t := Art.texture(part[0])
		var offset: Vector2 = part[1]
		var sprite := Rect2(box.position + offset * s, t.get_size() * s)
		if color == EMPTY:
			draw_texture_rect(t, sprite.grow(1.0), false, Color(0.73, 0.75, 0.67, 0.78))
		draw_texture_rect(t, sprite, false, color)
		var row := Rect2(rows.position.x, rows.position.y + i * row_h, rows.size.x, row_h)
		Paint.label(self, Rect2(row.position, Vector2(row.size.x * 0.52, row_h)), part[2], fs)
		var value := "—" if health == null else "%d/%d" % [maxi(roundi(current), 1) if current > 0.0 else 0,
			roundi(limit)]
		var number_color := Paint.TEXT if color == HEALTHY else (CRITICAL if color == EMPTY else color)
		Paint.label(self, Rect2(row.position.x + row.size.x * 0.48, row.position.y, row.size.x * 0.52, row_h),
			value, fs, HORIZONTAL_ALIGNMENT_RIGHT, number_color)
	var region := _draw_conditions(box, s)
	Broker.note(&"vitals.body", box.merge(region) if region.has_area() else box)
	Broker.note(&"vitals.parts", rows)


static func _part_color(ratio: float) -> Color:
	if ratio <= 0.0:
		return EMPTY
	if ratio < 0.35:
		return CRITICAL
	if ratio < 0.70:
		return WOUNDED
	return HEALTHY


func _draw_conditions(body: Rect2, s: float) -> Rect2:
	var i := 0
	var origin := Vector2(body.end.x + 8.0 * s, body.position.y)
	if _attributes.buffs == null:
		return Rect2()
	for row in _attributes.buffs.all():
		var data = row.data
		if data.hide:
			continue
		if i == 7:
			var more := _condition_box(origin, s, i)
			draw_rect(more, Paint.PANEL)
			Paint.label(self, more, "…", Paint.font_px(s, 14.0), HORIZONTAL_ALIGNMENT_CENTER)
			i += 1
			break
		var box := _condition_box(origin, s, i)
		draw_rect(box, Paint.PANEL)
		var texture := _buff_icon(row)
		if texture != null:
			Paint.icon(self, texture, box.grow(-1.0))
		else:
			draw_rect(box.grow(-2.0), data.icon_color, false)
			Paint.label(self, box, str(data.display_name).left(1), Paint.font_px(s, 14.0),
				HORIZONTAL_ALIGNMENT_CENTER)
		if data.limited_life_time:
			Paint.label(self, Rect2(box.position.x, box.end.y - 12.0, box.size.x - 1.0, 12.0),
				str(ceili(row.remaining())), Paint.font_px(s, 11.0, 9), HORIZONTAL_ALIGNMENT_RIGHT)
		i += 1
	var thermal := _attributes.vitals
	if i < 8 and (thermal.is_cold() or thermal.is_overheated()):
		var temp_box := _condition_box(origin, s, i)
		Paint.sprite(self, &"buff_cold" if thermal.is_cold() else &"buff_heat", temp_box)
		i += 1
	if i == 0:
		return Rect2()
	return _condition_box(origin, s, 0).merge(_condition_box(origin, s, i - 1)) \
		.merge(_condition_box(origin, s, 1)) if i > 1 else _condition_box(origin, s, 0)


func _condition_box(origin: Vector2, s: float, i: int) -> Rect2:
	return Rect2(origin + Vector2(float(i % 2), floorf(float(i) / 2.0)) * 32.0 * s,
		Vector2.ONE * 28.0 * s)


func _buff_icon(row) -> Texture2D:
	match row.data.exclusive_tag:
		Buffs.ExclusiveTag.BLEEDING:
			match row.layers:
				1: return Art.texture(&"buff_bleed_light")
				2: return Art.texture(&"buff_bleed_heavy")
				_: return Art.texture(&"buff_bleed_fatal")
		Buffs.ExclusiveTag.STARVE:
			return Art.texture(&"buff_starving")
		Buffs.ExclusiveTag.THIRSTY:
			return Art.texture(&"buff_dehydrated" if _attributes.vitals.water <= 0.0 else &"buff_thirst")
		Buffs.ExclusiveTag.POISON:
			return Art.texture(&"buff_poison")
		Buffs.ExclusiveTag.FREEZE:
			return Art.texture(&"buff_cold")
		Buffs.ExclusiveTag.BURNING:
			return Art.texture(&"buff_heat")
		Buffs.ExclusiveTag.WEIGHT:
			if _attributes.weight_tier() >= Items.WeightTier.HEAVY:
				return Art.texture(&"buff_overweight")
	return Icons.buff_icon(row.data.id)


func _draw_status(s: float) -> void:
	var box := Layout.vitals_rect(size)
	var p := box.position
	var health := _attributes.health
	var hp := _attributes.health_ratio()
	var tone := "bad" if hp <= 0.15 else ("warn" if hp <= 0.3 else "normal")
	Paint.sprite(self, StringName("health_" + tone), Rect2(p + Vector2(0.0, 32.0) * s,
		Vector2.ONE * 24.0 * s))
	var color := Paint.RED if tone == "bad" else (Paint.AMBER if tone == "warn" else Paint.TEXT)
	Paint.bar(self, Rect2(p + Vector2(31.0, 40.0) * s, Vector2(278.0, 8.0) * s), hp,
		&"bar_red" if tone == "bad" else (&"bar_amber" if tone == "warn" else &"bar_white"))
	Paint.label(self, Rect2(p + Vector2(316.0, 31.0) * s, Vector2(84.0, 26.0) * s),
		"%d/%d" % [roundi(health.current_health), roundi(health.max_health())],
		Paint.font_px(s, 16.0), HORIZONTAL_ALIGNMENT_LEFT, color)
	_gear(p + Vector2(30.0, 3.0) * s, s, Items.EquipSlot.HELMET, "helmet", _attributes.head_armor())
	_gear(p + Vector2(143.0, 3.0) * s, s, Items.EquipSlot.ARMOR, "armor", _attributes.body_armor())
	_pack(p + Vector2(256.0, 3.0) * s, s)
	var v := _attributes.vitals
	_need(p + Vector2(29.0, 62.0) * s, s, "water", v.water, v.max_water, Tuning.STAMINA_WATER_LOW)
	_need(p + Vector2(142.0, 62.0) * s, s, "energy", v.energy, v.max_energy, Tuning.STAMINA_ENERGY_LOW)
	var wt := _attributes.weight_tier()
	var w_state := "bad" if wt >= Items.WeightTier.OVERWEIGHT else ("warn" if wt == Items.WeightTier.HEAVY else "normal")
	_reading(p + Vector2(255.0, 62.0) * s, s, StringName("weight_" + w_state),
		"%.1f/%.0f kg" % [_attributes.total_weight, _attributes.max_weight()], w_state, 145.0)
	Broker.note(&"vitals", box)


func _gear(p: Vector2, s: float, slot: int, prefix: String, armor: float) -> void:
	var stack = _attributes.equipment.get_stack(slot) if _attributes.equipment != null else null
	var state := "empty"
	var value := "—"
	if stack != null and stack.data != null:
		state = "bad" if stack.durability_ratio() < 0.25 else "normal"
		value = "%d/%d" % [roundi(stack.durability), roundi(stack.durability_cap())] \
			if stack.data.max_durability > 0.0 else "%.1f" % armor
	_reading(p, s, StringName(prefix + "_" + state), value, state)


func _pack(p: Vector2, s: float) -> void:
	if _inventory == null or _inventory.backpack == null:
		return
	var inv = _inventory.backpack
	var used: int = inv.used_area()
	var total: int = inv.capacity
	var state := "bad" if used >= total else ("warn" if used >= float(total) * 0.8 else "normal")
	var key := Paint.key_text(&"inventory", "Tab")
	_reading(p, s, StringName("pack_" + state), "%d/%d  [%s]" % [used, total, key], state, 145.0)


func _need(p: Vector2, s: float, prefix: String, current: float, maximum: float, low: float) -> void:
	var ratio := current / maxf(maximum, 0.001)
	var state := "bad" if ratio <= 0.0 else ("warn" if ratio <= low else "normal")
	_reading(p, s, StringName(prefix + "_" + state),
		"%d/%d" % [roundi(current), roundi(maximum)], state)


func _reading(p: Vector2, s: float, icon: StringName, value: String,
		state: String, width := 111.0) -> void:
	Paint.icon(self, Art.texture(icon), Rect2(p, Vector2.ONE * 23.0 * s))
	var col := Paint.RED if state == "bad" else (Paint.AMBER if state == "warn" else Paint.TEXT)
	Paint.label(self, Rect2(p + Vector2(28.0, 0.0) * s, Vector2(width - 30.0, 23.0) * s),
		value, Paint.font_px(s, 15.0), HORIZONTAL_ALIGNMENT_LEFT, col)


func _draw_quick(s: float) -> void:
	if _inventory == null or _inventory.backpack == null:
		Broker.clear_note(&"vitals.quick")
		return
	var area := Layout.quick_rect(size, Items.QUICK_SLOTS)
	for i in Items.QUICK_SLOTS:
		var p := area.position + Vector2(float(i) * 56.0 * s, 0.0)
		var box := Rect2(p, Vector2.ONE * 50.0 * s)
		draw_rect(box, Paint.PANEL)
		Paint.sprite(self, &"quick_slot", box)
		var stack = _inventory.quick[i] if i < _inventory.quick.size() else null
		if stack != null and not stack.is_empty() and _inventory.backpack.cells.has(stack):
			var inner := box.grow(-6.0 * s)
			var t := Icons.for_item(stack.data.id, stack.data.category)
			if t != null:
				Paint.icon(self, t, inner)
			else:
				Paint.label(self, inner, stack.data.display_name, Paint.font_px(s, 14.0))
			Paint.label(self, Rect2(p.x, p.y + 2.0, box.size.x - 3.0, 12.0), str(stack.count),
				Paint.font_px(s, 13.0, 10), HORIZONTAL_ALIGNMENT_RIGHT)
		var key := Paint.key_text(StringName("quick_%d" % (i + 1)))
		if not key.is_empty():
			Paint.label(self, Rect2(p.x, box.end.y + 1.0, box.size.x, 23.0 * s),
				"[%s]" % key, Paint.font_px(s, 14.0), HORIZONTAL_ALIGNMENT_CENTER, Paint.MUTED)
	Broker.note(&"vitals.quick", area)


func _draw_stamina(s: float) -> void:
	if _attributes.stamina == null:
		return
	var left := Layout.quick_rect(size, Items.QUICK_SLOTS).end.x + 18.0 * s
	var right := Layout.weapon_area(size).position.x - 18.0 * s
	if Broker.context() in [&"driving", &"flying"]:
		right = minf(right, size.x - Broker.S5_W - Broker.BAND_GAP - 8.0)
	var width := minf(480.0 * s, right - left)
	if width < 112.0:
		Broker.clear_note(&"vitals.stamina")
		return
	var x := clampf((size.x - width) * 0.5, left, right - width)
	var y := size.y - Layout.margin(size) - 42.0 * s
	var box := Rect2(x, y - 17.0 * s, width, 37.0 * s)
	var label_w := maxf(84.0 * s, 54.0)
	var bar_w := width - label_w - 6.0 * s
	var stam := _attributes.stamina
	var state := "耐力"
	if _attributes.dodging:
		state = "翻滚"
	elif stam.is_exhausted():
		state = "力竭"
	elif _attributes.running:
		state = "奔跑"
	var col := Paint.RED if stam.is_exhausted() else Paint.MUTED
	Paint.label(self, Rect2(x, y - 19.0 * s, bar_w, 18.0 * s), state,
		Paint.font_px(s, 14.0), HORIZONTAL_ALIGNMENT_LEFT, col)
	Paint.bar(self, Rect2(x, y + 2.0 * s, bar_w, 8.0 * s), _attributes.stamina_ratio(),
		&"bar_red" if stam.is_exhausted() else &"bar_white")
	Paint.label(self, Rect2(x + bar_w + 4.0 * s, y - 6.0 * s, label_w, 24.0 * s),
		"%d/%d" % [ceili(stam.current), roundi(stam.max_stamina())], Paint.font_px(s, 15.0),
		HORIZONTAL_ALIGNMENT_RIGHT, col)
	Broker.note(&"vitals.stamina", box)
