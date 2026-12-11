extends RefCounted
## Raster relief supplies terrain only. Screen-space paths keep their world
## width and antialiasing at every map scale, including the minimap.
const ASSETS := "res://games/duckov/data/levels/forkland_map/"
const MANIFEST := preload("res://games/duckov/data/levels/forkland_map/layers.tres")
const BASE_ROAD := Color("#ebe3c5")
const STREET_ROAD := Color("#edc78e")
const ROAD_EDGE := Color("#3a4334")
const JOIN_TOLERANCE := 0.40

class JoinTint:
	var bounds := Rect2()
	var shapes: Array[PackedVector2Array]
	var at := Vector2()
	var inward := Vector2()
	var fade_start := 0.0
	var fade_length := 0.0
	var host_ink: Color

class Route:
	var points := PackedVector2Array()
	var bounds := Rect2()
	var width := 0.0
	var ink: Color
	var surface: Array[PackedVector2Array]
	var shoulder: Array[PackedVector2Array]
	var joins: Array[JoinTint] = []

var world := Rect2()
var overview: Texture2D
var detail_rect := Rect2()
var detail: Texture2D
var routes: Array[Route] = []
var street_count := 0

func load_map(streets: Array) -> bool:
	var doc: Variant = MANIFEST.data
	if not doc is Dictionary:
		return false
	world = _rect(doc.world)
	detail_rect = _rect(doc.detail)
	if not world.has_area() or not world.encloses(detail_rect) or not detail_rect.has_area():
		return false
	overview = _load_texture(str(doc.overview_texture))
	detail = _load_texture(str(doc.detail_texture))
	if overview == null or detail == null:
		return false
	for base: Dictionary in doc.roads:
		_add_route(base.points, float(base.width), Color.from_string(base.color, BASE_ROAD))
	for street: Array in streets:
		_add_route(street[1], float(street[0]), STREET_ROAD)
		street_count += 1
	_prepare_junctions()
	return not routes.is_empty()

func draw(canvas: CanvasItem, clip: Rect2, project: Transform2D) -> void:
	var inverse := project.affine_inverse()
	var top_left := inverse * clip.position
	var view := Rect2(top_left, inverse * clip.end - top_left)
	_draw_detail(canvas, view, project)
	_draw_routes(canvas, view, project)

func _draw_detail(canvas: CanvasItem, view: Rect2, project: Transform2D) -> void:
	var opacity := smoothstep(0.65, 1.35, project.x.x)
	var visible := detail_rect.intersection(view)
	if opacity <= 0.0 or not visible.has_area():
		return
	var px_per_meter := detail.get_size() / detail_rect.size
	var src := Rect2((visible.position - detail_rect.position) * px_per_meter, visible.size * px_per_meter)
	var screen := Rect2(project * visible.position, visible.size * Vector2(project.x.x, project.y.y))
	canvas.draw_texture_rect_region(detail, screen, src, Color(1, 1, 1, opacity))

func _draw_routes(canvas: CanvasItem, view: Rect2, project: Transform2D) -> void:
	var ppm := project.x.x
	# At detail scales, clip the road's surface rather than its centerline.
	# This lets roads continue all the way to the edge of the minimap.
	if ppm >= 1.2:
		_draw_road_surfaces(canvas, view, project)
		return
	var paths: Array[Dictionary] = []
	for route in routes:
		if not route.bounds.intersects(view, true):
			continue
		var line_px := maxf(1.0, route.width * ppm)
		var casing_px := line_px + clampf(line_px * 0.32, 0.8, 3.2)
		# Keep the stroke inside the atlas window, even for a wide, oblique road.
		var inside := view.grow(-0.5 * (casing_px + 1.0) / ppm)
		if not inside.has_area():
			continue
		var boundary := PackedVector2Array([inside.position,
			Vector2(inside.end.x, inside.position.y), inside.end, Vector2(inside.position.x, inside.end.y)])
		var segments := Geometry2D.intersect_polyline_with_polygon(route.points, boundary)
		for segment in segments:
			if segment.size() > 1:
				paths.append({"points": project * segment, "line": line_px, "casing": casing_px, "ink": route.ink})
	# All casings first, so connected roads meet without a dark seam at a junction.
	for path in paths:
		canvas.draw_polyline(path.points, ROAD_EDGE, path.casing, true)
	paths.reverse()
	for path in paths:
		canvas.draw_polyline(path.points, path.ink, path.line, true)

func _draw_road_surfaces(canvas: CanvasItem, view: Rect2, project: Transform2D) -> void:
	var clip := PackedVector2Array([view.position, Vector2(view.end.x, view.position.y),
		view.end, Vector2(view.position.x, view.end.y)])
	var visible: Array[Route] = []
	for route in routes:
		if route.bounds.grow(route.width + 0.6).intersects(view, true):
			visible.append(route)
	for route in visible:
		_draw_ribbons(canvas, route.shoulder, clip, project, ROAD_EDGE)
	# Paint receiving roads over their branches after laying the common edge.
	visible.reverse()
	for route in visible:
		_draw_ribbons(canvas, route.surface, clip, project, route.ink)
		for join in route.joins:
			if join.bounds.intersects(view):
				_draw_join_tint(canvas, route, join, clip, project)

static func _draw_ribbons(canvas: CanvasItem, shapes: Array[PackedVector2Array],
		clip: PackedVector2Array, project: Transform2D, ink: Color) -> void:
	for shape in shapes:
		for part in Geometry2D.intersect_polygons(shape, clip):
			var screen := project * part
			if screen.size() >= 3 and not Geometry2D.triangulate_polygon(screen).is_empty():
				canvas.draw_colored_polygon(screen, ink)
				screen.append(screen[0])
				canvas.draw_polyline(screen, ink, 1.0, true)

static func _draw_join_tint(canvas: CanvasItem, route: Route, join: JoinTint,
		clip: PackedVector2Array, project: Transform2D) -> void:
	for shape in join.shapes:
		for part in Geometry2D.intersect_polygons(shape, clip):
			var screen := project * part
			if screen.size() < 3 or Geometry2D.triangulate_polygon(screen).is_empty():
				continue
			var colors := PackedColorArray()
			for p: Vector2 in part:
				var d := (p - join.at).dot(join.inward)
				var t := clampf((d - join.fade_start) / join.fade_length, 0.0, 1.0)
				colors.append(join.host_ink.lerp(route.ink, t))
			canvas.draw_polygon(screen, colors)
			screen.append(screen[0])
			colors.append(colors[0])
			canvas.draw_polyline_colors(screen, colors, 1.0, true)

func _prepare_junctions() -> void:
	# Layout order goes from original network to outer links to local streets.
	# Only shade a branch toward a receiving road that the endpoint actually meets.
	for i in routes.size():
		var branch := routes[i]
		for start: bool in [true, false]:
			var at := branch.points[0] if start else branch.points[-1]
			var host: Route = null
			var distance := JOIN_TOLERANCE
			for j in range(i):
				var candidate := routes[j]
				if not candidate.bounds.grow(distance).has_point(at):
					continue
				for k in range(1, candidate.points.size()):
					var on_host := Geometry2D.get_closest_point_to_segment(at,
						candidate.points[k - 1], candidate.points[k])
					var next := on_host.distance_to(at)
					if next < distance:
						distance = next
						host = candidate
			if host != null and not host.ink.is_equal_approx(branch.ink):
				_add_join_tint(branch, host, at, start)

static func _add_join_tint(branch: Route, host: Route, at: Vector2, start: bool) -> void:
	var join := JoinTint.new()
	join.at = at
	join.inward = (branch.points[1] - at).normalized() if start else (branch.points[-2] - at).normalized()
	join.fade_start = host.width * 0.5
	join.fade_length = branch.width * 1.6
	join.host_ink = host.ink
	var side := join.inward.orthogonal() * (branch.width + host.width)
	# Separate the solid tip from the gradient so polygon triangulation does not
	# interpolate past the intended fade on the outer rim of the mouth.
	var back := at - join.inward * (branch.width + 0.5)
	var middle := at + join.inward * join.fade_start
	var end := middle + join.inward * join.fade_length
	join.bounds = Rect2(back - side, Vector2.ZERO)
	for band: PackedVector2Array in [
		PackedVector2Array([back - side, back + side, middle + side, middle - side]),
		PackedVector2Array([middle - side, middle + side, end + side, end - side]),
	]:
		for p in band:
			join.bounds = join.bounds.expand(p)
		for shape in branch.surface:
			join.shapes.append_array(Geometry2D.intersect_polygons(shape, band))
	if not join.shapes.is_empty():
		branch.joins.append(join)

func _add_route(data: Array, width: float, ink: Color) -> void:
	var route := Route.new()
	for pair: Array in data:
		var p := Vector2(float(pair[0]), float(pair[1]))
		if route.points.is_empty():
			route.bounds = Rect2(p, Vector2.ZERO)
		elif route.points[-1].distance_squared_to(p) < 0.000001:
			continue
		else:
			route.bounds = route.bounds.expand(p)
		route.points.append(p)
	if route.points.size() >= 2:
		route.width = width
		route.ink = ink
		route.surface = Geometry2D.offset_polyline(route.points, width * 0.5,
			Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
		route.shoulder = Geometry2D.offset_polyline(route.points, width * 0.5 + 0.30,
			Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
		routes.append(route)

static func _load_texture(name: String) -> Texture2D:
	var image := load(ASSETS.path_join(name.get_basename() + ".res")) as Image
	if image == null or image.is_empty():
		return null
	var mipped := image.duplicate() as Image
	mipped.generate_mipmaps()
	return ImageTexture.create_from_image(mipped)

static func _rect(v: Array) -> Rect2:
	return Rect2(float(v[0]), float(v[1]), float(v[2]), float(v[3]))
