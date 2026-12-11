extends RefCounted

const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const Icons := preload("res://games/duckov/scripts/ui/icon_lib.gd")
const Items := preload("res://games/duckov/scripts/item_defs.gd")
const Weapons := preload("res://games/duckov/scripts/weapon_defs.gd")
const SLOTS := [Items.EquipSlot.PRIMARY, Items.EquipSlot.SECONDARY, Items.EquipSlot.MELEE]
const AMMO_PADDING := Color(0.48, 0.52, 0.49, 0.70)


static func paint(canvas: Control, weapon: Node) -> void:
	var s := Layout.scale_for(canvas.size)
	var card := Layout.weapon_card(canvas.size)
	var p := card.position
	var label_px := Paint.font_px(s, 16.0)
	var build = weapon.get_build()
	if build == null or build.data == null:
		return
	var current: int = weapon.current_slot()
	canvas.draw_rect(card, Paint.PANEL)
	Paint.sprite(canvas, &"weapon_card", card)
	Paint.label(canvas, Rect2(p + Vector2(0.0, -65.0) * s, Vector2(105.0, 28.0) * s),
		weapon.get_weapon_name(), label_px)
	_draw_mode(canvas, p + Vector2(0.0, -34.0) * s, s, weapon)
	if weapon.uses_ammo():
		_draw_ammo(canvas, p, s, weapon, build)
	var inside := Rect2(p + Vector2(10.0, 5.0) * s, Vector2(175.0, 19.0) * s)
	var caliber: String = build.data.caliber.display_name if build.data.caliber != null else ""
	Paint.label(canvas, inside, caliber, label_px, HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)
	var action := StringName("weapon_%d" % (SLOTS.find(current) + 1))
	Paint.label(canvas, Rect2(p + Vector2(188.0, 5.0) * s, Vector2(58.0, 19.0) * s),
		"[%s]" % Paint.key_text(action), label_px, HORIZONTAL_ALIGNMENT_RIGHT)
	var swatch := Rect2(p + Vector2(28.0, 22.0) * s, Vector2(204.0, 63.0) * s)
	var t := _item_icon(weapon, current, build.data.id)
	if t == null and current != Items.EquipSlot.MELEE:
		t = Icons.category_icon(Items.Category.WEAPON)
	if t != null:
		Paint.icon(canvas, t, swatch)
	else:
		Paint.label(canvas, swatch, weapon.get_weapon_type_name(), label_px, HORIZONTAL_ALIGNMENT_CENTER)
	if weapon.is_reloading():
		Paint.bar(canvas, Rect2(p + Vector2(10.0, 88.0) * s, Vector2(110.0, 6.0) * s),
			weapon.reload_progress(), &"bar_amber")
	elif weapon.uses_ammo():
		Paint.bar(canvas, Rect2(p + Vector2(10.0, 88.0) * s, Vector2(110.0, 6.0) * s),
			float(weapon.get_ammo()) / maxi(weapon.get_magazine_size(), 1))
	if weapon.is_holstered():
		_draw_card_status(canvas, card, s, "已收枪 · %s" % Paint.key_text(&"holster", "C"))
	elif weapon.state_name() == "jammed":
		_draw_card_status(canvas, card, s, "卡壳", Paint.RED)
	_draw_slots(canvas, card, s, weapon, current)


static func _draw_card_status(canvas: Control, card: Rect2, s: float,
		value: String, color := Paint.TEXT) -> void:
	var box := Rect2(card.get_center() - Vector2(78.0, 12.0) * s, Vector2(156.0, 24.0) * s)
	canvas.draw_rect(box, Paint.PANEL)
	Paint.label(canvas, box, value, Paint.font_px(s, 16.0), HORIZONTAL_ALIGNMENT_CENTER, color)


static func _draw_mode(canvas: Control, p: Vector2, s: float, weapon: Node) -> void:
	var value: String = weapon.get_fire_mode_name()
	var semi := value == Weapons.fire_mode_name(Weapons.FireMode.SEMI)
	var burst := value == Weapons.fire_mode_name(Weapons.FireMode.BURST)
	var px := Paint.font_px(s, 15.0)
	var x := 0.0
	if semi or burst:
		Paint.sprite(canvas, &"mode_semi_on" if semi else &"mode_semi_off",
			Rect2(p, Vector2(29.0, 20.0) * s))
		Paint.sprite(canvas, &"mode_burst_on" if burst else &"mode_burst_off",
			Rect2(p + Vector2(31.0, 0.0) * s, Vector2(29.0, 20.0) * s))
		x = 66.0
	else:
		Paint.label(canvas, Rect2(p, Vector2(85.0, 20.0) * s), value, px)
		x = 88.0
	Paint.label(canvas, Rect2(p + Vector2(x, 0.0) * s, Vector2(36.0, 20.0) * s),
		"[%s]" % Paint.key_text(&"fire_mode", "F"), Paint.font_px(s, 15.0, 10),
		HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)


static func _draw_ammo(canvas: Control, p: Vector2, s: float, weapon: Node, build) -> void:
	var px := Paint.font_px(s, 15.0)
	var num := Rect2(p + Vector2(109.0, -66.0) * s, Vector2(94.0, 62.0) * s)
	_draw_ammo_digits(canvas, num, weapon.get_ammo(), Paint.font_px(s, 50.0, 24))
	var ammo_box := Rect2(p + Vector2(200.0, -44.0) * s, Vector2(58.0, 18.0) * s)
	var badge := _ammo_badge(build.ammo)
	if badge != &"":
		Paint.sprite(canvas, badge, Rect2(ammo_box.end.x - 40.0 * s, ammo_box.position.y,
			40.0 * s, ammo_box.size.y))
	else:
		Paint.label(canvas, ammo_box, weapon.get_ammo_name(), px, HORIZONTAL_ALIGNMENT_RIGHT)
	_draw_ammo_digits(canvas, Rect2(p + Vector2(198.0, -24.0) * s, Vector2(60.0, 21.0) * s),
		weapon.get_magazine_size(), px, "/")
	Paint.label(canvas, Rect2(p + Vector2(122.0, 78.0) * s, Vector2(124.0, 22.0) * s),
		"备弹 %d" % weapon.get_reserve(), px, HORIZONTAL_ALIGNMENT_RIGHT)


## 填位的 0 与实际数字共用字距和基线；空仓时最后一位仍是实际数值。
static func _draw_ammo_digits(canvas: Control, box: Rect2, amount: int, px: int,
		prefix := "") -> void:
	var value := str(maxi(amount, 0))
	var pad := "0".repeat(maxi(3 - value.length(), 0))
	var f := Paint.font()
	var total := f.get_string_size(prefix + pad + value, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	if total > box.size.x:
		px = maxi(floori(px * box.size.x / total), 8)
	var baseline := Vector2(box.end.x - f.get_string_size(prefix + pad + value,
		HORIZONTAL_ALIGNMENT_LEFT, -1, px).x,
		box.get_center().y + (f.get_ascent(px) - f.get_descent(px)) * 0.5)
	baseline.x += _digit_run(canvas, f, baseline, prefix, px, Paint.MUTED)
	baseline.x += _digit_run(canvas, f, baseline, pad, px, AMMO_PADDING)
	_digit_run(canvas, f, baseline, value, px, Paint.RED if amount <= 0 and prefix.is_empty() else Paint.TEXT)


static func _digit_run(canvas: Control, f: Font, baseline: Vector2, value: String, px: int, color: Color) -> float:
	if value.is_empty():
		return 0.0
	canvas.draw_string_outline(f, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, px,
		2, Color(0.03, 0.04, 0.04, color.a * 0.82))
	canvas.draw_string(f, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)
	return f.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x


static func _ammo_badge(ammo) -> StringName:
	if ammo == null:
		return &""
	if ammo.caliber != null and ammo.caliber.id.to_lower() == "flame":
		return &"ammo_fuel"
	match ammo.tier:
		Weapons.AmmoTier.NORMAL: return &"ammo_normal"
		Weapons.AmmoTier.PIERCING2: return &"ammo_low_ap"
		Weapons.AmmoTier.PIERCING4: return &"ammo_mid_ap"
		Weapons.AmmoTier.PIERCING5: return &"ammo_high_ap"
		Weapons.AmmoTier.PIERCING6: return &"ammo_special_ap"
		Weapons.AmmoTier.DUMDUM: return &"ammo_flesh"
		Weapons.AmmoTier.HE: return &"ammo_explosive"
		Weapons.AmmoTier.BREAK: return &"ammo_armor_shell"
		Weapons.AmmoTier.RUSTED:
			if ammo.caliber != null and ammo.caliber.id.to_lower() == "sht":
				return &"ammo_poor_shell"
	return &""


static func _draw_slots(canvas: Control, card: Rect2, s: float, weapon: Node, current: int) -> void:
	var x := card.position.x
	var builds: Array = weapon.get_builds()
	for i in SLOTS.size():
		if SLOTS[i] == current:
			continue
		var idx: int = weapon.build_index_for_slot(SLOTS[i])
		var other = builds[idx] if idx >= 0 and idx < builds.size() else null
		var box := Rect2(x, card.end.y + 2.0 * s, 126.0 * s, 26.0 * s)
		if other == null or other.data == null:
			Paint.label(canvas, Rect2(box.position, Vector2(74.0, 26.0) * s),
				"空", Paint.font_px(s, 14.0), HORIZONTAL_ALIGNMENT_CENTER, Paint.MUTED)
		else:
			var thumb := Rect2(box.position, Vector2(75.0, 26.0) * s)
			var t := _item_icon(weapon, SLOTS[i], other.data.id)
			if t != null:
				Paint.icon(canvas, t, thumb)
			else:
				Paint.label(canvas, thumb, other.data.display_name, Paint.font_px(s, 14.0))
		Paint.label(canvas, Rect2(box.position + Vector2(79.0, 0.0) * s, Vector2(42.0, 26.0) * s),
			"[%s]" % Paint.key_text(StringName("weapon_%d" % (i + 1))),
			Paint.font_px(s, 15.0), HORIZONTAL_ALIGNMENT_CENTER, Paint.MUTED)
		x += 130.0 * s


static func _item_icon(weapon: Node, slot: int, weapon_id: String) -> Texture2D:
	var inventory = weapon.inventory
	if inventory != null and inventory.equipment != null:
		var stack = inventory.equipment.get_stack(slot)
		if stack != null and stack.data != null:
			var icon := Icons.icon_for(stack.data.id)
			if icon != null:
				return icon
	return Icons.icon_for(weapon_id)
