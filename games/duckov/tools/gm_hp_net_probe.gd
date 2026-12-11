extends Node3D
## BUG.48 常驻断言探针：GM 扣血 / 加血「命令 → 权威结算 → HUD」三段读数。
## 覆盖单机（OFFLINE）、三进程（1 专用服务器 + 2 纯客户端）、目标为自己 / 他人、
## 安全区与无敌（不经过 hurt 闸）、倒地 / 死亡边界、非权威拦截、注入自证。
## 由 tools/ci/gm_hp_net_probe.py 启动，不直接手跑。

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const GM_PANEL_SCRIPT := preload("res://games/duckov/scripts/gm_panel.gd")

var _main: Node = null
var _net: NetService = null
var _panel: GmPanel = null
var _case := "offline"
var _inject := false
var _checks := 0
var _fails := 0
var _hp_signals := 0
var _hurt_signals := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			_case = a.substr(7)
	_inject = OS.get_cmdline_user_args().has("--inject-local-only")
	_main = MAIN.instantiate()
	add_child(_main)
	var until := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
		_net = NetService.of(get_tree())
		if _net == null:
			continue
		if _case == "server":
			if _net.role == NetDefs.Role.SERVER and _net.get_node_or_null("ServerGm") != null:
				print("[gm-hp-net] server ready role=%d" % _net.role)
				# 服务器只负责接入，退出由 Python 编排在 client1 收尾后 terminate。
				# 窗口留足：并行 CI 抢资源时客户端用例可能跑过 60 s。
				await get_tree().create_timer(180.0).timeout
				_finish()
				return
			continue
		_panel = _main.get_node_or_null("GM/Panel") as GmPanel
		if _panel == null:
			continue
		if _net.local_player() != null or _panel._player != null:
			break
	if _net == null or _panel == null:
		_note("主场景 / GM 面板就绪", false, "net=%s panel=%s" % [str(_net), str(_panel)])
		_finish()
		return
	# 面板可见时 _status 每 0.2 s 刷新一次，是用户真正看到的 HUD 读数。
	_panel.visible = true
	var attrs := _panel._attr()
	if attrs != null and not attrs.health_changed.is_connected(_on_hp_changed):
		attrs.health_changed.connect(_on_hp_changed)
	if attrs != null and attrs.health != null \
			and not attrs.health.hurt_taken.is_connected(_on_hurt):
		attrs.health.hurt_taken.connect(_on_hurt)
	match _case:
		"offline": await _run_offline()
		"client1": await _run_client1()
		"client2": await _run_client2()
		_: _note("用例名", false, _case)
	_finish()


func _on_hp_changed(_a: float, _b: float) -> void:
	_hp_signals += 1


func _on_hurt(_info: DamageInfo) -> void:
	_hurt_signals += 1


# ---------------------------------------------------------------- 单机边界


func _run_offline() -> void:
	var p := _panel._player
	var a := _panel._attr()
	var h := a.health
	_note("OFFLINE 属于权威侧", bool(NetDefs.simulates(_net.role)),
		"role=%d" % _net.role)
	var base := float(h.current_health)
	var zone := str(RaidZone.safe_owner_at(p.global_position))
	print("[gm-hp-net] phase=environment zone=%s pos=%s hp=%.1f max=%.1f" % [
		zone, str(p.global_position), base, float(h.max_health())])

	_log_phase("command", "damage", -20.0, base, _hp(), "case=offline")
	var r1 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, -20.0, "probe", 0,
		Engine.get_process_frames())
	_note("单机扣血 20 精确生效（不吃护甲 / 元素）",
		bool(r1.get("ok", false)) and is_equal_approx(float(r1.get("after", 0.0)), base - 20.0),
		"%.1f -> %.1f applied=%.1f" % [base, float(r1.get("after", 0.0)),
			float(r1.get("applied", 0.0))])
	_log_phase("hud", "damage", -20.0, base, _hp(), "case=offline")

	var r2 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, 20.0, "probe", 0,
		Engine.get_process_frames())
	_note("单机加血 20 精确生效并回到原值",
		bool(r2.get("ok", false)) and is_equal_approx(_hp(), base),
		"%.1f -> %.1f" % [base - 20.0, _hp()])
	_note("health_changed 已触发（HUD 订阅有效）", _hp_signals >= 2,
		"signals=%d" % _hp_signals)
	_note("GM 结算不经过 hurt()（安全区 / 阵营 / 无敌闸全部绕开）",
		_hurt_signals == 0, "hurt_taken=%d zone=%s" % [_hurt_signals, zone])

	var r3 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, 9999.0, "probe", 0,
		Engine.get_process_frames())
	_note("满血加血被 clamp，不溢出上限",
		bool(r3.get("ok", false)) and _hp() <= float(h.max_health()) + 0.01,
		"hp=%.1f max=%.1f" % [_hp(), float(h.max_health())])

	h.invincible = true
	var r4 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, -20.0, "probe", 0,
		Engine.get_process_frames())
	_note("GM 无敌开启时调试扣血仍生效",
		bool(r4.get("ok", false)) and is_equal_approx(_hp(), float(h.max_health()) - 20.0),
		"hp=%.1f invincible=%s" % [_hp(), str(h.invincible)])
	h.invincible = false

	# 倒地边界：扣血拒绝，加血退出倒地窗口并回血。
	h.set_downed(true)
	var r5 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, -20.0, "probe", 0,
		Engine.get_process_frames())
	_note("倒地期间扣血被明确拒绝", not bool(r5.get("ok", false))
		and str(r5.get("reason", "")) == "downed", str(r5.get("reason", "")))
	var r6 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, 20.0, "probe", 0,
		Engine.get_process_frames())
	_note("倒地期间加血退出窗口并回血", bool(r6.get("ok", false))
		and not h.downed and _hp() > 0.0, "hp=%.1f downed=%s" % [_hp(), str(h.downed)])

	# 死亡边界：玩家医疗系统会把 is_dead 转成倒地窗口（downed），两种都算落地。
	var r7 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, -9999.0, "probe", 0,
		Engine.get_process_frames())
	_note("致死扣血落地为死亡 / 倒地态", bool(r7.get("ok", false))
		and is_equal_approx(_hp(), 0.0) and (h.is_dead or h.downed),
		"hp=%.1f is_dead=%s downed=%s" % [_hp(), str(h.is_dead), str(h.downed)])
	var was_dead := h.is_dead
	var r8 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, 20.0, "probe", 0,
		Engine.get_process_frames())
	_note("死亡态拒绝加血 / 倒地态加血可拉起",
		(was_dead and not bool(r8.get("ok", false))
			and str(r8.get("reason", "")) == "dead")
		or (not was_dead and bool(r8.get("ok", false))
			and not h.downed and _hp() > 0.0),
		"was_dead=%s ok=%s reason=%s hp=%.1f" % [str(was_dead),
			str(r8.get("ok", false)), str(r8.get("reason", "")), _hp()])

	# C4 / 非权威拦截：把角色临时切成 CLIENT，同一入口必须原样拒绝。
	var saved_role := _net.role
	_net.role = NetDefs.Role.CLIENT
	var r9 := GM_PANEL_SCRIPT.apply_gm_hp_delta(p, -20.0, "probe", 0,
		Engine.get_process_frames())
	_note("非权威侧调用被拦下（客户端不许直写血）",
		not bool(r9.get("ok", false))
		and str(r9.get("reason", "")) == "not_authoritative",
		str(r9.get("reason", "")))
	_net.role = saved_role


# ---------------------------------------------------------------- 联机主用例


func _run_client1() -> void:
	var a := _panel._attr()
	# 面板的授权探针在 setup 时就会向服务器发一次只读请求；等它回来再判白名单，
	# 不要拿"首次 GM 请求之后才刷新"的状态文案在请求之前断言。
	await _wait_until(func() -> bool: return _panel._give_authorized, 8000)
	_note("服务器确认 GM 白名单", _panel._give_authorized,
		"authorized=%s status=%s" % [str(_panel._give_authorized),
		"" if _panel._gm_status == null else _panel._gm_status.text])
	var base := _hp()

	# 注入自证：人为注回「只改客户端本地镜像」的旧实现，断言必须 FAIL。
	if _inject:
		_log_phase("command", "heal", 20.0, base, _hp(), "inject=local_only")
		a.heal(20.0)
		var immediate := _hp()
		await _wait_wall(2000)
		_log_phase("hud", "heal", 20.0, base, _hp(), "inject=local_only")
		_note("注入自证：只改本地镜像不得被判为修复成功（预期 FAIL）",
			is_equal_approx(_hp(), base + 20.0),
			"before=%.1f immediate=%.1f after=%.1f（权威快照已回退）" % [
				base, immediate, _hp()])
		return

	# 1) 扣血：命令发出后客户端不本地预测，血量只由权威快照送达。
	_log_phase("command", "damage", -20.0, base, _hp(), "case=client1")
	_panel._gm_hp(-20.0)
	var immediate := _hp()
	_note("客户端不本地预测血量", is_equal_approx(immediate, base),
		"%.1f -> %.1f" % [base, immediate])
	await _wait_until(func() -> bool: return is_equal_approx(_hp(), base - 20.0), 6000)
	_note("扣血 20 由权威状态包送达", is_equal_approx(_hp(), base - 20.0),
		"%.1f -> %.1f" % [base, _hp()])
	await _wait_until(func() -> bool: return is_equal_approx(_status_hp(), base - 20.0), 3000)
	_note("GM 面板 HUD 读数与权威血量一致", is_equal_approx(_status_hp(), base - 20.0),
		"status_hp=%.1f hp=%.1f" % [_status_hp(), _hp()])
	_log_phase("hud", "damage", -20.0, base, _hp(),
		"status_hp=%.1f signals=%d" % [_status_hp(), _hp_signals])

	# 2) 加血：不本地写，等权威快照。
	_log_phase("command", "heal", 20.0, _hp(), _hp(), "case=client1")
	_panel._gm_hp(20.0)
	await _wait_until(func() -> bool: return is_equal_approx(_hp(), base), 6000)
	_note("加血 20 由权威状态包送达并回到原值", is_equal_approx(_hp(), base),
		"%.1f" % _hp())
	_log_phase("hud", "heal", 20.0, base - 20.0, _hp(), "case=client1")

	# 3) 稳定性：≥60 个 30 Hz 状态包之后不允许被晚到快照回退。
	await _wait_wall(2200)
	_note("60+ 个权威状态包后血量不被回退", is_equal_approx(_hp(), base),
		"hp=%.1f expect=%.1f signals=%d" % [_hp(), base, _hp_signals])

	# 4) 目标为他人：target_id 由服务器在 _avatars 上解析。
	var roster := await _request("gm.roster", {})
	var other := -1
	var self_id := int(_net.local_player().net_id)
	for raw in (roster.get("res", {}).get("players", []) as Array):
		var row := raw as Dictionary
		var rid := int(row.get("id", 0))
		if rid > 0 and rid != self_id:
			other = rid
			break
	_note("服务器 roster 找到第二个玩家替身", other > 0,
		"self=%d other=%d" % [self_id, other])
	if other > 0:
		var to_other := await _request("self.hp",
			{"delta": -20.0, "target_id": other})
		_note("目标为他人的扣血由服务器解析执行", bool(to_other.get("ok", false))
			and int(to_other.get("res", {}).get("net_id", 0)) == other,
			"ok=%s reason=%s hp=%.1f->%.1f frame=%d" % [
				str(to_other.get("ok", false)), str(to_other.get("reason", "")),
				float(to_other.get("res", {}).get("before", 0.0)),
				float(to_other.get("res", {}).get("after", 0.0)),
				int(to_other.get("res", {}).get("server_frame", 0))])
		print("[gm-hp-net] phase=authority target=%d hp=%.1f->%.1f frame=%d" % [
			other, float(to_other.get("res", {}).get("before", 0.0)),
			float(to_other.get("res", {}).get("after", 0.0)),
			int(to_other.get("res", {}).get("server_frame", 0))])
	await _wait_wall(1200)

	# 5) G-17 / G-18 不回归：自定义物品发放仍走权威侧。
	var give := await _request("gm.give_item",
		{"item_id": "ammo_ar_2", "amount": 2, "target_id": 0})
	_note("GM 自定义物品发放不回归（G-18）", bool(give.get("ok", false)),
		"ok=%s reason=%s given=%s" % [str(give.get("ok", false)),
			str(give.get("reason", "")),
			str(give.get("res", {}).get("given", 0))])


func _run_client2() -> void:
	var id := int(_net.local_player().net_id)
	print("[gm-hp-net] client2 net_id=%d hp=%.1f" % [id, _hp()])
	while true:
		await get_tree().create_timer(0.2).timeout
		print("[gm-hp-net] observe id=%d hp=%.1f frame=%d" % [
			id, _hp(), Engine.get_process_frames()])


# ---------------------------------------------------------------- 工具


func _request(op: String, args: Dictionary) -> Dictionary:
	var box := {"done": false, "ok": false, "reason": "", "res": {}}
	var cb := func(_seq: int, ok: bool, reason: String, res: Dictionary) -> void:
		box["done"] = true
		box["ok"] = ok
		box["reason"] = reason
		box["res"] = res
	_net.gm_result.connect(cb)
	_net.request_gm(op, args)
	await _wait_until(func() -> bool: return bool(box["done"]), 10000)
	if _net.gm_result.is_connected(cb):
		_net.gm_result.disconnect(cb)
	# ServerGm 有 4 次 / 秒频率闸，用例之间留一点间隔。
	await _wait_wall(320)
	return {"ok": bool(box["ok"]), "reason": str(box["reason"]),
		"res": box["res"] as Dictionary}


func _hp() -> float:
	return float(_panel._attr().health.current_health)


## GM 面板状态行首形如「HP 180 / 200」，是玩家可见的 HUD 读数。
func _status_hp() -> float:
	if _panel._status == null:
		return -1.0
	var line := _panel._status.text.split("\n")[0] as String
	var parts := line.split(" ")
	if parts.size() >= 2 and parts[0] == "HP":
		return float(parts[1])
	return -1.0


func _log_phase(phase: String, kind: String, delta: float,
		before: float, after: float, extra := "") -> void:
	print("[gm-hp-net] phase=%s kind=%s delta=%.1f hp=%.1f->%.1f frame=%d signals=%d %s" % [
		phase, kind, delta, before, after, Engine.get_process_frames(),
		_hp_signals, extra])


func _wait_until(cond: Callable, max_ms: int) -> void:
	var until := Time.get_ticks_msec() + max_ms
	while Time.get_ticks_msec() < until:
		if bool(cond.call()):
			return
		await get_tree().process_frame


func _wait_wall(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _note(desc: String, ok: bool, detail := "") -> bool:
	_checks += 1
	if not ok:
		_fails += 1
	print("[gm-hp-net] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
	return ok


func _finish() -> void:
	print("[gm-hp-net] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
