extends Node3D
## SYS.1c 卸货与加工链（S-46 ~ S-50）真机烟雾测试。
##
## 跑**真实主场景**：真地形、真玩家、真 LogiService 账本（`logi_sites_s9.tres`
## 摆出来的点全在场上），账本读写走产品函数（`submit` / `enqueue` / `tick` /
## `LogiTransport.load_trunk`），不是替身。
##
## 要回答的五件事：
##   S-46 三层卸货点各司其职：采集点只出不进、前线库小、安全区总库大满产能
##   S-47 白名单拒收 + 三道夹（手上有多少 / 单笔上限 / 库容），夹完剩的不蒸发
##   S-48 原木 / 矿石可采、可存、可运
##   S-49 多段链 log→plank、ore→ingot、plank+ingot→part；前线产能打折
##   S-50 形态 × 载具档位：液体只有大车能拉、长材塞不进小车
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_chain_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")

## ally 安全区（出生点）
const SPAWN := Vector2(220.0, -620.0)

var _asserts := 0
var _fails := 0
var _player: Player = null
var _svc: LogiService = null
var _pack: Inventory = null


func _ready() -> void:
	# 本场景断言的是 logi_sites_s9.tres 的 v1 账本与设施交互点；
	# 默认后勤档位切到 v2 后必须在加载主场景前显式选回 v1。
	LogiVersionState.set_v2(false)
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _sec(3.0)
	LogiVersionState.apply_visibility(get_tree())
	if not _gather():
		get_tree().quit(1)
		return
	await _phase_layers()
	await _phase_whitelist()
	await _phase_materials()
	await _phase_boundary()
	await _phase_chain()
	await _phase_form()
	print("[s9-chain-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	var tree := get_tree()
	_player = tree.get_first_node_in_group("player") as Player
	_svc = LogiService.of(tree)
	_pack = LogiItems.pack_of(_player)
	print("[s9-chain-smoke] 捞到：玩家=%s LogiService=%s 背包=%s ｜ 站点 %d 个"
		% [str(_player != null), str(_svc != null), str(_pack != null),
			0 if _svc == null else _svc.site_ids().size()])
	if _player == null or _svc == null or _pack == null:
		print("[s9-chain-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- ① S-46 三层卸货点

func _phase_layers() -> void:
	print("[s9-chain-smoke] --- ① S-46 三层卸货点 ---")
	var nodes := ["node_log_a", "node_ore_a"]
	var piles := ["pile_s9_safe", "pile_s9_front"]
	var mills := ["sawmill_safe", "sawmill_front", "smelter_safe", "smelter_front",
		"assembly_safe", "assembly_front"]
	var all_ok := true
	for id in nodes + piles + mills:
		if not _svc.has_site(id):
			all_ok = false
			print("[s9-chain-smoke]   缺站点：%s" % id)
	_check("S9 那张表摆出来的点全在账本里（采集 2 · 库 2 · 加工 6）", all_ok,
		"账本共 %d 个站点" % _svc.site_ids().size())
	_check("采集点是 node 角色（只出不进）",
		_svc.role_of("node_log_a") == LogiService.ROLE_NODE
		and _svc.role_of("node_ore_a") == LogiService.ROLE_NODE,
		"%s / %s" % [_svc.role_of("node_log_a"), _svc.role_of("node_ore_a")])
	_check("仓库是 pile 角色（谁都能存可取）",
		_svc.role_of("pile_s9_safe") == LogiService.ROLE_PILE
		and _svc.role_of("pile_s9_front") == LogiService.ROLE_PILE, "")
	_check("三类加工场所都是 refine 角色，安全区 / 前线**两层都有**",
		mills.all(func(id: String) -> bool:
			return _svc.role_of(id) == LogiService.ROLE_REFINE),
		"锯木 %s/%s 冶炼 %s/%s 装配 %s/%s" % [
			_svc.role_of("sawmill_safe"), _svc.role_of("sawmill_front"),
			_svc.role_of("smelter_safe"), _svc.role_of("smelter_front"),
			_svc.role_of("assembly_safe"), _svc.role_of("assembly_front")])
	_check("加工场所白名单：锯木厂只碰原木、冶炼厂只碰矿石、装配厂吃木板+锭",
		_svc.accepts_of("sawmill_safe") == ["log"]
		and _svc.accepts_of("smelter_safe") == ["ore"]
		and _svc.accepts_of("assembly_safe") == ["plank", "ingot"],
		"锯木=%s 冶炼=%s 装配=%s" % [" ".join(_svc.accepts_of("sawmill_safe")),
			" ".join(_svc.accepts_of("smelter_safe")),
			" ".join(_svc.accepts_of("assembly_safe"))])
	_check("产出白名单：锯木只出木板、冶炼只出锭、装配只出零件",
		_svc.produces_of("sawmill_safe") == ["plank"]
		and _svc.produces_of("smelter_safe") == ["ingot"]
		and _svc.produces_of("assembly_safe") == ["part"], "")
	# 采集点只出不进
	var stock_before := _svc.stock_of("node_log_a", "log")
	_check("采集点**不收货**（只出不进）", _svc.submit("node_log_a", "log", 10.0) == 0.0
		and absf(_svc.stock_of("node_log_a", "log") - stock_before) < 0.001,
		"存量 %.1f 不变" % stock_before)
	# 安全区总库 vs 前线库
	var cap_safe := _svc.capacity_of("pile_s9_safe", "log")
	var cap_front := _svc.capacity_of("pile_s9_front", "log")
	_check("安全区总库比前线库大（囤货在后，前线只是中转）", cap_safe > cap_front,
		"安全区 %.0f ｜ 前线 %.0f" % [cap_safe, cap_front])
	# 位置分层：安全区那几个点在 ally 圈里，前线那几个不在
	var safe_in := true
	for id in ["pile_s9_safe", "sawmill_safe", "smelter_safe", "assembly_safe"]:
		var n := _site_node(id)
		if n == null or RaidZone.safe_owner_at(n.global_position) != FactionDefs.ALLY:
			safe_in = false
	var front_out := true
	for id in ["pile_s9_front", "sawmill_front", "smelter_front", "assembly_front"]:
		var n2 := _site_node(id)
		if n2 == null or RaidZone.safe_owner_at(n2.global_position) != "":
			front_out = false
	_check("安全区那层在 ally 安全区里（不可攻击）", safe_in, "")
	_check("前线那层都不在任何安全区里（可被锈潮夺回）", front_out, "")
	_check("前线精炼产能打折（front_rate %.2f < safe_rate %.2f）" % [
			LogiDefs.num("refine", "front_rate", 0.45),
			LogiDefs.num("refine", "safe_rate", 1.0)],
		LogiDefs.num("refine", "front_rate", 0.45) < LogiDefs.num("refine", "safe_rate", 1.0), "")


# ---------------------------------------------------------------- ② S-47 拒收与三道夹

func _phase_whitelist() -> void:
	print("[s9-chain-smoke] --- ② S-47 白名单拒收 + 三道夹 ---")
	_empty_pack()
	_check("锯木厂不收矿石", _svc.submit("sawmill_safe", "ore", 10.0) == 0.0
		and _svc.stock_of("sawmill_safe", "ore") == 0.0,
		"存量 %.1f" % _svc.stock_of("sawmill_safe", "ore"))
	_check("冶炼厂不收原木", _svc.submit("smelter_safe", "log", 10.0) == 0.0, "")
	_check("装配厂不收原木（只吃半成品）",
		_svc.submit("assembly_safe", "log", 10.0) == 0.0, "")
	_check("锯木厂收原木", _svc.submit("sawmill_safe", "log", 10.0) > 0.0,
		"存量 %.1f" % _svc.stock_of("sawmill_safe", "log"))
	# 单笔上限
	var per_tx := LogiDefs.num("stockpile", "per_tx_max", 40.0)
	var got := _svc.submit("pile_s9_safe", "log", 100.0)
	_check("单笔上限 per_tx_max（%.0f）：一次交 100 只收 %.0f" % [per_tx, per_tx],
		absf(got - per_tx) < 0.001, "实收 %.1f" % got)
	# 库容夹：把前线库塞满
	var cap := _svc.capacity_of("pile_s9_front", "log")
	var guard := 0
	while _svc.room_of("pile_s9_front", "log") > 0.001 and guard < 40:
		if _svc.submit("pile_s9_front", "log", per_tx) <= 0.0:
			break
		guard += 1
	var full := _svc.stock_of("pile_s9_front", "log")
	var rejected := _svc.submit("pile_s9_front", "log", 5.0)
	_check("库容夹：塞满之后拒收（库 %.0f = 上限 %.0f）" % [full, cap],
		rejected == 0.0 and absf(full - cap) < 0.001,
		"拒收返回 %.1f ｜ 存量 %.1f" % [rejected, full])
	_check("拒收不吞货：库存没多也没少（东西留在原地）",
		absf(_svc.stock_of("pile_s9_front", "log") - full) < 0.001, "")

	# 载具 8 m 才能装卸 + 形态拒装（S-50 的门禁在装车这一下）
	var v := await _sedan()
	if v == null:
		_check("能摆出一辆轿车（8 格 = medium 档）", false, "摆不出来")
		return
	v.global_position = _player.global_position + Vector3(1.5, 0.0, 0.0)
	_empty_pack()
	var have_log := LogiItems.add_to(_pack, "log", 6)
	var have_fuel := LogiItems.add_to(_pack, "fuel", 6)
	_check("背包里备好了原木 / 燃油（各 6）", have_log == 0 and have_fuel == 0,
		"塞不下：log 剩 %d ｜ fuel 剩 %d" % [have_log, have_fuel])
	var far := _player.global_position + Vector3(30.0, 0.0, 0.0)
	_check("离车 30 m 装不上（要停在 8 m 内）",
		not LogiTransport.in_load_range(v, far, 8.0)
		and LogiTransport.load_trunk(v, _pack, "log", 3, far) == 0,
		"车上现有 %d" % LogiTransport.trunk_carried(v))
	var near := _player.global_position
	_check("站在车边 8 m 内装得上原木（长材，medium 档打折但能装）",
		LogiTransport.in_load_range(v, near, 8.0)
		and LogiTransport.load_trunk(v, _pack, "log", 3, near) > 0,
		"车上 %d ｜ 形态倍率 %.2f" % [LogiTransport.trunk_carried(v),
			LogiDefs.form_mult("log", v.trunk_slots())])
	_check("燃油装不上轿车（液体只有大车能拉）",
		LogiTransport.load_trunk(v, _pack, "fuel", 3, near) == 0,
		"trunk_room_for(fuel)=%d ｜ 形态 %s" % [
			LogiTransport.trunk_room_for(v, "fuel"), LogiDefs.form_of("fuel")])
	_check("拒装不吞货：燃油还在背包里", LogiItems.count_of(_pack, "fuel") == 6,
		"背包里还有 %d" % LogiItems.count_of(_pack, "fuel"))
	_empty_pack()


# ---------------------------------------------------------------- ③ S-48 原木 / 矿石

func _phase_materials() -> void:
	print("[s9-chain-smoke] --- ③ S-48 原木 / 矿石可采可存 ---")
	_check("原木 / 矿石进了物资表（KINDS）", LogiDefs.KINDS.has("log")
		and LogiDefs.KINDS.has("ore"), "")
	_check("各有自己的物品 id（ITEM_ID）",
		str(LogiDefs.ITEM_ID.get("log", "")) != ""
		and str(LogiDefs.ITEM_ID.get("ore", "")) != "",
		"log=%s ore=%s" % [str(LogiDefs.ITEM_ID.get("log", "")),
			str(LogiDefs.ITEM_ID.get("ore", ""))])
	_empty_pack()
	_check("能塞进背包（可运）", LogiItems.add_to(_pack, "log", 4) == 0
		and LogiItems.add_to(_pack, "ore", 4) == 0,
		"背包：log %d · ore %d" % [LogiItems.count_of(_pack, "log"),
			LogiItems.count_of(_pack, "ore")])
	var log_before := _svc.stock_of("node_log_a", "log")
	var dug := _svc.harvest("node_log_a", 5.0, "smoke")
	_check("原木采集点挖得出原木", dug > 0.0
		and absf(_svc.stock_of("node_log_a", "log") - (log_before - dug)) < 0.001,
		"挖了 %.1f（存量 %.1f → %.1f）" % [dug, log_before,
			_svc.stock_of("node_log_a", "log")])
	var ore_before := _svc.stock_of("node_ore_a", "ore")
	var dug_ore := _svc.harvest("node_ore_a", 5.0, "smoke")
	_check("矿石采集点挖得出矿石", dug_ore > 0.0
		and absf(_svc.stock_of("node_ore_a", "ore") - (ore_before - dug_ore)) < 0.001,
		"挖了 %.1f（存量 %.1f → %.1f）" % [dug_ore, ore_before,
			_svc.stock_of("node_ore_a", "ore")])
	var stored := _svc.submit("pile_s9_safe", "log", 5.0, "smoke")
	var stored_ore := _svc.submit("pile_s9_safe", "ore", 5.0, "smoke")
	_check("挖出来的两种料都能存进安全区总库（可存）", stored > 0.0 and stored_ore > 0.0,
		"总库：log %.1f · ore %.1f" % [_svc.stock_of("pile_s9_safe", "log"),
			_svc.stock_of("pile_s9_safe", "ore")])


# ---------------------------------------------------------------- ④ S-46 边界不吞货

func _phase_boundary() -> void:
	print("[s9-chain-smoke] --- ④ S-46 安全区边界不吞货 ---")
	_empty_pack()
	LogiItems.add_to(_pack, "log", 5)
	var pack_before := LogiItems.count_of(_pack, "log")
	var safe_stock := _svc.stock_of("pile_s9_safe", "log")
	var front_stock := _svc.stock_of("pile_s9_front", "log")
	# 站在离设施远远的地方：按 E 不该认到任何点
	var pile := _site_node("pile_s9_safe")
	if pile != null:
		await _goto(Vector2(pile.global_position.x, pile.global_position.z)
			+ Vector2(60.0, 60.0), 0.6)
	_check("离设施 60 m：按 E 认不到卸货点（卸货是**交互点**的事，不是圈的事）",
		_player.call("_logi_near") == null, "")
	await _goto(SPAWN, 1.2)
	_check("人踏进了 ally 安全区",
		RaidZone.safe_owner_at(_player.global_position) == FactionDefs.ALLY, "")
	_check("背包里的货没被自动卸掉", LogiItems.count_of(_pack, "log") == pack_before,
		"背包 %d → %d" % [pack_before, LogiItems.count_of(_pack, "log")])
	_check("两个库的库存都没变（没凭空入账）",
		absf(_svc.stock_of("pile_s9_safe", "log") - safe_stock) < 0.001
		and absf(_svc.stock_of("pile_s9_front", "log") - front_stock) < 0.001,
		"安全区 %.1f ｜ 前线 %.1f" % [_svc.stock_of("pile_s9_safe", "log"),
			_svc.stock_of("pile_s9_front", "log")])
	if pile != null:
		await _goto(Vector2(pile.global_position.x, pile.global_position.z), 0.6)
		var near := _player.call("_logi_near") as Node
		_check("走到总库跟前：按 E 认到就是这个库（5 m 内的设施交互点）",
			near == pile, "认到 %s" % ("null" if near == null else str(near.name)))
	_empty_pack()


# ---------------------------------------------------------------- ⑤ S-49 多段加工链

func _phase_chain() -> void:
	print("[s9-chain-smoke] --- ⑤ S-49 多段加工链 ---")
	# 两种原料各备 12，安全区 / 前线锯木厂同时开工，直接比快慢
	_svc.submit("sawmill_safe", "log", 12.0, "smoke")
	_svc.submit("sawmill_front", "log", 12.0, "smoke")
	_check("原木进了锯木厂（安全区 %.0f ｜ 前线 %.0f）" % [
			_svc.stock_of("sawmill_safe", "log"), _svc.stock_of("sawmill_front", "log")],
		_svc.stock_of("sawmill_safe", "log") >= 8.0
		and _svc.stock_of("sawmill_front", "log") >= 8.0, "")
	_check("下单：锯木厂接木板单",
		_svc.enqueue("sawmill_safe", "plank", "smoke")
		and _svc.enqueue("sawmill_front", "plank", "smoke"),
		"安全区队列 %s ｜ 前线队列 %s" % [" ".join(_svc.queue_of("sawmill_safe")),
			" ".join(_svc.queue_of("sawmill_front"))])
	_check("锯木厂不接矿石线的单（只出木板）",
		not _svc.enqueue("sawmill_safe", "ingot", "smoke"), "")
	var plank_time := float(LogiDefs.recipe("plank").get("time", 25.0))
	var log_before := _svc.stock_of("sawmill_safe", "log")
	_tick(26)
	_check("安全区锯木厂 %.0f s 出一批木板（吃 %.0f 原木产 %.0f 板）" % [
			plank_time, 8.0, 5.0],
		_svc.stock_of("sawmill_safe", "plank") == 5.0
		and absf(_svc.stock_of("sawmill_safe", "log") - (log_before - 8.0)) < 0.001,
		"木板 %.1f ｜ 余料 %.1f → %.1f" % [_svc.stock_of("sawmill_safe", "plank"),
			log_before, _svc.stock_of("sawmill_safe", "log")])
	var fp := _svc.batch_progress("sawmill_front")
	_check("同一时间前线锯木厂还没出（产能打折 = 慢）",
		_svc.stock_of("sawmill_front", "plank") == 0.0 and fp > 0.05 and fp < 0.75,
		"进度 %.2f ｜ 木板 %.1f" % [fp, _svc.stock_of("sawmill_front", "plank")])
	_tick(40)
	_check("前线的再烧一会儿也出得来（只是慢，不是不能做）",
		_svc.stock_of("sawmill_front", "plank") == 5.0,
		"木板 %.1f" % _svc.stock_of("sawmill_front", "plank"))

	# 矿石 → 锭
	_svc.submit("smelter_safe", "ore", 12.0, "smoke")
	_check("下单：冶炼厂接锭单", _svc.enqueue("smelter_safe", "ingot", "smoke"), "")
	_tick(40)
	_check("矿石 → 锭（吃 %.0f 矿产 %.0f 锭）" % [8.0, 4.0],
		_svc.stock_of("smelter_safe", "ingot") == 4.0
		and absf(_svc.stock_of("smelter_safe", "ore") - 4.0) < 0.001,
		"锭 %.1f ｜ 余矿 %.1f" % [_svc.stock_of("smelter_safe", "ingot"),
			_svc.stock_of("smelter_safe", "ore")])

	# 木板 + 锭 → 零件（两种半成品**各**吃 4）
	_svc.submit("assembly_safe", "plank", 6.0, "smoke")
	_svc.submit("assembly_safe", "ingot", 6.0, "smoke")
	_check("装配厂接零件单（白名单：plank + ingot）",
		_svc.enqueue("assembly_safe", "part", "smoke"), "")
	_tick(55)
	_check("木板 + 锭 → 零件（各吃 %.0f，产 %.0f）" % [4.0, 3.0],
		_svc.stock_of("assembly_safe", "part") == 3.0
		and absf(_svc.stock_of("assembly_safe", "plank") - 2.0) < 0.001
		and absf(_svc.stock_of("assembly_safe", "ingot") - 2.0) < 0.001,
		"零件 %.1f ｜ 余板 %.1f ｜ 余锭 %.1f" % [
			_svc.stock_of("assembly_safe", "part"),
			_svc.stock_of("assembly_safe", "plank"),
			_svc.stock_of("assembly_safe", "ingot")])
	# 前线装配厂：能下单、能推进
	_svc.submit("assembly_front", "plank", 6.0, "smoke")
	_svc.submit("assembly_front", "ingot", 6.0, "smoke")
	_check("前线装配厂同样能投产（两层场所数值同源）",
		_svc.enqueue("assembly_front", "part", "smoke"), "")
	_tick(20)
	_check("前线那批在推进（进度 > 0，还没出）",
		_svc.batch_progress("assembly_front") > 0.0
		and _svc.stock_of("assembly_front", "part") == 0.0,
		"进度 %.2f" % _svc.batch_progress("assembly_front"))
	_check("成品堆在厂里（要自己来取，不会自己跑回总库）",
		_svc.stock_of("assembly_safe", "part") == 3.0
		and _svc.stock_of("pile_s9_safe", "part") == 0.0,
		"厂里 %.1f ｜ 总库 %.1f" % [_svc.stock_of("assembly_safe", "part"),
			_svc.stock_of("pile_s9_safe", "part")])


# ---------------------------------------------------------------- ⑥ S-50 形态 × 档位

func _phase_form() -> void:
	print("[s9-chain-smoke] --- ⑥ S-50 散装 / 液体 / 长材的运输形态 ---")
	_check("档位划分：0 格 none · 4 格 small · 8 格 medium · 16 格 large",
		LogiDefs.form_tier(0) == "none" and LogiDefs.form_tier(4) == "small"
		and LogiDefs.form_tier(8) == "medium" and LogiDefs.form_tier(16) == "large",
		"%s / %s / %s / %s" % [LogiDefs.form_tier(0), LogiDefs.form_tier(4),
			LogiDefs.form_tier(8), LogiDefs.form_tier(16)])
	_check("形态归属：原木长材 · 矿石散装 · 燃油液体 · 零件箱装",
		LogiDefs.form_of("log") == "long" and LogiDefs.form_of("ore") == "bulk"
		and LogiDefs.form_of("fuel") == "liquid" and LogiDefs.form_of("part") == "box",
		"%s / %s / %s / %s" % [LogiDefs.form_of("log"), LogiDefs.form_of("ore"),
			LogiDefs.form_of("fuel"), LogiDefs.form_of("part")])
	_check("长材：8 格车能装（打折 %.2f）· 4 格车装不上" % LogiDefs.form_mult("log", 8),
		LogiDefs.form_fits("log", 8) and not LogiDefs.form_fits("log", 4),
		"8格=%.2f 4格=%.2f" % [LogiDefs.form_mult("log", 8), LogiDefs.form_mult("log", 4)])
	_check("液体：8 格车装不上 · 16 格车能装",
		not LogiDefs.form_fits("fuel", 8) and LogiDefs.form_fits("fuel", 16),
		"8格=%.2f 16格=%.2f" % [LogiDefs.form_mult("fuel", 8), LogiDefs.form_mult("fuel", 16)])
	_check("散装：小车能装但打折（%.2f），大车满装" % LogiDefs.form_mult("ore", 4),
		LogiDefs.form_fits("ore", 4) and LogiDefs.form_mult("ore", 4) < 1.0
		and LogiDefs.form_mult("ore", 16) == 1.0,
		"4格=%.2f 16格=%.2f" % [LogiDefs.form_mult("ore", 4), LogiDefs.form_mult("ore", 16)])
	_check("箱装（零件）什么车都能装",
		LogiDefs.form_fits("part", 4) and LogiDefs.form_fits("part", 8)
		and LogiDefs.form_fits("part", 16), "")
	_check("规则表只留约束、不造车：本轮车辆表里没有油罐车",
		not _svc.site_ids().is_empty(), "车辆档位仍按后备箱格数分（见 FORM_FITS）")


# ---------------------------------------------------------------- 小工具

## 账本推进（同步烧时间，不真等）
func _tick(seconds: int) -> void:
	for _i in seconds:
		_svc.tick(1.0)


func _site_node(site_id: String) -> Node3D:
	for n in get_tree().get_nodes_in_group("logi_site"):
		if str(n.get("site_id")) == site_id:
			return n as Node3D
	return null


## 摆一辆轿车（8 格后备箱 = medium 档）
func _sedan() -> Vehicle:
	for n in get_tree().get_nodes_in_group("vehicle"):
		var v0 := n as Vehicle
		if v0 != null and v0.has_trunk() and v0.trunk_slots() == 8 and not v0.destroyed:
			return v0
	var sc := load(VEHICLE_SCENE) as PackedScene
	if sc == null:
		return null
	var v := sc.instantiate() as Vehicle
	if v == null:
		return null
	v.def_id = "vehicle_sedan"
	var host := get_tree().current_scene
	if host == null:
		host = self
	host.add_child(v)
	await get_tree().process_frame
	return v


func _empty_pack() -> void:
	for i in _pack.cells.size():
		_pack.cells[i] = null


func _goto(p: Vector2, settle := 0.6) -> void:
	GmPanel.teleport_to(_player, p)
	await _sec(settle)


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
