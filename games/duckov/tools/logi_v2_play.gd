extends Node3D
## 后勤 v2 专用试炼场：**只有后勤**。
##
## 平地 + 光照 + 真玩家 + 相机 + HUD + LogiServiceV2（12 个站点），其他一概没有：
## 没有敌人 / 雾 / 掉落 / 商店 / 任务 / 天气 / 载具 / 据点核心 / v1 后勤，
## 也不进 main.tscn —— 主场景里那些系统一概不加载，专心验证后勤链。
##
## 平时屏幕上**没有任何面板**。跑链操作全部集成在 GM 面板（` 键）的
## 「后勤 v2 · Foxhole 供应链」区：跑链三步 + 快进 + 重置 + 需求板 + 一键补给。
## 链路：按 E 采集（真读条）→ 跑链·存料下单建材 → 跑链·转厂下单弹药
## → 跑链·弹药入大库 → 一键补给 → 快进看消耗。
##
## 用法：MagicLomix 里运行本场景（选中 logi_v2_play.tscn 按 F6）。

const PLAYER := "res://games/duckov/scenes/player.tscn"
const HUD_SCENE := "res://games/duckov/scenes/hud.tscn"
const VITALS_SCENE := "res://games/duckov/scenes/vitals_hud.tscn"
const INVENTORY_SCENE := "res://games/duckov/scenes/inventory.tscn"
const MAP_SCENE := "res://games/duckov/scenes/map_ui.tscn"
const SERVICE := "res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"
const CAMERA := "res://games/duckov/scripts/top_down_camera.gd"
const GM_SCENE := "res://games/duckov/scenes/gm.tscn"

## 地面中心与尺寸：铺满布局表 12 个点（x 222~630 / z -290~-613）再留余量
const GROUND_CENTER := Vector3(426.0, 0.0, -452.0)
const GROUND_SIZE := Vector2(640.0, 560.0)
## 开局落点：缓存区锈料田门口
const START := Vector3(452.0, 0.5, -502.0)

var _player: Player = null
var _svc: LogiServiceV2 = null


func _ready() -> void:
	_build_world()
	_build_player()
	_build_logistics()
	# 站点摆下要等 6 个物理帧 + 贴地射线，等一拍再就位
	await get_tree().create_timer(1.0).timeout
	_enter()


func _enter() -> void:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = LogiServiceV2.of(get_tree())
	if _player == null or _svc == null:
		print("[logi-v2-play] 场景没起来（玩家=%s 服务=%s）" % [
			str(_player != null), str(_svc != null)])
		return
	_player.get_attributes().health.invincible = true
	_svc.set_auto(false)
	_build_gm()
	print("[logi-v2-play] 就绪：无敌开 · 自动产能关 · 出生点就是锈料田门口。" +
		"按 E 挖锈料，跑链按 ` 打开 GM 面板 → 后勤 v2 → 跑链三步")


## ------------------------------------------------------------ 极简世界

func _build_world() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
	sun.light_energy = 1.1
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment = e
	add_child(env)
	# 地面：一块大平板（视觉 + 碰撞），站点贴地射线打的就是它
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = GROUND_SIZE
	floor_mesh.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.40, 0.30)
	mat.roughness = 1.0
	floor_mesh.material_override = mat
	floor_mesh.position = GROUND_CENTER
	add_child(floor_mesh)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(GROUND_SIZE.x, 1.0, GROUND_SIZE.y)
	shape.shape = box
	body.add_child(shape)
	body.position = GROUND_CENTER + Vector3(0.0, -0.5, 0.0)
	add_child(body)
	# 四面隐形墙，防止走到平板边缘掉下去
	for n in [[Vector3(0, 6, -GROUND_SIZE.y / 2.0), Vector3(GROUND_SIZE.x + 8, 12, 2)],
			[Vector3(0, 6, GROUND_SIZE.y / 2.0), Vector3(GROUND_SIZE.x + 8, 12, 2)],
			[Vector3(-GROUND_SIZE.x / 2.0, 6, 0), Vector3(2, 12, GROUND_SIZE.y + 8)],
			[Vector3(GROUND_SIZE.x / 2.0, 6, 0), Vector3(2, 12, GROUND_SIZE.y + 8)]]:
		var wall := StaticBody3D.new()
		var ws := CollisionShape3D.new()
		var wb := BoxShape3D.new()
		wb.size = n[1] as Vector3
		ws.shape = wb
		wall.add_child(ws)
		wall.position = GROUND_CENTER + (n[0] as Vector3)
		add_child(wall)


func _build_player() -> void:
	_player = (load(PLAYER) as PackedScene).instantiate() as Player
	add_child(_player)
	# 独立场景里没人替玩家挂组：main.gd 那套不在，"player" 组自己补上
	if not _player.is_in_group("player"):
		_player.add_to_group("player")
	_player.global_position = START
	var cam := Camera3D.new()
	cam.set_script(load(CAMERA))
	add_child(cam)
	cam.target = _player
	_player.set_view_yaw(cam.yaw_rad())
	# HUD：提示条（按 E 采集）+ 左下负重 / 生命（L-06 验收要看）
	var hud := (load(HUD_SCENE) as PackedScene).instantiate()
	add_child(hud)
	var panel := hud.get_node("Panel") as ShootingHud
	panel.setup(_player, _player.get_weapon(), cam)
	_player.set_hud(panel)
	var vitals := (load(VITALS_SCENE) as PackedScene).instantiate()
	add_child(vitals)
	(vitals.get_node("Panel") as VitalsHud).setup(_player.get_attributes())
	_build_bag_and_map(cam)
	cam.current = true


## 背包（Tab）+ 地图（M）：照 main.gd _setup_inventory / 地图那两段的最小集复刻。
## 开局装四级背包（40 格由背包装备给），塞一点口粮药品 —— 后勤货让玩家自己挖。
func _build_bag_and_map(cam: Camera3D) -> void:
	var inv := _player.get_inventory()
	if inv == null:
		push_warning("[logi-v2-play] 玩家身上没有 InventoryComponent，背包/钱包不挂")
		return
	inv.link_wallet(_player.net_id)
	var kit := ["backpack_lv4", "med_bandage", "med_bandage", "food_apple", "drink_water"]
	for id in kit:
		var item := ItemRegistry.item_by_id(id)
		if item == null:
			continue
		inv.pickup(item, 1)
	# 背包先穿上：格数是背包装备给的（40 格）
	var pack := ItemRegistry.item_by_id("backpack_lv4")
	if pack != null:
		var pi := inv.backpack.first_index_of(pack)
		if pi >= 0:
			inv.equip_cell(pi, ItemDefs.EquipSlot.BACKPACK)
	var panel_scene := (load(INVENTORY_SCENE) as PackedScene).instantiate()
	add_child(panel_scene)
	(panel_scene.get_node("Panel") as InventoryPanel).setup(inv)
	# 地图：level_map.tres 就是 level34 那张底图，v2 站点都在 map_marker 组里，
	# 小地图 / M 大地图能直接看到工业园与前线基地的图标
	var map_panel := (load(MAP_SCENE) as PackedScene).instantiate()
	add_child(map_panel)
	var map_hud := map_panel.get_node("Panel") as MapHud
	map_hud.setup(_player)
	map_hud.set_view_yaw(cam.yaw_rad())
	map_hud.set_spawn(START)


func _build_logistics() -> void:
	var svc := Node.new()
	svc.set_script(load(SERVICE))
	add_child(svc)


## ------------ GM 面板
## 跑链操作全在 GM 面板的「后勤 v2」区（见 gm_panel.gd 的跑链五钮），
## 这里只负责把面板挂起来 —— 默认隐藏，按反引号 ` 呼出。

func _build_gm() -> void:
	var inst := (load(GM_SCENE) as PackedScene).instantiate()
	add_child(inst)
	(inst.get_node("Panel") as GmPanel).setup(_player)
