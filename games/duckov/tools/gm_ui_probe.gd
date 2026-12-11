extends Node3D
## GM 面板布局探针：小地图必须落在左上 HUD 下方、GM 面板必须留在右侧 430 px
## 内，所有按钮行都要在面板宽度里折行，不能把文字裁出屏幕。
##
## 用法（--w / --h 可省略，默认 1280×720）：
##   godot --path D:\GodotProject\warducks res://games/duckov/tools/gm_ui_probe.tscn -- --w=1920 --h=1080
## 产物：games/duckov/tools/_gm_ui_<宽>x<高>_top.png
##       games/duckov/tools/_gm_ui_<宽>x<高>_v2.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 90
const SHOT_DIR := "res://games/duckov/tools"
const EXPECT_MINI := Rect2(16.0, 100.0, 176.0, 176.0)

## 给固定分辨率的验收场景用；命令行 --w/--h 仍会覆盖这两个值。
@export var probe_width := 0
@export var probe_height := 0

var _w := 1280
var _h := 720
var _tag := "1280x720"
var _vp: SubViewport = null
var _game: Node = null
var _panel: GmPanel = null
var _map: MapHud = null
var _scroll: ScrollContainer = null
var _ok := 0
var _failed := 0
var _report: Array[String] = []


func _ready() -> void:
	_parse_args()
	_vp = SubViewport.new()
	_vp.size = Vector2i(_w, _h)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await _wait(WARMUP)

	_panel = _find_panel(_game)
	_map = _find_map(_game)
	_check("找到 GM 面板", _panel != null)
	_check("找到小地图", _map != null)
	if _panel == null or _map == null:
		_finish()
		return
	if not _panel.visible:
		_panel._toggle()
	await _wait(10)

	_scroll = _find_scroll(_panel)
	_check("GM 面板有 ScrollContainer", _scroll != null)
	var root := _panel.get_child(0) as Control
	_check("GM 面板根容器是 Control", root != null)
	if root == null:
		_finish()
		return

	_check_layout(root, "顶部")
	_save("top")

	_scroll_to(_panel, "后勤 v2")
	await _wait(6)
	_check_layout(root, "后勤 v2")
	_check_long_row_wrapped()
	_save("v2")
	_check_mini_click()
	_finish()


func _check_layout(root: Control, where: String) -> void:
	var panel_rect := root.get_global_rect()
	var view_rect := Rect2(Vector2.ZERO, Vector2(_w, _h))
	var map_rect := _map_rect()
	_check("%s：面板右边缘在视口内" % where,
		panel_rect.end.x <= view_rect.end.x + 0.5,
		"panel=%s view=%s" % [str(panel_rect), str(view_rect)])
	_check("%s：面板左边缘在视口内" % where,
		panel_rect.position.x >= -0.5, "panel=%s" % str(panel_rect))
	_check("%s：小地图位置为左上 HUD 下方" % where,
		map_rect.position.distance_to(EXPECT_MINI.position) < 0.01 \
			and map_rect.size.distance_to(EXPECT_MINI.size) < 0.01,
		"mini=%s" % str(map_rect))
	_check("%s：小地图与 GM 面板不重叠" % where,
		not panel_rect.intersects(map_rect),
		"panel=%s mini=%s" % [str(panel_rect), str(map_rect)])

	var buttons := _buttons(_panel)
	var bad := 0
	var first_bad := ""
	for b in buttons:
		var r := b.get_global_rect()
		if r.end.x > panel_rect.end.x + 0.5 \
				or r.position.x < panel_rect.position.x - 0.5:
			bad += 1
			if first_bad == "":
				first_bad = "%s @ %s" % [b.text, str(r)]
	_check("%s：%d 个按钮都在面板横向范围" % [where, buttons.size()],
		bad == 0, "越界 %d 个，首个 %s" % [bad, first_bad])
	if _scroll != null:
		_check("%s：没有横向滚动条" % where,
			not _scroll.get_h_scroll_bar().visible)


func _check_long_row_wrapped() -> void:
	var b := _find_button(_panel, "需求板摘要")
	_check("找到后勤 v2「需求板摘要」", b != null)
	if b == null:
		return
	var row := _flow_parent(b)
	_check("「需求板摘要」在 HFlowContainer 行内", row != null)
	if row == null:
		return
	var lines := row.get_line_count()
	_check("后勤 v2 五行已自动折行", lines >= 2, "lines=%d" % lines)
	var row_rect := row.get_global_rect()
	var bad := 0
	for c in row.get_children():
		var ctrl := c as Control
		if ctrl != null and ctrl.get_global_rect().end.x > row_rect.end.x + 0.5:
			bad += 1
	_check("折行后按钮不超出所在行", bad == 0, "越界 %d 个" % bad)


## 小地图从右上搬到左前后，点击命中框也必须跟着走；否则玩家点左图没反应，
## 而右上原来那块空位反而会弹大地图。
func _check_mini_click() -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = _map_rect().get_center()
	_map._route_input(ev)
	_check("点击左上小地图能打开大地图", MapHud.is_open,
		"click=%s" % str(ev.position))
	_map._close()
	_check("大地图能正常收起", not MapHud.is_open)


func _map_rect() -> Rect2:
	var origin := _map.get_global_rect().position
	var local := _map._mini_rect()
	return Rect2(origin + local.position, local.size)


func _buttons(root: Node) -> Array[Button]:
	var out: Array[Button] = []
	_collect_buttons(root, out)
	return out


func _collect_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect_buttons(c, out)


func _flow_parent(node: Node) -> HFlowContainer:
	var cur := node.get_parent()
	while cur != null:
		if cur is HFlowContainer:
			return cur as HFlowContainer
		cur = cur.get_parent()
	return null


func _scroll_to(root: Node, needle: String) -> void:
	if _scroll == null:
		return
	var label := _find_label(root, needle)
	if label == null:
		return
	var want := int(label.get_global_rect().position.y
		- _scroll.get_global_rect().position.y) + _scroll.scroll_vertical - 4
	_scroll.scroll_vertical = maxi(want, 0)


func _find_panel(root: Node) -> GmPanel:
	if root is GmPanel:
		return root as GmPanel
	for c in root.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _find_map(root: Node) -> MapHud:
	if root is MapHud:
		return root as MapHud
	for c in root.get_children():
		var found := _find_map(c)
		if found != null:
			return found
	return null


func _find_scroll(root: Node) -> ScrollContainer:
	for c in root.get_children():
		if c is ScrollContainer:
			return c as ScrollContainer
		var found := _find_scroll(c)
		if found != null:
			return found
	return null


func _find_label(root: Node, needle: String) -> Label:
	if root is Label and (root as Label).text.contains(needle):
		return root as Label
	for c in root.get_children():
		var found := _find_label(c, needle)
		if found != null:
			return found
	return null


func _find_button(root: Node, text: String) -> Button:
	if root is Button and (root as Button).text == text:
		return root as Button
	for c in root.get_children():
		var found := _find_button(c, text)
		if found != null:
			return found
	return null


func _save(suffix: String) -> void:
	if _vp == null:
		return
	var img := _vp.get_texture().get_image()
	if img == null or img.is_empty():
		_check("截图 %s 有渲染结果" % suffix, false)
		return
	var path := "%s/_gm_ui_%s_%s.png" % [SHOT_DIR, _tag, suffix]
	var err := img.save_png(path)
	_check("截图 %s 已保存" % suffix, err == OK, "err=%d %s" % [err, path])
	print("[gm-ui] shot=%s" % path)


func _check(label: String, cond: bool, detail: String = "") -> void:
	var line := ""
	if cond:
		_ok += 1
		line = "PASS %s" % label
	else:
		_failed += 1
		line = "FAIL %s%s" % [label, (" | " + detail) if detail != "" else ""]
	_report.append(line)
	print("[gm-ui] %s" % line)


func _finish() -> void:
	var summary := "RESULT %dx%d checks=%d failed=%d" % [_w, _h, _ok, _failed]
	_report.append(summary)
	print("[gm-ui] %s" % summary)
	var path := "%s/_gm_ui_%s.log" % [SHOT_DIR, _tag]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_report) + "\n")
		f.close()
		print("[gm-ui] log=%s" % path)
	get_tree().quit(0 if _failed == 0 else 1)


func _parse_args() -> void:
	if probe_width > 0:
		_w = probe_width
	if probe_height > 0:
		_h = probe_height
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--w="):
			_w = int(a.trim_prefix("--w="))
		elif a.begins_with("--h="):
			_h = int(a.trim_prefix("--h="))
	_tag = "%dx%d" % [_w, _h]


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame
