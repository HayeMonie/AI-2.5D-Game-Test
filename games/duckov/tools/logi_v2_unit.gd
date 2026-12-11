extends Node
## 后勤 v2 的**纯逻辑自检**：不加载 main.tscn，只把 `LogiServiceV2` 摆起来，
## 站点按布局表手写登记，断言直接打 `LogiMats` / `LogiServiceV2` / `LogiDemandV2`。
##
## 为什么要单独一份：真机自检（logi_v2_smoke.tscn）依赖整个主场景能编译能跑，
## 但后勤的数值 / 队列 / 订单这些规则跟场景无关。UI 那层在改的时候（比如有人在
## 重排 HUD）这里照样能跑，后勤自己的回归红线不会被别人的半成品挡住。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/logi_v2_unit.tscn

const SERVICE := "res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"
const LAYOUT := "res://games/duckov/data/logi_sites_v2_level34.tres"
const TUNING := "res://games/duckov/data/tuning/logi_v2.tres"
const PARK := ["refinery_safe", "fac_safe", "depot_safe"]
const ROUTE_BUDGET := 480.0

var _fails := 0
var _checks := 0
var _svc: LogiServiceV2 = null


func _ready() -> void:
	LogiMats.boot()
	var script := load(SERVICE) as Script
	var node := Node.new()
	node.set_script(script)
	node.set("auto_spawn", false)
	add_child(node)
	_svc = node as LogiServiceV2
	var layout := load(LAYOUT) as LogiSitesV2
	if layout == null:
		print("[logi-v2-unit] 读不到布局表")
		get_tree().quit(1)
		return
	for e in layout.entries:
		var d := e as Dictionary
		_svc.register_site(str(d.get("id", "")), str(d.get("role", "")),
			{"zone": str(d.get("zone", "cache")), "kind": str(d.get("kind", "")),
				"faction": str(d.get("faction", ""))})
	_t_l50(layout)
	_t_mats()
	_t_recipes()
	_t_regen()
	_t_scale()
	_t_auto()
	_t_demand()
	_sim()
	print("[logi-v2-unit] 断言 %d 条，失败 %d 条" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[logi-v2-unit] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _pos(layout: LogiSitesV2, id: String) -> Vector2:
	for e in layout.entries:
		var d := e as Dictionary
		if str(d.get("id", "")) == id:
			return d.get("pos", Vector2.ZERO) as Vector2
	return Vector2.ZERO


# ------------------------------------------------------------ L-50 布局 / 路由

func _t_l50(layout: LogiSitesV2) -> void:
	_check("布局表 22 个点 + problems() 为空",
		layout.count() == 22 and layout.problems().is_empty(),
		"；".join(layout.problems()))
	# 两队各一套（每队 9 个专属点），资源田 4 块共享
	var ally := layout.of_faction("ally")
	var enemy := layout.of_faction("enemy")
	var shared := layout.of_faction(LogiSitesV2.FACTION_SHARED)
	_check("每队 9 个专属站点", ally.size() == 9 and enemy.size() == 9,
		"蓝 %d / 橙 %d" % [ally.size(), enemy.size()])
	_check("4 块资源田全图共享", shared.size() == 4
		and shared.all(func(d: Dictionary) -> bool:
			return str(d.get("role", "")) == LogiSitesV2.ROLE_FIELD),
		"共享 %d" % shared.size())
	var far := 0.0
	for a in PARK:
		for b in PARK:
			if a == b:
				continue
			far = maxf(far, _pos(layout, a).distance_to(_pos(layout, b)))
	_check("后方厂区三点同址（≤18 m）", far <= 18.0, "最远 %.1f m" % far)
	var leg1 := _pos(layout, "field_scrap_a").distance_to(_pos(layout, "refinery_safe"))
	var leg2 := _pos(layout, "refinery_safe").distance_to(_pos(layout, "depot_cache"))
	var leg3 := _pos(layout, "depot_cache").distance_to(_pos(layout, "base_bridge"))
	_check("一趟链路单程 ≤ %.0f m" % ROUTE_BUDGET,
		leg1 + leg2 + leg3 <= ROUTE_BUDGET,
		"%.0f + %.0f + %.0f = %.0f m" % [leg1, leg2, leg3, leg1 + leg2 + leg3])
	_check("6 角色各有实例", _roles_ok())


func _roles_ok() -> bool:
	for role in LogiSitesV2.ROLES:
		var hit := false
		for id in _svc.site_ids():
			if _svc.role_of(id) == role:
				hit = true
				break
		if not hit:
			return false
	return true


# ------------------------------------------------------------ L-01 物资层

func _t_mats() -> void:
	_check("12 类三层物资", LogiMats.KINDS.size() == 12
		and LogiMats.RAW.size() == 4 and LogiMats.MAT.size() == 4
		and LogiMats.SUPPLY.size() == 4)
	var bad: Array[String] = []
	for k in ["scrap", "cell", "log", "ore", "plank", "ingot", "ammo",
		"repair", "energy", "fuel", "part"]:
		if not LogiMats.KINDS.has(LogiMats.alias(k)):
			bad.append(k)
	_check("旧 11 类只读别名全覆盖", bad.is_empty(), " ".join(bad))
	var nodata: Array[String] = []
	for k in LogiMats.KINDS:
		if LogiItemsV2.data_for(k) == null:
			nodata.append(k)
	_check("12 类物资都有对应物品", nodata.is_empty(), " ".join(nodata))
	_check("大锤物品存在", LogiItemsV2.sledge() != null)
	# 背包搬运（现造物品按 id 认，不按资源路径）
	var inv := Inventory.new()
	LogiItemsV2.add_to(inv, "bmats", 10)
	_check("建材进背包 10 个", LogiItemsV2.count_of(inv, "bmats") == 10)
	_check("背 10 个建材 = 8 kg（0.8/件）",
		absf(LogiItemsV2.load_weight(inv) - 8.0) < 0.01,
		"%.1f kg" % LogiItemsV2.load_weight(inv))


# ------------------------------------------------------------ L-02 / L-03 / L-11

func _t_recipes() -> void:
	var outs := LogiMats.recipes_for_input("scrap")
	_check("scrap 双出口且产出不同", outs.size() == 2
		and str(outs[0].get("out", "")) != str(outs[1].get("out", "")))
	LogiMats.set_num("scale", "queue_per_kind", 3.0)
	for k in LogiMats.RAW:
		_svc.gm_fill("refinery_safe", k, LogiMats.cap_of(k))
	var ok1 := _svc.enqueue("refinery_safe", "r_bmats", "p1") > 0
	var ok2 := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	var ok3 := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	var ok4 := _svc.enqueue("refinery_safe", "r_bmats", "p1") > 0
	_check("同类别队列上限 3", ok1 and ok2 and ok3 and not ok4)
	_check("换类别不受已占类别影响",
		_svc.enqueue("refinery_safe", "r_coke", "p1") > 0
		and _svc.enqueue("refinery_safe", "r_energy", "") > 0)
	_svc.enqueue("refinery_safe", "r_coke", "")
	_svc.tick(0.5)
	_check("单人同时在产上限 2（第 3 类被拒）",
		not (_svc.enqueue("refinery_safe", "r_ingot", "p1") > 0))
	_check("换个人不受限制", _svc.enqueue("refinery_safe", "r_ingot", "") > 0)
	for _i in 60:
		_svc.tick(1.0)
	_check("多出口各自产出正确（建材 / 焦炭 / 锭 / 能源块）",
		_svc.stock_of("refinery_safe", "bmats") > 0.0 and _svc.stock_of("refinery_safe", "coke") > 0.0
		and _svc.stock_of("refinery_safe", "ingot") > 0.0 and _svc.stock_of("refinery_safe", "energy") > 0.0,
		"建材 %.0f 焦炭 %.0f 锭 %.0f 能源块 %.0f" % [
			_svc.stock_of("refinery_safe", "bmats"), _svc.stock_of("refinery_safe", "coke"),
			_svc.stock_of("refinery_safe", "ingot"), _svc.stock_of("refinery_safe", "energy")])
	# 工厂四种补给箱
	for k in LogiMats.MAT:
		_svc.gm_fill("fac_safe", k, LogiMats.cap_of(k))
	for rid in ["f_ammo", "f_repair", "f_fuel", "f_shirt"]:
		_check("工厂能下 %s" % rid, _svc.enqueue("fac_safe", rid, "") > 0)
	_check("shirt 耗时最长（60 s）",
		float(LogiMats.recipe_by_id("f_shirt").get("time")) == 60.0)
	for _i in 70:
		_svc.tick(1.0)
	var whole := true
	var any := false
	for k in LogiMats.SUPPLY:
		var v := _svc.stock_of("fac_safe", k)
		if v <= 0.0:
			continue
		any = true
		if not is_equal_approx(fmod(v, float(LogiMats.crate_size(k))), 0.0):
			whole = false
	var fac_lines := PackedStringArray()
	for k in LogiMats.SUPPLY:
		fac_lines.append("%s%.0f" % [LogiMats.kind_name(k), _svc.stock_of("fac_safe", k)])
	_check("工厂产出整箱（每箱 5 单位）", any and whole, " ".join(fac_lines))
	_check("白名单：工厂拒收原料 / 基地拒收非整箱",
		_svc.submit("fac_safe", "scrap", 10.0) <= 0.0
		and _svc.submit("base_bridge", "ammo", 7.0) <= 0.0
		and _svc.submit("base_bridge", "ammo", 10.0) > 0.0)


# ------------------------------------------------------------ L-04 / L-05

func _t_regen() -> void:
	_check("工具门槛：矿石 / 精核要大锤，锈料 / 煤炭不要",
		LogiMats.tool_of("ore") == "sledge" and LogiMats.tool_of("cell") == "sledge"
		and LogiMats.tool_of("scrap") == "" and LogiMats.tool_of("coal") == "")
	_check("大锤读条 6 s / 每次 4 个",
		is_equal_approx(LogiMats.node_time("ore", "sledge"), 6.0)
		and is_equal_approx(LogiMats.node_amount("ore", "sledge"), 4.0))
	var before := _svc.harvest_units("field_ore_a", 8, "")
	_check("空手挖不出东西", before == 0)
	_check("带大锤挖 4 个", _svc.harvest_units("field_ore_a", 8, "sledge") == 4)
	# 默认无限：资源田两队共享、暂不枯竭
	var ore_cap := LogiMats.node_capacity("ore")
	for _i in 6:
		_svc.harvest_units("field_ore_a", 999, "sledge")
	_check("无限模式：连续采存量不降",
		is_equal_approx(_svc.remaining("field_ore_a"), ore_cap),
		"%.0f / 上限 %.0f" % [_svc.remaining("field_ore_a"), ore_cap])
	_check("无限模式：没有回料冷却", _svc.field_cooldown_left("field_ore_a") <= 0.0)
	LogiMats.set_num("mats", "field_infinite", 0.0)
	_check("三档再生 150 / 240 / 360 s",
		is_equal_approx(LogiMats.regen_sec("scrap"), 150.0)
		and is_equal_approx(LogiMats.regen_sec("coal"), 240.0)
		and is_equal_approx(LogiMats.regen_sec("ore"), 360.0)
		and is_equal_approx(LogiMats.regen_sec("cell"), 360.0))
	for pair in [["field_scrap_a", 150.0], ["field_coal_a", 240.0], ["field_cell_a", 360.0]]:
		var id := str(pair[0])
		var sec := float(pair[1])
		_drain(id)
		_svc.tick(sec - 2.0)
		var pre := _svc.remaining(id)
		_svc.tick(3.0)
		var post := _svc.remaining(id)
		var cap := LogiMats.node_capacity(_svc.field_kind(id))
		_check("%s 在 %.0f s 档再生 30%%" % [id, sec],
			pre <= 0.0 and absf(post - cap * 0.30) < 0.5,
			"%.0f s 时 %.0f → %.0f" % [sec - 2.0, pre, post])
	LogiMats.set_num("mats", "field_infinite", 1.0)


func _drain(site_id: String) -> void:
	var tool := LogiMats.tool_of(_svc.field_kind(site_id))
	for _i in 400:
		if _svc.harvest_units(site_id, 999, tool, "unit") <= 0:
			return


# ------------------------------------------------------------ L-06 / L-49

func _t_scale() -> void:
	_svc.reset_all()
	_check("散装重量 建材0.8 / 锭2.0 / 燃油1.2 / 矿石1.0",
		is_equal_approx(LogiMats.unit_weight("bmats"), 0.8)
		and is_equal_approx(LogiMats.unit_weight("ingot"), 2.0)
		and is_equal_approx(LogiMats.unit_weight("fuel"), 1.2)
		and is_equal_approx(LogiMats.unit_weight("ore"), 1.0))
	var t := load(TUNING) as TuningTable
	_check("logi_v2.tres 读得到（6 个分组）", t != null and t.by_key.has("mats")
		and t.by_key.has("tool") and t.by_key.has("recipe") and t.by_key.has("crate")
		and t.by_key.has("store") and t.by_key.has("scale"))
	LogiMats.set_num("scale", "auto_rate", 0.5)
	var live := is_equal_approx(LogiMats.num("scale", "auto_rate"), 0.5)
	LogiMats.set_num("scale", "auto_rate", 0.30)
	_check("面板改值即时生效", live)
	_check("每队 3 个前线基地（全场 6）",
		LogiDemandV2.base_ids(_svc).size() == 6
		and LogiDemandV2.base_ids(_svc, "ally").size() == 3
		and LogiDemandV2.base_ids(_svc, "enemy").size() == 3)
	_check("基地不铺时间消耗库存，只铺兵员补给",
		is_equal_approx(LogiMats.start_stock("ammo"), 0.0)
		and is_equal_approx(_svc.stock_of("base_bridge", "shirt"), 20.0)
		and is_equal_approx(_svc.stock_of("base_bridge", "ammo"), 0.0))
	_check("标定：队列 3 / 单人 2 / 充公 300 s / 起始票 20 / 每次成本 1",
		LogiMats.int_num("scale", "queue_per_kind") == 3
		and LogiMats.int_num("scale", "queue_per_player") == 2
		and is_equal_approx(LogiMats.num("scale", "expire_sec"), 300.0)
		and is_equal_approx(LogiMats.num("scale", "shirt_start"), 20.0)
		and is_equal_approx(LogiMats.respawn_cost(), 1.0))
	var need := LogiMats.mat_demand_per_min()
	_check("前线时间消耗归零后不再反推材料需求", need.is_empty())


# ------------------------------------------------------------ L-51 自动底盘产能

func _t_auto() -> void:
	_svc.reset_all()
	_svc.clear_production_queues()
	_svc.set_auto(false)
	_svc.tick(120.0)
	var off_mats := 0.0
	for k in LogiMats.MAT:
		off_mats += _svc.stock_of("depot_safe", k)
	_check("旧基地燃烧需求归零，自动底盘不再代产材料", off_mats <= 0.0
		and LogiMats.auto_mat_per_min().is_empty())
	_svc.set_auto(true)
	_svc.tick(600.0)
	_check("时间推进不产材料、不烧前线兵员补给",
		LogiMats.num("scale", "shirt_start") == _svc.stock_of("base_bridge", "shirt"))


# ------------------------------------------------------------ L-52 兵员补给需求

func _t_demand() -> void:
	_svc.reset_all()
	_check("满票基地没有需求", LogiDemandV2.demand_of(_svc, "base_bridge").is_empty()
		and LogiDemandV2.demand_of(_svc, "base_safe").is_empty())
	_svc.gm_fill("base_bridge", "shirt", -9999.0)
	var demand := LogiDemandV2.demand_of(_svc, "base_bridge")
	_check("兵员不足只生成兵员补给缺口", demand.size() == 1
		and str(demand[0].get("kind", "")) == "shirt",
		"%d 项" % demand.size())
	_check("需求板按队过滤且只列兵员缺口",
		LogiDemandV2.board_lines(_svc).size() == 6
		and LogiDemandV2.board_lines(_svc, "ally").size() == 3)
	_svc.gm_fill("depot_safe", "shirt", LogiMats.cap_of("shirt"))
	_svc.gm_fill("depot_cache", "shirt", LogiMats.cap_of("shirt"))
	var man := LogiDemandV2.manifest_for(_svc, "base_bridge", 16)
	_check("清单只装兵员补给且不超卡车 8 箱",
		not man.is_empty() and int(man.get("total_crates", 0)) <= 8
		and str((man.get("items", []) as Array)[0].get("kind", "")) == "shirt",
		"%d 箱" % int(man.get("total_crates", 0)))
	var before := _svc.stock_of("base_bridge", "shirt")
	var res := LogiDemandV2.apply_manifest(_svc, man, null)
	_check("一键补兵员票搬进基地", float(res.get("units", 0.0)) > 0.0
		and _svc.stock_of("base_bridge", "shirt") > before)
	_check("结算金额按紧急度放大", float(res.get("coins", 0.0)) > 0.0)
	_check("同一单重复交付不重复计奖",
		float(LogiDemandV2.apply_manifest(_svc, man, null).get("coins", 0.0)) <= 0.0)
	_check("越野 2 / 皮卡 4 / 卡车 8 箱",
		LogiMats.crate_cap(4) == 2 and LogiMats.crate_cap(12) == 4 and LogiMats.crate_cap(16) == 8)


# ------------------------------------------------------------ 按次复活标定

## 前线基地不再按时间降级；连续 30 分钟不复活，兵员补给和可用状态保持不变。
func _sim() -> void:
	print("[logi-v2-unit] --- 30 分钟静置 + 按次复活 ---")
	_svc.reset_all()
	_svc.set_auto(true)
	var shirts0 := _svc.stock_of("base_bridge", "shirt")
	for minute in range(1, 31):
		for _s in 60:
			_svc.tick(1.0)
	_check("0 次复活：30 分钟兵员补给不变",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"), shirts0))
	_check("0 次复活：前线保持可复活", _svc.base_tier("base_bridge") == 0
		and _svc.respawn_possible("base_bridge"))
	var cost := LogiMats.respawn_cost()
	for _i in 3:
		_check("本队一次复活扣 %.0f 份" % cost,
			bool(_svc.respawn_at("base_bridge", "ally").get("ok", false)))
	_check("3 次本队复活后只扣 3 次成本",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"), shirts0 - cost * 3.0))
	var enemy_before := _svc.stock_of("base_bridge", "shirt")
	_svc.tick(600.0)
	_check("敌队与非复活事件都不扣",
		not bool(_svc.respawn_at("base_bridge", "enemy").get("ok", false))
		and is_equal_approx(_svc.stock_of("base_bridge", "shirt"), enemy_before))
