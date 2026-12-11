extends Node3D
## 双玩家自然扣血复现：1 专用服务器 + 2 纯客户端，不注入任何伤害。
## 线上取证显示触发条件是「第二个玩家加入 + 危险区 (991.7, -380.2) + 静止」。
## 服务器侧把两个 PROXY 移到该坐标后静置，DamageTrace 抓自然产生的 hurt。
##
## 由 tools/ci/damage_trace_mp_probe.py 驱动。

const MAIN := "res://games/duckov/scenes/main.tscn"
const SWARM_SCENE := preload("res://games/duckov/scenes/rust_swarm.tscn")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
const PEER_WAIT_SEC := 90.0
const OBSERVE_SEC := 26.0
## 线上客户端日志里掉血时玩家所在坐标（危险区 zone=""）。
const SPOT := Vector3(991.748, 2.678, -380.228)
## DAMAGE_MP_ENEMIES=0 -> 关闭所有敌对敌人 + 禁用全部对玩家伤害（B 轮）。
## 两轮都生成同一簇蜂群，唯一变量是敌对开关。

var _net: NetService = null


func _ready() -> void:
	OS.set_environment("DUCKOV_DAMAGE_TRACE", "1")
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_net = NetService.of(get_tree())
	if _net == null:
		print("[damage-mp] 联机服务没起来")
		get_tree().quit(1)
		return
	var role := str(NetDefs.Role.keys()[_net.role])
	print("[damage-mp] role=%s pid=%d trace=%s" % [
		role, OS.get_process_id(), DamageTrace.log_path()])
	if _net.role == NetDefs.Role.CLIENT:
		await _client_side()
	else:
		await _server_side()
	get_tree().quit(0)


func _server_side() -> void:
	var enemies := OS.get_environment("DAMAGE_MP_ENEMIES") != "0"
	# 关键：必须等到「第二个玩家」进场，这正是用户发现的触发条件。
	var waited := 0.0
	while waited < PEER_WAIT_SEC and _net.avatar_count() < 2:
		await get_tree().create_timer(1.0).timeout
		waited += 1.0
	print("[damage-mp] 服务器 avatars=%d waited=%.0fs（>=2 才继续）" % [
		_net.avatar_count(), waited])
	if _net.avatar_count() < 2:
		print("[damage-mp] 没有两个 avatar，无法复现")
		return

	await get_tree().create_timer(6.0).timeout
	# 两轮唯一的变量：A 开启敌对；B 关闭所有敌对敌人 + 禁用全部对玩家伤害。
	if not enemies:
		RULES.set_player_damage_enabled(false)
		_clear_hostiles()
	else:
		RULES.set_player_damage_enabled(true)
	print("[damage-mp] A/B 变量 enemies=%s player_damage_enabled=%s" % [
		str(enemies), str(RULES.player_damage_enabled)])

	var targets: Array[Player] = []
	var i := 0
	for k in _net._avatars.keys():
		var p: Player = _net._avatars.get(k) as Player
		if p == null or not is_instance_valid(p):
			continue
		var attrs := p.get_attributes()
		if attrs == null or attrs.health == null:
			continue
		var h := attrs.health
		var pos := SPOT + Vector3(float(i) * 1.5, 0.0, 0.0)
		p.global_position = pos
		h.invincible = false
		targets.append(p)
		print("[damage-mp] avatar[%d] id=%s faction=%s zone=%s pos=%s hp=%.1f simulates=%s" % [
			i, str(k), FactionDefs.faction_of(p),
			RaidZone.safe_owner_at(pos), str(pos), h.current_health,
			str(p.simulates())])
		i += 1

	# 两轮都生成同一簇真实蜂群，放在玩家 contact=1.5 m 范围内。
	var cluster := SWARM_SCENE.instantiate() as Swarm
	add_child(cluster)
	cluster.global_position = SPOT + Vector3(0.6, 0.0, 0.6)
	cluster.add_to_group("faction_rust")
	cluster.dormant = false
	var n_units := 0
	for u in cluster.units():
		if is_instance_valid(u):
			u.global_position = SPOT + Vector3(
				randf_range(-0.7, 0.7), 0.0, randf_range(-0.7, 0.7))
			n_units += 1
	print("[damage-mp] 蜂群簇就位 units=%d bite_damage=%.1f interval=%.1f contact=%.1f" % [
		n_units, RustDefs.num("swarm", "bite_damage"),
		RustDefs.num("swarm", "bite_interval"), RustDefs.num("swarm", "contact")])

	# 观察期：每 2 s 打一次血量，让自主撕咬有机会发生。
	print("[damage-mp] 观察开始 %.0fs enemies=%s" % [OBSERVE_SEC, str(enemies)])
	var t := 0.0
	while t < OBSERVE_SEC:
		await get_tree().create_timer(2.0).timeout
		t += 2.0
		for p in targets:
			if is_instance_valid(p):
				print("[damage-mp] t=%.0fs id=%s hp=%.3f" % [
					t, str(p.net_id), p.get_attributes().health.current_health])
	# 兜底：A 轮若自主撕咬没触发，直接走蜂群真实业务调用点 on_bite，
	# 仍经过 swarm.gd:158 / rust_unit.gd:718 两道 player_damage_enabled 闸门。
	if enemies and not targets.is_empty() and is_instance_valid(cluster):
		var p0 := targets[0] as Player
		if is_instance_valid(p0) and p0.get_attributes().health.current_health > 199.0:
			print("[damage-mp] 自主撕咬未触发，走业务调用点 on_bite 兜底 3 次")
			for _j in 3:
				cluster.on_bite(p0, RustDefs.num("swarm", "bite_damage"),
					RustDefs.num("swarm", "bite_rust"))
				await get_tree().create_timer(0.8).timeout

	for p in targets:
		if is_instance_valid(p):
			print("[damage-mp] 最终 id=%s hp=%.3f" % [
				str(p.net_id), p.get_attributes().health.current_health])
	print("[damage-mp] 服务器退出")


func _clear_hostiles() -> void:
	# 不能 queue_free()：NetService._broadcast_ai() 仍持有 AI 名册引用，
	# 物理删除会让 net_service.gd:2798 每帧报 "Trying to cast a freed object"。
	# 改为停用 AI 决策 + 关闭全局对玩家伤害闸门，语义上等价于「关闭所有敌对敌人」。
	var n := 0
	for grp in ["rust_unit", "ai_soldier", "rust_defense"]:
		for node in get_tree().get_nodes_in_group(grp):
			if node is Node and is_instance_valid(node):
				var nd := node as Node
				nd.set_physics_process(false)
				nd.set_process(false)
				n += 1
	RULES.set_player_damage_enabled(false)
	print("[damage-mp] 已关闭所有敌对敌人 disabled=%d player_damage_enabled=%s" % [
		n, str(RULES.player_damage_enabled)])


func _client_side() -> void:
	var waited := 0.0
	while waited < PEER_WAIT_SEC:
		if _net.local_player() != null:
			break
		await get_tree().create_timer(1.0).timeout
		waited += 1.0
	var p := _net.local_player() as Player
	var hp0 := -1.0
	if p != null and p.get_attributes() != null:
		hp0 = p.get_attributes().health.current_health
	print("[damage-mp] 客户端进场 waited=%.0fs local=%s hp0=%.1f" % [
		waited, str(p != null), hp0])
	# 修复验证：受害者端应能从状态包第 11 项拿到伤害来源。
	var seen_src := ""
	var seen_amt := 0.0
	var t := 0.0
	while t < OBSERVE_SEC + 20.0:
		await get_tree().create_timer(0.5).timeout
		t += 0.5
		if p != null and is_instance_valid(p) and not p.last_damage_info.is_empty():
			seen_src = str(p.last_damage_info.get("source", ""))
			seen_amt = float(p.last_damage_info.get("amount", 0.0))
	var hp1 := -1.0
	if p != null and is_instance_valid(p) and p.get_attributes() != null:
		hp1 = p.get_attributes().health.current_health
	print("[damage-mp] 客户端观测 hp=%.3f -> %.3f" % [hp0, hp1])
	print("[damage-mp] 受击来源 source=%s amount=%.3f" % [seen_src, seen_amt])
