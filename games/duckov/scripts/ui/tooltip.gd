class_name TooltipLayer
extends CanvasLayer
const Card := preload("res://games/duckov/scripts/ui/item_hover_card.gd")
const Item := preload("res://games/duckov/scripts/item_data.gd")
const Defs := preload("res://games/duckov/scripts/item_defs.gd")
## 临时显示在物品上方，不获取鼠标焦点。跟随触发控件所属的视口。
const LAYER := 160
static var current: TooltipLayer = null
var _box: Card
var _source: WeakRef


func _ready() -> void:
	layer = LAYER
	current = self
	_box = Card.new()
	add_child(_box)
	hide()
	set_process(false)


func _exit_tree() -> void:
	if current == self:
		current = null


## 保留只读的文本导出入口；卡片本身按区域排版。
static func item_lines(d: Item) -> Array[String]:
	var lines: Array[String] = []
	if d == null:
		return lines
	lines.append(d.display_label())
	lines.append("%s │ %s" % [Defs.category_name(d.category), d.quality_name()])
	lines.append("价格 %d · 重量 %.2f kg" % [d.value, d.weight])
	lines.append_array(Card.item_stats(d))
	if not d.description.is_empty():
		lines.append(d.description)
	return lines


static func show_item(tree: SceneTree, d: Item, extra: Array[String] = [], source: Control = null) -> void:
	if d == null:
		hide_tip(tree)
		return
	var t := ensure(tree, source)
	if t != null:
		t._box.present_item(d, extra)
		t._open(source)


static func show_lines(tree: SceneTree, head: String, lines: Array[String]) -> void:
	var t := ensure(tree)
	if t != null and not lines.is_empty():
		t._box.present_text(head, lines)
		t._open(null)


func _open(source: Control) -> void:
	_source = weakref(source) if source != null else null
	show()
	set_process(true)
	_process(0.0)


static func hide_tip(tree: SceneTree) -> void:
	var t := of(tree)
	if t != null:
		t.hide()
		t._source = null
		t.set_process(false)


static func of(tree: SceneTree) -> TooltipLayer:
	return current if is_instance_valid(current) and current.get_tree() == tree else null


static func ensure(tree: SceneTree, source: Control = null) -> TooltipLayer:
	if tree == null:
		return null
	var vp := source.get_viewport() if source != null else tree.root as Viewport
	var t := of(tree)
	if t != null and t.get_viewport() == vp:
		return t
	if t != null:
		t.hide()
		t.queue_free()
	var host: Node = tree.current_scene
	if host == null or host.get_viewport() != vp:
		host = vp
	t = TooltipLayer.new()
	host.add_child(t)
	return t


func _process(_delta: float) -> void:
	if _source != null:
		var origin := _source.get_ref() as Control
		if not is_instance_valid(origin) or not origin.is_visible_in_tree():
			hide_tip(get_tree())
			return
	var vp := get_viewport()
	_box.place_near(Rect2(vp.get_mouse_position(), Vector2.ZERO), vp.get_visible_rect(), true)
