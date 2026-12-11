extends Node3D
## BUG.1 真主场景死亡链：橙队死亡后必须落在橙队安全区，蓝队仍回蓝队。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _checks := 0
var _fails := 0


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	var p := get_tree().get_first_node_in_group("player") as Player
	if p == null:
		print("[respawn-int] 没有玩家")
		get_tree().quit(1)
		return
	var ally := FactionDefs.safe_circle("ally")
	var enemy := FactionDefs.safe_circle("enemy")
	_check("两个阵营安全区都存在", not ally.is_empty() and not enemy.is_empty(),
		"%s / %s" % [str(ally), str(enemy)])
	# 这段验的是“死后回哪个 base”，倒地流程会先进入 downed，先关掉。
	p.downed_enabled = false
	# 橙队：先站在蓝队安全区死亡，再验证不会回蓝队。
	FactionDefs.assign(p, "enemy")
	GmPanel.teleport_to(p, Vector2(220.0, -620.0))
	await get_tree().create_timer(0.6).timeout
	# 直接跑死亡结算入口：debug_suicide 会先经过倒地 / 护甲 / 安全区闸，
	# 本测试只验“结算后选哪个 base”，不把倒地流程混进来。
	p._finalize_death()
	await get_tree().create_timer(0.8).timeout
	var svc := LogiServiceV2.of(get_tree())
	var site_enemy := svc.nearest_respawn_site(p.global_position, "enemy")
	var d_enemy := svc.respawn_position(site_enemy).distance_to(p.global_position) \
		if site_enemy != "" else INF
	_check("橙队死在蓝队区 → 回橙队自己的 base",
		site_enemy != "" and svc.faction_of(site_enemy) == "enemy" and d_enemy < 5.0,
		"site=%s 距 %.1f ｜ pos=%s" % [site_enemy, d_enemy, str(p.global_position)])
	# 蓝队：在橙队安全区死亡，回蓝队。
	FactionDefs.assign(p, "ally")
	GmPanel.teleport_to(p, Vector2(1740.0, -84.0))
	await get_tree().create_timer(0.6).timeout
	p._finalize_death()
	await get_tree().create_timer(0.8).timeout
	var site_ally := svc.nearest_respawn_site(p.global_position, "ally")
	var d_ally := svc.respawn_position(site_ally).distance_to(p.global_position) \
		if site_ally != "" else INF
	_check("蓝队死在橙队区 → 回蓝队自己的 base",
		site_ally != "" and svc.faction_of(site_ally) == "ally" and d_ally < 5.0,
		"site=%s 距 %.1f ｜ pos=%s" % [site_ally, d_ally, str(p.global_position)])
	_check("死亡链不跨阵营", site_ally != "" and svc.faction_of(site_ally) == "ally",
		site_ally)
	print("[respawn-int] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _flat_dist(a: Vector3, circle: Dictionary) -> float:
	return Vector2(a.x - float(circle.get("x", 0.0)),
		a.z - float(circle.get("z", 0.0))).length()


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[respawn-int] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
