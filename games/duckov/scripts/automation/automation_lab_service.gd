class_name AutomationLabService
extends LogiServiceV2
## 独立体验场景里的后勤 v2 服务。站点、配方、库存和订单仍由 LogiServiceV2 结算。
## 这里只把原有生产 tick 接到产线电网，并为教程准备一套可重置的真实站点。

const FIELD_SCRAP := "aut_field_scrap"
const FIELD_ORE := "aut_field_ore"
const FIELD_CELL := "aut_field_cell"
const REFINERY := "aut_refinery"
const FACTORY := "aut_factory"
const DEPOT := "aut_depot"
const FRONT_BASE := "aut_front_base"

var production_powered := false


func _ready() -> void:
	auto_spawn = false
	super._ready()
	# 由 AutomationLine 以固定步长调用，避免服务自身和产线各结算一次。
	set_process(false)
	register_site(FIELD_SCRAP, LogiSitesV2.ROLE_FIELD, {"zone": "cache", "kind": "scrap"})
	register_site(FIELD_ORE, LogiSitesV2.ROLE_FIELD, {"zone": "front", "kind": "ore"})
	register_site(FIELD_CELL, LogiSitesV2.ROLE_FIELD, {"zone": "front", "kind": "cell"})
	register_site(REFINERY, LogiSitesV2.ROLE_REFINERY, {"zone": "safe"})
	register_site(FACTORY, LogiSitesV2.ROLE_FACTORY, {"zone": "safe"})
	register_site(DEPOT, LogiSitesV2.ROLE_DEPOT, {"zone": "safe"})
	register_site(FRONT_BASE, LogiSitesV2.ROLE_BASE, {"zone": "front"})
	reset_demo()


func tick(delta: float) -> void:
	if not enabled:
		return
	_clock += delta
	_tick_fields(delta)
	if production_powered:
		_tick_production(delta)
	# 后勤订单到期不依赖本地工业园电网；前线基地不再按时间消耗。
	_tick_orders(delta)
	_tick_bases(delta)


func reset_demo() -> void:
	production_powered = false
	LogiMats.set_num("scale", "auto_on", 0.0)
	LogiMats.set_num("scale", "start_stock_min", 12.0)
	_orders.clear()
	_next_order = 1
	_garrison_accum = 0.0
	reset_all()
	# 体验场景仍展示整箱弹药交付；新规则下它不再决定前线复活状态。
	_add(FRONT_BASE, "ammo", -stock_of(FRONT_BASE, "ammo"))
	# 体验场景的初始仓储，不计入玩家产线产出。
	submit(DEPOT, "energy", 4.0, "初始库存")
	submit(DEPOT, "fuel", 5.0, "初始库存", "liquid")
