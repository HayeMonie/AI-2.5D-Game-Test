class_name LogiDemandV2
extends RefCounted
## 补给需求板 + 一键补给（L-52，含 L-17 的最小数据层）。
##
## 新规则下前线基地不再按时间烧四类补给：每个基地只按「起始兵员补给 −
## 当前库存」算复活票缺口；后勤兵在需求板上一键生成**整车容量的装车清单**
## 并直接结算。
##
## UI 面板属 L-43（LOG.8），这一层只给数据和结算，GM 面板 / 自检都调它。
##
## 为什么不按"最大缺口优先"排：断供（库存 0）必须排最前，所以
## 紧急度里额外给"完全断供"加一档，让它在任何缺口面前都置顶。

## order_id -> true：交付过的单不再重复计奖（L-18）
static var _settled: Dictionary = {}
static var _next_id := 1


## faction 留空 = 全部（自检 / GM 总览）；给阵营就只出这一队的前线基地。
static func base_ids(svc: LogiServiceV2, faction := "") -> Array[String]:
	var out: Array[String] = []
	if svc == null:
		return out
	for id in svc.site_ids():
		if svc.role_of(id) == LogiSitesV2.ROLE_BASE:
			if svc.zone_of(id) == LogiSitesV2.ZONE_SAFE:
				continue
			if faction != "" and svc.faction_of(id) != faction:
				continue
			out.append(id)
	return out


## 一个基地的缺口清单，按紧急度降序
static func demand_of(svc: LogiServiceV2, base_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if svc == null or base_id == "":
		return out
	if svc.zone_of(base_id) == LogiSitesV2.ZONE_SAFE:
		return out
	for kind in demand_kinds():
		var window := _window_of(kind)
		if window <= 0.0:
			continue
		var left := svc.stock_of(base_id, kind)
		var gap := maxf(window - left, 0.0)
		if gap <= 0.0:
			continue
		out.append({
			"kind": kind, "gap_units": gap,
			"gap_crates": int(ceili(gap / float(maxi(LogiMats.crate_size(kind), 1)))),
			"urgency": urgency_of(gap, window, left),
		})
	out.sort_custom(_cmp)
	return out


## 基地会缺的东西 = 本队复活票（兵员补给）。
static func demand_kinds() -> Array[String]:
	return ["shirt"]


## 需求板（GM 面板看的那张表）；给阵营就只列这一队的基地。
static func board_lines(svc: LogiServiceV2, faction := "") -> PackedStringArray:
	var lines := PackedStringArray()
	if svc == null:
		lines.append("  没有 v2 服务在跑")
		return lines
	for id in base_ids(svc, faction):
		var d := demand_of(svc, id)
		if d.is_empty():
			lines.append("  %s 兵员补给充足" % id)
			continue
		var parts := PackedStringArray()
		for it in d.slice(0, 4):
			parts.append("%s 缺%.0f(紧急%.1f)" % [
				LogiMats.kind_name(str(it["kind"])), float(it["gap_units"]),
				float(it["urgency"])])
		lines.append("  %s %s" % [id, " ".join(parts)])
	return lines


## 紧急度 1.0~2.0（L-18）：完全断供直接顶到 2.0
static func urgency_of(gap: float, window: float, left: float) -> float:
	var base := LogiMats.num("scale", "coin_urgent_max", 2.0)
	if left <= 0.0:
		return base
	return 1.0 + (base - 1.0) * clampf(gap / maxf(window, 0.001), 0.0, 1.0)


## 一键装车清单：按缺口从大到小装满 `trunk_cap` 箱（L-52）
## 货源优先缓存区中转仓库，不够再退安全区大库。
static func manifest_for(svc: LogiServiceV2, base_id: String, trunk_slots: int) -> Dictionary:
	if svc == null or trunk_slots <= 0:
		return {}
	var cap := LogiMats.crate_cap(trunk_slots)
	var demand := demand_of(svc, base_id)
	if demand.is_empty():
		return {}
	var sources := _sources(svc, svc.faction_of(base_id))
	var items: Array[Dictionary] = []
	var left_slots := cap
	for it in demand:
		if left_slots <= 0:
			break
		var kind := str(it["kind"])
		var cs := float(maxi(LogiMats.crate_size(kind), 1))
		var want := mini(int(it["gap_crates"]), left_slots)
		var pick := {"source": "", "crates": 0, "units": 0.0}
		for src in sources:
			var have := int(floorf(svc.stock_of(src, kind) / cs + 0.0001))
			if have <= 0:
				continue
			var take := mini(want, have)
			pick = {"source": src, "crates": take, "units": float(take) * cs}
			break
		if pick["crates"] <= 0:
			continue
		items.append({"kind": kind, "source": pick["source"],
			"crates": pick["crates"], "units": pick["units"],
			"urgency": float(it["urgency"])})
		left_slots -= pick["crates"]
	if items.is_empty():
		return {}
	return {
		"order_id": _next_id, "base_id": base_id, "crate_cap": cap,
		"items": items, "total_crates": cap - left_slots,
	}


## 结算并搬货。同一 order_id 第二次调用直接返回 0（不重复计奖）。
static func apply_manifest(svc: LogiServiceV2, manifest: Dictionary, who: Node) -> Dictionary:
	var empty := {"units": 0.0, "crates": 0, "coins": 0.0, "order_id": 0}
	if svc == null or manifest.is_empty():
		return empty
	var oid := int(manifest.get("order_id", 0))
	if oid <= 0:
		return empty
	# 先建单号：第一次进来就把 id 占上，重复交付走下面那个分支
	if not _settled.has(oid):
		_next_id = maxi(_next_id, oid) + 1
	else:
		print("[logi-v2] 订单 %d 已结算过，不再计奖" % oid)
		return empty
	var base_id := str(manifest.get("base_id", ""))
	var units := 0.0
	var crates := 0
	var weight := 0.0
	for it in (manifest.get("items", []) as Array):
		var d := it as Dictionary
		var kind := str(d.get("kind", ""))
		var src := str(d.get("source", ""))
		var cs := float(maxi(LogiMats.crate_size(kind), 1))
		var got := _move_crates(svc, src, base_id, kind, int(d.get("crates", 0)), cs)
		if got <= 0:
			continue
		crates += got
		units += float(got) * cs
		weight += float(got) * (LogiMats.unit_weight(kind) * cs * 0.2)
	if units <= 0.0:
		return empty
	_settled[oid] = true
	var mult := 1.0
	for it in (manifest.get("items", []) as Array):
		mult = maxf(mult, float((it as Dictionary).get("urgency", 1.0)))
	var coins := units * LogiMats.num("scale", "coin_per_unit", 4.0) * mult
	if who != null:
		var net_id := int(who.get("net_id")) if who.get("net_id") != null else 0
		Wallet.add(net_id, int(roundi(coins)))
		EconomyService.score("haul", units, net_id)
	return {"units": units, "crates": crates, "coins": coins, "order_id": oid,
		"weight": weight}


## 整箱搬：一次最多 tx_crate 箱，逐批提交，全进或按能进的算
static func _move_crates(svc: LogiServiceV2, src: String, dst: String, kind: String,
		need: int, cs: float) -> int:
	var moved := 0
	var per := maxi(int(LogiMats.tx_max(true)), 1)
	while moved < need:
		var batch := mini(per, need - moved)
		var got := svc.submit(dst, kind, float(batch) * cs, "haul")
		if got <= 0.0:
			break
		var took := svc.withdraw(src, kind, got, "haul")
		if took <= 0.0:
			break
		moved += int(floorf(took / cs + 0.0001))
	return moved


static func _window_of(kind: String) -> float:
	if kind == "shirt":
		return LogiMats.num("scale", "shirt_start", 20.0)
	return 0.0


## 货源顺序：缓存区中转在前，安全区大库在后；只从**本队/共享**的仓库出货，
## 免得蓝队的一车补给把橙队大库掏空。
static func _sources(svc: LogiServiceV2, faction := "") -> Array[String]:
	var cache: Array[String] = []
	var safe: Array[String] = []
	for id in svc.site_ids():
		if svc.role_of(id) != LogiSitesV2.ROLE_DEPOT:
			continue
		if faction != "" and not (svc.is_shared(id) or svc.faction_of(id) == faction):
			continue
		if svc.zone_of(id) == LogiSitesV2.ZONE_CACHE:
			cache.append(id)
		elif svc.zone_of(id) == LogiSitesV2.ZONE_SAFE:
			safe.append(id)
	return cache + safe


static func _cmp(a: Variant, b: Variant) -> bool:
	var da := a as Dictionary
	var db := b as Dictionary
	if not is_equal_approx(float(da.get("urgency", 0.0)), float(db.get("urgency", 0.0))):
		return float(da.get("urgency", 0.0)) > float(db.get("urgency", 0.0))
	return float(da.get("gap_units", 0.0)) > float(db.get("gap_units", 0.0))
