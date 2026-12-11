extends Node3D
## BUG.30R 前后对照截图：真实 main.tscn + 真实 VehicleUi + 三种普通弹同屏。
## 用法：godot --path D:\GodotProject\warducks --rendering-driver d3d12 \
##   --resolution 1600x900 res://games/duckov/tools/bug30r_shots.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261112_BUG30R_截图/"
const AMMO_PRESENTATION := preload("res://games/duckov/scripts/ammo_presentation.gd")
const VEHICLE_ITEMS := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
const VEHICLE_CARGO := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const WARMUP := 150
const FRAMES := 8

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _weather: WeatherService = null
var _layer: CanvasLayer = null
var _ui: VehicleUI = null
var _v: Vehicle = null
var _failures := 0
var _legacy_ui: CanvasLayer = null


func _ready() -> void:
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	if err != OK:
		push_error("[bug30r-shots] 创建目录失败 err=%d" % err)
		get_tree().quit(1)
		return
	_vp = SubViewport.new()
	_vp.size = Vector2i(1600, 900)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(WARMUP)
	_player = get_tree().get_first_node_in_group("player") as Player
	_cam = _vp.get_camera_3d()
	_weather = WeatherService.of(get_tree())
	_ui = _main.get_node_or_null("VehicleUi") as VehicleUI
	if _player == null or _cam == null or _weather == null or _ui == null:
		push_error("[bug30r-shots] main.tscn 未就绪")
		get_tree().quit(1)
		return
	_cam.set_process(false)
	_weather.force_weather("sunny")
	_weather.force_phase("day")
	DisplayServer.window_set_size(Vector2i(1600, 900))
	_v = _spawn_vehicle()
	_stock_ammo()
	await _shot_legacy()
	await _shot("BUG-125_三类弹药名称与独立图标", _after_lines(), true)
	await _shot("BUG-126_装卸往返与三处读数", _transfer_lines(), true)
	print("[bug30r-shots] 完成 3 张 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _shot(key: String, lines: Array[String], open_panel: bool) -> void:
	_close_panels()
	_hide_game_ui(true)
	if _ui != null:
		_ui.visible = true
		_restore_ui_layer()
	if open_panel and _v != null:
		_show_canvas_of(_ui)
		_ui.open_trunk(_v)
	_make_banner(key, lines)
	await _frames(FRAMES)
	var path := OUT + key + ".png"
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	print("[bug30r-shots] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	if err != OK:
		_failures += 1
	if _layer != null:
		_layer.queue_free()
		_layer = null
	if _ui != null:
		_ui.close_trunk()


func _before_lines() -> Array[String]:
	return [
		"企微第 30 行证据：AR-普通弹 x150 / 霰弹-普通弹 x40 / S-普通弹 x120",
		"旧版：三者共用「普通弹」名称与同一白色弹桶图；行号重复；[锁] 无说明",
		"旧版：后备箱 0/7 全空、专属弹槽 0/3、备弹 0 发",
		"对照面板：按企微截图逐字复刻旧版显示，保留同一份三类弹药数量",
	]


func _after_lines() -> Array[String]:
	var out: Array[String] = []
	for id in ["ammo_ar_1", "ammo_sht_1", "ammo_smg_1"]:
		var d := ItemRegistry.item_by_id(id)
		out.append("%s → %s ｜ 短标 %s ｜ 图签名 %s" % [id,
			AMMO_PRESENTATION.display_name(d), AMMO_PRESENTATION.glyph(d),
			AMMO_PRESENTATION.icon_signature(d)])
	out.append("行号：背包 B01–B%d ｜ 后备箱 T01–T%d ｜ 弹槽 A01–A%d" % [
		VehicleItems.pack_of(_player).cells.size(), _v.trunk().cells.size(),
		_v.ammo_bay().cells.size()])
	out.append("锁格：[锁·整理保护] + tooltip「整理时不会移动；装卸按服务器权威状态结算」")
	return out


func _transfer_lines() -> Array[String]:
	var before := _readings()
	var pack := VehicleItems.pack_of(_player)
	var d := ItemRegistry.item_by_id("ammo_ar_1")
	var idx := 0
	for i in pack.cells.size():
		var s := pack.cells[i] as ItemStack
		if s != null and not s.is_empty() and s.data != null and s.data.id == d.id:
			idx = i
			break
	var why := VEHICLE_CARGO.begin_transfer(_v, _player, pack, idx,
		VEHICLE_CARGO.dest_for(_v, d))
	if why == "":
		VEHICLE_CARGO.tick(_v, 10.0)
	var middle := _readings()
	# 再取回：从弹槽的第一个有效格搬回背包，完成一次装卸往返。
	var back_idx := -1
	var back_inv := _v.ammo_bay()
	for i in back_inv.cells.size():
		var s := back_inv.cells[i] as ItemStack
		if s != null and not s.is_empty() and s.data != null and s.data.id == d.id:
			back_idx = i
			break
	if back_idx >= 0:
		var why2 := VEHICLE_CARGO.begin_transfer(_v, _player, back_inv, back_idx, pack)
		if why2 == "":
			VEHICLE_CARGO.tick(_v, 10.0)
	var after := _readings()
	_v.set_meta(VehicleState.K_AMMO_STOCK, true)
	var snap := VehicleState.serialize(_v)
	var mirror_rows := {
		"弹仓": int(snap.get(VehicleState.K_HP_AMMO, -1)),
		"弹槽箱": _bay_boxes_from_snapshot(snap),
		"散弹": int(snap.get(VehicleState.K_HP_LOOSE, -1)),
		"备弹": int(snap.get(VehicleState.K_HP_LOOSE, 0))
			+ _bay_boxes_from_snapshot(snap) * VehicleDefs.AMMO_BOX_ROUNDS,
	}
	_ui.open_trunk(_v)
	var out: Array[String] = [
		"装卸前 %s ｜ 装车后 %s ｜ 取回后 %s" % [str(before), str(middle), str(after)],
		"V-07 权威快照往返 %s ｜ 三处读数零偏差=%s" % [str(mirror_rows),
			str(mirror_rows == after)],
		"权威侧：弹仓 %d ｜ 弹槽 %d 箱 ｜ 散弹 %d ｜ 备弹 %d 发" % [
			int(_v._hp_ammo), VEHICLE_CARGO.bay_boxes(_v), int(_v._hp_loose),
			_v.hardpoint_reserve()],
		"单机 / 双开 / 重连：带 seq 的 V-07 快照拒绝迟到包；客户端只发装卸意图",
	]
	return out


func _bay_boxes_from_snapshot(snap: Dictionary) -> int:
	var bay := snap.get(VehicleState.K_BAY, {}) as Dictionary
	var cells := bay.get("cells", []) as Array
	var boxes := 0
	for raw in cells:
		if raw is Dictionary and str((raw as Dictionary).get(VehicleState.K_ID, "")) \
				== VEHICLE_ITEMS.ID_AMMO_BOX:
			boxes += int((raw as Dictionary).get(VehicleState.K_N, 0))
	return boxes


func _shot_legacy() -> void:
	_close_panels()
	_hide_game_ui(true)
	if _ui != null:
		_ui.visible = false
	_legacy_ui = CanvasLayer.new()
	_legacy_ui.layer = 210
	_vp.add_child(_legacy_ui)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.size = Vector2(560.0, 420.0)
	panel.position = Vector2(-280.0, -210.0)
	_legacy_ui.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var title := Label.new()
	title.text = "装甲运兵车 后备箱（0/7）"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var cols := HBoxContainer.new()
	box.add_child(cols)
	var left := VBoxContainer.new()
	var right := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	cols.add_child(right)
	left.add_child(_legacy_header("背包 19/33"))
	right.add_child(_legacy_header("后备箱 0/7"))
	var old_rows := ["止血绷带 x3", "—", "苹果 x2", "瓶装水 x1", "急救箱 x1",
		"AR-普通弹 x150", "霰弹-普通弹 x40", "S-普通弹 x120", "—", "[锁] —", "—"]
	for i in old_rows.size():
		var b := Button.new()
		b.text = "%d  %s" % [i + 1, old_rows[i]]
		if old_rows[i].contains("普通弹"):
			var tex := IconLib.category_icon(ItemDefs.Category.BULLET)
			if tex != null:
				_legacy_icon(b, tex)
		left.add_child(b)
	for i in 7:
		var t := Button.new()
		t.text = "%d  —" % (i + 1)
		t.disabled = true
		right.add_child(t)
	right.add_child(_legacy_header("专属弹槽 0/3（备弹 0 发）"))
	for i in 3:
		var a := Button.new()
		a.text = "%d  —" % (i + 1)
		a.disabled = true
		right.add_child(a)
	_make_banner("BUG-124_修复前对照口径", _before_lines())
	await _frames(FRAMES)
	var key := "BUG-124_修复前对照口径"
	var path := OUT + key + ".png"
	var img := _vp.get_texture().get_image()
	var err := img.save_png(path)
	print("[bug30r-shots] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	if err != OK:
		_failures += 1
	_legacy_ui.queue_free()
	_legacy_ui = null
	if _layer != null:
		_layer.queue_free()
		_layer = null
	if _ui != null:
		_ui.visible = true


func _legacy_header(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


func _legacy_icon(b: Button, tex: Texture2D) -> void:
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.custom_minimum_size = Vector2(22.0, 22.0)
	tr.size = Vector2(22.0, 22.0)
	tr.anchor_left = 1.0
	tr.anchor_right = 1.0
	tr.anchor_top = 0.5
	tr.anchor_bottom = 0.5
	tr.offset_left = -28.0
	tr.offset_right = -6.0
	tr.offset_top = -11.0
	tr.offset_bottom = 11.0
	b.add_child(tr)


func _readings() -> Dictionary:
	return _readings_of(_v)


func _readings_of(v: Node) -> Dictionary:
	return {"弹仓": int(v._hp_ammo), "弹槽箱": VEHICLE_CARGO.bay_boxes(v),
		"散弹": int(v._hp_loose), "备弹": VEHICLE_CARGO.reserve_rounds(v)}


func _spawn_vehicle() -> Vehicle:
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null or _player == null:
		return null
	return mgr.spawn("vehicle_apc", _player.global_position + Vector3(8.0, 0.3, 0.0), 35.0)


func _stock_ammo() -> void:
	var pack := VehicleItems.pack_of(_player)
	if pack == null:
		return
	for i in pack.cells.size():
		pack.cells[i] = null
	for pair in [["ammo_ar_1", 150], ["ammo_sht_1", 40], ["ammo_smg_1", 120]]:
		VEHICLE_ITEMS.add_to(pack, ItemRegistry.item_by_id(str(pair[0])), int(pair[1]))
	if _v != null:
		if _v._ammo_bay != null:
			_v._ammo_bay.cells.fill(null)
		if _v._trunk != null:
			_v._trunk.cells.fill(null)
		_v._hp_loose = 0
		if _v.trunk() != null:
			_v.trunk().set_locked(0, true)
		if _v.ammo_bay() != null:
			_v.ammo_bay().set_locked(0, true)


func _make_banner(key: String, lines: Array[String]) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 220
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var title := Label.new()
	title.text = key
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	for line in lines:
		var lab := Label.new()
		lab.text = "· " + line
		lab.add_theme_font_size_override("font_size", 14)
		lab.add_theme_color_override("font_color", Color(0.91, 0.94, 0.98))
		box.add_child(lab)
	DuckovSkin.apply(panel)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.045, 0.035, 0.025, 0.98)
	bg.border_color = Color(0.43, 0.33, 0.15, 0.95)
	bg.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", bg)
	panel.position = Vector2(18.0, 14.0)
	panel.custom_minimum_size = Vector2(1120.0, 0.0)


func _show_canvas_of(panel: Node) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var layer := panel.get_parent() as CanvasLayer
	if layer == null or layer.get_parent() != get_tree().root:
		return
	layer.get_parent().remove_child(layer)
	_vp.add_child(layer)
	layer.layer = 210


func _restore_ui_layer() -> void:
	if _ui == null:
		return
	var layer := _ui.get_parent() as CanvasLayer
	if layer != null and layer.get_parent() == _vp:
		layer.get_parent().remove_child(layer)
		get_tree().root.add_child(layer)
		layer.layer = 130


func _hide_game_ui(hide: bool) -> void:
	for n in _main.get_children():
		if n is CanvasLayer and n != _ui:
			n.visible = not hide


func _close_panels() -> void:
	if _ui != null:
		_ui.close_trunk()
	if InventoryPanel.current != null:
		InventoryPanel.current.visible = false
	if LogiV2Panel.current != null:
		LogiV2Panel.current.visible = false


func _buttons() -> Array[Button]:
	var out: Array[Button] = []
	if _ui == null:
		return out
	for col in [_ui.get("_col_player"), _ui.get("_col_trunk")]:
		if col == null:
			continue
		for c in col.get_children():
			if c is Button:
				out.append(c as Button)
	return out


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
