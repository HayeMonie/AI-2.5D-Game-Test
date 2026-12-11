extends Node3D
## BUG.24R ｜ 1 个专用服务器 + 用药客户端 + 旁观客户端：三进程药品权威结算对拍。
##
## 服务端读 HealthComponent 真值、权威背包与请求序号；用药端读 HUD 血量来源、
## notice、背包镜像；旁观端只读权威状态包。任何「notice 有 +N 而服务器血量没动」
## 都必须判 FAIL。另有一条注回旧缺陷的有效性自证：假回执 +12 / 真回血 0 必须红。

## 共享 CI 机器上常有多 agent 同时跑重场景，栅栏窗口放宽以抗负载；
## 正常情况下条件一满足就返回，不增加耗时。
const WAIT_PEER := 90.0
const WAIT_RESULT := 45.0
const HP_MAX := 100.0
const BANDAGE_HEAL := 12.0

var _net: NetService = null
var _asserts := 0
var _fails := 0
var _tag := "?"
var _is_user := false
var _is_observer := false
var _notices: Array[String] = []
var _receipts: Array[Dictionary] = []
var _server_settled := {}
var _server_hp_before := 0.0
var _server_pack_before := 0
var _request_seen: Array[int] = []
var _duplicate_rejects := 0
var _probe_events: Array[Dictionary] = []
var _probe_active := false
var _server_settlement_count := 0


func _ready() -> void:
	_is_user = _has_arg("--bug24r-user")
	_is_observer = _has_arg("--bug24r-observer")
	_tag = "user" if _is_user else ("observer" if _is_observer else "server")
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_floor()
	_net = NetService.new()
	_net.name = "NetService"
	add_child(_net)
	_net.boot(self, Vector3(0.0, 1.0, 0.0), null)
	await get_tree().process_frame
	if _net.role == NetDefs.Role.SERVER:
		await _run_server()
	elif _net.role == NetDefs.Role.CLIENT:
		await _run_client()
	else:
		_check("联机角色正确", false, NetDefs.Role.keys()[_net.role])
	_check("有牙：旧假回执 +12 / 服务器零回血必须判 FAIL",
		not _acceptance_ok({"notice": "使用 止血绷带：生命 +12", "healed": 0.0}, 0.0))
	print("[bug24r] %s 断言=%d 失败=%d" % [_tag, _asserts, _fails])
	_mark_done()
	get_tree().quit(0 if _fails == 0 else 1)


func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20.0, 0.5, 20.0)
	shape.shape = box
	shape.position.y = -0.25
	body.add_child(shape)
	add_child(body)


func _run_server() -> void:
	var pair := await _wait_pair()
	if pair.is_empty():
		return
	var user := pair[0] as Player
	var observer := pair[1] as Player
	user.global_position = Vector3(0.0, 1.0, 0.0)
	observer.global_position = Vector3(3.0, 1.0, 0.0)
	FactionDefs.assign(user, NetDefs.TEAM_BLUE)
	FactionDefs.assign(observer, NetDefs.TEAM_BLUE)
	_net._teams[user.net_id] = NetDefs.TEAM_BLUE
	_net._teams[observer.net_id] = NetDefs.TEAM_BLUE
	await _sec(0.6)
	var inv := user.get_inventory()
	var bandage := ItemRegistry.item_by_id("med_bandage")
	_check("权威 PROXY 有开局药品与快捷栏绑定",
		inv.backpack.count_of(bandage) >= 3 and inv.quick_stack(0) != null \
			and inv.quick_stack(0).data.id == "med_bandage",
		"pack=%d quick=%s" % [inv.backpack.count_of(bandage),
			"" if inv.quick_stack(0) == null else inv.quick_stack(0).data.id])
	_write_marker("server_ready")
	await _wait_file("user_damage_done", WAIT_PEER)
	# 纯客户端的本地 Health 会被权威 30 Hz 状态包覆盖；测试要在权威 PROXY
	# 上真实扣血，才能复现玩家受伤后用药。这里同时让客户端镜像落到相同血量。
	user.get_attributes().health.set_health(
		user.get_attributes().health.max_health() - 35.0)
	_server_hp_before = user.health_ratio()
	_server_pack_before = inv.backpack.count_of(bandage)
	print("[bug24r] phase=before server_hp=%.3f pack=%d" % [
		_server_hp_before, _server_pack_before])
	_write_marker("server_before")
	# 服务端直接读 NetService 的意图 / 结算探针，不需要把 print 文本反解析。
	_probe_active = true
	_install_probe.call_deferred(0)
	await _wait_until(_settled.bind("med_bandage"), WAIT_PEER)
	var effects := _server_settled.get("med_bandage", {}) as Dictionary
	var after := user.health_ratio()
	var delta := (after - _server_hp_before) * user.get_attributes().health.max_health()
	var healed := float(effects.get("healed", 0.0))
	var notice := str(effects.get("notice", ""))
	_check("服务器收到用药意图并落一次真实结算",
		_request_seen.size() >= 2 and _server_settled.has("med_bandage"),
		"requests=%d settled=%d" % [_request_seen.size(), _server_settled.size()])
	_check("服务器 HealthComponent 真实回血 12 且飘字同源",
		is_equal_approx(delta, BANDAGE_HEAL) and is_equal_approx(healed, BANDAGE_HEAL) \
			and notice.contains("生命 +12") and _acceptance_ok(effects, delta),
		"hp=%.3f→%.3f delta=%.1f healed=%.1f notice=%s" % [
			_server_hp_before, after, delta, healed, notice])
	_check("服务器药品只扣一次",
		_server_pack_before - inv.backpack.count_of(bandage) == 1,
		"pack=%d→%d" % [_server_pack_before, inv.backpack.count_of(bandage)])
	_check("并发重复请求只产生一份结算",
		_server_settlement_count == 1 and _duplicate_rejects >= 1,
		"settled=%d duplicate_rejects=%d" % [_server_settlement_count,
			_net.item_use_probe_rejects])
	var hp_before_empty := after
	var pack_before_empty := inv.backpack.count_of(bandage)
	_write_marker("server_finished_probe")
	# 用药端完成缺货意图后写 user_empty_done；服务端据此同步，不用猜时间窗口。
	await _wait_file("user_empty_done", WAIT_PEER)
	await _wait_until(_no_stack_done, 20.0)
	_check("物品不足时无 +12 notice / 无额外回血 / 无额外扣物",
		_server_settled.has("no_stack") \
			and _server_settlement_count == 1 and not _server_settled_notice_has("生命 +12") \
			and is_equal_approx(user.health_ratio(), hp_before_empty) \
			and inv.backpack.count_of(bandage) == pack_before_empty,
		"no_stack=%s hp=%.3f pack=%d" % [str(_server_settled.has("no_stack")),
			user.health_ratio(), inv.backpack.count_of(bandage)])
	print("[bug24r] phase=after server_hp=%.3f client_hp=na observer_hp=na notice=%s healed=%.1f pack=%d->%d req_reached=%d" % [
		after, notice, healed, _server_pack_before, inv.backpack.count_of(bandage),
		_request_seen.size()])
	_write_marker("server_after")
	await _wait_file("user_use_done", WAIT_PEER)
	_probe_active = false
	await _wait_peer_marks()


func _run_client() -> void:
	var mine := await _wait_local()
	if mine == null:
		return
	var other := await _wait_other(mine)
	if other == null:
		return
	await _wait_file("server_ready", WAIT_PEER)
	var inv := mine.get_inventory()
	if inv != null:
		inv.notice.connect(_on_notice)
	_net.item_use_result.connect(_on_item_use_result)
	var bandage := ItemRegistry.item_by_id("med_bandage")
	_check("客户端背包与快捷栏来自权威入场快照",
		inv.backpack.count_of(bandage) >= 3 and inv.quick_stack(0) != null \
			and inv.quick_stack(0).data.id == "med_bandage",
		"pack=%d quick=%s" % [inv.backpack.count_of(bandage),
			"" if inv.quick_stack(0) == null else inv.quick_stack(0).data.id])
	if _is_user:
		await _user_flow(mine, other, inv, bandage)
	else:
		await _observer_flow(other)
	_write_marker("%s_done" % _tag)


func _user_flow(mine: Player, other: Player, inv: InventoryComponent,
		bandage: ItemData) -> void:
	_write_marker("user_damage_done")
	await _wait_file("server_before", WAIT_PEER)
	# 等权威扣血状态包到达本机，再用 HUD 血量来源做真实的 before 读数。
	await _wait_until(_hp_below.bind(mine, 0.95), WAIT_RESULT)
	var hp0 := mine.health_ratio()
	var pack0 := inv.backpack.count_of(bandage)
	# 一次真实按键意图 + 一次并发重复：服务端去重闸门只准结算一次。
	var req1 := inv.request_quick_use(0)
	var req2 := inv.request_quick_use(0)
	_check("纯客户端快捷栏上报两条按物品 ID 的意图",
		req1 > 0 and req2 > req1, "req=%d,%d" % [req1, req2])
	await _wait_until(_receipt_ok.bind("med_bandage"), WAIT_RESULT)
	# 等并发 busy 回执也到达，再检查重复回执不会把 +12 播两次。
	await _wait_until(_has_receipt_reason.bind("busy"), WAIT_RESULT)
	var used := _has_success_receipt("med_bandage")
	_check("客户端收到 med_bandage 权威回执", used,
		"receipts=%d notices=%d" % [_receipts.size(), _notices.size()])
	var receipt := _success_receipt("med_bandage")
	var healed := float(receipt.get("healed", 0.0))
	var notice := _last_notice_with("生命 +12")
	var hp1 := mine.health_ratio()
	var delta := (hp1 - hp0) * mine.get_attributes().health.max_health()
	_check("客户端 HUD 血量来源与服务端真实回血一致",
		is_equal_approx(delta, BANDAGE_HEAL) and is_equal_approx(healed, BANDAGE_HEAL),
		"hp=%.3f→%.3f delta=%.1f healed=%.1f" % [hp0, hp1, delta, healed])
	_check("客户端左下角 notice 来自权威回执且数值同源",
		notice.contains("生命 +12") and notice == str(receipt.get("notice", "")), notice)
	_check("客户端物品单扣一次且快捷栏仍绑定本进程 ItemStack",
		pack0 - inv.backpack.count_of(bandage) == 1 and inv.quick_stack(0) != null \
			and inv.quick_stack(0).data.id == "med_bandage",
		"pack=%d→%d" % [pack0, inv.backpack.count_of(bandage)])
	_check("重复请求被拒且成功 notice 只播一次",
		_has_reason("duplicate_request") and _notices.size() == 1,
		"notices=%d" % _notices.size())
	# 缺货意图由服务器按 tag 模拟权威背包无货；必须没有 +12、不扣物品。
	await _wait_file("server_finished_probe", WAIT_PEER)
	var hp_before_empty := mine.health_ratio()
	var pack_before_empty := inv.backpack.count_of(bandage)
	var empty_req := _net.request_item_use({"op": "repair",
		"item_id": "med_bandage", "timed": false,
		"index": -1, "tag": "no_stack"})
	await _wait_until(_empty_receipt, WAIT_RESULT)
	_write_marker("user_empty_done")
	await _wait_file("server_after", WAIT_PEER)
	_check("物品不足的意图收到明确的 no_stack 失败回执",
		empty_req > 0 and _has_reason("no_stack"), "req=%d" % empty_req)
	_check("物品不足时客户端无 +12、不改变血量 / 物品数",
		(_last_notice_with("生命 +12") == "" or _last_notice_with("生命 +12") == notice) \
			and is_equal_approx(mine.health_ratio(), hp_before_empty) \
			and inv.backpack.count_of(bandage) == pack_before_empty,
		"hp=%.3f pack=%d" % [mine.health_ratio(), inv.backpack.count_of(bandage)])
	_write_marker("user_after")
	# 用药端与服务端对拍用权威回执里的 hp_ratio；远端 puppet 可能随旁观端
	# 退出而回收，不能拿它当"服务器真值"。
	_check("用药端 HUD 与权威回执 hp_ratio 一致",
		is_equal_approx(mine.health_ratio(), float(receipt.get("hp_ratio", -1.0))),
		"client=%.3f receipt=%.3f" % [mine.health_ratio(),
			float(receipt.get("hp_ratio", -1.0))])
	_write_marker("user_use_done")
	print("[bug24r] phase=user server_hp=%.3f client_hp=%.3f observer_hp=na notice=%s healed=%.1f pack=%d->%d req_reached=%d" % [
		float(receipt.get("hp_ratio", 0.0)), hp1, notice, healed, pack0,
		inv.backpack.count_of(bandage), req2])


func _observer_flow(user: Player) -> void:
	await _wait_file("user_damage_done", WAIT_PEER)
	await _wait_file("server_after", WAIT_PEER)
	var got := await _wait_until(_other_hp_valid.bind(user), WAIT_RESULT)
	var ratio := 0.0 if not is_instance_valid(user) else user.health_ratio()
	_check("旁观者收到权威状态包且没有本地用药 notice",
		got and ratio > 0.0 and ratio < 1.0 and not _has_notice("生命 +"),
		"other_hp=%.3f notices=%d" % [ratio, _notices.size()])
	print("[bug24r] phase=observer server_hp=na client_hp=na observer_hp=%.3f notice=none healed=0 pack=na->na req_reached=na" % ratio)
	_write_marker("observer_hp")


func _other_hp_valid(p: Variant) -> bool:
	return p != null and is_instance_valid(p) and p is Player \
		and (p as Player).health_ratio() > 0.0 \
		and (p as Player).health_ratio() < 1.0


func _acceptance_ok(effects: Dictionary, server_delta: float) -> bool:
	var notice := str(effects.get("notice", ""))
	var healed := float(effects.get("healed", 0.0))
	if notice.contains("生命 +") and (healed <= 0.0 or server_delta <= 0.0):
		return false
	return is_equal_approx(healed, server_delta) \
		and is_equal_approx(healed, BANDAGE_HEAL) \
		and absf(server_delta - BANDAGE_HEAL) < 0.01 \
		and notice.contains("生命 +12")


func _on_item_use_result(req: int, effects: Dictionary, timed: bool) -> void:
	_receipts.append({
		"req": req, "item": str(effects.get("item_id", "")),
		"ok": bool(effects.get("ok", false)), "healed": float(effects.get("healed", 0.0)),
		"notice": str(effects.get("notice", "")), "timed": timed,
		"hp_ratio": float(effects.get("hp_ratio", -1.0)),
		"reason": str(effects.get("reason", "")),
	})
	print("[bug24r] phase=client_receipt tag=%s req=%d item=%s ok=%s reason=%s healed=%.1f hp=%.3f" % [
		_tag, req, str(effects.get("item_id", "")), str(effects.get("ok", false)),
		str(effects.get("reason", "")), float(effects.get("healed", 0.0)),
		float(effects.get("hp_ratio", -1.0))])


func _on_notice(text: String) -> void:
	_notices.append(text)
	print("[bug24r] phase=notice tag=%s text=%s" % [_tag, text])


func _last_receipt(item_id: String) -> Dictionary:
	for i in range(_receipts.size() - 1, -1, -1):
		if str(_receipts[i].get("item", "")) == item_id:
			return _receipts[i] as Dictionary
	return {}


func _success_receipt(item_id: String) -> Dictionary:
	for i in range(_receipts.size() - 1, -1, -1):
		var row := _receipts[i] as Dictionary
		if str(row.get("item", "")) == item_id and bool(row.get("ok", false)):
			return row
	return {}


func _has_success_receipt(item_id: String) -> bool:
	return not _success_receipt(item_id).is_empty()


func _receipt_ok(item_id: String) -> bool:
	var row := _success_receipt(item_id)
	return bool(row.get("ok", false)) \
		and is_equal_approx(float(row.get("healed", 0.0)), BANDAGE_HEAL)


func _last_notice_with(part: String) -> String:
	for i in range(_notices.size() - 1, -1, -1):
		if _notices[i].contains(part):
			return _notices[i]
	return ""


func _has_notice(part: String) -> bool:
	for n in _notices:
		if n.contains(part):
			return true
	return false


func _other_hp(other: Variant, expected: float) -> bool:
	if other == null or not is_instance_valid(other) or not (other is Player):
		return false
	var pl := other as Player
	if is_zero_approx(expected):
		return pl.health_ratio() > 0.0 and pl.health_ratio() < 1.0
	return absf(pl.health_ratio() - expected) < 0.015


func _settled(item_id: String) -> bool:
	return _server_settled.has(item_id)


func _hp_below(p: Player, ratio: float) -> bool:
	return p != null and is_instance_valid(p) and p.health_ratio() < ratio


func _wait_pair() -> Array:
	var end := Time.get_ticks_msec() + int(WAIT_PEER * 1000.0)
	while Time.get_ticks_msec() < end:
		var user := _find_named("user")
		var observer := _find_named("observer")
		if user != null and observer != null:
			_check("服务器拿到两个客户端替身", true,
				"user=%d observer=%d" % [user.net_id, observer.net_id])
			return [user, observer]
		await get_tree().process_frame
	_check("服务器拿到两个客户端替身", false, "avatars=%d" % _net.avatar_count())
	return []


func _find_named(who: String) -> Player:
	for node in _net.avatar_list():
		var p := node as Player
		if p != null and NetSession.player_name(p.net_id).to_lower() == who:
			return p
	return null


func _wait_local() -> Player:
	var end := Time.get_ticks_msec() + int(WAIT_PEER * 1000.0)
	while Time.get_ticks_msec() < end:
		var p := _net.local_player()
		if p != null:
			_check("客户端拿到本机替身", true, "id=%d role=%s" % [p.net_id, _tag])
			return p
		await get_tree().process_frame
	_check("客户端拿到本机替身", false, "role=%s" % _tag)
	return null


func _wait_other(mine: Player) -> Player:
	var end := Time.get_ticks_msec() + int(WAIT_PEER * 1000.0)
	while Time.get_ticks_msec() < end:
		for node in _net.avatar_list():
			var p := node as Player
			if p != null and p != mine:
				return p
		await get_tree().process_frame
	_check("客户端看到另一名玩家", false)
	return null


func _wait_until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _dir() -> String:
	return OS.get_environment("NET_BUG24R_DIR")


func _marker(name: String) -> String:
	return "%s/%s" % [_dir(), name]


func _write_marker(name: String) -> void:
	if _dir() == "":
		return
	var f := FileAccess.open(_marker(name), FileAccess.WRITE)
	if f != null:
		f.store_string(name)
		f.close()


func _wait_file(name: String, limit: float) -> void:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists(_marker(name)):
			return
		await get_tree().process_frame


func _mark_done() -> void:
	_write_marker("%s.done" % _tag)


func _wait_peer_marks() -> void:
	var end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < end:
		if FileAccess.file_exists(_marker("user.done")) \
				and FileAccess.file_exists(_marker("observer.done")):
			return
		await _sec(0.1)


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug24r] %-48s %s %s" % [title, "PASS" if ok else "FAIL", detail])


func _has_arg(flag: String) -> bool:
	for src in [OS.get_cmdline_args(), OS.get_cmdline_user_args()]:
		for a in src:
			if str(a) == flag:
				return true
	return false


func _install_probe(start: int) -> void:
	_probe_events.resize(start)
	while _probe_active:
		while _probe_events.size() < _net.item_use_probe_events.size():
			var row := _net.item_use_probe_events[_probe_events.size()] as Dictionary
			var seq := int(row.get("seq", 0))
			_probe_events.append(row.duplicate(true))
			var kind := "request" if row.has("op") else "settled"
			if kind == "request" and str(row.get("reason", "")) == "":
				var req := int(row.get("req", 0))
				if req > 0 and not _request_seen.has(req):
					_request_seen.append(req)
				if str(row.get("tag", "")) == "no_stack":
					_server_settled["no_stack"] = {"healed": 0.0, "notice": "",
						"pack": 0}
				if str(row.get("item_id", "")) == "med_bandage":
					print("[bug24r] phase=intent_reached server req=%d op=%s" % [
						req, str(row.get("op", ""))])
			elif kind == "settled" and str(row.get("item_id", "")) == "med_bandage":
				_server_settled["med_bandage"] = row.duplicate(true)
				_server_settlement_count += 1
			if str(row.get("reason", "")) != "":
				_duplicate_rejects += 1
		# 意图表只保留最近一条；轮询 60 Hz 才不会漏掉连续两条请求。
		await get_tree().process_frame


func _no_stack_done() -> bool:
	return _server_settled.has("no_stack")


func _empty_receipt() -> bool:
	return _has_reason("no_stack")


func _has_reason(reason: String) -> bool:
	for row in _receipts:
		if str(row.get("reason", "")) == reason:
			return true
	return false


func _has_receipt_reason(reason: String) -> bool:
	return _has_reason(reason)


func _server_settled_notice_has(part: String) -> bool:
	for row in _probe_events:
		if not row.has("op") and str(row.get("tag", "")) == "no_stack" \
				and str(row.get("notice", "")).contains(part):
			return true
	return false
