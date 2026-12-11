extends RefCounted
## 战斗 HUD 的基准为 1920×1080；区域在实际视口内按边缘锚定。

static func scale_for(view: Vector2) -> float:
	return clampf(minf(view.x / 1920.0, view.y / 1080.0), 0.56, 1.5)


static func margin(view: Vector2) -> float:
	return roundf(40.0 * scale_for(view))


static func map_rect(view: Vector2, riding := false) -> Rect2:
	var s := scale_for(view)
	var side := roundf(172.0 * s)
	var edge := margin(view)
	return Rect2(edge if riding else view.x - edge - side, edge + roundf(31.0 * s), side, side)


static func body_rect(view: Vector2) -> Rect2:
	var edge := margin(view)
	var s := scale_for(view)
	return Rect2(edge, edge, 131.0 * s, 173.0 * s)


static func body_readout_rect(view: Vector2) -> Rect2:
	var card := body_rect(view)
	var s := scale_for(view)
	return Rect2(card.position.x, card.end.y + 9.0 * s, maxf(131.0 * s, 101.0),
		7.0 * maxf(roundf(25.0 * s), 16.0))


static func vitals_rect(view: Vector2) -> Rect2:
	var s := scale_for(view)
	var edge := margin(view)
	return Rect2(edge, view.y - edge - 90.0 * s, 400.0 * s, 90.0 * s)


static func quick_rect(view: Vector2, count: int) -> Rect2:
	var s := scale_for(view)
	var left := vitals_rect(view).end.x + 12.0 * s
	return Rect2(left, view.y - margin(view) - 79.0 * s,
		maxf(float(count) * 56.0 - 6.0, 0.0) * s, 79.0 * s)


static func weapon_card(view: Vector2) -> Rect2:
	var s := scale_for(view)
	var edge := margin(view)
	return Rect2(view.x - edge - 258.0 * s, view.y - edge - 130.0 * s,
		258.0 * s, 102.0 * s)


static func weapon_area(view: Vector2) -> Rect2:
	var card := weapon_card(view)
	var s := scale_for(view)
	return Rect2(card.position - Vector2(0.0, 70.0 * s), Vector2(card.size.x, 200.0 * s))


static func action_lane(view: Vector2) -> Rect2:
	var edge := margin(view)
	var width := minf(view.x - edge * 2.0, 620.0 * scale_for(view))
	return Rect2((view.x - width) * 0.5, view.y - edge - 131.0 * scale_for(view), width, 0.0)
