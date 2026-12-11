extends Node3D
## SYS.1c 信号源（S-44 / S-45 + S-02 交付规则）真机烟雾测试。
##
## 跑**真实主场景**：真玩家、真背包、真 SignalService、真商人 / 回收口实体，
## 按 E 走的是 `player._try_logi()` 这条产品路径（`s9_faction_smoke` 同体例）。
##
## 要回答的四件事：
##   S-44 珍贵物资刷新即全图广播，走过去按 E 能拿走
##   S-45 机密文件搜出才亮：第一次按 E 是"搜"，第二次才是"拿"
##   S-02 踏进安全区边界**只终止广播**：不发奖、不卸货、东西还在身上
##   交付  必须在商人 / 回收口按 E 才结算成战地分 + 经验（LogiScore）
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_signal_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")

## 野外：珍贵物资 / 机密文件刷这儿（macro = wild，离两边安全区都远）
const WILD_A := Vector2(150.0, -150.0)
const WILD_B := Vector2(172.0, -150.0)
const WILD_C := Vector2(150.0, -172.0)
## ally 安全区（出生点，也是"踏边界"这一下的落点）
const SPAWN := Vector2(220.0, -620.0)
## 安全区商人（logi_sites_s9.tres → traders）
const TRADER_SAFE := Vector2(222.0, -592.0)
## 前线回收口
const RECYCLER := Vector2(445.0, -505.0)
const RECYCLER_NEIGHBOR := Vector2(470.0, -505.0)

var _asserts := 0
var _fails := 0
var _player: Player = null
var _sig: SignalService = null
var _raid: RaidService = null
var _score: LogiScore = null
var _logi: LogiService = null


func _ready() -> void:
	# S9 的交付口 / 账本 asserts 都走 v1 链：主场景加载前声明档位，
	# 与 s8_logi_smoke 同体例，避免进程默认切到 v2 后整组 v1 站点被隐藏。
	LogiVersionState.set_v2(false)
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _sec(3.0)
	LogiVersionState.apply_visibility(get_tree())
	if not _gather():
		get_tree().quit(1)
		return
	await _phase_valuable()
	await _phase_secret()
	await _phase_safe_boundary()
	await _phase_deliver_trader()
	await _phase_deliver_recycler()
	await _phase_intercept()
	print("[s9-signal-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	var tree := get_tree()
	_player = tree.get_first_node_in_group("player") as Player
	_sig = SignalService.of(tree)
	_raid = RaidService.of(tree)
	_score = LogiScore.of(tree)
	_logi = LogiService.of(tree)
	print("[s9-signal-smoke] 捞到：玩家=%s 信号服务=%s RaidService=%s LogiScore=%s LogiService=%s"
		% [str(_player != null), str(_sig != null), str(_raid != null),
			str(_score != null), str(_logi != null)])
	if _player == null or _sig == null or _score == null:
		print("[s9-signal-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	# 定时刷新会往场里插源，测"我摆的这一份"时得先关掉
	_sig.auto_spawn = false
	return true


# ---------------------------------------------------------------- ① S-44 珍贵物资

func _phase_valuable() -> void:
	print("[s9-signal-smoke] --- ① S-44 珍贵物资：刷新即全图广播 ---")
	var a := _sig.spawn(SignalService.KIND_VALUABLE, WILD_A)
	await _sec(0.3)
	_check("刷出来就亮着（珍贵物资 = 高回报高风险）", bool(a.get("lit")),
		"lit=%s ｜ %s" % [str(a.get("lit")), a.call("label")])
	_check("在三组里：signal_source / map_marker / global_marker（谁都看得见）",
		a.is_in_group("signal_source") and a.is_in_group("map_marker")
		and a.is_in_group("global_marker"),
		"src=%s map=%s global=%s" % [str(a.is_in_group("signal_source")),
			str(a.is_in_group("map_marker")), str(a.is_in_group("global_marker"))])
	_check("服务里登记上了，且算在【正在广播】里", _sig.sources().has(a)
		and _sig.lit_sources().has(a), "登记=%s 广播=%d 份" % [
			str(_sig.sources().has(a)), _sig.lit_sources().size()])
	await _goto(WILD_A, 0.8)
	_check("走过去够得着（reach %.1f m）" % float(SignalSource.REACH),
		bool(a.call("can_interact", _player)),
		"人→源 %.2f m" % _flat(a.global_position))
	var r := a.call("interact", _player) as Dictionary
	_check("已亮的源按 E = 直接拿走（did=take）", str(r.get("did", "")) == "take"
		and int(r.get("count", 0)) >= 1, "did=%s count=%d" % [
			str(r.get("did", "")), int(r.get("count", 0))])
	_check("进了背包（carried_count 认得到）", _sig.carried_count(_player) >= 1,
		"身上 %d 份 ｜ %s" % [_sig.carried_count(_player),
			" ".join(_sig.carried_kinds(_player))])
	_check("carried_kinds 里认得出是珍贵物资",
		_sig.carried_kinds(_player).has(SignalService.KIND_VALUABLE),
		" ".join(_sig.carried_kinds(_player)))
	_check("拿在手上仍然广播（carrier = 玩家）", a.get("carrier") == _player
		and bool(a.get("lit")), "carrier=%s lit=%s" % [
			str(a.get("carrier") == _player), str(a.get("lit"))])
	var before: Vector3 = (a as Node3D).global_position
	await _goto(WILD_B, 0.6)
	_check("人走到哪儿源跟到哪儿（广播跟着人走，别人能来截）",
		a.global_position.distance_to(_player.global_position) < 2.0,
		"源→人 %.2f m（原来在 %.0f,%.0f）" % [
			a.global_position.distance_to(_player.global_position),
			before.x, before.z])


# ---------------------------------------------------------------- ② S-45 机密文件

func _phase_secret() -> void:
	print("[s9-signal-smoke] --- ② S-45 机密文件：搜出才亮 ---")
	var b := _sig.spawn(SignalService.KIND_SECRET, WILD_C, false)
	await _sec(0.3)
	_check("机密文件刷出来**不**亮（低风险通道，先藏在暗处）",
		not bool(b.get("lit")), "lit=%s ｜ %s" % [str(b.get("lit")), b.call("label")])
	_check("没亮的源不进【正在广播】（地图上先看不见）",
		not _sig.lit_sources().has(b), "广播中 %d 份" % _sig.lit_sources().size())
	await _goto(WILD_C, 0.8)
	var prompt := str(b.call("prompt"))
	_check("没亮时提示【搜查】而不是【拾取】", prompt.contains("搜查"), prompt)
	var carried_before := _sig.carried_count(_player)
	var r1 := b.call("interact", _player) as Dictionary
	_check("第一次按 E = 搜出（did=search），东西还没到手",
		str(r1.get("did", "")) == "search"
		and _sig.carried_count(_player) == carried_before,
		"did=%s ｜ 身上 %d 份" % [str(r1.get("did", "")), _sig.carried_count(_player)])
	_check("搜出来之后才亮（从这一刻起全图广播，有被截胡的风险）",
		bool(b.get("lit")) and _sig.lit_sources().has(b),
		"lit=%s ｜ %s" % [str(b.get("lit")), b.call("label")])
	var r2 := b.call("interact", _player) as Dictionary
	_check("第二次按 E = 拿走（did=take）", str(r2.get("did", "")) == "take",
		"did=%s count=%d" % [str(r2.get("did", "")), int(r2.get("count", 0))])
	_check("两种源都带在身上（carried_kinds 各一份）",
		_sig.carried_kinds(_player).has(SignalService.KIND_SECRET)
		and _sig.carried_kinds(_player).has(SignalService.KIND_VALUABLE),
		"%s ｜ 合计 %d 份" % [" ".join(_sig.carried_kinds(_player)),
			_sig.carried_count(_player)])


# ---------------------------------------------------------------- ③ S-02 踏边界只终止广播

func _phase_safe_boundary() -> void:
	print("[s9-signal-smoke] --- ③ S-02 踏入安全区：只终止广播，不发奖 ---")
	var coins_before := _score.coins
	var drive_before := _score.drive_exp
	var eng_before := _score.eng_exp
	var carried_before := _sig.carried_count(_player)
	var raid_signals_before := int(_raid.stats().get("signals", 0)) if _raid != null else 0
	var lit_before := _sig.lit_sources().size()
	await _goto(SPAWN, 0.8)
	_check("人确实踏进了 ally 安全区",
		RaidZone.safe_owner_at(_player.global_position) == FactionDefs.ALLY,
		"owner=%s" % RaidZone.safe_owner_at(_player.global_position))
	# 真实路径：RaidService 扫到"人进了安全区"自己调 terminate_carried（S-02）
	await _sec(1.0)
	_check("踏入边界自动掐掉广播（RaidService 扫到就断，带几份断几份）",
		_sig.lit_sources().size() == lit_before - carried_before and carried_before >= 2,
		"广播 %d → %d 份（身上 %d 份）" % [
			lit_before, _sig.lit_sources().size(), carried_before])
	var again := _sig.terminate_carried(_player)
	_check("断过之后再调一次不会重复结算（幂等）", again == 0, "第二次返回 %d" % again)
	_check("**不发战地分**（踏圈 ≠ 送到家）",
		absf(_score.coins - coins_before) < 0.001,
		"战地分 %.1f → %.1f" % [coins_before, _score.coins])
	_check("**不发经验**", absf(_score.drive_exp - drive_before) < 0.001
		and absf(_score.eng_exp - eng_before) < 0.001,
		"驾驶 %.1f→%.1f ｜ 工程 %.1f→%.1f" % [drive_before, _score.drive_exp,
			eng_before, _score.eng_exp])
	_check("**不自动卸货**：东西还在背包里", _sig.carried_count(_player) == carried_before,
		"身上 %d 份" % _sig.carried_count(_player))
	_check("结算面板也不认（signals 没涨）",
		_raid == null or int(_raid.stats().get("signals", 0)) == raid_signals_before,
		"%d → %d" % [raid_signals_before,
			0 if _raid == null else int(_raid.stats().get("signals", 0))])
	_check("地图上不再画它（断了广播的源不在 lit_sources 里）",
		_sig.lit_sources().is_empty(), "场上还在广播 %d 份" % _sig.lit_sources().size())
	_check("没交付过的源不记进 delivered_count", _sig.delivered_count == 0,
		"delivered=%d" % _sig.delivered_count)


# ---------------------------------------------------------------- ④ 商人交付

func _phase_deliver_trader() -> void:
	print("[s9-signal-smoke] --- ④ 商人处按 E 交付（S-02 出口） ---")
	var trader := _trader("trader_safe")
	if trader == null:
		_check("安全区里摆着商人（trader_safe）", false, "没摆出来")
		return
	_check("安全区商人：safe=true · 不打折（pay_mult=1.0）",
		bool(trader.safe) and absf(float(trader.pay_mult) - 1.0) < 0.001,
		"safe=%s pay_mult=%.2f" % [str(trader.safe), float(trader.pay_mult)])
	await _goto(TRADER_SAFE, 0.8)
	var d := _player.global_position.distance_to(trader.global_position)
	_check("走到柜台前够得着（reach %.1f m）" % float(trader.call("reach")),
		d <= float(trader.call("reach")) + 0.001, "人→商人 %.2f m" % d)
	var nv := _pack_count(SignalService.KIND_VALUABLE)
	var ns := _pack_count(SignalService.KIND_SECRET)
	_check("交付前身上两种源都在", nv >= 1 and ns >= 1,
		"珍贵 %d 份 · 机密 %d 份" % [nv, ns])
	var coins_before := _score.coins
	var drive_before := _score.drive_exp
	var eng_before := _score.eng_exp
	var raid_before := 0 if _raid == null else int(_raid.stats().get("signals", 0))
	var deliv_before := _sig.delivered_count
	var ok := bool(_player.call("_try_logi"))
	await _sec(0.4)
	var want_coins := nv * _sig.coin_valuable + ns * _sig.coin_secret
	var n := nv + ns
	_check("按 E 走通了交付这条路径（_try_logi 认到商人）", ok, "")
	_check("战地分到账：珍贵 %.0f × %d + 机密 %.0f × %d = %.0f" % [
			_sig.coin_valuable, nv, _sig.coin_secret, ns, want_coins],
		absf((_score.coins - coins_before) - want_coins) < 0.5,
		"%.1f → %.1f（+%.1f）" % [coins_before, _score.coins, _score.coins - coins_before])
	_check("驾驶经验 +%.1f/份（合计 +%.1f）" % [_sig.drive_exp_each,
			_sig.drive_exp_each * n],
		absf((_score.drive_exp - drive_before) - _sig.drive_exp_each * n) < 0.01,
		"%.1f → %.1f" % [drive_before, _score.drive_exp])
	_check("工程经验 +%.1f/份（合计 +%.1f）" % [_sig.eng_exp_each,
			_sig.eng_exp_each * n],
		absf((_score.eng_exp - eng_before) - _sig.eng_exp_each * n) < 0.01,
		"%.1f → %.1f" % [eng_before, _score.eng_exp])
	_check("交付完身上清空（carried_count 归零）", _sig.carried_count(_player) == 0,
		"剩 %d 份" % _sig.carried_count(_player))
	_check("服务记了账：delivered_count +%d · 战地分 +%.0f" % [n, want_coins],
		_sig.delivered_count == deliv_before + n
		and absf(_sig.delivered_coins - want_coins) < 0.5,
		"count=%d coins=%.0f" % [_sig.delivered_count, _sig.delivered_coins])
	_check("结算面板收得到（signals +%d）" % n,
		_raid == null or int(_raid.stats().get("signals", 0)) == raid_before + n,
		"%d → %d" % [raid_before,
			0 if _raid == null else int(_raid.stats().get("signals", 0))])
	_check("交付过的源从场上收掉了（不再广播）",
		_sig.lit_sources().is_empty(), "场上还剩 %d 份在广播"
			% _sig.lit_sources().size())
	if _raid != null:
		var st := _raid.stats()
		_check("结算七行里写得出【信号源交付】",
			_raid.summary_lines(st).any(func(s: String) -> bool:
				return s.contains("信号源交付")),
			" ".join(_raid.summary_lines(st)))
	_check("商人**不进后勤账本**（不给【直接卖锈料】的捷径）",
		_logi == null or (not _logi.has_site("trader_safe")
			and not _logi.has_site("recycler_front")),
		"trader_safe=%s recycler_front=%s" % [
			str("n/a" if _logi == null else _logi.has_site("trader_safe")),
			str("n/a" if _logi == null else _logi.has_site("recycler_front"))])


# ---------------------------------------------------------------- ⑤ 前线回收口

func _phase_deliver_recycler() -> void:
	print("[s9-signal-smoke] --- ⑤ 前线回收口也能交（S-46 结算口） ---")
	var rec := _trader("recycler_front")
	if rec == null:
		_check("前线摆着回收口（recycler_front）", false, "没摆出来")
		return
	_check("回收口是**前线**口子（safe=false）", not bool(rec.safe),
		"safe=%s pay_mult=%.2f" % [str(rec.safe), float(rec.pay_mult)])
	_check("前线交付打折（回安全区路远但给全价，就地交省路但少拿）",
		float(rec.pay_mult) < 1.0, "pay_mult=%.2f" % float(rec.pay_mult))
	var c := _sig.spawn(SignalService.KIND_VALUABLE, RECYCLER_NEIGHBOR)
	await _sec(0.3)
	await _goto(RECYCLER_NEIGHBOR, 0.8)
	var r := c.call("interact", _player) as Dictionary
	_check("前线野外也能搜到、拿走珍贵物资", str(r.get("did", "")) == "take",
		"did=%s" % str(r.get("did", "")))
	var coins_before := _score.coins
	var want := _sig.coin_valuable * float(rec.pay_mult)
	await _goto(RECYCLER, 0.8)
	var d := _player.global_position.distance_to(rec.global_position)
	_check("走到回收口跟前够得着", d <= float(rec.call("reach")) + 0.001,
		"人→回收口 %.2f m" % d)
	var ok := bool(_player.call("_try_logi"))
	await _sec(0.4)
	_check("回收口按 E 也结算（不用跑回安全区）", ok
		and absf((_score.coins - coins_before) - want) < 0.5,
		"战地分 +%.1f（预期 %.1f）" % [_score.coins - coins_before, want])
	_check("交付后身上清空", _sig.carried_count(_player) == 0,
		"剩 %d 份" % _sig.carried_count(_player))


# ---------------------------------------------------------------- ⑥ 携带中被截胡

func _phase_intercept() -> void:
	print("[s9-signal-smoke] --- ⑥ 携带者出事：源掉回场上重新广播 ---")
	var s := _sig.spawn(SignalService.KIND_VALUABLE, WILD_A)
	await _sec(0.3)
	await _goto(WILD_A, 0.8)
	var r := s.call("interact", _player) as Dictionary
	_check("先拿在手上", str(r.get("did", "")) == "take" and s.get("carrier") == _player,
		"did=%s" % str(r.get("did", "")))
	s.call("drop")
	await _sec(0.2)
	_check("掉回场上：不再挂在任何人名下", s.get("carrier") == null,
		"carrier=%s" % str(s.get("carrier")))
	_check("掉回场上：重新广播（别人能看见、能来抢）",
		bool(s.get("lit")) and _sig.lit_sources().has(s),
		"lit=%s ｜ 广播中 %d 份" % [str(s.get("lit")), _sig.lit_sources().size()])
	_check("掉的那份不是【已交付】（还能再被捡一次）", not bool(s.get("done")),
		"done=%s ｜ %s" % [str(s.get("done")), s.call("label")])


# ---------------------------------------------------------------- 小工具

func _trader(site_id: String) -> LogiTrader:
	for n in get_tree().get_nodes_in_group("logi_site"):
		var t := n as LogiTrader
		if t != null and t.site_id == site_id:
			return t
	return null


## 背包里某一种信号源有几份（走产品那条 Inventory → ItemStack 的读法）
func _pack_count(kind: String) -> int:
	var inv := LogiItems.pack_of(_player)
	var d := SignalService.data_for(kind)
	if inv == null or d == null:
		return 0
	var n := 0
	for c in inv.cells:
		var st := c as ItemStack
		if st == null or st.is_empty() or st.data == null or st.data.id != d.id:
			continue
		n += st.count
	return n


## 人 → 某点的水平距离（源 / 商人的够得着判定都是只看 xz 的）
func _flat(at: Vector3) -> float:
	return Vector2(_player.global_position.x - at.x,
		_player.global_position.z - at.z).length()


func _goto(p: Vector2, settle := 0.6) -> void:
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
