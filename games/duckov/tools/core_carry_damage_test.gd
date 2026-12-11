extends Node3D
## BUG.8 持核伤害四臂回归：安全区持核 60 s 不掉血；危险区火区照常掉血。

const MAIN := "res://games/duckov/scenes/main.tscn"
const SAFE := Vector2(220.0, -620.0)
const WILD := Vector2(600.0, -600.0)

var _checks := 0
var _fails := 0
var _player: Player = null
var _core: RustCore = null
var _attrs: AttributesComponent = null
var _hits: Array[Dictionary] = []


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_player = get_tree().get_first_node_in_group("player") as Player
	_core = RustCore.first()
	if _player == null or _core == null:
		print("[core-dmg] 主场景没跑起来")
		get_tree().quit(1)
		return
	_attrs = _player.get_attributes() as AttributesComponent
	_attrs.hurt.connect(_on_hurt)
	var raid := RaidService.of(get_tree())
	if raid != null:
		raid.auto_resolve = false
	var field := get_tree().root.find_child("RustField", true, false)
	if field != null and field.has_method("clear_all"):
		field.call("clear_all")
	var ws := WeatherService.of(get_tree())
	if ws != null:
		ws.force_weather("sunny")
	_player.set_gm_flag(Player.GM_NO_SURVIVAL, true)
	await _sec(0.5)
	_test_no_carry_dot_field()
	await _test_safe_60s()
	await _test_wild_fire()
	Engine.time_scale = 1.0
	print("[core-dmg] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_no_carry_dot_field() -> void:
	var row := RustDefs.base_group("core")
	_check("core 表里没有 carry_dot（持核本身不配 DOT）",
		not row.has("carry_dot"), str(row))
	_check("foot_mult 仍存在（只减速不掉血）", row.has("foot_mult"), str(row))


func _test_safe_60s() -> void:
	GmPanel.teleport_to(_player, SAFE)
	await _sec(0.6)
	_attrs.health.revive(1.0)
	_hits.clear()
	_core.gm_drop(_player.global_position)
	_core._pick_up(_player)
	_check("安全区里确实背上了核心", RustCore.carried_by(_player), str(_core.carrier))
	_check("安全区 owner 是本方", RaidZone.safe_owner_at(_player.global_position) != "",
		RaidZone.safe_owner_at(_player.global_position))
	var hp0 := _attrs.health.current_health
	var t0 := Time.get_ticks_msec()
	Engine.time_scale = 10.0
	# SceneTreeTimer 走缩放后的游戏时间：60 s 游戏时间 / 10 倍加速 ≈ 6 s 实时。
	await get_tree().create_timer(60.0).timeout
	Engine.time_scale = 1.0
	var hp1 := _attrs.health.current_health
	_check("持核 60 s（加速跑）hurt 次数为 0", _hits.is_empty(),
		"%d 笔：%s" % [_hits.size(), str(_hits.slice(0, 3))])
	_check("持核 60 s 生命值不变", absf(hp1 - hp0) < 0.001,
		"%.2f → %.2f ｜ %.1fs" % [hp0, hp1,
			(Time.get_ticks_msec() - t0) / 1000.0])
	_core._drop_at(_player.global_position)
	_hits.clear()
	await get_tree().create_timer(1.0).timeout
	_check("安全区不持核对照臂同样 0 伤害", _hits.is_empty(),
		str(_hits.slice(0, 3)))
	_core._pick_up(_player)


func _test_wild_fire() -> void:
	GmPanel.teleport_to(_player, WILD)
	await _sec(0.8)
	_attrs.health.revive(1.0)
	_hits.clear()
	_check("危险区 owner 为空（确实是危险区）",
		RaidZone.safe_owner_at(_player.global_position) == "",
		RaidZone.safe_owner_at(_player.global_position))
	_check("危险区里仍背着核心", RustCore.carried_by(_player), str(_core.carrier))
	var hp0 := _attrs.health.current_health
	var fire := FirePatch.spawn(get_tree().current_scene, _player.global_position,
		4.0, null)
	await _sec(1.6)
	var hp1 := _attrs.health.current_health
	_check("危险区火区照常掉血", hp1 < hp0 - 0.001,
		"%.1f → %.1f ｜ %d 笔" % [hp0, hp1, _hits.size()])
	_check("伤害来源有记录", not _hits.is_empty(), str(_hits.slice(0, 2)))
	if fire != null and is_instance_valid(fire):
		fire.queue_free()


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
	print("[core-dmg] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
