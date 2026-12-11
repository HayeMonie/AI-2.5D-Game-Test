class_name LogiService
extends Node
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
## 后勤的**唯一账本**（S8 · Foxhole 式五环供链）。
##
## 采集 → 精炼 → 库存 → 运输 → 据点消耗，五环里除了"运输"这一段在玩家背包 / 车
## 后备箱里（那是玩家自己的东西），其余四环的**数量都记在这里**。
##
## 为什么要单独一层：后勤一旦允许"谁都能改库存"，就会出现"两个客户端各扣一次"
## 这种查不掉的账。所以定死一条——**场上任何 UI / 实体都不许直接改库存**，
## 只能调 `submit` / `withdraw` / `harvest` / `enqueue`，由本节点落账。
## 这一版是单机权威（本进程说了算），但接口按"将来换成服务器权威"的形状留的：
## 调用方只拿返回值，不碰 `_sites`。
##
## 站点（site）= 任何一个有库存的点，四种角色：
##   node    采集点：库存就是它还没被采完的存量（只出不进）
##   refine  精炼厂：进出都有，带订单队列
##   pile    仓库：安全区总库（safe=true）或前线库，公共存取
##   outpost 据点：只烧四类补给，烧不够就降级 T0→T3

signal stock_changed(site_id: String, kind: String, amount: float)
signal batch_done(site_id: String, kind: String, amount: float)
signal outpost_tier_changed(site_id: String, tier: int)
signal log_added(entry: Dictionary)

const GROUP := "logi_service"

const ROLE_NODE := "node"
const ROLE_REFINE := "refine"
const ROLE_PILE := "pile"
const ROLE_OUTPOST := "outpost"

## 存取日志最多留多少条。够了：一局 30 分钟、几百次存取，够回溯谁搬空了库。
const MAX_LOG := 240

const SCENE_NODE := "res://games/duckov/scenes/logi_node.tscn"
const SCENE_REFINERY := "res://games/duckov/scenes/logi_refinery.tscn"
const SCENE_STOCKPILE := "res://games/duckov/scenes/logi_stockpile.tscn"
const SCENE_OUTPOST := "res://games/duckov/scenes/logi_outpost.tscn"
const SCENE_TRADER := "res://games/duckov/scenes/logi_trader.tscn"

## 站点布局表（采集点 / 精炼厂 / 仓库各摆在哪），照 `RustZoneLayout` 的路子放 .tres
@export var layout_path := "res://games/duckov/data/logi_sites_level34.tres"
## MAP.0 / M-01：当前关卡配了 `logi_sites_<id>.tres` 就用它，没配就沿用上面这张。
## 换关卡不用改这个默认值（详见 scripts/level/level_data.gd）。
const LevelData := preload("res://games/duckov/scripts/level/level_data.gd")

## L-37：v1/v2 版本开关只在这里暴露，实际状态在 `LogiVersionState`。
## 这样 v2 模块不需要 import 本文件，v1 链路也照常保留。
static func set_version_v2(on: bool) -> void:
	LogiVersionState.set_v2(on)


static func is_version_v2() -> bool:
	return LogiVersionState.is_v2()
## 额外的布局表（S9 的加工链 / 商人回收口另开一张，不动 level34 那张）。
## 为什么要"额外"而不是直接换 `layout_path`：level34 那 9 个点是 S8 烟雾测试的
## 断言对象（`s8_logi_smoke.tscn`），换掉就等于把上一阶段的回归红线拆了。
@export var extra_layout_paths: Array[String] = []
## 关掉就不摆实体也不结算（GM 面板的"后勤总开关"拨的就是它）
@export var auto_spawn := true
@export var enabled := true

var _sites: Dictionary = {}
var _log: Array[Dictionary] = []
var _clock := 0.0
var _spawned: Array[Node] = []


# ---------------------------------------------------------------- 生命周期

func _ready() -> void:
	add_to_group(GROUP)
	LogiDefs.boot()
	if auto_spawn:
		_spawn_from_layout()


func _process(delta: float) -> void:
	if not enabled:
		return
	_clock += delta
	_tick_nodes(delta)
	_tick_refineries(delta)
	_tick_outposts(delta)


## 树里那一个后勤服务（没有就 null）。别的地方要 access 就走这里，不要自己 new。
static func of(tree: SceneTree) -> LogiService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as LogiService
		if s != null:
			return s
	return null


func set_enabled(on: bool) -> void:
	enabled = on


func is_enabled() -> bool:
	return enabled


# ---------------------------------------------------------------- 站点登记

## 登记一个站点。opts：safe（安全区）/ front（前线）/ kind（采集点的物资）。
## 还有 accepts / produces（白名单，空 = 不限）：
##   accepts  这个点收哪几种物资（锯木厂只收原木）
##   produces 这个点能产哪几种成品（锯木厂只出木板）
## 重复登记同一个 id 不会把已有库存清掉（实体重摆 / 重连时靠这条保账）。
func register_site(site_id: String, role: String, opts := {}) -> void:
	if site_id == "" or role == "":
		return
	var s: Dictionary = _sites.get(site_id, {})
	s["id"] = site_id
	s["role"] = role
	s["safe"] = bool(opts.get("safe", false))
	s["front"] = bool(opts.get("front", false))
	s["kind"] = str(opts.get("kind", ""))
	if opts.has("accepts"):
		s["accepts"] = _str_array(opts.get("accepts", []))
	if opts.has("produces"):
		s["produces"] = _str_array(opts.get("produces", []))
	if not s.has("stock"):
		s["stock"] = {}
	# 采集点：账本里只有「采」（扣）这一个方向，没有任何"给采集点充能"的入口，
	# 所以初始存量必须在这里铺成总容量。不铺的话 remaining() 恒为 0、
	# depleted() 恒 true，start() 直接返回 false —— 站点摆出来了、账上也有，
	# 就是按 E 挖不动（S8 烟雾测试实测出来的）。
	# 只在**第一次**登记时铺底：重摆实体 / 重复登记不会把已挖掉的量洗回去。
	if role == ROLE_NODE and s["kind"] != "":
		var st0: Dictionary = s["stock"]
		if not st0.has(s["kind"]):
			st0[s["kind"]] = LogiDefs.node_capacity(s["kind"])
	if not s.has("queue"):
		s["queue"] = []
	if not s.has("batch"):
		s["batch"] = {}
	if not s.has("cooldown"):
		s["cooldown"] = 0.0
	if not s.has("out_clock"):
		s["out_clock"] = 0.0
	if not s.has("tier"):
		s["tier"] = 0
	_sites[site_id] = s


func _str_array(v: Variant) -> Array[String]:
	var out: Array[String] = []
	for k in (v as Array):
		out.append(str(k))
	return out


## 这个点收哪几种物资（空 = 不限）
func accepts_of(site_id: String) -> Array[String]:
	var s := _site(site_id)
	if not s.has("accepts"):
		return []
	return (s["accepts"] as Array[String]).duplicate()


## 这个点能产哪几种成品（空 = 不限，只对精炼厂有意义）
func produces_of(site_id: String) -> Array[String]:
	var s := _site(site_id)
	if not s.has("produces"):
		return []
	return (s["produces"] as Array[String]).duplicate()


## 收不收这种物资（白名单空 = 都收）
func accepts(site_id: String, kind: String) -> bool:
	var a := accepts_of(site_id)
	return a.is_empty() or a.has(kind)


func has_site(site_id: String) -> bool:
	return _sites.has(site_id)


func site_ids() -> Array[String]:
	var out: Array[String] = []
	for k in _sites.keys():
		out.append(str(k))
	out.sort()
	return out


func role_of(site_id: String) -> String:
	return str((_site(site_id) as Dictionary).get("role", ""))


func _site(site_id: String) -> Dictionary:
	return {} if not _sites.has(site_id) else _sites[site_id] as Dictionary


# ---------------------------------------------------------------- 库存读写

func stock_of(site_id: String, kind: String) -> float:
	return float((_site(site_id).get("stock", {}) as Dictionary).get(kind, 0.0))


## 这个站点这种物资能装多少。采集点是它的总存量，其余走 `pile_capacity`。
func capacity_of(site_id: String, kind: String) -> float:
	var s := _site(site_id)
	if s.is_empty():
		return 0.0
	if str(s.get("role", "")) == ROLE_NODE:
		return LogiDefs.node_capacity(kind)
	return LogiDefs.pile_capacity(kind, bool(s.get("safe", false)))


func room_of(site_id: String, kind: String) -> float:
	return maxf(capacity_of(site_id, kind) - stock_of(site_id, kind), 0.0)


## 往站点里存。**唯二**能加库存的入口之一（另一个是精炼产出）。
## 返回实际收下的量：受单笔上限 + 库容两道夹。采集点不收料（返回 0）。
func submit(site_id: String, kind: String, amount: float, who := "") -> float:
	if not enabled or amount <= 0.0:
		return 0.0
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) == ROLE_NODE:
		return 0.0
	if not LogiDefs.KINDS.has(kind):
		return 0.0
	# 白名单（S9 加工链）：锯木厂不收矿石，装配厂不收原木。
	# 夹在这一层而不是面板上，是因为"绕过面板直接落账"这条路必须一样被夹住。
	if not accepts(site_id, kind):
		return 0.0
	var take := minf(amount, LogiDefs.num("stockpile", "per_tx_max", 40.0))
	take = minf(take, room_of(site_id, kind))
	if take <= 0.0:
		return 0.0
	_add(site_id, kind, take)
	_log_add(site_id, kind, take, who, "存")
	return take


## 从站点里取。返回实际给到的量（同样受单笔上限夹）。
func withdraw(site_id: String, kind: String, amount: float, who := "") -> float:
	if not enabled or amount <= 0.0:
		return 0.0
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) == ROLE_NODE:
		return 0.0
	var take := minf(amount, LogiDefs.num("stockpile", "per_tx_max", 40.0))
	take = minf(take, stock_of(site_id, kind))
	if take <= 0.0:
		return 0.0
	_add(site_id, kind, -take)
	_log_add(site_id, kind, -take, who, "取")
	return take


## 采集：**只**对采集点用。从存量里挖一块出来，挖空了就返回 0（等再生）。
func harvest(site_id: String, amount := 0.0, who := "") -> float:
	if not enabled:
		return 0.0
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != ROLE_NODE:
		return 0.0
	var kind := str(s.get("kind", ""))
	if kind == "":
		return 0.0
	var want := amount if amount > 0.0 else LogiDefs.node_amount(kind)
	var take := minf(want, stock_of(site_id, kind))
	if take <= 0.0:
		return 0.0
	_add(site_id, kind, -take)
	_log_add(site_id, kind, -take, who, "采")
	return take


func _add(site_id: String, kind: String, delta: float) -> void:
	var s := _site(site_id)
	if s.is_empty():
		return
	var st: Dictionary = s["stock"]
	st[kind] = maxf(float(st.get(kind, 0.0)) + delta, 0.0)
	stock_changed.emit(site_id, kind, float(st[kind]))


## 采集的"按个儿搬"版本：背包一格装一个，所以这里把单次产出**向下取整**。
## 那点凑不满一个的零头算装车损耗（账上扣了、手里没多），不做找回——
## Foxhole 里铲车铲不满一铲也是这么没的。
func harvest_units(site_id: String, room: int, who := "") -> int:
	if room <= 0:
		return 0
	var want := minf(LogiDefs.node_amount(_kind_of(site_id)), float(room))
	var got := harvest(site_id, want, who)
	return int(floorf(got + 0.0001))


func _kind_of(site_id: String) -> String:
	return str(_site(site_id).get("kind", ""))


## 最近 n 条存取日志（新的在前）。
func log_lines(n := 20) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var from := maxi(_log.size() - n, 0)
	for i in range(_log.size() - 1, from - 1, -1):
		out.append(_log[i])
	return out


func _log_add(site_id: String, kind: String, delta: float, who: String, act: String) -> void:
	var e := {
		"t": snappedf(_clock, 0.1), "site": site_id, "kind": kind,
		"delta": snappedf(delta, 0.01), "who": who, "act": act,
	}
	_log.append(e)
	if _log.size() > MAX_LOG:
		_log = _log.slice(_log.size() - MAX_LOG)
	log_added.emit(e)


# ---------------------------------------------------------------- 采集点再生

## 采空之后开始计时，到点回一点（逼你换点，而不是蹲一个点）。
func _tick_nodes(delta: float) -> void:
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		if str(s.get("role", "")) != ROLE_NODE:
			continue
		var kind := str(s.get("kind", ""))
		if kind == "" or stock_of(str(id), kind) > 0.0:
			continue
		var cd := float(s.get("cooldown", 0.0)) + delta
		if cd < LogiDefs.num("node", "depleted_cooldown", 240.0):
			s["cooldown"] = cd
			continue
		s["cooldown"] = 0.0
		_add(str(id), kind,
			LogiDefs.node_capacity(kind) * LogiDefs.num("node", "depleted_restore", 0.3))


func node_cooldown_left(site_id: String) -> float:
	var s := _site(site_id)
	if str(s.get("role", "")) != ROLE_NODE:
		return 0.0
	return maxf(LogiDefs.num("node", "depleted_cooldown", 240.0)
		- float(s.get("cooldown", 0.0)), 0.0)


# ---------------------------------------------------------------- 精炼（第 2 环）

## 下一批做什么。队列满了 / 不是成品 / 没这种配方就 false。
## 队列上限 `queue_max` 是 Foxhole 那套"订单排队"，不是产能上限。
func enqueue(site_id: String, out: String, who := "") -> bool:
	if not enabled:
		return false
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != ROLE_REFINE:
		return false
	if LogiDefs.recipe(out).is_empty():
		return false
	# 加工场所白名单（S9 · S-49）：锯木厂只出木板、装配厂只出零件。
	# 和 `submit` 的 accepts 夹同一层理由——绕过面板直接下单也得被夹住。
	var prod := produces_of(site_id)
	if not prod.is_empty() and not prod.has(out):
		return false
	var q: Array = s["queue"]
	if q.size() >= LogiDefs.int_num("refine", "queue_max", 4):
		return false
	q.append(out)
	_log_add(site_id, out, 0.0, who, "下单")
	return true


func queue_of(site_id: String) -> Array[String]:
	var out: Array[String] = []
	for k in (_site(site_id).get("queue", []) as Array):
		out.append(str(k))
	return out


## 取消队列里第 i 单（还没开工的才能取消：正在烧的那批是 0 号，允许砍）。
func cancel(site_id: String, index: int) -> bool:
	var s := _site(site_id)
	if s.is_empty():
		return false
	var q: Array = s["queue"]
	if index < 0 or index >= q.size():
		return false
	if index == 0:
		s["batch"] = {}
	q.remove_at(index)
	return true


## 正在烧的那一批的进度 0~1（没在烧给 0）
func batch_progress(site_id: String) -> float:
	var b := _site(site_id).get("batch", {}) as Dictionary
	if b.is_empty():
		return 0.0
	var total := maxf(float(b.get("total", 1.0)), 0.001)
	return clampf(1.0 - float(b.get("left", 0.0)) / total, 0.0, 1.0)


func _tick_refineries(delta: float) -> void:
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		if str(s.get("role", "")) != ROLE_REFINE:
			continue
		var q: Array = s["queue"]
		if q.is_empty():
			continue
		var out := str(q[0])
		var r := LogiDefs.recipe(out)
		if r.is_empty():
			q.remove_at(0)
			continue
		var b: Dictionary = s["batch"]
		if b.is_empty():
			# 前线产能打折 = 耗时变长（把精炼推到前面能省一趟路，但产能打对折）
			var rate := maxf(_refine_rate(s), 0.01)
			b = {"out": out, "total": float(r["time"]) / rate,
				"left": float(r["time"]) / rate}
			s["batch"] = b
		b["left"] = float(b["left"]) - delta
		if float(b["left"]) > 0.0:
			continue
		# 到点了才扣料：料不够就**停在 0 等**（Foxhole 的订单等料），不吞玩家的东西
		var ins := _recipe_inputs(r)
		var cost := float(r.get("in_cost", 0.0))
		var enough := true
		for k in ins:
			if stock_of(str(id), k) + 0.0001 < cost:
				enough = false
				break
		if not enough:
			b["left"] = 0.0
			continue
		# 多段链的装配厂要木板 + 锭**各** cost 个，所以要逐个扣
		for k in ins:
			_add(str(id), k, -cost)
		var got := minf(float(r["out"]), room_of(str(id), out))
		_add(str(id), out, got)
		s["batch"] = {}
		q.remove_at(0)
		_log_add(str(id), out, got, "", "产")
		batch_done.emit(str(id), out, got)


## 配方的输入列表（兼容单输入的旧字典）
func _recipe_inputs(r: Dictionary) -> Array[String]:
	if r.has("ins"):
		var out: Array[String] = []
		for k in (r["ins"] as Array):
			out.append(str(k))
		return out
	if r.has("in"):
		return [str(r["in"])] as Array[String]
	return [] as Array[String]


func _refine_rate(s: Dictionary) -> float:
	return LogiDefs.num("refine", "front_rate", 0.45) if bool(s.get("front", false)) \
		else LogiDefs.num("refine", "safe_rate", 1.0)


# ---------------------------------------------------------------- 据点消耗（第 5 环）

## 满足率：四类补给里**最短的那块板**说了算。
## 库存够烧 `buffer` 分钟 = 满供（T0），所以"够用"不是"现在还有"，是"还能撑多久"。
func outpost_ratio(site_id: String) -> float:
	var s := _site(site_id)
	if s.is_empty():
		return 0.0
	var buf := maxf(LogiDefs.num("outpost", "buffer", 12.0), 0.001)
	var worst := 1.0
	for kind in LogiDefs.SUPPLY:
		var per_min := LogiDefs.outpost_rate(kind) * 60.0
		if per_min <= 0.0:
			continue
		var need := per_min * buf
		worst = minf(worst, clampf(stock_of(site_id, kind) / need, 0.0, 1.0))
	return worst


func outpost_tier(site_id: String) -> int:
	return LogiDefs.tier_of(outpost_ratio(site_id))


func _tick_outposts(delta: float) -> void:
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		if str(s.get("role", "")) != ROLE_OUTPOST:
			continue
		s["out_clock"] = float(s.get("out_clock", 0.0)) + delta
		var tick := maxf(LogiDefs.num("outpost", "tick", 5.0), 0.1)
		if float(s["out_clock"]) < tick:
			continue
		var span := float(s["out_clock"])
		s["out_clock"] = 0.0
		for kind in LogiDefs.SUPPLY:
			var want := LogiDefs.outpost_rate(kind) * span
			if want <= 0.0:
				continue
			var got := minf(want, stock_of(str(id), kind))
			if got > 0.0:
				_add(str(id), kind, -got)
				_log_add(str(id), kind, -got, "", "耗")
		var tier := outpost_tier(str(id))
		if tier != int(s.get("tier", 0)):
			s["tier"] = tier
			outpost_tier_changed.emit(str(id), tier)


## 手动跑一次结算（自检 / 无帧循环时用）。和 `_process` 走同一套逻辑。
func tick(delta: float) -> void:
	if not enabled:
		return
	_clock += delta
	_tick_nodes(delta)
	_tick_refineries(delta)
	_tick_outposts(delta)


# ---------------------------------------------------------------- 由布局摆实体

## 按 `layout_path` + `extra_layout_paths` 里的布局表摆出采集点 / 精炼厂 /
## 仓库 / 据点 / 商人。
## 为什么由服务来摆而不是写进 main.tscn：数量和坐标是会反复挪的东西
## （和 `RustZoneLayout` 一个道理），挪一次不该改一次场景。
func _spawn_from_layout() -> void:
	var paths: Array[String] = []
	if layout_path != "":
		paths.append(LevelData.layout("logi_sites", layout_path))
	# S9 的加工链 / 商人另开一张表叠上来：level34 那 9 个点是 s8 烟雾测试的
	# 断言对象，直接换 `layout_path` 等于把上一阶段的回归红线拆了。
	for p in extra_layout_paths:
		if p != "" and not paths.has(p):
			paths.append(p)
	for p in paths:
		await _spawn_layout(p)


func _spawn_layout(path: String) -> void:
	var res := load(path) as LogiSites
	if res == null:
		push_warning("[logi] 读不到布局表 %s，这一局没有后勤实体" % path)
		return
	var probs := res.problems()
	if not probs.is_empty():
		push_warning("[logi] 布局表有问题：%s" % "；".join(probs))
	# 等几帧：主场景的碰撞 / 地形要落定，否则贴地高度会算错
	for _i in 6:
		await get_tree().physics_frame
	var host := get_parent() if get_parent() != null else self
	for n in res.nodes:
		_place(SCENE_NODE, host, n as Dictionary)
	for n in res.refineries:
		_place(SCENE_REFINERY, host, n as Dictionary)
	for n in res.stockpiles:
		_place(SCENE_STOCKPILE, host, n as Dictionary)
	# 据点：先登记（账本从今天就开始烧），再摆实体。
	# 顺序不能反——实体没摆出来（缺场景 / 掉进虚空）时账本照样要烧，
	# 否则等接上 M2 守军时玩家看到的会是"莫名其妙满供"。
	for o in res.outposts:
		var od := o as Dictionary
		register_site(str(od.get("id", "")), ROLE_OUTPOST)
		_place(SCENE_OUTPOST, host, od)
	# 商人 / 回收口**不进账本**：见 `logi_trader.gd` 顶部那三条边界。
	for t in res.traders:
		_place(SCENE_TRADER, host, t as Dictionary)
	print("[logi] 布局 %s 摆好：采集点 %d 精炼 %d 仓库 %d 据点 %d 商人 %d" % [
		res.display_name, res.nodes.size(), res.refineries.size(),
		res.stockpiles.size(), res.outposts.size(), res.traders.size()])
	LogiVersionState.apply_visibility(get_tree())


func _place(path: String, host: Node, d: Dictionary) -> void:
	var sc := load(path) as PackedScene
	if sc == null:
		push_warning("[logi] 场景不存在：%s" % path)
		return
	var inst := sc.instantiate() as Node3D
	if inst == null:
		return
	inst.name = str(d.get("id", "LogiSite"))
	# 布局表那条叫 `id`，实体上的属性叫 `site_id`（四个脚本都叫这个名）。
	# 这两个名字必须在这里对上——对不上就是"实体摆出来了、账本里没这个点"，
	# 采集 / 精炼 / 存取全掉进空账，且不会报错（S8 烟雾测试第一轮就栽在这）。
	if "site_id" in inst:
		inst.set("site_id", inst.name)
	# 单值键直接拷；白名单是数组，走 `_str_array` 转成 Array[String]——
	# .tres 里存的是无类型 Array，直接塞给 @export Array[String] 会静默变空。
	# `pay_mult` 是商人的结算折扣（前线回收口打折）。它和 safe/front 一样是单值键，
	# 漏在这里的结果就是"表上写了 0.8、场上实体还是 1.0"，且不报错（和上面 id 那条同一类坑）。
	for k in ["kind", "front", "safe", "pay_mult"]:
		if d.has(k) and k in inst:
			inst.set(k, d[k])
	for k in ["accepts", "produces"]:
		if d.has(k) and k in inst:
			inst.set(k, _str_array(d[k]))
	var p := Vector3(float((d.get("pos", Vector2.ZERO) as Vector2).x), 0.0,
		float((d.get("pos", Vector2.ZERO) as Vector2).y))
	host.add_child(inst)
	p.y = _ground_height(p)
	inst.global_position = p
	_spawned.append(inst)


## 贴地：从关卡最高处往下打一条射线（和 `enemy_test._ground_height` 同一套思路）。
func _ground_height(xz: Vector3) -> float:
	var vp := get_viewport()
	if vp == null:
		return xz.y
	var world := vp.get_world_3d()
	if world == null:
		return xz.y
	var space := world.direct_space_state
	if space == null:
		return xz.y
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, 120.0, xz.z), Vector3(xz.x, -80.0, xz.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else xz.y


## 面板 / 自检用的一行摘要。
func dump() -> String:
	var parts := PackedStringArray()
	for id in site_ids():
		var role := role_of(id)
		var s := _site(id)
		var detail := ""
		match role:
			ROLE_NODE:
				detail = "%s %.0f/%.0f 冷却 %.0fs" % [
					LogiDefs.kind_name(str(s.get("kind", ""))),
					stock_of(id, str(s.get("kind", ""))), capacity_of(id, str(s.get("kind", ""))),
					node_cooldown_left(id)]
			ROLE_REFINE:
				detail = "队列 %d 进度 %.0f%%" % [queue_of(id).size(), batch_progress(id) * 100.0]
			ROLE_OUTPOST:
				detail = "%s 满足率 %.0f%%" % [LogiDefs.tier_name(outpost_tier(id)),
					outpost_ratio(id) * 100.0]
			_:
				var it := PackedStringArray()
				for kind in LogiDefs.KINDS:
					var v := stock_of(id, kind)
					if v > 0.0:
						it.append("%s%.0f" % [LogiDefs.kind_name(kind), v])
				detail = " ".join(it) if not it.is_empty() else "空"
		parts.append("  %s[%s] %s" % [id, role, detail])
	return "\n".join(parts) if not parts.is_empty() else "  （没有站点）"
