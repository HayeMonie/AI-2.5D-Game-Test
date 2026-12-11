extends CanvasLayer
## 成就解锁弹条。由 EngRuntime 创建，挂在独立 CanvasLayer 上。

var _label: Label = null
var _panel: PanelContainer = null
var _queue: Array[Dictionary] = []
var _showing := false
var _persistent := false


func _ready() -> void:
	layer = 40
	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_panel.position = Vector2(-230, 24)
	_panel.custom_minimum_size = Vector2(460, 64)
	_panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	_panel.add_child(box)
	var title := Label.new()
	title.text = "成就解锁"
	title.add_theme_font_size_override("font_size", 13)
	title.modulate = Color(1.0, 0.82, 0.28)
	box.add_child(title)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 20)
	box.add_child(_label)


func show_achievement(data: Dictionary) -> void:
	_queue.append(data.duplicate(true))
	if not _showing:
		_next()


func show_persistent(data: Dictionary) -> void:
	_persistent = true
	_label.text = "★ %s" % str(data.get("name", data.get("id", "成就")))
	_panel.modulate.a = 1.0
	_showing = true


func _next() -> void:
	if _queue.is_empty():
		_showing = false
		return
	_showing = true
	var d: Dictionary = _queue.pop_front() as Dictionary
	_label.text = "★ %s" % str(d.get("name", d.get("id", "成就")))
	var tw := create_tween()
	tw.tween_property(_panel, "modulate:a", 1.0, 0.25)
	tw.tween_interval(2.8)
	tw.tween_property(_panel, "modulate:a", 0.0, 0.4)
	tw.tween_callback(_next)
