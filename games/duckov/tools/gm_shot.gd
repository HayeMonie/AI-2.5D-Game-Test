extends Node3D
## GM 面板肉眼验收：跑真实 main，反引号 ` 打开面板，随手点几个功能，截图。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/gm_shot.tscn
## 产物：tools/_gm_open.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)
## 截图前点亮的开关按钮：用来看"开着的功能是绿的"这一效果
const CLICK := ["无敌", "关闭饥渴", "无限弹药"]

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
			print("[gm-shot] 没找到 GM 面板")
			_done = true
			get_tree().quit(1)
			return
		_key(KEY_QUOTELEFT)
	if _frames == WARMUP + 4 and not _panel.visible:
		# 离屏 SubViewport 里按键不一定能走到面板，兜底直接开
		_panel._toggle()
	if _frames == WARMUP + 8:
		# 点几下，让提示行和状态区有内容
		_panel._full_heal()
		_panel._fill_current_ammo()
		_panel._refresh_status()
		print("[gm-shot] 状态：%s" % _panel._status.text.replace("\n", " | "))
	if _frames == WARMUP + 10:
		for t in CLICK:
			_click(t)
		_panel._refresh_status()
	if _frames == WARMUP + 12:
		_save("res://games/duckov/tools/_gm_open.png")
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


## 模拟真点按钮：找到面板里同名的按钮，直接发 pressed 信号
func _click(text: String) -> void:
	var btn := _find_button(_panel, text)
	if btn == null:
		print("[gm-shot] 没找到按钮 %s" % text)
		return
	btn.pressed.emit()
	print("[gm-shot] 点了 %s -> %s" % [text, "开" if btn.button_pressed else "关"])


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
	print("[gm-shot] %s err=%d" % [path, img.save_png(path)])


func _key(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	Input.parse_input_event(ev)
