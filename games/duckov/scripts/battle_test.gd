extends Node3D
## 战斗测试场：一块封闭平地 + 全类型敌人 + 专用 GM。
## 不加载大地图 / 地形 / 物流 / 袭击，AI 走现有无网兜底直线移动。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const HUD_SCENE := preload("res://games/duckov/scenes/hud.tscn")
const VITALS_SCENE := preload("res://games/duckov/scenes/vitals_hud.tscn")
const ARENA_SCRIPT := preload("res://games/duckov/scripts/battle_test_arena.gd")
const GM_SCRIPT := preload("res://games/duckov/scripts/battle_test_gm.gd")
const AI_WORLD_SCRIPT := preload("res://games/duckov/scripts/ai/ai_world.gd")
const CAMERA_SCRIPT := preload("res://games/duckov/scripts/top_down_camera.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")

const ARENA_HALF := 40.0

var _player: Player = null
var _camera: TopDownCamera = null
var _arena: Node3D = null
var _gm: CanvasLayer = null


func _ready() -> void:
	Engine.time_scale = 1.0
	RULES.set_player_damage_enabled(true)
	_build_environment()
	_build_ground()
	_spawn_player()
	_spawn_camera()
	_build_ai_world()
	_seed_inventory()
	_build_arena()
	_build_hud()
	_build_gm()


func _exit_tree() -> void:
	RULES.set_player_damage_enabled(true)
	Engine.time_scale = 1.0


func _process(_delta: float) -> void:
	if _player == null or _camera == null:
		return
	var vp := get_viewport()
	if vp == null:
		return
	# 全屏面板开着时鼠标归 UI 用：瞄准点冻在关面板前那一刻（同主场景口径）。
	# GM 面板照主场景规则不冻结——"传送到准星"要靠鼠标实时位置。
	if UiGuard.mouse_taken():
		return
	# 鼠标 → 瞄准点：沿相机射线打到角色胸口高度的水平面。转向、武器指向、
	# 准星散布圈投影（角色→瞄准点距离）全都读这一个点，漏了这步角色就不会
	# 朝准星转，人一动圈还被拉到 45 m 投影上限，越走越大。
	var mouse := vp.get_mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var aim := from
	if absf(dir.y) > 0.0001:
		var dist := (_player.global_position.y + FeelTuning.AIM_PLANE_OFFSET - from.y) / dir.y
		if dist > 0.0:
			aim = from + dir * dist
	_player.set_aim_point(aim)
	_camera.set_aim_point(aim)


func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.36, 0.52, 0.72)
	sky_mat.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky_mat.ground_bottom_color = Color(0.22, 0.20, 0.18)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, 30.0, 0.0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	add_child(sun)


func _build_ground() -> void:
	_add_box(Vector3(ARENA_HALF * 2.0, 1.0, ARENA_HALF * 2.0), Vector3(0.0, -0.5, 0.0), Color(0.28, 0.30, 0.33))
	_add_box(Vector3(ARENA_HALF * 2.0 + 4.0, 2.0, 2.0), Vector3(0.0, 1.0, -ARENA_HALF), Color(0.36, 0.36, 0.38))
	_add_box(Vector3(ARENA_HALF * 2.0 + 4.0, 2.0, 2.0), Vector3(0.0, 1.0, ARENA_HALF), Color(0.36, 0.36, 0.38))
	_add_box(Vector3(2.0, 2.0, ARENA_HALF * 2.0 + 4.0), Vector3(-ARENA_HALF, 1.0, 0.0), Color(0.36, 0.36, 0.38))
	_add_box(Vector3(2.0, 2.0, ARENA_HALF * 2.0 + 4.0), Vector3(ARENA_HALF, 1.0, 0.0), Color(0.36, 0.36, 0.38))
	_add_box(Vector3(6.0, 1.5, 2.0), Vector3(-12.0, 0.75, 0.0), Color(0.45, 0.43, 0.40))
	_add_box(Vector3(6.0, 1.5, 2.0), Vector3(12.0, 0.75, 0.0), Color(0.45, 0.43, 0.40))
	_add_box(Vector3(2.0, 1.5, 6.0), Vector3(0.0, 0.75, -12.0), Color(0.45, 0.43, 0.40))
	_add_box(Vector3(2.0, 1.5, 6.0), Vector3(0.0, 0.75, 12.0), Color(0.45, 0.43, 0.40))


func _add_box(size: Vector3, pos: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = pos
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mesh.mesh = bm
	mesh.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	mesh.material_override = mat
	body.add_child(mesh)


func _spawn_player() -> void:
	_player = PLAYER_SCENE.instantiate() as Player
	_player.name = "Player"
	# 测试场口径：死后装备保持原样复活（GM 面板可切回"死亡掉落"单独测尸体流程）；
	# 场里没有载具，开局那套油桶 / 维修包 / 弹药箱（约 19 kg）不塞，省负重档位。
	_player.keep_equipment_on_death = true
	_player.stock_vehicle_supplies = false
	_player.position = Vector3.ZERO
	add_child(_player)
	_player.global_position = Vector3.ZERO
	_player.add_to_group("player")
	FactionDefs.assign(_player, FactionDefs.ALLY)
	# F-33：胶囊只占 2（角色移动层），命中交给 player.tscn 里那五块
	# layer 8 部位盒。若把胶囊也放回第 8 层，子弹会先撞胶囊、部位永远
	# 读成躯干，分部位倍率在测试场里就失效了。
	_player.collision_layer = 2
	_player.collision_mask = 1


func _spawn_camera() -> void:
	_camera = TopDownCamera.new()
	_camera.use_feel_table = false
	_camera.distance = 19.0
	_camera.fov_degrees = 35.0
	_camera.pitch_degrees = -62.0
	_camera.yaw_degrees = 30.0
	_camera.avoid_clipping = false
	add_child(_camera)
	_camera.target = _player
	_camera.current = true
	_player.set_view_yaw(_camera.yaw_rad())


func _build_ai_world() -> void:
	var world := AI_WORLD_SCRIPT.new()
	world.name = "AiWorld"
	add_child(world)


func _build_arena() -> void:
	_arena = ARENA_SCRIPT.new()
	_arena.name = "Enemies"
	_arena.player = _player
	add_child(_arena)
	_arena.default_layout()


func _build_hud() -> void:
	var hud := HUD_SCENE.instantiate()
	add_child(hud)
	var hud_panel := hud.get_node("Panel") as ShootingHud
	var vitals := VITALS_SCENE.instantiate()
	add_child(vitals)
	(vitals.get_node("Panel") as VitalsHud).setup(_player.get_attributes())
	var weapon := _player.get_weapon()
	hud_panel.setup(_player, weapon, _camera)
	_player.set_hud(hud_panel)
	if weapon != null:
		weapon.fired.connect(func(stats: WeaponStats) -> void:
			_camera.add_shake(stats.camera_shake))


func _build_gm() -> void:
	_gm = GM_SCRIPT.new()
	_gm.name = "BattleTestGm"
	add_child(_gm)
	_gm.setup(_player, _arena)


func _seed_inventory() -> void:
	if _player == null:
		return
	var inv := _player.get_inventory()
	if inv == null:
		return
	var kit := [
		["wpn_m4", 1], ["wpn_toz66", 1], ["wpn_butcher_knife", 1],
		["backpack_lv4", 1], ["armor_lv2", 1], ["helmet_lv2", 1],
		["ammo_ar_1", 150], ["ammo_smg_1", 120], ["ammo_sht_1", 40],
		["med_bandage", 3], ["med_medkit", 1],
	]
	var pack := ItemRegistry.item_by_id("backpack_lv4")
	if pack != null:
		inv.pickup(pack, 1)
		var pi := _stack_index(inv, pack)
		if pi >= 0:
			inv.equip_cell(pi, ItemDefs.EquipSlot.BACKPACK)
	for row in kit:
		var data := ItemRegistry.item_by_id(str(row[0]))
		if data == null:
			continue
		inv.pickup(data, int(row[1]))
		var idx := _stack_index(inv, data)
		if idx >= 0 and data.category != ItemDefs.Category.BULLET:
			inv.equip_cell(idx)
	# 不再给全部 93 种弹药各塞 120 发：那一下 110+ kg，直接把出生负重顶到
	# "无法承受"档（速度 ×0），人根本动不了。枪弹需求用 GM 的"补满弹药"。


func _stack_index(inv: InventoryComponent, data: ItemData) -> int:
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s != null and s.data == data:
			return i
	return -1
