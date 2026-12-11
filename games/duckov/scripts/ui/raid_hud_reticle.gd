extends RefCounted

const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")


static func paint(canvas: Control, center: Vector2, radius: float, s: float,
		vehicle: bool, ads: bool, disabled: bool, color: Color, reload: float,
		hit: StringName, opacity: float) -> void:
	var tint := Color(color, 0.34 if disabled else 0.95)
	var gap := maxf(radius, 6.0 * s)
	var key := &"reticle_line" if vehicle else &"reticle_arc"
	var extent := (Vector2(4.0, 11.0) if vehicle else Vector2(13.0, 6.0)) * s
	for i in 4:
		canvas.draw_set_transform(center, float(i) * PI * 0.5)
		Paint.sprite(canvas, key, Rect2(Vector2(-extent.x * 0.5, -gap - extent.y * 0.5), extent), tint)
	canvas.draw_set_transform(Vector2.ZERO)
	var dot := Vector2.ONE * maxf(4.0 * s, 2.5)
	Paint.sprite(canvas, &"reticle_dot", Rect2(center - dot * 0.5, dot), tint)
	if not ads:
		var ring := Vector2.ONE * maxf(10.0 * s, 5.0)
		Paint.sprite(canvas, &"reticle_ring", Rect2(center - ring * 0.5, ring), tint)
	if reload >= 0.0:
		var r := maxf(6.0 * s, 4.0)
		Paint.sprite(canvas, &"reload_ring", Rect2(center - Vector2.ONE * r, Vector2.ONE * r * 2.0),
			Color(1.0, 1.0, 1.0, 0.25))
		if reload > 0.0:
			canvas.draw_arc(center, r, -PI * 0.5, -PI * 0.5 + TAU * clampf(reload, 0.0, 1.0),
				32, Paint.AMBER, maxf(2.0 * s, 1.5), true)
	if hit != &"" and opacity > 0.0:
		var mark := Vector2.ONE * maxf(32.0 * s, 21.0)
		Paint.sprite(canvas, hit, Rect2(center - mark * 0.5, mark), Color(1.0, 1.0, 1.0, opacity))
