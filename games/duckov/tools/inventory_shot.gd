extends Node3D
## 背包面板肉眼验收：跑真实 main，按 Tab 打开物品栏，选中一格看详情，截图。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/inventory_shot.gd 所在的场景 inventory_shot.tscn
## 产物：tools/_inv_open.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _panel: Control = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames == WARMUP:
		_panel = _find_panel(_game)
		if _panel == null:
			print("[inv-shot] 没找到物品栏面板")
			_done = true
			get_tree().quit(1)
			return
		_key(KEY_TAB)
	if _frames == WARMUP + 4:
		# Tab 在离屏 SubViewport 里不一定能走到面板，兜底直接开
		if not _panel.visible:
			InventoryPanel.is_open = true
			_panel.visible = true
			_panel._refresh()
	if _frames == WARMUP + 8:
		# 选中第一个非空格子，把右侧详情和操作按钮刷出来
		var comp := (_game.get_node("Player") as Player).get_inventory()
		if comp != null:
			for i in comp.backpack.cells.size():
				if not comp.backpack.is_empty_cell(i):
					_panel._sel_cell = i
					break
			_panel._refresh()
			print("[inv-shot] 格子=%d 已用=%d 容量=%d 负重=%.1f / %.1f kg（%s）" % [
				comp.backpack.cells.size(), comp.backpack.used_count(), comp.capacity(),
				comp.total_weight(), comp.max_weight(), comp.weight_tier_name()])
			if comp.attributes != null and comp.attributes.stats != null:
				var st := comp.attributes.stats
				print("[inv-shot] 属性表 MaxWeight=%.1f InventoryCapacity=%.1f 装备加成 格=%d 负重=%.1f" % [
					st.get_value(CharacterStats.K_MAX_WEIGHT),
					st.get_value(CharacterStats.K_INVENTORY_CAPACITY),
					comp.equipment.capacity_bonus(), comp.equipment.weight_bonus()])
			var names: Array[String] = []
			for i in comp.backpack.cells.size():
				var s := comp.backpack.get_stack(i)
				if s != null and s.data != null:
					names.append("%d:%s×%d" % [i, s.data.display_name, s.count])
			print("[inv-shot] 背包内容: %s" % ", ".join(names))
			var worn: Array[String] = []
			for slot in comp.equipment.slots:
				var st2 := comp.equipment.get_stack(int(slot))
				if st2 != null and st2.data != null:
					worn.append("%s:%s" % [ItemDefs.slot_name(int(slot)), st2.data.display_name])
			print("[inv-shot] 身上: %s" % ", ".join(worn))
	if _frames == WARMUP + 10:
		_save("res://games/duckov/tools/_inv_open.png")
		_done = true
		get_tree().quit(0)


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
	print("[inv-shot] %s err=%d" % [path, img.save_png(path)])


func _key(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	Input.parse_input_event(ev)
