class_name VehicleShopService
extends Node
## 载具商人 / 车库（VEH.4 · 载具商人系统）。
##
## 和另外两条交易线并列：商店（`ShopService`）卖"进背包的东西"，后勤
## （`LogiTrader`）做交付口，这里卖"场上多一台车"。
##
## 为什么没有塞进 `ShopService`：
##   1. `data/shops/shop_db.tres` 是 `gen_shop_data.gd` 生成的，改了会被下次生成冲掉；
##   2. 货架那套语义（`max_stock` / `possibility`）是给可堆叠物品用的，车的"库存"
##      其实是"车位站不站得住"，`buy()` 的终点是 `backpack.add()`，车的终点是
##      `VehicleManager.spawn()`，失败分支根本不是一回事。
##
## 钱还是走 `InventoryComponent.money`（它代读到 `Wallet`，死亡不清零），
## 所以"持久现金投资"这条不需要新货币。
##
## 第一版范围（已拍板）：**局内投资** —— 这一局花钱提车，重开一局回到空场；
## 车记归属阵营，同阵营都能开。存档接口预留（见最下面 `snapshot()`），第二版再落盘。
##
## ⚠ 依赖方向：这里**只按 Node / 鸭子类型**用 `VehicleManager` 与 `Vehicle`，
## 不在编译期引 `Vehicle` 这个类 —— `vehicle.gd` 要 preload 本文件做归属门禁，
## 本文件再引 `Vehicle`（经 `VehicleManager`）就是一条环，静态加载转不出来。

const GROUP := "vehicle_shop_service"

## 老车库 / GM 的默认提车价（金币）。商店表里的「载具商人」按自家
## `vehicle_entries.price` 结算（见 `buy_from_shop`），两边由 veh_shop 门禁对拍。
## 量级对齐 `Wallet.START_GOLD = 800000`：
## 买满六档要掏掉大半存款，"买哪台"是个真选择，不是顺手全款。
## 第二版挪进 `data/vehicles/*.tres` 之前，改这张表就是改策划数值。
const PRICES := {
	"vehicle_moto": 6000,
	"vehicle_sedan": 18000,
	"vehicle_van": 30000,
	"vehicle_pickup": 45000,
	"vehicle_buggy": 55000,
	"vehicle_multigunner": 55000,
	"vehicle_tanker": 90000,
	"vehicle_apc": 160000,
	"vehicle_heli_transport": 260000,
	"vehicle_jet": 320000,
}

## 车位网格：相对安全区圆心的偏移 + 行列间距（沿用停车场那一版的手感，
## 摆在出生点身后 +Z，不挡靶场枪线）。3×3 = 每队 9 个位，够把八档全提走。
## SYS.15：原 +Z 10 m 让最近车位距圆心仅 10.01 m，小于机坪避让口径
## PAD_RADIUS(9) + PAD_CLEARANCE(3) = 12 m，出生点圆心因此被判「车位压占」
##（ SYS.13 取证表里蓝橙两队的 _pad_clear=false 都是这一个原因）。
## 拉到 +Z 16 m 后最近车位 16.01 m > 12 m，最远一排 +Z 31 m 仍在 r90 内。
## 两队共用同一份偏移，蓝队同步受益，车位表仍只有一个真相源。
const LOT_OFFSET := Vector3(-7.0, 0.0, 16.0)
const LOT_SPACING := Vector3(6.5, 0.0, 7.5)
const LOT_COLS := 3
const LOT_ROWS := 3
## 两个车位之间至少空这么远才算"这位是空的"
const LOT_MIN_GAP := 3.5
## 既有关卡的固定翼交付候选：只改喷气机，直升机继续停医疗机坪。
## 相对自家机坪，不在购买时遍历地图；每次都重验净空与完整滑跑走廊。
const JET_DELIVERY := {
	"ally": {"offset": Vector2.ZERO, "heading": 75.0},
	"enemy": {"offset": Vector2(20.0, 20.0), "heading": 0.0},
}
## BUG.57 ｜ 固定翼交付不再是「一队一个死角度」。首选方向的 35 m 滑跑走廊
## 被摊位 / 车位 / 后勤点挡住时，按固定绝对角度序列轮换机头，取第一个通过
## 机身盒 + 支持面 + 跑道的候选。序列是常量、无随机、按序取首个 —— 服务器 /
## 双开 / 两次启动拿到同一个落点（沿用 BUG.21 的确定性口径）。0° 排最前：
## 取证里 ally 75° 恒失败、0° 通过；enemy 首选即 0°，行为完全不变。
const JET_HEADING_FALLBACK: Array[float] = [
	0.0, 15.0, -15.0, 30.0, -30.0, 45.0, -45.0,
	60.0, -60.0, 90.0, -90.0, 120.0, -120.0, 150.0, -150.0, 180.0,
]

## 归属标记写在 meta 上，不往 `vehicle.gd` 里加字段：这台车的归属是车库的事，
## 载具本体没必要知道它从哪来（GM 刷出来的车没有这个 meta = 无归属）。
const META_OWNER := "veh_owner_faction"

## C2 ｜ 存档开关（第二版打开）。买 / 卖后整账落 `user://`，
## `setup()` 里读回，按账本 + 归属 meta 把车刷回来；按场景指纹隔离，
## 免得各自检场景 / 真实主场景互相污染。
static var save_enabled := true

## C1 ｜ 载具商人货架：价格真源。货架没列这一款时才退回服务价目表。
const VEHICLE_SHOP_PATH := 900001
## 账本 / 归属存档；JSON 便于人工排查，和 achievement_service 同一个路子。
const SAVE_PATH := "user://veh_shop_ledger.json"
## 只有真实主场景启动时才自动读档：自检 / 截图场景要读档得显式 `load_save()`，
## 免得 smoke 里加载的 main 实例顺手把上一局的账刷成"开局免费车"。
const GAME_SCENE := "res://games/duckov/scenes/main.tscn"
## C3 ｜ 折价回收比例直接引用 `LogiVehicleBridge.SALVAGE_RATIO`（0.60，唯一真源），
## 不在本文件 / UI / 自检里再写一份数字；下次调比例只改 logi_vehicle_bridge.gd:12。
## （`vehicle_salvage.gd` 的残油 / 残弹比例走 tuning 表，不是这个数。）
## 成交价写在车的 meta 上：卖车按"当初买它的价"折价，不按现价。
const META_BUY_PRICE := "veh_buy_price"
## BUG-96/97 ｜ 权威侧买车交付的装弹标记。第一次全量快照与晚加入 / 重连
## 都读装配后的真实状态，客户端镜像不按档位自己补弹。
const META_AMMO_STOCK := "veh_ammo_stock"
## BUG.36 ｜ 机坪拒单不再把「没坪 / 活车 / 残骸 / 杂物」混成一句。
const META_NO_PAD_REASON := "veh_no_pad_reason"

## BUG.54 ｜ 提车刷新点绑定表口径：商品档位 → 刷新点条目。
## 地面车走本队车位表（lot_spots，世界坐标）、旋翼走自家机坪、固定翼走
## 机坪交付偏移；条目 id 稳定可逐字比对。坐标与阵营都只有一份真源，
## 不存在「本地 / 世界混用」或「蓝队表用到橙队」两套表。
const DELIVERY_KIND_LOT := "lot"
const DELIVERY_KIND_PAD := "pad"
const DELIVERY_KIND_JET := "jet"

const VehicleStateX := preload("res://games/duckov/scripts/vehicle/vehicle_state.gd")
const VehicleCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleItemsX := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

var _mgr: Node = null
## 宿主的贴地演算（主场景 `_ground_height`）与"脚下有没有实地"（`_solid_ground`）
var _ground_fn := Callable()
var _solid_fn := Callable()
## 队伍账本：faction -> { def_id -> 台数 }。`snapshot()` 把它导出去落盘。
var _ledger: Dictionary = {}
## 上一次 `apply_snapshot()` 交进来的账；`restore()` 才真的刷车。
var _pending: Dictionary = {}
## C2 ｜ 存档里逐台的购买记录（faction / def_id / price），restore() 用它写回归属 meta。
var _pending_owners: Array = []
## 车商交车用的稳定节点名序号（联机两端按名字对齐，见 `VehicleManager.spawn_named`）
var _spawn_seq := 0
## BUG-96/97 ｜ 最近一次成交的车名；权威侧成交后立即向各 peer 推 V-07 快照。
var _last_bought_name := ""
var _last_pick_faction := ""


func _ready() -> void:
	add_to_group(GROUP)


## 场景里那一个车商服务（和 `ShopService.of` 一个路子）。
static func of(tree: SceneTree) -> VehicleShopService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as VehicleShopService
		if s != null:
			return s
	return null


## 主 agent 的 net_service.gd 在 buy 成功后用这个稳定节点名找车并推首次快照。
func last_bought_name() -> String:
	return _last_bought_name


## 主场景 / 自检场景把依赖注进来。不写进 `_ready` 是因为摆位要等世界建好。
func setup(mgr: Node, ground_fn: Callable, solid_fn: Callable = Callable()) -> void:
	_mgr = mgr
	_ground_fn = ground_fn
	_solid_fn = solid_fn
	if save_enabled and _scene_key(get_tree()) == GAME_SCENE:
		_load()
	if save_enabled and (not _pending.is_empty() or not _pending_owners.is_empty()):
		restore()


# ---------------------------------------------------------------- 报价

## 这一档的提车价；不卖的档位返回 0（UI 用它过滤）。
static func price_of(def_id: String) -> int:
	return int(PRICES.get(def_id, 0))


## C1 ｜ 全场唯一报价入口：900001 货架的 `vehicle_entries.price` 是真源，
## 货架没列这一款（新档位上线到补货架之间的窗口期）才用服务价目表兜底。
## UI 展示价、单机结算价、联机权威侧结算价全部走这里，不可能对不上。
static func price_for(def_id: String) -> int:
	var shop := ShopRegistry.by_path_id(VEHICLE_SHOP_PATH)
	if shop != null and shop.is_vehicle_shop():
		var e := shop.vehicle_entry_for(def_id)
		if e != null and e.price > 0:
			return e.price
	return price_of(def_id)


## 能提的档位（全集里有价的那些），顺序跟 `VehicleDefs.ORDER_ALL` 走。
## 车库页的目录也统一取这里：摆点走货架还是走服务，看到的都是同一份清单。
static func catalog() -> Array[String]:
	var out: Array[String] = []
	for id in VehicleDefs.ORDER_ALL:
		if price_of(id) > 0:
			out.append(id)
	return out


## 这一档是飞行器吗（决定"停在车位"还是"落在机坪"）。
static func is_flight(def_id: String) -> bool:
	return not (VehicleDefs.get_def(def_id).get("flight", {}) as Dictionary).is_empty()


## 这一队现在场上几台（GM 刷的、没有归属的不算进账本）。
func owned_count(faction: String, def_id: String = "") -> int:
	var n := 0
	for v in owned(faction):
		if def_id == "" or str(v.get("def_id")) == def_id:
			n += 1
	return n


func owned(faction: String) -> Array[Node]:
	var out: Array[Node] = []
	if _mgr == null or faction == "":
		return out
	for v in _mgr.vehicles():
		if v == null or not is_instance_valid(v) or v.destroyed:
			continue
		if str(v.get_meta(META_OWNER, "")) == faction:
			out.append(v)
	return out


## 谁的车 / 能不能上。**归属是队伍资产**：同阵营都能开，没归属的车照旧谁都能开，
## 归属不明的驾驶员（"")不拦 —— 免得自检替身和 GM 的车被这条规则绊住。
static func can_board(v: Node, who: Node) -> bool:
	if v == null or who == null:
		return true
	var owner := str(v.get_meta(META_OWNER, ""))
	if owner == "":
		return true
	var f := FactionDefs.faction_of(who)
	return f == "" or f == owner


static func mark_owner(v: Node, faction: String) -> void:
	if v == null or faction == "":
		return
	v.set_meta(META_OWNER, faction)


# ---------------------------------------------------------------- 交付装弹（权威侧）

## BUG-96/97 ｜ 买车 / 存档恢复共用：按 `VehicleState.default_ammo_rows()` 把
## 弹仓、专属弹槽、未拆封散弹装成明确初值，返回可直接对拍的三组读数。
## 只对未装配的新车生效，已打过枪 / 装过货的车不会被重新补满。
static func stock_new_vehicle(v: Node) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {"ok": false, "hp_ammo": 0, "hp_mag": 0, "hp_loose": 0,
			"ammo_bay": 0, "reserve": 0}
	if bool(v.get_meta(META_AMMO_STOCK, false)):
		return ammo_readings(v)
	var rows := VehicleStateX.default_ammo_rows(v)
	var hpd := (v.get("def") as Dictionary).get("hardpoint", {}) as Dictionary
	if hpd.is_empty():
		v.set_meta(META_AMMO_STOCK, true)
		return ammo_readings(v)
	v.set("_hp_ammo", int(rows[VehicleStateX.K_HP_AMMO]))
	v.set("_hp_mag", int(rows[VehicleStateX.K_HP_MAG]))
	v.set("_hp_loose", int(rows[VehicleStateX.K_HP_LOOSE]))
	var bay := v.get("_ammo_bay") as Inventory
	if bay != null and int(rows[VehicleStateX.K_AMMO_STOCK]) > 0:
		VehicleItemsX.add_to(bay, VehicleItemsX.ammo_box(),
			int(rows[VehicleStateX.K_AMMO_STOCK]))
	v.set_meta(META_AMMO_STOCK, true)
	v.set_meta(VehicleStateX.K_AMMO_STOCK, true)
	return ammo_readings(v)


## 弹仓 / 弹槽箱数 / 散弹 / 备弹的统一读数，装卸后仍从权威状态读取。
static func ammo_readings(v: Node) -> Dictionary:
	var bay := v.get("_ammo_bay") as Inventory
	var boxes := VehicleCargoX.bay_boxes(v) if bay != null else 0
	return {
		"ok": true,
		"hp_ammo": int(v.get("_hp_ammo")),
		"hp_mag": int(v.get("_hp_mag")),
		"hp_loose": int(v.get("_hp_loose")),
		"ammo_bay": boxes,
		"reserve": int(v.get("_hp_loose")) + boxes * VehicleDefsX.AMMO_BOX_ROUNDS,
	}


# ---------------------------------------------------------------- 车位

## 这一队的车位候选（已过滤"必须在安全区内 + 脚下有实地"）。
## 和机坪一个教训：全图地面只覆盖约 11%，安全区里也不是处处有地，
## 所以每个位都要问一次 `_solid_ground`，不能只算坐标。
func lot_spots(faction: String) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := _circle_of(faction)
	if c.is_empty():
		return out
	var cx := float(c.get("x", 0.0))
	var cz := float(c.get("z", 0.0))
	var r := float(c.get("r", 0.0))
	for row in LOT_ROWS:
		for col in LOT_COLS:
			var p := Vector2(
				cx + LOT_OFFSET.x + LOT_SPACING.x * float(col),
				cz + LOT_OFFSET.z + LOT_SPACING.z * float(row))
			if r > 0.0 and Vector2(p.x - cx, p.y - cz).length() > r:
				continue
			if _solid_fn.is_valid() and not bool(_solid_fn.call(p)):
				continue
			out.append(Vector3(p.x, _ground_y(p), p.y))
	return out


## 车位序号 → 坐标。甲线停车场留下的截图工具（`vehicle_shot.gd`、
## `ui_layout_audit.gd`、`logi_v2_l20_shot.gd`）还在调这个入口；坐标仍然
## 只有 `lot_spots()` 一个真相源，这里只是按序号取值。
func slot_position(faction: String, index: int) -> Vector3:
	var spots := lot_spots(faction)
	if index < 0 or index >= spots.size():
		return Vector3.ZERO
	return spots[index]


## 第一个空着的车位；满了返回零向量。飞行器不走这里 —— 它落在机坪上。
## 判空走两条（甲线口径）：车管登记表 + 停车场实体每个位的物理盒。
## 登记表能挡住"刚刷出来、物理体还没进世界"的车，物理盒能挡住残骸。
func free_spot(faction: String) -> Vector3:
	var lot := ParkingLot.of(faction)
	var known := _registered_nodes()
	for p in lot_spots(faction):
		if _spot_taken(p):
			continue
		if lot != null:
			var idx := lot.slot_of(p)
			if idx >= 0 and _unregistered_at(lot, idx, known):
				continue
		return p
	return Vector3.ZERO


# ---------------------------------------------------------------- BUG.54 刷新点绑定

## BUG.54 ｜ 稳定条目 id：类别 / 阵营 / 车位序号三段，供断言逐字比对。
static func delivery_spot_id(kind: String, faction: String, index: int) -> String:
	return "%s:%s:%d" % [kind, faction, index]


## BUG.54 ｜ 绑定表：def_id → 该阵营全部刷新点条目（世界坐标、序号稳定）。
## 只读 lot_spots / 机坪节点，不另算一份坐标；阵营只作为同一张表的键。
func delivery_table(faction: String, def_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if def_id == "vehicle_jet" or is_flight(def_id):
		var pad := _best_pad(faction)
		if pad == null:
			return out
		var kind := DELIVERY_KIND_JET if def_id == "vehicle_jet" \
			else DELIVERY_KIND_PAD
		var p := pad.global_position + Vector3(0.0, HeliPad.PAD_THICK, 0.0)
		if def_id == "vehicle_jet" and JET_DELIVERY.has(faction):
			var off: Vector2 = (JET_DELIVERY[faction] as Dictionary)["offset"]
			p = pad.global_position + Vector3(off.x, 0.0, off.y)
		out.append({"id": delivery_spot_id(kind, faction, 0), "index": 0,
			"kind": kind, "pos": p})
		return out
	var spots := lot_spots(faction)
	for i in spots.size():
		out.append({"id": delivery_spot_id(DELIVERY_KIND_LOT, faction, i),
			"index": i, "kind": DELIVERY_KIND_LOT, "pos": spots[i]})
	return out


## BUG.54 ｜ 按购买点挑「最近且净空」的车位，返回全表序号（不是跳过后的序号）。
## 旧 free_spot 永远取第一个空位，购买点根本不参与选点 —— 摊位野外化后车
## 固定落在 55~80 m 外，且期望点被占时静默顺延、回执也不报落点。
func free_spot_near(faction: String, expected: Vector3) -> Dictionary:
	var lot := ParkingLot.of(faction)
	var known := _registered_nodes()
	var spots := lot_spots(faction)
	var order: Array[int] = []
	for i in spots.size():
		order.append(i)
	order.sort_custom(func(a, b):
		return _flat_dist(expected, spots[a]) < _flat_dist(expected, spots[b]))
	var first := true
	for i in order:
		var p: Vector3 = spots[i]
		if _spot_taken(p):
			first = false
			continue
		if lot != null:
			var idx := lot.slot_of(p)
			if idx >= 0 and _unregistered_at(lot, idx, known):
				first = false
				continue
		return {"pos": p, "index": i,
			"id": delivery_spot_id(DELIVERY_KIND_LOT, faction, i),
			"offset": _flat_dist(expected, p), "wrecks": [],
			"relocated": not first}
	return {"pos": Vector3.ZERO, "index": -1, "id": "", "offset": 0.0,
		"wrecks": [], "relocated": false}


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## 世界坐标 → 车位全表序号（旧固定顺序路径用它补齐可比对条目 id）。
func spot_index_of(faction: String, pos: Vector3) -> int:
	var spots := lot_spots(faction)
	for i in spots.size():
		if Vector2(spots[i].x - pos.x, spots[i].z - pos.z).length() < 0.01:
			return i
	return -1


# ---------------------------------------------------------------- BUG.54 刷新点绑定 END

## 车管登记表里还活着的节点。物理盒里的车只要在这张表里，就以登记表为准 ——
## 刚挪走的、刚拖去 `queue_free` 的，物理世界要等下一帧才反应过来。
func _registered_nodes() -> Array:
	var out: Array = []
	if _mgr == null:
		return out
	for v in _mgr.vehicles():
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
			out.append(v)
	return out


## 物理盒里有没有"没登记进车管表"的车（关卡手摆的、客户端镜像等）。
## 这类车登记表看不见，只有停车场的 Area3D 能挡住。
func _unregistered_at(lot: ParkingLot, index: int, known: Array) -> bool:
	for b in lot.bodies_at(index):
		if not known.has(b):
			return true
	return false


## 这一队的机坪停机点（没有自家的坪 / 坪上有人 都返回零向量）。
## 只认自家阵营的坪：`HeliPad.nearest()` 不看阵营，跨阵营取最近会把直升机
## 停在敌人家门口（提得出来、但位置是错的）。
func pad_spot(faction: String) -> Vector3:
	var best := _best_pad(faction)
	if best == null or best.occupied():
		return Vector3.ZERO
	var p := best.spawn_point()
	# Area3D 的 overlap 要等物理帧，连续提两架时登记表先把第二架挡住
	if _pad_taken(p):
		return Vector3.ZERO
	return p


## 拒单前诊断：按真实载具 / 残骸 / 装饰物 / 后勤设施 / 摊位分类，
## 让面板给出「移车」还是「拖走残骸」的可操作提示。
func _pad_block_reason(faction: String) -> String:
	var pad := _best_pad(faction)
	if pad == null:
		return "no_pad"
	var on := pad.blockers()
	if not on.is_empty():
		for v in on:
			if v.is_in_group("wreck") or ("destroyed" in v
					and bool(v.get("destroyed"))):
				return "pad_wreck"
		return "pad_vehicle"
	var at := Vector2(pad.global_position.x, pad.global_position.z)
	for n in get_tree().get_nodes_in_group("landmark") \
			+ get_tree().get_nodes_in_group("logi_site") \
			+ get_tree().get_nodes_in_group("logi_v2_site") \
			+ get_tree().get_nodes_in_group("shop_site") \
			+ get_tree().get_nodes_in_group("vehicle_shop_site"):
		if n is not Node3D or not (n as Node3D).visible:
			continue
		var p := (n as Node3D).global_position
		if at.distance_to(Vector2(p.x, p.z)) <= HeliPad.PAD_RADIUS:
			return "pad_obstructed"
	if not _ground_fn.is_valid():
		return "no_pad"
	return "pad_obstructed" if not pad.clearance_ok(_ground_fn, [], false) \
		else "no_pad"


func _pad_fail(def_id: String) -> Dictionary:
	var why := _pad_block_reason(_last_pick_faction)
	var out := _fail(def_id, why)
	out[META_NO_PAD_REASON] = why
	return out


## 自家阵营、离安全区圆心最近的机坪（选坪只留这一份，拖车退路复用）。
func _best_pad(faction: String) -> HeliPad:
	var best: HeliPad = null
	var bd := INF
	var c := _circle_of(faction)
	var at := Vector3(float(c.get("x", 0.0)), 0.0, float(c.get("z", 0.0)))
	for pad in HeliPad.pads():
		if pad == null or not is_instance_valid(pad) or pad.faction != faction:
			continue
		var d := pad.distance_to(at)
		if d < bd:
			bd = d
			best = pad
	return best


func _pad_taken(p: Vector3) -> bool:
	if _mgr == null:
		return false
	for v in _mgr.vehicles():
		if v == null or not is_instance_valid(v):
			continue
		if Vector2(v.global_position.x - p.x,
				v.global_position.z - p.z).length() < HeliPad.PAD_RADIUS:
			return true
	return false


func _spot_taken(p: Vector3) -> bool:
	if _mgr == null:
		return false
	for v in _mgr.vehicles():
		if v == null or not is_instance_valid(v):
			continue
		# 残骸也是实体占位：`VehicleDamage.destroy()` 只换组、刷灰，节点和
		# 碰撞体都留在原地。以前这里跳过 destroyed，新车就刷在残骸正上方 ——
		# 两层碰撞体把玩家挡在 INTERACT_RANGE 外，按 E 永远上不了车。
		# XZ 平面距离（y 不参与）—— 注意 `p` 是 Vector3，第二分量要取 `p.z`
		var d := Vector2(v.global_position.x - p.x, v.global_position.z - p.z).length()
		if d < LOT_MIN_GAP:
			return true
	return false


## 没有阵营 / 阵营没有安全区时，退到离这个坐标最近的那一圈。
func _circle_of(faction: String) -> Dictionary:
	var c := FactionDefs.safe_circle(faction)
	if not c.is_empty():
		return c
	return {}


func _ground_y(p: Vector2) -> float:
	if not _ground_fn.is_valid():
		return 0.0
	return float(_ground_fn.call(Vector3(p.x, 0.0, p.y))) + 0.2


# ---------------------------------------------------------------- 拖车让位

## 车位被残骸占满时的退路：找一个"只有残骸、没有活车"的位。
## 安全区里啃食者不拆残骸（`gnawer.gd`），不拖走的话炸满九个车位之后
## 车库会永久报"车位满了"，比叠车还卡。
func _wreck_spot(faction: String) -> Dictionary:
	if _mgr == null:
		return {}
	var spots := lot_spots(faction)
	for i in spots.size():
		var p: Vector3 = spots[i]
		var wrecks: Array = []
		var blocked := false
		for v in _mgr.vehicles():
			if v == null or not is_instance_valid(v):
				continue
			if Vector2(v.global_position.x - p.x,
					v.global_position.z - p.z).length() >= LOT_MIN_GAP:
				continue
			if not bool(v.destroyed):
				blocked = true
				break
			wrecks.append(v)
		if not blocked and not wrecks.is_empty():
			# BUG.54：换点必须带上全表序号，落点才能回读到绑定表条目。
			return {"pos": p, "wrecks": wrecks, "index": i}
	return {}


## 机坪被残骸占着时的退路：坪上全是残骸才给落点 + 待拖走的残骸。
func _wreck_pad(faction: String) -> Dictionary:
	var best := _best_pad(faction)
	if best == null:
		return {}
	var on: Array = best.parked()
	if on.is_empty():
		return {}
	for v in on:
		if not bool(v.get("destroyed")):
			return {}
	return {"pos": best.global_position + Vector3(0.0, HeliPad.PAD_THICK, 0.0),
		"wrecks": on}


## 提车落点：购买点参与选点，落点必须能回读到绑定表条目。
## 返回 `{pos, wrecks, spot_id, spot_index, expected, offset, relocated}`；
## 全被占时只允许"把残骸拖走腾位"这一种退路，且明确标 relocated（不静默兜底）。
func _pick_spot(faction: String, def_id: String,
		expected := Vector3.INF) -> Dictionary:
	var at := expected
	var trusted := at.is_finite()
	if trusted:
		var c0 := _circle_of(faction)
		var r0 := float(c0.get("r", 0.0))
		if r0 > 0.0 and Vector2(at.x - float(c0.get("x", 0.0)),
				at.z - float(c0.get("z", 0.0))).length() > r0:
			trusted = false
	if not trusted:
		# 购买者坐标不可信（自检替身在世界原点 / GM 跨图），退回安全区圆心
		# 并按旧固定顺序取位，既有车位与残骸回归不漂移。
		var c1 := _circle_of(faction)
		at = Vector3(float(c1.get("x", 0.0)), 0.0, float(c1.get("z", 0.0)))
	if def_id == "vehicle_jet":
		var jet := jet_delivery(faction)
		jet["spot_id"] = delivery_spot_id(DELIVERY_KIND_JET, faction, 0)
		jet["spot_index"] = 0
		jet["expected"] = at
		jet["offset"] = _flat_dist(at, jet.get("pos", Vector3.ZERO) as Vector3)
		return jet
	var air := is_flight(def_id)
	var pick: Dictionary = {}
	if air:
		var p := pad_spot(faction)
		if p != Vector3.ZERO:
			var pad := _best_pad(faction)
			# BUG.54：HeliPad.spawn_point() 被占时静默外挪 14 m。偏离坪心即
			# 判占用拒单，不再让直升机凭空出现在坪外且无任何提示。
			if pad != null and _flat_dist(p, pad.global_position) > 1.0:
				return {"pos": Vector3.ZERO, "wrecks": [], "reason": "pad_offset",
					"expected": at, "spot_id": "", "spot_index": -1,
					"offset": 0.0, "relocated": false}
			pick = {"pos": p, "wrecks": [],
				"spot_id": delivery_spot_id(DELIVERY_KIND_PAD, faction, 0),
				"spot_index": 0, "index": 0, "expected": at,
				"offset": _flat_dist(at, p), "relocated": false}
		else:
			pick = _wreck_pad(faction)
	else:
		if trusted:
			pick = free_spot_near(faction, at)
		else:
			var legacy := free_spot(faction)
			pick = {"pos": legacy, "wrecks": [], "relocated": false}
			if legacy != Vector3.ZERO:
				pick["index"] = spot_index_of(faction, legacy)
		if (pick.get("pos", Vector3.ZERO) as Vector3) == Vector3.ZERO:
			pick = _wreck_spot(faction)
	if pick.is_empty():
		return {"pos": Vector3.ZERO, "wrecks": [], "expected": at,
			"spot_id": "", "spot_index": -1, "offset": 0.0, "relocated": false}
	if not pick.has("spot_id"):
		var i := int(pick.get("index", 0))
		pick["spot_id"] = delivery_spot_id(
			DELIVERY_KIND_PAD if air else DELIVERY_KIND_LOT, faction, i)
		pick["spot_index"] = i
		pick["expected"] = at
		pick["offset"] = _flat_dist(at, pick.get("pos", Vector3.ZERO) as Vector3)
		if not pick.has("relocated"):
			pick["relocated"] = not (pick.get("wrecks", []) as Array).is_empty()
	return pick


## BUG.57 ｜ 固定翼交付：机型 → 落点 → 机头方向三段检查（机身盒 / 支持面 /
## 35 m 滑跑走廊）全部由权威侧一次裁决。失败不再折叠成「没有可用的机坪」，
## 而是回写具体原因码（见 reason_text），客户端只显示服务器回执文案。
func jet_delivery(faction: String) -> Dictionary:
	var pad := _best_pad(faction)
	if pad == null:
		return _jet_refusal("jet_no_pad", faction, "pad missing")
	if not JET_DELIVERY.has(faction):
		return _jet_refusal("jet_faction", faction, "no delivery entry")
	var config: Dictionary = JET_DELIVERY[faction]
	var offset: Vector2 = config["offset"]
	var preferred := float(config["heading"])
	var headings: Array[float] = [preferred]
	for h in JET_HEADING_FALLBACK:
		if not headings.has(h):
			headings.append(h)
	var def := VehicleDefs.get_def("vehicle_jet")
	var first_reason := ""
	for heading in headings:
		var r := _jet_candidate(pad, offset, heading, def)
		if r.has("pos"):
			if heading != preferred:
				print("[veh-shop][jet] 方向回退 faction=%s prefer=%.1f heading=%.1f pos=%s" % [
					faction, preferred, heading, str(r["pos"])])
			return {"pos": r["pos"], "heading": heading, "wrecks": []}
		if first_reason == "":
			first_reason = str(r.get("reason", "jet_runway"))
	return _jet_refusal(first_reason, faction, "headings=%d" % headings.size())


## 单个机头方向的候选检查。成功 {pos}，失败 {reason}；不生成任何实体。
func _jet_candidate(pad: Node3D, offset: Vector2, heading: float,
		def: Dictionary) -> Dictionary:
	var pos := _jet_ground(pad.global_position + Vector3(offset.x, 0.0, offset.y))
	if not pos.is_finite():
		return {"reason": "jet_ground"}
	if _spot_taken(pos):
		return {"reason": "jet_occupied"}
	var h := deg_to_rad(heading)
	var shape := BoxShape3D.new()
	shape.size = Vector3(float(def["width"]), float(def["height"]), float(def["length"]))
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = 1
	query.margin = 0.0
	var placed := false
	for rise in [0.0, 0.1, 0.2, 0.3, 0.4, 0.5]:
		var candidate := pos + Vector3.UP * float(rise)
		query.transform = Transform3D(Basis(Vector3.UP, h),
			candidate + Vector3.UP * float(def["height"]) * 0.5)
		if get_viewport().world_3d.direct_space_state.intersect_shape(query, 1).is_empty():
			pos = candidate
			placed = true
			break
	if not placed:
		return {"reason": "jet_shape"}
	# 运行时加载避免 Vehicle -> Shop -> Vehicle 的预载环；probe 不创建车身 / 视觉 / 存档实体。
	var jet := load("res://games/duckov/scripts/vehicle/vehicle_jet.gd") as GDScript
	var probe := JetSurfaceProbe.new()
	probe.def = def
	probe.world = get_viewport().world_3d
	var fwd := Vector3(sin(h), 0.0, cos(h))
	# 7 个重叠 24 m 检查段覆盖 35 m；方向回退时每候选仍固定最多约 420 条 ray。
	for along in [0, 6, 12, 18, 24, 30, 35]:
		probe.global_position = _jet_ground(pos + fwd * float(along))
		if not probe.global_position.is_finite() \
				or not bool(jet.call("_runway_clear", probe, fwd)):
			return {"reason": "jet_runway"}
	return {"pos": pos}


## 拒单回执：具体原因 + 一行服务器日志（取证链里能直接读出断在哪一层）。
func _jet_refusal(reason: String, faction: String, detail: String) -> Dictionary:
	print("[veh-shop][jet] 拒单 faction=%s reason=%s %s" % [faction, reason, detail])
	return {"pos": Vector3.ZERO, "reason": reason, "wrecks": []}


func _jet_ground(at: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at + Vector3.DOWN * 20.0)
	q.collision_mask = 1
	var hit := get_viewport().world_3d.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return Vector3.INF
	return Vector3(at.x, (hit["position"] as Vector3).y + 0.02, at.z)


class JetSurfaceProbe:
	extends RefCounted
	var def: Dictionary = {}
	var global_position := Vector3.ZERO
	var world: World3D = null
	func get_world_3d() -> World3D:
		return world
	func get_rid() -> RID:
		return RID()


## 旧场上已经叠好的那一对：残骸压在活车底下，玩家够不到交互半径。每次提车
## 顺手拖走，给已经卡住的存档一个自救出口。只管自家车位里的，野外的残骸
## 交给啃食者，别在提车时顺手删掉别人正在搜的战利品。
func _stacked_wrecks(faction: String) -> Array:
	var out: Array = []
	if _mgr == null:
		return out
	var spots := lot_spots(faction)
	var live: Array = []
	for v in _mgr.vehicles():
		if v != null and is_instance_valid(v) and not bool(v.destroyed):
			live.append(v)
	for w in _mgr.vehicles():
		if w == null or not is_instance_valid(w) or not bool(w.destroyed):
			continue
		var in_lot := false
		for p in spots:
			if Vector2(w.global_position.x - p.x,
					w.global_position.z - p.z).length() < LOT_MIN_GAP:
				in_lot = true
				break
		if not in_lot:
			continue
		for l in live:
			if Vector2(w.global_position.x - l.global_position.x,
					w.global_position.z - l.global_position.z).length() < LOT_MIN_GAP:
				out.append(w)
				break
	return out


## 拖车：先把残骸回收点里没摸走的东西摊到地上，再把节点从 manager / 场景里
## 请走。`queue_free` 要等帧末，先把碰撞关掉、挪到地下，免得和新车重叠一帧
## 又把新车顶高；直接删还会吞掉战利品、在 `_vehicles` 里留失效引用。
func _tow_away(wrecks: Array) -> void:
	if _mgr == null or wrecks.is_empty():
		return
	for w in wrecks:
		if w == null or not is_instance_valid(w):
			continue
		var n := w as Node3D
		if n == null:
			continue
		var salvage := n.get_node_or_null("Salvage")
		if salvage != null and salvage.has_method("salvage_contents"):
			var inv: Inventory = salvage.call("salvage_contents")
			if inv != null:
				var at := n.global_position
				for i in inv.cells.size():
					var st := inv.get_stack(i)
					if st == null or st.is_empty() or st.data == null:
						continue
					var drop := ItemStack.new(st.data, st.count)
					drop.durability = st.durability
					drop.durability_loss = st.durability_loss
					WorldItem.spawn(drop, at + Vector3(
						randf_range(-0.7, 0.7), 0.35, randf_range(-0.7, 0.7)))
		if n is CollisionObject3D:
			var co := n as CollisionObject3D
			co.collision_layer = 0
			co.collision_mask = 0
		n.global_position = n.global_position + Vector3(0.0, -50.0, 0.0)
		_mgr.despawn_vehicle(w)


# ---------------------------------------------------------------- 提车

## 提一台车。返回 `{ok, bought, price, def_id, pos, reason}` —— 前三个键沿用
## 商店 `buy()` 的形状，所以 NET-13 的回执和面板文案不用为它单独分支。
## C1 ｜ 结算只有一条：`buy()` 与 `buy_from_shop()` 都落到 `_settle()`，
## 价格统一由 `price_for()` 向 900001 货架取真源；签名保持兼容，不大改。
func buy(def_id: String, who: Node, price_override: int = 0) -> Dictionary:
	return _settle(def_id, who, price_override)


## 从商店货架提车：只认货架车商；价格仍由 `_settle()` 向货架取真源，
## 客户端报的价不参与结算。货架没列这一款时交给服务价目表兜底，
## 免得新档位上线到补货架之间的窗口期买不了车。
func buy_from_shop(shop: ShopData, def_id: String, who: Node,
		expect_sig := "") -> Dictionary:
	var ssvc := ShopService.of(get_tree())
	if expect_sig != "" and (ssvc == null
			or expect_sig != ssvc._server_catalog_sig):
		return _fail(def_id, "catalog_stale")
	if shop == null or not shop.is_vehicle_shop():
		return _fail(def_id, "not_selling")
	if shop.vehicle_entry_for(def_id) == null and price_of(def_id) <= 0:
		return _fail(def_id, "not_selling")
	return _settle(def_id, who, 0)


## C1 ｜ 唯一的结算路径：扣钱 → 出车 → 账本 → 归属 → 落盘，两个入口共用。
## 失败一律整单中止：不扣钱、不刷车（和 `ShopService.buy` 同一条原则）。
func _settle(def_id: String, who: Node, hint_price: int) -> Dictionary:
	if _mgr == null:
		return _fail(def_id, "no_manager")
	if who == null:
		return _fail(def_id, "no_buyer")
	var price := price_for(def_id)
	if price <= 0:
		return _fail(def_id, "not_selling")
	# 老签名留着的 `price_override` 只接受"和真源一致"的价，堵住低价提车。
	if hint_price > 0 and hint_price != price:
		return _fail(def_id, "bad_price")
	var inv := _inv_of(who)
	if inv == null:
		return _fail(def_id, "no_inventory")
	var faction := _team_of(who)
	_last_pick_faction = faction
	if _circle_of(faction).is_empty():
		return _fail(def_id, "no_lot")
	# BUG.54 ｜ 购买点（服务器替身所在位置，玩家按 E 时必在摊位交互半径内）
	# 作为「期望刷新点」参与权威解析；旧实现完全不传，落点永远是车位 #0。
	var buyer := who as Node3D
	var at := Vector3.ZERO if buyer == null else buyer.global_position
	var pick := _pick_spot(faction, def_id, at)
	var pos: Vector3 = pick.get("pos", Vector3.ZERO) as Vector3
	if pos == Vector3.ZERO:
		# BUG.54：机坪外挪属于「净空失败」，必须回写可读原因，不静默兜底。
		if str(pick.get("reason", "")) == "pad_offset":
			return _fail(def_id, "pad_offset")
		# BUG.57：固定翼把「为什么不能用」从权威侧回写，客户端不再只看到
		# 一句笼统的「这里没有可用的机坪」。直升机 / 车位口径保持原样。
		if def_id == "vehicle_jet" and pick.has("reason"):
			var why := str(pick["reason"])
			var out := _fail(def_id, why)
			out[META_NO_PAD_REASON] = why
			return out
		return _pad_fail(def_id) if is_flight(def_id) else _fail(def_id, "lot_full")
	if inv.money < price:
		return _fail(def_id, "no_money")
	inv.money -= price
	# BUG.40：客户端提交的目录签名在结算前已校验；这里只在成交后记录本局
	# 目录版本，便于日志直接看出这次交易依据的是哪一份商品表。
	var shop_svc := ShopService.of(get_tree())
	var catalog_sig := "" if shop_svc == null else shop_svc._server_catalog_sig
	# 成交后才清障：把本次要让位的残骸、以及旧场上压着活车的残骸拖走。
	# 新车落下去时脚下是干净的，不会再和残骸叠成两层碰撞体。
	var tow: Array = (pick.get("wrecks", []) as Array).duplicate()
	for w in _stacked_wrecks(faction):
		if not tow.has(w):
			tow.append(w)
	_tow_away(tow)
	# `_mgr` 是 Node：`spawn()` 的返回按 Node 接，别让推断器去猜 Variant
	var v: Node = _mgr.spawn_named(def_id, pos, float(pick.get("heading", 180.0)),
		"ShopVeh_%s_%d" % [faction, _spawn_seq])
	if v == null:
		inv.money += price
		return _fail(def_id, "spawn_failed")
	_spawn_seq += 1
	mark_owner(v, faction)
	v.set_meta(META_BUY_PRICE, price)
	stock_new_vehicle(v)
	_last_bought_name = str(v.name)
	var rows: Dictionary = _ledger.get(faction, {}) as Dictionary
	rows[def_id] = int(rows.get(def_id, 0)) + 1
	_ledger[faction] = rows
	inv.changed.emit()
	TutorialBus.fire("vehicle_buy", {"def": def_id, "price": price})
	_save()
	# BUG.54 ｜ 成交回执带齐「商品 → 刷新点条目 → 实际坐标 → 期望点 → 偏移」，
	# 客户端据此显示落点，取证链逐笔可复核；名册 RPC 已带 global_position，
	# 双端可见位置走既有通道，不新增 RPC（C3）。
	var spot_id := str(pick.get("spot_id", ""))
	var offset_m := float(pick.get("offset", 0.0))
	var relocated := bool(pick.get("relocated", false))
	var deliver_fmt := "[veh-shop][deliver] frame=%d faction=%s def=%s spot=%s index=%d " \
		+ "pos=(%.1f,%.1f,%.1f) expected=(%.1f,%.1f) offset=%.1fm relocated=%s"
	print(deliver_fmt % [
		Engine.get_process_frames(), faction, def_id, spot_id,
		int(pick.get("spot_index", -1)), pos.x, pos.y, pos.z,
		at.x, at.z, offset_m, str(relocated)])
	var msg := "提走%s，花了 %d" % [VehicleDefs.def_name(def_id), price]
	if spot_id != "":
		msg += "｜刷新点 %s：(%.0f, %.0f)，距提车位约 %.0f m%s" % [
			spot_id, pos.x, pos.z, offset_m,
			"（首选点被占，已改停）" if relocated else ""]
	return {"ok": true, "bought": 1, "price": price, "def_id": def_id,
		"pos": pos, "reason": "", "catalog_sig": catalog_sig,
		"spot_id": spot_id, "spot_index": int(pick.get("spot_index", -1)),
		"expected": at, "offset_m": offset_m, "relocated": relocated,
		"message": msg}


func _fail(def_id: String, reason: String) -> Dictionary:
	return {"ok": false, "bought": 0, "price": 0, "def_id": def_id,
		"pos": Vector3.ZERO, "reason": reason,
		"message": reason_text(reason) if reason != "catalog_stale" \
			else ShopService.reason_text("catalog_stale")}


## C3 ｜ 折价卖出一台本队车。返款 = 当初购买价 × LogiVehicleBridge.SALVAGE_RATIO；
## 无归属（GM / 关卡摆的）、残骸、不是本队的人一律整单拒收。
## `who` 可省：省了就按归属阵营去场上找玩家钱包。
func sell(v: Node, who: Node = null) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return _fail("", "not_registered")
	var def_id := str(v.get("def_id"))
	if _mgr == null or not bool(_mgr.vehicles().has(v)):
		return _fail(def_id, "not_registered")
	var owner := str(v.get_meta(META_OWNER, ""))
	if owner == "":
		return _fail(def_id, "no_owner")
	if bool(v.get("destroyed")):
		return _fail(def_id, "wreck")
	var payer := who if who != null else _payer_of(owner)
	if payer == null:
		return _fail(def_id, "no_buyer")
	var pf := FactionDefs.faction_of(payer)
	if pf != "" and pf != owner:
		return _fail(def_id, "not_yours")
	var inv := _inv_of(payer)
	if inv == null:
		return _fail(def_id, "no_inventory")
	var bought := int(v.get_meta(META_BUY_PRICE, price_for(def_id)))
	var refund := int(floor(float(bought) * LogiVehicleBridge.SALVAGE_RATIO))
	if not bool(_mgr.despawn_vehicle(v)):
		return _fail(def_id, "not_registered")
	inv.money += refund
	var rows: Dictionary = _ledger.get(owner, {}) as Dictionary
	var left := maxi(int(rows.get(def_id, 0)) - 1, 0)
	if left > 0:
		rows[def_id] = left
	else:
		rows.erase(def_id)
	if rows.is_empty():
		_ledger.erase(owner)
	else:
		_ledger[owner] = rows
	inv.changed.emit()
	_save()
	return {"ok": true, "sold": 1, "price": refund, "def_id": def_id,
		"reason": ""}


## 没传付款人时：按归属阵营在场上找玩家钱包（真实主场景 player 在 "player" 组）。
func _payer_of(faction: String) -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("player"):
		if n != null and is_instance_valid(n) \
				and (faction == "" or FactionDefs.faction_of(n) == faction):
			return n
	return null


## 拒单原因 → 人话（面板和 HUD 共用一套文案）。
static func reason_text(why: String) -> String:
	match why:
		"no_money":
			return "钱不够"
		"lot_full":
			return "车位满了"
		"no_pad":
			return "这里没有可用的机坪"
		"pad_vehicle":
			return "机坪被占着：先把坪上的载具移走"
		"pad_wreck":
			return "机坪被占着：先把坪上的残骸拖走（或再次购买自动拖走）"
		"pad_obstructed":
			return "机坪有杂物：请清理装饰物、摊位或后勤设施"
		# BUG.54 ｜ 坪心被占时旧逻辑会静默外挪 14 m，玩家看到「刷新点错位」。
		"pad_offset":
			return "机坪停机点被占：先把坪上的载具移走（不再挪到坪外交车）"
		# BUG.57 ｜ 固定翼专属原因字典：区分「真没有机坪」与「有机坪被判不可用」。
		"jet_no_pad":
			return "本队没有机坪，喷气机无法交付"
		"jet_faction":
			return "机坪归属与你的阵营不符"
		"jet_ground":
			return "喷气机落点没有实地支持"
		"jet_occupied":
			return "喷气机落点被载具占着：先移走"
		"jet_shape":
			return "机坪净空不足：放不下喷气机机身"
		"jet_runway":
			return "喷气机滑跑跑道被挡：清理机头前方 35 m 的障碍"
		"no_lot":
			return "这里没有你的车位"
		"not_selling":
			return "这一档不出售"
		"bad_price":
			return "价格对不上货架"
		"no_owner", "not_registered":
			return "这台车不是车库卖出的"
		"wreck":
			return "残骸不能折价卖出"
		"not_yours":
			return "只能卖本队的车"
		"no_manager", "spawn_failed":
			return "提车失败（世界没准备好）"
		"no_inventory", "no_buyer":
			return "找不到付款的人"
	return why


func _team_of(who: Node) -> String:
	var f := FactionDefs.faction_of(who)
	if f != "" and FactionDefs.has_safe(f):
		return f
	# 没有阵营的人（GM / 自检替身）：交给离他最近的那一圈安全区
	var from := who as Node3D
	return nearest_safe(Vector3.ZERO if from == null else from.global_position)


## 离这个坐标最近的、有安全区的阵营（没有就空串）。
static func nearest_safe(pos: Vector3) -> String:
	var best := ""
	var bd := INF
	for f2 in FactionDefs.factions():
		if f2 == FactionDefs.RUST or not FactionDefs.has_safe(f2):
			continue
		var c := FactionDefs.safe_circle(f2)
		var d := Vector2(float(c.get("x", 0.0)) - pos.x,
			float(c.get("z", 0.0)) - pos.z).length()
		if d < bd:
			bd = d
			best = f2
	return best


func _inv_of(who: Node) -> InventoryComponent:
	if who == null:
		return null
	if who.has_method("get_inventory"):
		# 显式写成 InventoryComponent：`who.call()` 的返回值是 Variant，
		# 让推断器自己猜会撞上"Variant 推断"这条当作错误的警告。
		var got := who.call("get_inventory") as InventoryComponent
		if got != null:
			return got
	return who.get_node_or_null("InventoryComponent") as InventoryComponent


# ---------------------------------------------------------------- 存档（C2 · 第二版）

## 账本导出：`{faction: {def_id: 台数}}`。存档 / 自检都从这里拿。
## 读回过坏档时内层可能不是 Dictionary，这里也一并兜住，不让快照把进程带崩。
func snapshot() -> Dictionary:
	var out := {}
	for f in _ledger:
		var rows: Variant = _ledger[f]
		out[f] = (rows as Dictionary).duplicate() if rows is Dictionary else {}
	return out


## 存档交进来的账。`save_enabled` 为真时 `setup()` 会顺手把车刷出来。
func apply_snapshot(data: Dictionary) -> void:
	_pending = data.duplicate(true)
	_ledger = _pending.duplicate(true)


## 把存档里的账变成场上的车：优先按逐台购买记录恢复（带归属 / 购买价 meta），
## 老格式（只有账本）退回按台数恢复。恢复不扣钱 —— 钱在买车那局已经扣过了。
func restore() -> int:
	var n := 0
	if not _pending_owners.is_empty():
		for rec in _pending_owners:
			if not (rec is Dictionary):
				continue
			var d := rec as Dictionary
			var f := str(d.get("faction", ""))
			var did := str(d.get("def_id", ""))
			if f != "" and did != "":
				n += _restore_one(f, did, int(d.get("price", 0)))
	else:
		for faction in _pending:
			var rows: Variant = _pending[faction]
			if not (rows is Dictionary):
				continue
			for def_id in (rows as Dictionary):
				for _i in maxi(int((rows as Dictionary)[def_id]), 0):
					n += _restore_one(str(faction), str(def_id), 0)
	_pending = {}
	_pending_owners = []
	return n


func _restore_one(faction: String, def_id: String, paid: int) -> int:
	if _mgr == null:
		return 0
	var pick := _pick_spot(faction, def_id)
	var pos: Vector3 = pick.get("pos", Vector3.ZERO) as Vector3
	if pos == Vector3.ZERO:
		return 0
	_tow_away(pick.get("wrecks", []) as Array)
	var v: Node = _mgr.spawn_named(def_id, pos, float(pick.get("heading", 180.0)),
		"ShopVeh_%s_%d" % [faction, _spawn_seq])
	if v == null:
		return 0
	_spawn_seq += 1
	mark_owner(v, faction)
	v.set_meta(META_BUY_PRICE, paid if paid > 0 else price_for(def_id))
	stock_new_vehicle(v)
	return 1


## 买 / 卖后整账落盘。`owners` 是逐台的购买记录 + 归属，账本是它的聚合；
## 读回时归属 meta 和当初的购买价都写回，卖车仍按购买价折价。
func _save() -> void:
	if not save_enabled:
		return
	var owners: Array = []
	if _mgr != null:
		for v in _mgr.vehicles():
			if v == null or not is_instance_valid(v):
				continue
			var faction := str(v.get_meta(META_OWNER, ""))
			if faction == "":
				continue
			var did := str(v.get("def_id"))
			owners.append({"faction": faction, "def_id": did,
				"price": int(v.get_meta(META_BUY_PRICE, price_for(did)))})
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("[veh-shop] 无法写入 %s" % SAVE_PATH)
		return
	f.store_string(JSON.stringify({
		"scene": _scene_key(get_tree()),
		"owner_meta": META_OWNER,
		"ledger": snapshot(),
		"owners": owners,
		"seq": _spawn_seq,
	}, "\t"))
	f.close()


## 读回：只认同一场景写的档（各自检场景、真实主场景互不污染），
## 且 meta 键名要对得上，免得旧版本存档把车刷成无归属。
## 存档损坏 / 缺字段 / 字段类型不对一律优雅降级：当没有存档，绝不写坏 `_pending`。
func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var fr := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if fr == null:
		return
	var text := fr.get_as_text()
	fr.close()
	# 用实例 parse() 而不是全局 parse_string()：后者会把坏 JSON 打成 ERROR
	# 日志，自检故意造坏档时不该污染 stderr。
	var json := JSON.new()
	if json.parse(text) != OK:
		return
	var parsed: Variant = json.data
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	if str(d.get("scene", "")) != _scene_key(get_tree()) \
			or str(d.get("owner_meta", "")) != META_OWNER:
		return
	var ledger: Variant = d.get("ledger", {})
	var owners: Variant = d.get("owners", [])
	if not (ledger is Dictionary) or not (owners is Array):
		print("[veh-shop] 存档字段类型不对，忽略本次读回")
		return
	# 逐层过滤：账本内层、逐台记录都必须是 Dictionary，坏项直接丢掉。
	var clean: Dictionary = {}
	for f in (ledger as Dictionary):
		var rows: Variant = (ledger as Dictionary)[f]
		if rows is Dictionary:
			clean[f] = (rows as Dictionary).duplicate(true)
	apply_snapshot(clean)
	_pending_owners = []
	for rec in (owners as Array):
		if rec is Dictionary:
			_pending_owners.append((rec as Dictionary).duplicate(true))
	_spawn_seq = maxi(int(d.get("seq", 0)), 0)


## 自检 / 换档用：显式读回当前场景写的档并把车刷回来（真实主场景由 setup 自动做）。
func load_save() -> int:
	_load()
	if _pending.is_empty() and _pending_owners.is_empty():
		return 0
	return restore()


static func _scene_key(tree: SceneTree) -> String:
	if tree == null:
		return ""
	var cs := tree.current_scene
	if cs != null and cs.scene_file_path != "":
		return cs.scene_file_path
	var root := tree.root
	return "" if root == null or root.get_child_count() == 0 \
		else str(root.get_child(0).name)


## 自检 / 换档用：把本次存档清掉，免得下一局读到旧账。
static func clear_save() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
