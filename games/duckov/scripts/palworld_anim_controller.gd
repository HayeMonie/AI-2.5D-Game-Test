extends Control
## UI controller for browsing and playing the 560 recovered traveler animations.

var _bank: Node
var _player: AnimationPlayer
var _skeleton: Skeleton3D
var _all_clips: Array[Dictionary] = []
var _filtered: Array[Dictionary] = []
var _current: String = ""

var _search: LineEdit
var _category: OptionButton
var _list: ItemList
var _play_btn: Button
var _stop_btn: Button
var _status: Label
var _speed: HSlider

func _ready() -> void:
	_build_ui()
	_bank = get_node_or_null("../../AnimBank")
	if _bank == null:
		push_error("AnimBank node not found")
		return
	await get_tree().process_frame
	_all_clips = _bank.get_clips()

	# 找到角色场景里的 AnimationPlayer 和 Skeleton3D
	var world: Node = get_parent().get_parent()
	_player = _find_player(world)
	_skeleton = _find_skeleton(world)
	if _player != null:
		_player.animation_finished.connect(_on_anim_finished)
		if _skeleton != null:
			_bank.set_skeleton(_skeleton)
	_status.text = "动画库: %d 段 | 骨架: %s" % [_all_clips.size(), "OK" if _skeleton else "未找到"]
	_populate_categories()
	_refresh_list("")
	# 默认播放 Idle
	_select_by_name("AS_Player_Female_Idle_None")

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2(12, 12)
	size = Vector2(430, 720)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	panel.add_child(margin)
	var vbox := VBoxContainer.new()
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "旅人动画控制器 · 560 段"
	title.add_theme_font_size_override("font_size", 18)
	vbox.add_child(title)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_status)

	_search = LineEdit.new()
	_search.placeholder_text = "搜索动画名，如 Idle / Crouch / Bow..."
	_search.text_changed.connect(_on_search)
	vbox.add_child(_search)

	_category = OptionButton.new()
	_category.add_item("全部分类", 0)
	_category.item_selected.connect(_on_category)
	vbox.add_child(_category)

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 420)
	_list.item_selected.connect(_on_item_selected)
	vbox.add_child(_list)

	var hbox := HBoxContainer.new()
	vbox.add_child(hbox)
	_play_btn = Button.new()
	_play_btn.text = "播放"
	_play_btn.custom_minimum_size = Vector2(110, 36)
	_play_btn.pressed.connect(_on_play)
	hbox.add_child(_play_btn)
	_stop_btn = Button.new()
	_stop_btn.text = "停止"
	_stop_btn.custom_minimum_size = Vector2(80, 36)
	_stop_btn.pressed.connect(_on_stop)
	hbox.add_child(_stop_btn)

	var speed_label := Label.new()
	speed_label.text = "速度"
	hbox.add_child(speed_label)
	_speed = HSlider.new()
	_speed.min_value = 0.1
	_speed.max_value = 3.0
	_speed.step = 0.1
	_speed.value = 1.0
	_speed.custom_minimum_size = Vector2(110, 30)
	_speed.value_changed.connect(_on_speed)

	var hint := Label.new()
	hint.text = "选择动画后点播放；空格键切换下一段"
	hint.add_theme_font_size_override("font_size", 11)
	vbox.add_child(hint)

func _populate_categories() -> void:
	var cats: Array[String] = []
	for c in _all_clips:
		var cat: String = c.get("category", "Other")
		if not cats.has(cat):
			cats.append(cat)
	cats.sort()
	for cat in cats:
		_category.add_item("%s (%d)" % [cat, _count_cat(cat)], cats.find(cat) + 1)

func _count_cat(cat: String) -> int:
	var n: int = 0
	for c in _all_clips:
		if c.get("category", "") == cat:
			n += 1
	return n

func _refresh_list(filter: String) -> void:
	_list.clear()
	_filtered.clear()
	var cat_idx: int = _category.selected
	var cat_name: String = ""
	if cat_idx > 0:
		cat_name = _category.get_item_text(cat_idx).split(" (")[0]
	var f: String = filter.to_lower()
	for c in _all_clips:
		var name: String = c["name"]
		if f != "" and not name.to_lower().contains(f):
			continue
		if cat_name != "" and c.get("category", "") != cat_name:
			continue
		_filtered.append(c)
		_list.add_item(name)
	_status.text = "显示 %d / %d 段" % [_filtered.size(), _all_clips.size()]

func _on_search(text: String) -> void:
	_refresh_list(text)

func _on_category(_idx: int) -> void:
	_refresh_list(_search.text)

func _on_item_selected(idx: int) -> void:
	if idx < 0 or idx >= _filtered.size():
		return
	_current = _filtered[idx]["name"]
	_play_current()

func _select_by_name(name: String) -> void:
	for i in range(_filtered.size()):
		if _filtered[i]["name"] == name:
			_list.select(i)
			_current = name
			_play_current()
			return

func _play_current() -> void:
	if _current == "" or _player == null:
		return
	var anim: Animation = _bank.get_animation(_current)
	if anim == null:
		_status.text = "加载失败: " + _current
		return
	# 动态加入 AnimationPlayer 的库里再播放
	var lib: AnimationLibrary = _player.get_animation_library("")
	if lib == null:
		lib = AnimationLibrary.new()
		_player.add_animation_library("", lib)
	if not lib.has_animation(_current):
		lib.add_animation(_current, anim)
	_player.speed_scale = _speed.value
	_player.play(_current, 0.0)
	var clip: Dictionary = _bank.get_clip(_current)
	_status.text = "播放中: %s | %d 帧 / %.1f fps" % [_current, int(clip.get("frames", 0)), float(clip.get("fps", 30))]

func _on_play() -> void:
	_play_current()

func _on_stop() -> void:
	if _player != null:
		_player.stop()
	_status.text = "已停止"

func _on_anim_finished(_name: StringName) -> void:
	# 单段动画播完自动停，不循环（避免姿势突变）
	pass

func _on_speed(v: float) -> void:
	if _player != null:
		_player.speed_scale = v

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		if _filtered.is_empty():
			return
		var idx: Array[int] = _list.get_selected_items()
		var next: int = 0
		if not idx.is_empty():
			next = (idx[0] + 1) % _filtered.size()
		_list.select(next)
		_current = _filtered[next]["name"]
		_play_current()

func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r: AnimationPlayer = _find_player(c)
		if r != null:
			return r
	return null

func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r: Skeleton3D = _find_skeleton(c)
		if r != null:
			return r
	return null
