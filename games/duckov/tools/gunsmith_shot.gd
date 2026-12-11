extends Node3D
## 改枪台肉眼验收：跑真实 main，按 B 打开改枪台，点一个枪口配件装上，截两张图。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/gunsmith_shot.tscn
## 产物：tools/_bench_open.png（面板开着）、tools/_bench_gun.png（关掉面板看枪身）、
##       tools/_bench_muzzle.png（枪口局部）

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _panel: Control = null
var _picked_btn: Button = null
var _fallback_btn: Button = null
var _done := false


func _ready() -> void:
	SettingsStore.cfg_path = "user://gunsmith_shot_settings.cfg"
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


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find_panel(_game)
		if _panel == null:
			print("[bench] 没找到改枪台面板")
			_done = true
			get_tree().quit(0)
			return
		_key(KEY_B)
	if _frames == WARMUP + 4:
		# B 键在离屏 SubViewport 里不一定能走到面板，兜底直接开
		if not _panel.visible:
			print("[bench] fallback_open=true reason=key_did_not_reach_panel")
			GunsmithPanel.is_open = true
			_panel.visible = true
			_panel._refresh()
		else:
			print("[bench] fallback_open=false opened_by_key=true")
	if _frames == WARMUP + 6:
		_click_part("消音")
	if _frames == WARMUP + 10:
		_save("res://games/duckov/tools/_bench_open.png")
		print("[bench] 已装配件=%s 声音距离=%.0f" % [
			_mounted_names(), _player.get_weapon().get_stats().sound_range])
		_log_mount()
	if _frames == WARMUP + 14:
		_key(KEY_B)
		if _panel.visible:
			GunsmithPanel.is_open = false
			_panel.visible = false
	if _frames == WARMUP + 18:
		_close_up(Vector3(0.6, 0.0, 0.8).normalized(), 2.0)
	if _frames == WARMUP + 24:
		_save("res://games/duckov/tools/_bench_gun.png")
	if _frames == WARMUP + 26:
		_muzzle_close_up()
	if _frames == WARMUP + 30:
		_save("res://games/duckov/tools/_bench_muzzle.png")
	if _frames == WARMUP + 32:
		_stock_close_up()
	if _frames == WARMUP + 36:
		_save("res://games/duckov/tools/_bench_stock.png")
		_done = true
		get_tree().quit(0)


func _find_panel(node: Node) -> Control:
	if node is GunsmithPanel:
		return node as Control
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


## 点配件列表里名字含 keyword 的那个按钮（模拟玩家点击装配件）。
func _click_part(keyword: String) -> void:
	_picked_btn = null
	_fallback_btn = null
	_collect_buttons(_panel, keyword)
	var picked := _picked_btn if _picked_btn != null else _fallback_btn
	if picked == null:
		print("[bench] 面板里没有可点的配件按钮")
		return
	print("[bench] 点击配件按钮: %s" % picked.text.split("\n")[0])
	picked.pressed.emit()


func _collect_buttons(node: Node, keyword: String) -> void:
	for c in node.get_children():
		var b := c as Button
		if b == null:
			_collect_buttons(c, keyword)
			continue
		if b.text.contains("卸下"):
			continue
		if _fallback_btn == null:
			_fallback_btn = b
		if b.text.contains(keyword):
			_picked_btn = b


func _mounted_names() -> String:
	var names: Array[String] = []
	for a in _player.get_weapon().get_build().mounted_list():
		names.append((a as AttachmentData).display_name)
	return ", ".join(names) if not names.is_empty() else "（无）"


func _log_mount() -> void:
	var build := _player.get_weapon().get_build()
	if build == null or build.data == null:
		return
	var slot_xf := build.data.get_socket(WeaponDefs.SlotType.MUZZLE)
	var att := build.get_attachment(WeaponDefs.SlotType.MUZZLE)
	if att == null:
		print("[bench] 枪口没有配件")
		return
	var mount := att.mount_transform(slot_xf)
	print("[bench] 枪口挂点=%s 消音器后端=%s 差值=%s" % [
		slot_xf.origin, mount.origin, mount.origin - slot_xf.origin])


func _close_up(local_dir: Vector3, dist: float) -> void:
	_cam.set_process(false)
	_cam.fov = 35.0
	var dir := (_player.global_transform.basis * local_dir).normalized()
	_cam.global_position = _player.global_position + dir * dist + Vector3(0.0, 1.45, 0.0)
	_cam.look_at(_player.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _muzzle_close_up() -> void:
	var model := _player.get_weapon().get_node_or_null("Model") as Node3D
	if model == null:
		return
	_cam.set_process(false)
	_cam.fov = 34.0
	var build := _player.get_weapon().get_build()
	var attachment := build.get_attachment(WeaponDefs.SlotType.MUZZLE)
	var target := model.global_position
	if attachment != null:
		target = model.to_global(attachment.mount_transform(
			build.data.get_socket(WeaponDefs.SlotType.MUZZLE)).origin)
	var local_offset := Vector3(0.9, 0.42, -0.55)
	_cam.global_position = target + model.global_transform.basis * local_offset
	_cam.look_at(target, Vector3.UP)


func _stock_close_up() -> void:
	var model := _player.get_weapon().get_node_or_null("Model") as Node3D
	if model == null:
		return
	_cam.set_process(false)
	_cam.fov = 36.0
	var target := model.to_global(Vector3(0.0, 0.072, -0.33))
	var local_dir := Vector3(0.9, 0.42, -0.34).normalized()
	_cam.global_position = target + model.global_transform.basis * local_dir * 0.48
	_cam.look_at(target, Vector3.UP)


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[bench] %s err=%d" % [path, img.save_png(path)])


func _key(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	Input.parse_input_event(ev)
