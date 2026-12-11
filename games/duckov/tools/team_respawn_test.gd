extends Node
## BUG.1 复活点阵营隔离回归。
##
## 不跑主场景：把两个阵营的安全区 / 前线基地按真实站点结构摆进服务里，
## 直接验 `nearest_respawn_site(from, faction)` / `respawn_at(site, faction)`
## 的选择与守卫。主场景的死亡链另由 s9_faction_smoke 覆盖。
##
## 用法：
##   godot --headless --path <repo> res://games/duckov/tools/team_respawn_test.tscn

const SERVICE := "res://games/duckov/scripts/logistics/v2/logi_service_v2.gd"

var _checks := 0
var _fails := 0
var _svc: LogiServiceV2 = null


func _ready() -> void:
	LogiMats.boot()
	_svc = _make_service()
	_register("ally_safe", "ally", LogiSitesV2.ZONE_SAFE, Vector3(0, 0, 0))
	_register("ally_front", "ally", LogiSitesV2.ZONE_FRONT, Vector3(100, 0, 0))
	_register("enemy_safe", "enemy", LogiSitesV2.ZONE_SAFE, Vector3(1000, 0, 1000))
	_register("enemy_front", "enemy", LogiSitesV2.ZONE_FRONT, Vector3(900, 0, 900))
	_test_selection()
	_test_guard()
	_test_tier_and_shirt()
	_test_no_own_base()
	_test_candidates()
	print("[team-respawn] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _make_service() -> LogiServiceV2:
	var node := Node.new()
	node.name = "LogiServiceV2"
	node.set_script(load(SERVICE))
	node.set("auto_spawn", false)
	add_child(node)
	return node as LogiServiceV2


func _register(id: String, faction: String, zone: String, pos: Vector3) -> void:
	_svc.register_site(id, LogiSitesV2.ROLE_BASE, {
		"zone": zone, "faction": faction,
	})
	var n := Node3D.new()
	n.name = id
	n.set_meta("site_id", id)
	add_child(n)
	n.global_position = pos
	n.add_to_group("logi_v2_site")


func _test_selection() -> void:
	# 死亡点在橙队两座基地之间、但离蓝队基地也不算远：旧实现会直接选最近的橙队点。
	var from := Vector3(950, 0, 950)
	_check("橙队只选橙队基地",
		_svc.faction_of(_svc.nearest_respawn_site(from, "enemy")) == "enemy",
		_svc.nearest_respawn_site(from, "enemy"))
	_check("蓝队只选蓝队基地（哪怕橙队更近）",
		_svc.faction_of(_svc.nearest_respawn_site(from, "ally")) == "ally",
		_svc.nearest_respawn_site(from, "ally"))
	_check("单机空阵营按蓝队处理",
		_svc.faction_of(_svc.nearest_respawn_site(from)) == "ally",
		_svc.nearest_respawn_site(from))
	_check("蓝队从己方前线附近回最近己方点",
		_svc.nearest_respawn_site(Vector3(95, 0, 0), "ally") == "ally_front",
		_svc.nearest_respawn_site(Vector3(95, 0, 0), "ally"))
	_check("橙队从己方前线附近回最近己方点",
		_svc.nearest_respawn_site(Vector3(895, 0, 900), "enemy") == "enemy_front",
		_svc.nearest_respawn_site(Vector3(895, 0, 900), "enemy"))


func _test_guard() -> void:
	_check("蓝队不能直接重生到橙队安全区",
		not bool(_svc.respawn_at("enemy_safe", "ally").get("ok", false)))
	_check("橙队不能直接重生到蓝队前线",
		not bool(_svc.respawn_at("ally_front", "enemy").get("ok", false)))
	_check("无阵营参数直接选敌方点也被拦",
		bool(_svc.respawn_at("enemy_safe").get("ok", false)) == false)
	_check("本队安全区保底可用",
		bool(_svc.respawn_at("ally_safe", "ally").get("ok", false)))
	_check("本队前线有兵员时可用",
		bool(_svc.respawn_at("ally_front", "ally").get("ok", false)))


func _test_tier_and_shirt() -> void:
	var before := _svc.stock_of("ally_front", "shirt")
	_svc.tick(1800.0)
	_check("快进 30 分钟不扣本队兵员补给",
		is_equal_approx(_svc.stock_of("ally_front", "shirt"), before))
	_svc.gm_fill("ally_front", "shirt", -9999.0)
	_check("兵员不足的前线基地关闭重生",
		_svc.base_tier("ally_front") >= 3
		and not bool(_svc.respawn_at("ally_front", "ally").get("ok", false)))
	_check("兵员不足基地不会被 nearest 选中",
		_svc.nearest_respawn_site(Vector3(95, 0, 0), "ally") != "ally_front")
	_check("兵员不足时 nearest 退回安全区",
		_svc.nearest_respawn_site(Vector3(95, 0, 0), "ally") == "ally_safe")


func _test_no_own_base() -> void:
	var other := _make_service()
	other.register_site("only_enemy", LogiSitesV2.ROLE_BASE, {
		"zone": LogiSitesV2.ZONE_SAFE, "faction": "enemy",
	})
	var n := Node3D.new()
	n.name = "only_enemy"
	n.set_meta("site_id", "only_enemy")
	add_child(n)
	n.global_position = Vector3(50, 0, 50)
	n.add_to_group("logi_v2_site")
	_check("场上没有己方基地时不返回敌方点",
		other.nearest_respawn_site(Vector3(50, 0, 50), "ally") == "",
		other.nearest_respawn_site(Vector3(50, 0, 50), "ally"))
	_check("无己方基地时守卫也拒绝敌方基地",
		not bool(other.respawn_at("only_enemy", "ally").get("ok", false)))
	other.queue_free()


func _test_candidates() -> void:
	var rows := _svc.respawn_candidates(Vector3(950, 0, 950), "enemy")
	_check("候选列表只含己方基地", rows.size() == 2
		and str(rows[0].get("site", "")) != "ally_safe"
		and str(rows[1].get("site", "")) != "ally_safe", str(rows))
	_check("候选带距离 / T 级 / 可用性",
		rows.size() == 2 and rows[0].has("distance") and rows[0].has("tier")
		and rows[0].has("possible"), str(rows))


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[team-respawn] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
