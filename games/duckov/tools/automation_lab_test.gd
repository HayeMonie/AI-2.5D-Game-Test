extends Node
## 用真实体验场景和后勤 v2 服务验证产线闭环、停电、满仓和重置。

const LAB := preload("res://games/duckov/scenes/automation_lab.tscn")

var _checks := 0
var _fails := 0
var _lab: AutomationLab
var _line: AutomationLine
var _svc: AutomationLabService


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_lab = LAB.instantiate() as AutomationLab
	add_child(_lab)
	await get_tree().process_frame
	_line = _lab.get_node("Line") as AutomationLine
	_svc = _lab.get_node("Ledger") as AutomationLabService
	_check("场景含真实后勤服务与产线", _line != null and _svc != null)
	if _line == null or _svc == null:
		_finish()
		return
	_test_ammo()
	_test_repair()
	_test_power_pause()
	_test_backpressure()
	_finish()


func _check(label: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[aut-lab-test] %s %s %s" % ["PASS" if ok else "FAIL", label, detail])


func _build_and_power(fuel_count := 2) -> void:
	for module in AutomationLine.MODULES:
		_check("施工模块 %s" % module, _line.build_module(module))
	for _i in fuel_count:
		_check("装填能源块", _line.fuel_generator())
	_check("接通电网", _line.toggle_generator())
	_check("六模块就位", _line.construction_ready())


func _harvest_scrap() -> void:
	for _i in 7:
		_line.harvest("scrap")
	_check("采出至少 40 锈料", int(_line.carried.get("scrap", 0)) >= 40)
	_line.unload_raw()
	_check("锈料真实入大库", _svc.stock_of(AutomationLabService.DEPOT, "scrap") >= 40.0)


func _advance(seconds: float) -> void:
	for _i in int(ceili(seconds / AutomationLine.STEP)):
		_line.advance(AutomationLine.STEP)


func _test_ammo() -> void:
	_check("前线弹药初始缺口", _svc.stock_of(AutomationLabService.FRONT_BASE, "ammo") == 0.0)
	_check("底盘材料没有冒充玩家产出", _svc.stock_of(AutomationLabService.DEPOT, "bmats") == 0.0)
	_harvest_scrap()
	_build_and_power()
	_check("弹药计划入真实后勤队列", _line.start_plan())
	_advance(150.0)
	_check("40 锈料→20 建材→4 箱弹药", _line.plan_complete
		and _svc.stock_of(AutomationLabService.DEPOT, "ammo") == 20.0,
		"入库 %.0f / 已送 %d" % [_svc.stock_of(AutomationLabService.DEPOT, "ammo"),
			int((_line.delivered["crate"] as Dictionary).get("ammo", 0))])
	_check("另 2 锈料未被误吞", _svc.stock_of(AutomationLabService.DEPOT, "scrap") == 2.0)
	_check("未装车前前线仍缺弹药", _svc.stock_of(AutomationLabService.FRONT_BASE, "ammo") == 0.0)
	_check("装车四箱", _line.load_truck() and _line.truck_units == 20)
	_check("消耗燃油发车", _line.dispatch_truck(),
		"大库燃油 %.0f；状态 %s；提示 %s" % [
			_svc.stock_of(AutomationLabService.DEPOT, "fuel"), _line.truck_state,
			_line.status_text])
	_advance(11.0)
	var front_ammo := _svc.stock_of(AutomationLabService.FRONT_BASE, "ammo")
	var arrived := bool(_line.delivery_complete)
	# 入库后基地会立刻开始烧补给，允许一个短模拟窗口的消耗量。
	var delivery_ok := arrived and front_ammo > 19.9 and front_ammo <= 20.0
	_check("真实到货入前线账本", delivery_ok,
		"到达=%s 弹药=%s 状态=%s 进度=%s 载货=%s 容位=%s" % [
			str(arrived), str(front_ammo), str(_line.truck_state),
			str(_line.truck_progress), str(_line.truck_units),
			str(_svc.room_of(AutomationLabService.FRONT_BASE, "ammo"))])
	var ammo := _svc.stock_of(AutomationLabService.FRONT_BASE, "ammo")
	_check("重复发车不双入库", not _line.dispatch_truck()
		and _svc.stock_of(AutomationLabService.FRONT_BASE, "ammo") == ammo)
	_line.reset_demo()
	_check("重置后无成品和活动订单", _svc.stock_of(AutomationLabService.DEPOT, "ammo") == 0.0
		and _svc.orders_of_site(AutomationLabService.FACTORY).is_empty())


func _test_repair() -> void:
	_check("空手不能采矿石", _line.harvest("ore") == 0)
	_line.take_sledge()
	_harvest_scrap()
	for _i in 3:
		_line.harvest("ore")
	_check("大锤采集 12 矿石", int(_line.carried.get("ore", 0)) == 12)
	_line.unload_raw()
	_build_and_power()
	_check("切换维修件配方", _line.set_goal("repair"))
	_check("维修件计划入队", _line.start_plan())
	_advance(150.0)
	_check("双原料产出 3 箱维修件", _line.plan_complete
		and _svc.stock_of(AutomationLabService.DEPOT, "repair") == 15.0,
		"维修件 %.0f；能源 %.0f；大库矿石 %.0f；精炼矿石 %.0f 锭 %.0f；工厂建材 %.0f 锭 %.0f；在途 %s；订单 %s" % [
			_svc.stock_of(AutomationLabService.DEPOT, "repair"), _line.power_kj,
			_svc.stock_of(AutomationLabService.DEPOT, "ore"),
			_svc.stock_of(AutomationLabService.REFINERY, "ore"),
			_svc.stock_of(AutomationLabService.REFINERY, "ingot"),
			_svc.stock_of(AutomationLabService.FACTORY, "bmats"),
			_svc.stock_of(AutomationLabService.FACTORY, "ingot"),
			str(_line.packets), str(_svc.orders_lines(10))])
	_line.reset_demo()


func _test_power_pause() -> void:
	_harvest_scrap()
	_build_and_power(1)
	_check("停电测试计划已启动", _line.start_plan())
	_advance(3.0)
	var before := _svc.progress_of(AutomationLabService.REFINERY, "bmats")
	_line.toggle_generator()
	_advance(20.0)
	var after := _svc.progress_of(AutomationLabService.REFINERY, "bmats")
	_check("断电保留在产进度", before > 0.0 and is_equal_approx(before, after),
		"停前 %.3f 停后 %.3f" % [before, after])
	_check("断电不凭空产弹药", _svc.stock_of(AutomationLabService.DEPOT, "ammo") == 0.0)
	_line.fuel_generator()
	_line.toggle_generator()
	_advance(145.0)
	_check("复电后原订单完工", _line.plan_complete)
	_line.reset_demo()


func _test_backpressure() -> void:
	_harvest_scrap()
	_build_and_power()
	_svc.gm_fill(AutomationLabService.DEPOT, "ammo",
		_svc.capacity_of(AutomationLabService.DEPOT, "ammo"))
	_check("满仓测试已占满成品库", _svc.room_of(AutomationLabService.DEPOT, "ammo") == 0.0)
	_check("满仓测试计划已启动", _line.start_plan())
	_advance(105.0)
	_check("满仓时产物滞留在带/机器，不误判完成", not _line.plan_complete
		and (_line.packets_of("crate").size() > 0
		or _svc.stock_of(AutomationLabService.FACTORY, "ammo") > 0.0))
	_check("腾出四箱空间", _svc.withdraw(AutomationLabService.DEPOT, "ammo", 20.0) == 20.0)
	_advance(35.0)
	_check("解除堵塞后四箱守恒入库", _line.plan_complete
		and _svc.stock_of(AutomationLabService.DEPOT, "ammo")
		== _svc.capacity_of(AutomationLabService.DEPOT, "ammo"))


func _finish() -> void:
	print("[aut-lab-test] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
