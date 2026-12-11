extends Node3D
## BUG.41｜真实主场景首次出生截图：开局背包、装备槽、武器构建、快捷栏与日志读数。
## 用法：godot --path <repo> --resolution 1280x720 \
##   res://games/duckov/tools/starting_kit_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")
const SIZE := Vector2i(1280, 720)
const WARMUP := 110
const SHOT_DIR := "res://docs/04_开发报告/BUG41_截图"
const SHOT := SHOT_DIR + "/BUG41_首次出生_开局装备.png"
const REPORT := SHOT_DIR + "/BUG41_开局装备验收.json"

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: Control = null
var _player: Player = null
var _caption: Label = null
var _done := false


func _ready() -> void:
	get_window().size = SIZE
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_make_overlay()


func _make_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "StartingKitCaption"
	layer.layer = 140
	add_child(layer)
	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.055, 0.065, 0.08, 1.0)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(backdrop)
	var shot := TextureRect.new()
	shot.texture = _vp.get_texture()
	shot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shot.stretch_mode = TextureRect.STRETCH_SCALE
	shot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(shot)
	var box := Panel.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	box.offset_left = 30.0
	box.offset_right = -30.0
	box.offset_top = -96.0
	box.offset_bottom = -20.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.08, 0.94)
	style.set_corner_radius_all(8)
	style.set_border_width_all(2)
	style.border_color = Color(0.95, 0.74, 0.26, 0.9)
	box.add_theme_stylebox_override("panel", style)
	layer.add_child(box)
	_caption = Label.new()
	_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_caption.offset_left = 16.0
	_caption.offset_top = 8.0
	_caption.offset_right = -16.0
	_caption.offset_bottom = -8.0
	_caption.add_theme_font_size_override("font_size", 20)
	_caption.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98))
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.text = "BUG.41 正在载入真实主场景…"
	box.add_child(_caption)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		if not _setup():
			_done = true
			get_tree().quit(1)
			return
		InventoryPanel.is_open = true
		_panel.visible = true
		_panel.call("_refresh")
	if _frames == WARMUP + 8:
		_panel.call("_refresh")
		var data := _read()
		_caption.text = "验收｜首次出生开局装备\nM4 / TOZ-66 / 切肉刀 · 生存者背包 / 二级甲 / 老钢盔 · 弹药 / 医疗 / 食物 / 水 / 现金 / 配件 / 钥匙\n背包 %d/%d ｜ 装备 %d 件 ｜ 快捷栏 %s" % [
			int(data.get("used", 0)), int(data.get("capacity", 0)),
			int(data.get("worn", 0)), str(data.get("quick", []))]
		_panel.call("_refresh")
		_save_and_report(data)
		_done = true
		get_tree().quit(0 if bool(data.get("pass", false)) else 1)


func _setup() -> bool:
	var ns := NetService.of(_game.get_tree())
	_player = null if ns == null else ns.local_player()
	if _player == null:
		_player = _game.get_tree().get_first_node_in_group("player") as Player
	_panel = _find_panel(_game)
	if _player == null or _panel == null:
		print("[starting-kit-shot] 没找到玩家或背包面板 player=%s panel=%s" % [
			str(_player), str(_panel)])
		return false
	DirAccess.make_dir_recursive_absolute(SHOT_DIR)
	return true


func _read() -> Dictionary:
	var inv := _player.get_inventory()
	var data := {"items": {}, "used": inv.backpack.used_count(),
		"capacity": inv.backpack.cells.size(),
		"worn": inv.equipment.equipped_list().size(),
		"quick": STARTING_KIT.quick_ids(inv),
		"weapon_builds": 0, "weapon_name": ""}
	for raw in STARTING_KIT.ROWS:
		var row := raw as Array
		var id := str(row[0])
		var n := inv.backpack.count_of_id(id)
		for key in inv.equipment.slots:
			var s := inv.equipment.get_stack(int(key))
			if s != null and not s.is_empty() and s.data != null and s.data.id == id:
				n += s.count
		data["items"][id] = n
	var w := _player.get_weapon()
	if w != null:
		data["weapon_builds"] = w.get_builds().size()
		data["weapon_name"] = w.get_weapon_name()
	var exact := true
	for raw in STARTING_KIT.ROWS:
		var row := raw as Array
		if int((data["items"] as Dictionary).get(str(row[0]), -1)) != int(row[1]):
			exact = false
	data["pass"] = exact and int(data["worn"]) == 6 \
		and int(data["capacity"]) == 33 \
		and str(data["quick"]) == '["med_bandage", "med_medkit", "food_apple", "drink_water"]' \
		and int(data["weapon_builds"]) == 3 \
		and str(data["weapon_name"]).contains("M4")
	print("[starting-kit-shot] %s" % JSON.stringify(data))
	return data


func _save_and_report(data: Dictionary) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(SHOT)
	data["screenshot"] = SHOT
	data["screenshot_error"] = err
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()
	print("[starting-kit-shot] %s err=%d" % [SHOT, err])


func _find_panel(node: Node) -> Control:
	if node is InventoryPanel:
		return node as Control
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null
