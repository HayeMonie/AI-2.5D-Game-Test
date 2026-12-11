extends Node3D
## SYS.6 通用现金的肉眼验收：同一个背包面板拍两张 —— 死前、死后。
##
## 要看的就一件事：左列那个「现金」数字两次都是 800000，而背包格子确实空了。
## 现金挂在 `Wallet`（跟着人走），货在背包里（跟着尸体走），所以掉货不掉钱。
##
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/sys6_wallet_shot.tscn
## 产物：tools/_wallet_before.png / _wallet_after.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)

var _vp: SubViewport = null
var _panel: Control = null
var _player: Player = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var game := (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(game)
	await _sec(3.0)
	_player = get_tree().get_first_node_in_group("player") as Player
	_panel = _find_panel(game)
	if _player == null or _panel == null:
		print("[wallet-shot] 场景没起来 player=%s panel=%s"
			% [str(_player != null), str(_panel != null)])
		get_tree().quit(1)
		return
	await _open()
	var inv := _player.get_inventory()
	print("[wallet-shot] 死前 现金=%d 已用格=%d" % [inv.money, inv.backpack.used_count()])
	_save("res://games/duckov/tools/_wallet_before.png")

	# 出生点在自家安全区（S-37 区内免疫），先把人挪出去才打得死
	_player.global_position += Vector3(600.0, 0.0, 600.0)
	await get_tree().process_frame
	_player.debug_suicide()
	await _sec(1.5)
	await _open()
	print("[wallet-shot] 死后 现金=%d 已用格=%d（货掉了、钱没动）"
		% [inv.money, inv.backpack.used_count()])
	_save("res://games/duckov/tools/_wallet_after.png")
	get_tree().quit(0)


## 开背包面板。离屏场景里 Tab 键的回执不好料，出图前再定一次 visible，
## 保证拍到的那一帧面板是开着的。
func _open() -> void:
	InventoryPanel.is_open = true
	_panel.visible = true
	_panel._refresh()
	# 面板是 `changed` 信号的订阅者：走一遍真信号，跟"死后刷新"那条路一致
	if _player != null and _player.get_inventory() != null:
		_player.get_inventory().changed.emit()
	await _frames(12)
	InventoryPanel.is_open = true
	_panel.visible = true
	await _frames(2)


func _find_panel(node: Node) -> Control:
	if node is InventoryPanel:
		return node as Control
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[wallet-shot] %s err=%d（拍的时候面板 visible=%s）" % [
		path, img.save_png(path), str(_panel.visible)])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
