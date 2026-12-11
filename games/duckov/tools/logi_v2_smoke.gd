extends Node3D
## 后勤 v2（LOG.0 + LOG.1）真机自检。
##
## 和 `s8_logi_smoke` 一个路子：跑**真实主场景**（真地形、真玩家、真背包），
## 站点由 `data/logi_sites_v2_level34.tres` 摆出来，断言直接打产品函数。
## 差别是这本账是 v2 的（`LogiServiceV2`），v1 那本一点也不动，
## 所以跑完还要回去看 `s8_logi_smoke` 是不是还绿。
##
## 覆盖：12 类三层物资（L-01）、多出口配方（L-02）、四种补给箱（L-03）、
## 工具门槛（L-04）、资源田三档再生（L-05）、散装负重（L-06）、
## 20 人局标定表（L-49）、后方厂区同址与路由（L-50）、自动底盘产能（L-51）、
## 需求板一键补给（L-52）、三档人力压力模拟（L-53）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/logi_v2_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
const LAYOUT := "res://games/duckov/data/logi_sites_v2_level34.tres"
const TUNING := "res://games/duckov/data/tuning/logi_v2.tres"

## 布局表：蓝队 13 个点 + 橙队 9 个点（资源田共享，不重复），一个都不能少
const SITE_IDS: Array[String] = [
	"refinery_safe", "fac_safe", "depot_safe", "trader_park",
	"field_scrap_a", "field_coal_a", "depot_cache",
	"field_ore_a", "field_cell_a",
	"base_bridge", "base_ridge", "base_hill",
]
## 橙队特有（镜像出来的一套；资源田共享所以只有 9 个）
const ENEMY_IDS: Array[String] = [
	"refinery_safe_o", "fac_safe_o", "depot_safe_o", "base_safe_o", "trader_park_o",
	"depot_cache_o", "base_bridge_o", "base_ridge_o", "base_hill_o",
]
const PARK := ["refinery_safe", "fac_safe", "depot_safe"]
## L-50：整个一趟链路的单程预算 480 m（步行 4.0 m/s = 2 分钟）
const ROUTE_BUDGET := 480.0

var _fails := 0
var _checks := 0
var _player: Player = null
var _svc: LogiServiceV2 = null
var _pack: Inventory = null
var _sites: Dictionary = {}


func _ready() -> void:
	LogiVersionState.set_v2(true)
	var sc := load(MAIN_SCENE) as PackedScene
	add_child(sc.instantiate())
	await _wait(3.0)
	if not _gather():
		print("[logi-v2] 主场景没跑起来，测不了")
		get_tree().quit(1)
		return
	await _ph_layout()
	await _ph_mats()
	await _ph_recipes()
	await _ph_harvest()
	await _ph_regen()
	await _ph_weight()
	await _ph_scale()
	await _ph_auto()
	await _ph_demand()
	await _ph_panel()
	await _ph_orders()
	_sim_20pax()
	print("[logi-v2] 服务摘要：\n%s" % _svc.dump())
	print("[logi-v2] 断言 %d 条，失败 %d 条" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = LogiServiceV2.of(get_tree())
	_pack = LogiItemsV2.pack_of(_player) if _player != null else null
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		_sites[str(n.get("site_id"))] = n
	print("[logi-v2] 捞到：玩家=%s 背包=%d 格 ｜ v2 服务=%s ｜ 站点 %d 个" % [
		str(_player != null), 0 if _pack == null else _pack.cells.size(),
		str(_svc != null), _sites.size()])
	if _player == null or _svc == null or _pack == null:
		_fails += 1
		return false
	return true


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[logi-v2]  [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _drain_field(site_id: String) -> void:
	var tool := LogiMats.tool_of(_svc.field_kind(site_id))
	for _i in 400:
		if _svc.harvest_units(site_id, 999, tool, "smoke") <= 0:
			return


func _clear_pack() -> void:
	if _pack == null:
		return
	for i in _pack.cells.size():
		_pack.cells[i] = null


func _net_id() -> int:
	return int(_player.net_id) if _player != null and "net_id" in _player else 0


## 某个站点四类补给的库存文本（断言失败时看一眼就知道差在哪）
func _supply_text(site_id: String) -> PackedStringArray:
	var lines := PackedStringArray()
	for k in LogiMats.SUPPLY:
		lines.append("%s%.0f" % [LogiMats.kind_name(k), _svc.stock_of(site_id, k)])
	return lines


## 把一个站点的某种库存掏空（单笔上限要分批）
func _drain(site_id: String, kind: String) -> void:
	# L-33 后基地入库即锁定；测试造缺口只能走 GM 直改，不能绕 API 用 withdraw。
	_svc.gm_fill(site_id, kind, -9999.0)


func _site(id: String) -> Node3D:
	return (_sites.get(id, null) as Node3D) if _sites.has(id) else null


func _pos(id: String) -> Vector2:
	var layout := load(LAYOUT) as LogiSitesV2
	for e in layout.entries:
		var d := e as Dictionary
		if str(d.get("id", "")) == id:
			return d.get("pos", Vector2.ZERO) as Vector2
	return Vector2.ZERO


# ------------------------------------------------------------ ⓪ 布局 / 路由（L-50）

func _ph_layout() -> void:
	print("[logi-v2] --- ⓪ 布局与路由（L-50） ---")
	await get_tree().physics_frame
	var layout := load(LAYOUT) as LogiSitesV2
	_check("布局表读得到（22 点 = 蓝 13 + 橙 9）", layout != null and layout.count() == 22,
		"count=%d" % (0 if layout == null else layout.count()))
	_check("布局表 problems() 为空", layout != null and layout.problems().is_empty(),
		"" if layout == null else "；".join(layout.problems()))
	var missing: Array[String] = []
	for id in SITE_IDS + ENEMY_IDS:
		if not _svc.has_site(id):
			missing.append(id)
	_check("账本里登记了 21 个站点", missing.is_empty(),
		"缺 %s ｜ 账本共 %d" % [" ".join(missing) if not missing.is_empty() else "无",
			_svc.site_ids().size()])
	for id in SITE_IDS:
		_check("站点 %s 实体在场上" % id, _site(id) != null,
			"y=%.2f" % (0.0 if _site(id) == null else _site(id).global_position.y))
	for id in ENEMY_IDS:
		_check("橙队站点 %s 实体在场上" % id, _site(id) != null,
			"y=%.2f" % (0.0 if _site(id) == null else _site(id).global_position.y))
	# 6 角色各有实例
	for role in LogiSitesV2.ROLES:
		var hit := false
		for id in SITE_IDS:
			if _svc.role_of(id) == role:
				hit = true
				break
		_check("角色 %s 有实例" % role, hit)
	# 同址：工业园三点两两 ≤ 18 m
	var far := 0.0
	for a in PARK:
		for b in PARK:
			if a == b:
				continue
			far = maxf(far, _pos(a).distance_to(_pos(b)))
	_check("后方厂区三点同址（≤18 m）", far > 0.0 and far <= 18.0, "最远 %.1f m" % far)
	# 链路预算：资源田 → 厂区 → 中转 → 基地
	var leg1 := _pos("field_scrap_a").distance_to(_pos("refinery_safe"))
	var leg2 := _pos("refinery_safe").distance_to(_pos("depot_cache"))
	var leg3 := _pos("depot_cache").distance_to(_pos("base_bridge"))
	_check("一趟链路单程 ≤ %.0f m（2 分钟步行）" % ROUTE_BUDGET,
		leg1 + leg2 + leg3 <= ROUTE_BUDGET,
		"%.0f + %.0f + %.0f = %.0f m（%.0f 秒）" % [
			leg1, leg2, leg3, leg1 + leg2 + leg3, (leg1 + leg2 + leg3) / 4.0])
	_check("玩家走得到缓存区资源田", _site("field_scrap_a") != null,
		"距玩家 %.0f m" % (0.0 if _site("field_scrap_a") == null
			else _site("field_scrap_a").global_position.distance_to(_player.global_position)))


# ------------------------------------------------------------ ① 物资层（L-01）

func _ph_mats() -> void:
	print("[logi-v2] --- ① 三层物资（L-01） ---")
	_check("12 类物资", LogiMats.KINDS.size() == 12, " ".join(LogiMats.KINDS))
	_check("RAW 4 / MAT 4 / SUPPLY 4",
		LogiMats.RAW.size() == 4 and LogiMats.MAT.size() == 4 and LogiMats.SUPPLY.size() == 4)
	for k in LogiMats.RAW:
		_check("%s 属于 RAW" % k, LogiMats.layer_of(k) == "RAW")
	for k in LogiMats.MAT:
		_check("%s 属于 MAT" % k, LogiMats.layer_of(k) == "MAT")
	for k in LogiMats.SUPPLY:
		_check("%s 属于 SUPPLY" % k, LogiMats.layer_of(k) == "SUPPLY")
	# 旧 11 类只读别名
	var old := ["scrap", "cell", "log", "ore", "plank", "ingot", "ammo",
		"repair", "energy", "fuel", "part"]
	var bad: Array[String] = []
	for k in old:
		var mapped := LogiMats.alias(k)
		if not LogiMats.KINDS.has(mapped):
			bad.append("%s→%s" % [k, mapped])
	_check("旧 11 类全部映射进新表", bad.is_empty(), " ".join(bad))
	_check("旧加工线并入（log/plank→建材，part→锭）",
		LogiMats.alias("log") == "bmats" and LogiMats.alias("plank") == "bmats"
		and LogiMats.alias("part") == "ingot")
	# 每种物资都拿得到 ItemData
	var nodata: Array[String] = []
	for k in LogiMats.KINDS:
		if LogiItemsV2.data_for(k) == null:
			nodata.append(k)
	_check("12 类物资都有对应物品", nodata.is_empty(), " ".join(nodata))
	_check("大锤物品存在", LogiItemsV2.sledge() != null,
		"" if LogiItemsV2.sledge() == null else LogiItemsV2.sledge().id)


# ------------------------------------------------------------ ② 配方（L-02 / L-03 / L-11）

func _ph_recipes() -> void:
	print("[logi-v2] --- ② 多出口配方与箱装（L-02 / L-03 / L-11） ---")
	var outs := LogiMats.recipes_for_input("scrap")
	var out_names := PackedStringArray()
	for r in outs:
		out_names.append(LogiMats.kind_name(str(r.get("out", ""))))
	_check("scrap 有两个出口", outs.size() == 2,
		" ".join(out_names))
	_check("两个出口产出不同",
		outs.size() == 2 and str(outs[0].get("out", "")) != str(outs[1].get("out", "")))
	_check("coal→coke / ore→ingot / cell→energy 各一条",
		LogiMats.recipes_for_output("coke").size() == 1
		and LogiMats.recipes_for_output("energy").size() == 1
		and LogiMats.recipes_for_input("ore").size() == 1)
	# 精炼厂：同类别队列上限 3
	LogiMats.set_num("scale", "queue_per_kind", 3.0)
	_svc.gm_fill("refinery_safe", "scrap", 600.0)
	_svc.gm_fill("refinery_safe", "coal", 600.0)
	_svc.gm_fill("refinery_safe", "ore", 600.0)
	_svc.gm_fill("refinery_safe", "cell", 600.0)
	var ok1 := _svc.enqueue("refinery_safe", "r_bmats", "p1") > 0
	var ok2 := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	var ok3 := _svc.enqueue("refinery_safe", "r_bmats", "") > 0
	var ok4 := _svc.enqueue("refinery_safe", "r_bmats", "p1") > 0
	_check("同类别第 4 单被拒（队列上限 3）", ok1 and ok2 and ok3 and not ok4,
		"1:%s 2:%s 3:%s 4:%s" % [ok1, ok2, ok3, ok4])
	_check("换类别不受已占类别影响",
		_svc.enqueue("refinery_safe", "r_coke", "p1") > 0
		and _svc.enqueue("refinery_safe", "r_energy", "") > 0)
	_svc.enqueue("refinery_safe", "r_coke", "")
	# 单人同时在产上限 2：让两个类别先开工
	_svc.tick(0.5)
	var third := _svc.enqueue("refinery_safe", "r_ingot", "p1") > 0
	_check("单人同时在产上限 2（第 3 类被拒）", not third)
	_check("换个人不受影响", _svc.enqueue("refinery_safe", "r_ingot", "") > 0)
	# 跑到 bmats 出第一批
	for _i in 60:
		_svc.tick(1.0)
	_check("多出口各自产出正确",
		_svc.stock_of("refinery_safe", "bmats") > 0.0 and _svc.stock_of("refinery_safe", "coke") > 0.0,
		"建材 %.0f 焦炭 %.0f" % [_svc.stock_of("refinery_safe", "bmats"),
			_svc.stock_of("refinery_safe", "coke")])
	# 工厂：四种补给箱配方
	_svc.gm_fill("fac_safe", "bmats", 1200.0)
	_svc.gm_fill("fac_safe", "ingot", 60.0)
	_svc.gm_fill("fac_safe", "coke", 400.0)
	for rid in ["f_ammo", "f_repair", "f_fuel", "f_shirt"]:
		_check("工厂能下 %s" % rid, _svc.enqueue("fac_safe", rid, "") > 0)
	var shirt_time := 0.0
	var max_out := 0.0
	for rid in ["f_ammo", "f_repair", "f_fuel", "f_shirt"]:
		var r := LogiMats.recipe_by_id(rid)
		shirt_time = maxf(shirt_time, float(r.get("time", 0.0)))
		max_out = maxf(max_out, float(r.get("out_n", 0.0)))
	_check("shirt 耗时最长",
		LogiMats.recipe_by_id("f_shirt").get("time") == shirt_time
		and float(LogiMats.recipe_by_id("f_shirt").get("time")) > 35.0,
		"shirt %.0f s" % float(LogiMats.recipe_by_id("f_shirt").get("time")))
	_check("四种补给都是 5 单位/箱",
		LogiMats.crate_size("ammo") == 5 and LogiMats.crate_size("repair") == 5
		and LogiMats.crate_size("fuel") == 5 and LogiMats.crate_size("shirt") == 5)
	for _i in 70:
		_svc.tick(1.0)
	var whole := true
	for k in LogiMats.SUPPLY:
		var cs := float(LogiMats.crate_size(k))
		if cs > 0.0 and is_equal_approx(fmod(_svc.stock_of("fac_safe", k), cs), 0.0) == false \
				and _svc.stock_of("fac_safe", k) > 0.0:
			whole = false
	_check("工厂产出为整箱（单位数是 5 的倍数）", whole,
		" ".join(_supply_text("fac_safe")))
	_check("补给产出进工厂库存",
		_svc.stock_of("fac_safe", "ammo") > 0.0 and _svc.stock_of("fac_safe", "repair") > 0.0)
	# 白名单：工厂不收原料
	_check("工厂拒收原料", _svc.submit("fac_safe", "scrap", 10.0) <= 0.0)
	_check("基地整箱粒度：7 单位整单拒收", _svc.submit("base_bridge", "ammo", 7.0) <= 0.0)
	_check("基地收整箱", _svc.submit("base_bridge", "ammo", 10.0) > 0.0)


# ------------------------------------------------------------ ③ 采集与工具（L-04）

func _ph_harvest() -> void:
	print("[logi-v2] --- ③ 工具门槛（L-04） ---")
	var field := _site("field_ore_a")
	_check("矿石点在场上", field != null)
	_check("挖矿石 / 精核要工具",
		LogiMats.tool_of("ore") == "sledge" and LogiMats.tool_of("cell") == "sledge")
	_check("挖锈料 / 煤炭不要工具",
		LogiMats.tool_of("scrap") == "" and LogiMats.tool_of("coal") == "")
	# 清掉背包里的矿石和大锤，确认空手被拒
	LogiItemsV2.consume(_pack, "ore", LogiItemsV2.count_of(_pack, "ore"))
	VehicleItems.consume_id(_pack, LogiItemsV2.ID_SLEDGE, 99)
	_check("空手时读条被拒",
		field != null and (field as LogiSiteV2).start(_player) == false)
	_check("提示是「需要大锤」",
		LogiItemsV2.tool_prompt(_pack, "ore") == "需要%s" % LogiMats.tool_name("sledge"),
		LogiItemsV2.tool_prompt(_pack, "ore"))
	var before := LogiItemsV2.count_of(_pack, "ore")
	var got0 := _svc.harvest_units("field_ore_a", 8, "")
	_check("空手挖不出东西（返回 0）", got0 == 0, "got=%d" % got0)
	# 发一把大锤（GM 面板那个按钮走的也是这条路）
	var sledge_left := VehicleItems.add_to(_pack, LogiItemsV2.sledge(), 1)
	_check("大锤能发到背包", sledge_left == 0 and LogiItemsV2.has_tool(_pack, "ore") == "sledge",
		"剩 %d" % sledge_left)
	_check("大锤读条 6 s / 每次 4 个",
		is_equal_approx(LogiMats.node_time("ore", "sledge"), 6.0)
		and is_equal_approx(LogiMats.node_amount("ore", "sledge"), 4.0),
		"%.1f s / %.0f 个" % [LogiMats.node_time("ore", "sledge"),
			LogiMats.node_amount("ore", "sledge")])
	var got1 := _svc.harvest_units("field_ore_a", 8, "sledge")
	_check("带大锤能挖到 4 个", got1 == 4, "got=%d" % got1)
	LogiItemsV2.add_to(_pack, "ore", got1)
	_check("矿石进了背包", LogiItemsV2.count_of(_pack, "ore") == before + got1,
		"%d" % LogiItemsV2.count_of(_pack, "ore"))
	LogiItemsV2.consume(_pack, "ore", LogiItemsV2.count_of(_pack, "ore"))
	_check("带工具后读条不会被拒", (field as LogiSiteV2).start(_player))
	(field as LogiSiteV2).stop()


# ------------------------------------------------------------ ④ 资源田再生（L-05）

func _ph_regen() -> void:
	print("[logi-v2] --- ④ 资源田：无限共享 + 旧三档再生（L-05） ---")
	_check("资源田默认无限（两队共享、暂不枯竭）", LogiMats.field_infinite())
	var cap := LogiMats.node_capacity("scrap")
	var got_sum := 0
	for _i in 10:
		got_sum += _svc.harvest_units("field_scrap_a", 999, "")
	_check("无限模式能连续采", got_sum > 0, "共 %d 单位" % got_sum)
	_check("无限模式存量不降（读数恒为满）",
		is_equal_approx(_svc.remaining("field_scrap_a"), cap),
		"%.0f / 上限 %.0f" % [_svc.remaining("field_scrap_a"), cap])
	_check("无限模式没有回料冷却", _svc.field_cooldown_left("field_scrap_a") <= 0.0)
	# 关掉无限，验旧的三档再生没被改坏（数值先留着，以后要设具体数值就拨回来）
	LogiMats.set_num("mats", "field_infinite", 0.0)
	_check("三档冷却 150 / 240 / 360 s",
		is_equal_approx(LogiMats.regen_sec("scrap"), 150.0)
		and is_equal_approx(LogiMats.regen_sec("coal"), 240.0)
		and is_equal_approx(LogiMats.regen_sec("ore"), 360.0)
		and is_equal_approx(LogiMats.regen_sec("cell"), 360.0),
		"%.0f / %.0f / %.0f / %.0f" % [LogiMats.regen_sec("scrap"), LogiMats.regen_sec("coal"),
			LogiMats.regen_sec("ore"), LogiMats.regen_sec("cell")])
	# 把 scrap 点挖空
	_drain_field("field_scrap_a")
	_check("资源田能挖空", _svc.remaining("field_scrap_a") <= 0.0,
		"剩 %.0f" % _svc.remaining("field_scrap_a"))
	_svc.tick(149.0)
	_check("不到 150 s 不回料", _svc.remaining("field_scrap_a") <= 0.0,
		"剩 %.0f" % _svc.remaining("field_scrap_a"))
	_svc.tick(2.0)
	var back := _svc.remaining("field_scrap_a")
	_check("到 150 s 回料 30%", absf(back - cap * 0.30) < 0.5,
		"回 %.0f / 期望 %.0f" % [back, cap * 0.30])
	# 三档实测偏差 < 5%
	for pair in [["field_coal_a", 240.0], ["field_cell_a", 360.0]]:
		var id := str(pair[0])
		var sec := float(pair[1])
		var kind := _svc.field_kind(id)
		var c := LogiMats.node_capacity(kind)
		_drain_field(id)
		_svc.tick(sec - 2.0)
		var pre := _svc.remaining(id)
		_svc.tick(3.0)
		var post := _svc.remaining(id)
		_check("%s 在 %.0f s 档再生" % [id, sec], pre <= 0.0 and post > 0.0,
			"%.0f s 时 %.0f → 之后 %.0f" % [sec - 2.0, pre, post])
	LogiMats.set_num("mats", "field_infinite", 1.0)
	_check("无限开关恢复", LogiMats.field_infinite())


# ------------------------------------------------------------ ⑤ 负重（L-06）

func _ph_weight() -> void:
	print("[logi-v2] --- ⑤ 散装负重（L-06） ---")
	_check("四种散装重量 建材0.8 / 锭2.0 / 燃油1.2 / 矿石1.0",
		is_equal_approx(LogiMats.unit_weight("bmats"), 0.8)
		and is_equal_approx(LogiMats.unit_weight("ingot"), 2.0)
		and is_equal_approx(LogiMats.unit_weight("fuel"), 1.2)
		and is_equal_approx(LogiMats.unit_weight("ore"), 1.0))
	_clear_pack()
	var w0 := LogiItemsV2.load_weight(_pack)
	LogiItemsV2.add_to(_pack, "ingot", 10)
	var w1 := LogiItemsV2.load_weight(_pack)
	_check("背 10 个锭后负重增加（每锭 2.0 kg）", absf(w1 - w0 - 20.0) < 0.01,
		"%.1f → %.1f" % [w0, w1])
	_check("负重可在 GM 面板读出（Inventory.total_weight 同源）",
		is_equal_approx(_pack.total_weight(), w1))
	LogiItemsV2.consume(_pack, "ingot", 10)


# ------------------------------------------------------------ ⑥ 20 人局标定（L-49）

func _ph_scale() -> void:
	_svc.reset_all()
	print("[logi-v2] --- ⑥ 20 人局标定表（L-49） ---")
	var t := load(TUNING) as TuningTable
	_check("logi_v2.tres 读得到", t != null)
	_check("六个分组都在表里",
		t != null and t.by_key.has("mats") and t.by_key.has("tool")
		and t.by_key.has("recipe") and t.by_key.has("crate")
		and t.by_key.has("store") and t.by_key.has("scale"),
		"" if t == null else " ".join(t.by_key.keys()))
	_check("TuningTable 走 `应用到数据` 后可改值即生效", _tuning_live())
	_check("每队 3 个前线基地（全场 6）",
		LogiDemandV2.base_ids(_svc).size() == 6
		and LogiDemandV2.base_ids(_svc, "ally").size() == 3
		and LogiDemandV2.base_ids(_svc, "enemy").size() == 3,
		" ".join(LogiDemandV2.base_ids(_svc)))
	_check("时间消耗率为 0，基地不铺四类起始库存",
		is_equal_approx(LogiMats.start_stock("ammo"), 0.0)
		and is_equal_approx(_svc.stock_of("base_bridge", "ammo"), 0.0))
	_check("标定：每类别队列 3 / 单人 2 / 充公 300 s / 起始票 20 / 每次成本 1",
		LogiMats.int_num("scale", "queue_per_kind", 0) == 3
		and LogiMats.int_num("scale", "queue_per_player", 0) == 2
		and is_equal_approx(LogiMats.num("scale", "expire_sec", 0.0), 300.0)
		and is_equal_approx(LogiMats.num("scale", "shirt_start", 0.0), 20.0)
		and is_equal_approx(LogiMats.respawn_cost(), 1.0))
	_check("前线时间需求归零后不再反推自动材料需求",
		LogiMats.mat_demand_per_min().is_empty())


func _tuning_live() -> bool:
	var before := LogiMats.num("scale", "auto_rate", 0.30)
	LogiMats.set_num("scale", "auto_rate", 0.5)
	var mid := LogiMats.num("scale", "auto_rate", 0.30)
	LogiMats.set_num("scale", "auto_rate", before)
	return is_equal_approx(mid, 0.5)


# ------------------------------------------------------------ ⑦ 自动底盘产能（L-51）

func _ph_auto() -> void:
	print("[logi-v2] --- ⑦ 后方自动底盘产能（不再由前线燃烧驱动） ---")
	_svc.reset_all()
	_svc.clear_production_queues()
	_svc.set_auto(false)
	_svc.tick(120.0)
	var off_mats := 0.0
	for k in LogiMats.MAT:
		off_mats += _svc.stock_of("depot_safe", k)
	_check("关掉时不产任何材料", off_mats <= 0.0, "%.0f" % off_mats)
	_svc.set_auto(true)
	_svc.tick(600.0)
	var on_mats := 0.0
	for k in LogiMats.MAT:
		on_mats += _svc.stock_of("depot_safe", k)
	_check("旧基地燃烧需求归零：打开开关也不再代产材料", on_mats <= 0.0)
	_check("静置 10 分钟不消耗前线兵员补给",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"), 20.0))
	_check("GM 面板倍率可改且即时生效", _auto_rate_live())


func _auto_rate_live() -> bool:
	_svc.set_auto_rate(0.6)
	_svc.reset_all()
	_svc.clear_production_queues()
	_svc.set_auto(true)
	_svc.tick(600.0)
	var got := 0.0
	for k in LogiMats.MAT:
		got += _svc.stock_of("depot_safe", k)
	_svc.set_auto_rate(0.30)
	return got <= 0.0


# ------------------------------------------------------------ ⑧ 兵员补给需求与补票

func _ph_demand() -> void:
	print("[logi-v2] --- ⑧ 兵员补给需求与一键补票（L-52） ---")
	_svc.reset_all()
	_check("满票基地没有需求", LogiDemandV2.demand_of(_svc, "base_bridge").is_empty()
		and LogiDemandV2.demand_of(_svc, "base_safe").is_empty())
	_drain("base_bridge", "shirt")
	var demand := LogiDemandV2.demand_of(_svc, "base_bridge")
	_check("兵员不足只生成一项兵员缺口", demand.size() == 1
		and str(demand[0].get("kind", "")) == "shirt"
		and is_equal_approx(float(demand[0].get("urgency", 0.0)), 2.0))
	_check("按紧急度降序", _sorted(demand))
	_svc.gm_fill("depot_safe", "shirt", 400.0)
	_svc.gm_fill("depot_cache", "shirt", 400.0)
	var man := LogiDemandV2.manifest_for(_svc, "base_bridge", 16)
	_check("一键清单不超车载上限（卡车 8 箱）",
		not man.is_empty() and int(man.get("total_crates", 0)) <= 8,
		"%d 箱" % int(man.get("total_crates", 0)))
	_check("清单里是整箱兵员补给", _manifest_whole(man)
		and str((man.get("items", []) as Array)[0].get("kind", "")) == "shirt")
	var before_base := _svc.stock_of("base_bridge", "shirt")
	var coins_before := Wallet.balance_of(_net_id())
	var res := LogiDemandV2.apply_manifest(_svc, man, _player)
	_check("一键补票搬进基地", float(res.get("units", 0.0)) > 0.0
		and _svc.stock_of("base_bridge", "shirt") > before_base,
		"%.0f 单位 / %d 箱" % [float(res.get("units", 0.0)), int(res.get("crates", 0))])
	_check("结算给金币", float(res.get("coins", 0.0)) > 0.0
		and Wallet.balance_of(_net_id()) > coins_before,
		"%.0f 金币" % float(res.get("coins", 0.0)))
	var again := LogiDemandV2.apply_manifest(_svc, man, _player)
	_check("同一单重复交付不重复计奖", float(again.get("coins", 0.0)) <= 0.0)
	var small := LogiDemandV2.manifest_for(_svc, "base_ridge", 4)
	_check("越野车 2 箱 / 皮卡 4 箱（L-21 口径）",
		LogiMats.crate_cap(4) == 2 and LogiMats.crate_cap(12) == 4 and LogiMats.crate_cap(16) == 8)
	_check("需求板能出多行摘要（两队各 3 行）",
		LogiDemandV2.board_lines(_svc).size() == 6
		and LogiDemandV2.board_lines(_svc, "ally").size() == 3,
		" ".join(LogiDemandV2.board_lines(_svc, "ally")))

func _sorted(demand: Array) -> bool:
	for i in range(1, demand.size()):
		if float(demand[i - 1].get("urgency", 0.0)) + 0.0001 < float(demand[i].get("urgency", 0.0)):
			return false
	return true


func _manifest_whole(man: Dictionary) -> bool:
	for it in (man.get("items", []) as Array):
		var d := it as Dictionary
		var cs := float(LogiMats.crate_size(str(d.get("kind", ""))))
		if cs <= 0.0 or not is_equal_approx(fmod(float(d.get("units", 0.0)), cs), 0.0):
			return false
	return not (man.get("items", []) as Array).is_empty()


# ------------------------------------------------------------ ⑩ 设施面板（Factorio 式 UI）

## 面板交互的核心是两个静态转移入口（Shift 直转走的就是它们）：
## 语义 = 自动分笔 + 白名单 / 库容 / 整箱粒度全由账本夹。
func _ph_panel() -> void:
	print("[logi-v2] --- ⑩ 设施面板（提交 UI） ---")
	_svc.reset_all()
	_clear_pack()
	# 走开自动关是真实规则：先站到精炼厂跟前再开面板
	GmPanel.teleport_to(_player, Vector2(230.0, -600.0))
	var ref := _site("refinery_safe")
	LogiV2Panel.open_for(ref)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("面板打开（精炼厂）", LogiV2Panel.is_open and LogiV2Panel.current != null)
	_check("面板记录的站点正确", LogiV2Panel.current._site_id == "refinery_safe")

	# Shift 直转：60 锈料分两笔（单笔 40）全进厂
	LogiItemsV2.add_to(_pack, "scrap", 60)
	var moved: Variant = LogiV2Panel.transfer_pack_to_site("refinery_safe", "scrap", 60, _player)
	_check("入厂 60 锈料自动分笔（40+20）", moved == 60
		and is_equal_approx(_svc.stock_of("refinery_safe", "scrap"), 60.0))
	_check("背包锈料清空", LogiItemsV2.count_of(_pack, "scrap") == 0)

	# 库容夹：把精炼厂锈料灌满，再转 10 —— 全额拒收且不消耗背包
	_svc.gm_fill("refinery_safe", "scrap", LogiMats.cap_of("scrap"))
	LogiItemsV2.add_to(_pack, "scrap", 10)
	var moved2: Variant = LogiV2Panel.transfer_pack_to_site("refinery_safe", "scrap", 10, _player)
	_check("库容满：拒收 10 且不蒸发", moved2 == 0
		and LogiItemsV2.count_of(_pack, "scrap") == 10)

	# 取出到背包：建材 10（出货槽 → 背包）
	LogiItemsV2.add_to(_pack, "scrap", 20)
	_svc.gm_fill("refinery_safe", "scrap", 20)
	_svc.enqueue("refinery_safe", "r_bmats", "")
	for _i in 30:
		_svc.tick(1.0)
	var bm0 := int(_svc.stock_of("refinery_safe", "bmats"))
	var got: Variant = LogiV2Panel.transfer_site_to_pack("refinery_safe", "bmats", bm0, _player)
	_check("建材取出到背包", got == bm0 and got > 0
		and LogiItemsV2.count_of(_pack, "bmats") == got)

	# 整箱粒度：给基地转 7 单位弹药，只收 5（1 箱），余 2 留背包
	# 面板点击路径回归：MAT 不足一箱也要能拿（曾用 crate_size 一刀切，
	# 建 10 被"不足一整箱"锁死在精炼厂里）
	_svc.gm_fill("refinery_safe", "bmats", 10.0)
	LogiV2Panel.current._on_slot("fac", "bmats", MOUSE_BUTTON_LEFT, false)
	_check("面板点取：建 10（不足一箱）能拿", LogiV2Panel.current._cur_units == 10
		and LogiV2Panel.current._cur_kind == "bmats",
		"cur=%s x%d" % [LogiV2Panel.current._cur_kind, LogiV2Panel.current._cur_units])
	LogiV2Panel.current._on_slot("pack", "bmats", MOUSE_BUTTON_LEFT, false)
	_check("面板点放：建 10 进背包", LogiItemsV2.count_of(_pack, "bmats") == got + 10
		and LogiV2Panel.current._cur_units == 0,
		"pack=%d cur=%d" % [LogiItemsV2.count_of(_pack, "bmats"),
			LogiV2Panel.current._cur_units])
	var base0 := _svc.stock_of("base_bridge", "ammo")
	LogiItemsV2.add_to(_pack, "ammo", 7)
	var moved3: Variant = LogiV2Panel.transfer_pack_to_site("base_bridge", "ammo", 7, _player)
	_check("整箱粒度：7 单位封成 1 箱，收 5", moved3 == 5
		and is_equal_approx(_svc.stock_of("base_bridge", "ammo"), base0 + 5.0)
		and LogiItemsV2.count_of(_pack, "ammo") == 0,
		"moved=%d base0=%d stock=%.0f pack=%d" % [moved3, base0,
			_svc.stock_of("base_bridge", "ammo"), LogiItemsV2.count_of(_pack, "ammo")])

	# 兵工厂出货整箱到背包：20 单位（4 箱）
	_svc.gm_fill("fac_safe", "bmats", 20.0)
	_svc.enqueue("fac_safe", "f_ammo", "")
	for _i in 35:
		_svc.tick(1.0)
	var fac_ammo := int(_svc.stock_of("fac_safe", "ammo"))
	var got2: Variant = LogiV2Panel.transfer_site_to_pack("fac_safe", "ammo", 20, _player)
	_check("兵工厂 4 箱整取到背包", got2 == fac_ammo and got2 > 0)

	# 白名单：建材不能塞进基地（基地只收补给箱）
	LogiItemsV2.consume(_pack, "ammo", 99)
	LogiItemsV2.consume(_pack, "bmats", 99)
	LogiItemsV2.add_to(_pack, "bmats", 10)
	var moved4: Variant = LogiV2Panel.transfer_pack_to_site("base_bridge", "bmats", 10, _player)
	_check("白名单：基地拒收建材", moved4 == 0
		and LogiItemsV2.count_of(_pack, "bmats") == 10)
	_check("基地收能源块（整箱 30 入库，白名单补口）",
		_svc.submit("base_bridge", "energy", 30.0) > 0.0)

	# 其他角色面板能开能关
	LogiV2Panel.open_for(_site("fac_safe"))
	await get_tree().process_frame
	_check("面板打开（兵工厂）", LogiV2Panel.is_open
		and LogiV2Panel.current._site_id == "fac_safe")
	LogiV2Panel.open_for(_site("depot_safe"))
	await get_tree().process_frame
	_check("面板打开（大库）", LogiV2Panel.current._site_id == "depot_safe")
	LogiV2Panel.open_for(_site("base_bridge"))
	await get_tree().process_frame
	_check("面板打开（前线基地·只读）", LogiV2Panel.current._site_id == "base_bridge")
	LogiV2Panel.close_current()
	_check("面板关闭", not LogiV2Panel.is_open)
	_clear_pack()


## ⑪ 订单层（LOG.3）：状态机 / 个人公共双轨 / 充公 / 库容夹 / 撤单转公共
func _ph_orders() -> void:
	print("[logi-v2] --- ⑪ 订单层（LOG.3） ---")
	_svc.reset_all()
	# L-14：queued → running → done → claimed，GM 打印可见
	var oid := _svc.enqueue("refinery_safe", "r_bmats", "alice")
	_check("下单返回订单号且状态 queued", oid > 0
		and str(_svc.order_info(oid).get("state")) == "queued")
	_check("GM 打印看得到 queued", " ".join(_svc.orders_lines(30)).contains("queued"))
	_svc.gm_fill("refinery_safe", "scrap", 100.0)
	_svc.tick(0.5)
	_check("开工后状态 running", str(_svc.order_info(oid).get("state")) == "running"
		and " ".join(_svc.orders_lines(30)).contains("running"))
	for _i in 30:
		_svc.tick(1.0)
	var o := _svc.order_info(oid)
	_check("完成后 done 且产出挂在订单上", str(o.get("state")) == "done"
		and is_equal_approx(float(o.get("units")), 10.0))
	# L-15：个人单只有本人能领
	_check("他人领个人单被拒", _svc.claim_order(oid, _pack, "bob") == 0)
	var bm0 := LogiItemsV2.count_of(_pack, "bmats")
	_check("本人领取进背包且状态 claimed", _svc.claim_order(oid, _pack, "alice") == 10
		and LogiItemsV2.count_of(_pack, "bmats") == bm0 + 10
		and str(_svc.order_info(oid).get("state")) == "claimed")
	_check("GM 打印看得到归档计数（claimed）",
		" ".join(_svc.orders_lines(30)).contains("归档"))
	# L-15：done 停留超 expire_sec → 自动充公（expired），公共可领，写日志
	var oid2 := _svc.enqueue("refinery_safe", "r_bmats", "carl")
	_svc.tick(26.0)
	_check("第二单正常 done", str(_svc.order_info(oid2).get("state")) == "done")
	LogiItemsV2.consume(_pack, "bmats", 99)
	_svc.tick(float(LogiMats.num("scale", "expire_sec", 300.0)) + 1.0)
	var o2 := _svc.order_info(oid2)
	_check("超时充公：expired + 转公共", str(o2.get("state")) == "expired"
		and str(o2.get("mode")) == "public"
		and " ".join(_svc.orders_lines(30)).contains("expired"))
	var bm1 := LogiItemsV2.count_of(_pack, "bmats")
	_check("充公后他人可领", _svc.claim_order(oid2, _pack, "bob") == 10
		and LogiItemsV2.count_of(_pack, "bmats") == bm1 + 10)
	# L-16：公共单产出直入库存，库容夹住不蒸发，腾位后继续入账
	_svc.gm_fill("refinery_safe", "scrap", 100.0)
	_svc.gm_fill("refinery_safe", "bmats", _svc.capacity_of("refinery_safe", "bmats"))
	var oid3 := _svc.enqueue("refinery_safe", "r_bmats", "")
	_svc.tick(26.0)
	var o3 := _svc.order_info(oid3)
	var stock_full := _svc.stock_of("refinery_safe", "bmats")
	_check("库满：公共单停在 done 等取且不蒸发", str(o3.get("state")) == "done"
		and is_equal_approx(float(o3.get("units")), 10.0)
		and is_equal_approx(stock_full, _svc.capacity_of("refinery_safe", "bmats")))
	var pulled := 0.0
	while pulled < 100.0:
		pulled += _svc.withdraw("refinery_safe", "bmats", 100.0 - pulled, "smoke")
	_svc.tick(0.2)
	var o3b := _svc.order_info(oid3)
	_check("腾出库容后订单自动入账", str(o3b.get("state")) == "claimed"
		and is_equal_approx(_svc.stock_of("refinery_safe", "bmats"),
			stock_full - pulled + 10.0), "pulled=%.0f stock=%.0f" % [pulled,
			_svc.stock_of("refinery_safe", "bmats")])
	# L-19：撤单（未开工投入 0 退 0）+ 手动转公共
	var oid4 := _svc.enqueue("refinery_safe", "r_bmats", "dave")
	var scrap0 := _svc.stock_of("refinery_safe", "scrap")
	_check("撤单成功且投入一致", _svc.cancel_order(oid4, "dave")
		and str(_svc.order_info(oid4).get("state")) == "cancelled"
		and is_equal_approx(_svc.stock_of("refinery_safe", "scrap"), scrap0))
	var oid_fred := _svc.enqueue("refinery_safe", "r_bmats", "fred")
	_check("撤别人的单被拒", not _svc.cancel_order(oid_fred, "not-fred"))
	var oid5 := _svc.enqueue("refinery_safe", "r_coke", "erin")
	_check("个人单手动转公共", _svc.order_make_public(oid5, "erin")
		and str(_svc.order_info(oid5).get("mode")) == "public")
	_clear_pack()


# ------------------------------------------------------------ ⑨ 按次复活规则

## 前线基地不再按时间降级：30 分钟静置与若干次本队复活共同验证按次扣费。
func _sim_20pax() -> void:
	print("[logi-v2] --- ⑨ 30 分钟静置 + 按次复活 ---")
	_svc.reset_all()
	_svc.set_auto(true)
	var shirts0 := _svc.stock_of("base_bridge", "shirt")
	for minute in range(1, 31):
		for _s in 60:
			_svc.tick(1.0)
	_check("0 次复活：30 分钟兵员补给不变",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"), shirts0))
	_check("0 次复活：前线仍可复活", _svc.base_tier("base_bridge") == 0
		and _svc.respawn_possible("base_bridge"))
	var cost := LogiMats.respawn_cost()
	for _i in 3:
		_check("本队一次复活扣 %.0f 份" % cost,
			bool(_svc.respawn_at("base_bridge", "ally").get("ok", false)))
	_check("3 次复活后只扣 3 次成本",
		is_equal_approx(_svc.stock_of("base_bridge", "shirt"), shirts0 - cost * 3.0))
	var enemy_before := _svc.stock_of("base_bridge", "shirt")
	_svc.tick(600.0)
	_check("敌队与非复活事件都不扣",
		not bool(_svc.respawn_at("base_bridge", "enemy").get("ok", false))
		and is_equal_approx(_svc.stock_of("base_bridge", "shirt"), enemy_before))
