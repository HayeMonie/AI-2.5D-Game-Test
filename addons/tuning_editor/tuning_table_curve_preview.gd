@tool
extends VBoxContainer
## TuningTable Inspector 的只读曲线预览。
##
## 只读 `defaults` 里的数据，不改资源、不接管原生 Dictionary 编辑器。
## 支持 `[[x, y], ...]`、`[Vector2, ...]` 和普通数值数组。

const REFRESH_INTERVAL := 0.2
const ROW_HEIGHT := 190.0

var _target: Object = null
var _refresh_left := 0.0
var _last_curves: Array[Dictionary] = []


func _ready() -> void:
	add_theme_constant_override("separation", 8)
	set_process(true)
	refresh_now()
	visibility_changed.connect(_on_visibility_changed)


func set_target(object: Object) -> void:
	_target = object
	refresh_now()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_refresh_left -= delta
	if _refresh_left <= 0.0:
		refresh_now()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		refresh_now()


func refresh_now() -> void:
	_refresh_left = REFRESH_INTERVAL
	var curves := _collect_curves()
	print("[tuning_editor] TuningTable 曲线识别数量：%d" % curves.size())
	if curves == _last_curves:
		return
	_last_curves = curves
	_rebuild(curves)


func _collect_curves() -> Array[Dictionary]:
	var curves: Array[Dictionary] = []
	if _target == null or not _target.has_method("merged"):
		return curves
	var defaults: Variant = _target.get("defaults")
	if typeof(defaults) != TYPE_DICTIONARY:
		return curves

	for key: Variant in defaults:
		var spec := _curve_spec(defaults[key])
		if spec.is_empty():
			continue
		spec["name"] = String(key)
		curves.append(spec)
	return curves


func _curve_spec(value: Variant) -> Dictionary:
	match typeof(value):
		TYPE_ARRAY:
			return _curve_spec_from_array(value as Array)
		TYPE_PACKED_VECTOR2_ARRAY:
			var packed := value as PackedVector2Array
			if packed.size() >= 2:
				var pts: Array[Vector2] = []
				for p: Vector2 in packed:
					pts.append(p)
				return _make_spec(pts)
		_:
			pass
	return {}


func _curve_spec_from_array(value: Array) -> Dictionary:
	if value.size() < 2:
		return {}

	# 优先支持显式二维点：[[x, y], ...] 或 [Vector2, ...]。
	var points: Array[Vector2] = []
	var explicit := true
	for item: Variant in value:
		match typeof(item):
			TYPE_VECTOR2:
				var v2 := item as Vector2
				points.append(Vector2(v2.x, v2.y))
			TYPE_ARRAY:
				var pair := item as Array
				if pair.size() != 2 or not _is_number(pair[0]) or not _is_number(pair[1]):
					explicit = false
					break
				points.append(Vector2(float(pair[0]), float(pair[1])))
			_:
				explicit = false
				break
	if explicit:
		return _make_spec(points)

	# 普通数值数组按索引作 x、数值作 y。
	points.clear()
	var numeric := true
	for item: Variant in value:
		if not _is_number(item):
			numeric = false
			break
		points.append(Vector2(points.size(), float(item)))
	if numeric:
		return _make_spec(points)
	return {}


func _make_spec(points: Array[Vector2]) -> Dictionary:
	var xs: Array[float] = []
	var ys: Array[float] = []
	for p: Vector2 in points:
		xs.append(p.x)
		ys.append(p.y)
	var x_min := xs.min()
	var x_max := xs.max()
	var y_min := ys.min()
	var y_max := ys.max()
	if is_equal_approx(x_min, x_max):
		x_max = x_min + 1.0
	if is_equal_approx(y_min, y_max):
		y_max = y_min + 1.0
	return {
		"points": points,
		"x_min": x_min,
		"x_max": x_max,
		"y_min": y_min,
		"y_max": y_max,
	}


func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT


func _rebuild(curves: Array[Dictionary]) -> void:
	for child: Node in get_children():
		child.queue_free()
	visible = true
	var title := Label.new()
	title.text = "defaults 曲线预览"
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Color(0.85, 0.9, 1.0))
	add_child(title)

	if curves.is_empty():
		var empty := Label.new()
		empty.text = "未识别到可绘制的数组"
		empty.add_theme_color_override("font_color", Color(0.7, 0.7, 0.75))
		add_child(empty)
		return

	for curve: Dictionary in curves:
		add_child(_make_row(curve))


func _make_row(curve: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var points: Array[Vector2] = curve["points"]
	var name_label := Label.new()
	name_label.text = String(curve["name"])
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.add_theme_color_override("font_color", Color(0.75, 0.82, 0.92))
	box.add_child(name_label)

	var range_label := Label.new()
	range_label.text = "%d 点 · x %.3g~%.3g · y %.3g~%.3g" % [
		points.size(), curve["x_min"], curve["x_max"], curve["y_min"], curve["y_max"],
	]
	range_label.add_theme_font_size_override("font_size", 11)
	range_label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	box.add_child(range_label)

	var row := CurveRow.new()
	row.points = points
	row.x_min = curve["x_min"]
	row.x_max = curve["x_max"]
	row.y_min = curve["y_min"]
	row.y_max = curve["y_max"]
	row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(row)
	return box


class CurveRow extends Control:
	var points: Array[Vector2] = []
	var x_min := 0.0
	var x_max := 1.0
	var y_min := 0.0
	var y_max := 1.0

	func _draw() -> void:
		var panel := Color(0.12, 0.14, 0.18, 0.82)
		var grid := Color(1.0, 1.0, 1.0, 0.09)
		var line := Color(0.35, 0.72, 1.0)
		var point := Color(0.88, 0.95, 1.0)
		var text := Color(0.62, 0.68, 0.78)
		var font := ThemeDB.fallback_font

		draw_rect(Rect2(Vector2.ZERO, size), panel, true)
		var pad_left := 42.0
		var pad_right := 12.0
		var pad_top := 10.0
		var pad_bottom := 18.0
		var graph_size := size - Vector2(pad_left + pad_right, pad_top + pad_bottom)
		if graph_size.x <= 1.0 or graph_size.y <= 1.0 or points.size() < 2:
			return

		for i: int in range(5):
			var fy := pad_top + graph_size.y * i / 4.0
			draw_line(Vector2(pad_left, fy), Vector2(size.x - pad_right, fy), grid)
		for i: int in range(5):
			var fx := pad_left + graph_size.x * i / 4.0
			draw_line(Vector2(fx, pad_top), Vector2(fx, size.y - pad_bottom), grid)

		var mapped: PackedVector2Array = []
		for p: Vector2 in points:
			var tx := (p.x - x_min) / maxf(x_max - x_min, 0.000001)
			var ty := (p.y - y_min) / maxf(y_max - y_min, 0.000001)
			mapped.append(Vector2(pad_left + tx * graph_size.x, pad_top + (1.0 - ty) * graph_size.y))
		draw_polyline(mapped, line, 2.0, true)
		for p: Vector2 in mapped:
			draw_circle(p, 3.0, point)

		draw_string(font, Vector2(4.0, pad_top + 10.0), "%.3g" % y_max, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, text)
		draw_string(font, Vector2(4.0, size.y - pad_bottom), "%.3g" % y_min, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, text)
		draw_string(font, Vector2(pad_left, size.y - 4.0), "%.3g" % x_min, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, text)
		draw_string(font, Vector2(size.x - pad_right - 36.0, size.y - 4.0), "%.3g" % x_max, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, text)
