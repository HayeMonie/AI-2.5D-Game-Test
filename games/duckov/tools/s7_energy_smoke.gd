extends Node3D
## 能源断供（energy_cut）真机烟雾测试（S7）。
##
## 和 rust_test 里的 S7 段不同：那里是自己搭的小分区 + 替身玩家，
## 这里直接把 **真实的 enemy_test 场景**（主场景 + 地形 + 关卡碰撞 + 真实分区表
## rust_zones_level34.tres + 真实玩家）跑起来，用真实的 RustProducer(kind=energy)
## 当能源设施、真实的 RustDefense 当炮塔 / 护盾 / 干扰器，真挨打、真拆、真修。
##
## 要回答的问题只有一句：**拆光能源区设施之后，炮塔 / 护盾 / 干扰器是不是真的全灭。**
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s7_energy_smoke.tscn

var _fails := 0

var _player: Node3D = null
var _turret: RustDefense = null
var _shield: RustDefense = null
var _jammer: RustDefense = null
var _core: Node3D = null
var _energy: Array[RustProducer] = []
var _et: Node = null


func _ready() -> void:
	var sc := load("res://games/duckov/scenes/enemy_test.tscn") as PackedScene
	_et = sc.instantiate()
	add_child(_et)
	# 主场景的地形 / 碰撞 / 相机要几帧才就绪，敌人场景自己也等了 8 帧
	await _sec(6.0)
	if not _gather():
		return
	await _phase_powered()
	await _phase_cut()
	await _phase_repair()
	print("[S7-smoke] 失败项=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 准备

## 从场景里把真实的东西捞出来：能源设施 / 三类防御 / 核心 / 玩家
func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Node3D
	for n in get_tree().get_nodes_in_group("producer"):
		var p := n as RustProducer
		if p != null and p.zone_id == "energy":
			_energy.append(p)
	for n in get_tree().get_nodes_in_group("defense"):
		var d := n as RustDefense
		if d == null:
			continue
		match d.kind:
			"turret":
				if _turret == null:
					_turret = d
			"shield":
				if _shield == null:
					_shield = d
			"jammer":
				if _jammer == null:
					_jammer = d
	_core = get_tree().get_first_node_in_group("core") as Node3D
	print("[S7-smoke] 场景里捞到：能源设施 %d 台 / 炮塔 %s / 护盾 %s / 干扰器 %s / 核心 %s / 玩家 %s"
		% [_energy.size(), str(_turret != null), str(_shield != null),
			str(_jammer != null), str(_core != null), str(_player != null)])
	print("[S7-smoke] 玩家=%s(%s) get_attributes=%s hp=%.1f" % [_player.name,
		_player.get_class(), str(_player.has_method("get_attributes")), _hp()])
	print("[S7-smoke] 炮塔=%s 位于 (%.0f, %.0f, %.0f) base_yaw=%.0f 核心 (%.0f, %.0f)"
		% [_turret.name, _turret.global_position.x, _turret.global_position.y,
			_turret.global_position.z, _turret.base_yaw, _core.global_position.x,
			_core.global_position.z])
	print("[S7-smoke] 护盾离核心 %.1f m（罩半径 %.1f m）"
		% [Vector2(_shield.global_position.x - _core.global_position.x,
			_shield.global_position.z - _core.global_position.z).length(),
			RustDefs.num("defense", "shield_radius", 34.0)])
	if _energy.size() < 2 or _turret == null or _shield == null or _jammer == null \
		or _core == null or _player == null:
		print("[S7-smoke] 场景没摆齐，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- 三段

## 第一段：通电时，炮塔真的会锁定真玩家、真的开火、真的打掉血
func _phase_powered() -> void:
	print("[S7-smoke] --- ① 能源设施完好 ---")
	_check("通电：energy_cut=false / powered=true",
		not ZoneMap.energy_cut("energy") and RustDefense.powered(),
		"energy_cut=%s powered=%s" % [str(ZoneMap.energy_cut("energy")),
			str(RustDefense.powered())])
	_check("护盾罩内伤害 ×shield_mult（核心在罩里）",
		absf(RustDefense.shield_mult(_core.global_position) - 0.5) < 0.001,
		"核心处倍率=%.2f" % RustDefense.shield_mult(_core.global_position))
	_check("干扰器罩住主城（小地图 / 通讯）",
		RustDefense.jamming_at(_jammer.global_position),
		"jamming=%s" % str(RustDefense.jamming_at(_jammer.global_position)))
	# 先确认伤害结算链本身通：照炮塔的方式直呼 take_damage 打一发
	var a0 := _attrs()
	var before := _hp()
	var di := DamageInfo.new()
	di.damage_value = RustDefs.num("defense", "turret_damage", 12.0)
	var okd := bool(a0.call("take_damage", di))
	var after := _hp()
	_check("伤害结算链通：直呼 take_damage 真的掉血", okd and after < before - 0.001,
		"返回=%s hp %.1f → %.1f" % [str(okd), before, after])
	_heal()
	var w := await _watch(6.0)
	_check("通电：炮塔锁定真玩家、开火、玩家掉血",
		w["fired"] and w["hp_drop"] > 0.0 and w["lock"] > 0.0,
		"开火=%s 锁定 %.2f s 掉血 %.1f" % [str(w["fired"]), float(w["lock"]),
			float(w["hp_drop"])])


## 第二段：把能源区设施真拆光 → 三类设备应该一起失效
func _phase_cut() -> void:
	print("[S7-smoke] --- ② 拆光能源区设施 ---")
	var info := DamageInfo.new()
	info.damage_value = 9999.0
	for p in _energy:
		p.hurt(info)
	await _sec(2.0)
	_check("拆光后 ZoneMap.energy_cut=true（真实 RustProducer 的 _recompute_cut 触发）",
		ZoneMap.energy_cut("energy") and not RustDefense.powered(),
		"energy_cut=%s powered=%s" % [str(ZoneMap.energy_cut("energy")),
			str(RustDefense.powered())])
	_check("护盾失效：核心处倍率回到 1.0",
		absf(RustDefense.shield_mult(_core.global_position) - 1.0) < 0.001,
		"倍率=%.2f" % RustDefense.shield_mult(_core.global_position))
	_check("干扰器失效：jamming_at=false",
		not RustDefense.jamming_at(_jammer.global_position),
		"jamming=%s" % str(RustDefense.jamming_at(_jammer.global_position)))
	if _et != null and _et.has_method("_energy_line"):
		print("[S7-smoke] 面板能源行：%s" % str(_et.call("_energy_line")))
	var w := await _watch(6.0)
	_check("断电后炮塔哑火：不开火 / 不掉血 / 不锁定 / 连目标都没有",
		not w["fired"] and w["hp_drop"] <= 0.001 and w["lock"] <= 0.001 and not w["target"],
		"开火=%s 掉血 %.1f 锁定 %.2f 有目标=%s" % [str(w["fired"]),
			float(w["hp_drop"]), float(w["lock"]), str(w["target"])])


## 第三段：修回一台 → 立刻复电（断电是开关，不是血量）
func _phase_repair() -> void:
	print("[S7-smoke] --- ③ 修回一台能源设施 ---")
	_energy[0].gm_repair()
	await _sec(2.0)
	_check("复电：energy_cut=false / powered=true",
		not ZoneMap.energy_cut("energy") and RustDefense.powered(),
		"energy_cut=%s powered=%s" % [str(ZoneMap.energy_cut("energy")),
			str(RustDefense.powered())])
	var w := await _watch(6.0)
	_check("复电后炮塔重新咬人",
		w["fired"] and w["hp_drop"] > 0.0,
		"开火=%s 掉血 %.1f" % [str(w["fired"]), float(w["hp_drop"])])


# ---------------------------------------------------------------- 观察窗

## 把真玩家按在炮塔正前方 15 m（射界内、射程内、看得见），观察 secs 秒。
## 开火判定不靠 NoiseBus.last_behavior（那玩意儿会被别的噪音顶掉），
## 靠炮塔自己的 cooldown 跳变 —— 一开火它就会被顶回 turret_interval。
func _watch(secs: float) -> Dictionary:
	var at := _in_front_of_turret(15.0)
	var fired := false
	var hp_drop := 0.0
	var lock := 0.0
	var target := false
	var prev_cd := 0.0
	_heal()
	await get_tree().physics_frame
	var hp0 := _hp()
	var hp_min := hp0
	var end := Time.get_ticks_msec() + int(secs * 1000.0)
	while Time.get_ticks_msec() < end:
		if is_instance_valid(_player):
			_player.global_position = at
			# 先记账再回血：真玩家满血只有 40，阈值开高了会把掉血一起奶掉
			var h0 := _hp()
			if h0 < hp_min:
				hp_min = h0
			# 血见底就奶回来，否则后半段测的是一具尸体
			if h0 < 15.0:
				_heal()
		if is_instance_valid(_turret):
			lock = maxf(lock, _turret.lock_time)
			if _turret.has_target:
				target = true
			var cd := _turret.cooldown
			if cd > prev_cd + 0.05:
				fired = true
			prev_cd = cd
		var h := _hp()
		if h < hp_min:
			hp_min = h
		await get_tree().physics_frame
	hp_drop = maxf(hp0 - hp_min, 0.0)
	return {"fired": fired, "hp_drop": hp_drop, "lock": lock, "target": target}


## 炮塔正前方 dist 米（base_yaw 是角度，内部按 deg_to_rad 用；朝向 = (sin, cos)）
func _in_front_of_turret(dist: float) -> Vector3:
	var yaw := deg_to_rad(_turret.base_yaw)
	var f := Vector3(sin(yaw), 0.0, cos(yaw))
	var at := _turret.global_position + f * dist
	at.y = _turret.global_position.y + 1.0
	return at


func _attrs() -> Node:
	if _player == null or not _player.has_method("get_attributes"):
		return null
	return _player.call("get_attributes") as Node


func _hp() -> float:
	var a := _attrs()
	if a == null:
		return -1.0
	var h := a.get("health") as Node
	if h == null:
		return -1.0
	return float(h.get("current_health"))


func _max_hp() -> float:
	var a := _attrs()
	if a == null:
		return -1.0
	var h = a.get("health")
	if h == null:
		return -1.0
	var st = h.get("stats")
	if st == null or not (st as Object).has_method("max_health"):
		return -1.0
	return float(st.call("max_health"))


func _heal() -> void:
	var a := _attrs()
	if a != null and a.has_method("heal"):
		a.call("heal", 9999.0)


func _check(title: String, ok: bool, detail := "") -> void:
	if not ok:
		_fails += 1
	print("  %-58s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


