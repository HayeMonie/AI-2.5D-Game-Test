extends "res://games/duckov/scripts/map_ui.gd"
## The standalone level uses the normal map input and coordinate conversions.
## Its cartography shows only the terrain and the buildings in this scene.
const LevelMapResource := preload("res://games/duckov/scripts/level_map.gd")
const Ground := preload("res://games/duckov/scripts/level/forkland_mvp_ground.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Hints := preload("res://games/duckov/scripts/ui/hint_broker.gd")
const PlayerScript := preload("res://games/duckov/scripts/player.gd")
const Cartography := preload("res://games/duckov/scripts/level/forkland_map_layers.gd")
const FORKLAND_HINT := "M / Esc 关闭  ·  滚轮缩放  ·  左键拖动  ·  右键看全图"
const FOCUS_ZOOM := 7.0
const DETAIL_ZOOM := 20.0
## One palette for building footprints, both legends and the cursor readout.
const BUILDING_TYPES := {
	"HOUSE01": ["民居", Color("#d6b48d")],
	"SHOP01": ["商铺", Color("#f08e72")],
	"CLINIC01": ["诊所", Color("#f5a8cf")],
	"MARKET01": ["集市摊棚", Color("#71d7c0")],
	"KIOSK01": ["便民亭", Color("#92bdff")],
	"WARE02": ["粮库", Color("#be9ce9")],
	"POWER01": ["配电房", Color("#f0dc70")],
	"GARAGE01": ["修理间", Color("#b4d477")],
}
const OTHER_BUILDING := ["其他建筑", Color("#cbbec0")]
const BUILDING_KEY_HEIGHT := 208.0
const OUTLINE := Color("#302c24")
const PLAYER := Color("#ffdc61")
const EDGE := Color("#768362")
const LABEL_SITES := ["C01", "C02", "C03", "C10"]

var _plots: Array[Dictionary] = []
var _layers := Cartography.new()
var _street_extent := Rect2()
var raid := false

func setup_forkland(actor: PlayerScript, placements: Array, streets: Array, start: Vector3) -> bool:
	if not _layers.load_map(streets):
		return false
	_map = LevelMapResource.new()
	_map.display_name = "岔口原野"
	_map.world_rect = _layers.world
	_tex = _layers.overview
	_map.texture_size = Vector2i(_tex.get_size())
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	set_tracked_player(actor)
	set_spawn(start)
	_title.text = "地图 · 岔口原野"
	_readout.add_theme_font_size_override("font_size", 14)
	for row: Dictionary in placements:
		var center := Ground.xz(row.p)
		var half := Vector2(float(row.w), float(row.d)) * 0.5
		var yaw := -deg_to_rad(float(row.yaw))
		var corners := PackedVector2Array()
		for corner: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]:
			corners.append(center + corner.rotated(yaw))
		var kind := str(row.ar)
		_plots.append({"id": row.id, "name": row.name, "center": center, "corners": corners, "kind": kind})
		_street_extent = Rect2(center, Vector2.ZERO) if _plots.size() == 1 else _street_extent.expand(center)
	_street_extent = _street_extent.grow(13.0)
	queue_redraw()
	return true

func bind_actor(actor: PlayerScript) -> void:
	set_tracked_player(actor)

func _open() -> void:
	super._open()
	_hint.text = FORKLAND_HINT
	var p := Vector2(_player.global_position.x, _player.global_position.z)
	var focus := _street_extent.expand(_map.spawn).get_center() if _street_extent.grow(80.0).has_point(p) else p
	_zoom = FOCUS_ZOOM
	_pan = (Vector2(0.5, 0.5) - _map.world_to_uv(Vector3(focus.x, 0.0, focus.y))) * _dest_size()
	_clamp_pan()

func _set_zoom(value: float, at: Vector2) -> void:
	# Keep the point under the cursor fixed while allowing block-level zoom.
	var world := _screen_to_world(at)
	_zoom = clampf(value, ZOOM_MIN, DETAIL_ZOOM)
	var d := _dest_size()
	var base := Rect2(_big_area().get_center() - d * 0.5, d)
	_pan = at - _map.world_to_rect_px(Vector3(world.x, 0.0, world.y), base)
	_clamp_pan()

func _mini_rect() -> Rect2:
	var s := Layout.scale_for(size)
	var edge := Layout.margin(size)
	var side := roundf(224.0 * s)
	return Rect2(size.x - edge - side, edge + roundf(31.0 * s), side, side)

func _draw_mini() -> void:
	if _tex == null or not is_instance_valid(_player):
		return
	var frame := _mini_rect()
	var content := _mini_content_rect()
	var title := Rect2(frame.position - Vector2(54, 24), Vector2(frame.size.x + 54.0, 21))
	Paint.sprite(self, &"minimap", frame)
	Paint.label(self, title, _map.display_name, 14, HORIZONTAL_ALIGNMENT_RIGHT)
	Hints.note(&"map.title", title)
	Hints.note(&"map.block", frame)
	var p := Vector2(_player.global_position.x, _player.global_position.z)
	var view := _map.mini_view(p, content, mini_meters())
	if view.is_empty():
		return
	var clip: Rect2 = view.dest
	draw_texture_rect_region(_tex, clip, view.src)
	# Project world X/Z through the same LevelMap window as the terrain.
	var scale := float(view.scale)
	var project := Transform2D(Vector2(scale, 0), Vector2(0, scale), clip.position - Vector2(view.world_origin) * scale)
	_draw_details(clip, project)
	if raid:
		_draw_safe_mini(content, view)
		_draw_stations(content, view, true)
	_draw_command_markers(content, view, true)
	_draw_position(content, project, 7.0)
	_north_mark(frame)
	var bar := Rect2(content.position.x, content.end.y - 18, content.size.x, 18)
	draw_rect(bar, Color("#16201cef"))
	var tip := "滚轮缩放 · 0 复位" if frame.has_point(get_local_mouse_position()) else "%.0f m · M 大地图" % mini_meters()
	Paint.label(self, bar.grow(-2), tip, 12, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_big() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#0e1512fa"))
	if _tex == null:
		return
	var area := _big_area()
	var dest := _dest_rect()
	var clip := dest.intersection(area)
	draw_rect(area, Color("#1a251d"))
	if not clip.has_area():
		return
	var tex := Vector2(_map.texture_size)
	var src := Rect2((clip.position - dest.position) / dest.size * tex, clip.size / dest.size * tex)
	draw_texture_rect_region(_tex, clip, src)
	draw_rect(clip, EDGE, false, 1.0)
	var s := dest.size / _map.world_rect.size
	var project := Transform2D(Vector2(s.x, 0), Vector2(0, s.y), dest.position - _map.world_rect.position * s)
	_draw_details(clip, project)
	if raid:
		_draw_zones_big(clip, dest)
		_draw_safe_big(clip, dest, s.x)
		_draw_stations(clip, dest, false)
	_draw_command_markers(clip, dest, false)
	_draw_position(clip, project, 10.0)
	_draw_labels(clip, project)
	_north_mark(clip)
	_draw_map_scale(clip, s.x)
	_draw_big_legend(area)

func _draw_details(clip: Rect2, project: Transform2D) -> void:
	_layers.draw(self, clip, project)
	for row in _plots:
		var footprint: PackedVector2Array = project * (row.corners as PackedVector2Array)
		var building: Array = BUILDING_TYPES.get(row.kind, OTHER_BUILDING)
		_draw_shape(footprint, clip, building[1], project.x.x >= 0.8)

func _draw_shape(points: PackedVector2Array, clip: Rect2, fill: Color, stroke: bool) -> void:
	var visible_part := _clip_poly(points, clip)
	# A footprint just touching an edge can clip down to a point or line.
	if visible_part.size() < 3 or Geometry2D.triangulate_polygon(visible_part).is_empty():
		return
	draw_colored_polygon(visible_part, fill)
	if stroke:
		visible_part.append(visible_part[0])
		draw_polyline(visible_part, OUTLINE, 1.0, true)

func _draw_position(clip: Rect2, project: Transform2D, radius: float) -> void:
	var spawn_at := project * _map.spawn
	if clip.grow(-7).has_point(spawn_at):
		_draw_spawn(spawn_at)
	if not is_instance_valid(_player):
		return
	var p := _player.global_position
	var at := project * Vector2(p.x, p.z)
	if clip.has_point(at):
		var safe := clip.grow(-radius * 1.5)
		if safe.has_area():
			at = at.clamp(safe.position, safe.end)
		var yaw := _player.get_facing_yaw()
		_draw_arrow(at, Vector2(sin(yaw), cos(yaw)), radius, PLAYER)

func _draw_labels(clip: Rect2, project: Transform2D) -> void:
	if _zoom < 3.0:
		var center := project * _street_extent.get_center()
		_map_tag(clip, center, "岔口集旧街", 100)
		return
	var busy: Array[Rect2] = []
	for row in _plots:
		if _zoom < 12.0 and row.id not in LABEL_SITES:
			continue
		var at := project * Vector2(row.center)
		var box := Rect2(at + Vector2(-42, -24), Vector2(84, 20))
		if not clip.encloses(box) or busy.any(func(placed: Rect2) -> bool: return placed.intersects(box)):
			continue
		Paint.label(self, box, str(row.name), 13, HORIZONTAL_ALIGNMENT_CENTER)
		busy.append(box)

func _map_tag(clip: Rect2, at: Vector2, title: String, width: float) -> void:
	var box := Rect2(at + Vector2(-width * 0.5, 14), Vector2(width, 24))
	if clip.encloses(box):
		draw_rect(box, Color("#212c24e6"))
		Paint.label(self, box, title, 13, HORIZONTAL_ALIGNMENT_CENTER)

func _north_mark(clip: Rect2) -> void:
	var box := Rect2(clip.position + Vector2(8, 7), Vector2(30, 22))
	if clip.encloses(box):
		draw_rect(box, Color("#17211ddb"))
		Paint.label(self, box, "北", 13, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_map_scale(clip: Rect2, pixels_per_meter: float) -> void:
	var meters := 0.0
	for step in SCALE_STEPS:
		if step * pixels_per_meter <= minf(165.0, clip.size.x - 32.0):
			meters = step
	if meters <= 0.0 or clip.size.y < 58.0:
		return
	var span := meters * pixels_per_meter
	var box := Rect2(clip.position.x + 8, clip.end.y - 44, maxf(62.0, span + 16.0), 36.0)
	draw_rect(box, Color("#17211deb"))
	var at := box.position + Vector2(8, 26)
	var end := at + Vector2(span, 0)
	draw_line(at, end, Paint.TEXT, 1.5, true)
	draw_line(at, at - Vector2(0, 5), Paint.TEXT, 1.5, true)
	draw_line(end, end - Vector2(0, 5), Paint.TEXT, 1.5, true)
	Paint.label(self, Rect2(box.position + Vector2(8, 3), Vector2(box.size.x - 16, 18)), "%.0f m" % meters, 12)

func _draw_big_legend(area: Rect2) -> void:
	var height := BUILDING_KEY_HEIGHT + (104.0 if raid else 55.0)
	var panel := Rect2(area.end.x + 22.0, area.position.y, ZONE_LEGEND_RESERVE - 32.0, height)
	_draw_key(panel)
	Paint.label(self, Rect2(panel.position + Vector2(13, BUILDING_KEY_HEIGHT + 3), Vector2(panel.size.x - 26, 22)),
		"岔口集旧街 · %d 处建筑" % _plots.size(), 14)
	Paint.label(self, Rect2(panel.position + Vector2(13, BUILDING_KEY_HEIGHT + 25), Vector2(panel.size.x - 26, 20)),
		"2,048 × 2,048 m", 13, HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)
	if raid:
		Paint.label(self, Rect2(panel.position + Vector2(13, BUILDING_KEY_HEIGHT + 47), Vector2(panel.size.x - 26, 20)),
			"蓝圈／橙圈 · 阵营安全区", 13, HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)
		Paint.label(self, Rect2(panel.position + Vector2(13, BUILDING_KEY_HEIGHT + 69), Vector2(panel.size.x - 26, 20)),
			"◆ 核心 · 送回己方安全区", 13, HORIZONTAL_ALIGNMENT_LEFT, Paint.MUTED)

func mini_legend_toggle_rect() -> Rect2:
	var frame := _mini_rect()
	return Rect2(frame.position - Vector2(58, 0), Vector2(52, 24))

func _draw_mini_legend() -> void:
	var toggle := mini_legend_toggle_rect()
	draw_rect(toggle, Color("#17211deb"))
	draw_rect(toggle, EDGE, false)
	Paint.label(self, toggle, "图例 L", 12, HORIZONTAL_ALIGNMENT_CENTER)
	if mini_legend_visible:
		var info := Rect2(toggle.end.x - 222, toggle.end.y + 4, 222, BUILDING_KEY_HEIGHT)
		_draw_key(info)
		Hints.note(&"map.legend", toggle.merge(info))
	else:
		Hints.note(&"map.legend", toggle)

func _draw_key(box: Rect2) -> void:
	draw_rect(box, Color("#17211df7"))
	draw_rect(box, EDGE, false)
	Paint.label(self, Rect2(box.position + Vector2(13, 9), Vector2(box.size.x - 26, 20)), "建筑类型", 14)
	var categories := BUILDING_TYPES.values()
	var column := (box.size.x - 24.0) * 0.5
	for i in categories.size():
		var at := box.position + Vector2(19 + (i % 2) * column, 42 + floorf(i * 0.5) * 22)
		var swatch := Rect2(at - Vector2(6, 5), Vector2(12, 10))
		draw_rect(swatch, categories[i][1])
		draw_rect(swatch, OUTLINE, false)
		Paint.label(self, Rect2(at + Vector2(13, -10), Vector2(column - 23, 20)), categories[i][0], 13)
	var separator := box.position + Vector2(12, 124)
	draw_line(separator, separator + Vector2(box.size.x - 24, 0), EDGE)
	var markers := box.position + Vector2(19, 141)
	draw_rect(Rect2(markers - Vector2(7, 3), Vector2(14, 6)), Cartography.STREET_ROAD)
	_draw_spawn(markers + Vector2(0, 23))
	_draw_arrow(markers + Vector2(0, 46), Vector2.UP, 6, PLAYER)
	var names := ["街巷", "原岔口", "当前位置"]
	for i in names.size():
		Paint.label(self, Rect2(markers + Vector2(13, 23 * i - 10), Vector2(box.size.x - 42, 20)),
			names[i], 13)

func _update_readout() -> void:
	var mouse := get_viewport().get_mouse_position()
	if not _big_area().intersection(_dest_rect()).has_point(mouse):
		_readout.text = ""
		return
	var w := _screen_to_world(mouse)
	var p := _player.global_position
	if _zoom >= 3.0:
		for row in _plots:
			if Geometry2D.is_point_in_polygon(w, row.corners):
				var building: Array = BUILDING_TYPES.get(row.kind, OTHER_BUILDING)
				_readout.text = "%s · %s   X %.0f  Z %.0f" % [row.name, building[0], w.x, w.y]
				return
	_readout.text = "X %.0f  Z %.0f  ·  距你 %.0f m" % [w.x, w.y, w.distance_to(Vector2(p.x, p.z))]
