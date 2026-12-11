extends Node
## BUG.32｜真实 UI 脚本 + 真实物品数据的轻量渲染取证。
##
## 这里直接实例化 InventoryPanel / VehicleUI / LogiV2Panel 三份线上脚本，
## 用 SubViewport 渲染，不加载整张关卡，避免 main.tscn 生成耗时掩盖 UI 本身。
## 用法：godot --path . --rendering-driver d3d12 --resolution 1600x900 \
##   res://games/duckov/tools/bug32_shots.tscn

const OUT := "res://docs/04_开发报告/BUG_20261112_BUG32_截图/"
const REF_E := "C:/Users/adrianxia/AppData/Local/Temp/bug1112_v2_imgs/row32_E.png"
const REF_F := "C:/Users/adrianxia/AppData/Local/Temp/bug1112_v2_imgs/row32_F.png"
const VEHICLE := preload("res://games/duckov/scenes/vehicle.tscn")
const FakePlayer := preload("res://games/duckov/tools/bug30r_fake_player.gd")
const INVENTORY_PANEL := preload("res://games/duckov/scripts/inventory_ui.gd")
const VEHICLE_UI := preload("res://games/duckov/scripts/vehicle/vehicle_ui.gd")
const LOGI_PANEL := preload("res://games/duckov/scripts/logistics/v2/logi_v2_panel.gd")
const FRAMES := 4

var _vp: SubViewport = null
var _layer: CanvasLayer = null
var _comp: InventoryComponent = null
var _player: Node = null
var _inv: InventoryPanel = null
var _vehicle_ui: VehicleUI = null
var _vehicle: Vehicle = null
var _logi: Control = null
var _failures := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = Vector2i(1600, 900)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var bg := ColorRect.new()
	bg.color = Color(0.035, 0.04, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(bg)
	ItemRegistry.reload()
	_build_panels()
	await _frames(3)
	await _reference_shot()
	_stock(false)
	await _shot("BUG32_01_背包四类占位", "inventory", _inventory_lines(false))
	await _shot("BUG32_01B_旋转前", "inventory", _inventory_lines(false))
	_stock(true)
	await _shot("BUG32_02_背包旋转前后", "inventory", _inventory_lines(true))
	await _shot("BUG32_03_后备箱紧凑网格", "trunk", _trunk_lines())
	await _shot("BUG32_04_仓库紧凑网格", "depot", _depot_lines())
	await _shot("BUG32_05_三面板与参考图总览", "overview", _overview_lines())
	print("[bug32-shots] 完成 7 张 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _build_panels() -> void:
	_comp = InventoryComponent.new()
	_comp.name = "Bug32InventoryComponent"
	add_child(_comp)
	# _ready() 会按基础容量 10 格同步一次；在它完成后再替换成 7×5，
	# 否则 _sync_capacity() 又把取证背包压回 10 格。
	_comp.backpack = Inventory.new(35, 7)
	var svc := LogiServiceV2.new()
	svc.auto_spawn = false
	svc.enabled = false
	add_child(svc)
	# 用与游戏一致的常量登记仓库角色；同时给站点实体补上 site_id，
	# 保证面板 _open() 的 role_of() 落到 _fill_depot() 分支。
	svc.call("register_site", "depot_safe", LogiSitesV2.ROLE_DEPOT,
		{"zone": LogiSitesV2.ZONE_SAFE})
	_player = Node.new()
	_player.set_script(FakePlayer)
	_player.call("setup", Inventory.new(35, 7))
	add_child(_player)
	_inv = INVENTORY_PANEL.new()
	_inv.name = "Bug32InventoryPanel"
	_inv.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(_inv)
	_inv.setup(_comp)
	_inv.visible = false
	_vehicle_ui = VEHICLE_UI.new()
	_vp.add_child(_vehicle_ui)
	_vehicle_ui.set_process(false)
	_vehicle_ui.set("_player", _player)
	_vehicle_ui.set("_manager", VehicleManager.new())
	_vehicle_ui.set("_trunk_title", Label.new())
	_vehicle_ui.set("_trunk_hint", Label.new())
	_vehicle_ui.set("_col_player", VBoxContainer.new())
	_vehicle_ui.set("_col_trunk", VBoxContainer.new())
	# VehicleUI 的躯干 HUD 也走 _ready()，但取证只需要后备箱面板；
	# 真实 _build_trunk() 会把 _trunk_root 建在自己的 CanvasLayer 下。
	_vehicle_ui.set("_trunk_root", null)
	_vehicle_ui.call("_build_trunk")
	_vehicle = (VEHICLE as PackedScene).instantiate() as Vehicle
	_vehicle.def_id = "vehicle_apc"
	_vehicle.set("_trunk", Inventory.new(14, 7))
	_vehicle.set("_ammo_bay", Inventory.new(3, 3))
	add_child(_vehicle)
	_logi = Control.new()
	_logi.set_script(LOGI_PANEL)
	_logi.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vp.add_child(_logi)
	_logi.visible = false
	_logi.set("_player", _player)
	_logi.call("_open", _fake_site("depot_safe"))


func _fake_site(id: String) -> Node3D:
	var site := Node3D.new()
	site.name = id
	site.set_script(load("res://games/duckov/scripts/logistics/v2/logi_site_v2.gd"))
	site.set("site_id", id)
	add_child(site)
	return site


func _stock(rotated: bool) -> void:
	var pack := _comp.backpack
	if pack.cells.size() < 35 or pack.columns != 7:
		pack = Inventory.new(35, 7)
		_comp.backpack = pack
	for i in pack.cells.size():
		pack.cells[i] = null
	pack.rotated.clear()
	pack.locked.clear()
	var items := [
		["med_medkit", 2, 0], ["drink_water", 100, 1],
		["wpn_m4", 1, 2], ["container_m", 6, 5],
		["armor_lv2", 1, 7], ["wpn_ak47", 1, 11],
		["ammo_ar_1", 500, 20],
	]
	for row in items:
		var d := ItemRegistry.item_by_id(str(row[0]))
		if d == null:
			continue
		var at := int(row[2])
		if pack.place_at(at, ItemStack.new(d, int(row[1]))):
			if str(row[0]) == "wpn_m4" and rotated:
				pack.set_rotated(at, true)
	_inv._refresh()
	var trunk := _vehicle.trunk() as Inventory
	for i in trunk.cells.size():
		trunk.cells[i] = null
	for row in [["ammo_ar_1", 150, 0], ["ammo_sht_1", 40, 1],
			["ammo_smg_1", 120, 2], ["wpn_m4", 1, 4]]:
		var d2 := ItemRegistry.item_by_id(str(row[0]))
		if d2 != null:
			trunk.place_at(int(row[2]), ItemStack.new(d2, int(row[1])))
	var bay := _vehicle.ammo_bay() as Inventory
	for i in bay.cells.size():
		bay.cells[i] = null
	var box := ItemRegistry.item_by_id("ammo_sht_1")
	if box != null:
		bay.place_at(0, ItemStack.new(box, 40))


func _reference_shot() -> void:
	var e := Image.load_from_file(REF_E)
	var f := Image.load_from_file(REF_F)
	var img := Image.create(1600, 900, false, Image.FORMAT_RGB8)
	img.fill(Color(0.035, 0.04, 0.05))
	if e != null:
		_place(img, e, Rect2(0.0, 70.0, 800.0, 780.0))
	else:
		_failures += 1
	if f != null:
		_place(img, f, Rect2(800.0, 70.0, 800.0, 780.0))
	else:
		_failures += 1
	var err := img.save_png(OUT + "BUG32_00_参考图E与F并排.png")
	print("[bug32-shots] 参考图并排 err=%d" % err)
	if err != OK:
		_failures += 1
	await _frames(1)


func _place(dst: Image, src: Image, box: Rect2) -> void:
	var copy := src.duplicate() as Image
	var scale := minf(box.size.x / float(src.get_width()),
		box.size.y / float(src.get_height()))
	copy.resize(int(src.get_width() * scale), int(src.get_height() * scale),
		Image.INTERPOLATE_LANCZOS)
	dst.blit_rect(copy, Rect2(Vector2.ZERO, copy.get_size()),
		box.position + (box.size - Vector2(copy.get_size())) * 0.5)


func _shot(key: String, mode: String, lines: Array[String]) -> void:
	_inv.visible = mode == "inventory" or mode == "overview"
	_vehicle_ui.set("trunk_open", mode == "trunk")
	var trunk_root := _vehicle_ui.get("_trunk_root") as Control
	if trunk_root != null:
		trunk_root.visible = mode == "trunk"
		if mode == "trunk":
			_vehicle_ui.call("_fit_trunk_panel")
			_vehicle_ui.set("_trunk_vehicle", _vehicle)
			_vehicle_ui.set("trunk_open", true)
			_vehicle_ui.call("_set_trunk_status", "就绪 / 左键点格子 / X 关闭")
			_vehicle_ui.call("_refresh_trunk")
		else:
			_vehicle_ui.set("_trunk_vehicle", null)
	_logi.visible = mode == "depot" or mode == "overview"
	if mode == "overview":
		# 总览把背包中栏和仓库同屏左右并排；三面板逐张图见 01～04。
		_inv.position = Vector2(-360.0, 0.0)
		_logi.position = Vector2(360.0, -80.0)
		_inv.scale = Vector2(0.72, 0.72)
		_logi.scale = Vector2(0.72, 0.72)
	else:
		_inv.position = Vector2.ZERO
		_logi.position = Vector2.ZERO
		_inv.scale = Vector2.ONE
		_logi.scale = Vector2.ONE
	_make_banner(key, lines)
	await _frames(FRAMES)
	var img := _vp.get_texture().get_image()
	if img == null:
		push_error("[bug32-shots] %s 视口纹理为空（需要窗口渲染模式）" % key)
		_failures += 1
		return
	var path := OUT + key + ".png"
	var err := img.save_png(path)
	print("[bug32-shots] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	if err != OK:
		_failures += 1
	if _layer != null:
		_layer.queue_free()
		_layer = null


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
	box.add_theme_constant_override("separation", 3)
	panel.add_child(box)
	var title := Label.new()
	title.text = key
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	for line in lines:
		var lab := Label.new()
		lab.text = "· " + line
		lab.add_theme_font_size_override("font_size", 13)
		lab.add_theme_color_override("font_color", Color(0.90, 0.93, 0.96))
		box.add_child(lab)
	DuckovSkin.apply(panel)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.035, 0.03, 0.025, 0.96)
	bg.border_color = Color(0.43, 0.33, 0.15, 0.95)
	bg.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", bg)
	panel.position = Vector2(20.0, 760.0)
	panel.custom_minimum_size = Vector2(1560.0, 0.0)


func _inventory_lines(rotated: bool) -> Array[String]:
	return [
		"参考图 F：相邻格仅 1 px 细分隔线；当前格距=%.0f px，圆角=0" %
			InventoryGridRenderer.GRID_GAP,
		"四类占位：1×1 药品 / 1×3 步枪 / 2×2 护甲 / 2×3 大型枪；图标按整块铺满",
		"数量字号 8–11 px 贴右下角；空格 / 有物格底色统一偏暗",
		"旋转：%s" % ("M4 3×1→1×3，图标跟随转置且不裁切" if rotated
			else "M4 保持 3×1，后绘制层覆盖首格图标与纯黑后续格"),
	]


func _trunk_lines() -> Array[String]:
	return [
		"后备箱 B / T / A 三组格子改用 GridContainer，间距 %.0f px；保留点击装卸与 BUG.30R 文案" %
			InventoryGridRenderer.GRID_GAP,
		"共用后绘制层：统一格底、整块外框、跨格图标、右下角小字",
	]


func _depot_lines() -> Array[String]:
	return [
		"仓库库存槽与后勤背包接入同一 InventoryGridRenderer；去掉彩色圆角槽",
		"格底统一偏暗，靠物资图标区分；数量 / 容量小字贴右下角",
	]


func _overview_lines() -> Array[String]:
	return [
		"左侧背包 / 右侧仓库同屏；01～04 逐张给出背包、旋转、后备箱、仓库",
		"三面板共享常量：gap=%.0f px / border=%.0f px / count 8–11 px / 0 圆角" % [
			InventoryGridRenderer.GRID_GAP, InventoryGridRenderer.BORDER],
	]


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
