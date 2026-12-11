extends Node3D
## 后勤 v2 的肉眼验收：跑真实 main，开 GM 面板，点「后勤 v2」区几个按钮，截图。
## headless 没有渲染，这个场景必须**带窗**跑（`magiclomix_godot_runtime.run_scene`
## 的 capture 模式，或普通窗口模式 + --quit-after 之类），产物是三张 PNG。
##
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/logi_v2_shot.tscn
## 产物：tools/_logi_v2_gm.png（GM 面板后勤 v2 页）
##       tools/_logi_v2_haul.png（一键补给结算后）
##       tools/_logi_v2_park.png（后方厂区三点同址）

const MAIN := "res://games/duckov/scenes/main.tscn"
## capture 工具最多渲染 120 帧（30 FPS = 4 s），整条时间线必须压在 120 帧内
const WARMUP := 80
const SIZE := Vector2i(1280, 720)
## 厂区坐标（和布局表 refinery_safe 一致），用来拍"三点同址"那张
const PARK := Vector2(230, -600)
## 截图前点的按钮：铺料 -> 需求板 -> 补兵员票
const CLICK_BOARD := ["一键铺料", "需求板摘要"]
## 「后勤 v2」区在面板里的标题文字：截图前把滚动条对准这一段
const V2_TITLE := "—— 后勤 v2 · Foxhole 供应链 ——"

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: GmPanel = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find_panel(_game) as GmPanel
		if _panel == null:
			print("[logi-v2-shot] 没找到 GM 面板")
			_done = true
			get_tree().quit(1)
			return
		_key(KEY_QUOTELEFT)
	if _frames == WARMUP + 4 and not _panel.visible:
		# 离屏 SubViewport 里按键不一定能走到面板，兜底直接开
		_panel._toggle()
	if _frames == WARMUP + 6:
		_scroll_to(V2_TITLE)
	if _frames == WARMUP + 8:
		for t in CLICK_BOARD:
			_click(t)
	if _frames == WARMUP + 11:
		_save("res://games/duckov/tools/_logi_v2_gm.png")
	if _frames == WARMUP + 13:
		_drain_base()
		_scroll_top()
	if _frames == WARMUP + 14:
		_click("一键补兵员票（卡车）")
	if _frames == WARMUP + 17:
		_save("res://games/duckov/tools/_logi_v2_haul.png")
	if _frames == WARMUP + 20:
		# 关掉面板、把人挪到厂区，拍一张"三点同址"
		if _panel.visible:
			_panel._toggle()
		var p := get_tree().get_first_node_in_group("player") as Player
		if p != null:
			GmPanel.teleport_to(p, PARK)
	if _frames == WARMUP + 30:
		_save("res://games/duckov/tools/_logi_v2_park.png")
		_done = true
		get_tree().quit(0)


func _find_panel(node: Node) -> Node:
	if node is GmPanel:
		return node
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


## 模拟真点按钮：找到面板里同名按钮，直接发 pressed 信号
func _click(text: String) -> void:
	var btn := _find_button(_panel, text)
	if btn == null:
		print("[logi-v2-shot] 没找到按钮 %s" % text)
		return
	btn.pressed.emit()
	print("[logi-v2-shot] 点了 %s" % text)


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _find_button(c, text)
		if found != null:
			return found
	return null


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[logi-v2-shot] %s err=%d" % [path, img.save_png(path)])


func _key(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	Input.parse_input_event(ev)


## 把 base_bridge 的兵员补给掏空：这样需求板有缺口、一键补票才有活干
func _drain_base() -> void:
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	svc.gm_fill("base_bridge", "shirt", -9999.0)
	svc.gm_fill("depot_safe", "shirt", 400.0)
	svc.gm_fill("depot_cache", "shirt", 400.0)
	print("[logi-v2-shot] base_bridge 兵员补给已掏空（造缺口）")


## 面板滚回顶：提示行（_say 的输出）在面板最上面，不滚回去截不到结算结果
func _scroll_top() -> void:
	var scroll := _find_scroll(_panel, V2_TITLE)
	if scroll != null:
		scroll.scroll_vertical = 0


## 把面板滚动条滚到指定小节：v2 的六个按钮在面板很靠下的位置，
## 不滚过去截图只能拍到战斗区
func _scroll_to(title: String) -> void:
	var label := _find_label(_panel, title)
	if label == null:
		print("[logi-v2-shot] 没找到小节 %s" % title)
		return
	var scroll := _find_scroll(_panel, title)
	if scroll == null:
		return
	# 把标题滚到视口顶：标题的全局 y − 视口全局 y = 当前滚动量 + 内容内偏移
	var want := int(label.get_global_rect().position.y
		- scroll.get_global_rect().position.y) + scroll.scroll_vertical - 4
	scroll.scroll_vertical = maxi(want, 0)
	print("[logi-v2-shot] 面板已滚到后勤 v2 区")


func _find_label(node: Node, title: String) -> Label:
	if node is Label and (node as Label).text == title:
		return node as Label
	for c in node.get_children():
		var found := _find_label(c, title)
		if found != null:
			return found
	return null


## 从标题往上爬到包含它的 ScrollContainer
func _find_scroll(node: Node, title: String) -> ScrollContainer:
	var label := _find_label(node, title)
	if label == null:
		return null
	var cur: Node = label
	while cur != null:
		cur = cur.get_parent()
		var sc := cur as ScrollContainer
		if sc != null:
			return sc
	return null
