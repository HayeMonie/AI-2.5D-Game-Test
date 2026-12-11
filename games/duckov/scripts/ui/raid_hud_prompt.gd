extends RefCounted

const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const Broker := preload("res://games/duckov/scripts/ui/hint_broker.gd")


static func paint(canvas: Control, camera: Camera3D, text: String,
		options: Array, index: int, progress := -1.0, subject: Node3D = null) -> void:
	var s := Layout.scale_for(canvas.size)
	var lane := Layout.action_lane(canvas.size)
	var fs := Paint.font_px(s, 17.0)
	var row_h := maxf(29.0 * s, 23.0)
	var selected := clampi(index, 0, maxi(options.size() - 1, 0))
	var active: Dictionary = options[selected] if not options.is_empty() else {}
	var key := Paint.key_text(&"interact", "E")
	var display := text
	var has_option := not active.is_empty() and progress < 0.0
	var use_key := has_option and not bool(active.get("status_only",false))
	if has_option:
		var selected_label := str(active.get("label", ""))
		if not selected_label.is_empty() and (not use_key or options.size() > 1 or
				not display.begins_with("按 E ") or display.is_empty()):
			display = selected_label
		display = display.trim_prefix("按 E ").trim_prefix("[E] ").strip_edges()
	else:
		display = display.replace("按 E ", "按 %s " % key)
	if display.is_empty():
		return
	var rows: Array[String] = []
	if has_option and options.size() > 1:
		for i in options.size():
			if i != selected:
				rows.append(str((options[i] as Dictionary).get("label", "")).trim_prefix("按 E "))
	var total_h := row_h * (rows.size() + 1) + (14.0 if progress >= 0.0 else 0.0)
	var reserve := (maxf(34.0 * s, 26.0) if use_key else 8.0) + 12.0
	if use_key and key.length() > 2:
		reserve += Paint.font().get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var wanted := Paint.font().get_string_size(display, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + reserve
	for row in rows:
		wanted = maxf(wanted, Paint.font().get_string_size(row, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + reserve)
	var width := minf(maxf(wanted, 200.0 * s), lane.size.x)
	if progress >= 0.0:
		width = minf(maxf(width, 400.0 * s), lane.size.x)
	var box := Rect2((canvas.size.x - width) * 0.5, lane.position.y - total_h, width, total_h)
	var notes := Broker.notes()
	for owner in [&"vehicle.cluster", &"hud.band", &"vehicle.panel", &"vehicle.supply"]:
		var occupied: Rect2 = notes.get(owner, Rect2())
		if occupied.has_area() and box.intersects(occupied):
			box.position.y = occupied.position.y - total_h - 8.0
	var target = active.get("node")
	if has_option and camera != null and is_instance_valid(target) and target is Node3D:
		var world: Vector3 = target.global_position + Vector3(0.0, 0.85, 0.0)
		if not camera.is_position_behind(world):
			var point := camera.unproject_position(world)
			var avatar := _avatar_bounds(camera, subject, s)
			var gap := 14.0 * s
			var offsets := [Vector2(gap, -total_h * 0.5)]
			if avatar.has_area():
				offsets.append_array([
					Vector2(-width - gap, -total_h * 0.5),
					Vector2(-width * 0.5, -total_h - gap),
					Vector2(-width * 0.5, gap),
					Vector2(avatar.end.x + gap - point.x, -total_h * 0.5),
					Vector2(avatar.position.x - width - gap - point.x, -total_h * 0.5),
					Vector2(-width * 0.5, avatar.end.y + gap - point.y),
					Vector2(-width * 0.5, avatar.position.y - total_h - gap - point.y),
				])
			for offset: Vector2 in offsets:
				var projected := Rect2(point + offset, box.size)
				if not projected.intersects(avatar) and _available(canvas.size, projected):
					box = projected
					break
	for i in rows.size():
		var other := Rect2(box.position + Vector2(0.0, row_h * float(i)), Vector2(width, row_h))
		canvas.draw_rect(other.grow(-1.0), Color(0.055, 0.075, 0.063, 0.56))
		Paint.label(canvas, Rect2(other.position + Vector2(8.0, 0.0), other.size - Vector2(16.0, 0.0)),
			rows[i], fs, HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)
	var main := Rect2(box.position + Vector2(0.0, row_h * rows.size()), Vector2(width, row_h))
	canvas.draw_rect(main, Paint.PANEL)
	var inset := 7.0
	if use_key:
		var edge := maxf(24.0 * s, 16.0)
		var key_box := Rect2(main.position + Vector2(6.0, (row_h - edge) * 0.5), Vector2.ONE * edge)
		if key == "E":
			Paint.sprite(canvas, &"interact_key", key_box)
		elif key.length() <= 2:
			Paint.sprite(canvas, &"key", key_box)
			Paint.label(canvas, key_box, key, Paint.font_px(s, 14.0, 10), HORIZONTAL_ALIGNMENT_CENTER)
		else:
			key_box.size.x = maxf(Paint.font().get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 8.0, edge)
			canvas.draw_rect(key_box, Color(0.41, 0.44, 0.39, 0.85))
			Paint.label(canvas, key_box, key, fs, HORIZONTAL_ALIGNMENT_CENTER)
		inset = key_box.end.x - main.position.x + 7.0
	Paint.label(canvas, Rect2(main.position + Vector2(inset, 0.0), main.size - Vector2(inset + 7.0, 0.0)),
		display, fs, HORIZONTAL_ALIGNMENT_LEFT if use_key else HORIZONTAL_ALIGNMENT_CENTER)
	if progress >= 0.0:
		Paint.bar(canvas, Rect2(main.position.x + 4.0, main.end.y + 3.0, main.size.x - 8.0, 8.0 * s),
			progress, &"bar_amber")
	Broker.note(&"hud.prompt", box)


static func _avatar_bounds(camera: Camera3D, subject: Node3D, scale: float) -> Rect2:
	if not is_instance_valid(subject):
		return Rect2()
	var feet := subject.global_position
	if camera.is_position_behind(feet):
		return Rect2()
	var frame := Rect2(camera.unproject_position(feet), Vector2.ZERO)
	var horizontal := camera.global_basis.x * 0.50
	for h: float in [0.0, 1.86]:
		var at := feet + Vector3.UP * h
		frame = frame.expand(camera.unproject_position(at - horizontal))
		frame = frame.expand(camera.unproject_position(at + horizontal))
	return frame.grow(12.0 * scale)


static func _available(view: Vector2, box: Rect2) -> bool:
	var edge := Layout.margin(view)
	var safe := Rect2(edge, edge * 3.0, view.x - edge * 2.0, view.y - edge * 5.0)
	if not safe.encloses(box):
		return false
	for area in Broker.notes().values():
		if box.intersects(area):
			return false
	return true
