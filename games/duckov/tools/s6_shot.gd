extends Node3D
## 搜索面板肉眼验收：跑真实 main，摆一个箱子，把搜索界面摸到一半，截图。
## 产物：tools/_search_open.png
##   godot --path D:\GodotProject\warducks res://games/duckov/tools/s6_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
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
	if _frames != WARMUP:
		return
	_done = true
	var p := _game.get_node_or_null("Player") as Player
	var panel := InventoryPanel.current
	if p == null or panel == null:
		print("[s6-shot] 没有玩家或面板")
		get_tree().quit(1)
		return
	var box := ItemRegistry.item_by_id("container_l")
	var lc := LootContainer.new()
	_game.add_child(lc)
	lc.global_position = p.global_position + Vector3(1.2, 0.0, 0.0)
	lc.setup(box, LootContainer.roll_contents(box, 9))
	panel.open_search(lc.search)
	lc.search.begin()
	# 摸到大约六成：一半格子显形、一半还是 ? —— 一眼能看出"逐格揭示"
	var want := ceili(float(lc.search.slot_count()) * 0.6)
	for _i in 400:
		lc.search.tick(1.0 / 60.0)
		if lc.search.revealed_count() >= want:
			break
	panel._search_sig = ""
	panel._refresh_search()
	print("[s6-shot] 目标 %s 共 %d 格，显形 %d，背包 %d 堆" % [
		lc.search.label, lc.search.slot_count(), lc.search.revealed_count(),
		p.get_inventory().backpack.used_count()])
	await get_tree().process_frame
	await get_tree().process_frame
	var img := _vp.get_texture().get_image()
	print("[s6-shot] err=%d" % img.save_png("res://games/duckov/tools/_search_open.png"))
	get_tree().quit(0)
