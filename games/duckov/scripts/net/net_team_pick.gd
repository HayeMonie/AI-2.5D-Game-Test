extends CanvasLayer
## 进房选队面板：两队人数一样多时弹给刚连进来的人，选完服务器才给他建替身。
## 只挂在 root 上、用完 queue_free，不碰任何权威逻辑。
##
## 没有 `class_name`：由 `net_service.gd` 按路径 preload。新文件还没进
## `.godot/global_script_class_cache.cfg` 时，靠 class_name 引用会让服务脚本解析失败。

signal picked(faction: String)

var _blue := 0
var _orange := 0
var _prefer := ""


func open(blue: int, orange: int, prefer := "") -> void:
	_blue = blue
	_orange = orange
	_prefer = prefer
	layer = 200
	add_to_group("TeamPick")
	_build()


func _build() -> void:
	var wrap := CenterContainer.new()
	wrap.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(wrap)
	var panel := PanelContainer.new()
	wrap.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	var title := Label.new()
	title.text = "选择阵营"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var hint := Label.new()
	hint.text = "两队人数相同（%d : %d），你来挑一边" % [_blue, _orange]
	box.add_child(hint)
	if _prefer != "":
		var pre := Label.new()
		pre.text = "本机启动参数默认是 %s，点另一边就会改过去" % \
			FactionDefs.display_name(_prefer)
		pre.add_theme_color_override("font_color", Color(0.95, 0.78, 0.42))
		box.add_child(pre)
	box.add_child(_mk_button(NetDefs.TEAM_BLUE, _blue))
	box.add_child(_mk_button(NetDefs.TEAM_ORANGE, _orange))
	var tip := Label.new()
	tip.text = "鼠标点按钮，或按 1 / 2"
	box.add_child(tip)


func _mk_button(faction: String, count: int) -> Button:
	var full := count >= NetDefs.TEAM_SIZE
	var b := Button.new()
	var tail := " · 已满" if full else (" · 推荐" if faction == _prefer else "")
	b.text = "%s（%d 人）%s" % [FactionDefs.display_name(faction), count, tail]
	b.disabled = full
	b.custom_minimum_size = Vector2(260.0, 44.0)
	if not full:
		b.pressed.connect(func() -> void:
			_choose(faction))
	return b


func _choose(faction: String) -> void:
	picked.emit(faction)
	queue_free()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_1:
			_choose(NetDefs.TEAM_BLUE)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_2:
			_choose(NetDefs.TEAM_ORANGE)
			get_viewport().set_input_as_handled()
