extends Node3D
## BUG.17 核心近距离致命伤害门禁：未拆 / 已拆两态、0/5/10/20 m、持核 / 丢弃、
## 安全区 / 危险区、炮塔来源、晚加入 zone_id 与一次性爆炸结算。
##
## 用法：godot.windows.editor.x86_64.dotnet.mono.console.exe --headless --path <工程> \
##   res://games/duckov/tools/core_proximity_death_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const DEFENSE := "res://games/duckov/scenes/rust_defense.tscn"
const SAFE := Vector2(220.0, -620.0)
const WILD := Vector2(600.0, -600.0)
const PROXIMITY_DISTANCES: Array[float] = [0.0, 5.0, 10.0, 20.0]

class StubBody extends Node:
	signal died(info: DamageInfo)
	const MAX_HP := 1000.0
	var hits := 0
	var hp := MAX_HP
	var last_info: DamageInfo = null

	func health_ratio() -> float:
		return maxf(hp, 0.0) / MAX_HP

	func take_damage(info: DamageInfo) -> bool:
		hits += 1
		last_info = info
		hp -= info.damage_value
		if hp <= 0.0:
			died.emit(info)
		return true


class StubRunner extends Node3D:
	var body := StubBody.new()

	func _init() -> void:
		body.name = "Attributes"
		add_child(body)

	func get_attributes() -> Node:
		return body


var _checks := 0
var _fails := 0
var _player: Player = null
var _core: RustCore = null
var _attrs: AttributesComponent = null
var _hits: Array[Dictionary] = []
var _turret: RustDefense = null
var _raid: RaidService = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_player = get_tree().get_first_node_in_group("player") as Player
	_core = RustCore.first()
	if _player == null or _core == null:
		print("[core-proximity] 主场景没跑起来")
		get_tree().quit(1)
		return
	_attrs = _player.get_attributes() as AttributesComponent
	_attrs.hurt.connect(_on_hurt)
	_raid = RaidService.of(get_tree())
	if _raid != null:
		_raid.auto_resolve = false
	var field := get_tree().root.find_child("RustField", true, false)
	if field != null and field.has_method("clear_all"):
		field.call("clear_all")
	# 距离对拍要量的是"核心旁边站着"，而不是"走近自动背上"；保留核心自身的
	# 物理帧，让隐藏 DOT / 爆炸广播一旦出现仍然会被断言抓到。
	_core.test_pickup_range = 0.0
	_clear_world_hazards()
	var ws := WeatherService.of(get_tree())
	if ws != null:
		ws.force_weather("sunny")
		ws.set_storm_stage(0)
	_player.set_gm_flag(Player.GM_NO_SURVIVAL, true)
	await _settle()
	await _test_installed_distances()
	await _test_destroyed_distances()
	await _test_explosion_and_carry()
	await _test_zones()
	await _test_turret_and_net_state()
	_finish()


func _settle() -> void:
	_clear_world_hazards()
	GmPanel.teleport_to(_player, SAFE)
	await _sec(0.5)
	_attrs.health.revive(1.0)
	_hits.clear()
	var ws := WeatherService.of(get_tree())
	if ws != null:
		ws.force_weather("sunny")
		ws.set_storm_stage(0)


func _clear_world_hazards() -> void:
	for group in ["fire_patch", "smoke_cloud"]:
		for n in get_tree().get_nodes_in_group(group):
			if is_instance_valid(n):
				n.queue_free()


func _test_installed_distances() -> void:
	await _settle()
	_core.gm_repair()
	_check("未爆炸态 destroyed=false", not _core.destroyed, str(_core.destroyed))
	for d in PROXIMITY_DISTANCES:
		await _proximity_60s(false, d)


func _test_destroyed_distances() -> void:
	await _settle()
	_core.gm_drop(_player.global_position + Vector3(30.0, 0.0, 0.0))
	_check("已爆炸态 destroyed=true", _core.destroyed, str(_core.destroyed))
	for d in PROXIMITY_DISTANCES:
		await _proximity_60s(true, d)


func _proximity_60s(was_destroyed: bool, d: float) -> void:
	var at := _player.global_position + Vector3(d, 0.0, 0.0)
	_core.global_position = at
	await _settle()
	# _settle 会传送玩家；按传送后的实际位置重新测核心距离。
	at = _player.global_position + Vector3(d, 0.0, 0.0)
	if was_destroyed:
		_core.gm_drop(at)
	else:
		_core.gm_repair()
		_core.global_position = at
	_check("%s / %.0f m 夹具距离准确" % ["已爆炸" if was_destroyed else "未爆炸", d],
		absf(_core.global_position.distance_to(_player.global_position) - d) < 0.05,
		"core=%s player=%s" % [str(_core.global_position), str(_player.global_position)])
	_check("%s / %.0f m 保持丢弃态" % ["已爆炸" if was_destroyed else "未爆炸", d],
		_core.carrier == null, str(_core.carrier))
	_attrs.health.revive(1.0)
	_hits.clear()
	var hp0 := _attrs.health.current_health
	Engine.time_scale = 20.0
	await get_tree().create_timer(60.0).timeout
	Engine.time_scale = 1.0
	var hp1 := _attrs.health.current_health
	var state := "已爆炸" if was_destroyed else "未爆炸"
	_check("%s / %.0f m 60 s 后仍未自动拾取" % [state, d], _core.carrier == null,
		str(_core.carrier))
	_check("%s / %.0f m 静止 60 s 无非预期 hurt" % [state, d], _hits.is_empty(),
		"%d 笔：%s" % [_hits.size(), str(_hits.slice(0, 3))])
	_check("%s / %.0f m 静止 60 s 生命值不变" % [state, d],
		absf(hp1 - hp0) < 0.001, "%.2f → %.2f" % [hp0, hp1])


func _test_explosion_and_carry() -> void:
	await _settle()
	_core.gm_repair()
	var old_range := _core.test_pickup_range
	_core.test_pickup_range = -1.0
	# 装置放在安全区外，安全区免疫不会挡掉这次"拆装置"的伤害；玩家仍留在安全区，
	# 因而能直接验到爆炸表现有没有给旁边的玩家下发致命伤害。
	GmPanel.teleport_to(_player, WILD)
	await _sec(0.5)
	_core.global_position = _player.global_position + Vector3(0.0, 0.0, 25.0)
	_check("爆炸夹具：核心在安全区外", RaidZone.safe_owner_at(_core.global_position) == "",
		"core=%s owner=%s" % [str(_core.global_position),
			RaidZone.safe_owner_at(_core.global_position)])
	var before := _core.explosion_settlements
	var hp0 := _attrs.health.current_health
	_hits.clear()
	var ok := _core.hurt(_lethal_info())
	await _sec(0.2)
	_check("拆装置伤害成功进入 _destroy()", ok and _core.destroyed,
		"ok=%s destroyed=%s" % [str(ok), str(_core.destroyed)])
	_check("爆炸只结算一次", _core.explosion_settlements == before + 1,
		"%d → %d" % [before, _core.explosion_settlements])
	_check("爆炸没有 proximity_hazard 事件",
		_core.proximity_hazard_events.is_empty() and not RustCore.has_proximity_hazard(),
		str(_core.proximity_hazard_events))
	_check("爆炸不给附近玩家下发致命伤害", _hits.is_empty()
		and absf(_attrs.health.current_health - hp0) < 0.001,
		"%d 笔 ｜ %.2f → %.2f" % [_hits.size(), hp0, _attrs.health.current_health])
	_core.hurt(_lethal_info())
	_check("重复爆炸不再次结算", _core.explosion_settlements == before + 1,
		str(_core.explosion_settlements))
	_core.test_pickup_range = old_range
	_check("hurt 取证记录来源/类型/坐标/帧", _damage_audit_ok(),
		str(_core.damage_audit.slice(0, 2)))
	GmPanel.teleport_to(_player, SAFE)
	await _sec(0.5)
	_attrs.health.revive(1.0)
	_hits.clear()
	_core.global_position = _player.global_position
	_core.test_pickup_range = -1.0
	_core._pick_up(_player)
	_core.test_pickup_range = old_range
	_attrs.health.revive(1.0)
	_hits.clear()
	var carry_hp := _attrs.health.current_health
	Engine.time_scale = 20.0
	await get_tree().create_timer(60.0).timeout
	Engine.time_scale = 1.0
	_check("安全区持核 60 s 不掉血", _hits.is_empty()
		and absf(_attrs.health.current_health - carry_hp) < 0.001,
		"%d 笔 ｜ %.2f → %.2f" % [_hits.size(), carry_hp,
			_attrs.health.current_health])
	_core._drop_at(_player.global_position)
	_check("丢弃核心后 carrier 为空", _core.carrier == null, str(_core.carrier))
	Engine.time_scale = 20.0
	await get_tree().create_timer(60.0).timeout
	Engine.time_scale = 1.0
	_check("安全区丢弃核心 60 s 不掉血", _hits.is_empty(),
		str(_hits.slice(0, 3)))


func _test_zones() -> void:
	await _settle()
	_core.gm_drop(_player.global_position + Vector3(30.0, 0.0, 0.0))
	_check("SAFE 坐标确实在安全区", RaidZone.safe_owner_at(_player.global_position) != "",
		RaidZone.safe_owner_at(_player.global_position))
	_check("安全区 owner 与本方一致",
		RaidZone.safe_owner_at(_player.global_position) == FactionDefs.ALLY,
		RaidZone.safe_owner_at(_player.global_position))
	GmPanel.teleport_to(_player, WILD)
	await _sec(0.5)
	_attrs.health.revive(1.0)
	_hits.clear()
	var wild_hp := _attrs.health.current_health
	_check("WILD 坐标确实是危险区", RaidZone.safe_owner_at(_player.global_position) == "",
		RaidZone.safe_owner_at(_player.global_position))
	Engine.time_scale = 20.0
	await get_tree().create_timer(60.0).timeout
	Engine.time_scale = 1.0
	_check("危险区静止 60 s 仅无核心伤害", _hits.is_empty()
		and absf(_attrs.health.current_health - wild_hp) < 0.001,
		"%d 笔 ｜ %.2f → %.2f" % [_hits.size(), wild_hp,
			_attrs.health.current_health])
	var fire := FirePatch.spawn(get_tree().current_scene, _player.global_position,
		4.0, null)
	await _sec(1.6)
	_check("危险区既有火区规则仍照常扣血", not _hits.is_empty(),
		str(_hits.slice(0, 2)))
	if fire != null and is_instance_valid(fire):
		fire.queue_free()


func _test_turret_and_net_state() -> void:
	await _settle()
	_turret = (load(DEFENSE) as PackedScene).instantiate() as RustDefense
	_turret.name = "Bug17Turret"
	_turret.kind = "turret"
	add_child(_turret)
	_turret.global_position = _player.global_position + Vector3(0.0, 0.0, -9.0)
	var decoy := StubRunner.new()
	decoy.name = "Bug17Decoy"
	add_child(decoy)
	decoy.global_position = _player.global_position + Vector3(0.0, 0.0, -3.0)
	decoy.add_to_group("player")
	var locked := StubRunner.new()
	locked.name = "Bug17LockedTarget"
	add_child(locked)
	locked.global_position = _player.global_position + Vector3(0.0, 0.0, -12.0)
	locked.add_to_group("player")
	_turret.set_physics_process(false)
	_turret._pick_target()
	var chosen := _turret.target_node
	_check("炮塔锁定的是具体玩家节点", chosen != null and chosen is Node3D,
		str(chosen))
	var info := _turret.turret_damage_info(chosen.global_position if chosen is Node3D else Vector3.ZERO)
	_check("炮塔 DamageInfo 有来源且阵营是锈潮", info.from_character == _turret
		and FactionDefs.faction_of(_turret) == FactionDefs.RUST,
		"source=%s faction=%s" % [str(info.from_character),
			FactionDefs.faction_of(_turret)])
	_check("炮塔伤害是普通直伤、非爆炸，坐标是锁定目标",
		info.damage_type == DamageInfo.DamageType.NORMAL and not info.is_explosion
		and info.damage_point.distance_to(info.from_character.global_position) <= 45.0,
		"type=%d explosion=%s point=%s" % [int(info.damage_type),
			str(info.is_explosion), str(info.damage_point)])
	_turret.target_node = decoy
	_turret.target_pos = decoy.global_position
	_turret.target_is_player = true
	var locked_hits := locked.body.hits
	var decoy_hits := decoy.body.hits
	_turret._fire()
	_check("开火只打锁定节点，不误伤其他玩家",
		decoy.body.hits == decoy_hits + 1 and locked.body.hits == locked_hits,
		"decoy=%d locked=%d" % [decoy.body.hits - decoy_hits,
			locked.body.hits - locked_hits])
	_check("锁定节点收到的伤害信息带炮塔来源",
		decoy.body.last_info != null and decoy.body.last_info.from_character == _turret,
		str(decoy.body.last_info))
	decoy.remove_from_group("player")
	locked.remove_from_group("player")
	decoy.queue_free()
	locked.queue_free()
	_turret.queue_free()
	await _sec(0.2)
	_check("net_state 保留 destroyed/carrier/pos 旧字段",
		_core.net_state().has("destroyed") and _core.net_state().has("carrier")
		and _core.net_state().has("pos"), str(_core.net_state()))
	var ns := NetService.of(get_tree())
	if ns == null:
		_check("客户端摘要可恢复 zone_id（独立核心夹具）", await _zone_id_fixture(), "")
	else:
		var old_role := ns.role
		ns.role = NetDefs.Role.CLIENT
		_core.net_apply_state(true, null, SAFE_XYZ(), "bug17_zone")
		var applied_zone := _core.zone_id
		var state := _core.net_state()
		ns.role = old_role
		_check("客户端摘要可恢复 zone_id", applied_zone == "bug17_zone"
			and str(state.get("zone_id", "")) == "bug17_zone", str(state))
		if _raid != null:
			var rs := _raid.core_state()
			_check("core_state 追加 zone_id / 结算数 / 半径事件数",
				rs.has("zone_id") and rs.has("explosion_settlements")
				and rs.has("proximity_hazard_events"), str(rs))


func _zone_id_fixture() -> bool:
	var fixture := (load("res://games/duckov/scenes/rust_core.tscn") as PackedScene).instantiate() as RustCore
	fixture.name = "Bug17ZoneFixture"
	add_child(fixture)
	fixture.net_apply_state(true, null, SAFE_XYZ(), "bug17_zone")
	var state := fixture.net_state()
	var ok := fixture.zone_id == "bug17_zone" and str(state.get("zone_id", "")) == "bug17_zone"
	fixture.queue_free()
	return ok


func _lethal_info() -> DamageInfo:
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	info.damage_type = DamageInfo.DamageType.REAL
	info.add_element(WeaponDefs.Element.PHYSICS, 1.0)
	info.damage_point = _core.global_position
	info.from_character = self
	return info


func _damage_audit_ok() -> bool:
	if _core.damage_audit.is_empty():
		return false
	var row := _core.damage_audit.back() as Dictionary
	return row.has("source") and row.has("type") and row.has("point") and row.has("frame") \
		and int(row.get("frame", -1)) >= 0


func SAFE_XYZ() -> Vector3:
	return Vector3(SAFE.x, 0.0, SAFE.y)


func _on_hurt(info: DamageInfo) -> void:
	_hits.append({
		"amount": float(info.final_damage),
		"type": int(info.damage_type),
		"source": "" if info.from_character == null else str(info.from_character.name),
	})


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[core-proximity] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _finish() -> void:
	Engine.time_scale = 1.0
	print("[core-proximity] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
