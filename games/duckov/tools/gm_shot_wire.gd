extends Node3D
## GM 面板「接线六区」肉眼验收：跑真实 main，打开面板，把整列面板滚动着截成竖图。
## 面板是一整条 ScrollContainer，720 高看不全；离屏视口抻高会拿不到渲染结果，
## 所以改成每屏滚动 STEP 像素、逐屏裁右侧 430 宽那一条。
## 用法:
##   godot --headless --path D:\GodotProject\warducks res://games/duckov/tools/gm_shot_wire.tscn
## 产物：tools/_gm_wire_1.png ...（每屏一张，最后一张可能矮一些）

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const VIEW := Vector2i(1280, 720)
const PANEL_W := 430
const STEP := 660          ## 每屏滚动的距离，留一点重叠免得按钮被切成两半
const OUT := "res://games/duckov/tools/_gm_wire"
## 截图前点亮的开关：用来看“开着的按钮是绿的”
const CLICK := ["无敌", "关闭饥渴", "无限弹药"]

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: GmPanel = null
var _scroll: ScrollContainer = null
var _done := false
var _shot := 0
var _next_shot_at := 0
var _tries := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = VIEW
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find(_game, _is_panel) as GmPanel
		if _panel == null:
			print("[gm-shot] 没找到 GM 面板")
			_done = true
			get_tree().quit(1)
			return
		_panel._toggle()
		_scroll = _find(_panel, _is_scroll) as ScrollContainer
	if _frames == WARMUP + 4:
		if not _panel.visible:
			_panel._toggle()
		_panel._ensure_zones()
		_panel._full_heal()
		_panel._refresh_status()
		for t in CLICK:
			_click_button(t)
		_panel._raid_dump()
		_panel._paint_toggles()
	if _frames == WARMUP + 8:
		var h := _content_h()
		print("[gm-shot] 面板内容高 %d，分 %d 屏" % [h, maxi(1, ceili(float(h) / float(STEP)))])
		_next_shot_at = _frames + 2
	if _next_shot_at > 0 and _frames == _next_shot_at:
		if not _shoot():
			# 渲染目标偶尔还没准备好，隔几帧再试；试太多次就放弃
			_tries += 1
			if _tries > 20:
				print("[gm-shot] 一直拿不到渲染结果，放弃")
				_done = true
				get_tree().quit(1)
				return
			_next_shot_at = _frames + 3
			return
		var top := _shot * STEP
		if top >= _content_h():
			_done = true
			get_tree().quit(0)
			return
		if _scroll != null:
			_scroll.set_v_scroll(float(top))
		else:
			print("[gm-shot] 没有 ScrollContainer，截不到后面")
			_done = true
			get_tree().quit(1)
			return
		_next_shot_at = _frames + 3


func _shoot() -> bool:
	var img := _vp.get_texture().get_image()
	if img == null or img.is_empty():
		print("[gm-shot] 第 %d 屏没拿到渲染结果" % (_shot + 1))
		return false
	var panel := img.get_region(Rect2i(
		mini(img.get_width(), VIEW.x) - PANEL_W, 0, PANEL_W, img.get_height()))
	var path := "%s_%d.png" % [OUT, _shot + 1]
	var err := panel.save_png(path)
	print("[gm-shot] %s err=%d 滚动=%d" % [path, err, int(_scroll.get_v_scroll()) if _scroll != null else -1])
	_shot += 1
	return true


func _content_h() -> int:
	if _scroll == null:
		return 0
	for c in _scroll.get_children():
		if c is Control:
			return int((c as Control).size.y)
	return 0


func _is_panel(n: Node) -> bool:
	return n is GmPanel


func _is_scroll(n: Node) -> bool:
	return n is ScrollContainer


func _find(node: Node, ok: Callable) -> Node:
	if ok.call(node):
		return node
	for c in node.get_children():
		var found := _find(c, ok)
		if found != null:
			return found
	return null


## 模拟真点按钮：找到面板里同名的按钮，直接发 pressed 信号
func _click_button(text: String) -> void:
	var btn := _find(_panel, func(n: Node) -> bool:
		return n is Button and (n as Button).text == text) as Button
	if btn == null:
		print("[gm-shot] 没找到按钮 %s" % text)
		return
	btn.pressed.emit()
	print("[gm-shot] 点了 %s -> %s" % [text, "开" if btn.button_pressed else "关"])
