class_name QuestToast
extends Control
## 任务提示（U-10 的"提示"半边）：接取 / 完成 / 失败 / 放弃时，
## 顶部（区域提示下面）弹一条短通知，3 秒淡出。
## 日志本体在 TraderPanel 的任务日志页，这里只做事件提醒。

const LIFE := 3.0
const MAX_TOASTS := 3
const FONT_SIZE := 17

var _toasts: Array[Dictionary] = []


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE


func setup(qs: QuestService) -> void:
	if qs == null:
		return
	if not qs.quest_changed.is_connected(_on_changed):
		qs.quest_changed.connect(_on_changed)


func _on_changed(id: int, state: int) -> void:
	var q := QuestRegistry.by_id(id)
	var title := "任务 #%d" % id if q == null else q.label()
	push("%s：%s" % [title, QuestDefs.state_name(state)],
		QuestDefs.state_color(state))


func push(text: String, col: Color) -> void:
	_toasts.append({"text": text, "t": 0.0, "col": col})
	while _toasts.size() > MAX_TOASTS:
		_toasts.pop_front()
	queue_redraw()


func _process(delta: float) -> void:
	if _toasts.is_empty():
		if visible:
			visible = false
		return
	visible = true
	var left := false
	for t in _toasts:
		t["t"] = float(t["t"]) + delta
		if float(t["t"]) < LIFE:
			left = true
	if not left:
		_toasts.clear()
	queue_redraw()


func _draw() -> void:
	if _toasts.is_empty():
		return
	var font: Font = DuckovSkin.THEME.default_font
	var vp := get_viewport()
	var vs := vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	var y := 178.0
	for t in _toasts:
		var age := float(t["t"])
		if age >= LIFE:
			continue
		var a := 1.0 if age < LIFE - 0.6 else (LIFE - age) / 0.6
		var text := str(t["text"])
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			FONT_SIZE).x
		var col: Color = t["col"]
		var box := Rect2((vs.x - w) * 0.5 - 14.0, y, w + 28.0, 28.0)
		draw_rect(box, Color(0.04, 0.05, 0.08, 0.72 * a))
		draw_rect(box, Color(col.r, col.g, col.b, 0.85 * a), false, 1.0)
		draw_string(font, box.position + Vector2(14.0, 20.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE,
			Color(col.r, col.g, col.b, a))
		y += 34.0
