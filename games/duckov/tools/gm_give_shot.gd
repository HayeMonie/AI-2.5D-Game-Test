extends Node3D
## GM.6 自定义物品发放肉眼验收：真实 main 场景、真实 GM 面板。
## 产物：
##   docs/04_开发报告/GM截图/GM.6_自定义物品发放_入口.png
##   docs/04_开发报告/GM截图/GM.6_自定义物品发放_结果.png
##   docs/04_开发报告/GM截图/GM.6_自定义物品发放_未授权隐藏.png

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const VIEW := Vector2i(1280, 720)
const OUT_DIR := "res://docs/04_开发报告/GM截图"
const WARMUP := 140

var _vp: SubViewport = null
var _game: Node = null
var _panel: GmPanel = null
var _scroll: ScrollContainer = null
var _frames := 0
var _done := false


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_vp = SubViewport.new()
	_vp.size = VIEW
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = MAIN.instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames < WARMUP:
		return
	if _panel == null:
		_panel = _find(_game, func(n: Node) -> bool: return n is GmPanel) as GmPanel
		if _panel == null:
			return
		_panel._toggle()
		_scroll = _find(_panel, func(n: Node) -> bool: return n is ScrollContainer) as ScrollContainer
	if _frames == WARMUP + 4:
		_panel._give_search.text = "ammo_ar_1"
		_panel._fill_give_items()
		_panel._give_item_opt.select(0)
		_panel._give_count.value = 483.0
		_panel._fill_give_targets()
		_scroll_to_section()
		_panel._paint_toggles()
		return
	if _frames == WARMUP + 10:
		_save("GM.6_自定义物品发放_入口.png")
		var rep := _panel._grant_custom_item()
		print("[gm-give-shot] grant=%s" % str(rep))
		return
	if _frames == WARMUP + 18:
		_save("GM.6_自定义物品发放_结果.png")
		_panel._apply_give_access(false)
		return
	if _frames == WARMUP + 24:
		_save("GM.6_自定义物品发放_未授权隐藏.png")
		_done = true
		get_tree().quit(0)


func _scroll_to_section() -> void:
	if _scroll == null or _panel == null:
		return
	var label := _find(_panel, func(n: Node) -> bool:
		return n is Label and (n as Label).text.contains("GM 自定义物品发放")) as Label
	if label == null:
		return
	var want := int(label.get_global_rect().position.y
		- _scroll.get_global_rect().position.y) + _scroll.scroll_vertical - 90
	_scroll.scroll_vertical = maxi(want, 0)


func _save(name: String) -> void:
	var img := _vp.get_texture().get_image()
	if img == null or img.is_empty():
		print("[gm-give-shot] %s 没有渲染结果" % name)
		return
	var path := OUT_DIR + "/" + name
	print("[gm-give-shot] %s err=%d" % [path, img.save_png(path)])


func _find(node: Node, ok: Callable) -> Node:
	if ok.call(node):
		return node
	for c in node.get_children():
		var found := _find(c, ok)
		if found != null:
			return found
	return null
