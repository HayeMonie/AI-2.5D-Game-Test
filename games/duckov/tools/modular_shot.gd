extends Node3D
## 模块化改枪台肉眼验收：打开 B 键面板 -> 选枪口节点 -> 装消音器 -> 关面板看整枪。
## 用法: godot --path . --resolution 1280x720 res://games/duckov/tools/modular_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _panel: GunsmithPanel = null
var _inventory: InventoryComponent = null
var _done := false


func _ready() -> void:
	SettingsStore.cfg_path = "user://modular_shot_settings.cfg"
	SettingsStore.keybinds = {}
	SettingsStore.apply()
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player
	_cam = _game.get_node("Camera3D") as Camera3D
	_inventory = _player.get_inventory()


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find_panel(_game)
		if _panel == null:
			print("[modular_shot] 没找到改枪台")
			_done = true
			get_tree().quit(0)
			return
		# 给背包发几件模块件，模拟玩家已经买到/捡到
		for id in ["muzzle_ar_suppressor", "stock_ar_precision",
				"hg_ar_mlok_15", "mag_ar_40", "optic_ar_4x"]:
			_inventory.return_attachment(WeaponRegistry.attachment_by_id(id))
		GunsmithPanel.is_open = true
		_panel.visible = true
		_select_node("barrel")
	if _frames == WARMUP + 6:
		_save("res://games/duckov/tools/_modular_panel_barrel.png")
		print("[modular_shot] 装配树行数=%d" % _panel._slot_box.get_child_count())
	if _frames == WARMUP + 8:
		_select_node("muzzle")
	if _frames == WARMUP + 12:
		_save("res://games/duckov/tools/_modular_panel_muzzle.png")
		_click_candidate("消音器")
	if _frames == WARMUP + 18:
		_save("res://games/duckov/tools/_modular_panel_suppressor.png")
		var build := _player.get_weapon().get_build()
		print("[modular_shot] 枪口=%s 声音距离=%.0f 件数=%d" % [
			(build.get_node_part("muzzle").display_name
				if build.get_node_part("muzzle") != null else "空"),
			_player.get_weapon().get_stats().sound_range, build.part_count()])
	if _frames == WARMUP + 22:
		_select_node("stock")
	if _frames == WARMUP + 26:
		_save("res://games/duckov/tools/_modular_panel_stock.png")
		_click_candidate("精密可调枪托")
	if _frames == WARMUP + 32:
		_save("res://games/duckov/tools/_modular_panel_stock2.png")
		GunsmithPanel.is_open = false
		_panel.visible = false
	if _frames == WARMUP + 36:
		_world_shot()
	if _frames == WARMUP + 42:
		_save("res://games/duckov/tools/_modular_world_gun.png")
		_done = true
		get_tree().quit(0)


func _select_node(node_id: String) -> void:
	_panel._node = node_id
	var node := _panel._build.assembly.node(node_id)
	if node != null:
		_panel._slot = node.legacy_slot
	_panel._rebuild_preview()
	_panel._refresh()


func _click_candidate(keyword: String) -> void:
	for c in _all_buttons(_panel._part_box):
		if c.text.contains("\n") and c.text.contains(keyword) \
				and not c.text.contains("卸下") and not c.disabled:
			print("[modular_shot] 点击 %s" % c.text.split("\n")[0])
			c.pressed.emit()
			return
	print("[modular_shot] 没找到候选按钮: %s" % keyword)


func _all_buttons(node: Node) -> Array[Button]:
	var out: Array[Button] = []
	for c in node.get_children():
		var b := c as Button
		if b != null:
			out.append(b)
		out.append_array(_all_buttons(c))
	return out


func _world_shot() -> void:
	var model := _player.get_weapon().get_node_or_null("Model") as Node3D
	if model == null:
		return
	_cam.set_process(false)
	_cam.fov = 30.0
	var target := model.to_global(Vector3(0.0, -0.015, 0.02))
	_cam.global_position = target + model.global_transform.basis * Vector3(1.05, 0.34, -0.35)
	_cam.look_at(target, Vector3.UP)


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[modular_shot] %s err=%d" % [path, img.save_png(path)])


func _find_panel(node: Node) -> GunsmithPanel:
	if node is GunsmithPanel:
		return node as GunsmithPanel
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null
