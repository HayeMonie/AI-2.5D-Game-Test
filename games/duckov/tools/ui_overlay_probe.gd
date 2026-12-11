extends Node3D
## 二级界面 / 小地图的显示层级验收（UI overlay z-order）。
##
## 复现的问题：打开仓库（`depot_safe`）/ 背包时，左上角常驻小地图盖在面板
## 内容上。验收分三层：
##   1. 场景层：每个全屏二级界面场景的 CanvasLayer 必须高于 MapHud（110）；
##   2. 运行时层：后勤 v2 / 设置这种现建的界面也必须套 130 的 CanvasLayer；
##   3. 画面层：仓库打开前后各截一张图，左上角小地图矩形必须明显变暗
##      （地图停画了），关掉面板再恢复。
##
## 用法（截图需要窗口模式；SubViewport 在 --headless 下取不到像素）：
##   godot --path D:\GodotProject\warducks \
##     res://games/duckov/tools/ui_overlay_probe.tscn
##
## 产物：
##   games/duckov/tools/_ui_overlay_before.png   小地图常驻
##   games/duckov/tools/_ui_overlay_depot.png    仓库面板打开（小地图停画）
##   games/duckov/tools/_ui_overlay_after.png    关掉仓库后恢复
##   games/duckov/tools/_ui_overlay_inventory.png 背包打开（同样没有小地图）
##   games/duckov/tools/_ui_overlay_trader.png   商人打开（交易页铺满，不再给地图让位）
##   games/duckov/tools/_ui_overlay_settings.png 设置打开（裸 Control 套层后仍铺满）
##   games/duckov/tools/_ui_overlay.log          断言明细

const MAIN := "res://games/duckov/scenes/main.tscn"
const UiLayers := preload("res://games/duckov/scripts/ui/ui_layers.gd")
const SHOT_DIR := "res://games/duckov/tools"
const WARMUP := 90
## 用工程设计分辨率，Control 坐标和真机（canvas_items 拉伸）一致
const SIZE := Vector2i(1152, 648)
## 小地图矩形（map_ui.gd MINI_LEFT / MINI_TOP / MINI_SIZE）
const MINI_RECT := Rect2i(16, 100, 176, 176)
const MODAL_SCENES := [
	"res://games/duckov/scenes/inventory.tscn",
	"res://games/duckov/scenes/logi.tscn",
	"res://games/duckov/scenes/trader_panel.tscn",
	"res://games/duckov/scenes/gunsmith.tscn",
	"res://games/duckov/scenes/economy_panel.tscn",
	"res://games/duckov/scenes/raid_panel.tscn",
]

var _vp: SubViewport = null
var _game: Node = null
var _map: MapHud = null
var _ok := 0
var _failed := 0
var _report: Array[String] = []


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await _wait(WARMUP)

	_map = _find_map(_game)
	_check("找到小地图", _map != null)
	if _map == null:
		_finish()
		return
	var map_layer := _map.get_parent() as CanvasLayer
	_check("MapHud 图层 = %d（场景同值）" % MapHud.LAYER,
		map_layer != null and map_layer.layer == MapHud.LAYER)
	_check("开局没有二级界面", not UiGuard.fullscreen_panel_open())

	_check_scene_layers()
	_check_runtime_layers()

	var site := _site("depot_safe")
	_check("找到 depot_safe 站点", site != null)
	if site == null:
		_finish()
		return
	_fill_depot()
	_teleport_to_depot()
	await _wait(6)

	var before := _viewport_image()
	_check("仓库打开前小地图在画", not _map.minimap_suppressed())
	_save(before, "before")

	LogiV2Panel.open_for(site)
	await _wait(6)
	_check("仓库面板已打开", LogiV2Panel.is_open and LogiV2Panel.current != null)
	if LogiV2Panel.current == null:
		_finish()
		return
	var layer := LogiV2Panel.current.get_parent() as CanvasLayer
	_check("仓库面板图层 %s ≥ %d" % [str(layer.layer if layer != null else -1),
		UiLayers.MODAL], layer != null and layer.layer >= UiLayers.MODAL)
	_check("仓库开着时小地图停画", _map.minimap_suppressed())

	# 把面板层挪进同一个 SubViewport 再截图：真机上面板也在最上层，
	# 这样一张图里同时有游戏、HUD 和面板。
	if layer != null:
		layer.reparent(_vp)
	await _wait(4)
	var depot := _viewport_image()
	_save(depot, "depot")
	_check_minimap_luma(before, depot)

	# 二级界面压过地图：大地图还开着的话应当被自动收起
	_map._open()
	await _wait(3)
	_check("面板开着时大地图自动收起", not MapHud.is_open)

	LogiV2Panel.close_current()
	await _wait(6)
	_check("关掉仓库后小地图回来", not _map.minimap_suppressed())
	_save(_viewport_image(), "after")

	# 背包（Tab）：另一块用户点名的二级界面，走真机同一条 `_toggle()`
	var inv := _find_node(_game, InventoryPanel) as InventoryPanel
	_check("找到背包面板", inv != null)
	if inv != null:
		inv._toggle()
		await _wait(4)
		_check("背包开着时小地图停画", _map.minimap_suppressed() and InventoryPanel.is_open)
		_save(_viewport_image(), "inventory")
		inv._toggle()
		await _wait(4)
		_check("关掉背包后小地图回来", not _map.minimap_suppressed())

	# 商人（E）：交易 / 任务 / 车库三页共用一块面板。旧版给左上角让了 208 px，
	# 现在地图在面板下面，内容直接铺满。
	var trader := _find_node(_game, TraderPanel) as TraderPanel
	var merchant := _find_node(_game, ShopMerchant) as ShopMerchant
	_check("找到商人面板与商人", trader != null and merchant != null)
	if trader != null and merchant != null:
		trader.open_for(merchant)
		await _wait(4)
		_check("商人开着时小地图停画", _map.minimap_suppressed() and TraderPanel.is_open)
		_check("商人内容铺满（左偏移 %.0f）" % trader.content_left(),
			trader.content_left() <= 40.0)
		_save(_viewport_image(), "trader")
		trader.close()
		await _wait(4)

	# 设置（F10）：裸 Control 现在套了 CanvasLayer 130，尺寸不能被套层弄丢
	var settings := _find_node(_game, SettingsPanel) as SettingsPanel
	_check("找到设置面板", settings != null)
	if settings != null:
		settings._toggle()
		await _wait(4)
		_check("设置面板铺满视口（%.0f×%.0f）" % [settings.size.x, settings.size.y],
			settings.size.x >= float(SIZE.x) * 0.9 and settings.size.y >= float(SIZE.y) * 0.9)
		_check("设置开着时小地图停画", _map.minimap_suppressed() and SettingsPanel.is_open)
		_save(_viewport_image(), "settings")
		settings._toggle()
		await _wait(4)
	_finish()


func _check_scene_layers() -> void:
	for path in MODAL_SCENES:
		var scene := load(path) as PackedScene
		var inst := scene.instantiate() as CanvasLayer
		var layer := inst.layer if inst != null else -1
		_check("%s 图层 %d > 地图 %d" % [path.get_file(), layer, MapHud.LAYER],
			inst != null and layer > MapHud.LAYER and layer >= UiLayers.MODAL)
		if inst != null:
			inst.free()


func _check_runtime_layers() -> void:
	var settings := _find_node(_game, SettingsPanel)
	_check("设置面板套了 CanvasLayer %d" % UiLayers.MODAL,
		settings != null and _canvas_layer_of(settings) == UiLayers.MODAL)
	var help := _find_node(_game, TutorialHelp)
	_check("教学手册图层 %d" % UiLayers.MODAL,
		help != null and _canvas_layer_of(help) == UiLayers.MODAL)
	_check("队伍物资面板图层 %d" % TeamLogiPanel.LAYER,
		TeamLogiPanel.LAYER >= UiLayers.MODAL)


## 左上角小地图矩形：打开仓库后必须明显变暗（说明地图那一块不再绘制）。
func _check_minimap_luma(before: Image, after: Image) -> void:
	if before == null or after == null:
		_check("小地图矩形亮度对比", false, "截图缺失")
		return
	var b := _mean_luma(before, MINI_RECT)
	var a := _mean_luma(after, MINI_RECT)
	_check("仓库打开后小地图矩形变暗（%.3f → %.3f）" % [b, a], a < b * 0.75,
		"before=%.3f after=%.3f" % [b, a])


func _mean_luma(img: Image, r: Rect2i) -> float:
	var total := 0.0
	var n := 0
	for y in range(r.position.y, r.end.y, 3):
		for x in range(r.position.x, r.end.x, 3):
			total += img.get_pixel(x, y).get_luminance()
			n += 1
	return total / maxf(float(n), 1.0)


func _viewport_image() -> Image:
	if _vp == null:
		return null
	return _vp.get_texture().get_image()


func _save(img: Image, suffix: String) -> void:
	if img == null or img.is_empty():
		_check("截图 %s 有渲染结果" % suffix, false)
		return
	var path := "%s/_ui_overlay_%s.png" % [SHOT_DIR, suffix]
	var err := img.save_png(path)
	_check("截图 %s 已保存" % suffix, err == OK, "err=%d %s" % [err, path])
	print("[ui-overlay] shot=%s" % path)


func _fill_depot() -> void:
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	for k in LogiMats.KINDS:
		svc.gm_fill("depot_safe", k, mini(int(LogiMats.cap_of(k)), 120))


func _teleport_to_depot() -> void:
	var player := get_tree().get_first_node_in_group("player") as Player
	if player != null:
		GmPanel.teleport_to(player, Vector2(230, -613))


func _site(site_id: String) -> Node3D:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and is_instance_valid(s) and str(s.get("site_id")) == site_id:
			return s
	return null


func _find_map(root: Node) -> MapHud:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MapHud:
			return n as MapHud
		for c in n.get_children():
			stack.append(c)
	return null


func _find_node(root: Node, cls) -> Node:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if is_instance_of(n, cls):
			return n
		for c in n.get_children():
			stack.append(c)
	return null


func _canvas_layer_of(n: Node) -> int:
	var cur := n
	while cur != null:
		if cur is CanvasLayer:
			return (cur as CanvasLayer).layer
		cur = cur.get_parent()
	return -1


func _wait(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _check(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		_ok += 1
		_report.append("PASS " + label)
		print("[ui-overlay] PASS %s" % label)
	else:
		_failed += 1
		var line := "FAIL %s%s" % [label, (" | " + detail) if detail != "" else ""]
		_report.append(line)
		print("[ui-overlay] %s" % line)


func _finish() -> void:
	var summary := "RESULT checks=%d failed=%d" % [_ok, _failed]
	_report.append(summary)
	print("[ui-overlay] %s" % summary)
	var f := FileAccess.open("%s/_ui_overlay.log" % SHOT_DIR, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_report) + "\n")
		f.close()
	get_tree().quit(0 if _failed == 0 else 1)
