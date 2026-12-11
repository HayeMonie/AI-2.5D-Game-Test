class_name EconomyService
extends Node
## 经济运行时账本（SYS.6b · S-65 ~ S-75）。挂在主场景里的一个纯 Node，和
## `ShopService` / `LogiService` 一个路子：数值走 `EconomyDefs`（出厂 const +
## `economy.tres` 覆盖），状态只活在这里，重开一局就是新的账。
##
## 它管的事逐条对应设计文档：
##   §4.1/4.2  只有金币 —— 一切入账出账过 `Wallet`，本服务不持有任何现金
##   §6.1/6.2  两条入金轨 + 供给系数（收购价 = 基准 × 代数 × 供给）
##   §7 S2/S3  权限层：金币 + 解锁条件（解锁条件是做过的事，不是第二种钱）
##   §7 S4/S5  运输按趟计费、维修走 sink（锈蚀加价 / 工程降费）
##   §8        装备赎回：窗口内花钱赎回，逾期后被装上锈潮单位（代数 +1）
##   §9.1~9.3  战地分中间件 → 局末按固定转化率分流；拆设备推进世界；赛季反攻
##             （现金不清零）
##
## 战地分为什么不一做事就发金币：它是**中间件**，局内只累积、局末一次性分流。
## 死亡不清零 —— 货运轨已经用"货掉在路上"惩罚过一次了。

signal changed
## 局末结算完一次：{net_id, gold, exp, score, rate, exp_rate}
signal settled(payload: Dictionary)

const GROUP := "economy_service"

## GM 面板改这个值就能覆盖金币转化率（<= 0 = 不覆盖，走表里的固定转化率）
static var gm_gold_rate := -1.0

## net_id -> 七种动作的分值
var _score: Dictionary = {}
## net_id -> 累计经验值
var _exp: Dictionary = {}
## net_id -> 本局还剩几次免费赎回额度
var _free_left: Dictionary = {}
## net_id -> 赎回池 [{item_id, count, gen, serial, expire_ms}]
var _pool: Dictionary = {}
## 品类 -> 近期上市量（供给系数的输入）
var _listed: Dictionary = {}
## right_id -> true
var _rights: Dictionary = {}
## 这台图上一共拆了多少台产出设备
var _dismantled := 0
var _season := 0
var _gen_floor := 0
## 本机玩家的 net_id（"做事"的默认记账对象）。单人局就是他。
var _local_net := 0
var _last_settle: Dictionary = {}
var _bound := false


func _ready() -> void:
	add_to_group(GROUP)
	EconomyDefs.boot()
	_bind.call_deferred()


func _process(delta: float) -> void:
	# 上市量按时间常数回落：停手一段时间后收购价自己回表（§6.2）
	if _listed.is_empty():
		return
	var tau := maxf(EconomyDefs.num("supply", "tau", 120.0), 1.0)
	var k := exp(-delta / tau)
	for cat in _listed.keys():
		var v := float(_listed[cat]) * k
		if v < 0.01:
			_listed.erase(cat)
		else:
			_listed[cat] = v


## 树里那一个经济服务（没有就 null）。别的地方要用就从中取，不要自己 new。
static func of(tree: SceneTree) -> EconomyService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as EconomyService
		if s != null:
			return s
	return null


## 某个品类的当前供给系数（§6.2）。没有经济服务在跑时给 1.0 ——
## 单独跑商店自检时价格还是"基准价"，不会被顺手打个小折。
static func supply_of(category: Variant) -> float:
	var tree := Engine.get_main_loop() as SceneTree
	var s := of(tree)
	return 1.0 if s == null else s.supply_factor(category)


## 锈潮设备被拆掉（S-73 / §9.2）。做成静态入口是因为调用点（`RustProducer`
## 的销毁路径）手上没有经济服务的引用，而这一处不该反过来依赖分区系统。
static func on_device_destroyed(kind: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var s := of(tree)
	if s != null:
		s._on_device_destroyed(kind)


## 局内"做事"的统一入口：任何一处想记战地分都走它，不必先找到服务实例。
## `net_id < 0` = 记在挂钱包的本机玩家头上（单机时就是那个人）。
static func score(kind: String, n := 1.0, net_id := -1) -> float:
	var tree := Engine.get_main_loop() as SceneTree
	var s := of(tree)
	if s == null:
		return 0.0
	return s.add_score(s._local_net if net_id < 0 else net_id, kind, n)


func _bind() -> void:
	if _bound:
		return
	var tree := get_tree()
	if tree == null:
		return
	# 单机那一位：所有"本机做了事"的分都记在他头上
	var p := tree.get_first_node_in_group("player") as Player
	if p != null:
		_local_net = p.net_id
	var raid := tree.get_first_node_in_group("raid_service")
	if raid != null and raid.has_signal("raid_resolved") \
			and not raid.is_connected("raid_resolved", _on_raid_resolved):
		raid.raid_resolved.connect(_on_raid_resolved)
		_bound = true


# ---------------------------------------------------------------- A 货运轨

## 在设施交互点按 E 卸货 / 交货：即时入金币。**踏入安全区边界不调这个**
## （§9.1：边界只结束护送，入账必须在设施里完成，见 S-46 / S-47）。
## `front = true` = 前线设施（产能打折，收购价也打折）。
func earn_freight(net_id: int, units: float, front := false) -> int:
	var per := EconomyDefs.num("freight", "gold_per_unit", 4.0)
	var mult := EconomyDefs.num("freight", "front_mult", 0.6) if front \
		else EconomyDefs.num("freight", "safe_mult", 1.0)
	var gold := int(floor(maxf(units, 0.0) * per * mult))
	return _pay_in(net_id, gold)


## 精炼完成一批的即时金币。
func earn_batch(net_id: int) -> int:
	return _pay_in(net_id, int(EconomyDefs.num("freight", "gold_per_batch", 6.0)))


## 所有入金的唯一入口：只进钱包。
func _pay_in(net_id: int, gold: int) -> int:
	if gold <= 0:
		return 0
	Wallet.add(net_id, gold)
	changed.emit()
	return gold


# ---------------------------------------------------------------- B 战地分轨

## 记一笔战地分。`kind` 见 `EconomyDefs.KINDS`（占点 / 摧毁 / 扶人 / 维修造事 /
## 运送 / 攻坚 / 护送）。返回本次加了多少。
func add_score(net_id: int, kind: String, n := 1.0) -> float:
	var per := EconomyDefs.num("score", kind, 0.0)
	var gain := per * maxf(n, 0.0)
	if gain <= 0.0:
		return 0.0
	var row: Dictionary = _score.get(net_id, {})
	row[kind] = float(row.get(kind, 0.0)) + gain
	_score[net_id] = row
	changed.emit()
	return gain


func score_of(net_id: int) -> float:
	var row: Dictionary = _score.get(net_id, {})
	var total := 0.0
	for k in row:
		total += float(row[k])
	return total


func score_rows(net_id: int) -> Dictionary:
	return (_score.get(net_id, {}) as Dictionary).duplicate()


## 战地分**不因死亡归零**（§9.1）：这里故意没有 reset —— 掉货已经惩罚过一次了。

# ---------------------------------------------------------------- 供给系数（§6.2）

## 卖出成交后记一笔上市量。
func note_listed(category: Variant, units: float) -> void:
	if units <= 0.0:
		return
	var key := str(category)
	var cap := EconomyDefs.num("supply", "listed_cap", 400.0)
	_listed[key] = minf(float(_listed.get(key, 0.0)) + units, cap)


## 供给系数：上市越多越低，夹在表里那对地板 / 天花板中间。
func supply_factor(category: Variant) -> float:
	var listed := float(_listed.get(str(category), 0.0))
	var per := EconomyDefs.num("supply", "per_unit", 0.02)
	var lo := EconomyDefs.num("supply", "min_factor", 0.35)
	var hi := EconomyDefs.num("supply", "max_factor", 1.0)
	return clampf(hi - per * listed, lo, hi)


func listed_of(category: Variant) -> float:
	return float(_listed.get(str(category), 0.0))


## 自检 / GM 用：直接把某个品类的上市量拨到某个值（验证"停手后回落"时不
## 必真等一个 tau）。正常流程里只有 `note_listed()` 会动这个数。
func debug_set_listed(category: Variant, value: float) -> void:
	var key := str(category)
	if value <= 0.0:
		_listed.erase(key)
	else:
		_listed[key] = value



# ---------------------------------------------------------------- 权限层（§4.2 / §7 S3）

## 门槛判定：钱够不够 + 解锁条件做过没做。返回 {ok, cost, need, reason}。
func check_right(net_id: int, right_id: String) -> Dictionary:
	var need: Array[String] = []
	if has_right(right_id):
		return {"ok": false, "cost": 0, "need": need, "reason": "已经买过了"}
	var cost := EconomyDefs.right_cost(right_id)
	var gold := Wallet.balance_of(net_id)
	if gold < cost:
		need.append("金币不足（有 %d，要 %d）" % [gold, cost])
	var prog_need := EconomyDefs.right_progress_need(right_id)
	if prog_need > 0.0 and float(world_progress()) < prog_need:
		need.append("世界推进度不足（%d 步 / 要 %.0f 步，还差 %d 台产出设备）" % [
			world_progress(), prog_need, _missing_devices(prog_need)])
	var season_need := EconomyDefs.right_season_need(right_id)
	if season_need > 0.0 and float(_season) < season_need:
		need.append("赛季进度不足（%d / 要 %.0f）" % [_season, season_need])
	return {"ok": need.is_empty(), "cost": cost, "need": need,
		"reason": "" if need.is_empty() else "缺：" + "、".join(need)}


func buy_right(net_id: int, right_id: String) -> Dictionary:
	var c := check_right(net_id, right_id)
	if not bool(c.get("ok", false)):
		return {"ok": false, "reason": str(c.get("reason", "")),
			"need": c.get("need", [])}
	var cost := int(c.get("cost", 0))
	Wallet.add(net_id, -cost)
	_rights[right_id] = true
	changed.emit()
	return {"ok": true, "cost": cost}


func has_right(right_id: String) -> bool:
	return bool(_rights.get(right_id, false))


func rights_owned() -> Array[String]:
	var out: Array[String] = []
	for k in _rights:
		if bool(_rights[k]):
			out.append(str(k))
	out.sort()
	return out


func _missing_devices(prog_need: float) -> int:
	var per := maxf(EconomyDefs.num("progress", "per_step", 3.0), 1.0)
	return maxi(int(ceil(prog_need * per)) - _dismantled, 0)

# ---------------------------------------------------------------- 运输（§7 S4）

## 一趟的报价明细。三种走法一次算齐，好让玩家在同一屏上比：
##   foot    徒步免费，但慢且危险
##   vehicle 用车：距离 × 载重 × 穿雾系数 + 出车费 + 油
##   core    核心护送免费（它不能用钱买通关）
## `fog_full` 是"全程穿雾"那一档的用车价，用来和"绕远路"放在同一个单位下比。
func transport_quote(from: Vector3, to: Vector3, units: float) -> Dictionary:
	var d := from.distance_to(to)
	var u := maxf(units, 0.0)
	var samples := EconomyDefs.int_num("transport", "fog_samples", 16)
	var fog := clampf(RustFog.path_fog_ratio(from, to, samples), 0.0, 1.0)
	var per_m := EconomyDefs.num("transport", "gold_per_unit_m", 0.05)
	var fog_mult := EconomyDefs.num("transport", "fog_mult", 1.8)
	var flat := EconomyDefs.num("transport", "vehicle_flat", 15.0)
	var fuel := EconomyDefs.num("transport", "fuel_per_m", 0.02)
	var freight := u * d * per_m
	var with_fog := freight * (1.0 + (fog_mult - 1.0) * fog)
	var foot_free := EconomyDefs.num("transport", "foot_free", 1.0) > 0.0
	var core_free := EconomyDefs.num("transport", "core_escort_free", 1.0) > 0.0
	return {
		"distance": d, "units": u, "fog": fog,
		"foot": 0.0 if foot_free else freight,
		"vehicle": int(ceil(with_fog + flat + fuel * d)),
		"core": 0.0 if core_free else int(ceil(with_fog)),
		"fog_full": int(ceil(freight * fog_mult + flat + fuel * d)),
	}


## 真正收钱。`mode` ∈ foot / vehicle / core；徒步与核心护送恒不收费。
func charge_transport(net_id: int, from: Vector3, to: Vector3, units: float,
		mode: String) -> Dictionary:
	var q := transport_quote(from, to, units)
	if not q.has(mode):
		return {"ok": false, "reason": "no_mode", "price": 0}
	var price := int(round(float(q.get(mode, 0.0))))
	if price <= 0:
		return {"ok": true, "price": 0, "mode": mode}
	if Wallet.balance_of(net_id) < price:
		return {"ok": false, "price": price, "mode": mode, "reason": "no_money"}
	Wallet.add(net_id, -price)
	changed.emit()
	return {"ok": true, "price": price, "mode": mode}


# ---------------------------------------------------------------- 维修（§7 S5）

## 维修报价：锈得越狠越贵，工程熟练越高压越便宜。
static func repair_price(base_price: int, rust_ratio: float, eng_level: int) -> int:
	var surcharge := EconomyDefs.num("repair", "rust_surcharge", 0.5)
	var per := EconomyDefs.num("repair", "eng_discount_per_level", 0.15)
	var capd := EconomyDefs.num("repair", "eng_max_discount", 0.40)
	var rr := clampf(rust_ratio, 0.0, 1.0)
	var disc := minf(per * float(maxi(eng_level, 0)), capd)
	var p := float(maxi(base_price, 0)) * (1.0 + surcharge * rr) * (1.0 - disc)
	return maxi(int(ceil(p)), 0)


## 付维修费。钱不够返回 false，一分不扣。
func pay_repair(net_id: int, price: int) -> bool:
	if price <= 0:
		return true
	if Wallet.balance_of(net_id) < price:
		return false
	Wallet.add(net_id, -price)
	changed.emit()
	return true

# ---------------------------------------------------------------- 装备赎回（§8）

## 装备进锈潮池。调用点：`Corpse.consume()`（被啃食者拆完）。
func register_loss(net_id: int, list: Array[Dictionary]) -> int:
	if list.is_empty():
		return 0
	var pool: Array = _pool.get(net_id, [])
	var window_ms := EconomyDefs.num("redeem", "window_hours", 24.0) * 3600.0 * 1000.0
	var now := float(Time.get_unix_time_from_system()) * 1000.0
	for e in list:
		var d := (e as Dictionary).duplicate()
		var item_id := str(d.get("item_id", ""))
		if item_id == "":
			continue
		d["expire_ms"] = now + window_ms
		d["gen"] = int(d.get("generation", d.get("gen", 0)))
		pool.append(d)
	_pool[net_id] = pool
	changed.emit()
	return pool.size()


## 池子里还能赎的条目（顺手把过期的挑掉）。每局头 `free_per_raid` 件免费。
func redeem_offers(net_id: int) -> Array[Dictionary]:
	var now := float(Time.get_unix_time_from_system()) * 1000.0
	var pool: Array = _pool.get(net_id, [])
	var out: Array[Dictionary] = []
	var kept: Array = []
	var free := free_left(net_id)
	for e in pool:
		var d := e as Dictionary
		if float(d.get("expire_ms", 0.0)) <= now:
			continue
		kept.append(d)
		var list_price := redeem_price_of(str(d.get("item_id", "")),
			int(d.get("count", 1)), int(d.get("gen", 0)))
		var is_free := out.size() < free
		out.append({
			"item_id": str(d.get("item_id", "")),
			"count": int(d.get("count", 1)),
			"gen": int(d.get("gen", 0)),
			"price": 0 if is_free else list_price,
			"list_price": list_price,
			"free": is_free,
		})
	_pool[net_id] = kept
	return out


## 赎回价 = 基准价 × 代数系数 × 赎回倍率（G0 最贵，代数越高越便宜）。
func redeem_price_of(item_id: String, count: int, gen: int) -> int:
	var d := ItemRegistry.item_by_id(item_id)
	if d == null:
		return 0
	var base := float(d.value * maxi(count, 1))
	var gen_mult := EconomyDefs.num("redeem", "gen_mult", 0.8)
	var base_mult := EconomyDefs.num("redeem", "base_mult", 0.5)
	return maxi(int(ceil(base * base_mult * pow(gen_mult, float(maxi(gen, 0))))), 0)


## 赎一件。`index` 对的是 `redeem_offers()` 出来的顺序；塞不进包时不扣钱。
func redeem(net_id: int, index: int) -> Dictionary:
	var offers := redeem_offers(net_id)
	if index < 0 or index >= offers.size():
		return {"ok": false, "reason": "no_entry"}
	var o := offers[index] as Dictionary
	var price := int(o.get("price", 0))
	if Wallet.balance_of(net_id) < price:
		return {"ok": false, "reason": "no_money", "price": price}
	var d := ItemRegistry.item_by_id(str(o.get("item_id", "")))
	var inv := _inv_of(net_id)
	if d == null:
		return {"ok": false, "reason": "no_item"}
	if inv == null or inv.backpack == null:
		return {"ok": false, "reason": "no_bag"}
	var left := inv.backpack.add(d, maxi(int(o.get("count", 1)), 1))
	if left > 0:
		return {"ok": false, "reason": "bag_full"}
	Wallet.add(net_id, -price)
	_pop_entry(net_id, str(o.get("item_id", "")), int(o.get("gen", 0)))
	if bool(o.get("free", false)):
		_free_left[net_id] = maxi(free_left(net_id) - 1, 0)
	changed.emit()
	return {"ok": true, "price": price, "item_id": d.id, "gen": int(o.get("gen", 0))}


func _pop_entry(net_id: int, item_id: String, gen: int) -> void:
	var pool: Array = _pool.get(net_id, [])
	for i in pool.size():
		var d := pool[i] as Dictionary
		if str(d.get("item_id", "")) == item_id and int(d.get("gen", 0)) == gen:
			pool.remove_at(i)
			break
	_pool[net_id] = pool


func free_left(net_id: int) -> int:
	if not _free_left.has(net_id):
		_free_left[net_id] = EconomyDefs.int_num("redeem", "free_per_raid", 1)
	return int(_free_left[net_id])


func reset_free_allowance(net_id: int) -> void:
	_free_left[net_id] = EconomyDefs.int_num("redeem", "free_per_raid", 1)


## 带着这批货的那支锈潮单位被打掉了 —— 池子里对应条目就此逾期（§8 的
## "或下一次该单位被击杀前可赎回"）。产线未落地，按枪械序号对齐。
func expire_serial(serial: int) -> int:
	if serial <= 0:
		return 0
	var n := 0
	for pid in _pool.keys():
		var pool: Array = _pool[pid]
		var kept: Array = []
		for e in pool:
			var d := e as Dictionary
			if int(d.get("serial", 0)) == serial:
				n += 1
				continue
			kept.append(d)
		_pool[pid] = kept
	return n

# ---------------------------------------------------------------- 局末分流（§9.1）

## 金币转化率：固定值，不分档也不衰减 —— 所有人同一个比例。
## GM 面板可以用 `gm_gold_rate` 覆盖（热生效，改了下一次结算就生效）。
func gold_rate(_net_id := 0) -> float:
	if gm_gold_rate > 0.0:
		return gm_gold_rate
	return EconomyDefs.num("split", "gold_rate", 1.0)


func exp_rate(_net_id := 0) -> float:
	return EconomyDefs.num("split", "exp_rate", 1.0)


## 局末一次性分流：战地分 → 金币（可衰减）+ 经验（不衰减）。
## 金币进钱包；经验留在本服务（分到四个能力域是 S9 的活，不在这里）。
func settle(net_id: int) -> Dictionary:
	var score := score_of(net_id)
	var rate := gold_rate(net_id)
	var erate := exp_rate(net_id)
	var gold := int(floor(score * rate))
	var exp_gain := score * erate
	Wallet.add(net_id, gold)
	_exp[net_id] = float(_exp.get(net_id, 0.0)) + exp_gain
	_score[net_id] = {}
	reset_free_allowance(net_id)
	var payload := {"net_id": net_id, "gold": gold, "exp": exp_gain,
		"score": score, "rate": rate, "exp_rate": erate}
	_last_settle[net_id] = payload
	settled.emit(payload)
	changed.emit()
	return payload


func last_settle(net_id: int) -> Dictionary:
	return (_last_settle.get(net_id, {}) as Dictionary).duplicate()


func exp_of(net_id: int) -> float:
	return float(_exp.get(net_id, 0.0))


func _on_raid_resolved(_who: String, _stats: Dictionary) -> void:
	for pid in _score.keys():
		settle(int(pid))
	# 本机玩家分数为 0 时也要走一次（面板要报"这一局金币 + 经验"两个数）。
	settle(0)


# ---------------------------------------------------------------- 世界推进（§9.2）

## 拆掉一台资源区产出设备：够 `per_step` 台就永久压低该图密度一档，顺便
## 满足权限层的推进度条件。
func on_producer_dismantled() -> Dictionary:
	_dismantled += 1
	var steps := world_progress()
	var drop := EconomyDefs.num("progress", "density_drop", 12.0)
	var start := EconomyDefs.num("progress", "density_start", 100.0)
	var minv := EconomyDefs.num("progress", "density_min", 20.0)
	var target := maxf(start - float(steps) * drop, minv)
	ZoneMap.set_all_density(target)
	changed.emit()
	return {"steps": steps, "dismantled": _dismantled, "density": ZoneMap.density_max()}


func world_progress() -> int:
	return int(floor(float(_dismantled) / maxf(EconomyDefs.num("progress", "per_step", 3.0), 1.0)))


func dismantled() -> int:
	return _dismantled


## "变安全也变穷"：密度越低，单位时间收益越低（挂在读数上给面板看）。
func yield_scale() -> float:
	var start := EconomyDefs.num("progress", "density_start", 100.0)
	var minv := EconomyDefs.num("progress", "density_min", 20.0)
	var pen := EconomyDefs.num("progress", "safe_penalty", 0.6)
	if start <= minv:
		return 1.0
	var t := clampf((start - ZoneMap.density_max()) / (start - minv), 0.0, 1.0)
	return lerpf(1.0, pen, t)


## 一台锈潮设备没了：任何设备都进"摧毁"这一路战地分；**产出设备**额外推动
## 世界（§9.2：拆够台数 → 该图密度永久下降 + 权限层解锁）。
func _on_device_destroyed(kind: String) -> void:
	add_score(_local_net, "destroy", 1.0)
	if kind == producer_role():
		on_producer_dismantled()


## 产出设备的角色名。写成函数是为了不在这一层引用设备那边的常量，
## 免得"经济"反过来依赖"锈潮设备"的模块边界。
func producer_role() -> String:
	return "producer"


# ---------------------------------------------------------------- 赛季重置（§9.3）

## 锈潮反攻：安全区收缩、密度回升、装备池冲刷回高代数。
## **通用现金不清零** —— 这里只动世界状态，钱包一个子都不碰。
func reset_season() -> Dictionary:
	var gold_before := Wallet.balance_of(_local_net)
	var to := EconomyDefs.num("season", "reset_density", 100.0)
	ZoneMap.reset_density(to)
	_season += 1
	_gen_floor += EconomyDefs.int_num("season", "gen_step", 1)
	_dismantled = 0
	changed.emit()
	return {"season": _season, "density": ZoneMap.density_max(),
		"gen_floor": _gen_floor, "gold_before": gold_before,
		"gold_after": Wallet.balance_of(_local_net)}


func season() -> int:
	return _season


func gen_floor() -> int:
	return _gen_floor


func safe_shrink() -> float:
	return EconomyDefs.num("season", "safe_shrink", 0.15)


# ---------------------------------------------------------------- 读数

func dump() -> String:
	return "赛季 %d ｜ 拆设备 %d（推进 %d 步）｜ 密度 %.0f ｜ 收益 ×%.2f ｜ 赎回池 %d 条" % [
		_season, _dismantled, world_progress(), ZoneMap.density_max(),
		yield_scale(), (_pool.get(0, []) as Array).size()]


## 面板用的一屏读数。
func report(net_id: int) -> Array[String]:
	var lines: Array[String] = []
	lines.append("金币 %d ｜ 战地分 %.0f" % [
		Wallet.balance_of(net_id), score_of(net_id)])
	var row: Dictionary = _score.get(net_id, {})
	for k in EconomyDefs.KINDS:
		if float(row.get(k, 0.0)) > 0.0:
			lines.append("  %s %.0f" % [EconomyDefs.kind_name(k), float(row.get(k, 0.0))])
	lines.append("分流 金币 ×%.2f ｜ 经验 ×%.2f（固定转化率）" % [
		gold_rate(net_id), exp_rate(net_id)])
	lines.append("世界 赛季 %d ｜ 推进 %d 步 ｜ 密度 %.0f ｜ 收益 ×%.2f" % [
		_season, world_progress(), ZoneMap.density_max(), yield_scale()])
	return lines


# ---------------------------------------------------------------- 内部

## 某个人的背包。单机就一份；多人时按 `net_id` 挑自己那份。
func _inv_of(net_id: int) -> InventoryComponent:
	var tree := get_tree()
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("player"):
		var p := n as Player
		if p == null:
			continue
		if p.net_id == net_id or net_id <= 0:
			return p.get_inventory()
	return null
