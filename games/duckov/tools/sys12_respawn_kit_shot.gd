extends Node3D
## SYS.12：真实主场景「完整死亡 → 复活落地」的背包面板前后对照。
##
## 带窗运行：godot --path D:\GodotProject\warducks --resolution 1280x720 \
##   res://games/duckov/tools/sys12_respawn_kit_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const RESPAWN_KIT := preload("res://games/duckov/scripts/respawn_kit.gd")
const SIZE := Vector2i(1280, 720)
const WARMUP := 100
const SHOT_DIR := "res://docs/04_开发报告/SYS12_截图"
const BEFORE_PNG := SHOT_DIR + "/SYS12_死亡前_开局装备.png"
const AFTER_PNG := SHOT_DIR + "/SYS12_复活后_基础装备.png"
const REPORT_JSON := SHOT_DIR + "/SYS12_截图验收.json"

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: Control = null
var _player: Player = null
var _overlay: Label = null
var _readout: Label = null
var _done := false
var _before: Dictionary = {}
var _after: Dictionary = {}
var _tx := 0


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
	layer.name = "Sys12ShotCaption"
	layer.layer = 140
	add_child(layer)
	# 托管 Movie Maker 截的是根视口；主场景放在 SubViewport 时给根视口一个
	# 不透明深色底，避免录到默认灰色。
	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.055, 0.065, 0.08, 1.0)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(backdrop)
	var shot := TextureRect.new()
	shot.name = "SubViewportShot"
	shot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shot.texture = _vp.get_texture()
	shot.stretch_mode = TextureRect.STRETCH_SCALE
	shot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(shot)
	var box := Panel.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	box.offset_left = 36.0
	box.offset_right = -36.0
	box.offset_top = -160.0
	box.offset_bottom = -26.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.08, 0.94)
	style.set_corner_radius_all(8)
	style.border_color = Color(0.95, 0.74, 0.26, 0.9)
	style.set_border_width_all(2)
	box.add_theme_stylebox_override("panel", style)
	layer.add_child(box)
	_overlay = Label.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.offset_left = 18.0
	_overlay.offset_top = 10.0
	_overlay.offset_right = -18.0
	_overlay.offset_bottom = -10.0
	_overlay.add_theme_font_size_override("font_size", 19)
	_overlay.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	_overlay.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overlay.text = "SYS.12 正在载入真实主场景…"
	box.add_child(_overlay)
	var readout_bg := Panel.new()
	readout_bg.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	readout_bg.offset_left = -372.0
	readout_bg.offset_top = 44.0
	readout_bg.offset_right = -18.0
	readout_bg.offset_bottom = 342.0
	var readout_style := StyleBoxFlat.new()
	readout_style.bg_color = Color(0.04, 0.06, 0.08, 0.92)
	readout_style.set_corner_radius_all(8)
	readout_style.border_color = Color(0.38, 0.72, 0.92, 0.9)
	readout_style.set_border_width_all(2)
	readout_bg.add_theme_stylebox_override("panel", readout_style)
	layer.add_child(readout_bg)
	_readout = Label.new()
	_readout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_readout.offset_left = 12.0
	_readout.offset_top = 8.0
	_readout.offset_right = -12.0
	_readout.offset_bottom = -8.0
	_readout.add_theme_font_size_override("font_size", 15)
	_readout.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	readout_bg.add_child(_readout)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	match _frames:
		WARMUP:
			if not _setup():
				_done = true
				get_tree().quit(1)
				return
			_open_panel()
		WARMUP + 8:
			_before = _read()
		WARMUP + 10:
			_before = _read()
			_update_readout(_before, "A｜首次入场")
			_save(BEFORE_PNG)
			_do_death()
		WARMUP + 20:
			if _panel != null:
				_panel.call("_refresh")
			_after = _read()
			_update_readout(_after, "B｜复活落地")
			print("[sys12-shot] before=%s" % JSON.stringify(_before))
			print("[sys12-shot] after=%s" % JSON.stringify(_after))
		WARMUP + 21:
			_save(AFTER_PNG)
			_write_report()
			_done = true
			get_tree().quit(0 if bool(_after.get("pass", false)) else 1)


func _setup() -> bool:
	_player = _game.get_tree().get_first_node_in_group("player") as Player
	_panel = _find_panel(_game)
	if _player == null or _panel == null:
		print("[sys12-shot] 没有玩家或背包面板 player=%s panel=%s" % [
			str(_player), str(_panel)])
		return false
	# 截图专注完整死亡结算；关掉 30 s 倒地窗口，避免另开计时路径。
	_player.downed_enabled = false
	DirAccess.make_dir_recursive_absolute(SHOT_DIR)
	return true


func _open_panel() -> void:
	InventoryPanel.is_open = true
	_panel.visible = true
	if _panel.has_method("_refresh"):
		_panel.call("_refresh")
	_overlay.text = "验收 A｜首次入场开局装备\n背包与装备槽来自 StartingKit，尚未触发死亡结算"
	_readout.text = ""


func _do_death() -> void:
	var inv := _player.get_inventory()
	# 真实死亡先落尸并剥掉可转手装备，再由同一条 _finalize_death() 事务发放。
	_player.call("_finalize_death")
	_tx = 0
	var ns := NetService.of(_game.get_tree())
	if ns != null:
		_tx = int((ns.get("_respawn_kit_tx") as Dictionary).get(_player.net_id, 0))
	_overlay.text = "验收 B｜完整死亡 → 复活落地发放 tx=%d\nAK-47 / AR 弹 300 发 / 一级甲盔包 / 绷带 ×3 / 急救箱 / 切肉刀" % _tx
	print("[sys12-shot] tx=%d inv=%s" % [_tx, str(inv)])


func _update_readout(data: Dictionary, title: String) -> void:
	var lines: Array[String] = [title]
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		var id := str(row[0])
		var d := ItemRegistry.item_by_id(id)
		var label := id if d == null else d.display_name
		lines.append("%s：%d / %d" % [label, int(data.get(id, 0)), int(row[1])])
	lines.append("AR 弹堆数：%d ｜ 背包：%d/%d" % [
		int(data.get("ammo_stacks", 0)), int(data.get("used", 0)),
		int(data.get("capacity", 0))])
	lines.append("快捷栏：%s" % str(data.get("quick", [])))
	_readout.text = "\n".join(lines)


func _read() -> Dictionary:
	var inv := _player.get_inventory()
	var data := {"tx": _tx}
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		var id := str(row[0])
		var found := inv.backpack.count_of_id(id)
		for key in inv.equipment.slots:
			var s := inv.equipment.get_stack(int(key))
			if s != null and not s.is_empty() and s.data != null and s.data.id == id:
				found += s.count
		data[id] = found
	var ammo_stacks := 0
	for cell in inv.backpack.cells:
		var s := cell as ItemStack
		if s != null and not s.is_empty() and s.data != null \
				and s.data.id == "ammo_ar_1":
			ammo_stacks += 1
	data["ammo_stacks"] = ammo_stacks
	data["quick"] = RESPAWN_KIT.quick_ids(inv)
	data["used"] = inv.backpack.used_count()
	data["capacity"] = inv.capacity()
	var exact := true
	for raw in RESPAWN_KIT.ROWS:
		var row := raw as Array
		if int(data.get(str(row[0]), -1)) != int(row[1]):
			exact = false
	data["pass"] = exact and ammo_stacks == 2 \
		and str(data.get("quick", [])) == '["med_bandage", "med_medkit", "", ""]' \
		and _tx >= 1
	return data


func _find_panel(node: Node) -> Control:
	if node is InventoryPanel:
		return node as Control
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("[sys12-shot] %s err=%d" % [path, err])


func _write_report() -> void:
	var data := {
		"before": _before, "after": _after,
		"before_png": BEFORE_PNG, "after_png": AFTER_PNG,
		"result": "PASS" if bool(_after.get("pass", false)) else "FAIL",
	}
	var f := FileAccess.open(REPORT_JSON, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()
	print("[sys12-shot] report=%s result=%s after=%s" % [REPORT_JSON,
		str(data["result"]), JSON.stringify(_after)])
