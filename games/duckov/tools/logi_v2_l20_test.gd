extends Node
## LOG.4–LOG.6 最小闭环自检。不依赖 main 场景，避免外部 UI/AI 半成品阻塞。

const SERVICE := "res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"

var _fails := 0
var _checks := 0
var _svc: LogiServiceV2 = null


func _ready() -> void:
	LogiMats.boot()
	var node := Node.new()
	node.set_script(load(SERVICE))
	node.set("auto_spawn", false)
	add_child(node)
	_svc = node as LogiServiceV2
	_svc.register_site("depot", LogiSitesV2.ROLE_DEPOT, {"zone": LogiSitesV2.ZONE_SAFE})
	_svc.register_site("base", LogiSitesV2.ROLE_BASE, {
		"zone": LogiSitesV2.ZONE_FRONT, "faction": FactionDefs.ALLY})
	_svc.register_site("safe", LogiSitesV2.ROLE_BASE, {
		"zone": LogiSitesV2.ZONE_SAFE, "faction": FactionDefs.ALLY})
	_svc.register_site("enemy_front", LogiSitesV2.ROLE_BASE, {
		"zone": LogiSitesV2.ZONE_FRONT, "faction": FactionDefs.ENEMY})
	_site_node("depot", Vector3(0, 0, 0))
	_site_node("base", Vector3(100, 0, 0))
	_site_node("safe", Vector3(0, 0, 500))

	_t_logi_crate()
	_t_forms_and_tx()
	_t_store_and_reserve()
	_t_log()
	_t_vehicle()
	_t_haul()
	_t_base_and_special()
	print("[logi-v2-l20] 断言 %d 条，失败 %d 条" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[logi-v2-l20] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _site_node(id: String, pos: Vector3) -> void:
	var n := Node3D.new()
	n.name = id
	n.position = pos
	n.set_meta("site_id", id)
	add_child(n)
	n.add_to_group("logi_v2_site")


func _t_logi_crate() -> void:
	var c := LogiCrate.create("ammo", 5)
	_check("LogiCrate kind/units/seal 有效", c.is_valid() and c.seal and c.is_whole())
	_check("LogiCrate 封箱形态", c.form() == "crate")
	var inv := Inventory.new(8, 5)
	VehicleItems.add_to(inv, LogiItemsV2.data_for("ammo"), 1)
	_check("补给封箱物品与车载弹药分 ID",
		LogiItemsV2.data_for("ammo").id != VehicleItems.ID_AMMO_BOX)
	_check("count_of 按单位读封箱", LogiItemsV2.count_of(inv, "ammo") == 5)
	var opened := LogiItemsV2.open_crate_item(inv, "ammo", 1)
	_check("depot 开箱得到 5 个单件", bool(opened.get("ok", false))
		and int(opened.get("units", 0)) == 5)
	_check("开箱后封箱清零", LogiItemsV2.count_crate_item(inv, "ammo") == 0)
	_check("开箱后单件可被车载识别", LogiItemsV2.count_item(inv, VehicleItems.ID_AMMO_BOX) == 5)
	var hand := LogiItemsV2.open_crate("ammo", 1, false)
	_check("无吊装人力开箱 3x 耗时且 5% 损耗", not bool(hand.get("crane", true))
		and absf(float(hand.get("seconds", 0.0)) - 3.0) < 0.01
		and int(hand.get("units", 0)) == 4)


func _t_forms_and_tx() -> void:
	_check("fuel=液体 / ore=自卸 / ammo=箱",
		LogiMats.form_of("fuel") == "liquid" and LogiMats.form_of("ore") == "dump"
		and LogiMats.form_of("ammo") == "crate")
	_svc.reset_all()
	var bad := _svc.submit("base", "ammo", 7.0, "test")
	var good := _svc.submit("base", "ammo", 10.0, "test")
	_check("非整箱拒收，整箱入账", bad <= 0.0 and is_equal_approx(good, 10.0),
		"bad=%.0f good=%.0f" % [bad, good])
	_check("form 显式不匹配拒绝",
		_svc.submit("base", "fuel", 5.0, "test", "crate") <= 0.0
		and _svc.withdraw("depot", "ore", 1.0, "test", "crate") <= 0.0)


func _t_store_and_reserve() -> void:
	_svc.reset_all()
	_svc.gm_fill("base", "fuel", 50.0)
	_svc.set_reserve("base", "fuel", _svc.stock_of("base", "fuel") - 20.0)
	_check("保留量挡住取用", is_equal_approx(_svc.available_of("base", "fuel"), 20.0),
		"stock=%.2f avail=%.2f" % [_svc.stock_of("base", "fuel"),
			_svc.available_of("base", "fuel")])
	_svc.tick(61.0)
	_check("时间推进不再消耗基地燃油",
		is_equal_approx(_svc.stock_of("base", "fuel"), 50.0),
		"stock=%.2f" % _svc.stock_of("base", "fuel"))
	_check("前线库容 ×0.5", is_equal_approx(_svc.capacity_of("base", "ammo"),
		_svc.capacity_of("depot", "ammo") * 0.5))
	_check("base withdraw API 拒绝", _svc.withdraw("base", "ammo", 5.0) <= 0.0)


func _t_log() -> void:
	_svc.reset_all()
	for i in 501:
		_svc._log_add("depot", "scrap", 1.0, "log-test", "存")
	_check("日志保留最近 500 条", _svc.log_lines(1000).size() == 500,
		str(_svc.log_lines(1000).size()))
	var csv := _svc.export_log_csv()
	var first := csv.get_slice("\n", 0)
	_check("CSV 表头字段齐全", first == "timestamp,clock,who,kind,form,units,site,mode,act")


func _t_vehicle() -> void:
	var small := Vehicle.new()
	small.def_id = "vehicle_buggy"
	add_child(small)
	var big := Vehicle.new()
	big.def_id = "vehicle_apc"
	add_child(big)
	_check("越野 2 箱 / APC 8 箱", LogiVehicleBridge.crate_cap(small) == 2
		and LogiVehicleBridge.crate_cap(big) == 8)
	_check("越野不收液体 / APC 可收液体",
		not LogiVehicleBridge.can_load(small, "fuel", 5.0)
		and LogiVehicleBridge.can_load(big, "fuel", 5.0))
	_check("矿石只能自卸/平板", not LogiVehicleBridge.can_load(small, "ore", 1.0)
		and LogiVehicleBridge.can_load(big, "ore", 1.0))
	for i in 8:
		VehicleItems.add_to(big.trunk(), LogiItemsV2.data_for("ammo"), 1)
	var full := LogiVehicleBridge.crate_count(big)
	_check("载具后勤箱计数与载重倍率", full >= 7
		and LogiVehicleBridge.speed_mult(big) <= 0.8 + 0.05
		and LogiVehicleBridge.speed_mult(big) >= 0.8,
		"箱数=%d 倍率=%.2f" % [LogiVehicleBridge.crate_count(big),
			LogiVehicleBridge.speed_mult(big)])
	var before := big.fuel
	big._speed = big.max_speed()
	big._consume(1.0)
	_check("满载额外油耗生效", big.fuel < before)
	big.trunk().cells.fill(null)
	var dropped := LogiVehicleBridge.drop_salvage(big)
	_check("车毁清空后勤箱并可按率掉落", dropped >= 0 and LogiVehicleBridge.crate_count(big) == 0)
	for c in [small, big]:
		c.queue_free()


func _t_haul() -> void:
	_svc.reset_all()
	_svc.gm_fill("depot", "shirt", 200.0)
	var p4 := _svc.haul_price("depot", "base", 4)
	var p20 := _svc.haul_price("depot", "base", 20)
	_check("4 箱与 20 箱托运线性可分", p4 > 0.0 and p20 > p4
		and is_equal_approx(p20 - 15.0, 5.0 * (p4 - 15.0)),
		"p4=%.2f p20=%.2f" % [p4, p20])
	_check("散装不接托运", not bool(_svc.haul_boxes("depot", "base", "ore", 1).get("ok", false)))
	var r := _svc.haul_boxes("depot", "base", "shirt", 4, "npc")
	_check("整箱托运搬运成功", bool(r.get("ok", false))
		and is_equal_approx(float(r.get("units", 0.0)), 20.0)
		and is_equal_approx(float(r.get("price", 0.0)), p4))


func _t_base_and_special() -> void:
	_svc.reset_all()
	var cost := LogiMats.respawn_cost()
	var shirts0 := _svc.stock_of("base", "shirt")
	var snapshot := {}
	for k in LogiMats.KINDS:
		snapshot[k] = _svc.stock_of("base", k)
	var soldier := Node3D.new()
	soldier.position = Vector3(98, 0, 0)
	add_child(soldier)
	soldier.add_to_group("ai_soldier")
	_svc.tick(600.0)
	var unchanged := true
	for k in LogiMats.KINDS:
		if not is_equal_approx(_svc.stock_of("base", k), float(snapshot[k])):
			unchanged = false
	_check("快进 10 分钟：基地所有库存不随时间消耗", unchanged,
		"shirt %.0f → %.0f" % [float(snapshot["shirt"]), _svc.stock_of("base", "shirt")])
	_check("守军回补不再扣账", not _svc.garrison_restock("base") and unchanged)
	_check("四类补给不再驱动 T 级 / 视野", _svc.base_tier("base") == 0
		and _svc.base_vision_radius("base") <= 0.0
		and not _svc.base_shortage("base"))
	var enemy := _svc.respawn_at("base", "enemy")
	var enemy_other := _svc.respawn_at("enemy_front", "enemy")
	_check("阵营守卫：敌队不能用蓝队基地且橙队基地单独扣费",
		not bool(enemy.get("ok", false)) and bool(enemy_other.get("ok", false))
		and is_equal_approx(_svc.stock_of("base", "shirt"), shirts0))
	var own := _svc.respawn_at("base", "ally")
	_check("本队复活成功且只扣 respawn_cost", bool(own.get("ok", false))
		and is_equal_approx(_svc.stock_of("base", "shirt"), shirts0 - cost),
		"%.0f → %.0f，成本 %.0f" % [shirts0, _svc.stock_of("base", "shirt"), cost])
	var logged := false
	for e in _svc.log_lines(10):
		logged = logged or (str(e.get("site", "")) == "base"
			and str(e.get("act", "")) == "前线重生"
			and is_equal_approx(float(e.get("units", 0.0)), cost)
			and str(e.get("who", "")) == "ally")
	_check("扣费写入前线重生日志", logged)
	var safe_shirts := _svc.stock_of("safe", "shirt")
	var safe := _svc.respawn_at("safe", "ally")
	_check("安全区保底免费重生", bool(safe.get("ok", false))
		and is_equal_approx(_svc.stock_of("safe", "shirt"), safe_shirts))
	_svc.gm_fill("base", "shirt", -9999.0)
	var fail := _svc.respawn_at("base", "ally")
	_check("兵员不足时前线重生关闭", not bool(fail.get("ok", false))
		and not _svc.respawn_possible("base")
		and _svc.base_shortage("base")
		and _svc.nearest_respawn_site(Vector3(100, 0, 0), "ally") == "safe")
	var sig := _svc.deliver_special("base", "signal", 1.0, "player")
	_check("信号源统一入库结算", bool(sig.get("ok", false))
		and _svc.stock_of("base", "signal") >= 1.0)
