class_name RaidService
extends Node
## 局内循环的状态机与胜负判定（SYS.1 · S-01~S-05，SYS.1b · S-36~S-38）。
##
## 六段循环：出生 → 野外搜刮 → 回安全区卸货 → 主城攻坚 → 核心掉落 → 护送核心。
## **没有撤离、没有读条、没有局内时间限制**：三区自由进出，胜负只由一件事终结 ——
## 某阵营把核心送回**自己**的安全区（S-04 的计时按决策取消，所以这里一个计时器都没有）。
##
## 阶段不是"推着走"的，是**从世界状态推出来的**：核心被背着就是护送，核心在地上
## 就是核心争夺，人在主战场四层里就是攻坚，人在安全区里就是卸货。好处是六段之间
## 不存在"卡在某一段走不出去"的断点 —— 世界状态变了，阶段就跟着变。
##
## 判胜的入口只有 `resolve()`，一处 `resolved` 闸门保证一局只结算一次（S-38）。

signal phase_changed(phase: String)
## 一局只发一次
signal raid_resolved(winner: String, stats: Dictionary)
## 服务器把一局复位、核心放回装置后发一次（客户端走摘要同步，不直接 RPC）
signal round_reset
signal stats_changed

const GROUP := "raid_service"
## 锈潮单位所在的组（kill 统计靠它扫）。`rust_unit.gd` 的 `_ready()` 加组。
const UNIT_GROUP := "rust_unit"
## 隔多久扫一次世界（找玩家 / 找核心 / 给新刷的怪挂死亡信号）。每帧扫属实浪费。
const SCAN_INTERVAL := 0.4

## 携带核心踏入己方安全区 → 自动判胜（关掉就只能靠 `gm_enemy_deliver()` 之类的钩子）
@export var auto_resolve := true
## 踏入安全区边界 → 只终止信号源广播（S-02：货物不自动卸货）
@export var auto_signal_terminate := true
## 专用服务器没有"再来一局"按钮；一局结束后自动把核心放回主城，避免核心永久消失。
@export var auto_round_reset := true
## 结算画面留给玩家看一眼的时间，之后服务器开下一局。
@export var round_reset_delay := 30.0

var phase: String = RaidDefs.PHASE_BOOT
var resolved := false
var winner := ""

# ---------------------------------------------------------------- S-05 统计
var kills := 0
## 搜刮到的物品总价值（`ItemData.value` × 数量）
var loot_value := 0.0
## 存活时长（秒；死了就停表）
var alive_time := 0.0
## 核心护送：走过的水平距离（米）/ 背在身上的时间（秒）
var escort_distance := 0.0
var escort_time := 0.0
## 截胡次数：核心易主（携带者死亡 → 掉地上）的次数
var intercepts := 0
## 信号源交付份数（S-44 / S-45，交付时才 +，踏入边界不算）
var signals_delivered := 0

var _player: Node = null
var _core: Node = null
var _left_safe := false
var _was_in_safe := false
var _scan_t := 0.0
var _bound_units: Dictionary = {}
var _escort_from := Vector2.ZERO
var _escort_sampled := false
var _warned_wrong_zone := false
## 最近一次把核心送达的队伍。专用服务器没有本机玩家，结算广播靠它
## 让每个客户端按自己的队伍显示"胜利 / 失败"。
var _last_carrier_faction := ""
var _core_home := Vector3.INF
var _round_reset_at := 0


func _ready() -> void:
	add_to_group(GROUP)
	phase = RaidDefs.PHASE_BOOT
	print("[raid] 局内循环启动 · 阶段：%s（%s）" % [RaidDefs.phase_name(phase), RaidDefs.phase_hint(phase)])


func _process(delta: float) -> void:
	if resolved:
		_tick_round_reset()
		return
	_scan_t += delta
	if _scan_t >= SCAN_INTERVAL:
		_scan_t = 0.0
		_scan_world()
	_scan_avatars()
	if _player_alive():
		alive_time += delta
	_tick_escort(delta)
	_tick_zone_edge()
	_tick_phase()
	if auto_resolve:
		_check_delivery()


static func of(tree: SceneTree) -> RaidService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as RaidService
		if s != null:
			return s
	return null


# ---------------------------------------------------------------- 世界扫描

func _scan_world() -> void:
	var tree := get_tree()
	if tree == null:
		return
	if _player == null or not is_instance_valid(_player) or _player_dead():
		for n in tree.get_nodes_in_group("player"):
			if not _is_dead(n):
				_player = n
				break
	if _core == null or not is_instance_valid(_core):
		if _core == null:
			var ns := NetService.of(get_tree())
			var main: Node = null
			if ns != null:
				main = ns.get("_main") as Node
			if main != null and main.has_method("ensure_core"):
				main.call("ensure_core")
		_core = RustCore.first()
		_bind_core()
	_bind_units()


## 权威侧场上可能只有 PROXY / 队伍替身，`player` 组是空的。每帧补扫一次，
## 阶段、存活统计和结算归属才不会因为没有本机玩家而停住。
func _scan_avatars() -> void:
	if not NetService.simulates(get_tree()):
		return
	for n in NetService.players(get_tree()):
		if n == null or not is_instance_valid(n) or _is_dead(n):
			continue
		_player = n
		break


## 新刷出来的单位挂上死亡信号 —— 击杀数不能靠"回头数尸体"补。
func _bind_units() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for n in tree.get_nodes_in_group(UNIT_GROUP):
		if not is_instance_valid(n):
			continue
		var id := n.get_instance_id()
		if _bound_units.has(id):
			continue
		_bound_units[id] = true
		if n.has_signal("died") and not n.is_connected("died", _on_unit_died):
			n.died.connect(_on_unit_died)


func _bind_core() -> void:
	if _core == null or not is_instance_valid(_core):
		return
	if _core_home == Vector3.INF:
		var c3 := _core as Node3D
		if c3 != null:
			_core_home = c3.global_position
	if _core.has_signal("core_dropped") and not _core.core_dropped.is_connected(_on_core_dropped):
		_core.core_dropped.connect(_on_core_dropped)
	if _core.has_signal("core_carried") and not _core.core_carried.is_connected(_on_core_carried):
		_core.core_carried.connect(_on_core_carried)


func _on_unit_died(_unit: Node = null) -> void:
	kills += 1
	stats_changed.emit()


func _on_core_carried(_carrier: Node = null) -> void:
	_escort_sampled = false
	print("[raid] 核心被人背起来了 —— 护送计时开始")


## 核心掉地上 = 一次截胡机会。掉的次数就是易主次数（S-40 / S-05）
func _on_core_dropped(_at: Vector3 = Vector3.ZERO) -> void:
	intercepts += 1
	_escort_sampled = false
	stats_changed.emit()
	print("[raid] 核心落地（第 %d 次易主）—— 谁先到谁拿" % intercepts)


# ---------------------------------------------------------------- 区域进出

## 踏入安全区边界这一次跳变要干的两件事：终止信号源广播（S-02），
## 以及记住"已经出过门了"（出生阶段只有第一次离开之前才算）。
func _tick_zone_edge() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var pos := _player_pos()
	var in_safe := RaidZone.in_safe(pos)
	if not in_safe:
		_left_safe = true
	if in_safe and not _was_in_safe:
		_on_enter_safe()
	_was_in_safe = in_safe


func _on_enter_safe() -> void:
	if not auto_signal_terminate:
		return
	var sig := SignalService.of(get_tree())
	if sig == null or _player == null:
		return
	var n := sig.terminate_carried(_player)
	if n > 0:
		print("[raid] 踏入安全区：%d 个信号源终止广播（货物不自动卸货，要到设施交互点按 E）" % n)


# ---------------------------------------------------------------- 阶段

func _tick_phase() -> void:
	var p := _derive_phase()
	if p != phase:
		_set_phase(p)


## 阶段由世界状态推出来，不存在"卡在某一段"的断点。
func _derive_phase() -> String:
	if _core != null and is_instance_valid(_core) and bool(_core.get("destroyed")):
		if _core.get("carrier") != null:
			return RaidDefs.PHASE_ESCORT
		return RaidDefs.PHASE_CORE
	if _player == null or not is_instance_valid(_player):
		return phase
	match RaidZone.macro_at(_player_pos()):
		RaidZone.SAFE:
			return RaidDefs.PHASE_BOOT if not _left_safe else RaidDefs.PHASE_UNLOAD
		RaidZone.MAIN:
			# v4：资源区（最外层，半长轴 702 m）不罩全图，主战场之外还有真野外。
			# 所以"在主战场里"不再等于"在攻坚"：资源区还是搜刮与产出
			# （采集点 / 容器 / 信号源 / 产出设备），能源区 / 主城才是攻坚 ——
			# 跟 PHASE_ASSAULT 的提示"拿下能源区 / 主城"对上。
			if RaidZone.layer_at(_player_pos()) >= ZoneMap.Layer.ENERGY:
				return RaidDefs.PHASE_ASSAULT
			return RaidDefs.PHASE_GATHER
	return RaidDefs.PHASE_GATHER


func _set_phase(p: String) -> void:
	phase = p
	phase_changed.emit(phase)
	print("[raid] 阶段 → %s（%s）" % [RaidDefs.phase_name(phase), RaidDefs.phase_hint(phase)])


## GM / 自检用：直接推到某一段（不检查顺序，循环的六段本来就允许来回）
func advance_to(p: String) -> bool:
	if not RaidDefs.PHASES.has(p) or p == phase:
		return false
	_set_phase(p)
	return true


func phase_label() -> String:
	return RaidDefs.phase_name(phase)


func phase_hint() -> String:
	return RaidDefs.phase_hint(phase)


func phase_index() -> int:
	return RaidDefs.phase_index(phase)


# ---------------------------------------------------------------- 胜负

## 携带者踏入**自己**的安全区 = 送达。由 `_process` 每帧查，也由 `rust_core` 回调。
func _check_delivery() -> void:
	if not NetService.simulates(get_tree()):
		return
	if _core == null or not is_instance_valid(_core):
		return
	var carrier := _core.get("carrier") as Node
	if carrier == null or not is_instance_valid(carrier):
		return
	var c3 := carrier as Node3D
	if c3 == null:
		return
	var owner := RaidZone.safe_owner_at(c3.global_position)
	if owner == "":
		return
	var cf := _carrier_faction(carrier)
	if cf != "" and cf != owner:
		if not _warned_wrong_zone:
			_warned_wrong_zone = true
			print("[raid] %s 背着核心进了 %s 的安全区 —— 送错地方，不算数" % [
				FactionDefs.display_name(cf), FactionDefs.display_name(owner)])
		return
	_last_carrier_faction = cf
	resolve(owner)


## 人直接读阵营；车没有阵营属性，只有队伍资产标记。两种携带者都认，
## 免得把核心装车后开回安全区反而判不了胜。
func _carrier_faction(carrier: Node) -> String:
	var f := FactionDefs.faction_of(carrier)
	if f != "":
		return f
	var owner := str(carrier.get_meta(VehicleShopService.META_OWNER, ""))
	return owner if FactionDefs.has_safe(owner) else ""


## 唯一的判胜入口。`resolved` 闸门：一局只结算一次，重复调用返回 false。
func resolve(faction: String) -> bool:
	# NET-19：胜利裁决只认主机（含单机）。客户端的裁决由服务器结算广播下来。
	if not NetService.simulates(get_tree()):
		return false
	if resolved:
		print("[raid] 本局已判（%s 胜），忽略 %s 的二次结算" % [winner, FactionDefs.display_name(faction)])
		return false
	if faction == "":
		return false
	resolved = true
	winner = faction
	var st := stats()
	st["deliverer"] = _last_carrier_faction
	raid_resolved.emit(winner, st)
	print("[raid] ====== %s 胜利 ====== 击杀 %d · 搜刮 %.0f · 护送 %.0f m / %.0f s · 截胡 %d 次" % [
		FactionDefs.display_name(winner), kills, loot_value,
		escort_distance, escort_time, intercepts])
	var ns := NetService.of(get_tree())
	if ns != null:
		ns.note_event(NetDefs.WorldEvent.RAID_RESOLVED, [winner, st])
	if auto_round_reset and round_reset_delay > 0.0 and _online_multiplayer():
		_round_reset_at = Time.get_ticks_msec() + int(round_reset_delay * 1000.0)
		print("[raid] %.0f 秒后开下一局（核心放回主城）" % round_reset_delay)
	return true


## 客户端应用服务器裁决：同帧弹结算面板（读服务器下发的统计，不再本地算）。
func apply_remote_resolved(faction: String, st: Dictionary) -> void:
	if resolved or NetService.simulates(get_tree()):
		return
	resolved = true
	winner = faction
	_last_carrier_faction = str(st.get("deliverer", ""))
	if st.has("kills"):
		kills = int(st.get("kills", 0))
	if st.has("loot_value"):
		loot_value = float(st.get("loot_value", 0.0))
	if st.has("escort_distance"):
		escort_distance = float(st.get("escort_distance", 0.0))
	if st.has("escort_time"):
		escort_time = float(st.get("escort_time", 0.0))
	if st.has("intercepts"):
		intercepts = int(st.get("intercepts", 0))
	raid_resolved.emit(winner, stats())


## 服务器发新一局的摘要后，客户端把结算面板收掉并清本地读数。
func apply_remote_reset() -> void:
	if NetService.simulates(get_tree()):
		return
	gm_reset()
	round_reset.emit()
	print("[raid] 服务器已开下一局")


## 服务器权威：把核心收回主城装置、清风暴、复位本局。
## `reason` 只用于日志（auto / gm / repair_all）。
func reset_round(reason := "auto") -> Dictionary:
	if not NetService.simulates(get_tree()):
		return {"ok": false, "reason": "not_authority"}
	var core := _core if _core != null and is_instance_valid(_core) else RustCore.first()
	if core == null:
		var ns0 := NetService.of(get_tree())
		var main0: Node = null
		if ns0 != null:
			main0 = ns0.get("_main") as Node
		if main0 != null and main0.has_method("ensure_core"):
			main0.call("ensure_core")
			core = RustCore.first()
	var core_pos := Vector3.INF
	if core != null and is_instance_valid(core):
		_core = core
		if _core_home == Vector3.INF:
			_core_home = (core as Node3D).global_position
		core.gm_repair()
		var home := _core_home
		if home == Vector3.INF:
			home = ZoneMap.center_of("city")
		(core as Node3D).global_position = home
		core_pos = home
		core.call("_broadcast_hp")
	var w := WeatherService.of(get_tree())
	if w != null:
		w.set_storm_stage(0)
	gm_reset()
	_round_reset_at = 0
	round_reset.emit()
	var ns := NetService.of(get_tree())
	if ns != null:
		var sync := ns.get_node_or_null("NetSync")
		if sync != null and sync.has_method("broadcast_now"):
			sync.call("broadcast_now")
	print("[raid] 新一局（%s）：核心已放回 %s" % [reason,
		"-" if core_pos == Vector3.INF else str(core_pos)])
	return {
		"ok": true,
		"core": [] if core_pos == Vector3.INF else [core_pos.x, core_pos.y, core_pos.z],
		"reason": reason,
	}


func _tick_round_reset() -> void:
	if not auto_round_reset or _round_reset_at <= 0:
		return
	if Time.get_ticks_msec() < _round_reset_at:
		return
	reset_round("auto")


## 单机保留原来的"结算后停在结果页"，自动开新局只给会长期运行的联机权威端。
func _online_multiplayer() -> bool:
	var ns := NetService.of(get_tree())
	return ns != null and ns.role != NetDefs.Role.OFFLINE


## 通用送达即胜（S-38）：任一阵营把核心送回自己安全区
func force_deliver(faction: String) -> bool:
	return resolve(faction)


## 单机下验负局：没有敌方 AI，用钩子模拟"敌人把核心送回去了"
func gm_enemy_deliver() -> bool:
	return resolve(FactionDefs.ENEMY)


func gm_ally_deliver() -> bool:
	return resolve(FactionDefs.ALLY)


## 自检用：把本局复位（不清统计的话测试之间会互相污染）
func gm_reset() -> void:
	resolved = false
	winner = ""
	phase = RaidDefs.PHASE_BOOT
	_left_safe = false
	_was_in_safe = false
	_warned_wrong_zone = false
	_escort_sampled = false
	_last_carrier_faction = ""
	_round_reset_at = 0
	kills = 0
	loot_value = 0.0
	alive_time = 0.0
	escort_distance = 0.0
	escort_time = 0.0
	intercepts = 0
	signals_delivered = 0


# ---------------------------------------------------------------- 统计

func add_kill(n := 1) -> void:
	kills += n
	stats_changed.emit()


## 捡到东西的价值（`player._try_pickup()` 调）
func add_loot_value(v: float) -> void:
	if v <= 0.0:
		return
	loot_value += v
	stats_changed.emit()


func note_signal_delivered(n: int) -> void:
	signals_delivered += n
	stats_changed.emit()


## 经验只有一处来源：`LogiScore`（驾驶 + 工程）。这里只做合计，不另立一套成长。
func exp_total() -> float:
	var sc := LogiScore.of(get_tree())
	if sc == null:
		return 0.0
	return sc.drive_exp + sc.eng_exp


func coins_total() -> float:
	var sc := LogiScore.of(get_tree())
	return 0.0 if sc == null else sc.coins


func stats() -> Dictionary:
	return {
		"winner": winner,
		"resolved": resolved,
		"phase": phase,
		"kills": kills,
		"loot_value": loot_value,
		"exp": exp_total(),
		"alive_time": alive_time,
		"escort_distance": escort_distance,
		"escort_time": escort_time,
		"intercepts": intercepts,
		"signals": signals_delivered,
		"coins": coins_total(),
		"deliverer": _last_carrier_faction,
	}


## 服务器状态页 / GM 用：核心在哪、是否还在装置里、本局是否已结算。
func core_state() -> Dictionary:
	var core := _core if _core != null and is_instance_valid(_core) else RustCore.first()
	if core == null:
		return {"exists": false, "destroyed": true, "carrier": "", "pos": [0.0, 0.0, 0.0],
			"hp": 0.0, "zone_id": "", "explosion_settlements": 0,
			"proximity_hazard_events": 0}
	var c3 := core as Node3D
	var p := c3.global_position if c3 != null else Vector3.ZERO
	var carrier := str(core.get("carrier")) if core.get("carrier") != null else ""
	var hazards: Variant = core.get("proximity_hazard_events")
	var hazard_count := (hazards as Array).size() if hazards is Array else 0
	return {
		"exists": true,
		"destroyed": bool(core.get("destroyed")),
		"carrier": carrier,
		"pos": [p.x, p.y, p.z],
		"hp": float(core.get("hp")),
		"zone_id": str(core.get("zone_id")),
		"explosion_settlements": int(core.get("explosion_settlements")),
		"proximity_hazard_events": hazard_count,
	}


func round_state() -> Dictionary:
	return {
		"resolved": resolved,
		"winner": winner,
		"phase": phase,
		"auto_round_reset": auto_round_reset,
		"reset_in": maxf(0.0, (_round_reset_at - Time.get_ticks_msec()) * 0.001)
			if _round_reset_at > 0 else 0.0,
	}


## 结算面板一行行显示的（S-05 字段）
func summary_lines(st: Dictionary = {}) -> Array[String]:
	if st.is_empty():
		st = stats()
	var out: Array[String] = []
	out.append("击杀 %d" % int(st.get("kills", 0)))
	out.append("搜刮价值 %.0f" % float(st.get("loot_value", 0.0)))
	out.append("经验 %.1f" % float(st.get("exp", 0.0)))
	out.append("存活时长 %.0f 秒" % float(st.get("alive_time", 0.0)))
	out.append("核心护送 %.0f m / %.0f 秒" % [
		float(st.get("escort_distance", 0.0)), float(st.get("escort_time", 0.0))])
	out.append("核心截胡 %d 次" % int(st.get("intercepts", 0)))
	out.append("信号源交付 %d 份 · 战地分 %.0f" % [
		int(st.get("signals", 0)), float(st.get("coins", 0.0))])
	return out


func dump() -> String:
	return "[raid] 阶段 %s ｜ 击杀 %d · 搜刮 %.0f · 存活 %.0f s · 护送 %.0f m · 截胡 %d ｜ 判胜 %s" % [
		RaidDefs.phase_name(phase), kills, loot_value, alive_time,
		escort_distance, intercepts, "是（%s）" % FactionDefs.display_name(winner) if resolved else "否"]


# ---------------------------------------------------------------- 内部

func _tick_escort(delta: float) -> void:
	if _core == null or not is_instance_valid(_core):
		return
	if _core.get("carrier") == null:
		_escort_sampled = false
		return
	var c3 := _core as Node3D
	if c3 == null:
		return
	escort_time += delta
	var flat := Vector2(c3.global_position.x, c3.global_position.z)
	if not _escort_sampled:
		_escort_from = flat
		_escort_sampled = true
		return
	# 走够一个采样步长才记一次：每帧记会把抖动也算成路程
	var step := RaidDefs.num("raid", "escort_sample_m", 2.0)
	var d := flat.distance_to(_escort_from)
	if d >= step:
		escort_distance += d
		_escort_from = flat


func _player_pos() -> Vector3:
	if _player == null or not is_instance_valid(_player):
		return Vector3.ZERO
	var p3 := _player as Node3D
	return Vector3.ZERO if p3 == null else p3.global_position


func _player_alive() -> bool:
	return _player != null and is_instance_valid(_player) and not _player_dead()


func _player_dead() -> bool:
	return _is_dead(_player)


## 死了没有：只认 `get_attributes()` → `health_ratio()` 这一条读法（和 `rust_core` 同款）。
## 拿不到就当他活着 —— 不认识的替身不该被当成尸体。
func _is_dead(who: Node) -> bool:
	if who == null or not who.has_method("get_attributes"):
		return false
	var attrs := who.call("get_attributes") as Node
	if attrs == null or not attrs.has_method("health_ratio"):
		return false
	return float(attrs.call("health_ratio")) <= 0.0
