extends Node3D
## 载具商人专项（车库线）：价目表 / 提车扣款交付 / 拒绝分支 / 车位满让位 /
## 车库面板默认页 / 联机同步包补车。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/vehicle_shop_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const MOTO := "vehicle_moto"
const SEDAN := "vehicle_sedan"
const PICKUP := "vehicle_pickup"

var _game: Node = null
var _player: Player = null
var _inv: InventoryComponent = null
var _mgr: VehicleManager = null
var _svc: VehicleShopService = null
var _ally: ShopMerchant = null
var _enemy: ShopMerchant = null
## 商店表里的「载具商人」（path 900001），和老车库是两套摆点
var _shelf: ShopMerchant = null
var _asserts := 0
var _fails := 0


func _ready() -> void:
	_game = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_game)
	# 车商摊位 / 车库服务由 `main.gd` 的 `_post_start()`（`_process` 第 3 帧）才摆出来；
	# headless 冷启动主场景 ready 可能十几秒，固定 3 秒墙钟会把"还没摆好"误判成
	# 功能缺失。改成轮询等到齐，上限 60 s；失败计数只在最终判定处加一次。
	var waited := 0.0
	while waited < 60.0 and not _gather():
		await _sec(0.5)
		waited += 0.5
	if not _gather():
		_fails += 1
		get_tree().quit(1)
		return
	_phase_table()
	await _phase_buy()
	await _phase_no_money()
	await _phase_lot_full()
	await _phase_ui()
	await _phase_net_spawn()
	_mgr.despawn_all()
	print("[vehicle-shop-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	print("[vehicle-shop] %s  断言=%d  失败项=%d" % [
		"全部通过" if _fails == 0 else "有失败项", _asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_mgr = _game.get_node_or_null("VehicleManager") as VehicleManager
	_svc = VehicleShopService.of(get_tree())
	if _player != null:
		_inv = _player.get_inventory()
	for n in get_tree().get_nodes_in_group("vehicle_shop_site"):
		var m := n as ShopMerchant
		if m == null:
			continue
		if str(m.name).begins_with("VehicleShop_ally"):
			_ally = m
		elif str(m.name).begins_with("VehicleShop_enemy"):
			_enemy = m
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and m.faction == FactionDefs.ALLY \
				and m.shop() != null and m.shop().is_vehicle_shop():
			_shelf = m
			break
	print("[vehicle-shop-smoke] 捞到：玩家=%s 背包=%s 车管=%s 服务=%s 蓝=%s 橙=%s 货架=%s" % [
		str(_player != null), str(_inv != null), str(_mgr != null),
		str(_svc != null), str(_ally != null), str(_enemy != null),
		str(_shelf != null)])
	if _player == null or _inv == null or _mgr == null or _svc == null \
			or _ally == null or _enemy == null or _shelf == null:
		return false
	return true


func _phase_table() -> void:
	print("[vehicle-shop-smoke] --- ① 价目表 / 车位 ---")
	_check("价目表覆盖十档", VehicleShopService.catalog().size() == 10,
		"实际 %d" % VehicleShopService.catalog().size())
	_check("摩托 6000", VehicleShopService.price_of(MOTO) == 6000,
		str(VehicleShopService.price_of(MOTO)))
	_check("轿车 18000", VehicleShopService.price_of(SEDAN) == 18000, "")
	_check("直升机算飞行器", VehicleShopService.is_flight("vehicle_heli_transport"), "")
	_check("轿车不算飞行器", not VehicleShopService.is_flight(SEDAN), "")
	_check("蓝队车位 3x3", _svc.lot_spots(FactionDefs.ALLY).size() == 9,
		"实际 %d" % _svc.lot_spots(FactionDefs.ALLY).size())
	_check("橙队车位 3x3", _svc.lot_spots(FactionDefs.ENEMY).size() == 9, "")
	var da := _ally.global_position.distance_to(_enemy.global_position)
	_check("两方车库相距 >100 m", da > 100.0, "%.1f m" % da)
	_check("启动时没有免费车", _mgr.vehicles().size() == 0,
		"实际 %d" % _mgr.vehicles().size())


func _phase_buy() -> void:
	print("[vehicle-shop-smoke] --- ② 买入 / 扣款 / 交付 ---")
	await _near(_ally)
	_inv.money = 1000000
	var before_money := _inv.money
	var before_n := _mgr.vehicles().size()
	var res := _svc.buy(SEDAN, _player)
	_check("买入轿车成功", bool(res.get("ok", false)), str(res))
	if not bool(res.get("ok", false)):
		return
	_check("成交价 18000", int(res.get("price", 0)) == 18000,
		"%d" % int(res.get("price", 0)))
	_check("扣款一次", _inv.money == before_money - 18000,
		"%d → %d" % [before_money, _inv.money])
	_check("多一辆车", _mgr.vehicles().size() == before_n + 1,
		"%d → %d" % [before_n, _mgr.vehicles().size()])
	var v := _last_vehicle()
	var want := res.get("pos", Vector3.ZERO) as Vector3
	_check("车型是轿车", v != null and v.def_id == SEDAN,
		"-" if v == null else v.def_id)
	_check("落在车位上", v != null and v.global_position.distance_to(want) < 1.5,
		"-" if v == null else "%.2f m" % v.global_position.distance_to(want))
	_check("写了归属", v != null
		and str(v.get_meta(VehicleShopService.META_OWNER, "")) == FactionDefs.ALLY,
		"-" if v == null else str(v.get_meta(VehicleShopService.META_OWNER, "")))
	_check("满油", v != null and v.fuel > 0.0,
		"-" if v == null else "%.0f" % v.fuel)


func _phase_no_money() -> void:
	print("[vehicle-shop-smoke] --- ③ 钱不够 ---")
	await _near(_ally)
	_inv.money = VehicleShopService.price_of(MOTO) - 1
	var n0 := _mgr.vehicles().size()
	var res := _svc.buy(MOTO, _player)
	_check("钱不够拒绝", not bool(res.get("ok", false))
		and str(res.get("reason", "")) == "no_money", str(res))
	_check("钱不够无副作用", _inv.money == VehicleShopService.price_of(MOTO) - 1
		and _mgr.vehicles().size() == n0,
		"钱=%d 车=%d" % [_inv.money, _mgr.vehicles().size()])
	_inv.money = 1000000


func _phase_lot_full() -> void:
	print("[vehicle-shop-smoke] --- ④ 车位满 / 让位 ---")
	await _near(_ally)
	# 已有 1 辆轿车占位，补到 3x3 = 9 辆。
	while _mgr.vehicles().size() < 9:
		var res := _svc.buy(MOTO, _player)
		if not bool(res.get("ok", false)):
			_check("补满车位第 %d 辆" % (_mgr.vehicles().size() + 1), false, str(res))
			return
	_check("场上正好 9 辆", _mgr.vehicles().size() == 9,
		"实际 %d" % _mgr.vehicles().size())
	var m0 := _inv.money
	var res7 := _svc.buy(MOTO, _player)
	_check("第 10 辆被车位拒绝", not bool(res7.get("ok", false))
		and str(res7.get("reason", "")) == "lot_full", str(res7))
	_check("车位满不扣钱", _inv.money == m0 and _mgr.vehicles().size() == 9,
		"钱=%d 车=%d" % [_inv.money, _mgr.vehicles().size()])
	# 把第一辆挪到地图外，空出一个车位再买。
	if not _mgr.vehicles().is_empty():
		var v := _mgr.vehicles()[0]
		v.global_position = Vector3(0.0, 5.0, 0.0)
		await get_tree().physics_frame
		await get_tree().physics_frame
	var again := _svc.buy(MOTO, _player)
	_check("让出车位后可再买", bool(again.get("ok", false)), str(again))


func _phase_ui() -> void:
	print("[vehicle-shop-smoke] --- ⑤ 车库面板默认页 ---")
	await _near(_ally)
	Input.action_press("interact")
	await get_tree().process_frame
	await get_tree().process_frame
	Input.action_release("interact")
	await get_tree().process_frame
	_check("按 E 打开车库面板", TraderPanel.is_open, "")
	if TraderPanel.current != null:
		_check("默认落在车库页",
			TraderPanel.current.current_tab() == TraderPanel.TAB_VEHICLE,
			"tab=%d" % TraderPanel.current.current_tab())
		_check("标题是车库", TraderPanel.current.title_text().contains("车库"),
			TraderPanel.current.title_text())
		TraderPanel.current.close()
	# 商店表里的「载具商人」：不是无 path 的老车库，也必须默认落在车库页，
	# 并把货架上的十款全列出来（用户报的“这一轮没货”就在这条线上）。
	await _near(_shelf)
	Input.action_press("interact")
	await get_tree().process_frame
	await get_tree().process_frame
	Input.action_release("interact")
	await get_tree().process_frame
	_check("按 E 打开载具商人面板", TraderPanel.is_open, "")
	if TraderPanel.current != null:
		_check("货架载具商人默认落在车库页",
			TraderPanel.current.current_tab() == TraderPanel.TAB_VEHICLE,
			"tab=%d" % TraderPanel.current.current_tab())
		_check("标题认到载具商人",
			TraderPanel.current.title_text().contains("载具商人"),
			TraderPanel.current.title_text())
		_check("载具商人列出十款", TraderPanel.current.vehicle_offer_count() == 10,
			"实际 %d" % TraderPanel.current.vehicle_offer_count())
		TraderPanel.current.close()


func _phase_net_spawn() -> void:
	print("[vehicle-shop-smoke] --- ⑥ 同步包补出新车 ---")
	var ns := NetService.of(get_tree())
	if ns == null:
		_check("有 NetService", false, "")
		return
	_mgr.despawn_all()
	await get_tree().physics_frame
	var at := _svc.free_spot(FactionDefs.ALLY)
	# 现行位姿包：名字 / 位置 / 朝向 / 速度 / 座位 / 高度 / 阶段 / 档位 /
	# 旋翼角 / spool / 座位序号。BUG.23 后序号在最后一位。
	var payload: Array = [["ShopVeh_ally_net", at, deg_to_rad(180.0), 0.0, [],
		-1.0, "", PICKUP, -1.0, -1.0, 4]]
	ns._cli_vehicles(payload)
	await get_tree().physics_frame
	var v := _find_vehicle("ShopVeh_ally_net")
	_check("同步包能补出新车", v != null and v.def_id == PICKUP,
		"-" if v == null else v.def_id)
	_check("补出的车是满油", v != null and v.fuel > 0.0,
		"-" if v == null else "%.0f" % v.fuel)
	_check("镜像记录位姿包里的座位序号", v != null and v.net_seat_seq == 4,
		"-" if v == null else str(v.net_seat_seq))


# ---------------------------------------------------------------- 小工具

func _near(m: ShopMerchant) -> void:
	# 从摊子背面（−X/−Z）接近：车库的车位铺在摊子 +X/+Z 一侧，
	# 传送到摊前 +2 会正好踩进 0 号车位的碰撞体里，被物理弹飞。
	GmPanel.teleport_to(_player, Vector2(m.global_position.x - 2.0,
		m.global_position.z - 2.0))
	await _sec(0.6)


func _last_vehicle() -> Vehicle:
	var vs := _mgr.vehicles()
	return null if vs.is_empty() else vs[vs.size() - 1]


func _find_vehicle(node_name: String) -> Vehicle:
	for v in _mgr.vehicles():
		if v != null and str(v.name) == node_name:
			return v
	return null


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
