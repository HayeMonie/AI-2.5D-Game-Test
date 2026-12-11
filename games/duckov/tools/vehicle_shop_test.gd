extends Node3D
## VEH.4 ｜ 载具商人 / 车库自检。
##   * 价目表覆盖八档、车位网格 3×3
##   * 提车落账：扣金币、场上多一台、写归属
##   * 车位递进（第二台不压第一台）、飞行器走机坪、车位满拒单
##   * 钱不够整单中止（不扣钱也不刷车）
##   * 队伍资产：同阵营能开、敌对阵营上不去、无归属的车照旧谁都能开
##   * 存档接口：`snapshot()` / `apply_snapshot()` 往返
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_shop_test.tscn

const VEH_SCENE := "res://games/duckov/scenes/vehicle.tscn"

var _mgr: VehicleManager = null
var _svc: VehicleShopService = null
var _ally: Node3D = null
var _enemy: Node3D = null
var _anon: Node3D = null
var _inv: InventoryComponent = null
var _n := 0
var _bad := 0


## 替身买主：有 `faction` 属性（`FactionDefs.faction_of` 认这个）和一个钱包。
class Buyer extends Node3D:
	var faction := ""


func _ready() -> void:
	_build_world()
	_prices()
	_lots()
	_parking()
	_buy_flow()
	_gate()
	_shop_shelf()
	_save_api()
	_sell_flow()
	_c4_gate()
	_wreck_lot()
	_panel()
	VehicleShopService.clear_save()
	print("[veh-shop] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(1 if _bad > 0 else 0)


func _build_world() -> void:
	# 每次自检从干净档开始：别的自检 / 上一局留下的 user:// 账不能带进来。
	VehicleShopService.clear_save()
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4000.0, 2.0, 4000.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(220.0, -1.0, -620.0)
	body.collision_layer = 1
	add_child(body)
	_mgr = VehicleManager.new()
	_mgr.name = "VehicleManager"
	add_child(_mgr)
	_svc = VehicleShopService.new()
	_svc.name = "VehicleShopService"
	add_child(_svc)
	_svc.setup(_mgr, Callable(self, "_ground"), Callable(self, "_solid"))
	_ally = _buyer("ally")
	_enemy = _buyer("enemy")
	_anon = _buyer("")
	# 蓝队安全区里摆一块机坪：飞行器只能落在坪上
	HeliPad.place(self, "ally", 220.0, -620.0)
	# 停车场实体：车位坐标仍以车库服务的 lot_spots() 为唯一真相源
	ParkingLot.place(self, "ally", _svc.lot_spots("ally"))


func _buyer(team: String) -> Node3D:
	var b := Buyer.new()
	b.faction = team
	add_child(b)
	FactionDefs.assign(b, team)
	var inv := InventoryComponent.new()
	inv.name = "InventoryComponent"
	b.add_child(inv)
	if team == "ally":
		_inv = inv
		_inv.link_wallet(0)
		_inv.money = 800000
	return b


func _ground(_p: Vector3) -> float:
	return 0.0


func _solid(_p: Vector2) -> bool:
	return true


func _prices() -> void:
	_check("价目表覆盖十档", VehicleShopService.catalog().size() == 10)
	_check("摩托 6000", VehicleShopService.price_of("vehicle_moto") == 6000)
	_check("不存在的档位不卖", VehicleShopService.price_of("vehicle_xxx") == 0)
	_check("直升机算飞行器", VehicleShopService.is_flight("vehicle_heli_transport"))
	_check("轿车不算飞行器", not VehicleShopService.is_flight("vehicle_sedan"))


func _lots() -> void:
	var spots := _svc.lot_spots("ally")
	_check("蓝队 9 个车位", spots.size() == 9)
	_check("车位都在安全区里", _all_in_circle(spots))
	var first := _svc.free_spot("ally")
	_check("空场拿到第一个车位", first != Vector3.ZERO)


func _buy_flow() -> void:
	var before := _inv.money
	var res := _svc.buy("vehicle_sedan", _ally)
	_check("提轿车成功", bool(res.get("ok", false)))
	_check("扣掉 18000", _inv.money == before - 18000)
	_check("场上多一台", _mgr.vehicles().size() == 1)
	_check("账上记 1 台", _svc.owned_count("ally", "vehicle_sedan") == 1)
	var v1 := _mgr.vehicles()[0] as Vehicle
	_check("写了归属", str(v1.get_meta(VehicleShopService.META_OWNER, "")) == "ally")

	var res2 := _svc.buy("vehicle_sedan", _ally)
	_check("第二台提成功", bool(res2.get("ok", false)))
	var v2 := _mgr.vehicles()[1] as Vehicle
	_check("第二台换了个车位", v2.global_position.distance_to(v1.global_position) > 3.0)

	var pad_res := _svc.buy("vehicle_heli_transport", _ally)
	_check("提直升机成功", bool(pad_res.get("ok", false)))
	var heli_pos: Vector3 = pad_res.get("pos", Vector3.ZERO) as Vector3
	_check("直升机落在机坪上",
		Vector2(heli_pos.x - 220.0, heli_pos.z + 620.0).length() <= HeliPad.PAD_RADIUS + 5.0)
	_check("橙队那边没机坪 → 拒单",
		["no_pad", "pad_vehicle", "pad_wreck", "pad_obstructed"].has(
			str(_svc.buy("vehicle_heli_transport", _enemy).get("reason", ""))))

	# 钱不够：整单中止（不扣钱、不刷车）
	var poor := _mgr.vehicles().size()
	_inv.money = 1000
	var no_money := _svc.buy("vehicle_apc", _ally)
	_check("钱不够拒单", str(no_money.get("reason", "")) == "no_money")
	_check("钱不够没扣钱", _inv.money == 1000)
	_check("钱不够没刷车", _mgr.vehicles().size() == poor)

	# 车位满：九个位从 +10 那侧开始铺，已经用了三个
	# （两台轿车占了两个位，直升机停在机坪上，不占车位）
	_inv.money = 100000000
	var bought := 0
	for i in 10:
		if bool(_svc.buy("vehicle_pickup", _ally).get("ok", false)):
			bought += 1
	_check("车位坐满前还能提 %d 台" % bought, bought == 7)
	_check("车位满了拒单",
		str(_svc.buy("vehicle_pickup", _ally).get("reason", "")) == "lot_full")


func _gate() -> void:
	var mine := _mgr.vehicles()[0] as Vehicle
	_check("同阵营能开", VehicleShopService.can_board(mine, _ally))
	_check("没有阵营的人不被这条规则拦", VehicleShopService.can_board(mine, _anon))
	_check("敌对阵营上不去", not VehicleShopService.can_board(mine, _enemy))
	var gm_car := (load(VEH_SCENE) as PackedScene).instantiate() as Vehicle
	gm_car.def_id = "vehicle_sedan"
	add_child(gm_car)
	_check("GM 刷的车没有归属 → 谁都能开", VehicleShopService.can_board(gm_car, _enemy))
	gm_car.queue_free()


## 商店表里的「载具商人」：货架是价格真源，目录统一走服务的 catalog()。
## catalog() 与 shop_db.tres 的 vehicle_entries / 生成器的 VEHICLE_ORDER
## 顺序、数量完全一致（加 jet 后是十款），这里按内容严格对拍。
func _shop_shelf() -> void:
	var shop := ShopRegistry.by_path_id(900001)
	_check("载具商人货架存在", shop != null and shop.is_vehicle_shop())
	if shop == null:
		return
	var ids: Array[String] = []
	var same := true
	for e in shop.vehicle_entries:
		ids.append(e.vehicle_id)
		if e.price != VehicleShopService.price_for(e.vehicle_id):
			same = false
	_check("载具商人十款全在架上（%d）" % ids.size(), ids.size() == 10)
	_check("货架顺序与全集完全一致", ids == VehicleShopService.catalog())
	_check("货架价与结算价一致", same)
	# 以后重跑 `gen_shop_data.gd` 也不能把十款冲掉：生成器常量同样严格对拍。
	var gen := load("res://games/duckov/tools/gen_shop_data.gd") as GDScript
	var gen_order: Array = gen.get_script_constant_map().get("VEHICLE_ORDER", [])
	var gen_prices: Dictionary = gen.get_script_constant_map().get("VEHICLE_PRICES", {})
	_check("重新生成也是这十款且顺序一致", gen_order == VehicleShopService.catalog())
	var gen_same := true
	for id in gen_order:
		if int(gen_prices.get(str(id), -1)) != VehicleShopService.price_for(str(id)):
			gen_same = false
	_check("生成器价目与结算价一致", gen_same)
	# `_buy_flow` 把 3×3 车位占满了：挪开一台腾个位，再走货架买油罐车。
	if not _mgr.vehicles().is_empty():
		_mgr.vehicles()[0].global_position = Vector3(0.0, 5.0, 0.0)
	var m0 := _inv.money
	var res := _svc.buy_from_shop(shop, "vehicle_tanker", _ally)
	_check("从货架提油罐车成功", bool(res.get("ok", false)))
	_check("按货架真源价扣 %d" % int(res.get("price", 0)),
		_inv.money == m0 - int(res.get("price", 0)))
	_check("结算价来自货架真源",
		int(res.get("price", 0)) == VehicleShopService.price_for("vehicle_tanker"))
	var v := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	_check("交车节点名带阵营前缀", v != null and v.name.begins_with("ShopVeh_ally_"))


## C2 ｜ 买一车 → 存档 → 另起一个服务重载 → 账本与归属 / 购买价 meta 恢复。
func _save_api() -> void:
	var snap := _svc.snapshot()
	var ally_rows: Dictionary = snap.get("ally", {}) as Dictionary
	_check("账本导出蓝队两份轿车", int(ally_rows.get("vehicle_sedan", 0)) == 2)
	_check("第二版存档默认开着", VehicleShopService.save_enabled)
	var n0 := _mgr.vehicles().size()
	_svc.apply_snapshot(snap)
	_check("apply_snapshot 不会顺手刷车", _mgr.vehicles().size() == n0)

	VehicleShopService.clear_save()
	_mgr.despawn_all()
	_svc.apply_snapshot({})
	_inv.money = 100000000
	var bought := _svc.buy("vehicle_van", _ally)
	_check("落盘 提面包车成功", bool(bought.get("ok", false)))
	_check("落盘 买完就写了档", FileAccess.file_exists(VehicleShopService.SAVE_PATH))
	var expect := _svc.snapshot()
	var paid := int(bought.get("price", 0))
	# 模拟重开一局：场上清空，账本只活在存档里，再由新服务读回。
	_mgr.despawn_all()
	var svc2 := VehicleShopService.new()
	svc2.name = "VehicleShopServiceReload"
	add_child(svc2)
	svc2.setup(_mgr, Callable(self, "_ground"), Callable(self, "_solid"))
	var got := svc2.load_save()
	_check("落盘 显式读回刷出 1 台", got == 1)
	var rrows: Dictionary = svc2.snapshot().get("ally", {}) as Dictionary
	var erows: Dictionary = expect.get("ally", {}) as Dictionary
	_check("落盘 账本按档恢复", int(rrows.get("vehicle_van", 0)) == 1
		and int(erows.get("vehicle_van", 0)) == 1)
	var restored: Array = []
	for v in _mgr.vehicles():
		if str(v.get_meta(VehicleShopService.META_OWNER, "")) == "ally":
			restored.append(v)
	_check("落盘 车刷回来了", restored.size() == 1)
	if not restored.is_empty():
		var rv: Node = restored[0] as Node
		_check("落盘 归属 meta 恢复",
			str(rv.get_meta(VehicleShopService.META_OWNER, "")) == "ally")
		_check("落盘 购买价 meta 恢复",
			int(rv.get_meta(VehicleShopService.META_BUY_PRICE, 0)) == paid)
	svc2.queue_free()
	# C2 降级：存档损坏 / 字段类型错 / 缺字段都不能把读回搞崩，账本保持空。
	var scene := VehicleShopService._scene_key(get_tree())
	var bad := FileAccess.open(VehicleShopService.SAVE_PATH, FileAccess.WRITE)
	if bad != null:
		bad.store_string("{this is not json")
		bad.close()
	var svc3 := VehicleShopService.new()
	svc3.name = "VehicleShopServiceBadSave"
	add_child(svc3)
	svc3.setup(_mgr, Callable(self, "_ground"), Callable(self, "_solid"))
	_check("存档损坏不崩且账为空", svc3.load_save() == 0 and svc3.snapshot().is_empty())
	var bad2 := FileAccess.open(VehicleShopService.SAVE_PATH, FileAccess.WRITE)
	if bad2 != null:
		bad2.store_string(JSON.stringify({"scene": scene,
			"owner_meta": VehicleShopService.META_OWNER,
			"ledger": [1, 2], "owners": {"x": 1}}))
		bad2.close()
	_check("存档字段类型错不崩", svc3.load_save() == 0 and svc3.snapshot().is_empty())
	var bad3 := FileAccess.open(VehicleShopService.SAVE_PATH, FileAccess.WRITE)
	if bad3 != null:
		bad3.store_string(JSON.stringify({"scene": scene,
			"owner_meta": VehicleShopService.META_OWNER}))
		bad3.close()
	_check("存档缺字段不崩", svc3.load_save() == 0 and svc3.snapshot().is_empty())
	svc3.queue_free()
	VehicleShopService.clear_save()


## C3 ｜ 折价卖出：无归属拒收、返款 60%、manager 注销、账本销账、落盘同步。
func _sell_flow() -> void:
	VehicleShopService.clear_save()
	_mgr.despawn_all()
	_svc.apply_snapshot({})
	_inv.money = 100000000
	var gm := _mgr.spawn("vehicle_sedan", Vector3(2000.0, 0.0, 2000.0), 0.0)
	_check("折价 造了一台无归属车", gm != null)
	if gm != null:
		var rejected := _svc.sell(gm, _ally)
		_check("无归属车拒收", str(rejected.get("reason", "")) == "no_owner")

	var res := _svc.buy("vehicle_pickup", _ally)
	_check("折价 先提一台皮卡", bool(res.get("ok", false)))
	var v := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	var price := int(res.get("price", 0))
	var m0 := _inv.money
	var n0 := _mgr.vehicles().size()
	var want := int(floor(float(price) * LogiVehicleBridge.SALVAGE_RATIO))
	var sold := _svc.sell(v, _ally)
	_check("折价卖出成功", bool(sold.get("ok", false)))
	_check("返款 = 购买价 × %s" % str(LogiVehicleBridge.SALVAGE_RATIO),
		int(sold.get("price", 0)) == want and _inv.money == m0 + want)
	_check("manager 注销了这台车",
		_mgr.vehicles().size() == n0 - 1 and not _mgr.vehicles().has(v))
	_check("账本销账", _svc.owned_count("ally", "vehicle_pickup") == 0)
	_check("卖出后账本为空", _svc.snapshot().is_empty())
	_check("卖出后落盘同步", FileAccess.file_exists(VehicleShopService.SAVE_PATH))

	# 敌对阵营卖不了本队的车；不传付款人时按归属阵营找玩家钱包。
	var r2 := _svc.buy("vehicle_moto", _ally)
	var v2 := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	_check("折价 又提一台摩托", bool(r2.get("ok", false)))
	_check("敌对阵营不能卖本队车",
		str(_svc.sell(v2, _enemy).get("reason", "")) == "not_yours")
	_ally.add_to_group("player")
	var solo := _svc.sell(v2)
	_ally.remove_from_group("player")
	_check("不传付款人也能按归属找钱包", bool(solo.get("ok", false)))
	VehicleShopService.clear_save()


## 停车场实体：车位坐标仍以服务的 lot_spots() 为唯一真相源，实体只是照着画。
func _parking() -> void:
	var lot := ParkingLot.of("ally")
	_check("停车场实体在位", lot != null)
	if lot == null:
		return
	var spots := _svc.lot_spots("ally")
	_check("停车场 9 个车位", lot.slot_count() == 9)
	_check("车位坐标与车库服务一致", lot.slot_position(0).distance_to(spots[0]) < 0.01)
	_check("甲线 slot_position 入口仍可用",
		_svc.slot_position("ally", 0).distance_to(spots[0]) < 0.01)
	_check("车位能按坐标反查", lot.slot_of(spots[4]) == 4)
	_check("每个位都建出了几何", lot.get_child_count() == 9)
	_check("空场没有车位被占", not lot.occupied(0))
	_check("机坪中心不压在车位上", lot.slot_of(Vector3(220.0, 0.0, -620.0)) < 0)


## 只用于验 eligible() 的档位门禁：最小鸭子类型，不实例化真车 / GLB，
## 免得自检退出时留下 ObjectDB / 资源占用警告。
class FakeGunCar extends Node:
	var def_id := "vehicle_multigunner"
	var destroyed := false


## C4 ｜ 多功能战车档显式关掉 F2 自动副驾，且 VehicleAutoGun.eligible() 真的读了它。
## 炮塔轮廓钳制由 vehicle_multigunner_test.tscn 的包围盒 / 回转断言回归。
func _c4_gate() -> void:
	var d := VehicleDefs.get_def("vehicle_multigunner")
	_check("multigunner 档显式关掉 F2 自动副驾",
		d.has("allow_auto_gunner") and not bool(d.get("allow_auto_gunner", true)))
	var ag := VehicleAutoGun.new()
	var fake := FakeGunCar.new()
	_check("F2 自动副驾对多功能战车不生效", not ag.eligible(fake))
	ag.free()
	fake.free()
	# 炮塔轮廓钳制：直接量炮塔 GLB 的局部包围盒，按车体半尺寸转到 90° 收一次缩放。
	var tv := VehicleTurretVisual.new()
	var glb := (load("res://games/duckov/art/vehicle/multigunner_ifv/multigunner_ifv_turret.glb") as PackedScene).instantiate() as Node3D
	if glb != null:
		tv.add_child(glb)
		tv._model_inst = glb
		tv._model_box = VehicleTurretVisual._aabb_of_model(glb)
		tv._model_pivot = Vector2(0.0, -0.6127)
		tv._body_half = Vector2(2.44 * 0.5, 3.55 * 0.5)
		_check("炮塔 GLB 包围盒量得到", tv._model_box.size != Vector3.ZERO)
		tv._fit_turret(PI * 0.5)
		_check("侧向回转后缩放不超过 1（只缩不放）",
			glb.scale.x <= 1.0001 and glb.scale.x >= 0.1)
	tv.free()


## 回归：炸掉的车是留在原地的残骸（节点、碰撞体、回收点都还在）。
## 以前 `_spot_taken()` 跳过 destroyed，新车会刷在残骸正上方 —— 两层碰撞体
## 把玩家挡在 3 m 交互半径外，按 E 上不了车。这里把整条链子走一遍。
func _wreck_lot() -> void:
	_mgr.despawn_all()
	_inv.money = 100000000
	var r1 := _svc.buy("vehicle_sedan", _ally)
	var v1 := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	_check("回归 先提一台车", bool(r1.get("ok", false)))
	var p1 := v1.global_position
	v1.destroyed = true
	v1.add_to_group("wreck")

	var r2 := _svc.buy("vehicle_sedan", _ally)
	var v2 := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	_check("回归 第二台提成功", bool(r2.get("ok", false)))
	_check("回归 残骸仍在原地", is_instance_valid(v1))
	_check("回归 新车不叠在残骸上", v2.global_position.distance_to(p1) > 3.0)
	# 玩家站在新车旁边，交互必须认到新车（这正是卡死时失败的那一步）
	_ally.global_position = v2.global_position + Vector3(1.5, 0.0, 0.0)
	_check("回归 站新车旁按 E 找得到新车", _mgr.nearest_vehicle(_ally) == v2)

	# 剩下七个位也铺成残骸：九个位全被占，提车应拖走一台让位
	for _i in 7:
		var rr := _svc.buy("vehicle_moto", _ally)
		if bool(rr.get("ok", false)):
			var last := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
			last.destroyed = true
			last.add_to_group("wreck")
	_check("回归 九个位全占满", _svc.free_spot("ally") == Vector3.ZERO)
	var r3 := _svc.buy("vehicle_moto", _ally)
	_check("回归 残骸占满也能提车（拖走一台）", bool(r3.get("ok", false)))
	_check("回归 被让位的残骸已拖走", not _mgr.vehicles().has(v1))
	var v3 := _mgr.vehicles()[_mgr.vehicles().size() - 1] as Vehicle
	var clear := true
	for w in _mgr.vehicles():
		if w != v3 and bool(w.destroyed) \
				and w.global_position.distance_to(v3.global_position) < 3.0:
			clear = false
	_check("回归 新车脚下没有残骸", clear)


## 面板这条路静态检查够不到（拼 UI 的运行时错误只有在真开一次面板时才炸），
## 所以这里真开一次车库页：能开、认到车库、切回交易页不塌。
func _panel() -> void:
	# 让车库页里确实有一台本队的活车，折价卖出按钮才会出现。
	VehicleShopService.clear_save()
	_mgr.despawn_all()
	_svc.apply_snapshot({})
	_inv.money = 100000000
	_svc.buy("vehicle_sedan", _ally)
	var m := ShopMerchant.new()
	m.name = "VehicleShopProbe"
	m.kind = ShopMerchant.KIND_VEHICLE
	m.merchant_name = "蓝队车库"
	add_child(m)
	var panel := TraderPanel.new()
	add_child(panel)
	panel.setup(_ally)
	panel.open_for(m)
	_check("站到车库前按 E 落在车库页", panel.title_text().contains("车库"))
	# 二级界面（CanvasLayer 130）压过小地图（110）：面板不再给左上角让位。
	var panel_scene := (load("res://games/duckov/scenes/trader_panel.tscn")
		as PackedScene).instantiate()
	_check("车库面板画在小地图之上（%d > %d）" % [
		int(panel_scene.get("layer")), MapHud.LAYER],
		int(panel_scene.get("layer")) > MapHud.LAYER)
	panel_scene.free()
	_check("车库面板内容铺满（左偏移 %.0f）" % panel.content_left(),
		panel.content_left() <= 40.0)
	_check("车库页有折价卖出按钮", _has_button(panel, "折价卖出"))
	panel.open_quests()
	_check("切到任务板不塌", TraderPanel.is_open)
	panel.close()
	_check("关得掉", not TraderPanel.is_open)
	m.queue_free()
	panel.queue_free()

	# 商店表里的载具商人没有 `kind`，也必须认成车库并列出整张货架。
	var shop_m := ShopMerchant.new()
	shop_m.name = "VehicleShop900001Probe"
	shop_m.path_id = 900001
	shop_m.merchant_name = "载具商人"
	shop_m.faction = FactionDefs.ALLY
	add_child(shop_m)
	var panel2 := TraderPanel.new()
	add_child(panel2)
	panel2.setup(_ally)
	panel2.open_for(shop_m)
	_check("货架载具商人默认落在车库页",
		panel2.current_tab() == TraderPanel.TAB_VEHICLE)
	_check("货架载具商人标题认到载具商人", panel2.title_text().contains("载具商人"))
	_check("货架载具商人列出十款", panel2.vehicle_offer_count() == 10)
	_check("货架摊位也有折价卖出按钮", _has_button(panel2, "折价卖出"))
	panel2.close()
	shop_m.queue_free()
	panel2.queue_free()


func _has_button(root: Node, text: String) -> bool:
	for b in root.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			return true
	return false


func _all_in_circle(spots: Array[Vector3]) -> bool:
	var c := FactionDefs.safe_circle("ally")
	var cx := float(c.get("x", 0.0))
	var cz := float(c.get("z", 0.0))
	for p in spots:
		if Vector2(p.x - cx, p.z - cz).length() > float(c.get("r", 0.0)):
			return false
	return true


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s" % [what, "OK " if ok else "BAD"])
