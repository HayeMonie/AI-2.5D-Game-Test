class_name LogiServiceV2
extends Node
## 后勤 v2 的**唯一账本**（LOG.1 + LOG.0 的运行时）。
##
## 和 v1 `LogiService` 同款的定死规则：**场上任何 UI / 实体都不许直接改库存**，
## 只能调 `submit` / `withdraw` / `harvest` / `enqueue`，由本节点落账。
##
## 差别：站点从 4 角色扩到 6 角色（field / refinery / factory / depot / base / trader），
## 物资走三层 12 类（`LogiMats`），配方允许多出口，**工厂按补给类别排队**，
## 后方厂区有一条自动底盘产能（L-51）。
##
## 订单归属与充公（LOG.3）也在这层：个人单 / 公共单双轨、queued→running→done→claimed
## 状态机（expired = 个人单超时充公）、撤单与手动转公共。仍不引入的（后续组接管）：
## 箱散分账（LOG.5）、托运计价（LOG.4）。
## 但按那一层的形状留了口：`submit` / `withdraw` 都带 form，`enqueue` 带 who。

signal stock_changed(site_id: String, kind: String, amount: float)
signal batch_done(site_id: String, kind: String, amount: float)
signal base_tier_changed(site_id: String, tier: int)
signal log_added(entry: Dictionary)

const GROUP := "logi_v2_service"

## v2 实体脚本（不单独建 .tscn：节点和脚本是一回事，省一层间接）
const SITE_SCRIPT := "res://games/duckov/scripts/logistics/v2/logi_site_v2.gd"

## MAP.0（M-01）：当前关卡配了 `logi_sites_v2_<id>.tres` 就用它。
const LevelData := preload("res://games/duckov/scripts/level/level_data.gd")
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")

@export var layout_path := "res://games/duckov/data/logi_sites_v2_level34.tres"
## 关掉就不摆实体也不结算（GM 面板的开关拨它）
@export var auto_spawn := true
@export var enabled := true

const MAX_LOG := 500

var _sites: Dictionary = {}
var _log: Array[Dictionary] = []
var _clock := 0.0
var _spawned: Array[Node] = []
var _auto_accum: Dictionary = {}
var _orders: Dictionary = {}
var _next_order := 1
var _garrison_accum := 0.0
## NET-16：客户端收到第一份权威镜像前，本地登记也用同一套开局库存。
var _mirror_received := false


# ---------------------------------------------------------------- 生命周期

func _ready() -> void:
	add_to_group(GROUP)
	LogiMats.boot()
	if auto_spawn:
		_spawn_from_layout()


func _process(delta: float) -> void:
	if not enabled:
		return
	tick(delta)


## 树里那一个 v2 服务。别处要 access 就走这里，不要自己 new。
static func of(tree: SceneTree) -> LogiServiceV2:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as LogiServiceV2
		if s != null:
			return s
	return null


func set_enabled(on: bool) -> void:
	enabled = on


func is_enabled() -> bool:
	return enabled


## 联机（NET-16）：本进程是不是这本账的**权威侧**。
##
## 单机 / 监听主机 / 专用服务器为真；纯客户端为假 —— 客户端只保留一份镜像，
## 不推进生产、不落任何一笔账。这里每帧现查 NetService，而不是在 `_ready`
## 里缓存：主场景先建本节点、后 boot NetService，`_ready` 里问会拿到
## "还没有联机服务"的错误答案。
func is_net_authority() -> bool:
	var ns := NetService.of(get_tree())
	if ns == null:
		return true
	return NetDefs.simulates(ns.role)


## 权威侧：把账本打成镜像。`sig` 是上一次发出去的签名，条目没变就跳过，
## 1 Hz 差异包只带真正动过的站点 / 订单。
## 返回 {sites, orders, next, clock, sig}；`sig` 留在服务端，不下发。
##
## 站点行是**紧凑行**，不是内部字典：库存取整、进度按千分比、队列只带条数。
## 前线基地每秒都在掉零点几的补给，直接发内部 float 字典会变成 8 个站点
## 每秒重发（实测 4 KB/s）；取整后同一批站点十几秒才变一次。
func net_image(sig: Dictionary = {}) -> Dictionary:
	var old_sites: Dictionary = sig.get("sites", {})
	var old_orders: Dictionary = sig.get("orders", {})
	var new_sig := {"sites": {}, "orders": {}}
	var sites := {}
	for id in _sites.keys():
		var row := _net_row(str(id))
		var txt := str(row)
		new_sig["sites"][str(id)] = txt
		if str(old_sites.get(str(id), "")) != txt:
			sites[str(id)] = row
	var orders := {}
	for oid in _orders.keys():
		var txt2 := str(_orders[oid])
		new_sig["orders"][str(oid)] = txt2
		if str(old_orders.get(str(oid), "")) != txt2:
			orders[str(oid)] = (_orders[oid] as Dictionary).duplicate(true)
	return {
		"sites": sites, "orders": orders, "next": _next_order,
		"clock": _clock, "sig": new_sig,
	}


## 一个站点的紧凑行：[库存, 生产槽, 回料冷却秒, 等级, 预留量]。
## 库存 / 预留量取整；生产槽 {out: [队列条数, 进度千分比, 完成待取条数]}。
func _net_row(sid: String) -> Array:
	var s: Dictionary = _sites[sid]
	var stock := {}
	var raw_stock: Dictionary = s.get("stock", {})
	for k in raw_stock.keys():
		var v := int(floorf(float(raw_stock[k]) + 0.001))
		if v > 0:
			stock[str(k)] = v
	var cats := {}
	var raw_cats: Dictionary = s.get("cats", {})
	for out in raw_cats.keys():
		var slot: Dictionary = raw_cats[out]
		var qn := (slot.get("queue", []) as Array).size()
		var p := 0
		var run: Dictionary = slot.get("running", {})
		if not run.is_empty():
			p = int(roundf(progress_of(sid, str(out)) * 1000.0))
		var done := (slot.get("done", []) as Array).size()
		if qn > 0 or p > 0 or done > 0:
			cats[str(out)] = [qn, p, done]
	var reserve := {}
	var raw_res: Dictionary = s.get("reserve", {})
	for k2 in raw_res.keys():
		var rv := int(floorf(float(raw_res[k2]) + 0.001))
		if rv > 0:
			reserve[str(k2)] = rv
	return [stock, cats, int(ceilf(float(s.get("cooldown", 0.0)))),
		int(s.get("tier", 0)), reserve]


## 权威侧：单个站点的镜像（意图回执里带，面板不用等下一个 tick）。
func net_site_image(site_id: String) -> Dictionary:
	var sites := {}
	if _sites.has(site_id):
		sites[site_id] = _net_row(site_id)
	var orders := {}
	if _sites.has(site_id):
		var cats: Dictionary = (_sites[site_id] as Dictionary).get("cats", {})
		for out in cats.keys():
			var slot: Dictionary = cats[out]
			var pool: Array = (slot.get("queue", []) as Array).duplicate()
			pool.append_array(slot.get("done", []) as Array)
			if not (slot.get("running", {}) as Dictionary).is_empty():
				pool.append(slot.get("running", {}))
			for o in pool:
				var od := o as Dictionary
				var oid := int(od.get("order_id", 0))
				if oid > 0:
					orders[str(oid)] = od.duplicate(true)
	return {"sites": sites, "orders": orders, "next": _next_order}


## 客户端：把服务器下发的镜像落到本地账本上，面板 / 队伍物资都只读这本账。
## 权威侧调用直接忽略 —— 服务器不会被客户端覆盖。
func net_apply(image: Dictionary) -> void:
	if is_net_authority() or image.is_empty():
		return
	_mirror_received = true
	var sites: Dictionary = image.get("sites", {})
	for id in sites.keys():
		var sid := str(id)
		if not _sites.has(sid):
			continue
		var s: Dictionary = _sites[sid]
		var row := sites[id] as Array
		if row.size() < 5:
			continue
		s["stock"] = _int_dict(row[0])
		s["cats"] = _cats_from_row(row[1])
		s["cooldown"] = float(row[2])
		s["tier"] = int(row[3])
		s["reserve"] = _int_dict(row[4])
		_sites[sid] = s
	var orders: Dictionary = image.get("orders", {})
	for oid in orders.keys():
		_orders[int(oid)] = (orders[oid] as Dictionary).duplicate(true)
	if image.has("next"):
		_next_order = int(image["next"])
	if image.has("clock"):
		_clock = float(image["clock"])


func _int_dict(raw: Variant) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for k in (raw as Dictionary).keys():
			out[str(k)] = float((raw as Dictionary)[k])
	return out


## 紧凑生产槽 → 客户端内部结构。队列只补"条数"（面板只读条数，明细走 `_orders`），
## 进度用 left/total 还原，`progress_of` 读出来的千分比和服务器一致。
func _cats_from_row(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for o in (raw as Dictionary).keys():
		var v := (raw as Dictionary)[o] as Array
		if v.size() < 2:
			continue
		var qn := int(v[0])
		var p := int(v[1])
		var done := int(v[2]) if v.size() > 2 else 0
		var que: Array = []
		for _i in qn:
			que.append({"order_id": 0, "state": "queued"})
		var dn: Array = []
		for _j in done:
			dn.append({"order_id": 0, "state": "done"})
		out[str(o)] = {
			"queue": que,
			"running": {} if p <= 0 else {"left": 1.0 - float(p) / 1000.0, "total": 1.0},
			"done": dn,
		}
	return out


## 自检 / 无帧循环时手动推进，和 `_process` 走同一套逻辑。
func tick(delta: float) -> void:
	if not enabled:
		return
	# NET-16：生产 / 基地消耗 / 回料 / 订单超时只在权威侧推进，客户端等镜像
	if not is_net_authority():
		return
	_clock += delta
	_tick_fields(delta)
	_tick_production(delta)
	_tick_auto(delta)
	_tick_orders(delta)
	# 前线基地只在本队玩家复活时扣兵员补给；时间推进不再消耗任何库存。


# ---------------------------------------------------------------- 站点登记

## opts：zone（safe / cache / front）/ kind（资源田的物资）/ accepts / produces /
## faction（阵营归属；留空 = 全图共享，资源田就是这样）
## 角色不在 6 种之一 -> 拒绝登记（L-07 的角色校验）
func register_site(site_id: String, role: String, opts := {}) -> bool:
	if site_id == "" or not LogiSitesV2.ROLES.has(role):
		push_warning("[logi-v2] 角色不对，登记失败：%s / %s" % [site_id, role])
		return false
	var s: Dictionary = _sites.get(site_id, {})
	s["id"] = site_id
	s["role"] = role
	s["zone"] = str(opts.get("zone", LogiSitesV2.ZONE_CACHE))
	s["kind"] = str(opts.get("kind", ""))
	s["faction"] = str(opts.get("faction", LogiSitesV2.FACTION_SHARED))
	s["front"] = s["zone"] == LogiSitesV2.ZONE_FRONT
	s["safe"] = s["zone"] == LogiSitesV2.ZONE_SAFE
	if opts.has("accepts"):
		s["accepts"] = _str_array(opts.get("accepts", []))
	if opts.has("produces"):
		s["produces"] = _str_array(opts.get("produces", []))
	if not s.has("stock"):
		s["stock"] = {}
	if not s.has("cats"):
		s["cats"] = {}
	if not s.has("cooldown"):
		s["cooldown"] = 0.0
	if not s.has("out_clock"):
		s["out_clock"] = 0.0
	if not s.has("tier"):
		s["tier"] = 0
	if not s.has("reserve"):
		s["reserve"] = {}
	_sites[site_id] = s
	# BUG-102～104 ｜ 新局默认仓库 12 槽按 cap_of 预置满额；四条封箱补给
	# （ammo/repair/fuel/shirt）也走这里，面板读数与账本始终同源。
	if role == LogiSitesV2.ROLE_DEPOT and not s.has("seeded"):
		s["seeded"] = true
		_seed_depot(site_id, bool(s.get("front", false)))
	# 资源田：第一次登记时铺满总存量（重摆实体不会把已挖掉的洗回去）
	if role == LogiSitesV2.ROLE_FIELD and s["kind"] != "":
		var st0: Dictionary = s["stock"]
		if not st0.has(s["kind"]):
			st0[s["kind"]] = LogiMats.node_capacity(s["kind"])
	# 前线基地：只给按次消费的兵员补给，不给四类时间消耗库存。
	if role == LogiSitesV2.ROLE_BASE and not s.has("seeded"):
		s["seeded"] = true
		_add(site_id, "shirt", LogiMats.num("scale", "shirt_start", 20.0))
	return true


func _str_array(v: Variant) -> Array[String]:
	var out: Array[String] = []
	for k in (v as Array):
		out.append(str(k))
	return out


## 开局仓库的权威口径：每种物资 = LogiMats.cap_of(kind)，前线库沿用 ×0.5。
func _seed_depot(site_id: String, front: bool) -> void:
	var stock: Dictionary = (_sites[site_id] as Dictionary)["stock"]
	for kind in LogiMats.KINDS:
		stock[kind] = LogiMats.cap_of(kind, front)


## 客户端在收到第一份镜像前也按权威开局库存登记，重连 / 晚加入不会先闪 0。
func has_authoritative_start() -> bool:
	return is_net_authority() or _mirror_received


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


func zone_of(site_id: String) -> String:
	return str((_site(site_id) as Dictionary).get("zone", ""))


func faction_of(site_id: String) -> String:
	return str((_site(site_id) as Dictionary).get("faction", ""))


## 共享站点（现在的四块资源田）：两队都能用，账本也就只有一份。
func is_shared(site_id: String) -> bool:
	return faction_of(site_id) == LogiSitesV2.FACTION_SHARED


## 这个阵营自己的站点 id（**不含共享站点**，共享的走 `shared_sites()`）。
func sites_of(faction: String, role := "") -> Array[String]:
	var out: Array[String] = []
	if faction == "":
		return out
	for id in site_ids():
		if faction_of(id) != faction:
			continue
		if role != "" and role_of(id) != role:
			continue
		out.append(id)
	return out


func shared_sites(role := "") -> Array[String]:
	var out: Array[String] = []
	for id in site_ids():
		if not is_shared(id):
			continue
		if role != "" and role_of(id) != role:
			continue
		out.append(id)
	return out


## 队伍账本：本队站点按物资求和（共享资源田不算进去，面板单独一块显示）。
func team_stock(faction: String, kind: String) -> float:
	var total := 0.0
	for id in sites_of(faction):
		total += stock_of(id, kind)
	return total


## 队伍总库容：只算**收这种物资**的站点（大库 / 中转仓 / 前线基地），
## 精炼厂兵工厂之类的过路库存不重复计入，免得"容量"看起来比实际大。
func team_capacity(faction: String, kind: String) -> float:
	var total := 0.0
	for id in sites_of(faction):
		if not accepts_of(id).has(kind):
			continue
		total += capacity_of(id, kind)
	return total


## 本队的前线基地（不含安全区保底重生点）。
func team_bases(faction: String) -> Array[String]:
	var out: Array[String] = []
	for id in sites_of(faction, LogiSitesV2.ROLE_BASE):
		if zone_of(id) == LogiSitesV2.ZONE_FRONT:
			out.append(id)
	return out


## 这个阵营的玩家能不能用这个站点：共享站点谁都能用，其余只有本队的。
func can_use(faction: String, site_id: String) -> bool:
	if site_id == "" or not has_site(site_id):
		return false
	if is_shared(site_id):
		return true
	return faction != "" and faction_of(site_id) == faction


func _site(site_id: String) -> Dictionary:
	return {} if not _sites.has(site_id) else _sites[site_id] as Dictionary


# ---------------------------------------------------------------- 白名单（L-12 的最小形态）

## 每个角色默认收什么 / 产什么；站点表里写了 accepts / produces 就用表里的。
const ROLE_ACCEPTS := {
	LogiSitesV2.ROLE_FIELD: [],
	LogiSitesV2.ROLE_REFINERY: LogiMats.RAW,
	LogiSitesV2.ROLE_FACTORY: LogiMats.MAT,
	LogiSitesV2.ROLE_DEPOT: LogiMats.KINDS,
	LogiSitesV2.ROLE_BASE: LogiMats.BASE_ACCEPTS,
	LogiSitesV2.ROLE_TRADER: [],
}
const ROLE_PRODUCES := {
	LogiSitesV2.ROLE_REFINERY: LogiMats.MAT,
	LogiSitesV2.ROLE_FACTORY: LogiMats.SUPPLY,
}


func accepts_of(site_id: String) -> Array[String]:
	var s := _site(site_id)
	if s.has("accepts"):
		return (s["accepts"] as Array[String]).duplicate()
	var role := str(s.get("role", ""))
	if ROLE_ACCEPTS.has(role):
		return (ROLE_ACCEPTS[role] as Array[String]).duplicate()
	return []


func produces_of(site_id: String) -> Array[String]:
	var s := _site(site_id)
	if s.has("produces"):
		return (s["produces"] as Array[String]).duplicate()
	var role := str(s.get("role", ""))
	if ROLE_PRODUCES.has(role):
		return (ROLE_PRODUCES[role] as Array[String]).duplicate()
	return []


## 收不收这种物资（白名单空 = 都收）
func accepts(site_id: String, kind: String, units := 0.0) -> bool:
	var s := _site(site_id)
	if s.is_empty():
		return false
	# 资源田只出不进（没有任何"给采集点充能"的入口）
	if str(s.get("role", "")) == LogiSitesV2.ROLE_FIELD:
		return false
	var a := accepts_of(site_id)
	if not a.is_empty() and not a.has(kind):
		return false
	# 前线基地只收箱（L-09 的最小判定）：必须整箱入库
	if str(s.get("role", "")) == LogiSitesV2.ROLE_BASE:
		var cs := LogiMats.crate_size(kind)
		if cs <= 0 or units <= 0.0:
			return false
		if not is_equal_approx(fmod(units, float(cs)), 0.0):
			return false
	return true


func produces(site_id: String, out: String) -> bool:
	var s := _site(site_id)
	if s.is_empty():
		return false
	if s.has("produces"):
		return (s["produces"] as Array[String]).has(out)
	var role := str(s.get("role", ""))
	if ROLE_PRODUCES.has(role):
		return (ROLE_PRODUCES[role] as Array[String]).has(out)
	return false


# ---------------------------------------------------------------- 库存读写

func stock_of(site_id: String, kind: String) -> float:
	return float((_site(site_id).get("stock", {}) as Dictionary).get(kind, 0.0))


## 某种物资在这个站点能装多少。资源田看总存量，其余看库容。
func capacity_of(site_id: String, kind: String) -> float:
	var s := _site(site_id)
	if s.is_empty():
		return 0.0
	if str(s.get("role", "")) == LogiSitesV2.ROLE_FIELD:
		return LogiMats.node_capacity(kind)
	return LogiMats.cap_of(kind, bool(s.get("front", false)))


func room_of(site_id: String, kind: String) -> float:
	return maxf(capacity_of(site_id, kind) - stock_of(site_id, kind), 0.0)


## L-30 基地保留量。只对 base 生效；常规消耗和 withdraw 都不能吃掉这一层。
func set_reserve(site_id: String, kind: String, units: float) -> void:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
		return
	var r: Dictionary = s["reserve"]
	r[kind] = maxf(units, 0.0)


func reserve_of(site_id: String, kind: String) -> float:
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
		return 0.0
	return maxf(float((s.get("reserve", {}) as Dictionary).get(kind, 0.0)), 0.0)


func available_of(site_id: String, kind: String) -> float:
	return maxf(stock_of(site_id, kind) - reserve_of(site_id, kind), 0.0)


## 往站点里存。**唯一**能加库存的两个入口之一（另一个是产出）。
## 返回实际收下的量：受 form 单笔上限 + 库容两道夹；错投一律 0（货留在手上）。
func submit(site_id: String, kind: String, units: float, who := "", form := "") -> float:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0.0
	if not enabled or units <= 0.0:
		return 0.0
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) == LogiSitesV2.ROLE_FIELD:
		return 0.0
	if not LogiMats.KINDS.has(kind):
		return 0.0
	var is_crate := LogiMats.is_supply(kind)
	var expected := LogiMats.form_of(kind)
	if form != "" and form != expected:
		return 0.0
	var take := minf(units, LogiMats.tx_max(is_crate) * (float(LogiMats.crate_size(kind)) if is_crate else 1.0))
	if is_crate:
		var cs := float(LogiMats.crate_size(kind))
		if not is_equal_approx(fmod(units, cs), 0.0):
			return 0.0
	if take <= 0.0:
		return 0.0
	if not accepts(site_id, kind, take):
		return 0.0
	take = minf(take, room_of(site_id, kind))
	if take <= 0.0:
		return 0.0
	_add(site_id, kind, take)
	_log_add(site_id, kind, take, who, "存")
	return take


func withdraw(site_id: String, kind: String, units: float, who := "", form := "") -> float:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0.0
	if not enabled or units <= 0.0:
		return 0.0
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) == LogiSitesV2.ROLE_FIELD:
		return 0.0
	# L-33：基地已入库即锁定；本队复活专用消耗在服务内部走 _add。
	if str(s.get("role", "")) == LogiSitesV2.ROLE_BASE:
		return 0.0
	# 单笔上限按形态取：箱装是"4 箱"，要先折成单位再夹，不能直接夹单位数
	var is_crate := LogiMats.is_supply(kind)
	var expected := LogiMats.form_of(kind)
	if form != "" and form != expected:
		return 0.0
	var limit := LogiMats.tx_max(is_crate) * (float(LogiMats.crate_size(kind)) if is_crate else 1.0)
	var take := minf(units, limit)
	take = minf(take, available_of(site_id, kind))
	if is_crate:
		var cs := float(LogiMats.crate_size(kind))
		if not is_equal_approx(fmod(units, cs), 0.0):
			return 0.0
	if take <= 0.0:
		return 0.0
	_add(site_id, kind, -take)
	_log_add(site_id, kind, -take, who, "取")
	return take


func _add(site_id: String, kind: String, delta: float) -> void:
	var s := _site(site_id)
	if s.is_empty():
		return
	var st: Dictionary = s["stock"]
	st[kind] = maxf(float(st.get(kind, 0.0)) + delta, 0.0)
	stock_changed.emit(site_id, kind, float(st[kind]))


func _log_add(site_id: String, kind: String, delta: float, who: String, act: String) -> void:
	var e := {
		"t": snappedf(_clock, 0.1), "site": site_id, "kind": kind,
		"units": absf(snappedf(delta, 0.01)),
		"form": LogiMats.form_of(kind), "who": who,
		"mode": LogiMats.layer_of(kind), "act": act,
		"timestamp": int(Time.get_unix_time_from_system()),
	}
	_log.append(e)
	if _log.size() > MAX_LOG:
		_log = _log.slice(_log.size() - MAX_LOG)
	log_added.emit(e)


func log_lines(n := 20) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var from := maxi(_log.size() - n, 0)
	for i in range(_log.size() - 1, from - 1, -1):
		out.append(_log[i])
	return out


func export_log_csv() -> String:
	var lines := PackedStringArray()
	lines.append("timestamp,clock,who,kind,form,units,site,mode,act")
	for e in _log:
		lines.append("%d,%s,%s,%s,%s,%s,%s,%s,%s" % [
			int(e.get("timestamp", 0)), str(e.get("t", 0.0)),
			_csv(str(e.get("who", ""))), _csv(str(e.get("kind", ""))),
			_csv(str(e.get("form", ""))), str(e.get("units", 0.0)),
			_csv(str(e.get("site", ""))), _csv(str(e.get("mode", ""))),
			_csv(str(e.get("act", "")))])
	return "\n".join(lines) + "\n"


func _csv(v: String) -> String:
	if v.contains(",") or v.contains("\"") or v.contains("\n"):
		return "\"" + v.replace("\"", "\"\"") + "\""
	return v


# ---------------------------------------------------------------- 资源田（L-04 / L-05）

func field_kind(site_id: String) -> String:
	return str((_site(site_id) as Dictionary).get("kind", ""))


func remaining(site_id: String) -> float:
	var k := field_kind(site_id)
	if k == "":
		return 0.0
	# 无限模式：资源田两队共享且暂不枯竭，读数恒为满
	if LogiMats.field_infinite():
		return LogiMats.node_capacity(k)
	return stock_of(site_id, k)


func field_capacity(site_id: String) -> float:
	var k := field_kind(site_id)
	return LogiMats.node_capacity(k) if k != "" else 0.0


## 缺工具返回 "" 以外的原因串；能挖返回 ""
func harvest_block_reason(site_id: String, inv: Inventory) -> String:
	var k := field_kind(site_id)
	if k == "":
		return "这个点不产物资"
	if remaining(site_id) <= 0.0:
		return ""
	return LogiItemsV2.tool_prompt(inv, k)


## 挖一次（**不考虑读条**，读条在实体 `LogiSiteV2` 里）。返回单位数。
func harvest_units(site_id: String, room: int, tool: String, who := "") -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	if room <= 0:
		return 0
	var kind := field_kind(site_id)
	if kind == "" or not LogiMats.tool_ok(kind, tool):
		return 0
	if LogiMats.field_infinite():
		# 无限模式：不扣存量、不进回料冷却，只留一条采集日志（GM / CSV 还能看到谁挖了）
		var amt := int(floorf(minf(LogiMats.node_amount(kind, tool), float(room)) + 0.0001))
		if amt <= 0:
			return 0
		_log_add(site_id, kind, float(amt), who, "采")
		return amt
	var want := minf(LogiMats.node_amount(kind, tool), float(room))
	var got := minf(want, stock_of(site_id, kind))
	if got <= 0.0:
		return 0
	_add(site_id, kind, -got)
	_log_add(site_id, kind, -got, who, "采")
	return int(floorf(got + 0.0001))


func field_cooldown_left(site_id: String) -> float:
	var s := _site(site_id)
	if str(s.get("role", "")) != LogiSitesV2.ROLE_FIELD:
		return 0.0
	if LogiMats.field_infinite():
		return 0.0
	var kind := field_kind(site_id)
	if kind == "":
		return 0.0
	return maxf(LogiMats.regen_sec(kind) - float(s.get("cooldown", 0.0)), 0.0)


func _tick_fields(delta: float) -> void:
	if LogiMats.field_infinite():
		return
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		if str(s.get("role", "")) != LogiSitesV2.ROLE_FIELD:
			continue
		var kind := field_kind(str(id))
		if kind == "" or stock_of(str(id), kind) > 0.0:
			continue
		var cd := float(s.get("cooldown", 0.0)) + delta
		var full := LogiMats.regen_sec(kind)
		if cd < full:
			s["cooldown"] = cd
			continue
		s["cooldown"] = 0.0
		_add(str(id), kind, LogiMats.node_capacity(kind) * LogiMats.regen_restore())


# ---------------------------------------------------------------- 生产（L-02 / L-03 / L-11）

## 下单。`who` 空 = 公共单（产出直入站点库存）；填名字 = 个人单（产出挂在订单上
## 等本人领取，超过 `expire_sec` 自动充公转公共）。返回订单号（0 = 失败）。
## 三道夹：角色能不能产 / 该类别队列（含在产）达上限 / 单人同时在产达上限。
func enqueue(site_id: String, recipe_id: String, who := "") -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	if not enabled:
		return 0
	var s := _site(site_id)
	if s.is_empty():
		return 0
	var rec := LogiMats.recipe_by_id(recipe_id)
	if rec.is_empty():
		return 0
	if rec["site"] != str(s.get("role", "")) or not produces(site_id, str(rec["out"])):
		return 0
	var out := str(rec["out"])
	var cats: Dictionary = s["cats"]
	var slot: Dictionary = cats.get(out, {})
	var que: Array = slot.get("queue", [])
	var running: Dictionary = slot.get("running", {})
	if que.size() + (0 if running.is_empty() else 1) >= LogiMats.int_num("scale", "queue_per_kind", 3):
		return 0
	if who != "" and _running_of_player(site_id, who) >= LogiMats.int_num("scale", "queue_per_player", 2):
		return 0
	var oid := _next_order
	_next_order += 1
	var order := {
		"order_id": oid, "owner": who, "site": site_id, "recipe": recipe_id,
		"out": out, "units": 0.0,
		"mode": "personal" if who != "" else "public",
		"created_at": _clock, "state": "queued",
	}
	_orders[oid] = order
	que.append(order)
	slot["queue"] = que
	if not slot.has("running"):
		slot["running"] = {}
	if not slot.has("done"):
		slot["done"] = []
	cats[out] = slot
	_log_add(site_id, out, 0.0, who, "下单:%s" % recipe_id)
	return oid


func _running_of_player(site_id: String, who: String) -> int:
	var n := 0
	var s := _site(site_id)
	var cats: Dictionary = s.get("cats", {})
	for k in cats.keys():
		var slot := cats[k] as Dictionary
		var r := slot.get("running", {}) as Dictionary
		if not r.is_empty() and str(r.get("owner", "")) == who:
			n += 1
	return n


## 某个类别的排队单（含正在产的那单）
func queue_of(site_id: String, out: String) -> Array:
	var slot := (_site(site_id).get("cats", {}) as Dictionary).get(out, {}) as Dictionary
	return (slot.get("queue", []) as Array).duplicate()


func progress_of(site_id: String, out: String) -> float:
	var slot := (_site(site_id).get("cats", {}) as Dictionary).get(out, {}) as Dictionary
	var r := slot.get("running", {}) as Dictionary
	if r.is_empty():
		return 0.0
	var total := maxf(float(r.get("total", 1.0)), 0.001)
	return clampf(1.0 - float(r.get("left", 0.0)) / total, 0.0, 1.0)


func _tick_production(delta: float) -> void:
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		var role := str(s.get("role", ""))
		if role != LogiSitesV2.ROLE_REFINERY and role != LogiSitesV2.ROLE_FACTORY:
			continue
		var cats: Dictionary = s["cats"]
		for out in cats.keys():
			var slot: Dictionary = cats[out]
			_drain_done(str(id), slot, out)
			var que: Array = slot.get("queue", [])
			var running: Dictionary = slot.get("running", {})
			if running.is_empty():
				if que.is_empty():
					continue
				# 开工前先看料够不够：不够就停在队里等，不吞玩家的东西
				var first: Dictionary = que[0] as Dictionary
				var rec := LogiMats.recipe_by_id(str(first.get("recipe", "")))
				if rec.is_empty() or not _inputs_ready(str(id), rec):
					continue
				for k in (rec["ins"] as Dictionary):
					_add(str(id), str(k), -float((rec["ins"] as Dictionary).get(k, 0.0)))
				first["state"] = "running"
				first["total"] = float(rec["time"])
				first["left"] = float(rec["time"])
				slot["running"] = first
				que.remove_at(0)
				slot["queue"] = que
				running = first
			running["left"] = float(running.get("left", 0.0)) - delta
			if float(running.get("left", 0.0)) > 0.0:
				continue
			slot["running"] = {}
			var done := LogiMats.recipe_by_id(str(running.get("recipe", "")))
			var out_kind := str(done.get("out", out))
			var produced := float(done.get("out_n", 0.0))
			running["units"] = produced
			running["state"] = "done"
			running["done_at"] = _clock
			var dl: Array = slot.get("done", [])
			dl.append(running)
			slot["done"] = dl
			_log_add(str(id), out_kind, produced, str(running.get("owner", "")), "产")
			if produced > 0.0:
				batch_done.emit(str(id), out_kind, produced)
			_drain_done(str(id), slot, out_kind)


## 完成单排水：公共单产出直入库存（受库容夹，满了停在 done 等取，不蒸发）；
## 个人单停在 done 等本人领取（L-15 / L-16）。
func _drain_done(site_id: String, slot: Dictionary, out: String) -> void:
	var dl: Array = slot.get("done", [])
	if dl.is_empty():
		return
	var keep: Array = []
	for o in dl:
		var order := o as Dictionary
		var units := float(order.get("units", 0.0))
		if units <= 0.0:
			order["state"] = "claimed"
			continue
		if str(order.get("state", "")) == "done" and str(order.get("mode", "")) == "personal":
			keep.append(order)
			continue
		var push := minf(units, room_of(site_id, out))
		if push > 0.0:
			_add(site_id, out, push)
			units -= push
			order["units"] = units
			_log_add(site_id, out, push, "订单#%d" % int(order.get("order_id", 0)), "入")
		if units <= 0.0001:
			order["state"] = "claimed"
		else:
			keep.append(order)
	slot["done"] = keep


## 个人单超时充公（L-15）：done 停留超过 expire_sec → 转公共，写日志。
func _tick_orders(_delta: float) -> void:
	var expire := LogiMats.num("scale", "expire_sec", 300.0)
	if expire <= 0.0:
		return
	for oid in _orders.keys():
		var o := _orders[oid] as Dictionary
		if str(o.get("state", "")) != "done" or str(o.get("mode", "")) != "personal":
			continue
		if _clock - float(o.get("done_at", _clock)) < expire:
			continue
		o["state"] = "expired"
		o["mode"] = "public"
		_log_add(str(o.get("site", "")), str(o.get("out", "")), float(o.get("units", 0.0)),
			str(o.get("owner", "")), "充公")


func _inputs_ready(site_id: String, rec: Dictionary) -> bool:
	for k in (rec["ins"] as Dictionary):
		if stock_of(site_id, str(k)) + 0.0001 < float((rec["ins"] as Dictionary).get(k, 0.0)):
			return false
	return true


# ---------------------------------------------------------------- 订单层（LOG.3）

func order_info(order_id: int) -> Dictionary:
	var o := _orders.get(order_id, {}) as Dictionary
	return o.duplicate(true)


## 站点上的活动订单 id（claimed / cancelled 归档不列）
func orders_of_site(site_id: String) -> Array[int]:
	var out: Array[int] = []
	for oid in _orders.keys():
		var o := _orders[oid] as Dictionary
		if str(o.get("site", "")) != site_id:
			continue
		var st := str(o.get("state", ""))
		if st == "claimed" or st == "cancelled":
			continue
		out.append(int(oid))
	out.sort()
	return out


## 领取订单产出进背包。个人单只有本人能领（done）；充公单（expired）/ 公共单谁都能领。
## 返回实际领走的单位数；背包塞不下就留在订单上。
func claim_order(order_id: int, inv: Inventory, who := "") -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	var o := _orders.get(order_id, {}) as Dictionary
	if o.is_empty() or inv == null:
		return 0
	var st := str(o.get("state", ""))
	if st != "done" and st != "expired":
		return 0
	if st == "done" and str(o.get("mode", "")) == "personal" \
			and str(o.get("owner", "")) != who:
		return 0
	var units := int(floorf(float(o.get("units", 0.0)) + 0.0001))
	if units <= 0:
		return 0
	var kind := str(o.get("out", ""))
	var put := units - LogiItemsV2.add_to(inv, kind, units)
	if put > 0:
		o["units"] = float(units - put)
		_log_add(str(o.get("site", "")), kind, float(put), who, "领")
	if float(o.get("units", 0.0)) <= 0.0001:
		o["state"] = "claimed"
	return put


## 撤单（L-19）：只有未开工的单能撤。投入在开工时才扣，所以退回量为 0 且与投入一致。
func cancel_order(order_id: int, who := "") -> bool:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return false
	var o := _orders.get(order_id, {}) as Dictionary
	if o.is_empty() or str(o.get("state", "")) != "queued":
		return false
	var personal := str(o.get("mode", "")) == "personal"
	if personal and who != "" and str(o.get("owner", "")) != who:
		return false
	var s := _site(str(o.get("site", "")))
	var cats: Dictionary = s.get("cats", {})
	var slot: Dictionary = cats.get(str(o.get("out", "")), {}) as Dictionary
	var que: Array = slot.get("queue", [])
	var idx := que.find(o)
	if idx >= 0:
		que.remove_at(idx)
		slot["queue"] = que
	o["state"] = "cancelled"
	_log_add(str(o.get("site", "")), str(o.get("out", "")), 0.0, who, "撤单")
	return true


## 手动转公共（L-19）：个人单（排队中 / 已完成）一键充公，转后他人立即可取。
func order_make_public(order_id: int, who := "") -> bool:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return false
	var o := _orders.get(order_id, {}) as Dictionary
	if o.is_empty() or str(o.get("mode", "")) != "personal":
		return false
	if who != "" and str(o.get("owner", "")) != who:
		return false
	var st := str(o.get("state", ""))
	if st != "queued" and st != "done":
		return false
	o["mode"] = "public"
	_log_add(str(o.get("site", "")), str(o.get("out", "")), float(o.get("units", 0.0)),
		who, "转公共")
	return true


## GM 面板打印：活动订单按状态列出（queued / running / done / expired 可见，
## claimed / cancelled 进归档计数）。
func orders_lines(n := 30) -> PackedStringArray:
	var lines := PackedStringArray()
	var ids := _orders.keys()
	ids.sort()
	var shown := 0
	var archived := 0
	for oid in ids:
		var o := _orders[oid] as Dictionary
		var st := str(o.get("state", ""))
		if st == "claimed" or st == "cancelled":
			archived += 1
			continue
		if shown >= n:
			continue
		var detail := st
		match st:
			"queued":
				detail = "排队中"
			"running":
				detail = "在产 %d%%" % int(progress_of(str(o.get("site", "")),
					str(o.get("out", ""))) * 100.0)
			"done":
				if str(o.get("mode", "")) == "personal":
					detail = "等本人领取（剩 %d s 充公）" % maxi(int(ceilf(
						LogiMats.num("scale", "expire_sec", 300.0)
						- (_clock - float(o.get("done_at", _clock))))), 0)
				else:
					detail = "等库容入账" if float(o.get("units", 0.0)) > 0.0 else "入账中"
			"expired":
				detail = "已充公·公共可领"
		lines.append("#%d %s → %s ×%.0f ｜ %s · %s ｜ %s" % [
			int(oid), str(o.get("recipe", "")), LogiMats.kind_name(str(o.get("out", ""))),
			float(o.get("units", 0.0)),
			"个人(%s)" % str(o.get("owner", "")) if str(o.get("mode", "")) == "personal" else "公共",
			detail, st])
		shown += 1
	if archived > 0:
		lines.append("  （归档：已领取/已撤销 %d 单）" % archived)
	if lines.is_empty():
		lines.append("  没有活动订单")
	return lines


# ---------------------------------------------------------------- 自动底盘产能（L-51）

func auto_enabled() -> bool:
	return LogiMats.num("scale", "auto_on", 1.0) > 0.5


func set_auto(on: bool) -> void:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return
	LogiMats.set_num("scale", "auto_on", 1.0 if on else 0.0)


func auto_rate() -> float:
	return LogiMats.num("scale", "auto_rate", 0.30)


func set_auto_rate(rate: float) -> void:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return
	LogiMats.set_num("scale", "auto_rate", clampf(rate, 0.0, 3.0))


## 测试夹具：清掉生产队列与中间库存，隔离自动产能开关这一层。
func clear_production_queues() -> void:
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		s["cats"] = {}
		s["out_clock"] = 0.0
		var st: Dictionary = s["stock"]
		for k in LogiMats.RAW + LogiMats.MAT:
			st[k] = 0.0


## 只产 MAT，且只落在安全区的大库里（玩家产出照常叠加）
func _tick_auto(delta: float) -> void:
	if not auto_enabled():
		return
	var per_min := LogiMats.auto_mat_per_min()
	if per_min.is_empty():
		return
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		if str(s.get("role", "")) != LogiSitesV2.ROLE_DEPOT or not bool(s.get("safe", false)):
			continue
		for k in per_min.keys():
			var key := str(id) + ":" + str(k)
			var acc := float(_auto_accum.get(key, 0.0)) + float(per_min[k]) * delta / 60.0
			if acc >= 1.0:
				var whole := floorf(acc)
				_add(str(id), str(k), minf(whole, room_of(str(id), str(k))))
				acc -= whole
			_auto_accum[key] = acc


# ---------------------------------------------------------------- 前线基地复活状态

## 兼容读数：兵员补给够一次本队复活 = 可用；不足 = 关闭。
func base_ratio(site_id: String) -> float:
	return 1.0 if respawn_possible(site_id) else 0.0


## 本队一次前线复活所需的兵员补给是否齐备。
func shirt_ready(site_id: String) -> bool:
	return stock_of(site_id, "shirt") >= LogiMats.respawn_cost()


## 兼容旧信号 / 候选日志：0 = 可复活，3 = 兵员不足。
func base_tier(site_id: String) -> int:
	return 0 if respawn_possible(site_id) else 3


## 新规则不按库存提供档位视野；兼容接口恒为 0。
func base_vision_radius(_site_id: String) -> float:
	return 0.0


## 地图 / HUD 共用的缺货判定：前线基地兵员不足时闪烁；安全区不缺。
func base_shortage(site_id: String) -> bool:
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
		return false
	return not bool(s.get("safe", false)) and not respawn_possible(site_id)


func tier_name(tier: int) -> String:
	match tier:
		0:
			return "可复活"
		1:
			return "可复活"
		2:
			return "可复活"
	return "兵员不足"


## 兼容独立教学产线的原 tick 调用：新规则下没有按时间燃烧 / 守军回补。
func _tick_bases(_delta: float) -> void:
	pass


## safe 基地保底免费；front 基地只在本队玩家复活时扣除兵员补给。
## BUG.1：重生点必须和阵营一起判；传空 faction 时按单机蓝队处理，
## 旧调用点行为不变，但不会再让橙队落到蓝队基地。
func respawn_at(site_id: String, faction := "") -> Dictionary:
	var out := {"ok": false, "why": "", "site": site_id}
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
		out["why"] = "这里不是重生点"
		return out
	var team := _respawn_team(faction)
	if team != "" and not is_shared(site_id) and faction_of(site_id) != team:
		out["why"] = "这里不是%s的重生点" % FactionDefs.display_name(team)
		return out
	if bool(s.get("safe", false)):
		out["ok"] = true
		return out
	if not spend_shirt(site_id, team):
		out["why"] = "兵员补给不足"
		return out
	out["ok"] = true
	return out


## 重生阵营：显式传入优先；单机 / 老调用点没有 faction 时按蓝队。
func _respawn_team(faction: String) -> String:
	if faction != "":
		return faction
	return FactionDefs.ALLY


## BUG.1：只在自己的基地里挑最近的一个。共享资源田不是 base，
## 所以这里不需要共享白名单；无己方可用基地时返回 ""，由调用方回本阵营出生点。
func nearest_respawn_site(from: Vector3, faction := "") -> String:
	var team := _respawn_team(faction)
	var best := ""
	var bd := INF
	for id in site_ids():
		var s := _site(id)
		if str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
			continue
		if not is_shared(id) and faction_of(id) != team:
			continue
		if not bool(s.get("safe", false)) and not respawn_possible(id):
			continue
		var p := _site_position(id)
		if p == Vector3.INF:
			continue
		var d := p.distance_to(from)
		if d < bd:
			bd = d
			best = id
	if best != "":
		return best
	for id in site_ids():
		if bool(_site(id).get("safe", false)) \
				and (is_shared(id) or faction_of(id) == team):
			return id
	return ""


## BUG.1：给取证日志用。返回每个己方基地的候选、距离、可用性与兼容状态。
func respawn_candidates(from: Vector3, faction := "") -> Array[Dictionary]:
	var team := _respawn_team(faction)
	var out: Array[Dictionary] = []
	for id in site_ids():
		var s := _site(id)
		if str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
			continue
		if not is_shared(id) and faction_of(id) != team:
			continue
		var p := _site_position(id)
		out.append({
			"site": id, "faction": faction_of(id),
			"distance": INF if p == Vector3.INF else p.distance_to(from),
			"possible": respawn_possible(id), "tier": base_tier(id),
			"position": p,
		})
	return out


func respawn_possible(site_id: String) -> bool:
	var s := _site(site_id)
	if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
		return false
	return bool(s.get("safe", false)) or shirt_ready(site_id)


## L-31：重生落点 = 基地站点实体的世界位置；实体没摆出来返回 INF，
## 由调用方兜底回出生点。
func respawn_position(site_id: String) -> Vector3:
	return _site_position(site_id)


## 兼容联机 GM 的 garrison 操作：新规则下任何非复活事件都不扣库存。
func garrison_restock(_site_id: String) -> bool:
	return false


## L-36：核心/信号源统一入口。两类只走 submit 和这个单一结算点。
func deliver_special(base_id: String, kind: String, units: float, who := "",
		net_id := 0, tag := "special") -> Dictionary:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return {}
	var out := {"ok": false, "units": 0.0, "coins": 0.0, "why": ""}
	if kind == "signal" or kind == "core":
		# 信号源/核心不是 12 类物资，但入库、库容和结算仍必须走这唯一入口。
		var s := _site(base_id)
		if s.is_empty() or str(s.get("role", "")) != LogiSitesV2.ROLE_BASE:
			out["why"] = "不是基地收货类型"
			return out
		var push := minf(units, room_of(base_id, kind))
		if push <= 0.0:
			out["why"] = "基地收不下"
			return out
		_add(base_id, kind, push)
		_log_add(base_id, kind, push, who, tag + "入库")
		var coins := push * LogiMats.num("scale", "coin_per_unit", 4.0)
		Wallet.add(net_id, int(roundi(coins)))
		EconomyService.score("haul", push, net_id)
		out["ok"] = true
		out["units"] = push
		out["coins"] = coins
		return out
	if not accepts(base_id, kind, units):
		out["why"] = "不是基地收货类型"
		return out
	var got := submit(base_id, kind, units, who + ":" + tag)
	if got <= 0.0:
		out["why"] = "基地收不下或形态不符"
		return out
	var coins := got * LogiMats.num("scale", "coin_per_unit", 4.0)
	Wallet.add(net_id, int(roundi(coins)))
	EconomyService.score("haul", got, net_id)
	out["ok"] = true
	out["units"] = got
	out["coins"] = coins
	return out


## L-25：托运报价。散装不接单；箱数×距离线性，雾按路径浓度乘一档。
func haul_price(from_id: String, to_id: String, boxes: int) -> float:
	if boxes <= 0:
		return 0.0
	var fr := str(_site(from_id).get("role", ""))
	if fr != LogiSitesV2.ROLE_DEPOT and fr != LogiSitesV2.ROLE_FACTORY:
		return 0.0
	if str(_site(to_id).get("role", "")) != LogiSitesV2.ROLE_BASE:
		return 0.0
	var a := _site_position(from_id)
	var b := _site_position(to_id)
	if a == Vector3.INF or b == Vector3.INF:
		return 0.0
	var fog := RustFog.path_fog_ratio(a, b, 16)
	var dist := Vector2(a.x - b.x, a.z - b.z).length()
	return LogiMats.num("crate", "haul_base", 15.0) \
		+ float(boxes) * dist * LogiMats.num("crate", "haul_per_crate_m", 0.05) \
		* (1.0 + fog * LogiMats.num("crate", "haul_fog_weight", 0.8))


func haul_boxes(from_id: String, to_id: String, kind: String, boxes: int, who := "") -> Dictionary:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return {}
	var out := {"ok": false, "boxes": 0, "units": 0.0, "price": 0.0, "why": ""}
	var cs := LogiMats.crate_size(kind)
	if cs <= 0 or boxes <= 0:
		out["why"] = "托运只接整箱"
		return out
	var units := float(boxes) * float(cs)
	var got := submit(to_id, kind, units, who + ":haul")
	if got < units:
		if got > 0.0:
			_add(to_id, kind, -got)
		out["why"] = "终点收不下或形态不符"
		return out
	var took := withdraw(from_id, kind, units, who + ":haul")
	if took < units:
		if took > 0.0:
			_add(to_id, kind, -took)
		out["why"] = "货源不足"
		return out
	out["ok"] = true
	out["boxes"] = boxes
	out["units"] = units
	out["price"] = haul_price(from_id, to_id, boxes)
	return out


func _site_position(site_id: String) -> Vector3:
	if get_tree() == null:
		return Vector3.INF
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s == null or not is_instance_valid(s):
			continue
		var nid_v: Variant = s.get("site_id")
		var nid := "" if nid_v == null else str(nid_v)
		if nid == "" and s.has_meta("site_id"):
			nid = str(s.get_meta("site_id"))
		if nid == site_id:
			return s.global_position
	return Vector3.INF


## 本队在该点复活消耗 respawn_cost 份 shirt（保留量不进入这个消耗）。
func spend_shirt(site_id: String, who := "") -> bool:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return false
	var cost := LogiMats.respawn_cost()
	if stock_of(site_id, "shirt") < cost:
		return false
	_add(site_id, "shirt", -cost)
	_log_add(site_id, "shirt", -cost, who, "前线重生")
	var s := _site(site_id)
	if not s.is_empty():
		var tier := 0 if shirt_ready(site_id) else 3
		if tier != int(s.get("tier", 0)):
			s["tier"] = tier
			base_tier_changed.emit(site_id, tier)
	return true


# ---------------------------------------------------------------- 背包搬运

func store_from_pack(inv: Inventory, site_id: String, kind: String, amount: int,
		who := "") -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	var n := mini(amount, LogiItemsV2.count_of(inv, kind))
	if n <= 0:
		return 0
	# 整包搬运：单笔上限（防搬空）按"笔"算，这里替玩家自动分多笔
	var moved := 0
	while n > 0:
		var chunk := mini(n, int(LogiMats.tx_max(LogiMats.is_supply(kind))
			* (float(LogiMats.crate_size(kind)) if LogiMats.is_supply(kind) else 1.0)))
		var got := submit(site_id, kind, float(chunk), who)
		var units := int(floorf(got + 0.0001))
		if units <= 0:
			break
		LogiItemsV2.consume(inv, kind, units)
		moved += units
		n -= units
	return moved


func load_to_pack(inv: Inventory, site_id: String, kind: String, amount: int,
		who := "") -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	# 同 store：自动分笔取，直到背包塞不下或站点没货
	var moved := 0
	while moved < amount:
		var room := LogiItemsV2.room_for(inv, kind)
		if room <= 0:
			break
		var chunk := mini(mini(amount - moved, room),
			int(LogiMats.tx_max(LogiMats.is_supply(kind))
				* (float(LogiMats.crate_size(kind)) if LogiMats.is_supply(kind) else 1.0)))
		var got := int(floorf(withdraw(site_id, kind, float(chunk), who) + 0.0001))
		if got <= 0:
			break
		var left := LogiItemsV2.add_to(inv, kind, got)
		var took := got - left
		if took <= 0:
			break
		moved += took
	return moved


# ---------------------------------------------------------------- 摆实体

func _spawn_from_layout() -> void:
	var path := LevelData.layout("logi_sites_v2", layout_path)
	var res := load(path) as LogiSitesV2
	if res == null:
		push_warning("[logi-v2] 读不到布局表 %s，这一局没有 v2 后勤实体" % path)
		return
	var probs := res.problems()
	if not probs.is_empty():
		push_warning("[logi-v2] 布局表有问题：%s" % "；".join(probs))
	for _i in 6:
		await get_tree().physics_frame
	var host := get_parent() if get_parent() != null else self
	var script := load(SITE_SCRIPT) as Script
	for e in res.entries:
		var d := e as Dictionary
		var id := str(d.get("id", ""))
		if id == "":
			continue
		register_site(id, str(d.get("role", "")),
			{"zone": str(d.get("zone", LogiSitesV2.ZONE_CACHE)),
				"kind": str(d.get("kind", "")),
				"faction": str(d.get("faction", LogiSitesV2.FACTION_SHARED))})
		if script == null:
			continue
		var inst := Node3D.new()
		inst.name = id
		inst.set_script(script)
		inst.set("site_id", id)
		host.add_child(inst)
		var p := Vector3(float((d.get("pos", Vector2.ZERO) as Vector2).x), 0.0,
			float((d.get("pos", Vector2.ZERO) as Vector2).y))
		p.y = _ground_height(p)
		inst.global_position = p
		_spawned.append(inst)
	print("[logi-v2] 布局 %s 摆好：%d 个站点" % [res.display_name, res.count()])
	LogiVersionState.apply_visibility(get_tree())


## 贴地：从上往下打一条射线（和 v1 `_ground_height` 同一套思路）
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


# ---------------------------------------------------------------- 读数 / 模拟

## GM 面板 / 自检用的一行站点摘要
func dump() -> String:
	var parts := PackedStringArray()
	for id in site_ids():
		var role := role_of(id)
		var s := _site(id)
		var detail := ""
		match role:
			LogiSitesV2.ROLE_FIELD:
				detail = "%s %.0f/%.0f 冷却 %.0fs" % [
					LogiMats.kind_name(field_kind(id)), remaining(id), field_capacity(id),
					field_cooldown_left(id)]
			LogiSitesV2.ROLE_BASE:
				var tickets := int(floorf(stock_of(id, "shirt")
					/ LogiMats.respawn_cost() + 0.0001))
				detail = "%s · 兵员补给 %.0f · 可复活 %d 次" % [
					"安全区免费" if bool(s.get("safe", false)) else tier_name(base_tier(id)),
					stock_of(id, "shirt"), tickets]
			LogiSitesV2.ROLE_REFINERY, LogiSitesV2.ROLE_FACTORY:
				var cats: Dictionary = s.get("cats", {})
				var it := PackedStringArray()
				for k in cats.keys():
					it.append("%s %d单 %.0f%%" % [LogiMats.kind_name(str(k)),
						queue_of(id, str(k)).size(), progress_of(id, str(k)) * 100.0])
				detail = " ".join(it) if not it.is_empty() else "空闲"
			_:
				var it2 := PackedStringArray()
				for kind in LogiMats.KINDS:
					var v := stock_of(id, kind)
					if v > 0.0:
						it2.append("%s%.0f" % [LogiMats.kind_name(kind), v])
				detail = " ".join(it2) if not it2.is_empty() else "空"
		parts.append("  %s[%s/%s] %s" % [id, role, str(s.get("zone", "")), detail])
	return "\n".join(parts) if not parts.is_empty() else "  （没有站点）"


## 把整本账恢复成"刚开局"（L-53 模拟三档人力时要跑第二遍）
func reset_all() -> void:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		s["stock"] = {}
		s["cats"] = {}
		s["cooldown"] = 0.0
		s["out_clock"] = 0.0
		s["tier"] = 0
		s["reserve"] = {}
		if str(s.get("role", "")) == LogiSitesV2.ROLE_FIELD and s["kind"] != "":
			(s["stock"] as Dictionary)[s["kind"]] = LogiMats.node_capacity(str(s["kind"]))
		if str(s.get("role", "")) == LogiSitesV2.ROLE_DEPOT:
			_seed_depot(str(id), bool(s.get("front", false)))
		if str(s.get("role", "")) == LogiSitesV2.ROLE_BASE:
			_add(str(id), "shirt", LogiMats.num("scale", "shirt_start", 20.0))
	_log.clear()
	_auto_accum.clear()
	_clock = 0.0


## L-41：只清库存/队列/日志，不重摆站点，也不清订单归档。
func gm_clear_stock() -> int:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return 0
	var n := 0
	for id in _sites.keys():
		var s := _sites[id] as Dictionary
		s["stock"] = {}
		s["cats"] = {}
		s["out_clock"] = 0.0
		n += 1
	_log.clear()
	return n


## 自检里给某个点灌料（跳过单笔上限，纯测试用）
func gm_fill(site_id: String, kind: String, units: float) -> void:
	# NET-16：纯客户端只读镜像，落账只在权威侧
	if not is_net_authority():
		return
	_add(site_id, kind, minf(units, room_of(site_id, kind)))
