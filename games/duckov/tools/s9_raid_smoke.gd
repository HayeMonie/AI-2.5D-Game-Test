extends Node3D
## SYS.1 局内循环与胜利条件（S-01 ~ S-05）真机烟雾测试。
##
## 不搭替身：把**真实主场景**跑起来（地形 + 真实玩家 + 真实核心 + 真实
## RaidService / SignalService / LogiScore），只靠传送和 GM 钩子推演一整局：
## 出生 → 野外搜刮 → 主城攻坚 → 回安全区卸货 → 核心争夺 → 护送 →
## 送回自己安全区判胜。
##
## 要回答的四件事：
##   S-01 六段是不是真的由世界状态推出来（不是脚本硬推）
##   S-02 踏入安全区边界只终止广播，不发货也不发奖
##   S-03 / S-38 送达即胜，`resolve()` 一局只认一次
##   S-05 结算那七项统计都有数
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_raid_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"

## 出生点 = ally 安全区圆心
const SPAWN := Vector2(220.0, -620.0)
## 家门口外面的一点（v4：外围作废，资源区成了最外层，它**不罩全图**）。
## 对资源区椭圆的归一化距离 1.109 > 1，所以这里 macro = wild、没有层 ——
## 野外重新变成一块真地方：家门口到资源区边界之间的缓冲带。
const OUTER := Vector2(400.0, -700.0)
## 真·主战场之外的一点（资源区椭圆之外、地图边界外），只用来验 WILD 判定还在
const OUT_OF_RING := Vector2(2200.0, -1000.0)
## 主城（macro = main · city 层）：主城里离核心 120 m 的一处，别站核心上
const CITY := Vector2(1100.0, -400.0)
## 资源区：核心掉这儿
const RES := Vector2(600.0, -600.0)
## 资源区里另一处，离 RES 五十多米，用来先看一眼"核心争夺"段
const RES_AWAY := Vector2(650.0, -650.0)

var _asserts := 0
var _fails := 0
var _player: Player = null
var _raid: RaidService = null
var _sig: SignalService = null
var _score: LogiScore = null
var _core: RustCore = null
var _src: Node = null
var _coins_before := 0.0


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	# 主场景第 3 帧才 _post_start（挂 HUD / 后勤面板 / 产车）
	await _sec(3.0)
	if not _gather():
		get_tree().quit(1)
		return
	# 一段一段 await：段里要等物理帧（传送落定 / 核心自动拾取）
	await _phase_boot()
	await _phase_gather()
	await _phase_assault()
	await _phase_unload_and_edge()
	await _phase_core()
	await _phase_intercept()
	await _phase_resolve_once()
	await _phase_stats()
	await _phase_reset()
	print("[s9-raid-smoke] %s" % _raid.dump())
	print("[s9-raid-smoke] 阵营：\n%s" % FactionDefs.dump())
	print("[s9-raid-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 准备

func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_raid = RaidService.of(get_tree())
	_sig = SignalService.of(get_tree())
	_score = LogiScore.of(get_tree())
	_core = RustCore.first()
	print("[s9-raid-smoke] 捞到：玩家=%s 核心=%s ｜ RaidService=%s SignalService=%s LogiScore=%s"
		% [str(_player != null), str(_core != null), str(_raid != null),
			str(_sig != null), str(_score != null)])
	if _player == null or _raid == null or _sig == null or _core == null:
		print("[s9-raid-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	# 自动刷源会往场上加源，干扰"S-02 广播终止"的计数，测试期间关掉
	_sig.auto_spawn = false
	return true


## 传送到平地某点，等物理帧落定
func _goto(p: Vector2, settle := 0.6) -> void:
	_heal()
	GmPanel.teleport_to(_player, p)
	await _sec(settle)


## 每段开头回满血：测的是循环判定，不该被路过的锈潮打断
func _heal() -> void:
	if _player == null or not _player.has_method("get_attributes"):
		return
	var a := _player.call("get_attributes") as Node
	if a != null and a.has_method("revive"):
		a.call("revive")


func _pos() -> Vector3:
	return _player.global_position


# ---------------------------------------------------------------- ① 出生

func _phase_boot() -> void:
	print("[s9-raid-smoke] --- ① 出生（S-01 boot） ---")
	await _goto(SPAWN, 0.8)
	_check("开局在 ally 安全区里（macro = safe）",
		RaidZone.macro_at(_pos()) == RaidZone.SAFE
		and RaidZone.safe_owner_at(_pos()) == FactionDefs.ALLY,
		"macro=%s owner=%s" % [RaidZone.macro_at(_pos()),
			RaidZone.safe_owner_at(_pos())])
	_check("阶段 = 出生（还没出过门）", _raid.phase == RaidDefs.PHASE_BOOT,
		"%s ｜ %s" % [_raid.phase_label(), _raid.phase_hint()])
	_check("核心还在装置里（没掉）", not bool(_core.destroyed) and _core.carrier == null,
		"destroyed=%s carrier=%s" % [str(_core.destroyed), str(_core.carrier)])


# ---------------------------------------------------------------- ② 野外搜刮

## 顺手在这儿拿一份信号源，给 ④ 的"S-02 踏入边界"当道具
func _phase_gather() -> void:
	print("[s9-raid-smoke] --- ② 野外搜刮（S-01 gather） ---")
	await _goto(OUTER, 0.8)
	_check("出了安全区：macro = wild（v4：三层不罩全图，家门口就是野外）",
		RaidZone.macro_at(_pos()) == RaidZone.WILD
		and RaidZone.layer_name_at(_pos()) == "",
		"macro=%s layer=%s" % [RaidZone.macro_at(_pos()), RaidZone.layer_name_at(_pos())])
	_check("真跑到同心圆之外：macro = wild（判定没被同心环吃掉）",
		RaidZone.macro_at(Vector3(OUT_OF_RING.x, 0.0, OUT_OF_RING.y)) == RaidZone.WILD,
		RaidZone.macro_name(RaidZone.macro_at(Vector3(OUT_OF_RING.x, 0.0, OUT_OF_RING.y))))
	_check("阶段 = 野外搜刮", _raid.phase == RaidDefs.PHASE_GATHER, _raid.phase_label())
	_check("已经出过门（回头再进安全区该算卸货，不算出生）",
		bool(_raid.get("_left_safe")), str(_raid.get("_left_safe")))
	# S-02 的道具：一份珍贵物资，拾取后 carrier = 玩家、lit = true
	_src = _sig.spawn(SignalService.KIND_VALUABLE, OUTER + Vector2(0.5, 0.5))
	await _sec(0.3)
	_check("野外刷出一份珍贵物资", _src != null and bool(_src.get("lit")),
		"lit=%s" % ("-" if _src == null else str(_src.get("lit"))))
	var got: Dictionary = {"did": "none", "count": 0}
	if _src != null:
		got = _src.interact(_player)
	_check("走过去按 E 拾取：进背包 + 挂到携带者",
		str(got.get("did", "none")) == "take" and _sig.carried_count(_player) >= 1,
		"did=%s 身上 %d 份（%s）" % [str(got.get("did", "")),
			_sig.carried_count(_player), " ".join(_sig.carried_kinds(_player))])
	_check("拾取后源仍在广播（还没进安全区）", bool(_src.get("lit"))
		and _src.get("carrier") == _player,
		"lit=%s carrier=玩家?%s" % [str(_src.get("lit")),
			str(_src.get("carrier") == _player)])
	_coins_before = 0.0 if _score == null else _score.coins


# ---------------------------------------------------------------- ③ 主城攻坚

func _phase_assault() -> void:
	print("[s9-raid-smoke] --- ③ 主城攻坚（S-01 assault） ---")
	await _goto(CITY, 0.8)
	_check("进了主战场：macro = main", RaidZone.macro_at(_pos()) == RaidZone.MAIN,
		"macro=%s layer=%s hint=%s" % [RaidZone.macro_at(_pos()),
			RaidZone.layer_name_at(_pos()), RaidZone.hint_at(_pos())])
	_check("阶段 = 主城攻坚", _raid.phase == RaidDefs.PHASE_ASSAULT, _raid.phase_label())


# ---------------------------------------------------------------- ④ 卸货 + S-02

func _phase_unload_and_edge() -> void:
	print("[s9-raid-smoke] --- ④ 回安全区卸货（S-01 unload + S-02） ---")
	await _goto(SPAWN, 0.9)
	_check("回了自己安全区：macro = safe · owner = ally",
		RaidZone.macro_at(_pos()) == RaidZone.SAFE
		and RaidZone.safe_owner_at(_pos()) == FactionDefs.ALLY,
		"macro=%s owner=%s" % [RaidZone.macro_at(_pos()), RaidZone.safe_owner_at(_pos())])
	_check("阶段 = 回安全区卸货（出过门了，不再是出生）",
		_raid.phase == RaidDefs.PHASE_UNLOAD, _raid.phase_label())
	# S-02：踏入边界只掐广播
	_check("S-02 踏入边界：身上那份源广播已终止",
		_src != null and not bool(_src.get("lit")),
		"lit=%s" % ("-" if _src == null else str(_src.get("lit"))))
	_check("S-02 不发奖：战地分一分没动",
		absf((0.0 if _score == null else _score.coins) - _coins_before) < 0.001,
		"%.0f → %.0f" % [_coins_before, 0.0 if _score == null else _score.coins])
	_check("S-02 不自动卸货：东西还在身上",
		_sig.carried_count(_player) >= 1, "身上 %d 份" % _sig.carried_count(_player))
	_check("S-02 地图不再画它（lit_sources 里没有）",
		not _sig.lit_sources().has(_src),
		"正在广播 %d 个" % _sig.lit_sources().size())


# ---------------------------------------------------------------- ⑤ 核心争夺 / 护送

func _phase_core() -> void:
	print("[s9-raid-smoke] --- ⑤ 核心争夺 → 护送（S-01 core / escort） ---")
	var g := GmPanel.ground_y(_player, RES)
	_core.gm_drop(Vector3(RES.x, g + 0.05, RES.y))
	await _goto(RES_AWAY, 0.8)
	_check("核心掉在资源区、没人背：阶段 = 核心争夺",
		bool(_core.destroyed) and _core.carrier == null
		and _raid.phase == RaidDefs.PHASE_CORE,
		"destroyed=%s carrier=%s 阶段=%s" % [str(_core.destroyed),
			str(_core.carrier), _raid.phase_label()])
	# 走过去：核心 2.8 m 内自动背上（设计意图是"抢到就暴露"）
	await _goto(RES, 0.9)
	_check("走近自动背上核心", RustCore.carried_by(_player) and _core.carrier == _player,
		"carrier=%s" % str(_core.carrier))
	_check("阶段 = 护送核心", _raid.phase == RaidDefs.PHASE_ESCORT, _raid.phase_label())


# ---------------------------------------------------------------- ⑤b 易主

## 背着核心的人被打死 = 核心掉在原地，谁先到谁拿（S-40）。
## 顺带钉死一条容易被漏的：人死了会满血回出生点，核心**不能**跟着瞬移进安全区，
## 否则"死一次 = 白送一分"直接判胜。
func _phase_intercept() -> void:
	print("[s9-raid-smoke] --- ⑤b 核心易主（S-40） ---")
	var before := int(_raid.stats().get("intercepts", 0))
	var at := Vector2(_core.global_position.x, _core.global_position.z)
	# 这条断言验的是"人死回出生点、核心留在原地"，不是 30 s 倒地窗口。
	# 关掉倒地让 debug_suicide 直接走 final death，否则要等医疗倒计时。
	_player.downed_enabled = false
	_player.debug_suicide()
	await _sec(0.9)
	_check("携带者倒下：核心掉在他倒下的地方",
		_core.carrier == null and bool(_core.destroyed)
		and Vector2(_core.global_position.x, _core.global_position.z).distance_to(at) < 8.0,
		"核心 @ (%.0f, %.0f) ｜ 倒下处 (%.0f, %.0f)" % [_core.global_position.x,
			_core.global_position.z, at.x, at.y])
	_check("S-40 核心落地 = 一次易主（截胡 +1）",
		int(_raid.stats().get("intercepts", 0)) == before + 1,
		"%d → %d" % [before, int(_raid.stats().get("intercepts", 0))])
	# 复活点不一定是主安全区：BUG.1 后按阵营选最近可用 base，
	# 前线基地也算己方 base。所以这里验"人落在己方 base、核心不在任何安全区"。
	var lsvc := LogiServiceV2.of(get_tree())
	var rid := lsvc.nearest_respawn_site(_player.global_position,
		FactionDefs.faction_of(_player)) if lsvc != null else ""
	var rp := lsvc.respawn_position(rid) if lsvc != null and rid != "" else Vector3.INF
	var at_own_base := rp != Vector3.INF \
		and Vector2(_player.global_position.x, _player.global_position.z).distance_to(
			Vector2(rp.x, rp.z)) < 5.0
	_check("人死了回己方 base，核心没跟着瞬移进安全区",
		RaidZone.safe_owner_at(_core.global_position) == "" and at_own_base,
		"核心安全区=%s ｜ 复活 base=%s ｜ 人=(%.0f,%.0f)" % [
			"-" if RaidZone.safe_owner_at(_core.global_position) == ""
				else RaidZone.safe_owner_at(_core.global_position),
			rid, _player.global_position.x, _player.global_position.z])
	# 走回现场再背上：核心还在原地等人抢
	await _goto(at, 0.9)
	_check("回现场再背上（谁先到谁拿）", RustCore.carried_by(_player),
		"carrier=%s" % str(_core.carrier))
	# 背着核心回自己安全区 = 送达
	await _goto(SPAWN, 0.9)
	_check("S-03 背核心进自己安全区 = 判胜（winner = ally）",
		_raid.resolved and _raid.winner == FactionDefs.ALLY,
		"resolved=%s winner=%s" % [str(_raid.resolved), _raid.winner])


# ---------------------------------------------------------------- ⑥ 一局只判一次

func _phase_resolve_once() -> void:
	print("[s9-raid-smoke] --- ⑥ 结算唯一性（S-03 / S-38） ---")
	_check("第二次结算被闸门挡住（返回 false）",
		_raid.resolve(FactionDefs.ENEMY) == false,
		"调用后 winner=%s" % _raid.winner)
	_check("胜者没被改写", _raid.winner == FactionDefs.ALLY,
		"winner=%s ｜ stats.winner=%s" % [_raid.winner,
			str(_raid.stats().get("winner", ""))])
	# S-38 通用送达：换成正营钩子结论一致（一局只认一次）
	_check("S-38 通用送达：任一正营送达都走同一个 resolve()",
		_raid.force_deliver(FactionDefs.ENEMY) == false
		and _raid.winner == FactionDefs.ALLY, _raid.winner)


# ---------------------------------------------------------------- ⑦ 结算统计

func _phase_stats() -> void:
	print("[s9-raid-smoke] --- ⑦ 结算统计（S-05） ---")
	_raid.add_kill(3)
	_raid.add_loot_value(120.0)
	_raid.note_signal_delivered(2)
	var st := _raid.stats()
	_check("击杀 3 记进去了", int(st.get("kills", 0)) == 3, "kills=%d" % int(st.get("kills", 0)))
	_check("搜刮价值 120 记进去了",
		absf(float(st.get("loot_value", 0.0)) - 120.0) < 0.001,
		"%.0f" % float(st.get("loot_value", 0.0)))
	_check("信号源交付 2 记进去了",
		int(st.get("signals", 0)) == 2, "signals=%d" % int(st.get("signals", 0)))
	_check("存活时长在走（> 0）", float(st.get("alive_time", 0.0)) > 0.0,
		"%.1f s" % float(st.get("alive_time", 0.0)))
	_check("核心护送计时在走（背过人就该 > 0）",
		float(st.get("escort_time", 0.0)) > 0.0,
		"%.1f s / %.0f m" % [float(st.get("escort_time", 0.0)),
			float(st.get("escort_distance", 0.0))])
	_check("截胡次数有记（核心掉过一次）", int(st.get("intercepts", 0)) >= 1,
		"intercepts=%d" % int(st.get("intercepts", 0)))
	var lines := _raid.summary_lines(st)
	_check("结算面板七项齐全", lines.size() == 7, "%d 行：%s" % [
		lines.size(), " ｜ ".join(lines)])
	_check("七项都有 key（kills / loot_value / exp / alive_time / escort* / intercepts / signals）",
		st.has("kills") and st.has("loot_value") and st.has("exp")
		and st.has("alive_time") and st.has("escort_distance")
		and st.has("escort_time") and st.has("intercepts") and st.has("signals"),
		"exp=%.1f coins=%.0f" % [float(st.get("exp", 0.0)), float(st.get("coins", 0.0))])


# ---------------------------------------------------------------- ⑧ 复位 + 负局

func _phase_reset() -> void:
	print("[s9-raid-smoke] --- ⑧ 复位与负局（S-03） ---")
	# 先把核心收回装置、人也走出安全区：否则复位后当场又判一次胜，
	# 负局那条断言永远测不到
	_core.gm_repair()
	await _goto(CITY, 0.7)
	_raid.gm_reset()
	_check("复位：判胜闸门打开、胜者清空、阶段回到出生",
		not _raid.resolved and _raid.winner == ""
		and _raid.phase == RaidDefs.PHASE_BOOT,
		"resolved=%s winner='%s' 阶段=%s" % [str(_raid.resolved), _raid.winner,
			_raid.phase_label()])
	_check("复位把统计也清了", _raid.kills == 0 and _raid.loot_value == 0.0
		and _raid.signals_delivered == 0,
		"击杀 %d · 搜刮 %.0f · 信号 %d" % [_raid.kills, _raid.loot_value,
			_raid.signals_delivered])
	_check("没有敌方 AI 时用 GM 钩子验负局：敌人送达 = enemy 胜",
		_raid.gm_enemy_deliver() and _raid.winner == FactionDefs.ENEMY
		and _raid.resolved, _raid.winner)
	_check("负局之后同样只判一次", _raid.gm_ally_deliver() == false
		and _raid.winner == FactionDefs.ENEMY, _raid.winner)


# ---------------------------------------------------------------- 小工具

func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
