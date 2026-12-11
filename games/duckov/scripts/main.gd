extends Node3D
## 游戏主场景：环境、关卡（渲染层 + 碰撞层）、角色、锁视角相机，
## 并把鼠标射线投到一个水平面上当作瞄准点。

## 瞄准平面的离地高度。和鸭科夫 InputManager 的 `Vector3.up * (character.y + 0.5)`
## 同源：默认瞄准点**就是**这个平面上的交点，地形高低不参与（所以"把准星放在更
## 高的地形上"拉不高枪线，鸭科夫也是这个行为）。枪口实测在 0.78 m，比平面高约
## 0.28 m —— 近处瞄地自然下扎、远处渐近水平，俯仰角就是从这 0.28 m 来的。
## 真正的高度信息由 weapon.gd 的命中盒扫描补上，不在这里做世界射线。
## F-13：数值搬到 `FeelTuning.AIM_PLANE_OFFSET`（`feel.tres` 的 `aim_plane_offset`），
## 这里只留一个说明，调用点一律读 FeelTuning。
const SPAWN_DROP := 2.0
## 地形（scenes/terrain.tscn）铺满核心区，见 tools/bake_terrain.gd。角色万一
## 从地形边缘掉出去，落到这个高度就送回出生点，而不是无限下坠。
const VOID_RESET_Y := -50.0
## 落点判定里"最多比地形高多少还算地面"。超过一层楼就当成屋顶，退回地形高度。
const ROOF_GAP := 3.0
const TARGET_SCENE := preload("res://games/duckov/scenes/target.tscn")
const BreachWallScript := preload("res://games/duckov/scripts/breach_wall.gd")
const HUD_SCENE := preload("res://games/duckov/scenes/hud.tscn")
const VITALS_SCENE := preload("res://games/duckov/scenes/vitals_hud.tscn")
const RESCUE_HUD_SCENE := preload("res://games/duckov/scenes/rescue_hud.tscn")
const GUNSMITH_SCENE := preload("res://games/duckov/scenes/gunsmith.tscn")
const MAP_SCENE := preload("res://games/duckov/scenes/map_ui.tscn")
const INVENTORY_SCENE := preload("res://games/duckov/scenes/inventory.tscn")
## GM 调试面板（反引号 `）：改属性 / 生成物品 / 传送 / 时间缩放
const GM_SCENE := preload("res://games/duckov/scenes/gm.tscn")
## 后勤面板（站在精炼厂 / 仓库 / 据点前按 E）
const LOGI_SCENE := preload("res://games/duckov/scenes/logi.tscn")
## 商人面板（SYS.4 商店 + SYS.5 任务，站在 `ShopMerchant` 前按 E / 野外按 J）
const TRADER_SCENE := preload("res://games/duckov/scenes/trader_panel.tscn")
## BUG-235：统一商人聚合 id 定义在 shop_registry.gd；新引用一律 preload
## （C1：shop/ 目录已有大量 class_name，这里不新增，也不依赖新的全局注册）。
const ShopRegistryScript := preload("res://games/duckov/scripts/shop/shop_registry.gd")
## 局末结算 / 局内进度面板（SYS.1 · S-03 / S-43）
const RAID_PANEL_SCENE := preload("res://games/duckov/scenes/raid_panel.tscn")
## 经济总览面板（SYS.6b · S-65 ~ S-75，F6）：钱包 / 战地分 / 供给系数 /
## 运输报价 / 赎回 / 权限层 / 世界推进与赛季
const ECONOMY_SCENE := preload("res://games/duckov/scenes/economy_panel.tscn")
## 画布层级约定：二级界面一律压过小地图 / 大地图（见 ui_layers.gd）
const UiLayers := preload("res://games/duckov/scripts/ui/ui_layers.gd")
## 主城核心装置（SYS.1 · S-01）：循环的枢纽，主场景必须有一台
const CORE_SCENE := preload("res://games/duckov/scenes/rust_core.tscn")
## 三层分区地标（v3 / v4）：一圈墙 + 中央塔 + 输电塔 + 料仓 + 资源区哨站
const ZONE_LANDMARKS_SCRIPT := preload(
	"res://games/duckov/scripts/world/zone_landmarks.gd")
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")
## S-59：每图天气 profile 的入口（LevelConfig.weather_profile 读这里）
const LEVEL_REGISTRY := preload("res://games/duckov/scripts/level/level_registry.gd")
## 出生点起步：3 坨 + 1 个小箱，保证出门不空手（v3 §2.2）。
## 其余全部按层撒，不再挤在出生点 4~14 m 里。
const SPAWN_LOOT_PILES := 3
const SPAWN_CONTAINERS := 1
## 每个资源区补给点配几坨 + 1 个纸箱（v3 §4，按层计划之外的额外内容）
const DEPOT_LOOT_PILES := 2
## 三层各撒多少：地上坨 / 箱子 / 箱子规格（v3 §2.2）。
## 越往里坨越少但越肥、箱子规格越大 —— 资源区是"跑一趟够用"，主城是"顶着炮塔翻"。
## 箱子数按分区面积给：资源区椭圆 1404×810 m 只摆 4 个的话，跑一整趟都遇不到一个，
## "战场上找不到能搜的容器"就是从这儿来的（v3 §2.2 的数量按这一版重定）。
const LOOT_PLAN := {
	"resource": {"piles": 10, "boxes": 14, "sizes": ["container_paper_box", "container_s"]},
	"energy": {"piles": 6, "boxes": 8, "sizes": ["container_s", "container_m"]},
	"city": {"piles": 3, "boxes": 6, "sizes": ["container_l"]},
}
## 按层撒的顺序：从外到里，和推进链一个方向
const LOOT_ZONES: Array[String] = ["resource", "energy", "city"]
## 起步掉落撒在哪一层（v4）：外围作废后安全区落在三层之外，家门口那几坨
## 不能再算"野外掉落" —— 搬进资源区最外圈，出门百来米就是第一坨。
const START_ZONE := "resource"
## 用哪一关的掉落倍率（S-11 · `docs/ref/data/loot.json` 的 `level_configs`）。
## 160 是表里的第一张突袭图，数量 / 高品质倍率都是 1.0 —— 换图只要改这个 id，
## 箱子与地上刷新点的"摇几件"会跟着变。
const LOOT_LEVEL_PATH_ID := 160
## BUG.36 ｜ 世界布置期间的掉落随机流固定下来：机坪摆点要避开掉落 / 容器，
## 同一张图的落点和「重启取点一致」不能随每次进程的全局随机种子漂移。
const WORLD_LAYOUT_SEED := 0x5EE0F00D
const RANGE_TARGETS := 7
## BUG.21 ｜ 机坪候选：以各阵营安全区圆心为原点，按固定半径 × 固定角度搜索。
## 两边用同一套确定性序列，具体落在哪一环由该区的实地 / 车位 / 建筑净空决定。
const PAD_SEARCH_RADII: Array[float] = [
	0.0, 6.0, 9.0, 12.0, 16.0, 20.0, 24.0, 30.0, 36.0, 42.0, 48.0, 54.0, 60.0,
]
const PAD_SEARCH_ANGLES: Array[float] = [
	0.0, 45.0, 90.0, 135.0, 180.0, 225.0, 270.0, 315.0,
	22.5, 67.5, 112.5, 157.5, 202.5, 247.5, 292.5, 337.5,
]
## 停车场：车位网格原来在这儿算（六档各来一辆，摆在出生点身后 +Z，
## 不放 -Z 是因为那里是靶场和第一人称枪线，六辆车的碰撞体会让准星吸附到
## 敌人 / 建筑后子弹先打中车体，表现就是“自动命中但不掉血”）。
## VEH.4 之后车位只有**一个真相源**：`VehicleShopService`（偏移量与间距挪过去了），
## 开局刷什么由下面这张白名单决定 —— 现在车全靠买，白名单留空。
const FREE_START_VEHICLES: Array[String] = []
## BUG-99～101 ｜ 两阵商人一字排开。摊位中心相对复活点的偏移：
## +X 一字排；Z 落点见 SYS.14。
## SYS.14 ｜ 原 −Z 44 m 那一行压在主城建筑群上：9 m 全圆净空蓝 5/17、
## 橙 14/17 撞 static_decor；旧审计只查 2.2→3.2 m 压顶，把墙体全放过。
## 一轮平移到 +Z 46 m 后，3.6 m 摊位占地口径虽已 34/34 ok，9 m 全圆复检
## 仍有 3 点贴着岩体（蓝 slot3 / slot15、橙 slot7），即「左边卡在山里」。
## 二轮用 2 m 步长细扫 2401 个偏移，得 10 条两阵 34/34 全净空行；再用
## 最严口径（9 m 全圆 + 12 m 地形 + 16 方向 10 m 水平射线）复核，只有
## offset=(+2,+8) 同时被两套探针判为 34/34 —— 已吸收进本常量：(-40, 54)。
## 共线、5.4 m 间距、两阵镜像、17 类去重、安全区内与购买链路口径不变。
const SHOP_LINE_START := Vector2(-40.0, 54.0)
const SHOP_LINE_SPACING := 5.4
## 两阵各 17 摊；橙阵沿 X 反向排，使同一序号落在相对复活点的镜像坐标。
const SHOP_LINE_MIRROR_ALLY := 1.0
const SHOP_LINE_MIRROR_ENEMY := -1.0
## BUG.36 ｜ 安全区里的硬避让半径：复活点 / 车位 / 机坪 / 已有后勤设施。
## 机坪、商人排线与车位共用同一份 PAD_CLEARANCE；后续摆件不能把坪面重新压回去。
const SHOP_SPAWN_CLEARANCE := 8.0
const PAD_CLEARANCE := 3.0
const SHOP_PAD_CLEARANCE := HeliPad.PAD_RADIUS + PAD_CLEARANCE
const SHOP_SLOT_CLEARANCE := ParkingLot.SLOT_L * 0.5 + 2.0
## BUG.36 ｜ 全圆采样参数与判定统一在 HeliPad.clearance_check()；这里只保留
## 半径 + 安全余量，机坪、商人排线与车位共用同一份避让口径。
## 相机只跟位置、不跟车头转，所以开车时"屏幕右 = 世界 +X"的映射也不变
## F-11 / F-17：19 ↔ 25 这两个数搬到 `FeelTuning.CAM_DISTANCE` /
## `CAM_VEHICLE_DISTANCE`，和相机自己的默认值同源。

## 本机操控的那个人。不再由主场景直接持有：`NetService` 按角色生替身
## （单机沿用主场景预置的那个 Player），专用服务器没有本机玩家（null），
## 纯客户端要等服务器把替身发下来才有。
var _player: Player = null
var _net: NetService = null
## 出生点。专用服务器没有本人，摆世界的时候退回这里
var _spawn := Vector3.ZERO
## "依赖本人"的那批初始化（背包 / HUD / 靶子 / 面板）有没有做过
var _local_ready := false
## BUG.41：纯客户端的本人替身可能晚到，也可能在重连后换新对象；
## 依赖本人的整批初始化要按替身实例记账，不能只按「第一回合」记一次。
var _local_ready_for: int = 0
@onready var _camera: TopDownCamera = $Camera3D
@onready var _level: LevelCollision = $LevelCollision
@onready var _terrain: Node3D = $Terrain
@onready var _occlusion: LevelOcclusion = get_node_or_null("LevelOcclusion")
@onready var _world_env: WorldEnvironment = $WorldEnvironment
@onready var _vehicle_mgr: VehicleManager = $VehicleManager
@onready var _vehicle_ui: VehicleUI = $VehicleUi
var _hud: ShootingHud = null
var _raid_service: RaidService = null
var _core_node: RustCore = null
## VEH.4 ｜ 载具商人 / 车库：提车落账、车位、归属都在这里，主场景只负责摆商人
var _vehicle_shop: VehicleShopService = null
var _frames := 0
var _started := false
## 上一帧骑没骑（F-17）：骑乘状态翻转那一下才是"上下车过渡"。
var _last_riding := false
## 诊断：DUCKOV_PERF=1 时每 5 s 打一版帧时间拆分（排查服务端低帧率）。
var _perf := OS.has_environment("DUCKOV_PERF")
var _perf_timer := 0.0
## 诊断：DUCKOV_DISABLE="LevelRender,Terrain" 按名字停掉主场景的若干子树，
## 用来二分"到底是谁吃掉了每帧时间"。
var _perf_disable := OS.get_environment("DUCKOV_DISABLE")
var _perf_max_dt := 0.0
## 诊断：DUCKOV_MOVE_TEST=1 时自动按住 W 一秒，把实际移动方向和
## "屏幕上方对应的世界方向"的夹角打出来（验证 WASD 有没有偏）。
var _move_test := OS.has_environment("DUCKOV_MOVE_TEST")
var _move_test_t := 0.0
var _move_test_done := false
## 资源区补给点落点（地标造完之后回填，撒掉落要用，v3 §4）
var _depot_points: Array[Vector3] = []
## BUG.21 ｜ 两块机坪的逐候选审计，供启动排查与 helipad_spawn_test 读取。
var last_pad_audit: Array[Dictionary] = []
## BUG.36 ｜ 两块机坪最终落点的半径内实体清单，开局排查 / 截图验收共用。
var last_pad_entities: Array[Dictionary] = []
## BUG-99 ｜ 去重后实际落地的摊位清单，供自检 / 现场排查逐项核对。
var last_shop_audit: Array[Dictionary] = []
## 两阵各自采用的排线整行偏移；蓝橙先尝试同一相对偏移，必要时再独立避障。
var _shop_line_offset := Vector2.ZERO
var _shop_line_offsets: Dictionary = {}


func _ready() -> void:
	# UI 皮肤带的鼠标指针（素材库那支箭头），全局装一次
	DuckovSkin.install_cursor()
	_setup_environment()
	# ENG：绑定画质 / 成就 / Mod / 会话记录。ENG autoload 不存在时（单脚本工具）静默跳过。
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		eng.call_deferred("bind_main", self)
	_spawn = _level.spawn_position
	if _spawn == Vector3.ZERO:
		_spawn = Vector3(0.0, _level.level_max_y + 20.0, 0.0)
	# 人交给联机服务去生：单机沿用主场景预置的那个（工具脚本按节点名找人），
	# 内嵌服务器预置节点就是本机玩家，专用服务器一个都不生，纯客户端等下发。
	# 组 / 出生点 / 掉落高度这些顺势也在服务里办了，这里只认"返回来的那一个"。
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.boot(self, _spawn + Vector3(0.0, SPAWN_DROP, 0.0),
		get_node_or_null("Player") as Player)
	# 判胜是整局的世界规则，专用服务器没有本机玩家也得挂：否则服务要等
	# `_setup_local()` 才出生，而那一批初始化在这类进程上永远不会被调用。
	_setup_raid_service()
	_bind_local(_net.local_player())
	if eng != null:
		eng.call("mark_load", "net_ready")
	print("[duckov] spawn=%s level_y=(%.1f, %.1f) collision_bodies=%d tris(stored/covered)=%d/%d" % [
		str(_spawn), _level.level_min_y, _level.level_max_y,
		_level.collision_bodies, _level.collision_triangles,
		_level.collision_coverage_triangles])
	# 相机是子节点、比主场景晚一帧更新，所以靶子 / HUD 等第 3 帧再挂


func _post_start() -> void:
	_started = true
	# 先挂依赖本人那批，再摆世界。纯客户端的替身要等服务器下发，
	# `_setup_local()` 会晚几帧再走一遍，顺序和单机一致。
	_setup_local()
	_setup_world()
	# `_setup_world()` 摆出 RustCore 之后立即把权威判胜服务对上核心，
	# 不用等 0.4 s 的首次世界扫描。
	_scan_raid_core()
	BreachWallScript.install(_level, get_node_or_null("LevelRender") as LevelRender)
	var eng := get_node_or_null("/root/EngRuntime")
	if eng != null:
		eng.call("mark_load", "playable")


## 依赖"本机操控的那个人"的那批初始化。人还没到就整段跳过，到了由
## `_process` 重入一次；首名本机替身晚到时按实例 ID 补跑，重连换替身只重绑数据源。
func _setup_local() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var rid := _player.get_instance_id()
	if _local_ready and (_local_ready_for == rid \
			or not (NetSession.restore_snapshot as Dictionary).is_empty()):
		return
	_local_ready = true
	_local_ready_for = rid
	_setup_inventory()
	if NetDefs.simulates(_net.role):
		# 靶子是单机 / 内嵌服务器的手感台子，纯客户端不摆（摆了也是各打各的）
		_spawn_targets()
	_setup_hud()
	_setup_logi()
	_setup_trader()
	_setup_raid_panel()
	_setup_gm()
	_setup_economy()
	# 设置存储 + F10 设置界面（U-12）
	_setup_settings()
	# 新手引导（TUT.1 ~ TUT.7）：读 steps.tres 数据驱动推进，自己找服务挂钩
	_setup_tutorial()
	# 载具交互面板 / 提示跟着本人走，专用服务器（没有本人）整段不挂
	_vehicle_mgr.player = _player
	_vehicle_ui.setup(_player, _vehicle_mgr)


## 世界布置：核心 / 地标 / 车 / 掉落。地标的补给点先落袋，撒掉落要用。
## 纯客户端不摇掉落：摇要用随机数，两端各摇一份必然对不上，由权威侧摇完把
## 清单发下来（`NetService.note_loot` → `_cli_loot`），客户端照单摆一遍。
func _setup_world() -> void:
	_spawn_core()
	# S-59：本图的天气 profile（bright / default / dim），换图只换表现基线，
	# 改一张图不污染全图。场景里没有 WeatherView（纯工具场景）就跳过。
	var wview := get_node_or_null("WeatherView")
	if wview != null and wview.has_method("set_profile"):
		wview.call("set_profile", LEVEL_REGISTRY.current().weather_profile)
	_spawn_landmarks()
	_spawn_vehicles()
	_spawn_parking_lots()
	# 随机掉落提前生成，机坪候选才能把落点半径里的小物件一起避掉。
	_spawn_depot_loot_and_containers()
	# BUG.36：落点先按全圆净空改选，商人排线、车位和后续设施再统一避让。
	_spawn_helipads()
	# 机坪先落位，商人排线才能把真实机坪算进避让候选；机坪自身的搜索口径不动。
	_spawn_shops()
	_spawn_vehicle_merchants()
	# 所有运行时实体摆完之后复检：开局坪面仍是 0 杂物，且清单可取证。
	last_pad_entities = _audit_pad_entities()
	for row in last_pad_entities:
		print("[duckov][pad-entity] %s radius=%.1f entities=%d %s" % [
			str(row.get("faction", "")), float(row.get("radius", 0.0)),
			int(row.get("count", 0)), str(row.get("entities", []))])
	if _net.role == NetDefs.Role.CLIENT:
		return


## 权威侧随机掉落与容器提前到机坪净空复检之前；纯客户端仍按服务器清单摆。
func _spawn_depot_loot_and_containers() -> void:
	if _net.role == NetDefs.Role.CLIENT:
		return
	LootService.apply_level(LOOT_LEVEL_PATH_ID)
	seed(WORLD_LAYOUT_SEED)
	_spawn_loot()
	_spawn_containers()
	_net.note_loot()


## V-56 · row 40：两颗安全区各摆一块机坪。它同时是 row 42 的卸载点
##（安全区机坪 = 医疗后送点），所以摆点必须真的站得住——不是"坐标算出来了"。
func _spawn_helipads() -> void:
	var n := 0
	last_pad_audit.clear()
	for stale in HeliPad.pads():
		if stale != null and is_instance_valid(stale) and stale.get_parent() == self \
				and stale.name.begins_with("HeliPad_"):
			stale.free()
	for f in FactionDefs.factions():
		if f == FactionDefs.RUST:
			continue
		var c := FactionDefs.safe_circle(f)
		if c.is_empty():
			continue
		var at := _pad_spot(c, f)
		var pad := HeliPad.place(self, f, at.x, at.y, _ground_height)
		_audit_pad_nav(f, c, at)
		n += 1
		print("[duckov] helipad %s at %s" % [f, str(pad.global_position)])
	print("[duckov] helipads=%d" % n)


## 只读审计快照；重复调用不会重置搜索状态。
func helipad_audit() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in last_pad_audit:
		out.append(row.duplicate(true) as Dictionary)
	return out


## 两块机坪落点的半径内实体清单快照（只读深拷贝）。
func pad_entity_audit() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in last_pad_entities:
		out.append(row.duplicate(true) as Dictionary)
	return out


## 机坪落点：每个候选都记下安全区约束、实地、车位 / 载具避让、全圆净空
## 与半径内实体清单。全部候选失败时才明确报错并留在安全区圆心附近。
func _pad_spot(c: Dictionary, faction_id := "") -> Vector2:
	var cx := float(c.get("x", 0.0))
	var cz := float(c.get("z", 0.0))
	var r := float(c.get("r", 0.0))
	var circle := {"x": cx, "z": cz, "r": r}
	if faction_id != "":
		var i := last_pad_audit.size() - 1
		while i >= 0:
			if str(last_pad_audit[i].get("faction", "")) == faction_id:
				last_pad_audit.remove_at(i)
			i -= 1
	for radius in PAD_SEARCH_RADII:
		for deg in PAD_SEARCH_ANGLES:
			var a := deg_to_rad(deg)
			var p := Vector2(cx + cos(a) * radius, cz + sin(a) * radius)
			if Vector2(p.x - cx, p.y - cz).length() + HeliPad.PAD_RADIUS > r:
				last_pad_audit.append({
					"faction": faction_id,
					"x": p.x,
					"z": p.y,
					"world_x": p.x,
					"world_z": p.y,
					"radius": radius,
					"angle_deg": deg,
					"safe_circle": circle.duplicate(),
					"safe_ok": false,
					"ground_ok": false,
					"pad_clear": false,
					"clearance_ok": false,
					"entities": [],
					"entity_count": 0,
					"nav_path_len": -1.0,
					"reason": "outside_safe_circle",
				})
				continue
			var ground_ok := _solid_ground(p)
			var pad_clear := _pad_clear(p)
			var air_hits: Array = []
			var clearance_ok := _pad_air_clear(p, air_hits)
			var blockers := _pad_blockers(p, air_hits)
			# SYS.15：橙队新区圆心整圆净空，半径 0 档会让机坪直接压在出生点上
			#（玩家开局站在机坪圆盘里；圆心→坪心 NavMesh BFS 退化成 0 长度，
			# helipad_audit 的重复取点断言也随之分叉）。机坪与复活点至少隔
			# PAD_RADIUS + PAD_CLEARANCE = 12 m，蓝橙两队共用同一口径。
			var too_close := Vector2(p.x - cx, p.y - cz).length() \
				< HeliPad.PAD_RADIUS + PAD_CLEARANCE
			var row := {
				"faction": faction_id,
				"x": p.x,
				"z": p.y,
				"world_x": p.x,
				"world_z": p.y,
				"radius": radius,
				"angle_deg": deg,
				"safe_circle": circle.duplicate(),
				"safe_ok": true,
				"ground_ok": ground_ok,
				"pad_clear": pad_clear,
				"clearance_ok": clearance_ok,
				"entities": blockers,
				"entity_count": blockers.size(),
				"nav_path_len": -1.0,
				"reason": "ok" if ground_ok and pad_clear and clearance_ok
					and blockers.is_empty() and not too_close else "",
			}
			if ground_ok and pad_clear and clearance_ok and blockers.is_empty() \
					and not too_close:
				last_pad_audit.append(row)
				return p
			if not ground_ok:
				row["reason"] = "no_ground"
			elif too_close:
				row["reason"] = "too_close_to_spawn"
			elif not pad_clear:
				row["reason"] = "vehicle_or_parking_slot"
			elif not blockers.is_empty():
				row["reason"] = "runtime_entity_in_pad"
			else:
				row["reason"] = "overhead_or_water_obstruction"
			last_pad_audit.append(row)
	print("[duckov][helipad-audit] 无完整合格候选 faction=%s circle=%s candidate=%d" % [
		faction_id, str(circle), last_pad_audit.size()])
	# BUG.36：不再回退到净空未过的候选点。宁可把机坪留在圆心并明确报错，
	# 也不能让玩家开局就看到「机坪被占着」。
	var center_blockers := _pad_blockers(Vector2(cx, cz))
	var fail_row := {
		"faction": faction_id,
		"x": cx,
		"z": cz,
		"world_x": cx,
		"world_z": cz,
		"safe_circle": circle.duplicate(),
		"ground_ok": _solid_ground(Vector2(cx, cz)),
		"pad_clear": _pad_clear(Vector2(cx, cz)),
		"clearance_ok": false,
		"entities": center_blockers,
		"entity_count": center_blockers.size(),
		"nav_path_len": -1.0,
		"reason": "no_safe_candidate",
	}
	last_pad_audit.append(fail_row)
	return Vector2(cx, cz)


## 净空：PAD_RADIUS 全圆范围内的地面高差和停机高度不能撞建筑 / 水体表面。
## 只查询已有碰撞层，不改任何原始关卡资产。
func _pad_air_clear(p: Vector2, hits: Array = []) -> bool:
	return HeliPad.clearance_check(get_world_3d().direct_space_state, p,
		Callable(self, "_ground_height"), hits)


## 落点 PAD_RADIUS 内的运行时实体：装饰物 / 残骸 / 车位 / 后勤设施 / 载具 /
## 商人摊位 / 掉落 / 玩家。原始关卡碰撞由 `_pad_air_clear()` 覆盖。
func _pad_blockers(p: Vector2, air_hits: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var radius := HeliPad.PAD_RADIUS
	for hit in air_hits:
		var c := hit.get("collider") as Node3D
		if c == null:
			continue
		var point := hit.get("position") as Vector3
		if point == null:
			point = c.global_position
		var parent_name := ""
		if c.get_parent() != null:
			parent_name = str(c.get_parent().name)
		_add_pad_entity_at(out, p, radius, "static_decor",
			"%s|%s|%d" % [str(c.name), parent_name, c.get_instance_id()],
			Vector2(point.x, point.z))
	for n in get_tree().get_nodes_in_group("landmark"):
		_add_pad_entity(out, p, radius, n, "decor", str(n.get_meta("lm_kind", "landmark")))
	for lot in ParkingLot.lots():
		if lot == null or not is_instance_valid(lot):
			continue
		for i in lot.slot_count():
			var slot := lot.slot_position(i)
			_add_pad_entity_at(out, p, radius, "parking_slot",
				"%s#%d" % [str(lot.name), i], Vector2(slot.x, slot.z))
	for group in ["logi_site", "logi_v2_site", "shop_site", "vehicle_shop_site"]:
		for n in get_tree().get_nodes_in_group(group):
			_add_pad_entity(out, p, radius, n,
				"logi_site" if group.begins_with("logi") else "shop", group)
	for n in get_tree().get_nodes_in_group("wreck"):
		_add_pad_entity(out, p, radius, n, "wreck", "wreck")
	for v in _vehicle_mgr.vehicles():
		var vk: String = "vehicle" if not bool(v.destroyed) else "wreck"
		_add_pad_entity_at(out, p, radius, vk,
			"%s|vehicle|%d" % [str(v.name), v.get_instance_id()],
			Vector2(v.global_position.x, v.global_position.z))
	for n in get_tree().get_nodes_in_group("world_items") \
			+ get_tree().get_nodes_in_group("loot_containers") \
			+ get_tree().get_nodes_in_group("map_marker"):
		var group_kind: String = "loot" if n.is_in_group("world_items") \
			or n.is_in_group("loot_containers") else "decor"
		_add_pad_entity(out, p, radius, n, group_kind, str(n.name))
	return out


func _add_pad_entity(out: Array[Dictionary], p: Vector2, radius: float,
		n: Node, kind: String, source: String) -> void:
	if n == null or not is_instance_valid(n) or n is not Node3D:
		return
	if not (n as Node3D).visible:
		return
	var at := (n as Node3D).global_position
	var key := "%s|%s|%d" % [str(n.name), source, n.get_instance_id()]
	_add_pad_entity_at(out, p, radius, kind, key, Vector2(at.x, at.z))


func _add_pad_entity_at(out: Array[Dictionary], p: Vector2, radius: float,
		kind: String, name_: String, at: Vector2) -> void:
	var d := at.distance_to(p)
	if d > radius:
		return
	for row in out:
		if str(row.get("name", "")) == name_ and str(row.get("kind", "")) == kind:
			return
	out.append({"kind": kind, "name": name_, "x": at.x, "z": at.y,
		"distance": d})


## 逐块机坪取证：真实节点位置 + 全圆实体清单 + 静态净空 / 碰撞 / 可达信息。
func _audit_pad_entities() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pad in HeliPad.pads():
		if pad == null or not is_instance_valid(pad) or pad.get_parent() != self:
			continue
		var p := Vector2(pad.global_position.x, pad.global_position.z)
		var air_hits: Array = []
		var air_clear := _pad_air_clear(p, air_hits)
		var entities := _pad_blockers(p, air_hits)
		out.append({
			"faction": pad.faction,
			"x": p.x,
			"z": p.y,
			"radius": HeliPad.PAD_RADIUS,
			"count": entities.size(),
			"entities": entities,
			"air_clear": air_clear,
			"ground_ok": _solid_ground(p),
			"pad_clear": _pad_clear(p),
			"occupied": pad.occupied(),
		})
	return out


## 审计里回填圆心 → 机坪的 duck 导航路径长度；导航服务未就绪时记作 -1。
func _audit_pad_nav(faction_id: String, c: Dictionary, p: Vector2) -> void:
	var nav := get_node_or_null("NavService")
	if nav == null or not nav.has_method("is_ready") or not bool(nav.call("is_ready", "duck")):
		return
	var from := Vector3(float(c.get("x", 0.0)),
		_ground_height(Vector3(float(c.get("x", 0.0)), 0.0, float(c.get("z", 0.0)))),
		float(c.get("z", 0.0)))
	var to := Vector3(p.x, _ground_height(Vector3(p.x, 0.0, p.y)), p.y)
	var a := nav.call("closest_point", from, "duck") as Vector3
	var b := nav.call("closest_point", to, "duck") as Vector3
	var route := nav.call("path", a, b, "duck") as PackedVector3Array
	var length := -1.0
	if not route.is_empty():
		length = 0.0
		for i in route.size() - 1:
			length += route[i].distance_to(route[i + 1])
	for row in last_pad_audit:
		if str(row.get("faction", "")) == faction_id \
				and is_equal_approx(float(row.get("world_x", 0.0)), p.x) \
				and is_equal_approx(float(row.get("world_z", 0.0)), p.y):
			row["nav_path_len"] = length


## 这块地没被车占着吗。出生点（= 蓝队安全区圆心）旁边就是那六辆车的停车场，
## 机坪压在车位上会变成"车位里长出一个圆盘"，还会把停机点挤到坪外。
func _pad_clear(p: Vector2) -> bool:
	var margin := HeliPad.PAD_RADIUS + PAD_CLEARANCE
	for v in _vehicle_mgr.vehicles():
		if v == null or not is_instance_valid(v):
			continue
		var d := Vector2(v.global_position.x - p.x, v.global_position.z - p.y).length()
		if d < margin:
			return false
	# 车位铺好之后也得避开：机坪压在停车位上会变成"车位里长出一个圆盘"
	for lot in ParkingLot.lots():
		if lot == null or not is_instance_valid(lot):
			continue
		for i in lot.slot_count():
			var s := lot.slot_position(i)
			if Vector2(s.x - p.x, s.z - p.y).length() < margin:
				return false
	return true


## 这个 XZ 上脚下有实地吗（从贴地高度往下打 2 m 的短射线）。
func _solid_ground(p: Vector2) -> bool:
	var y := _ground_height(Vector3(p.x, 0.0, p.y))
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, y + 1.0, p.y), Vector3(p.x, y - 2.0, p.y), 1)
	q.collide_with_bodies = true
	return not space.intersect_ray(q).is_empty()


## 认下本机操控的那个人：相机跟它、WASD 的世界方向按机位偏转。
## 纯客户端的替身是服务器下发生出来的，所以这里要能重入地再绑一次。
func _bind_local(p: Player) -> void:
	if p == null or not is_instance_valid(p) or p == _player:
		return
	_player = p
	# 替身晚到 / 重连换人：地图 HUD 跟着换跟随对象，不重建面板。
	MapHud.set_tracked_player_all(p)
	_camera.target = p
	p.set_view_yaw(_camera.yaw_rad())
	# BUG.39：重连会换一个新的本地替身；背包面板跟着换数据源，
	# 否则 Tab 仍读已释放的旧 InventoryComponent，表现为装备区突然空白。
	if _started and InventoryPanel.current != null:
		InventoryPanel.current.retarget(p.get_inventory())


## 摆世界的基准点：单机就是本人脚下（和改动前一格不差），
## 专用服务器没有本人，退回出生点 —— 摆点只求离出生点够近、看得见。
func _base() -> Vector3:
	if _player != null and is_instance_valid(_player):
		return _player.global_position
	return _spawn + Vector3(0.0, SPAWN_DROP, 0.0)


## 后勤面板。玩家站在站点前按 E，由 `player.gd` 调 `LogiPanel.open_for`。
func _setup_logi() -> void:
	var inst := LOGI_SCENE.instantiate()
	add_child(inst)
	(inst.get_node("Panel") as LogiPanel).setup(_player)


## 商人面板（SYS.4 交易 + SYS.5 任务）。面板自己不落账，买 / 卖 / 修走
## `ShopService`，接 / 交 / 放弃走 `QuestService` —— 这两个服务在 main.tscn
## 里常驻，这里只把"本人"绑给任务服务，让它能数背包里的提交物品。
## 背包一变就重数一次：任务里"交 3 个绷带"这种目标是靠库存量判的，
## 玩家在面板外捡到东西也该立刻反映到进度上。
func _setup_trader() -> void:
	var inst := TRADER_SCENE.instantiate()
	add_child(inst)
	(inst.get_node("Panel") as TraderPanel).setup(_player)
	var qs := get_node_or_null("QuestService") as QuestService
	var inv := _player.get_inventory()
	if qs != null and inv != null:
		qs.bind(_player)
		if not inv.changed.is_connected(qs.on_inventory_changed):
			inv.changed.connect(qs.on_inventory_changed)
	# U-10：任务事件提醒（接取 / 完成 / 失败）顶部弹条
	if qs != null:
		var toast := QuestToast.new()
		add_child(toast)
		toast.setup(qs)


## BUG-235 ｜ 世界商人摆点（企微 11/18 第 71 行）：每阵营只建 1 个统一商人实体。
## 摆点表仍是 64 条 site，但实体按 catalog 每阵营 1 行生成，不再为每个 site
## 各建一个再隐藏（原独立商人不再生成，也就不会再各自弹窗）。
## 统一商人用 UNIFIED_MERCHANT_ID 把全品类货架聚合到同一块面板（见 trader_ui.gd
## 的 ItemDefs.Category 页签）；path_id 只留该阵营第一条 site 作代表，供 shop()
## 兜底，商品与价格仍由各货架自己的 path_id 决定，实体不带货。
## 车库（VEH.4）不再单独生成实体，功能收进统一商店的「车库」页签。
func _spawn_shops() -> void:
	var sites := ShopRegistry.sites()
	if sites == null:
		return
	var catalog := _shop_catalog(sites)
	var wanted := _shop_wanted_positions(catalog)
	last_shop_audit = _shop_line_audit(catalog, wanted)
	var n := 0
	for faction in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var rows := catalog.get(faction, []) as Array
		var points := wanted.get(faction, []) as Array
		if rows.is_empty() or points.is_empty():
			continue
		var first := rows[0] as Dictionary
		var at := points[0] as Vector2
		var m := ShopMerchant.new()
		m.name = "Shop_Unified_%s" % faction
		m.path_id = int(first.get("path_id", 0))
		m.merchant_id = ShopRegistryScript.UNIFIED_MERCHANT_ID
		m.merchant_name = "统一商店"
		m.kind = ShopMerchant.KIND_GOODS
		m.safe = true
		m.faction = faction
		add_child(m)
		# 先落进场景树再定位置：ShopMerchant 的 `_ready` 会建摊位网格
		m.global_position = Vector3(at.x,
			_ground_height(Vector3(at.x, 0.0, at.y)), at.y)
		n += 1
	for row in last_shop_audit:
		print("[duckov][shop-audit] %s slot=%d kind=%s merchant=%s path=%d at=(%.1f, %.1f) %s" % [
			str(row.get("faction", "")), int(row.get("slot", -1)),
			str(row.get("kind", "")), str(row.get("merchant_id", "")),
			int(row.get("path_id", 0)),
			float(row.get("x", 0.0)), float(row.get("z", 0.0)),
			str(row.get("reason", ""))])
	# 可复核依据：按阵营统计场景里可见的 shop_site 实体，期望每阵营恰好 1。
	var per_faction := {}
	for node in get_tree().get_nodes_in_group("shop_site"):
		var sm := node as ShopMerchant
		if sm == null or not is_instance_valid(sm) or not sm.visible:
			continue
		per_faction[sm.faction] = int(per_faction.get(sm.faction, 0)) + 1
	print("[duckov] unified shop merchants=%d per_faction_visible=%s (expect each faction=1, sites=%d)" % [
		n, str(per_faction), sites.sites.size()])


## BUG-235：kind 合并后每阵营只保留 1 行 catalog（= 1 个统一商人实体）。
## 32 家货架不再逐店摆点，而是由 UNIFIED_MERCHANT_ID 在 trader_ui / shop_service
## 聚合；path_id 取该阵营第一条 site 作代表，仅供 shop() 兜底。
func _shop_catalog(sites: ShopSites) -> Dictionary:
	var out: Dictionary = {FactionDefs.ALLY: [], FactionDefs.ENEMY: []}
	for s in sites.sites:
		var d := s as Dictionary
		var faction := str(d.get("faction", ""))
		if not out.has(faction):
			continue
		if not (out[faction] as Array).is_empty():
			continue
		(out[faction] as Array).append({
			"faction": faction,
			"kind": _shop_kind(d),
			"merchant_id": ShopRegistryScript.UNIFIED_MERCHANT_ID,
			"name": "统一商店",
			"path_id": int(d.get("path_id", 0)),
		})
	return out


## BUG-235：goods / vehicle / quest 三类货架合并为同一个统一商人，
## 分类改由 trader_ui.gd 的 ItemDefs.Category 页签承担，这里不再区分 kind。
func _shop_kind(_d: Dictionary) -> String:
	return "unified"


func _shop_catalog_index(catalog: Dictionary, faction: String, kind: String) -> int:
	if not catalog.has(faction):
		return -1
	var rows := catalog[faction] as Array
	for i in rows.size():
		if str((rows[i] as Dictionary).get("kind", "")) == kind:
			return i
	return -1


## 两个阵营用同一组相对偏移，逐项检查安全区 / 实地 / 净空 /
## 车位 / 机坪 / 复活点 / 后勤设施；只整行平移，共线与间距不会被打散。
func _shop_wanted_positions(catalog: Dictionary) -> Dictionary:
	_shop_line_offsets = _shop_line_clear_offsets(catalog)
	_shop_line_offset = _shop_line_offsets.get(FactionDefs.ALLY, Vector2.ZERO) as Vector2
	var out: Dictionary = {}
	for faction in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(faction)
		var points: Array[Vector2] = []
		if not c.is_empty():
			var rows := catalog.get(faction, []) as Array
			var offset := _shop_line_offsets.get(faction, Vector2.ZERO) as Vector2
			for i in rows.size():
				var side := SHOP_LINE_MIRROR_ALLY if faction == FactionDefs.ALLY \
					else SHOP_LINE_MIRROR_ENEMY
				points.append(_shop_line_at(c, i)
					+ Vector2(offset.x * side, offset.y))
		out[faction] = points
	return out


## 以两阵障碍总数最少为第一优先、零偏移为第二优先选一组镜像相对偏移。
## 同一相对偏移会保留蓝橙严格对称；局部矮岩体用净空高度判定排除，
## 不再让一侧的装饰物把整行推到 13 m 高的台地。
func _shop_line_clear_offsets(catalog: Dictionary) -> Dictionary:
	var ally_c := FactionDefs.safe_circle(FactionDefs.ALLY)
	var enemy_c := FactionDefs.safe_circle(FactionDefs.ENEMY)
	var ally_n := (catalog.get(FactionDefs.ALLY, []) as Array).size()
	var enemy_n := (catalog.get(FactionDefs.ENEMY, []) as Array).size()
	var best := Vector2.ZERO
	var best_bad := -1
	var best_priority := INF
	for forward in [0.0, -2.0, 2.0, -4.0, 4.0, -6.0, 6.0,
			-8.0, 8.0, -10.0, 10.0, -12.0, 12.0]:
		for shift in [0.0, -2.0, 2.0, -4.0, 4.0, -6.0, 6.0,
				-8.0, 8.0, -10.0, 10.0, -12.0, 12.0]:
			var offset := Vector2(float(shift), float(forward))
			var bad := _line_bad_count(FactionDefs.ALLY, ally_c, ally_n, offset) \
				+ _line_bad_count(FactionDefs.ENEMY, enemy_c, enemy_n,
					Vector2(offset.x * SHOP_LINE_MIRROR_ENEMY, offset.y))
			var priority := absf(offset.x) + absf(offset.y)
			if best_bad < 0 or bad < best_bad or bad == best_bad and priority < best_priority:
				best = offset
				best_bad = bad
				best_priority = priority
			if bad == 0:
				break
			if best_bad == 0:
				break
	print("[duckov][shop-audit] common line offset=(%.1f, %.1f) stalls=%d bad=%d" % [
		best.x, best.y, ally_n + enemy_n, best_bad])
	return {FactionDefs.ALLY: best, FactionDefs.ENEMY: best}


func _line_bad_count(faction: String, c: Dictionary, count: int,
		side_offset: Vector2) -> int:
	if c.is_empty():
		return 0
	var bad := 0
	for i in count:
		if _shop_spot_reason(faction, c,
				_shop_line_at(c, i) + side_offset) != "ok":
			bad += 1
	return bad


func _shop_line_audit(catalog: Dictionary, wanted: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for faction in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		var c := FactionDefs.safe_circle(faction)
		if c.is_empty() or not wanted.has(faction):
			continue
		var list := catalog.get(faction, []) as Array
		var points := wanted[faction] as Array
		for i in mini(list.size(), points.size()):
			var item := list[i] as Dictionary
			var at := points[i] as Vector2
			var row := {
				"faction": faction, "slot": i,
				"kind": str(item.get("kind", "")),
				"merchant_id": str(item.get("merchant_id", "")),
				"name": str(item.get("name", "")),
				"path_id": int(item.get("path_id", 0)),
				"x": at.x, "z": at.y,
				"reason": _shop_spot_reason(faction, c, at),
			}
			rows.append(row)
	return rows


func _shop_line_at(c: Dictionary, slot: int) -> Vector2:
	var side := _shop_line_mirror(c)
	return Vector2(float(c.get("x", 0.0))
		+ (SHOP_LINE_START.x + SHOP_LINE_SPACING * float(slot)) * side,
		float(c.get("z", 0.0)) + SHOP_LINE_START.y)


func _shop_line_mirror(c: Dictionary) -> float:
	var ally := FactionDefs.safe_circle(FactionDefs.ALLY)
	if is_equal_approx(float(c.get("x", 0.0)), float(ally.get("x", 0.0))) \
			and is_equal_approx(float(c.get("z", 0.0)), float(ally.get("z", 0.0))):
		return SHOP_LINE_MIRROR_ALLY
	return SHOP_LINE_MIRROR_ENEMY


func _shop_spot_reason(faction: String, c: Dictionary, p: Vector2) -> String:
	var spawn := Vector2(float(c.get("x", 0.0)), float(c.get("z", 0.0)))
	var r := float(c.get("r", 0.0))
	if r > 0.0 and Vector2(p.x - spawn.x, p.y - spawn.y).length() \
			+ SHOP_SPAWN_CLEARANCE > r:
		return "outside_safe_circle"
	if p.distance_to(spawn) < SHOP_SPAWN_CLEARANCE:
		return "respawn_point"
	if not _solid_ground(p):
		return "no_ground"
	if not _shop_air_clear(p):
		return "overhead_or_water_obstruction"
	for lot in ParkingLot.lots():
		if lot == null or not is_instance_valid(lot):
			continue
		for i in lot.slot_count():
			var s := lot.slot_position(i)
			if p.distance_to(Vector2(s.x, s.z)) < SHOP_SLOT_CLEARANCE:
				return "parking_slot"
	for pad in HeliPad.pads():
		if pad == null or not is_instance_valid(pad):
			continue
		if p.distance_to(Vector2(pad.global_position.x, pad.global_position.z)) \
				< SHOP_PAD_CLEARANCE:
			return "helipad"
	for v in _vehicle_mgr.vehicles():
		if v == null or not is_instance_valid(v):
			continue
		if p.distance_to(Vector2(v.global_position.x, v.global_position.z)) \
				< SHOP_SPAWN_CLEARANCE:
			return "vehicle"
	for site in get_tree().get_nodes_in_group("logi_v2_site"):
		if site is not Node3D or not (site as Node3D).visible:
			continue
		var at := (site as Node3D).global_position
		if p.distance_to(Vector2(at.x, at.z)) < SHOP_SPAWN_CLEARANCE:
			return "logi_site"
	return "ok"


## SYS.14 ｜ 摊位净空直接复用机坪的 9 m 全圆口径（HeliPad.clearance_check）：
## 圆心 + 16 方位 × 3 环 = 49 探针，脚下有实地、地面高差 ≤1.2 m，
## 0.45→3.2 m 之间不许撞任何静态碰撞（建筑 / 岩体 / 山体 / 水体）。
## 不再用「摊位占地 3.6 m」口径：它把贴脸的岩壁判成 ok，正是
## 「蓝队左边卡在山里」的残留根因；旧版 2.2→3.2 m 压顶射线同理。
## 车位 / 机坪 / 载具 / 后勤站点由 `_shop_spot_reason()` 按距离另行避让。
func _shop_air_clear(p: Vector2) -> bool:
	return _pad_air_clear(p)


## 局内循环服务（SYS.1 · S-01 / S-43）：每帧从世界状态推阶段、查核心
## 有没有被送回安全区。服务不依赖本机玩家，单机 / 监听服 / 专用服务器同样要挂。
func _setup_raid_service() -> void:
	if _raid_service != null and is_instance_valid(_raid_service):
		return
	_raid_service = RaidService.new()
	_raid_service.name = "RaidService"
	add_child(_raid_service)


## 结算面板只订阅 `raid_resolved`，不参与判定。专用服务器不需要 UI，
## 所以这一半仍归"依赖本机玩家"的初始化。
func _setup_raid_panel() -> void:
	var inst := RAID_PANEL_SCENE.instantiate()
	add_child(inst)
	(inst.get_node("Panel") as RaidPanel).setup(_player)


## 世界刚摆完时补一次核心扫描，把信号和当前归属接上。
func _scan_raid_core() -> void:
	if _raid_service == null or not is_instance_valid(_raid_service):
		return
	_raid_service.call("_scan_world")


func _setup_gm() -> void:
	# U-17：GM 面板从调试工具转为受控入口 —— debug 构建或显式 `--gm` 才挂，
	# 发布版（release）默认没有这个节点，热键也就无从触发
	if not (OS.is_debug_build() or OS.get_cmdline_user_args().has("--gm")):
		return
	var inst := GM_SCENE.instantiate()
	add_child(inst)
	(inst.get_node("Panel") as GmPanel).setup(_player, _vehicle_mgr)


## 设置（U-12）：SettingsStore 落盘 / 应用，SettingsPanel 只管画
func _setup_settings() -> void:
	add_child(SettingsStore.new())
	# 设置面板是裸 Control，挂在 Node3D 下会落到默认画布（层 0）；套一个
	# CanvasLayer 才能压过地图（110）—— 和小地图挡面板是同一个坑。
	var layer := CanvasLayer.new()
	layer.name = "SettingsLayer"
	layer.layer = UiLayers.MODAL
	add_child(layer)
	var p := SettingsPanel.new()
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(p)


## 教学总控（TUT）：挂在主场景下，跟各服务同级；首局引导的启停 /
## 死亡暂停 / 重放都收在 manager 里，这里只负责生出来。
func _setup_tutorial() -> void:
	var mgr := TutorialManager.new()
	mgr.name = "TutorialManager"
	add_child(mgr)
	mgr.setup(_player)


## 经济账本 + 总览面板（SYS.6b · S-65 ~ S-75）。
## 服务是纯 Node：金币只有 `Wallet` 一本账，战地分 / 供给系数 / 赎回池这些
## 状态都活在它身上；面板只是把它的一屏读数画出来，按 F6 开关。
func _setup_economy() -> void:
	var svc := EconomyService.new()
	svc.name = "EconomyService"
	add_child(svc)
	var inst := ECONOMY_SCENE.instantiate()
	add_child(inst)
	(inst.get_node("Panel") as EconomyPanel).setup(_player)


## 主城核心装置（SYS.1 · S-01）。核心是局内循环的枢纽：它还关在装置里时循环
## 停在"主城攻坚"，被拆下来才进"核心争夺"，被人背回自己安全区才判胜 ——
## 所以主场景必须摆一台，不能只在 enemy_test 里临时摆一个。
## 位置沿用 §7.1 的规矩：主城中心、贴地。
func _spawn_core() -> void:
	# 幂等：客户端晚到 / 局末复位时会再问一次，场上已经有一台就沿用它。
	if _core_node != null and is_instance_valid(_core_node):
		return
	var existing := RustCore.first()
	if existing != null:
		_core_node = existing
		return
	# 客户端不摆 RustField（能源设施 / 防御设备）时，ZoneMap 会退回
	# DEFAULT_LAYOUT=rust_zones_level34.tres（主城 980,-400）；服务端 RustField
	# 用的是 ZONE_LAYOUT=rust_zones_world.tres（主城 480,-80）。两张图的
	# 主城中心相差 500/320 m，客户端的核心和建筑在服务端全是空地 —— 联机
	# 打核心只看到弹着、没有伤害。核心是全场共享坐标，先把布局对齐再摆。
	var field := get_node_or_null("RustField")
	var zone_layout := str(field.get("zone_layout")) if field != null else RustField.ZONE_LAYOUT
	if ZoneMap.zone_of("city").is_empty() or ZoneMap.source() != zone_layout:
		ZoneMap.load_from(zone_layout)
	if ZoneMap.zone_of("city").is_empty():
		return
	var c := ZoneMap.center_of("city")
	c.y = _ground_height(c)
	var core := CORE_SCENE.instantiate() as RustCore
	if core == null:
		return
	core.name = "RustCore"
	core.zone_id = "city"
	add_child(core)
	_core_node = core
	# S-53：唯一里程碑 —— 核心一掉立刻强制 Storm_I，之后交回压缩时钟自行推进
	# 到 Storm_II。接线放在装配层而不是 `rust_core` 里：只有这一层知道天气服务
	# 在不在现场，少一条依赖就少一处"换个场景接线静默失效"。
	core.core_destroyed.connect(func(_zone: String) -> void:
		var wsvc := WeatherService.of(get_tree())
		if wsvc != null:
			wsvc.notify_core_dropped())
	core.global_position = c
	print("[main] 主城核心摆在 (%.0f, %.0f)" % [c.x, c.z])


## 客户端摘要到达时补核心：正常情况下 `_setup_world()` 已经摆好；
## 只有旧客户端的 PCK / 资源缓存缺了这一批时才会走到这里。
func ensure_core() -> RustCore:
	if _core_node != null and is_instance_valid(_core_node):
		return _core_node
	_spawn_core()
	return _core_node


## 出生点前方摆一排橡皮鸭当靶子。落点要满足两个条件才用：
## 地面高度和出生点差不多（否则子弹贴着水平面飞会从头顶/脚下穿过去），
## 并且胸口高度上有一条没被墙挡住的视线。
func _spawn_targets() -> void:
	var center := _player.global_position
	# 角色此时还挂在出生点上方 2 m（等它落地），所以参考高度要用脚下的地面
	var base_y := _ground_height(center)
	# 相机朝向固定，所以靶子摆在"屏幕上方那一侧"（远离相机）才看得见
	var away := Vector3(_camera.global_position.x - center.x, 0.0, _camera.global_position.z - center.z)
	if away.length_squared() < 0.001:
		away = Vector3(0.0, 0.0, 1.0)
	var base_angle := atan2(-away.x, -away.z)
	var angles: Array[float] = [-75.0, -50.0, -25.0, 0.0, 25.0, 50.0, 75.0]
	var radii: Array[float] = [11.0, 14.0, 9.0, 17.0, 20.0, 23.0, 26.0]
	var placed := 0
	for ang in angles:
		for radius in radii:
			if placed >= RANGE_TARGETS:
				break
			var a := base_angle + deg_to_rad(ang)
			var pos := center + Vector3(sin(a), 0.0, cos(a)) * radius
			var gy := _ground_height(pos)
			# 子弹贴着水平面飞，靶子和出生点落差超过 0.35 m 就会打不到，换下一个点
			if absf(gy - base_y) > 0.35:
				continue
			pos.y = gy + 0.01
			if not _clear_line(center + Vector3(0.0, 0.75, 0.0), pos + Vector3(0.0, 0.75, 0.0)):
				continue
			var target := TARGET_SCENE.instantiate() as Shootable
			add_child(target)
			# 进 map_marker 分组，小地图 / 大地图会自动把它们画成红点
			target.add_to_group("map_marker")
			# 靶场就在出生点（= ally 安全区圆心）旁边。S-37 说"区内不可攻击"，
			# 而无阵营的东西在别人家安全区里是全额免疫的 —— 靶子不打标就是一堆
			# 打不烂的摆设（`shoot_test` 的"靶子受到了伤害"失败就是这么来的）。
			# S-37 硬边界已禁止锈潮 / AID 敌人进入安全区；这里给静态靶子打敌方标，
			# 是为了让玩家在出生点仍能试枪。脚本强制放入的敌人仍走"敌对不免疫"兜底。
			FactionDefs.assign(target, FactionDefs.ENEMY)
			target.global_position = pos
			# 模型正面朝 +Z，转到面对出生点
			target.rotation.y = atan2(center.x - pos.x, center.z - pos.z)
			placed += 1
			break
	print("[duckov] range targets=%d (wanted %d)" % [placed, RANGE_TARGETS])


## 两点之间有没有被关卡撞到（true = 通视）。
func _clear_line(from: Vector3, to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	var hp := hit["position"] as Vector3
	return hp.distance_to(from) > from.distance_to(to) - 0.8


func _ground_height(xz: Vector3) -> float:
	# 三元表达式推不出具体类型，本构建把"推断不出类型"当错误处理，所以显式标 float
	var ty: float = _terrain.height_at(xz.x, xz.z) if _terrain != null else _level.level_max_y
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, _level.level_max_y + 12.0, xz.z),
		Vector3(xz.x, _level.level_min_y - 12.0, xz.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return ty
	# 从关卡最高处往下打的第一条命中是屋顶，不是地面。有了地形高度场就能分辨：
	# 比地形低（射线穿到地形下面的洞）或者高出一层楼以上，都按地形算。
	var hy: float = (hit["position"] as Vector3).y
	if hy < ty or hy > ty + ROOF_GAP:
		return ty
	return hy


func _setup_hud() -> void:
	var inst := HUD_SCENE.instantiate()
	add_child(inst)
	_hud = inst.get_node("Panel") as ShootingHud
	# 左下角生命 / 耐力 / 护甲 / 负重 / buff 状态条
	var vitals := VITALS_SCENE.instantiate()
	add_child(vitals)
	(vitals.get_node("Panel") as VitalsHud).setup(_player.get_attributes(), _player.get_inventory())
	var rescue_hud := RESCUE_HUD_SCENE.instantiate()
	add_child(rescue_hud)
	(rescue_hud.get_node("Panel") as RescueHud).setup(_player)
	var weapon := _player.get_weapon()
	_hud.setup(_player, weapon, _camera)
	# 交互提示（"按 E 搜索 …"）画在 HUD 上，player 每帧往这里写一行
	_player.set_hud(_hud)
	if weapon == null:
		return
	weapon.fired.connect(func(stats: WeaponStats) -> void:
		_camera.add_shake(stats.camera_shake))
	# 命中标记由 Bullet 在确认 hurt() 成功后回报射手；
	# 靶子、敌人、装置和爆炸共用同一入口，避免靶子信号重复触发。
	# B 键改枪面板
	var bench := GUNSMITH_SCENE.instantiate()
	add_child(bench)
	(bench.get_node("Panel") as GunsmithPanel).setup(weapon, _player.get_inventory())
	_setup_map_hud()


func _setup_map_hud() -> void:
	# M 键小地图 / 大地图
	var map_panel := MAP_SCENE.instantiate()
	add_child(map_panel)
	var map_hud := map_panel.get_node("Panel") as MapHud
	map_hud.setup(_player)
	# 小地图固定北朝上，箭头要跟着机位偏转才能和屏幕上的朝向对上
	map_hud.set_view_yaw(_camera.yaw_rad())
	map_hud.set_spawn(_level.spawn_position)


func _process(_delta: float) -> void:
	BreachWallScript.flush_pending_broken()
	if _perf:
		_perf_max_dt = maxf(_perf_max_dt, _delta)
		_perf_timer += _delta
		if _perf_timer >= 5.0:
			_perf_timer = 0.0
			var field := get_node_or_null("RustField")
			var units := 0
			var puppets := 0
			if field != null and "_units" in field:
				units = (field.get("_units") as Array).size()
				for c in field.get_children():
					if c is RustUnit and (c as RustUnit).net_puppet:
						puppets += 1
			print("[perf] fps=%d maxFrame=%.0fms process=%.1fms physics=%.1fms nodes=%d units=%d puppets=%d active3d=%d" % [
				Engine.get_frames_per_second(),
				_perf_max_dt * 1000.0,
				Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
				units, puppets,
				Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)])
			_perf_max_dt = 0.0
	_frames += 1
	if _frames == 3 and not _started:
		_post_start()
		if _perf_disable != "":
			for nm in _perf_disable.split(","):
				var n := get_node_or_null(nm.strip_edges())
				if n != null:
					(n as Node).process_mode = Node.PROCESS_MODE_DISABLED
					print("[perf] disabled %s" % nm.strip_edges())
	# 纯客户端的本地替身比第 3 帧晚到（要等服务器下发），等到了再补一次初始化。
	# BUG.39：重连会换一个新的本地替身，旧对象可能还没释放；只判空 / 失效会
	# 一直跟着旧人，背包面板也就绑在旧 InventoryComponent 上。对象变了就重绑。
	if _net != null:
		var lp := _net.local_player()
		if lp != null and lp != _player:
			var first_local := _player == null or not is_instance_valid(_player)
			_bind_local(lp)
			# 首次替身晚到时 `_local_ready_for` 还是 0，整批初始化必须补跑；
			# 重连换替身已经初始化过，只走 `_bind_local()` 的数据源重绑，
			# 不重复生成 HUD / 背包 / 商店 / 引导面板。
			if _player != null and _started and first_local and _local_ready_for == 0:
				_setup_local()
	var vp := get_viewport()
	if vp == null:
		return
	if _player == null or not is_instance_valid(_player):
		return
	_update_camera_focus()
	_update_occlusion()
	_run_move_test(_delta)
	# 面板开着时鼠标归 UI 用：瞄准点冻在关面板前那一刻，
	# 否则在格子上划一圈，角色会跟着转、镜头会跟着飘。
	# 回放同理：瞄准点由输入脚本给，不让真实光标插手。
	if UiGuard.mouse_taken() or ReplayLock.active:
		return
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


func _setup_environment() -> void:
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
	_world_env.environment = env

## 把"摄像机 → 角色胸口"这条视线段交给遮挡系统，挡住角色的墙 / 屋顶会被隐藏。
## 相机是子节点、比主场景晚一帧更新，所以这里读到的是上一帧的机位，差一帧无感知。
func _update_occlusion() -> void:
	if _occlusion == null:
		return
	var focus := _camera.target
	if focus == null:
		focus = _player
	_occlusion.set_view(_camera.global_position,
		focus.global_position + Vector3(0.0, FeelTuning.AIM_PLANE_OFFSET, 0.0))
	# BUG-245：落地态能量核心补一条「相机 → 核心」保视线，让挡住核心的塔柱 /
	# 楼板实例一并淡出，消除「往下走两步上半边不见 / 忽隐忽现」。
	# add_focus 带 12 物理帧 TTL，核心被拾起后焦点自动失效，不会残留全图淡出。
	if _occlusion.has_method("add_focus"):
		for n in get_tree().get_nodes_in_group("world_items"):
			var wi := n as WorldItem
			if wi == null or wi.stack == null or wi.stack.data == null:
				continue
			if str(wi.stack.data.id) == "energy_core":
				_occlusion.call("add_focus", wi.global_position)
				break


## 诊断：按 W 一秒，比较实际速度方向与屏幕上方在世界里的方向。
## `angle` 应接近 0；10° 量级的偏差说明机位偏航与 WASD 补偿对不上。
func _run_move_test(delta: float) -> void:
	if not _move_test or _move_test_done or _player == null or _camera == null:
		return
	_move_test_t += delta
	if _move_test_t < 2.0:
		return
	if _move_test_t < 3.2:
		Input.action_press("move_forward")
		return
	Input.action_release("move_forward")
	var v := Vector3(_player.velocity.x, 0.0, _player.velocity.z)
	if v.length() < 0.2:
		return
	# 相机 +Y（屏幕上方）投到地面，就是"按 W 应该走"的方向
	var up := _camera.global_transform.basis.y
	up.y = 0.0
	up = up.normalized()
	var move := v.normalized()
	var angle := rad_to_deg(move.signed_angle_to(up, Vector3.UP))
	print("[movetest] camYaw=%.1f viewYaw=%.1f move=(%.2f,%.2f) screenUp=(%.2f,%.2f) angle=%.1f°" % [
		rad_to_deg(_camera.yaw_rad()), rad_to_deg(float(_player.get("_view_yaw"))),
		move.x, move.z, up.x, up.z, angle])
	_move_test_done = true

## 骑乘时把相机焦点交给车，并把镜头拉远一点，看得见前方的路
func _update_camera_focus() -> void:
	var focus: Node3D = _player
	var dist := FeelTuning.CAM_DISTANCE
	var riding := _player.is_riding()
	if riding:
		var v := _player.get_vehicle()
		if v != null:
			focus = v
			# V-66 ｜ 飞行器升空后（固定翼再按空速）把镜头拉远，地面档位原样返回
			dist = VehicleFlight.camera_distance(v, FeelTuning.CAM_VEHICLE_DISTANCE)
	# 右键瞄准 + 瞄具倍率：倍镜把镜头拉远（看得更远），快速瞄具收近，
	# 和鸭科夫"装倍镜视野变大"一致。切焦点（上下车）才瞬移，其余走阻尼。
	var weapon := _player.get_weapon()
	if weapon != null:
		dist *= weapon.ads_zoom()
	# F-17：上下车的 19 ↔ 25 不再瞬移，走 mount 阻尼过渡（比开镜那档快一点），
	# 上下车这一下才不会"眼前一跳"。其余情况（开镜收放）用普通阻尼。
	var mounting := riding != _last_riding
	_last_riding = riding
	_camera.target = focus
	_camera.set_distance_target(dist, mounting)


## VEH.4 ｜ 车库服务。摆世界之前先建：提车要落点，落点要用本场景的贴地演算。
## 第二版存档打开后（`VehicleShopService.save_enabled`），`setup()` 会顺手把
## 上一局留下的车刷回来。
func _setup_vehicle_shop() -> void:
	_vehicle_shop = VehicleShopService.new()
	_vehicle_shop.name = "VehicleShopService"
	add_child(_vehicle_shop)
	_vehicle_shop.setup(_vehicle_mgr, Callable(self, "_ground_height"),
		Callable(self, "_solid_ground"))


## 开局摆车：现在只有白名单里那几档白给（默认没有 —— 开车要先去车库提）。
## 落点问车库服务要，和买车共用同一张车位表，免得两处各算一遍压在一起。
func _spawn_vehicles() -> void:
	_setup_vehicle_shop()
	_vehicle_mgr.ui = _vehicle_ui
	for id in FREE_START_VEHICLES:
		var team := FactionDefs.faction_of(_player) if _player != null else ""
		if team == "":
			team = VehicleShopService.nearest_safe(_base())
		var pos := _vehicle_shop.free_spot(team)
		if pos == Vector3.ZERO:
			continue
		# 车头朝 -Z：从停车位开出去直接进入出生点前方的空靶场，出车路线保持通畅。
		var v := _vehicle_mgr.spawn(id, pos, 180.0)
		if v != null:
			VehicleShopService.mark_owner(v, team)
	print("[duckov] vehicles=%d (free_lot=%d)" % [
		_vehicle_mgr.vehicles().size(), FREE_START_VEHICLES.size()])


## 停车场实体：把车库服务算出来的车位坐标铺成看得见的停车位。
## 必须在 `_spawn_vehicles()` 之后 —— 服务是它建的，车位坐标只有一个真相源。
## 摆完再由 `_pad_clear()` 保证机坪不会压在车位上。
func _spawn_parking_lots() -> void:
	var n := 0
	for f in FactionDefs.factions():
		if f == FactionDefs.RUST:
			continue
		var spots := _vehicle_shop.lot_spots(f)
		if spots.is_empty():
			continue
		ParkingLot.place(self, f, spots, _ground_height)
		n += 1
	print("[duckov] parking lots=%d slots=%d" % [
		n, _vehicle_shop.lot_spots(FactionDefs.ALLY).size()])


## BUG-235 ｜ VEH.4 老车库不再单独生成实体：车库功能并入统一商店的「车库」
## 页签（C7 保留功能，见 trader_ui.gd），E 交互只认每阵营那一个统一商人。
## 保留函数与打印是为了不改动 _ready() 的调用顺序与既有日志口径。
func _spawn_vehicle_merchants() -> void:
	print("[duckov] vehicle merchants=0 (merged into unified shop garage tab)")


# ---------- 背包 ----------


func _setup_inventory() -> void:
	var inv := _player.get_inventory()
	if inv == null:
		push_warning("[duckov] 玩家身上没有 InventoryComponent")
		return
	# 本人这份背包挂通用钱包（`Wallet`）：开局就有那一笔通用现金，
	# 死亡清的是身上的货，钱留在钱包里不清零。
	inv.link_wallet(_player.net_id)
	# BUG.24R / BUG.41：首次入场的物资只有一份清单。权威侧正常在替身生成时
	# 发放；客户端替身晚到、权威包尚未抵达时在这里兜一次本地镜像，随后由
	# `_cli_worn` / `_cli_pack` 整份覆盖。重连、换队、复活都不再播种。
	if _net != null:
		if NetDefs.simulates(_net.role):
			STARTING_KIT.ensure(inv, "main authority")
		elif STARTING_KIT.is_empty(inv) \
				and (NetSession.restore_snapshot as Dictionary).is_empty():
			STARTING_KIT.ensure(inv, "main client mirror")
	# 装备先填好，再让 Weapon 节点按装备槽重建三把枪
	if _player.get_weapon() != null:
		_player.get_weapon().setup_from_equipment(inv.equipment)
	if InventoryPanel.current == null:
		var panel_scene := INVENTORY_SCENE.instantiate()
		add_child(panel_scene)
		(panel_scene.get_node("Panel") as InventoryPanel).setup(inv)
	else:
		InventoryPanel.current.retarget(inv)


## 开局这一身：主武器 M4、副武器 TOZ-66、近战切肉刀、四级背包、弹药和药品。
## 背包要先穿上：格数是背包装备给的（鸭科夫的 InventoryCapacity 同理），
## 先穿再塞东西，这 20 堆东西才装得下。
func _seed_starting_kit(inv: InventoryComponent) -> void:
	STARTING_KIT.seed(inv)


func _move_to_quick(inv: InventoryComponent, item_id: String, quick_index: int) -> void:
	var idx := -1
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s != null and s.data != null and s.data.id == item_id:
			idx = i
			break
	if idx >= 0 and idx != quick_index:
		inv.backpack.swap(idx, quick_index)


## 四层分区地标（v3 §5）。节点在 `main.tscn` 里挂好，`build()` 推到这一刻才调：
## 要等 RustField 把产出 / 能源设施摆完（输电塔与料仓贴着它们长），也要等
## ZoneMap 载入（RustField._ready 里做，本节点排在它后面）。
## 贴地演算借本场景的 `_ground_height()`，地标自己不重复实现一遍。
func _spawn_landmarks() -> void:
	var lm: Node3D = get_node_or_null("ZoneLandmarks") as Node3D
	if lm == null:
		lm = ZONE_LANDMARKS_SCRIPT.new() as Node3D
		lm.name = "ZoneLandmarks"
		add_child(lm)
	# 这里刻意走 set / call 而不是 `as ZoneLandmarks`：全局类名要等 importer
	# 注册，主场景不该卡在这一步上（脚本挂得住、方法调得动就行）
	lm.set("ground_fn", Callable(self, "_ground_height"))
	lm.call("build")
	_depot_points = []
	for p in (lm.get("depot_positions") as Array):
		_depot_points.append(p as Vector3)


## 撒战利品，走过去按 E 捡。一坨 = 一个刷新点：摇几件走 `LootService.roll_pile()`
## （loot.json 的 `spawners.count`），摇到几件就在这一坨周围摆几个地物（S-11）。
## v3 §2：出生点只留起步那几坨，其余按层撒，档位（件数 / 品质）由层决定。
## v4 §4：起步坨改撒在资源区最外圈（朝己方安全区那一侧），不再落在野外。
func _spawn_loot() -> void:
	var placed := 0
	for _i in SPAWN_LOOT_PILES:
		placed += _drop_pile(_start_point(_base()), int(ZoneMap.Layer.RESOURCE))
	var by_zone := 0
	for id in LOOT_ZONES:
		by_zone += _piles_in_zone(id, int((LOOT_PLAN[id] as Dictionary).get("piles", 0)))
	var at_depot := 0
	for p in _depot_points:
		at_depot += _piles_around(p, DEPOT_LOOT_PILES, int(ZoneMap.Layer.RESOURCE))
	print("[duckov] loot piles=%d（起步 %d + 按层 %d + 补给点 %d）"
		% [placed + by_zone + at_depot, placed, by_zone, at_depot])


## 出生点周围摆几个能翻的箱子（S6 · 参考 EFT 的 `lootContainer` / 鸭科夫的 LootBox）。
## 箱子的"种类"直接沿用背包里那批容器类 `ItemData`（`container_s / m / l /
## paper_box`），格数就是它的 `container_capacity`，所以"小箱子装得少"
## 这件事不用另外配表 —— 世界里翻的和包里背的是同一套东西。
## 注意：这些是 `LootContainer`，**不进** `world_items` 组，E 键优先搜它们。
func _spawn_containers() -> void:
	var placed := 0
	for _i in SPAWN_CONTAINERS:
		placed += _place_container(_start_point(_base()), "container_s",
			int(ZoneMap.Layer.RESOURCE))
	var by_zone := 0
	for id in LOOT_ZONES:
		var plan := LOOT_PLAN[id] as Dictionary
		by_zone += _containers_in_zone(id, int(plan.get("boxes", 0)),
			plan.get("sizes", []) as Array)
	var at_depot := 0
	for p in _depot_points:
		at_depot += _containers_around(p, 1, ["container_paper_box"], int(ZoneMap.Layer.RESOURCE))
	print("[duckov] loot containers=%d（起步 %d + 按层 %d + 补给点 %d）"
		% [placed + by_zone + at_depot, placed, by_zone, at_depot])


# ---------------------------------------------------------------- 分层撒点（v3 §2）

## 这一层的掉落倍率：`x` = 件数（关卡 × 分区），`y` = 品质（分区）。
## 越往里越肥、品质越高 —— 设定 §6.4"资源区以外的容器值得专门跑一趟"落在这两个数上。
func _pile_mults(layer: int) -> Vector2:
	return Vector2(
		LootService.level_item_mult * LootService.zone_item_mult(layer),
		LootService.zone_quality_mult(layer))


## 本层环带里的一个落点。椭圆各方向尺度不同，一律走 `ZoneMap.sample_at()`
## 按归一化半径取（v2 §4 的硬规则），不能用"圆心 ± 半径"。
func _zone_point(id: String) -> Vector3:
	var ax := ZoneMap.axes_of(id)
	var lo := 0.0
	if ax.x > 0.0:
		lo = ZoneMap.inner_of(id) / ax.x
	var t := randf_range(lerpf(lo, 1.0, 0.12), lerpf(lo, 1.0, 0.90))
	var p := ZoneMap.sample_at(id, randf() * TAU, t)
	p.y = _ground_height(p)
	return p


## 起步落点（v4 §4）：出生点（己方安全区）在三层之外，掉落一律不落野外，
## 所以起步这几坨撒进 `START_ZONE` 的最外圈、朝着安全区那一侧 ±54° ——
## 既守住"所有掉落都有分区归属"，又让开局第一趟就是"出门进资源区"。
func _start_point(near: Vector3) -> Vector3:
	var ax := ZoneMap.axes_of(START_ZONE)
	var c := ZoneMap.center_of(START_ZONE)
	if ax.x <= 0.0 or ax.y <= 0.0:
		return near
	var lo := ZoneMap.inner_of(START_ZONE) / ax.x
	var ang := atan2((near.z - c.z) / ax.y, (near.x - c.x) / ax.x) \
		+ randf_range(-PI * 0.3, PI * 0.3)
	var p := ZoneMap.sample_at(START_ZONE, ang,
		randf_range(lerpf(lo, 1.0, 0.82), lerpf(lo, 1.0, 0.95)))
	p.y = _ground_height(p)
	return p


## 一坨：摇几件、抖 ±0.8 m、贴地摆出去。返回真摆出来的件数
func _drop_pile(base: Vector3, layer: int) -> int:
	var m := _pile_mults(layer)
	var placed := 0
	var k := 0
	for stack in LootService.roll_pile(m.x, m.y):
		var s := stack as ItemStack
		if s == null or s.is_empty():
			continue
		var jitter := Vector3(randf_range(-0.8, 0.8), 0.0, randf_range(-0.8, 0.8))
		var pos := base + jitter
		pos.y = _ground_height(pos) + 0.25
		if WorldItem.spawn(s, pos) != null:
			placed += 1
		k += 1
		if k >= 8:
			break
	return placed


func _piles_around(center: Vector3, count: int, layer: int) -> int:
	var placed := 0
	for _i in count:
		var a := randf() * TAU
		# BUG.60：补给点叉图标画在 center（zone_landmarks.gd 的 Depot 根节点），
		# 可交互地物必须落在图标的 WorldItem.PICKUP_RANGE(2.4) 内，否则
		# 「站在图标处按 E 没反应」。随机角度 / 随机半径 / count 都保留，
		# 不改撒点数量与随机性。
		# BUG.60 r2：WorldItem.nearest() 用 3D 距离，而 _drop_pile 把地物抬了
		# +0.25 m（main.gd:1517），与贴地玩家有 y 差。把上限从 1.1 收到 1.0：
		# 水平最坏 1.0 + sqrt(0.8²+0.8²)≈2.13 m，3D 距离
		# sqrt(2.13² + 0.25²)≈2.145 m < 2.4，y 差被余量吸收（见报告论证）。
		var r := randf_range(0.4, 1.0)
		placed += _drop_pile(center + Vector3(sin(a), 0.0, cos(a)) * r, layer)
	return placed


func _piles_in_zone(id: String, count: int) -> int:
	if count <= 0 or ZoneMap.zone_of(id).is_empty():
		return 0
	var layer := ZoneMap.layer_of(id)
	var placed := 0
	for _i in count:
		placed += _drop_pile(_zone_point(id), layer)
	return placed


## 摆一个箱子：规格由层定（资源区纸箱 / 主城大箱），件数与品质走本层档位
func _place_container(pos: Vector3, box_id: String, layer: int) -> int:
	var box := ItemRegistry.item_by_id(box_id)
	if box == null or not box.is_container():
		return 0
	var m := _pile_mults(layer)
	var p := pos
	p.y = _ground_height(p)
	# 走 `LootContainer.roll_contents_zoned`：世界里摆出来的箱子一定有东西
	# （`LootContainer` 头注释那条），摇不出来干脆不摆 —— 空箱子按 E 没反应，
	# 玩家只会以为是坏了。
	var entries := LootContainer.roll_contents_zoned(box, m.x, m.y)
	if entries.is_empty():
		return 0
	return 1 if LootContainer.spawn(p, box, entries) != null else 0


func _containers_around(center: Vector3, count: int, sizes: Array, layer: int) -> int:
	if sizes.is_empty():
		return 0
	var placed := 0
	for i in count:
		var a := randf() * TAU + 0.7
		# BUG.60：纸箱（LootContainer，自带 SearchState）落在图标
		# SearchState.RANGE(2.6) 内，玩家站在补给点叉图标处按 E 才能
		# 搜刮 / 打开面板。随机角度 / count 不变。
		# BUG.60 r2：_place_container() 贴地（p.y=_ground_height(p)，无 +0.25
		# 悬浮），与玩家 y 差≈0；把上限 1.8 收到 1.6 留足 3D 距离余量。
		var r := randf_range(0.5, 1.6)
		placed += _place_container(center + Vector3(sin(a), 0.0, cos(a)) * r,
			str(sizes[i % sizes.size()]), layer)
	return placed


func _containers_in_zone(id: String, count: int, sizes: Array) -> int:
	if count <= 0 or sizes.is_empty() or ZoneMap.zone_of(id).is_empty():
		return 0
	var layer := ZoneMap.layer_of(id)
	var placed := 0
	for i in count:
		placed += _place_container(_zone_point(id), str(sizes[i % sizes.size()]), layer)
	return placed
