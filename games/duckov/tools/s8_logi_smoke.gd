extends Node3D
## 后勤（S8 · Foxhole 式五环供链）真机烟雾测试。
##
## 和 `rust_test.gd` 里那种自己搭小分区 + 替身玩家的做法不同：这里把**真实主
## 场景**（main.tscn：地形 + 关卡碰撞 + 真实玩家 + 真实载具 + 真实的
## LogiService / LogiScore）跑起来，站点也是 `data/logi_sites_level34.tres`
## 摆出来的那 9 个，一个替身都不用。
##
## 要回答的问题只有一句：**采集 → 精炼 → 库存 → 运输 → 据点消耗 这条链在真
## 机上转不转得起来，五道夹子夹不夹得住**——徒步上限、单笔上限、库容、产能
## 倍率、满足率。外加一条：玩家按 E 到底碰不碰得到这些站点（面板 / 读条）。
##
## 时间怎么推进：精炼一批 30~67 秒、据点烧光要十几分钟，真等不起也不该等。
## `LogiService.tick()` 就是给自检留的手动档，和 `_process` 走同一套逻辑，
## 所以这里用它把时间快进（每次 1 秒，逐秒走，不是一步跳过去）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s8_logi_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const LAYOUT := "res://games/duckov/data/logi_sites_level34.tres"
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
## 布局表里写的 9 个点，一个都不能少
const SITE_IDS: Array[String] = [
	"node_scrap_a", "node_scrap_b", "node_cell_a", "node_cell_b",
	"ref_safe", "ref_front", "pile_safe", "pile_front", "outpost_bridge",
]

var _fails := 0
var _player: Player = null
var _svc: LogiService = null
var _score: LogiScore = null
var _pack: Inventory = null
var _sites: Dictionary = {}
var _panel: LogiPanel = null


func _ready() -> void:
	LogiVersionState.set_v2(false)
	var sc := load(MAIN_SCENE) as PackedScene
	add_child(sc.instantiate())
	# 主场景第 3 帧才 _post_start（挂 HUD / 后勤面板 / 产车），
	# LogiService 自己还要等 6 个物理帧才摆站点，多等一会儿
	await _sec(3.0)
	if not _gather():
		get_tree().quit(1)
		return
	# 一段一段 await：段里要等物理帧（传送落定），不 await 就会串着跑
	await _phase_layout()
	await _phase_interact()
	await _phase_harvest()
	await _phase_store()
	await _phase_refine()
	await _phase_transport()
	await _phase_outpost()
	print("[S8-smoke] 服务摘要：\n%s" % _svc.dump())
	print("[S8-smoke] 战地分：%s" % _score.dump())
	print("[S8-smoke] 失败项=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 准备

func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_svc = LogiService.of(get_tree())
	_score = LogiScore.of(get_tree())
	_pack = LogiItems.pack_of(_player) if _player != null else null
	for n in get_tree().get_nodes_in_group("logi_site"):
		var s := n as Node3D
		if s == null:
			continue
		_sites[str(s.get("site_id"))] = s
	_panel = LogiPanel.current
	print("[S8-smoke] 捞到：玩家=%s 背包=%d 格 ｜ 服务=%s 战地分=%s 面板=%s ｜ 站点 %d 个"
		% [str(_player != null), 0 if _pack == null else _pack.cells.size(),
			str(_svc != null), str(_score != null), str(_panel != null), _sites.size()])
	if _player == null or _svc == null or _score == null or _pack == null:
		print("[S8-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	if _sites.size() != SITE_IDS.size():
		print("[S8-smoke] 场上站点 %d 个，和布局表的 %d 个对不上" % [_sites.size(), SITE_IDS.size()])
	return true


func _site(id: String) -> Node3D:
	return (_sites.get(id, null) as Node3D) if _sites.has(id) else null


func _goto(id: String) -> void:
	var s := _site(id)
	if s == null:
		return
	GmPanel.teleport_to(_player, Vector2(s.global_position.x, s.global_position.z))


# ---------------------------------------------------------------- ⓪ 布局落地

## 布局表那 9 个点是不是真的贴地摆出来了：关卡不同步就会出现"账上有、场上没有"
func _phase_layout() -> void:
	print("[S8-smoke] --- ⓪ 布局落地 ---")
	await get_tree().physics_frame
	var layout := load(LAYOUT) as LogiSites
	_check("布局表读得到（%s）" % LAYOUT.get_file(), layout != null,
		"count=%d" % (0 if layout == null else layout.count()))
	# 只断言"布局表这 9 个都在账本里"：S9 会把 `logi_sites_s9.tres` 也叠进来，
	# 账本总数会变成 19，按总数比会让这条断言在别的功能上线后凭空变红。
	var missing: Array[String] = []
	for id2 in SITE_IDS:
		if not _svc.has_site(id2):
			missing.append(id2)
	_check("账本里登记了布局表的 %d 个站点" % SITE_IDS.size(), missing.is_empty(),
		"缺少 %s ｜ 账本共 %d：%s" % [
			" ".join(missing) if not missing.is_empty() else "无",
			_svc.site_ids().size(), " ".join(_svc.site_ids())])
	for id in SITE_IDS:
		var s := _site(id)
		_check("站点 %s 实体在场上 + 账上有" % id,
			s != null and _svc.has_site(id),
			"角色=%s" % ("" if s == null else _svc.role_of(id)))
		if s == null:
			continue
		var g := GmPanel.ground_y(_player, Vector2(s.global_position.x, s.global_position.z))
		_check("　└ 贴地（y 和脚下地面差 < 2 m）",
			absf(s.global_position.y - g) < 2.0,
			"y=%.2f 地面=%.2f" % [s.global_position.y, g])
	_check("角色分配对：4 采集 / 2 精炼 / 2 仓库 / 1 据点",
		_role_count(LogiService.ROLE_NODE) == 4
		and _role_count(LogiService.ROLE_REFINE) == 2
		and _role_count(LogiService.ROLE_PILE) == 2
		and _role_count(LogiService.ROLE_OUTPOST) == 1,
		"node%d refine%d pile%d outpost%d" % [
			_role_count(LogiService.ROLE_NODE), _role_count(LogiService.ROLE_REFINE),
			_role_count(LogiService.ROLE_PILE), _role_count(LogiService.ROLE_OUTPOST)])
	# 布局表写的坐标 vs 实体落点：摆的时候只改高度，x/z 不该漂
	if layout != null:
		var worst := 0.0
		for d in layout.nodes + layout.refineries + layout.stockpiles + layout.outposts:
			var e := d as Dictionary
			var s := _site(str(e.get("id", "")))
			if s == null:
				continue
			var want := e.get("pos", Vector2.ZERO) as Vector2
			worst = maxf(worst, Vector2(s.global_position.x - want.x,
				s.global_position.z - want.y).length())
		_check("实体 x/z 和布局表一致（误差 < 0.5 m）", worst < 0.5, "最大偏差 %.2f m" % worst)
	var markers := 0
	for n in get_tree().get_nodes_in_group("map_marker"):
		if SITE_IDS.has(str(n.get("site_id"))):
			markers += 1
	_check("9 个站点都进了 map_marker（小地图看得到）", markers == SITE_IDS.size(),
		"实际 %d" % markers)


func _role_count(role: String) -> int:
	var n := 0
	# 也只数布局表那 9 个：s9 的加工场所会混进同一批角色统计里
	for id in SITE_IDS:
		if _svc.role_of(id) == role:
			n += 1
	return n


# ---------------------------------------------------------------- ① 按 E 交互

## 按 E 到底碰不碰得到：采集点起读条、另外三种开面板、面板开着走开自己收。
## 直接调 `player._try_logi()`（E 的落点），不模拟输入——要测的是分流逻辑。
func _phase_interact() -> void:
	print("[S8-smoke] --- ① 按 E 开站点 ---")
	if _panel == null:
		_check("后勤面板挂上了（main._setup_logi）", false, "LogiPanel.current 是空")
		return
	var node := _site("node_scrap_a") as LogiNodeSite
	_goto("node_scrap_a")
	await get_tree().physics_frame
	_check("E 打在采集点上：开始读条", bool(_player.call("_try_logi")) and node.harvesting(_player),
		"harvesting=%s" % str(node.harvesting(_player)))
	_check("再按一次 E：收手（不是把读条归零重来）",
		bool(_player.call("_try_logi")) and not node.harvesting(_player),
		"harvesting=%s progress=%.2f" % [str(node.harvesting(_player)), node.progress()])

	_goto("pile_safe")
	await get_tree().physics_frame
	_player.call("_try_logi")
	_check("E 打在仓库上：面板打开", LogiPanel.is_open and _panel.visible,
		"is_open=%s 标题=%s" % [str(LogiPanel.is_open), _panel.get("_title").text
			if _panel.get("_title") != null else ""])
	# 走开：player._logi_tick 每帧跑，这里手动喊一次
	_player.global_position += Vector3(60.0, 0.0, 0.0)
	_player.call("_logi_tick", 1.0)
	_check("走开之后面板自己收起来", not LogiPanel.is_open, "is_open=%s" % str(LogiPanel.is_open))

	# 三种面板各画一次：行数从配方 / 库存里读，画错会当场报错
	for id in ["ref_safe", "pile_safe", "outpost_bridge"]:
		_goto(id)
		await get_tree().physics_frame
		_panel.open_for(_site(id))
		_panel.refresh()
		_check("面板画得出 %s" % id, _panel.visible and _panel.get("_title").text != "后勤",
			"标题=%s" % _panel.get("_title").text)
	_panel.close()


# ---------------------------------------------------------------- ② 采集（第 1 环）

func _phase_harvest() -> void:
	print("[S8-smoke] --- ② 采集：存量下降 + 徒步上限 ---")
	var node := _site("node_scrap_a") as LogiNodeSite
	_empty_pack()
	_goto("node_scrap_a")
	await get_tree().physics_frame
	var before := node.remaining()
	var want := LogiDefs.node_amount("scrap")
	node.start(_player)
	# 逐帧推读条（0.5 s 一帧，跨过 harvest_time 就出货）；真等 4 秒没必要
	for _i in int(ceili(LogiDefs.node_time("scrap") / 0.5)) + 2:
		node._process(0.5)
	node.stop()
	var got := LogiItems.count_of(_pack, "scrap")
	_check("读完一次读条：背包进 %d 个锈料" % int(want), got == int(want),
		"实际 %d 个 ｜ 存量 %.0f → %.0f" % [got, before, node.remaining()])
	_check("采集点的存量真的被挖掉了", absf(before - node.remaining() - want) < 0.001,
		"掉了 %.1f" % (before - node.remaining()))
	# 徒步上限：一趟只能背 foot_slots 个，多一个都不行
	var limit := LogiTransport.foot_limit()
	var n2 := node.harvest_once(_player)
	var n3 := node.harvest_once(_player)
	_check("徒步上限 %d 咬住：第 2 次只补 %d 个、第 3 次 0 个" % [limit, limit - got],
		n2 == limit - got and n3 == 0,
		"第2次 %d 第3次 %d ｜ 身上 %d/%d" % [n2, n3,
			LogiTransport.carried(_pack), limit])


# ---------------------------------------------------------------- ③ 库存（第 3 环）

func _phase_store() -> void:
	print("[S8-smoke] --- ③ 公共库存：单笔上限 / 徒步上限 / 库容 ---")
	await get_tree().physics_frame
	var pile := _site("pile_front") as LogiStockpile
	_empty_pack()
	_goto("pile_front")
	await get_tree().physics_frame
	var per := LogiHaul.per_tx()
	_give("scrap", 50)
	var stored := pile.submit_from(_player, "scrap", 9999)
	_check("存：手里 50 个，单笔上限 %d → 只进 %d 个" % [per, per],
		stored == per and LogiItems.count_of(_pack, "scrap") == 50 - per,
		"存进 %d 个，手上还剩 %d 个" % [stored, LogiItems.count_of(_pack, "scrap")])
	# 手上还有 10 个 > 徒步上限 8：一个都取不出来
	var got1 := pile.withdraw_to(_player, "scrap", 9999)
	_check("取：手上已有 10 个（超过徒步上限 8）→ 取不出来",
		got1 == 0, "取到 %d 个" % got1)
	_empty_pack()
	var got2 := pile.withdraw_to(_player, "scrap", 9999)
	_check("取：空手时一趟只能背 %d 个" % LogiTransport.foot_limit(),
		got2 == LogiTransport.foot_limit(),
		"取到 %d 个 ｜ 库里剩 %.0f" % [got2, pile.stock_of("scrap")])
	# 库容：塞满之后 submit 应该返回 0，而不是把账记溢出
	var cap := _svc.capacity_of("pile_front", "scrap")
	for _i in 40:
		if _svc.submit("pile_front", "scrap", 40.0) <= 0.0:
			break
	_check("库容 %.0f 咬住：塞满后再存返回 0" % cap,
		absf(pile.stock_of("scrap") - cap) < 0.001,
		"库存 %.0f/%.0f" % [pile.stock_of("scrap"), cap])
	_empty_pack()
	_give("scrap", 10)
	_check("库满时 submit_from 返回 0（东西留在手上，不蒸发）",
		pile.submit_from(_player, "scrap", 9999) == 0
		and LogiItems.count_of(_pack, "scrap") == 10,
		"手上还剩 %d 个" % LogiItems.count_of(_pack, "scrap"))


# ---------------------------------------------------------------- ④ 精炼（第 2 环）

func _phase_refine() -> void:
	print("[S8-smoke] --- ④ 精炼：投料 → 产出 → 前线产能打折 ---")
	await get_tree().physics_frame
	var safe := _site("ref_safe") as LogiRefinery
	var front := _site("ref_front") as LogiRefinery
	_empty_pack()
	# 走玩家的投料口（受单笔上限）+ 直接落账两种都过一遍
	_goto("ref_safe")
	await get_tree().physics_frame
	_give("scrap", 50)
	var fed := safe.submit_from(_player, "scrap", 9999)
	_svc.submit("ref_safe", "scrap", 40.0)
	_svc.submit("ref_front", "scrap", 40.0)
	_check("投料：玩家存进 %d 个，账上共 %.0f" % [fed, safe.stock_of("scrap")],
		fed == LogiHaul.per_tx() and safe.stock_of("scrap") == 80.0,
		"锈料 %.0f" % safe.stock_of("scrap"))

	var rec := LogiDefs.recipe("ammo")
	_check("下单 ammo", safe.order("ammo") and front.order("ammo"),
		"安全队列 %s 前线队列 %s" % [str(safe.queue()), str(front.queue())])
	_tick(1.0)
	var ps := safe.progress()
	var pf := front.progress()
	_check("同样推 1 秒：前线厂进度更慢（产能打对折）",
		pf > 0.0 and pf < ps * 0.6,
		"安全 %.1f%% 前线 %.1f%%" % [ps * 100.0, pf * 100.0])

	_tick(30.0)
	_check("安全厂烧完一批：出 %.0f 个弹药箱、吃掉 %.0f 锈料" % [
			float(rec["out"]), float(rec["in_cost"])],
		absf(safe.stock_of("ammo") - float(rec["out"])) < 0.001
		and absf(safe.stock_of("scrap") - (80.0 - float(rec["in_cost"]))) < 0.001,
		"弹药 %.0f 锈料 %.0f" % [safe.stock_of("ammo"), safe.stock_of("scrap")])
	_check("战地分：精炼完成一批（+%.0f 金币 / +%.0f 工程经验）" % [
			LogiTransport.coins_for_batch(), LogiTransport.eng_exp_per_batch()],
		_score.batches == 1 and _score.eng_exp > 0.0,
		_score.dump())

	_tick(45.0)
	_check("前线厂慢也慢得完：同样产出 %.0f 个" % float(rec["out"]),
		absf(front.stock_of("ammo") - float(rec["out"])) < 0.001,
		"弹药 %.0f 锈料 %.0f" % [front.stock_of("ammo"), front.stock_of("scrap")])

	# 队列上限：queue_max 单排着，第 queue_max+1 单要拒绝
	var qmax := LogiDefs.int_num("refine", "queue_max", 4)
	var ok := 0
	for _i in qmax + 1:
		if safe.order("ammo"):
			ok += 1
	_check("队列上限 %d：排满之后拒绝第 %d 单" % [qmax, qmax + 1],
		ok == qmax and safe.queue().size() == qmax,
		"排进 %d 单，队列 %d" % [ok, safe.queue().size()])
	_check("取消第 1 单", safe.cancel(0) and safe.queue().size() == qmax - 1,
		"队列剩 %d" % safe.queue().size())


# ---------------------------------------------------------------- ⑤ 运输（第 4 环）

func _phase_transport() -> void:
	print("[S8-smoke] --- ⑤ 运输：后备箱 / 托运价 / 雾系数 ---")
	await get_tree().physics_frame
	var v := _biggest_truck()
	if v == null:
		# 开局空场（VEH.4 之后车全靠买）后这里不再保证有现车：
		# 运输环自己提一台皮卡，相位本身测的是后备箱链路，不是提车。
		var mgr := VehicleManager.of(get_tree())
		var vsvc := VehicleShopService.of(get_tree())
		if mgr != null and vsvc != null:
			var spot := vsvc.free_spot(FactionDefs.faction_of(_player))
			if spot == Vector3.ZERO:
				spot = _player.global_position + Vector3(3.0, 0.0, 0.0)
			mgr.spawn("vehicle_pickup", spot, 180.0)
			await get_tree().physics_frame
			await get_tree().physics_frame
			v = _biggest_truck()
	_check("场景里有带后备箱的车", v != null,
		"" if v == null else "%s 后备箱 %d 格" % [v.def_name(), v.trunk_slots()])
	if v == null:
		return
	_empty_pack()
	# 把车挪到脚边：装车要求车够近（8 m），远距离塞货说不过去
	v.global_position = _player.global_position + Vector3(3.0, 0.0, 0.0)
	var near := LogiTransport.nearest_vehicle(_player.global_position)
	_check("车挪到脚边：nearest_vehicle 找得到", near == v,
		"距离 %.1f m ｜ 找到 %s" % [_player.global_position.distance_to(v.global_position),
			"null" if near == null else "%s @ %.1f m" % [near.def_name(),
				_player.global_position.distance_to(near.global_position)]])
	var cap := LogiTransport.trunk_limit(v)
	_give("scrap", 20)
	var exp_load := mini(20, mini(cap, LogiItems.room_for(v.trunk(), "scrap")))
	var loaded := LogiTransport.load_trunk(v, _pack, "scrap", 9999)
	_check("装车：后备箱上限 %d 咬住（20 个只上 %d 个）" % [cap, exp_load],
		loaded == exp_load and LogiTransport.trunk_carried(v) == exp_load,
		"上车 %d 个 ｜ 车上 %d/%d" % [loaded, LogiTransport.trunk_carried(v), cap])
	_empty_pack()
	var exp_un := mini(mini(LogiItems.count_of(v.trunk(), "scrap"),
		LogiTransport.foot_room(_pack)), LogiItems.room_for(_pack, "scrap"))
	var unloaded := LogiTransport.unload_trunk(v, _pack, "scrap", 9999)
	_check("卸车：徒步上限 %d 继续咬（车上 %d 个只能搬 %d 个）" % [
			LogiTransport.foot_limit(), LogiItems.count_of(v.trunk(), "scrap") + unloaded, exp_un],
		unloaded == exp_un,
		"搬下 %d 个 ｜ 手上 %d 车上还剩 %d" % [unloaded,
			LogiItems.count_of(_pack, "scrap"), LogiItems.count_of(v.trunk(), "scrap")])

	var pile := _site("pile_safe")
	var outp := _site("outpost_bridge")
	var p5 := LogiTransport.haul_price(pile.global_position, outp.global_position, 5)
	var p10 := LogiTransport.haul_price(pile.global_position, outp.global_position, 10)
	_check("托运价 = 起步价 + 单位×距离×雾系数：量多更贵",
		p5 >= LogiDefs.num("transport", "haul_base", 15.0) and p10 > p5,
		"5 单位 %.0f 金币 ｜ 10 单位 %.0f 金币 ｜ 距离 %.0f m" % [
			p5, p10, pile.global_position.distance_to(outp.global_position)])
	var fog := LogiTransport.haul_fog(pile.global_position, outp.global_position)
	_check("雾系数在 0~1 之间", fog >= 0.0 and fog <= 1.0, "穿雾 %.0f%%" % (fog * 100.0))
	# 便宜的验证：同一段路，两倍距离应该更贵
	var far := outp.global_position + (outp.global_position - pile.global_position)
	_check("同一条路走两倍远：更贵",
		LogiTransport.haul_price(pile.global_position, far, 5) > p5,
		"原价 %.0f → 两倍远 %.0f" % [p5,
			LogiTransport.haul_price(pile.global_position, far, 5)])


func _biggest_truck() -> Vehicle:
	var best: Vehicle = null
	for n in get_tree().get_nodes_in_group("vehicle"):
		var v := n as Vehicle
		if v == null or not v.has_trunk() or v.destroyed:
			continue
		if best == null or v.trunk_slots() > best.trunk_slots():
			best = v
	return best


# ---------------------------------------------------------------- ⑥ 据点（第 5 环）

func _phase_outpost() -> void:
	print("[S8-smoke] --- ⑥ 据点：投递 → 满供 → 断供降级 → NPC 托运 ---")
	await get_tree().physics_frame
	var o := _site("outpost_bridge") as LogiOutpost
	_empty_pack()
	_goto("outpost_bridge")
	await get_tree().physics_frame
	var coins0 := _score.coins
	_give("ammo", 6)
	var delivered := o.submit_from(_player, "ammo", 9999)
	_check("投递 6 个弹药箱：据点收下 + 战地分 +%.0f 金币" % (6.0
			* LogiDefs.num("score", "coin_per_deliver", 4.0)),
		delivered == 6 and absf(_score.coins - coins0 - 24.0) < 0.001,
		"收下 %d 个 ｜ 金币 %.0f → %.0f" % [delivered, coins0, _score.coins])

	# 灌满四类补给 → 满足率 100%（T0）。走服务直落账：这一步要的是"够不够"
	_fill_outpost()
	var ratio := o.ratio()
	_check("四类补给都够烧 %.0f 分钟：满足率 %.0f%% = %s" % [
			LogiDefs.num("outpost", "buffer", 12.0), ratio * 100.0,
			LogiDefs.tier_name(LogiDefs.tier_of(ratio))],
		ratio >= 1.0 and LogiDefs.tier_of(ratio) == 0,
		"ammo %.0f repair %.0f energy %.0f fuel %.0f" % [
			o.stock_of("ammo"), o.stock_of("repair"),
			o.stock_of("energy"), o.stock_of("fuel")])
	# 烧掉一个结算周期：buffer 是"够烧 12 分钟"而不是"现在有"，
	# 所以一开始消耗就掉出 T0
	_tick(LogiDefs.num("outpost", "tick", 5.0))
	_check("烧 %.0f 秒之后档位 = T1 紧缺（最短那块板说了算）" % LogiDefs.num(
			"outpost", "tick", 5.0),
		_svc.outpost_tier("outpost_bridge") == 1,
		"%s 满足率 %.0f%%" % [LogiDefs.tier_name(o.outpost_tier()), o.ratio() * 100.0])
	# 快进 25 分钟：四类全烧光 → T3 失效
	_tick(1500.0)
	_check("不管它 25 分钟：降级到 T3 失效",
		_svc.outpost_tier("outpost_bridge") == 3 and o.outpost_tier() == 3,
		"%s 满足率 %.0f%% ｜ 库存 ammo %.0f repair %.0f energy %.0f fuel %.0f" % [
			LogiDefs.tier_name(o.outpost_tier()), o.ratio() * 100.0, o.stock_of("ammo"),
			o.stock_of("repair"), o.stock_of("energy"), o.stock_of("fuel")])

	# NPC 托运：从安全区总库发货，花钱买一趟
	var pile := _site("pile_safe") as LogiStockpile
	_svc.submit("pile_safe", "ammo", 40.0)
	# 正常来源是投递挣的金币；这里直接补一笔，免得前几段的账影响这一项
	_score.coins = 1000.0
	var price := o.haul_quote(pile, 5)
	var res := o.haul_from(pile, "ammo", 5)
	_check("NPC 托运 5 个弹药箱：货到据点、扣钱",
		bool(res.get("ok", false)) and int(res.get("units", 0)) == 5
		and absf(o.stock_of("ammo") - 5.0) < 0.001
		and absf(pile.stock_of("ammo") - 35.0) < 0.001
		and _score.coins < 1000.0,
		"到货 %d 个 ｜ 报价 %.0f 金币 ｜ 余额 %.0f ｜ 库里剩 %.0f ｜ 因为：%s" % [
			int(res.get("units", 0)), price, _score.coins, pile.stock_of("ammo"),
			str(res.get("why", ""))])
	_check("只补了一类：档位还是 T3（最短的板没补）", o.outpost_tier() == 3,
		"%s 满足率 %.0f%%" % [LogiDefs.tier_name(o.outpost_tier()), o.ratio() * 100.0])
	_check("钱不够时托运办不成、且不扣钱", _poor_haul_rejected(o, pile), "")


## 把钱压到 0 再托运：应该返回 ok=false，一分不扣
func _poor_haul_rejected(o: LogiOutpost, pile: LogiStockpile) -> bool:
	_score.coins = 0.0
	var res := o.haul_from(pile, "ammo", 5)
	return (not bool(res.get("ok", false))) and _score.coins == 0.0 \
		and absf(o.stock_of("ammo") - 5.0) < 0.001


## 灌到满足率 100%：每种补给**刚好**补到 buffer 线，不虚高。
## 为什么不能"每轮挑最短的板补 40"：单笔上限是 40，按车灌会把库存顶到 buffer
## 线以上 10~20%（实测 ammo 补到 86 而 buffer 只要 72），于是"烧一个结算周期
## 就该掉出 T0"这条边界永远测不到 —— 那是测试自己的粒度问题，不是产品的问题。
func _fill_outpost() -> void:
	for k in LogiDefs.SUPPLY:
		var need := LogiDefs.outpost_rate(k) * 60.0 * LogiDefs.num("outpost", "buffer", 12.0)
		if need <= 0.0:
			continue
		for _i in 40:
			var lack := need - _svc.stock_of("outpost_bridge", k)
			if lack <= 0.0:
				break
			if _svc.submit("outpost_bridge", k, minf(lack, 40.0)) <= 0.0:
				break


# ---------------------------------------------------------------- 小工具

## 快进 seconds 秒（逐秒走，和 _process 同一套逻辑）
func _tick(seconds: float) -> void:
	var left := seconds
	while left > 0.0:
		var d := minf(left, 1.0)
		_svc.tick(d)
		left -= d


func _empty_pack() -> void:
	for i in _pack.cells.size():
		_pack.cells[i] = null


## 直接往背包里塞 n 个物资（跳过采集，别的前置条件不该影响这一段）
func _give(kind: String, n: int) -> int:
	return n - LogiItems.add_to(_pack, kind, n)


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _check(title: String, ok: bool, detail := "") -> void:
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])
