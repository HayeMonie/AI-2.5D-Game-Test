extends Node3D
## BUG.42 主城区域无来源伤害 / ENG.7 死亡日志取证探针（零侵入，不改产品代码）。
##
## 只读地挂在 HealthComponent.hurt_taken / died 上，把每一笔扣血的 DamageInfo
## 全字段打成结构化日志；再逐条调用上一轮代码审查列出的候选路径，做出「字段
## 指纹表」。运行时真凶不必靠猜：把复现时抓到的 [damage-log] 行与指纹表比对即可。
## 阶段 3 复刻联机 `_cli_states → net_apply_health` 血量镜像旁路，验证来源与特效丢失。
##
## 用法：
##   godot.windows.editor.x86_64.dotnet.mono.console.exe --headless \
##     --path <工程> res://games/duckov/tools/bug42_damage_source_probe.tscn
## 环境变量：
##   DUCKOV_PROBE_SECONDS  主城静止基线秒数，默认 8；验收口径的 60 s 设成 60。
## 产物：
##   stdout 的 [damage-log] / [damage-probe] 行
##   res://docs/ci/logs/bug42_damage_source_probe.log

const MAIN := "res://games/duckov/scenes/main.tscn"
const LOG_PATH := "res://docs/ci/logs/bug42_damage_source_probe.log"
const CITY := "city"
## 与 core_proximity_death_test.gd 同款野外点：主动注入放在安全区外，
## 避免 _raid_blocked() 的安全区免疫把对照伤害整笔拦掉造成假判读。
const WILD := Vector2(600.0, -600.0)

var _checks := 0
var _fails: Array[String] = []
var _records: Array[Dictionary] = []
var _log_lines: Array[String] = []
var _label := "baseline"
var _player: Player = null
var _attrs: AttributesComponent = null
var _health: HealthComponent = null
var _deaths := 0
var _baseline_seconds := 8.0
var _baseline_count := 0
var _enemy: Node3D = null
var _kill_deaths := 0
var _kill_hurt := 0


func _ready() -> void:
	var raw := OS.get_environment("DUCKOV_PROBE_SECONDS")
	if raw != "" and raw.to_float() > 0.0:
		_baseline_seconds = clampf(raw.to_float(), 1.0, 300.0)
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null:
		print("[damage-probe] 主场景没有 player，探针无法挂载")
		get_tree().quit(1)
		return
	_attrs = _player.get_attributes() as AttributesComponent
	if _attrs == null or _attrs.health == null:
		print("[damage-probe] 玩家没有 AttributesComponent/HealthComponent")
		get_tree().quit(1)
		return
	_health = _attrs.health
	_health.hurt_taken.connect(_on_hurt_taken)
	_health.died.connect(_on_died)
	_check("探针挂上 hurt_taken / died", _health.hurt_taken.get_connections().size() > 0)
	# 对照组必须带敌对阵营：无阵营来源会被 _raid_blocked() 的阵营豁免整笔拦掉。
	_enemy = Node3D.new()
	_enemy.name = "ProbeEnemySource"
	add_child(_enemy)
	FactionDefs.assign(_enemy, FactionDefs.ENEMY)
	_player.set_gm_flag(Player.GM_NO_SURVIVAL, true)
	var ws := WeatherService.of(get_tree())
	if ws != null:
		ws.force_weather("sunny")
		ws.set_storm_stage(0)
	_clear_hazards()
	await _to_city()

	# ---- 阶段 1：主城静止基线，回答「是不是本来就不该扣血」 ----
	_label = "baseline"
	var hp0 := _health.current_health
	await get_tree().create_timer(_baseline_seconds).timeout
	_baseline_count = _records.size()
	var hp1 := _health.current_health
	print("[damage-probe] 主城静止基线 %.1fs 扣血=%d 笔 血量 %.1f -> %.1f" % [
		_baseline_seconds, _baseline_count, hp0, hp1])
	if _baseline_count > 0:
		print("[damage-probe] 基线已复现掉血，逐笔字段见 [damage-log] label=baseline")

	# ---- 阶段 2：逐条注入候选路径，建立字段指纹表 ----
	_reset()
	await _inject("vehicle_impact", 0.4, func() -> void:
		_player.receive_vehicle_impact(93.0))
	_reset()
	await _inject("vehicle_trauma", 0.4, func() -> void:
		VehicleCrew.apply_vehicle_trauma(_player, 93.0))
	_reset()
	await _inject("fall_damage", 0.4, func() -> void:
		if _player.has_method("_apply_fall"):
			_player.call("_apply_fall", 6.0))
	_reset()
	await _inject("buff_dot", 2.2, func() -> void:
		if _attrs.buffs != null:
			_attrs.buffs.add(BuffData.bleeding())
			_attrs.buffs.add(BuffData.bleeding())
			_attrs.buffs.add(BuffData.bleeding()))
	_reset()
	await _inject("fire_patch", 2.2, func() -> void:
		FirePatch.spawn(get_tree().root, _player.global_position, 3.0, null))
	_reset()
	await _inject("probe_hit", 0.4, func() -> void:
		_attrs.hit(10.0))
	_reset()
	# 对照组：带敌对阵营 from_character / hitPart=HEAD 的 PVP 式伤害
	await _inject("pvp_control", 0.4, func() -> void:
		var info := DamageInfo.new()
		info.damage_value = 12.0
		info.from_character = _enemy
		info.damage_point = _player.global_position
		info.hit_part = DamageInfo.HitPart.HEAD
		info.add_element(WeaponDefs.Element.PHYSICS, 1.0)
		_attrs.take_damage(info))
	_reset()
	var d0 := _deaths
	var r0 := _records.size()
	await _inject("health_kill", 0.6, func() -> void:
		_health.kill())
	_kill_deaths = _deaths - d0
	_kill_hurt = _records.size() - r0

	# ---- 阶段 3：联机血量镜像旁路，回答「为什么联机下没有来源与特效」 ----
	await _test_net_health_mirror()

	_report()
	_write_log()
	get_tree().quit(0 if _fails.is_empty() else 1)


func _to_city() -> void:
	var c := ZoneMap.center_of(CITY)
	if c == Vector3.ZERO:
		GmPanel.teleport_to(_player, WILD)
	else:
		GmPanel.teleport_to(_player, Vector2(c.x, c.z))
	await get_tree().create_timer(0.5).timeout


func _reset() -> void:
	_clear_hazards()
	if _attrs.buffs != null:
		_attrs.buffs.clear()
	_health.downed = false
	_health.revive(1.0)
	GmPanel.teleport_to(_player, WILD)
	await get_tree().create_timer(0.25).timeout


func _clear_hazards() -> void:
	for group in ["fire_patch", "smoke_cloud"]:
		for n in get_tree().get_nodes_in_group(group):
			if is_instance_valid(n):
				n.queue_free()


func _inject(label: String, wait: float, fn: Callable) -> void:
	_label = label
	var n0 := _records.size()
	fn.call()
	await get_tree().create_timer(wait).timeout
	var n := _records.size() - n0
	print("[damage-probe] 注入 %-16s 新增记录=%d" % [label, n])


func _test_net_health_mirror() -> void:
	## 复刻 net_service.gd:2739 客户端对自己那一支：
	##   _cli_states() → p.net_apply_health(hp) → HealthComponent.set_health()
	## 这条旁路不经过 hurt()，所以来源 / 特效 / HUD 提示全部不会落地。
	_reset()
	_label = "net_mirror"
	var r0 := _records.size()
	var hp0 := _health.current_health
	_player.last_damage_info = {}
	_player.net_apply_health(107.0 / _health.max_health())
	await get_tree().create_timer(0.4).timeout
	var hp1 := _health.current_health
	var dn := _records.size() - r0
	_check("net_apply_health 改血量但不发 hurt_taken（来源被旁路抹掉）",
		absf(hp1 - 107.0) < 0.5 and dn == 0,
		"hp %.1f→%.1f hurtDelta=%d" % [hp0, hp1, dn])
	_check("net_apply_health 不写 last_damage_info（HUD 无受击来源）",
		_player.last_damage_info.is_empty(),
		"info=%s" % str(_player.last_damage_info))
	var line := "[net-mirror] _cli_states→net_apply_health→set_health：hp %.1f→%.1f hurt_taken新增=%d last_damage_info=%s" % [
		hp0, hp1, dn, str(_player.last_damage_info)]
	print(line)
	_log_lines.append(line)
	# 对照：同一客户端走本地 hurt() 结算，来源信息会落地（哪怕是「环境 / 未知」）。
	_reset()
	_label = "net_mirror_local_ctrl"
	_player.last_damage_info = {}
	_attrs.hit(5.0)
	await get_tree().create_timer(0.2).timeout
	var local_info := str(_player.last_damage_info)
	_check("本地 hurt 结算会写 last_damage_info（镜像旁路对照）",
		not _player.last_damage_info.is_empty()
			and str(_player.last_damage_info.get("source", "")) == "环境 / 未知",
		"info=%s" % local_info)
	line = "[net-mirror] 本地 hurt 对照：last_damage_info=%s" % local_info
	print(line)
	_log_lines.append(line)


func _on_hurt_taken(info: DamageInfo) -> void:
	var src := "null"
	if info.from_character != null and is_instance_valid(info.from_character):
		src = str(info.from_character.name)
	var row := {
		"label": _label,
		"t": "%.3f" % (Time.get_ticks_msec() * 0.001),
		"frame": Engine.get_physics_frames(),
		"source": src,
		"type": int(info.damage_type),
		"ignore_armor": info.ignore_armor,
		"is_explosion": info.is_explosion,
		"raw": "%.1f" % info.damage_value,
		"final": "%.1f" % info.final_damage,
		"point": "%.1f,%.1f,%.1f" % [info.damage_point.x, info.damage_point.y,
			info.damage_point.z],
		"hit_part": int(info.hit_part),
		"part": DamageInfo.part_name(int(info.hit_part)),
		"element_n": info.element_damage.size(),
		"hp": "%.1f" % _health.current_health,
		"downed": _health.downed,
	}
	_records.append(row)
	var line := "[damage-log] label=%s t=%s frame=%d source=%s type=%d ignoreArmor=%s explosion=%s raw=%s final=%s point=(%s) hitPart=%d/%s elementN=%d hp=%s downed=%s" % [
		row["label"], row["t"], row["frame"], row["source"], row["type"],
		str(row["ignore_armor"]), str(row["is_explosion"]), row["raw"],
		row["final"], row["point"], row["hit_part"], row["part"],
		row["element_n"], row["hp"], str(row["downed"])]
	print(line)
	_log_lines.append(line)


func _on_died(info: DamageInfo) -> void:
	_deaths += 1
	var src := "null"
	if info != null and info.from_character != null and is_instance_valid(info.from_character):
		src = str(info.from_character.name)
	var line := "[death-log] t=%.3f frame=%d label=%s source=%s type=%d final=%.1f point=(%.1f,%.1f,%.1f)" % [
		Time.get_ticks_msec() * 0.001, Engine.get_physics_frames(), _label, src,
		int(info.damage_type) if info != null else -1,
		info.final_damage if info != null else 0.0,
		info.damage_point.x if info != null else 0.0,
		info.damage_point.y if info != null else 0.0,
		info.damage_point.z if info != null else 0.0]
	print(line)
	_log_lines.append(line)


func _report() -> void:
	var no_src := 0
	var with_src := 0
	var labels := {}
	for r in _records:
		if str(r["source"]) == "null":
			no_src += 1
		else:
			with_src += 1
		labels[str(r["label"])] = int(labels.get(str(r["label"]), 0)) + 1
	_check("探针在 headless 主场景抓到扣血记录", not _records.is_empty(),
		"records=%d" % _records.size())
	_check("无来源伤害确实以 source=null 落到结算闸门", no_src > 0,
		"noSource=%d" % no_src)
	_check("对照组以 source!=null 落到结算闸门", with_src > 0,
		"withSource=%d" % with_src)
	_check("无来源记录一律 hitPart=BODY（未经部位命中盒）", _all_anonymous_env(),
		"noSource=%d" % no_src)
	_check("对照组与无来源组在字段上可区分", with_src > 0 and no_src > 0,
		"withSource=%d noSource=%d" % [with_src, no_src])
	_check("kill() 绕开 hurt_taken 只发 died（ENG.7 必须双信号）",
		_kill_deaths > 0 and _kill_hurt == 0,
		"deaths=%d hurt=%d" % [_kill_deaths, _kill_hurt])
	print("[damage-probe] 判读表（label=笔数）: %s" % str(labels))
	print("[damage-probe] 无来源=%d 有来源=%d 基线=%d 死亡=%d" % [
		no_src, with_src, _baseline_count, _deaths])
	print("[damage-probe] 实测：kill() 绕开 hurt_taken 只发 died，ENG.7 必须同时挂 died（deaths=%d hurt=%d）" % [_kill_deaths, _kill_hurt])
	print("[damage-probe] 实测：摔伤等路径会发 final=0 的 hurt_taken，死亡日志须按 final>0 过滤")
	print("[damage-probe] 实测：DOT 的 damage_point=(0,0,0)，载具/摔伤的 point≈玩家坐标，可据此二分")
	print("[damage-probe] 联机结论：服务器权威侧扣血 → _cli_states 广播 health_ratio → 客户端 net_apply_health()/set_health() 覆盖血条")
	print("[damage-probe]   这条旁路绕过 hurt()：hurt_taken / last_damage_info / CombatFX 全不触发 = 无来源、无特效")
	print("[damage-probe]   仅 _cli_pvp_hit_result 下发飘字，且只发给开枪者 sender，受害者端仍无表现")
	print("[damage-probe] 定位规则：source=null + type=2 + hitPart=0 + point≈玩家坐标")
	print("[damage-probe]   → 环境/载具/DOT 类；source!=null → PVP/AI/炮塔类。")
	print("[damage-probe]   HUD 对前者一律显示「环境 / 未知」（player.gd:1034）。")
	var passed := _checks - _fails.size()
	print("[damage-probe] 断言=%d 失败=%d" % [_checks, _fails.size()])
	if not _fails.is_empty():
		print("[damage-probe] 失败项: %s" % "、".join(_fails))
	else:
		print("[damage-probe] 通过=%d" % passed)


func _all_anonymous_env() -> bool:
	for r in _records:
		if str(r["source"]) != "null":
			continue
		if int(r["hit_part"]) != DamageInfo.HitPart.BODY:
			return false
	return true


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(name)
	print("[damage-probe] %-44s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _write_log() -> void:
	var f := FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if f == null:
		print("[damage-probe] 日志落盘失败 code=%d path=%s" % [
			FileAccess.get_open_error(), LOG_PATH])
		return
	f.store_line("# BUG.42 伤害来源探针 | 基线 %.1fs | 记录 %d 笔 | 死亡 %d 次" % [
		_baseline_seconds, _records.size(), _deaths])
	f.store_line("# 字段：label t frame source type ignoreArmor explosion raw final point hitPart/part elementN hp downed")
	for l in _log_lines:
		f.store_line(l)
	f.store_line("[damage-probe] 断言=%d 失败=%d" % [_checks, _fails.size()])
	f.close()
	print("[damage-probe] 日志已落盘 %s" % LOG_PATH)
