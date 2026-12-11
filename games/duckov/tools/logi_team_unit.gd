extends Node
## 队伍分账自检（纯逻辑，不加载主场景）：
##   1) 布局表：22 点 = 蓝 13 + 橙 9，资源田 4 块共享；
##   2) 服务：站点带阵营、`team_stock / team_capacity / team_bases` 聚合正确；
##   3) 权限：本队站点可用、敌队站点不可用、共享站点谁都能用；
##   4) 需求板：按阵营过滤，一键补给的货源只从本队仓库出；
##   5) 资源田：默认无限（采不空、没冷却），关掉开关回到旧的枯竭/再生。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks ^
##         res://games/duckov/tools/logi_team_unit.tscn

const SERVICE := "res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"
const LAYOUT := "res://games/duckov/data/logi_sites_v2_level34.tres"

var _fails := 0
var _checks := 0
var _svc: LogiServiceV2 = null


func _ready() -> void:
	LogiMats.boot()
	var node := Node.new()
	node.set_script(load(SERVICE) as Script)
	node.set("auto_spawn", false)
	add_child(node)
	_svc = node as LogiServiceV2
	var layout := load(LAYOUT) as LogiSitesV2
	if layout == null:
		print("[logi-team] 读不到布局表")
		get_tree().quit(1)
		return
	for e in layout.entries:
		var d := e as Dictionary
		_svc.register_site(str(d.get("id", "")), str(d.get("role", "")),
			{"zone": str(d.get("zone", "cache")), "kind": str(d.get("kind", "")),
				"faction": str(d.get("faction", ""))})
	_t_layout(layout)
	_t_ledger()
	_t_access()
	_t_demand()
	_t_field()
	print("[logi-team] 断言 %d 条，失败 %d 条" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[logi-team] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


# ---------------------------------------------------------------- ① 布局

func _t_layout(layout: LogiSitesV2) -> void:
	_check("布局表 22 点", layout.count() == 22, "count=%d" % layout.count())
	var ally := layout.of_faction("ally")
	var enemy := layout.of_faction("enemy")
	var shared := layout.of_faction(LogiSitesV2.FACTION_SHARED)
	_check("两队各 9 个专属点 + 4 块共享资源田",
		ally.size() == 9 and enemy.size() == 9 and shared.size() == 4,
		"蓝 %d / 橙 %d / 共享 %d" % [ally.size(), enemy.size(), shared.size()])
	_check("共享点只有资源田", shared.size() == 4 and shared.all(
		func(d: Dictionary) -> bool:
			return str(d.get("role", "")) == LogiSitesV2.ROLE_FIELD),
		"共享 %d" % shared.size())
	var ids := {}
	var dup: Array[String] = []
	for e in layout.entries:
		var id := str((e as Dictionary).get("id", ""))
		if ids.has(id):
			dup.append(id)
		ids[id] = true
	_check("站点 id 不重复", dup.is_empty(), " ".join(dup))
	# 两队结构一一对应（资源田共享，不在每队里）
	var ally_roles := _roles(ally)
	var enemy_roles := _roles(enemy)
	_check("两队角色配比一致", ally_roles == enemy_roles, "蓝 %s / 橙 %s" % [
		str(ally_roles), str(enemy_roles)])
	_check("problems() 为空", layout.problems().is_empty(),
		"；".join(layout.problems()))


func _roles(list: Array[Dictionary]) -> Dictionary:
	var out := {}
	for d in list:
		var r := str(d.get("role", ""))
		out[r] = int(out.get(r, 0)) + 1
	return out


# ---------------------------------------------------------------- ② 账本聚合

func _t_ledger() -> void:
	var ally_sites := _svc.sites_of("ally")
	var enemy_sites := _svc.sites_of("enemy")
	_check("每队 9 个专属站点", ally_sites.size() == 9 and enemy_sites.size() == 9,
		"蓝 %d / 橙 %d" % [ally_sites.size(), enemy_sites.size()])
	_check("共享资源田 4 块", _svc.shared_sites().size() == 4
		and _svc.shared_sites(LogiSitesV2.ROLE_FIELD).size() == 4)
	# 只往蓝队大库放兵员补给：蓝队总量涨、橙队不变
	var ally_before := _svc.team_stock("ally", "shirt")
	var enemy_before := _svc.team_stock("enemy", "shirt")
	_svc._add("depot_safe", "shirt", 100.0)
	_check("team_stock 只算本队", is_equal_approx(_svc.team_stock("ally", "shirt")
		- ally_before, 100.0)
		and is_equal_approx(_svc.team_stock("enemy", "shirt"), enemy_before),
		"蓝 +%.0f / 橙 %+.0f" % [_svc.team_stock("ally", "shirt") - ally_before,
			_svc.team_stock("enemy", "shirt") - enemy_before])
	# 容量只算**收这种物资**的站点：精炼厂/兵工厂的过路库存不算库容
	var ammo_cap := _svc.team_capacity("ally", "ammo")
	var all_ammo := 0.0
	for id in _svc.sites_of("ally"):
		all_ammo += _svc.capacity_of(id, "ammo")
	_check("team_capacity 只算收货站点（弹药）", ammo_cap > 0.0 and ammo_cap < all_ammo,
		"收货 %.0f / 全站点 %.0f" % [ammo_cap, all_ammo])
	_check("前线基地只收补给：大库口径里没有建材位",
		not _svc.accepts_of("base_bridge").has("bmats")
		and _svc.accepts_of("base_bridge").has("ammo")
		and _svc.accepts_of("depot_safe").has("bmats"))
	var bases := _svc.team_bases("ally")
	_check("team_bases 每队 3 个前线基地", bases.size() == 3
		and _svc.team_bases("enemy").size() == 3, " ".join(bases))
	_check("安全区主基地不算前线基地",
		not bases.has("base_safe") and not _svc.team_bases("enemy").has("base_safe_o"))
	# 前线基地注册即铺兵员补给（两队都有），不铺四类时间消耗库存
	_check("两队前线基地都铺了兵员补给",
		_svc.stock_of("base_bridge", "shirt") == 20.0
		and _svc.stock_of("base_bridge_o", "shirt") == 20.0
		and _svc.stock_of("base_bridge", "ammo") == 0.0,
		"蓝票 %.0f / 橙票 %.0f" % [_svc.stock_of("base_bridge", "shirt"),
			_svc.stock_of("base_bridge_o", "shirt")])


# ---------------------------------------------------------------- ③ 权限

func _t_access() -> void:
	_check("本队设施可用", _svc.can_use("ally", "depot_safe")
		and _svc.can_use("enemy", "depot_safe_o"))
	_check("敌队设施不可用", not _svc.can_use("ally", "depot_safe_o")
		and not _svc.can_use("enemy", "depot_safe"))
	_check("共享资源田谁都能用", _svc.can_use("ally", "field_scrap_a")
		and _svc.can_use("enemy", "field_scrap_a"))
	_check("空阵营不能用专属设施", not _svc.can_use("", "depot_safe"))
	_check("不存在的站点不可用", not _svc.can_use("ally", "no_such_site"))


# ---------------------------------------------------------------- ④ 需求板按队

func _t_demand() -> void:
	_check("需求板按队过滤", LogiDemandV2.base_ids(_svc, "ally").size() == 3
		and LogiDemandV2.base_ids(_svc, "enemy").size() == 3
		and LogiDemandV2.base_ids(_svc).size() == 6,
		"蓝 %d / 橙 %d / 全场 %d" % [LogiDemandV2.base_ids(_svc, "ally").size(),
			LogiDemandV2.base_ids(_svc, "enemy").size(), LogiDemandV2.base_ids(_svc).size()])
	# 掏空蓝队 base_bridge 的弹药，橙队仓库里塞满弹药：
	# 生成的装车清单必须从蓝队自己的仓库拿，不能动橙队库存
	_svc.gm_fill("depot_safe", "ammo", 200.0)
	_svc.gm_fill("depot_safe_o", "ammo", 200.0)
	_svc.gm_fill("base_bridge", "ammo", -9999.0)
	_svc.gm_fill("base_bridge", "shirt", -9999.0)
	_svc.gm_fill("depot_safe", "shirt", 200.0)
	_svc.gm_fill("depot_safe_o", "shirt", 200.0)
	var enemy_before := _svc.stock_of("depot_safe_o", "ammo")
	var man := LogiDemandV2.manifest_for(_svc, "base_bridge", 16)
	var used_enemy := false
	for it in (man.get("items", []) as Array):
		if str((it as Dictionary).get("source", "")).ends_with("_o"):
			used_enemy = true
	_check("装车清单只从本队仓库出货", not man.is_empty() and not used_enemy,
		"清单 %d 箱" % int(man.get("total_crates", 0)))
	var res := LogiDemandV2.apply_manifest(_svc, man, null)
	_check("一键补给结算成功", float(res.get("units", 0.0)) > 0.0,
		"%.0f 单位" % float(res.get("units", 0.0)))
	_check("橙队仓库一点没少",
		is_equal_approx(_svc.stock_of("depot_safe_o", "ammo"), enemy_before),
		"%.0f → %.0f" % [enemy_before, _svc.stock_of("depot_safe_o", "ammo")])


# ---------------------------------------------------------------- ⑤ 资源田无限

func _t_field() -> void:
	var cap := LogiMats.node_capacity("scrap")
	var got := 0
	for _i in 20:
		got += _svc.harvest_units("field_scrap_a", 999, "")
	_check("无限：连续采 20 次都有货", got >= 20 * 6, "共 %d" % got)
	_check("无限：存量恒为满", is_equal_approx(_svc.remaining("field_scrap_a"), cap),
		"%.0f / 上限 %.0f" % [_svc.remaining("field_scrap_a"), cap])
	_check("无限：没有回料冷却", _svc.field_cooldown_left("field_scrap_a") <= 0.0)
	# 关掉开关：回到枯竭 + 再生
	LogiMats.set_num("mats", "field_infinite", 0.0)
	for _i in 400:
		if _svc.harvest_units("field_scrap_a", 999, "") <= 0:
			break
	_check("关掉无限后能采空", _svc.remaining("field_scrap_a") <= 0.0,
		"剩 %.0f" % _svc.remaining("field_scrap_a"))
	_svc.tick(151.0)
	_check("关掉无限后按 150 s 回料", _svc.remaining("field_scrap_a") > 0.0,
		"回 %.0f" % _svc.remaining("field_scrap_a"))
	LogiMats.set_num("mats", "field_infinite", 1.0)
