extends Node3D
## LOG.4–LOG.6 专项截图：仓库箱装 / 基地锁定 / 载具箱容 / 据点视野。
## 必须用 capture 模式跑；输出到 tools/_logi_l20_*.png。

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 80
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
	match _frames:
		WARMUP:
			_setup()
			_open_site("depot_safe")
		WARMUP + 8:
			_save("res://games/duckov/tools/_logi_l20_depot.png")
			LogiV2Panel.close_current()
			_open_site("base_bridge", true)
		WARMUP + 16:
			_save("res://games/duckov/tools/_logi_l20_base_locked.png")
			LogiV2Panel.close_current()
			_setup_vehicle()
		WARMUP + 24:
			_save("res://games/duckov/tools/_logi_l20_vehicle.png", false)
			_close_vehicle()
			GmPanel.teleport_to(_player(), Vector2(400, -534))
		WARMUP + 34:
			_save("res://games/duckov/tools/_logi_l20_map_vision.png", false)
			_done = true
			get_tree().quit(0)


func _player() -> Node:
	return _game.get_tree().get_first_node_in_group("player")


func _service() -> LogiServiceV2:
	return LogiServiceV2.of(_game.get_tree())


func _setup() -> void:
	var svc := _service()
	var pack := LogiItemsV2.pack_of(_player())
	if svc == null or pack == null:
		print("[logi-l20-shot] 服务或背包缺失")
		return
	svc.reset_all()
	for k in LogiMats.KINDS:
		svc.gm_fill("depot_safe", k, mini(int(LogiMats.cap_of(k)), 160))
	# 玩家带 2 箱弹药 + 5 个已开箱弹药单位，证明“开箱/装箱”两个方向。
	LogiItemsV2.add_to(pack, "ammo", 10)
	LogiItemsV2.add_to(pack, "repair", 5)
	for _i in 5:
		VehicleItems.add_to(pack, LogiItemsV2.unit_for("ammo"), 1)
	GmPanel.teleport_to(_player(), Vector2(230, -613))


func _open_site(site_id: String, lock_base := false) -> void:
	var svc := _service()
	var site := _site(site_id)
	if svc == null or site == null:
		return
	if lock_base:
		for k in LogiMats.CONSUME:
			svc.gm_fill(site_id, k, -9999.0)
		svc.gm_fill(site_id, "shirt", -9999.0)
		svc.set_reserve(site_id, "ammo", 1.0)
	LogiV2Panel.open_for(site)


func _setup_vehicle() -> void:
	var v := _apc()
	if v == null:
		return
	v.trunk().cells.fill(null)
	GmPanel.teleport_to(_player(), Vector2(v.global_position.x + 2.0,
		v.global_position.z + 2.0))
	for _i in 7:
		VehicleItems.add_to(v.trunk(), LogiItemsV2.data_for("ammo"), 1)
	VehicleItems.add_to(v.trunk(), VehicleItems.jerrycan(), 1)
	var ui := _vehicle_ui()
	if ui != null:
		ui.open_trunk(v)


func _close_vehicle() -> void:
	var ui := _vehicle_ui()
	if ui != null:
		ui.close_trunk()


func _apc() -> Vehicle:
	for v in get_tree().get_nodes_in_group("vehicle"):
		var veh := v as Vehicle
		if veh != null and is_instance_valid(veh) and not veh.destroyed \
				and veh.def_id == "vehicle_apc":
			return veh
	# 出生点不再免费摆车；截图工具自己补一辆 APC。
	var mgr := _game.get_node_or_null("VehicleManager") as VehicleManager
	var shop := VehicleShopService.of(_game.get_tree())
	if mgr != null and shop != null:
		return mgr.spawn("vehicle_apc", shop.slot_position(FactionDefs.ALLY, 5), 180.0)
	return null


func _vehicle_ui() -> VehicleUI:
	for n in _game.get_children():
		if n is VehicleUI:
			return n as VehicleUI
	return null


func _site(site_id: String) -> Node3D:
	for n in _game.get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and is_instance_valid(s) and str(s.get("site_id")) == site_id:
			return s
	return null


func _save(path: String, root := true) -> void:
	# 全屏 LogiV2Panel.open_for() 挂在 scene root；游戏内 HUD 挂在 _game 子树。
	var vp := get_viewport() if root else _vp
	var img := vp.get_texture().get_image()
	print("[logi-l20-shot] %s err=%d" % [path, img.save_png(path)])
