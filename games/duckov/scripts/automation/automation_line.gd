class_name AutomationLine
extends Node
## 固定槽位的自动化产线：站点库存/配方/订单只进 AutomationLabService，
## 三条输送带只保存已经从账本取出的在途货物，抵达后立即回到账本。

signal state_changed
signal notice(text: String)

const STEP := 0.25
const BELT_TRAVEL_SECONDS := 1.4
const BELT_PACKET_LIMIT := 4
const ENERGY_PER_FUEL_KJ := 600.0
const POWER_KW := 7.4
const TRUCK_TRAVEL_SECONDS := 10.0

const MODULES: Array[String] = ["refinery", "assembler", "raw_belt", "mat_belt",
	"crate_belt", "generator"]
const FIELD_OF := {
	"scrap": AutomationLabService.FIELD_SCRAP,
	"ore": AutomationLabService.FIELD_ORE,
	"cell": AutomationLabService.FIELD_CELL,
}
const LANE_FROM := {
	"raw": AutomationLabService.DEPOT,
	"mat": AutomationLabService.REFINERY,
	"crate": AutomationLabService.FACTORY,
}
const LANE_TO := {
	"raw": AutomationLabService.REFINERY,
	"mat": AutomationLabService.FACTORY,
	"crate": AutomationLabService.DEPOT,
}
const LANE_MODULE := {"raw": "raw_belt", "mat": "mat_belt", "crate": "crate_belt"}

var service: AutomationLabService = null
var built: Dictionary = {}
var construction_kits := 6
var carried: Dictionary = {}
var owns_sledge := false
var goal := "ammo"
var plan_active := false
var plan_complete := false
var delivery_complete := false
var raw_required: Dictionary = {}
var mat_required: Dictionary = {}
var output_required := 0
var withdrawn: Dictionary = {}
var delivered: Dictionary = {}
var packets: Dictionary = {}
var generator_on := false
var powered := false
var power_kj := 0.0
var speed_scale := 1.0
var truck_state := "idle"
var truck_kind := ""
var truck_units := 0
var truck_progress := 0.0
var simulated_seconds := 0.0
var status_text := "先采集锈料并铺好产线。"

var _accumulator := 0.0
var _packet_id := 1


func setup(logistics: AutomationLabService) -> void:
	service = logistics
	_reset_local()


func reset_demo() -> void:
	if service != null:
		service.reset_demo()
	_reset_local()
	_say("已重置。按采集、施工、生产、发车的顺序重新体验。")


func _reset_local() -> void:
	built.clear()
	for module in MODULES:
		built[module] = false
	construction_kits = MODULES.size()
	carried = {"scrap": 0, "ore": 0, "cell": 0}
	owns_sledge = false
	goal = "ammo"
	plan_active = false
	plan_complete = false
	delivery_complete = false
	raw_required.clear()
	mat_required.clear()
	output_required = 0
	withdrawn = {"raw": {}, "mat": {}, "crate": {}}
	delivered = {"raw": {}, "mat": {}, "crate": {}}
	packets = {"raw": [], "mat": [], "crate": []}
	generator_on = false
	powered = false
	power_kj = 0.0
	speed_scale = 1.0
	truck_state = "idle"
	truck_kind = ""
	truck_units = 0
	truck_progress = 0.0
	simulated_seconds = 0.0
	status_text = "先采集锈料并铺好产线。"
	_accumulator = 0.0
	_packet_id = 1
	state_changed.emit()


func harvest(kind: String) -> int:
	if service == null or not FIELD_OF.has(kind):
		return 0
	if LogiMats.tool_of(kind) == "sledge" and not owns_sledge:
		_say("需要大锤：先在采集页领取工具。")
		return 0
	var room := maxi(60 - carried_total(), 0)
	if room <= 0:
		_say("背包已满，先把原料卸到工业园仓库。")
		return 0
	var tool := "sledge" if owns_sledge else ""
	var got := service.harvest_units(str(FIELD_OF[kind]), room, tool, "体验玩家")
	if got <= 0:
		_say("资源田暂时没有可采集的 %s。" % LogiMats.kind_name(kind))
		return 0
	carried[kind] = int(carried.get(kind, 0)) + got
	_say("采集 %s %d 单位；现在可继续采集或卸货。" % [LogiMats.kind_name(kind), got])
	return got


func take_sledge() -> void:
	if owns_sledge:
		_say("大锤已装备，可以采矿石或精核。")
		return
	owns_sledge = true
	_say("大锤已装备。维修件路线还需要 12 矿石。")


func carried_total() -> int:
	return int(carried.get("scrap", 0)) + int(carried.get("ore", 0)) + int(carried.get("cell", 0))


func unload_raw() -> int:
	if service == null:
		return 0
	var total := 0
	for kind in ["scrap", "ore", "cell"]:
		var left := int(carried.get(kind, 0))
		while left > 0:
			var put := int(service.submit(AutomationLabService.DEPOT, kind, float(left), "体验玩家"))
			if put <= 0:
				break
			left -= put
			total += put
		carried[kind] = left
	_say("已卸货 %d 单位；库存真实写入工业园仓库。" % total if total > 0 else "仓库已满或背包里没有原料。")
	return total


func build_module(module: String) -> bool:
	if not built.has(module):
		return false
	if bool(built[module]):
		_say("该模块已经安装。")
		return false
	if construction_kits <= 0:
		_say("施工组件不足。")
		return false
	built[module] = true
	construction_kits -= 1
	_say("已安装 %s；剩余施工组件 %d。" % [module_name(module), construction_kits])
	return true


func module_name(module: String) -> String:
	match module:
		"refinery": return "精炼机"
		"assembler": return "装配机"
		"raw_belt": return "原料带"
		"mat_belt": return "材料带"
		"crate_belt": return "成品带"
		"generator": return "发电机"
	return module


func construction_ready() -> bool:
	for module in MODULES:
		if not bool(built.get(module, false)):
			return false
	return true


func fuel_generator() -> bool:
	if service == null or not bool(built.get("generator", false)):
		_say("先安装发电机。")
		return false
	if power_kj > ENERGY_PER_FUEL_KJ * 3.0 - 0.01:
		_say("发电机储能已满。")
		return false
	var got := service.withdraw(AutomationLabService.DEPOT, "energy", 1.0, "发电机")
	if got < 1.0:
		_say("大库没有能源块。")
		return false
	power_kj += ENERGY_PER_FUEL_KJ
	_say("装填 1 能源块，储能 %.0f kJ。" % power_kj)
	return true


func toggle_generator() -> bool:
	if not bool(built.get("generator", false)):
		_say("先安装发电机。")
		return false
	generator_on = not generator_on
	_say("工业园电网已%s。" % ("接通" if generator_on else "断开"))
	return generator_on


func set_goal(kind: String) -> bool:
	if plan_active or not ["ammo", "repair"].has(kind):
		_say("生产已启动；要换配方，请先重置体验场景。")
		return false
	goal = kind
	_say("目标已设为%s。" % LogiMats.kind_name(kind))
	return true


func start_plan() -> bool:
	if service == null or plan_active:
		_say("本轮生产已启动。")
		return false
	if not construction_ready():
		_say("产线尚未接通：六个模块都需要安装。")
		return false
	if not generator_on or power_kj < 1.0:
		_say("先装填能源块并接通电网。")
		return false
	var ids: Array[String] = ["r_bmats", "r_bmats"]
	var factory_recipe := "f_ammo"
	if goal == "repair":
		ids.append("r_ingot")
		factory_recipe = "f_repair"
	var submitted: Array[int] = []
	for recipe_id in ids:
		var order := service.enqueue(AutomationLabService.REFINERY, recipe_id, "")
		if order <= 0:
			for old in submitted:
				service.cancel_order(old)
			_say("精炼队列已满，暂时无法启动计划。")
			return false
		submitted.append(order)
	var factory_order := service.enqueue(AutomationLabService.FACTORY, factory_recipe, "")
	if factory_order <= 0:
		for old in submitted:
			service.cancel_order(old)
		_say("装配队列已满，暂时无法启动计划。")
		return false
	if goal == "ammo":
		raw_required = {"scrap": 40}
		mat_required = {"bmats": 20}
		output_required = 20
	else:
		raw_required = {"scrap": 40, "ore": 12}
		mat_required = {"bmats": 12, "ingot": 2}
		output_required = 15
	plan_active = true
	_say("订单已进入真实后勤队列；传送带将按配方自动投料。")
	return true


func load_truck() -> bool:
	if service == null or truck_state != "idle":
		_say("卡车正在执行上一单。")
		return false
	if not plan_complete:
		_say("成品尚未全部入库。")
		return false
	if service.stock_of(AutomationLabService.DEPOT, goal) < float(output_required):
		_say("安全区仓库里的成品箱不足。")
		return false
	var got := service.withdraw(AutomationLabService.DEPOT, goal,
		float(output_required), "装车", "crate")
	if int(got) != output_required:
		if got > 0.0:
			service.submit(AutomationLabService.DEPOT, goal, got, "装车回滚", "crate")
		_say("装车被库存或运力上限拦住。")
		return false
	truck_kind = goal
	truck_units = output_required
	truck_state = "loaded"
	_say("卡车已装 %d 箱%s；下一步发车。" % [
		output_required / maxi(LogiMats.crate_size(goal), 1), LogiMats.kind_name(goal)])
	return true


func dispatch_truck() -> bool:
	if service == null or truck_state != "loaded":
		_say("先把仓库里的成品装上卡车。")
		return false
	var fuel := service.withdraw(AutomationLabService.DEPOT, "fuel", 5.0, "卡车", "liquid")
	if fuel < 5.0:
		if fuel > 0.0:
			service.submit(AutomationLabService.DEPOT, "fuel", fuel, "发车回滚", "liquid")
		_say("缺少 1 罐燃油，无法发车。")
		return false
	truck_progress = 0.0
	truck_state = "enroute"
	_say("卡车已发车，沿缓存区路线前往前线。")
	return true


func advance(delta: float) -> void:
	if service == null or delta <= 0.0:
		return
	_accumulator += delta * speed_scale
	var loops := 0
	while _accumulator >= STEP and loops < 24:
		_accumulator -= STEP
		_tick_once()
		loops += 1
	if loops == 24:
		_accumulator = minf(_accumulator, STEP * 4.0)


func _tick_once() -> void:
	simulated_seconds += STEP
	var needs_power := plan_active and not plan_complete
	var need_kj := POWER_KW * STEP if needs_power else 0.0
	powered = generator_on and bool(built.get("generator", false)) and power_kj > 0.0 \
		and power_kj + 0.0001 >= need_kj
	if needs_power and powered:
		power_kj = maxf(power_kj - need_kj, 0.0)
	service.production_powered = powered
	service.tick(STEP)
	if powered and plan_active and not plan_complete:
		for lane in ["raw", "mat", "crate"]:
			_pump_lane(lane)
		if int((delivered["crate"] as Dictionary).get(goal, 0)) >= output_required:
			plan_complete = true
			_say("%s已装箱入库。装车并发往前线！" % LogiMats.kind_name(goal))
	if truck_state == "enroute":
		truck_progress = minf(truck_progress + STEP / TRUCK_TRAVEL_SECONDS, 1.0)
		if truck_progress >= 1.0:
			_try_arrive()
	elif truck_state == "blocked":
		_try_arrive()
	if plan_active and not plan_complete and not powered:
		status_text = "电力不足：补充能源块或接通发电机；在产进度已暂停。"
	state_changed.emit()


func _pump_lane(lane: String) -> void:
	if not bool(built.get(str(LANE_MODULE[lane]), false)):
		return
	var cargo: Array = packets[lane] as Array
	var destination := str(LANE_TO[lane])
	for i in range(cargo.size() - 1, -1, -1):
		var packet := cargo[i] as Dictionary
		packet["progress"] = minf(float(packet["progress"]) + STEP / BELT_TRAVEL_SECONDS, 1.0)
		if float(packet["progress"]) < 1.0:
			continue
		var kind := str(packet["kind"])
		var units := int(packet["units"])
		if service.room_of(destination, kind) + 0.0001 < float(units):
			status_text = "%s出口堵塞：下游库存已满。" % lane_name(lane)
			continue
		# 厂内机械转移不模拟玩家搬运交互；留空形态让服务按配方/库容结算。
		var form := ""
		var put := service.submit(destination, kind, float(units), "产线输送", form)
		if int(put) == units:
			var arrived := delivered[lane] as Dictionary
			arrived[kind] = int(arrived.get(kind, 0)) + units
			cargo.remove_at(i)
		else:
			status_text = "%s出口堵塞：目标站点拒收。" % lane_name(lane)
	if cargo.size() >= BELT_PACKET_LIMIT:
		return
	var source := str(LANE_FROM[lane])
	var required: Dictionary
	match lane:
		"raw": required = raw_required
		"mat": required = mat_required
		_: required = {goal: output_required}
	var counters := withdrawn[lane] as Dictionary
	for kind in required.keys():
		var left := int(required[kind]) - int(counters.get(kind, 0))
		if left <= 0:
			continue
		var batch := mini(left, 5)
		if lane == "crate":
			batch = LogiMats.crate_size(str(kind))
		if service.stock_of(source, str(kind)) + 0.0001 < float(batch):
			continue
		var form := ""
		var got := service.withdraw(source, str(kind), float(batch), "产线输送", form)
		if int(got) != batch:
			if got > 0.0:
				service.submit(source, str(kind), got, "输送回滚", form)
			continue
		counters[kind] = int(counters.get(kind, 0)) + batch
		cargo.append({"id": _packet_id, "kind": str(kind), "units": batch,
			"progress": 0.0, "lane": lane})
		_packet_id += 1
		return


func _try_arrive() -> void:
	if service.room_of(AutomationLabService.FRONT_BASE, truck_kind) + 0.0001 < float(truck_units):
		truck_state = "blocked"
		status_text = "卡车已到前线，但基地仓库满了，正在等待卸货。"
		return
	var got := service.submit(AutomationLabService.FRONT_BASE, truck_kind,
		float(truck_units), "前线交付", "crate")
	if int(got) != truck_units:
		truck_state = "blocked"
		status_text = "卡车已到前线，但基地拒收，货物仍在车上。"
		return
	truck_units = 0
	truck_state = "arrived"
	delivery_complete = true
	_say("前线已收到整箱补给。兵员补给需单独运送，才能增加本队复活次数。")


func lane_name(lane: String) -> String:
	match lane:
		"raw": return "原料带"
		"mat": return "材料带"
		"crate": return "成品带"
	return lane


func packets_of(lane: String) -> Array:
	return (packets.get(lane, []) as Array).duplicate(true)


func _say(text: String) -> void:
	status_text = text
	notice.emit(text)
	state_changed.emit()
