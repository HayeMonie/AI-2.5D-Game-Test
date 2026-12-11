extends Node3D
## LOG.7/8 验收截图：GM 切换、数值面板六分组、HUD 后勤条、大地图站点图标。
## 用法：带窗 capture 跑 res://games/duckov/tools/logi78_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const LOGI_VERSION := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
const LOGI_ITEMS := preload("res://games/duckov/scripts/logistics/v2/logi_items_v2.gd")
const LOGI_SERVICE := preload("res://games/duckov/scripts/logistics/v2/logi_service_v2.gd")
const LOGI_MATS_TUNING := preload("res://games/duckov/scripts/logistics/v2/logi_mats_tuning.gd")
const TUNING_PANEL := preload("res://games/duckov/tools/tuning_editor.gd")

const SIZE := Vector2i(1280, 720)
const WARMUP := 70

var _vp: SubViewport = null
var _game: Node = null
var _tuning: Control = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await _wait(WARMUP)

	# 1) GM 面板：打开 v2 开关，滚到后勤 v2 区，截出绿色 v1 / v2 按钮和提示。
	var panel := _find_panel(_game)
	if panel == null:
		print("[logi78] GM panel not found")
		get_tree().quit(1)
		return
	# 默认已是 v2；显式回到 v1，让下面的按钮点击真的执行“开启 v2”。
	LOGI_VERSION.set_v2(false)
	LOGI_VERSION.apply_visibility(_game.get_tree())
	panel._toggle()
	await _wait(3)
	_click_button(panel, "v1 / v2")
	_scroll_to(panel, "后勤 v2")
	panel._say("LOGI_V2 = v2")
	await _wait(8)
	_save("res://games/duckov/tools/_logi78_gm.png")

	# 2) 数值面板：载入后勤 v2 表，把六个对外分组补齐进左树，选 order 组看字段。
	panel.visible = false
	_tuning = TUNING_PANEL.new()
	_tuning.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(_tuning)
	await _wait(3)
	_tuning._load_table(LOGI_MATS_TUNING.TABLE)
	var table = _tuning._table
	if table != null:
		for g in LOGI_MATS_TUNING.group_keys():
			if not table.by_key.has(str(g)):
				table.by_key[str(g)] = {}
		_tuning._scope = _tuning._SCOPE_KEY
		_tuning._key = "order"
		_tuning._refresh_tree()
		_tuning._refresh_fields()
		var tree := _find_by_class(_tuning, "Tree") as Tree
		if tree != null:
			tree.set_column_custom_minimum_width(0, 210)
	await _wait(2)
	_save("res://games/duckov/tools/_logi78_tuning.png")
	_tuning.queue_free()
	await _wait(1)

	# 3) HUD：给背包塞散装和箱装，v2 模式下 HUD 左上出后勤条。
	var player := _game.get_tree().get_first_node_in_group("player") as Player
	if player != null:
		var pack := LOGI_ITEMS.pack_of(player)
		LOGI_ITEMS.add_to(pack, "scrap", 24)
		LOGI_ITEMS.add_to(pack, "bmats", 18)
		LOGI_ITEMS.add_to(pack, "ammo", 10)
	await _wait(2)
	_save("res://games/duckov/tools/_logi78_hud.png")

	# 4) 大地图：打开后画六类站点图标，清空一个基地补红圈闪烁。
	var svc := LOGI_SERVICE.of(_game.get_tree())
	if svc != null:
		for id in svc.site_ids():
			if svc.role_of(id) == "base":
				svc.gm_fill(id, "ammo", -9999.0)
				svc.gm_fill(id, "shirt", -9999.0)
				break
	var map := _find_map(_game)
	if map != null:
		map._open()
	await _wait(3)
	_save("res://games/duckov/tools/_logi78_map.png")
	get_tree().quit(0)


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame


func _find_panel(root: Node) -> Node:
	if root is GmPanel:
		return root
	for c in root.get_children():
		var r := _find_panel(c)
		if r != null:
			return r
	return null


func _click_button(root: Node, text: String) -> void:
	var b := _find_button(root, text)
	if b != null:
		b.pressed.emit()
		if b.has_method("_paint_toggles"):
			b._paint_toggles()


func _find_button(root: Node, text: String) -> Button:
	if root is Button and (root as Button).text == text:
		return root as Button
	for c in root.get_children():
		var r := _find_button(c, text)
		if r != null:
			return r
	return null


func _scroll_to(panel: Node, title: String) -> void:
	var label := _find_label(panel, title)
	if label == null:
		return
	var scroll := _find_scroll(panel, title)
	if scroll == null:
		return
	var want := int(label.get_global_rect().position.y
		- scroll.get_global_rect().position.y) + scroll.scroll_vertical - 4
	scroll.scroll_vertical = maxi(want, 0)


func _find_label(root: Node, text: String) -> Label:
	if root is Label and (root as Label).text.contains(text):
		return root as Label
	for c in root.get_children():
		var r := _find_label(c, text)
		if r != null:
			return r
	return null


func _find_scroll(root: Node, title: String) -> ScrollContainer:
	var label := _find_label(root, title)
	if label == null:
		return null
	var cur: Node = label
	while cur != null:
		cur = cur.get_parent()
		var sc := cur as ScrollContainer
		if sc != null:
			return sc
	return null


func _find_by_class(root: Node, cls: String) -> Node:
	if root.get_class() == cls:
		return root
	for c in root.get_children():
		var r := _find_by_class(c, cls)
		if r != null:
			return r
	return null


func _find_map(root: Node) -> MapHud:
	if root is MapHud:
		return root
	for c in root.get_children():
		var r := _find_map(c)
		if r != null:
			return r
	return null


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[logi78] %s err=%d" % [path, img.save_png(path)])
