extends Node3D
## SYS.1b 阵营、安全区与胜利判定（S-35 ~ S-43）真机烟雾测试。
##
## 跑**真实主场景**（真地形 + 真玩家 + 真核心 + 真 RaidService），只在两处
## 用极小的桩：阵营豁免矩阵需要"己方打己方 / 己方打敌方 / 锈潮打己方"这些
## 组合，单机里没有敌方士兵可打，所以就地造几个 Node3D + HealthComponent 的
## 靶子 —— 挨打这一条路径（`health_component.hurt()`）是产品代码本身，
## 没有替身。
##
## 要回答的四件事：
##   S-35 谁跟谁能打（敌对矩阵 + 豁免在 hurt() 闸口真的拦住）
##   S-36 / S-37 三宏区怎么分、安全区里是不是真的 0 伤害
##   S-39 / S-41 / S-42 核心谁都能在地图上看见，徒步背着会慢、装车不会
##   S-43 结算面板接在 `raid_resolved` 上，判胜它会自己弹
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_faction_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"

## ally 安全区圆心（也是出生点）
const SPAWN := Vector2(220.0, -620.0)
## enemy 安全区圆心
const ENEMY_HOME := Vector2(1740.0, -84.0)
## 主战场：主城（无安全区，打架的地方）
const CITY := Vector2(980.0, -400.0)
## 野外
## v4：三层同心椭圆（圆心 C(980, -400)、资源区半长轴 702.09 / 半短轴 405.20），
## 外围那一层已作废，三层**不再罩住全图** —— 两颗安全区对资源区椭圆的归一化距离
## 都 > 1（蓝队 1.211；橙队 SYS.15 迁到 (1740,-84) 后为 1.334），家门口就是野外。
## 所以这里取一个明确在圈外的点（远在地图边界外），
## 别贴着半径取，不然半径一动就翻。
const WILD := Vector2(2200.0, -1000.0)
## 资源区：核心掉这儿（离两边安全区都远）
const RES := Vector2(600.0, -600.0)
## 安全区里的一处（离蓝队圆心 17 m，仍在 r90 内）
const SPAWN_IN := Vector2(232.0, -608.0)

var _asserts := 0
var _fails := 0
var _player: Player = null
var _raid: RaidService = null
var _core: RustCore = null
var _stubs: Array[Node3D] = []
var _last_dmg := 0.0


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _sec(3.0)
	if not _gather():
		get_tree().quit(1)
		return
	await _phase_matrix()
	await _phase_zones()
	await _phase_safe_immunity()
	await _phase_core_marker()
	await _phase_dismantle()
	await _phase_foot_carry()
	await _phase_vehicle_carry()
	await _phase_panel()
	print("[s9-faction-smoke] 阵营：\n%s" % FactionDefs.dump())
	print("[s9-faction-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_raid = RaidService.of(get_tree())
	_core = RustCore.first()
	print("[s9-faction-smoke] 捞到：玩家=%s 核心=%s ｜ RaidService=%s"
		% [str(_player != null), str(_core != null), str(_raid != null)])
	if _player == null or _raid == null or _core == null:
		print("[s9-faction-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- ① S-35 敌对矩阵

func _phase_matrix() -> void:
	print("[s9-faction-smoke] --- ① S-35 阵营与豁免矩阵 ---")
	var ally_a := await _stub("ally_a", FactionDefs.ALLY, CITY + Vector2(-3.0, 0.0))
	var ally_b := await _stub("ally_b", FactionDefs.ALLY, CITY + Vector2(3.0, 0.0))
	var enemy_a := await _stub("enemy_a", FactionDefs.ENEMY, CITY + Vector2(0.0, 3.0))
	var rust_a := await _stub("rust_a", FactionDefs.RUST, CITY + Vector2(0.0, -3.0))
	var none_a := await _stub("none_a", "", CITY + Vector2(5.0, 5.0))

	_check("三个阵营都在册（ally / enemy / rust）",
		FactionDefs.factions().has(FactionDefs.ALLY)
		and FactionDefs.factions().has(FactionDefs.ENEMY)
		and FactionDefs.factions().has(FactionDefs.RUST),
		" ".join(FactionDefs.factions()))
	_check("己方 ↔ 敌方 敌对", FactionDefs.is_hostile(FactionDefs.ALLY, FactionDefs.ENEMY)
		and FactionDefs.is_hostile(FactionDefs.ENEMY, FactionDefs.ALLY), "")
	_check("锈潮对**双方**敌对", FactionDefs.is_hostile(FactionDefs.ALLY, FactionDefs.RUST)
		and FactionDefs.is_hostile(FactionDefs.ENEMY, FactionDefs.RUST), "")
	_check("同阵营内部不打（己方不打己方 / 锈潮不打锈潮）",
		not FactionDefs.is_hostile(FactionDefs.ALLY, FactionDefs.ALLY)
		and not FactionDefs.is_hostile(FactionDefs.RUST, FactionDefs.RUST), "")
	_check("无阵营 / 未知阵营一律不敌对（环境伤害不该被当成敌人）",
		not FactionDefs.is_hostile("", FactionDefs.ALLY)
		and not FactionDefs.is_hostile(FactionDefs.ALLY, ""),
		"无阵营 → %s" % FactionDefs.display_name(""))
	_check("阵营打标读得回来（assign → faction_of）",
		FactionDefs.faction_of(ally_a) == FactionDefs.ALLY
		and FactionDefs.faction_of(enemy_a) == FactionDefs.ENEMY
		and FactionDefs.faction_of(rust_a) == FactionDefs.RUST
		and FactionDefs.faction_of(none_a) == "",
		"%s / %s / %s / '%s'" % [FactionDefs.faction_of(ally_a),
			FactionDefs.faction_of(enemy_a), FactionDefs.faction_of(rust_a),
			FactionDefs.faction_of(none_a)])
	_check("nodes_hostile 与 is_hostile 一致",
		FactionDefs.nodes_hostile(ally_a, enemy_a)
		and not FactionDefs.nodes_hostile(ally_a, ally_b), "")

	# 挨打这一下走的是产品代码的 health_component.hurt()
	_check("己方打己方 = 0 伤害（阵营豁免在 hurt() 闸口拦掉）",
		not _hit(ally_b, ally_a) and _last_dmg == 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("己方打敌方 = 掉血", _hit(enemy_a, ally_a) and _last_dmg > 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("己方打锈潮 = 掉血", _hit(rust_a, ally_a) and _last_dmg > 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("锈潮打己方 = 掉血（锈潮对双方都动手）",
		_hit(ally_a, rust_a) and _last_dmg > 0.0, "掉了 %.1f" % _last_dmg)
	_check("来源不明（环境伤害）：照原样放行", _hit(ally_a, null) and _last_dmg > 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("无阵营的实体不被阵营规则豁免（箱子 / 车挨打照掉）",
		_hit(none_a, ally_a) and _last_dmg > 0.0, "掉了 %.1f" % _last_dmg)


# ---------------------------------------------------------------- ② S-36 三宏区

func _phase_zones() -> void:
	print("[s9-faction-smoke] --- ② S-36 三宏区 SAFE > MAIN > WILD ---")
	var p_spawn := Vector3(SPAWN.x, 0.0, SPAWN.y)
	var p_city := Vector3(CITY.x, 0.0, CITY.y)
	var p_wild := Vector3(WILD.x, 0.0, WILD.y)
	var p_enemy := Vector3(ENEMY_HOME.x, 0.0, ENEMY_HOME.y)
	_check("ally 安全区圆心：macro = safe · owner = ally",
		RaidZone.macro_at(p_spawn) == RaidZone.SAFE
		and RaidZone.safe_owner_at(p_spawn) == FactionDefs.ALLY,
		"%s / %s" % [RaidZone.macro_name(RaidZone.macro_at(p_spawn)),
			RaidZone.safe_owner_at(p_spawn)])
	_check("enemy 安全区圆心：macro = safe · owner = enemy",
		RaidZone.macro_at(p_enemy) == RaidZone.SAFE
		and RaidZone.safe_owner_at(p_enemy) == FactionDefs.ENEMY,
		"%s / %s" % [RaidZone.macro_name(RaidZone.macro_at(p_enemy)),
			RaidZone.safe_owner_at(p_enemy)])
	_check("主城：macro = main（不在任何安全区）",
		RaidZone.macro_at(p_city) == RaidZone.MAIN
		and RaidZone.safe_owner_at(p_city) == "",
		"%s · 层=%s" % [RaidZone.macro_name(RaidZone.macro_at(p_city)),
			RaidZone.layer_name_at(p_city)])
	_check("野外：macro = wild", RaidZone.macro_at(p_wild) == RaidZone.WILD,
		"%s · 层=%s" % [RaidZone.macro_name(RaidZone.macro_at(p_wild)),
			RaidZone.layer_name_at(p_wild)])
	_check("SAFE 优先于 MAIN/WILD：安全区里一律算 safe（哪怕压在主战场层上）",
		RaidZone.macro_at(p_spawn) == RaidZone.SAFE
		and RaidZone.in_safe(p_spawn, FactionDefs.ALLY)
		and not RaidZone.in_safe(p_city), "")
	_check("in_safe 带阵营：主城不算任何人的安全区",
		not RaidZone.in_safe(p_city, FactionDefs.ALLY)
		and not RaidZone.in_safe(p_city, FactionDefs.ENEMY), "")
	_check("锈潮没有安全区（safe_circle 空）",
		FactionDefs.safe_circle(FactionDefs.RUST).is_empty()
		and not FactionDefs.has_safe(FactionDefs.RUST), "")
	_check("到己方安全区圆心距离算得出来（HUD / 结算用）",
		RaidZone.distance_to_safe(p_city, FactionDefs.ALLY) > 0.0,
		"主城 → 母基地 %.0f m" % RaidZone.distance_to_safe(p_city, FactionDefs.ALLY))
	_check("区域提示对得上：安全区提示不可攻击、野外提示采集",
		RaidZone.hint_at(p_spawn).contains(RaidZone.HINT_SAFE)
		and RaidZone.hint_at(p_wild).contains(RaidZone.HINT_WILD),
		"%s ｜ %s" % [RaidZone.hint_at(p_spawn), RaidZone.hint_at(p_wild)])
	_check("probe 一把全给齐（macro / owner / layer / hint）",
		RaidZone.probe(p_spawn).get("macro", "") == RaidZone.SAFE
		and RaidZone.probe(p_city).get("macro", "") == RaidZone.MAIN,
		"%s" % str(RaidZone.probe(p_spawn)))


# ---------------------------------------------------------------- ③ S-37 安全区免疫

func _phase_safe_immunity() -> void:
	print("[s9-faction-smoke] --- ③ S-37 安全区里 0 伤害 ---")
	var ally_in := await _stub("ally_in", FactionDefs.ALLY, SPAWN_IN)
	var enemy_at := await _stub("enemy_at", FactionDefs.ENEMY, SPAWN_IN + Vector2(2.0, 0.0))
	var rust_in := await _stub("rust_in", FactionDefs.RUST, SPAWN_IN + Vector2(0.0, 2.0))
	var ally_at_enemy := await _stub("ally_at_enemy", FactionDefs.ALLY,
		ENEMY_HOME + Vector2(2.0, 2.0))
	var enemy_at_enemy := await _stub("enemy_at_enemy", FactionDefs.ENEMY,
		ENEMY_HOME + Vector2(-2.0, -2.0))
	_check("桩确实落在 ally 安全区里",
		RaidZone.safe_owner_at(ally_in.global_position) == FactionDefs.ALLY
		and RaidZone.safe_owner_at(rust_in.global_position) == FactionDefs.ALLY,
		"owner=%s" % RaidZone.safe_owner_at(ally_in.global_position))
	_check("自家安全区里：敌方打己方 = 0 伤害",
		not _hit(ally_in, enemy_at) and _last_dmg == 0.0, "掉了 %.1f" % _last_dmg)
	_check("自家安全区里：锈潮打己方 = 0 伤害",
		not _hit(ally_in, rust_in) and _last_dmg == 0.0, "掉了 %.1f" % _last_dmg)
	_check("闯进来的锈潮**不**免疫：己方在区内能打它",
		_hit(rust_in, ally_in) and _last_dmg > 0.0, "掉了 %.1f" % _last_dmg)
	_check("闯进来的敌方也**不**免疫", _hit(enemy_at, ally_in) and _last_dmg > 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("己方跑到敌方安全区里：不免疫（区内无敌不能当退路）",
		_hit(ally_at_enemy, enemy_at_enemy) and _last_dmg > 0.0,
		"掉了 %.1f" % _last_dmg)
	_check("敌方在自家安全区里：免疫",
		not _hit(enemy_at_enemy, ally_at_enemy) and _last_dmg == 0.0,
		"掉了 %.1f" % _last_dmg)

	# 真实玩家走一遍：这条路径是 bullet / weapon 实际在走的
	var ph := _player_health()
	if ph == null:
		_check("玩家身上能拿到 HealthComponent", false, "拿不到")
		return
	await _goto(SPAWN, 0.8)
	ph.revive(1.0)
	var before := ph.current_health
	var blocked := _hit_player(rust_in)
	_check("真实玩家在自家安全区：锈潮打不动（0 伤害）",
		not blocked and absf(ph.current_health - before) < 0.001,
		"血 %.1f → %.1f" % [before, ph.current_health])
	await _goto(CITY, 0.8)
	ph.revive(1.0)
	before = ph.current_health
	var gone := _hit_player(rust_in)
	_check("同一个锈潮，出了安全区就能打死人（免疫只在区内）",
		gone and ph.current_health < before - 0.001,
		"血 %.1f → %.1f" % [before, ph.current_health])
	ph.revive(1.0)


# ---------------------------------------------------------------- ④ S-39 核心可见

func _phase_core_marker() -> void:
	print("[s9-faction-smoke] --- ④ S-39 核心谁都看得见 ---")
	_check("核心在三组里：core / map_marker / global_marker（大地图 + 小地图都画）",
		_core.is_in_group("core") and _core.is_in_group("map_marker")
		and _core.is_in_group("global_marker"),
		"core=%s map=%s global=%s" % [str(_core.is_in_group("core")),
			str(_core.is_in_group("map_marker")), str(_core.is_in_group("global_marker"))])
	_check("RustCore.first() 捞到的就是场上这一台",
		RustCore.first() == _core, str(_core.name))
	var side := _core.global_position + Vector3(3.0, 0.0, 0.0)
	var g := _ray_down(side)
	var g_gm := GmPanel.ground_y(_player,
		Vector2(_core.global_position.x, _core.global_position.z))
	_check("核心贴地摆着（y 和脚下地面差 < 2 m）",
		not is_nan(g) and absf(_core.global_position.y - g) < 2.0,
		"y=%.2f 射线地面=%.2f ｜ GmPanel.ground_y=%.2f（屋顶，作对照）"
			% [_core.global_position.y, g, g_gm])
	_check("开局核心还关在装置里（destroyed=false · 没人背）",
		not bool(_core.destroyed) and _core.carrier == null,
		"destroyed=%s carrier=%s" % [str(_core.destroyed), str(_core.carrier)])


# ---------------------------------------------------------------- ④b S-01 主城攻坚拆装置

func _phase_dismantle() -> void:
	print("[s9-faction-smoke] --- ④b S-01 玩家拆得动主城核心装置 ---")
	await _goto(CITY, 0.7)
	var before := float(_core.hp)
	var info := DamageInfo.new()
	info.damage_value = minf(30.0, before * 0.1)
	info.from_character = _player
	info.damage_point = _core.global_position
	info.ensure_element()
	var ok := _core.hurt(info)
	_check("玩家打得动核心装置（hp 掉了）", ok and float(_core.hp) < before,
		"hp %.1f → %.1f" % [before, float(_core.hp)])
	_check("核心装置没有阵营（谁都能拆）",
		FactionDefs.faction_of(_core) == "",
		"'%s' → %s" % [FactionDefs.faction_of(_core),
			FactionDefs.display_name(FactionDefs.faction_of(_core))])
	_check("主城不在任何安全区里（不是白给的靶子）",
		RaidZone.safe_owner_at(_core.global_position) == "",
		"owner=%s" % RaidZone.safe_owner_at(_core.global_position))
	_core.gm_repair()
	await _sec(0.3)
	_check("拆到一半收回装置：还能继续用（hp>0 · 没掉出来 · 没人背）",
		float(_core.hp) > 0.0 and not bool(_core.destroyed) and _core.carrier == null,
		"hp=%.1f destroyed=%s carrier=%s" % [float(_core.hp),
			str(_core.destroyed), str(_core.carrier)])


# ---------------------------------------------------------------- ⑤ S-41 徒步携带

func _phase_foot_carry() -> void:
	print("[s9-faction-smoke] --- ⑤ S-41 背着核心会变慢 ---")
	var foot := RustDefs.num("core", "foot_mult", 0.6)
	await _goto(CITY, 0.8)
	var free_speed := float(_player.call("_move_speed"))
	var g := GmPanel.ground_y(_player, RES)
	_core.gm_drop(Vector3(RES.x, g + 0.05, RES.y))
	await _goto(RES, 0.9)
	_check("走过去自动背上核心", RustCore.carried_by(_player) and _core.carrier == _player,
		"carrier=%s" % str(_core.carrier))
	_check("徒步携带惩罚：carrier_speed_mult(玩家) = foot_mult（%.2f）" % foot,
		absf(RustCore.carrier_speed_mult(_player) - foot) < 0.001,
		"%.2f" % RustCore.carrier_speed_mult(_player))
	# 回到刚才那个位置量一次：同一段地形，只有"背没背核心"这一个变量
	await _goto(CITY, 0.9)
	var carry_speed := float(_player.call("_move_speed"))
	var ratio := 0.0 if free_speed <= 0.001 else carry_speed / free_speed
	_check("真机移速确实被拖慢（背着/空手 ≈ %.2f）" % foot,
		absf(ratio - foot) < 0.05, "空手 %.2f → 背着 %.2f（比值 %.3f）" % [
			free_speed, carry_speed, ratio])
	_check("结算面板能看出这段是护送（阶段 = escort）",
		_raid.phase == RaidDefs.PHASE_ESCORT, "%s ｜ %s" % [
			_raid.phase_label(), _raid.phase_hint()])
	# 收尾：把核心收回装置，别让"背核心进安全区"在这一段提前判胜
	await _goto(CITY, 0.5)
	_core.gm_repair()
	await _sec(0.3)
	_check("收回装置：没人背了", _core.carrier == null and not bool(_core.destroyed),
		"destroyed=%s carrier=%s" % [str(_core.destroyed), str(_core.carrier)])


# ---------------------------------------------------------------- ⑥ S-42 车载核心

func _phase_vehicle_carry() -> void:
	print("[s9-faction-smoke] --- ⑥ S-42 核心装车 ---")
	var v := await _pick_vehicle()
	if v == null:
		_check("场上能找到一辆带后备箱的车", false, "没有车")
		return
	var g := GmPanel.ground_y(_player, RES)
	v.global_position = Vector3(RES.x + 2.0, g + 1.0, RES.y)
	await _sec(0.3)
	_check("装置没拆不能装车（核心还在架子里）",
		_core.stow_to_vehicle(v) == false and _core.carrier == null,
		"destroyed=%s carrier=%s" % [str(_core.destroyed), str(_core.carrier)])
	_core.gm_drop(Vector3(RES.x, g + 0.05, RES.y))
	await _sec(0.2)
	var ok := _core.stow_to_vehicle(v)
	_check("拆下来之后能装车（carrier = 车）",
		ok and _core.carrier == v, "%s（%s 后备箱 %d 格）" % [
			str(ok), v.def_name(), v.trunk_slots()])
	var vm := RustDefs.num("core", "vehicle_mult", 1.0)
	var fm := RustDefs.num("core", "foot_mult", 0.6)
	_check("车载不吃徒步惩罚：carrier_speed_mult(车) = vehicle_mult（%.2f）" % vm,
		absf(RustCore.carrier_speed_mult(v) - vm) < 0.001
		and RustCore.carrier_speed_mult(v) > fm,
		"车 %.2f ｜ 徒步 %.2f" % [RustCore.carrier_speed_mult(v), fm])
	await _sec(0.3)
	_check("核心跟车走（摆在车上，不是留在原地）",
		_core.global_position.distance_to(v.global_position) < 12.0,
		"核心→车 %.1f m" % _core.global_position.distance_to(v.global_position))
	var before := int(_raid.stats().get("intercepts", 0))
	# 车炸了：核心掉在车边，谁先到谁拿
	v._destroy()
	await _sec(0.4)
	var d := _core.global_position.distance_to(v.global_position)
	_check("车毁：核心掉在车边、没跟着车一起消失",
		_core.carrier == null and bool(_core.destroyed) and d < 12.0,
		"核心→车 %.1f m ｜ destroyed=%s" % [d, str(_core.destroyed)])
	_check("掉下来的核心不在任何安全区里（不会因为车毁白送一分）",
		RaidZone.safe_owner_at(_core.global_position) == "",
		"owner=%s" % ("-" if RaidZone.safe_owner_at(_core.global_position) == ""
			else RaidZone.safe_owner_at(_core.global_position)))
	_check("车毁掉核心也算一次易主（截胡 +1）",
		int(_raid.stats().get("intercepts", 0)) == before + 1,
		"%d → %d" % [before, int(_raid.stats().get("intercepts", 0))])
	_core.gm_repair()
	await _sec(0.3)


# ---------------------------------------------------------------- ⑦ S-43 面板接线

func _phase_panel() -> void:
	print("[s9-faction-smoke] --- ⑦ S-43 结算面板接在 raid_resolved 上 ---")
	var panel := _find_panel(get_tree().root)
	_check("主场景挂了结算面板（RaidPanel）", panel != null,
		"" if panel == null else panel.name)
	if panel == null:
		return
	var svc := panel.get("_svc") as Node
	_check("面板订阅的就是场上这个 RaidService（只认一个判定源）",
		svc == _raid, "面板绑的是 %s" % ("null" if svc == null else svc.name))
	# 真判一次胜：面板该自己更新，不需要谁去叫它
	_raid.gm_reset()
	await _goto(CITY, 0.5)
	_raid.gm_ally_deliver()
	await _sec(0.4)
	var title := ""
	var tl := panel.get("_title") as Label
	if tl != null:
		title = tl.text
	_check("判胜之后面板自己写上胜者（%s）" % FactionDefs.display_name(FactionDefs.ALLY),
		title != "" and title.contains(FactionDefs.display_name(FactionDefs.ALLY)),
		"标题='%s'" % title)
	_check("面板读到的胜者和服务里的一致", _raid.resolved
		and _raid.winner == FactionDefs.ALLY,
		"resolved=%s winner=%s" % [str(_raid.resolved), _raid.winner])
	var rows := panel.get("_rows") as Label
	_check("七项统计写进了面板正文",
		rows != null and rows.text.contains("击杀"),
		"" if rows == null else rows.text.replace("\n", " ｜ "))


# ---------------------------------------------------------------- 小工具

## 一个靶子：Node3D + HealthComponent（挨打那一下走的是产品代码）
func _stub(tag: String, faction: String, at: Vector2) -> Node3D:
	var n := Node3D.new()
	n.name = "Stub_%s" % tag
	var host := get_tree().current_scene
	if host == null:
		host = self
	host.add_child(n)
	n.global_position = Vector3(at.x, GmPanel.ground_y(_player, at), at.y)
	if faction != "":
		FactionDefs.assign(n, faction)
	var hc := HealthComponent.new()
	hc.name = "Health"
	hc.base_max_health = 100.0
	# 靶子不真死：免得每段都要复活它，本组测的是"该不该掉血"
	hc.can_die = false
	n.add_child(hc)
	_stubs.append(n)
	await get_tree().process_frame
	return n


func _hc_of(n: Node3D) -> HealthComponent:
	return null if n == null else (n.get_node("Health") as HealthComponent)


## 打一棍，返回"这一下算不算数"。掉的血记进 `_last_dmg`
func _hit(target: Node3D, from: Node, dmg := 25.0) -> bool:
	_last_dmg = 0.0
	var hc := _hc_of(target)
	if hc == null:
		return false
	hc.revive(1.0)
	var before := hc.current_health
	var info := DamageInfo.new()
	info.damage_value = dmg
	info.from_character = from
	info.damage_point = target.global_position
	info.ensure_element()
	var ok := hc.hurt(info)
	_last_dmg = before - hc.current_health
	return ok


func _player_health() -> HealthComponent:
	if _player == null or not _player.has_method("get_attributes"):
		return null
	var a := _player.call("get_attributes") as Node
	if a == null:
		return null
	return a.get("health") as HealthComponent


func _hit_player(from: Node, dmg := 30.0) -> bool:
	var hc := _player_health()
	if hc == null:
		return false
	var info := DamageInfo.new()
	info.damage_value = dmg
	info.from_character = from
	info.damage_point = _player.global_position
	info.ensure_element()
	return hc.hurt(info)


## 场上找一辆有后备箱的车；没有就现摆一台轿车（trunk_slots = 8）
func _pick_vehicle() -> Vehicle:
	var best: Vehicle = null
	for n in get_tree().get_nodes_in_group("vehicle"):
		var v := n as Vehicle
		if v == null or v.destroyed or not v.has_trunk():
			continue
		if best == null or v.trunk_slots() > best.trunk_slots():
			best = v
	if best != null:
		return best
	var sc := load(VEHICLE_SCENE) as PackedScene
	if sc == null:
		return null
	var v2 := sc.instantiate() as Vehicle
	if v2 == null:
		return null
	v2.def_id = "vehicle_sedan"
	var host := get_tree().current_scene
	if host == null:
		host = self
	host.add_child(v2)
	return v2


func _find_panel(n: Node) -> RaidPanel:
	if n is RaidPanel:
		return n as RaidPanel
	for c in n.get_children():
		var r := _find_panel(c)
		if r != null:
			return r
	return null


func _goto(p: Vector2, settle := 0.6) -> void:
	var ph := _player_health()
	if ph != null:
		ph.revive(1.0)
	GmPanel.teleport_to(_player, p)
	await _sec(settle)


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


## 向下打一条射线量脚下地形面（GmPanel.ground_y 会被屋顶骗到，这里要真地面）
func _ray_down(at: Vector3) -> float:
	var sp := _player.get_world_3d().direct_space_state
	if sp == null:
		return NAN
	var q := PhysicsRayQueryParameters3D.create(
		at + Vector3(0.0, 3.0, 0.0), at + Vector3(0.0, -6.0, 0.0), 1)
	var hit := sp.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return float((hit.get("position") as Vector3).y)
