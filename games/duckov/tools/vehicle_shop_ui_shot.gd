extends Node3D
## 只加载载具商人面板的截图工具：不加载主场景，避开天气环境依赖。
##
## 用法：
##   godot --path D:\GodotProject\warducks --display-driver windows \
##         --rendering-driver d3d12 --resolution 1600x900 \
##         res://games/duckov/tools/vehicle_shop_ui_shot.tscn

const OUT_DIR := "res://docs/04_开发报告/VEH_多功能战车截图"
const OUT_NAME := "03_商人上架.png"
const SIZE := Vector2i(1600, 900)

var _vp: SubViewport = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	var world := Node3D.new()
	world.name = "ShopUiWorld"
	_vp.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 4.0, 8.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.make_current()

	var mgr := VehicleManager.new()
	mgr.name = "VehicleManager"
	world.add_child(mgr)
	var svc := VehicleShopService.new()
	svc.name = "VehicleShopService"
	world.add_child(svc)

	var merchant := ShopMerchant.new()
	merchant.name = "VehicleMerchant"
	merchant.path_id = 900001
	merchant.faction = FactionDefs.ALLY
	merchant.add_to_group("shop_site")
	world.add_child(merchant)

	var player := (load("res://games/duckov/scenes/player.tscn") as PackedScene).instantiate() as Player
	player.name = "ShotPlayer"
	world.add_child(player)
	var inv := player.get_inventory()
	if inv != null:
		inv.money = 1000000

	var panel_root := (load("res://games/duckov/scenes/trader_panel.tscn") as PackedScene).instantiate()
	_vp.add_child(panel_root)
	await get_tree().process_frame
	var panel := panel_root.get_node_or_null("Panel") as TraderPanel
	if panel == null:
		print("[shop-ui-shot] 面板节点缺失")
		get_tree().quit(1)
		return
	panel.setup(player)
	panel.open_for(merchant)
	await get_tree().create_timer(0.6).timeout

	# 默认仍写多炮手报告那张；需要另存（例如验证货架补货）时用
	# `-- --out-dir=res://... --out-name=xxx.png`，不覆盖旧截图。
	var out_dir := OUT_DIR
	var out_name := OUT_NAME
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out-dir="):
			out_dir = a.trim_prefix("--out-dir=")
		elif a.begins_with("--out-name="):
			out_name = a.trim_prefix("--out-name=")
	var path := out_dir + "/" + out_name
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var img := _vp.get_texture().get_image()
	print("[shop-ui-shot] %s err=%d rows=%d" % [
		path, img.save_png(path),
		merchant.shop().vehicle_entries.size() if merchant.shop() != null else -1])
	get_tree().quit(0)
