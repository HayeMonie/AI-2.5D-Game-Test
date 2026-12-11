extends Node3D
## SYS.2 肉眼验收四连拍（真跑 main.tscn，离屏渲染后存 PNG）：
##   a 物品栏：锁格 / 标记 / 快捷栏 / 负重
##   b 容器视图：只收指定类别
##   c 搜刮中：进度条 + 已摸出的格子
##   d 摸完：全部显形 + 右栏详情
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/sys2_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: InventoryPanel = null
var _comp: InventoryComponent = null
var _corpse: Corpse = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find_panel(_game)
		var p := _game.get_node("Player") as Player
		_comp = p.get_inventory() if p != null else null
		if _panel == null or _comp == null:
			print("[sys2-shot] 面板/背包组件没取到")
			_done = true
			get_tree().quit(1)
			return
		InventoryPanel.is_open = true
		_panel.visible = true
		_panel._refresh()
	if _frames == WARMUP + 6:
		# 锁一格 + 标记一格，顺带把详情栏刷出来
		_comp.backpack.toggle_lock(2)
		_comp.mark_cell(8)
		_panel._sel_cell = 0
		_panel._refresh()
		print("[sys2-shot] 锁格=%s 标记格8=%s 负重=%.1f/%.1f 已用=%d/%d" % [
			str(_comp.backpack.locked), str(_comp.is_marked(8)),
			_comp.total_weight(), _comp.max_weight(),
			_comp.backpack.used_count(), _comp.backpack.cells.size()])
	if _frames == WARMUP + 10:
		_save("res://games/duckov/tools/_sys2_a_inventory.png")
	if _frames == WARMUP + 14:
		# 容器视图：先塞两件东西（药品收、子弹拒），再切过去
		for i in _comp.backpack.cells.size():
			var s := _comp.backpack.get_stack(i)
			if s != null and s.data != null and s.data.is_container():
				var box := _comp.container_for(s)
				var med := ItemStack.new(ItemRegistry.item_by_id("med_bandage"), 2)
				var ammo := ItemStack.new(ItemRegistry.item_by_id("ammo_ar_1"), 30)
				var ok_med := box.add_stack(med) if box != null else false
				var ok_ammo := box.add_stack(ammo) if box != null else false
				_panel._container_stack = s
				_panel._sel_cell = -1
				print("[sys2-shot] 打开容器 %s（只收 %s）药品收下=%s 子弹收下=%s" % [
					s.data.display_name, str(s.data.container_categories),
					str(ok_med), str(ok_ammo)])
				break
		_panel._refresh()
	if _frames == WARMUP + 18:
		_save("res://games/duckov/tools/_sys2_b_container.png")
	if _frames == WARMUP + 22:
		_panel._container_stack = null
		_panel._refresh()
		var p2 := _game.get_node("Player") as Player
		var pos := p2.global_position + Vector3(1.2, 0.0, 1.2)
		_corpse = Corpse.spawn(pos, Corpse.Source.PLAYER, [
			{"item_id": "armor_lv2", "count": 1, "durability": 60.0},
			{"item_id": "med_bandage", "count": 2, "durability": 0.0},
			{"item_id": "ammo_ar_1", "count": 90, "durability": 0.0},
		])
		_corpse.search.begin()
		_panel.open_search(_corpse.search)
		print("[sys2-shot] 开搜 %s：%d 格 / 共 %.2fs" % [
			_corpse.search.label, _corpse.search.slot_count(),
			_corpse.search.total_time()])
	if _frames == WARMUP + 28:
		_corpse.search.tick(1.2)
		_panel._refresh_search()
		print("[sys2-shot] 搜索中 progress=%.2f 已摸出=%d" % [
			_corpse.search.progress, _corpse.search.revealed_count()])
	if _frames == WARMUP + 32:
		_save("res://games/duckov/tools/_sys2_c_searching.png")
	if _frames == WARMUP + 36:
		_corpse.search.tick(10.0)
		print("[sys2-shot] 摸完 已摸出=%d done=%s" % [
			_corpse.search.revealed_count(), str(_corpse.search.is_done())])
	if _frames == WARMUP + 40:
		_save("res://games/duckov/tools/_sys2_d_searched.png")
	if _frames == WARMUP + 44:
		_window_back_to_pack()
	if _frames == WARMUP + 48:
		_shot_context_menu()
	if _frames == WARMUP + 52:
		# 离屏视口抓的是上一帧，开窗和存图必须错开一帧才拍得到
		_save("res://games/duckov/tools/_sys2_e_contextmenu.png")
		_panel._close_menu()
	if _frames == WARMUP + 56:
		_shot_item_info()
	if _frames == WARMUP + 60:
		_save("res://games/duckov/tools/_sys2_f_iteminfo.png")
	if _frames == WARMUP + 64:
		_done = true
		get_tree().quit(0)


func _find_panel(node: Node) -> InventoryPanel:
	if node is InventoryPanel:
		return node as InventoryPanel
	for c in node.get_children():
		var found := _find_panel(c)
		if found != null:
			return found
	return null


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[sys2-shot] %s err=%d" % [path, img.save_png(path)])


## 收起搜刮：右列退回"我的背包"，三列布局保持不动。
func _window_back_to_pack() -> void:
	_panel.close_search()
	_panel._refresh()
	print("[sys2-shot] 收手后 右列=%s 面板可见=%s" % [
		str(_panel._search == null), str(_panel.visible)])


## 右键菜单：拿玩家背包第一个非空格子，按它的中心点呼出菜单。
func _shot_context_menu() -> void:
	var idx := -1
	for i in _comp.backpack.cells.size():
		if _comp.backpack.get_stack(i) != null:
			idx = i
			break
	if idx < 0 or idx >= _panel._cell_buttons.size():
		print("[sys2-shot] 找不到可右键的格子")
		return
	var b := _panel._cell_buttons[idx] as Button
	var center := b.get_global_rect().get_center()
	_panel._open_menu_at(center)
	var n := _panel._menu_box.get_child_count() if _panel._menu_box != null else -1
	print("[sys2-shot] 右键格子%d 菜单项=%d 可见=%s" % [
		idx, n, str(_panel._menu_layer.visible)])


## 双击物品信息弹窗：同一个格子再双击一次。
func _shot_item_info() -> void:
	var idx := -1
	for i in _comp.backpack.cells.size():
		if _comp.backpack.get_stack(i) != null:
			idx = i
			break
	if idx < 0 or idx >= _panel._cell_buttons.size():
		print("[sys2-shot] 找不到可双击的格子")
		return
	var b := _panel._cell_buttons[idx] as Button
	_panel._open_info_at(b.get_global_rect().get_center())
	var n := _panel._info_box.get_child_count() if _panel._info_box != null else -1
	print("[sys2-shot] 双击格子%d 信息窗行数=%d 可见=%s" % [
		idx, n, str(_panel._info_layer.visible)])
