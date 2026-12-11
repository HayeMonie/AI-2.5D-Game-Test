extends Node3D
## GM.6 双进程探针：专用服务器 + GM 白名单客户端。
## 客户端只发 gm.give_item，先断言本地背包未预加，再等服务器 _cli_pack 快照。
##
## 由 tools/ci/gm_give_net_probe.py 启动，不直接手跑。

const MAIN := preload("res://games/duckov/scenes/main.tscn")
const PREFERRED := "ammo_ar_2"

var _main: Node = null
var _net: NetService = null
var _panel: GmPanel = null
var _checks := 0
var _fails := 0
var _expect_denied := false


func _ready() -> void:
	_expect_denied = OS.get_cmdline_user_args().has("--expect-denied")
	_main = MAIN.instantiate()
	add_child(_main)
	var until := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
		_net = NetService.of(get_tree())
		if _net == null:
			continue
		if _net.role == NetDefs.Role.SERVER:
			if _net.get_node_or_null("ServerGm") != null:
				print("[gm-give-net] server ready")
				await get_tree().create_timer(90.0).timeout
				get_tree().quit(0)
				return
			continue
		if _net.role == NetDefs.Role.CLIENT:
			_panel = _main.get_node_or_null("GM/Panel") as GmPanel
			if _panel != null and _net.local_player() != null:
				break
	if _net == null or _net.role != NetDefs.Role.CLIENT or _panel == null:
		_note("客户端 / 面板就绪", false, "net=%s panel=%s" % [
			str(_net), str(_panel)])
		_finish()
		return
	if _expect_denied:
		await _run_denied_case()
		return
	await _wait_until(func() -> bool: return _panel._give_authorized, 8000)
	if not _note("服务器确认 GM 白名单", _panel._give_authorized,
			"net_id=%d" % _net.local_player().net_id):
		_finish()
		return
	var inv := _panel._inv()
	var data := ItemRegistry.item_by_id(PREFERRED)
	if data == null or data.max_stack <= 1:
		data = _first_stackable_absent(inv)
	if not _note("找到目标物品", data != null,
			str(data.id if data != null else "null")):
		_finish()
		return
	var before := inv.backpack.count_of(data)
	var want := maxi(7, data.max_stack + 1)
	_panel._give_search.text = data.id
	_panel._fill_give_items()
	_panel._give_item_opt.select(0)
	_panel._give_count.value = want
	_panel._give_target_opt.select(0)
	var rep := _panel._grant_custom_item()
	var immediate := inv.backpack.count_of(data)
	print("[gm-give-net] request item=%s want=%d before=%d immediate=%d" % [
		data.id, want, before, immediate])
	_note("客户端只发请求", bool(rep.get("pending", false)), str(rep))
	_note("客户端不本地预加", immediate == before,
		"%d -> %d" % [before, immediate])
	await _wait_until(func() -> bool:
		return inv.backpack.count_of(data) >= before + want, 6000)
	var final := inv.backpack.count_of(data)
	_note("服务器 pack 快照回填", final >= before + want,
		"before=%d final=%d want=%d" % [before, final, want])
	print("[gm-give-net] item=%s before=%d immediate=%d final=%d ack=%s" % [
		data.id, before, immediate, final, _panel._give_result.text])
	_finish()


## 普通玩家（IP 不在白名单）：入口必须整块隐藏；绕过 UI 直接发请求也必须被拒，
## 且本地背包不能多出任何物品。
func _run_denied_case() -> void:
	await _wait_until(func() -> bool:
		return _panel._give_wrap != null and not _panel._give_probe_pending, 8000)
	await _wait_wall(300)
	_note("普通玩家自定义发放入口隐藏",
		not _panel._give_authorized and not _panel._give_wrap.visible
			and not _panel._give_wrap.is_visible_in_tree(),
		"authorized=%s" % str(_panel._give_authorized))
	var inv := _panel._inv()
	var data := ItemRegistry.item_by_id(PREFERRED)
	if data == null:
		data = _first_stackable_absent(inv)
	if not _note("普通玩家用例物品", data != null,
			str(data.id if data != null else "null")):
		_finish()
		return
	var before := inv.backpack.count_of(data)
	var acked := {"done": false, "ok": true, "reason": ""}
	var cb := func(_seq: int, ok: bool, reason: String, _res: Dictionary) -> void:
		acked["done"] = true
		acked["ok"] = ok
		acked["reason"] = reason
	_net.gm_result.connect(cb)
	_net.request_gm("gm.give_item", {"item_id": data.id, "amount": 9, "target_id": 0})
	await _wait_until(func() -> bool: return bool(acked["done"]), 6000)
	_net.gm_result.disconnect(cb)
	_note("普通玩家直接请求被拒",
		bool(acked["done"]) and not bool(acked["ok"])
			and str(acked["reason"]) == "ip_not_allowed",
		"done=%s reason=%s" % [str(acked["done"]), str(acked["reason"])])
	await _wait_wall(800)
	_note("普通玩家 0 次额外下发", inv.backpack.count_of(data) == before,
		"%d -> %d" % [before, inv.backpack.count_of(data)])
	_finish()


func _first_stackable_absent(inv: InventoryComponent) -> ItemData:
	for raw in ItemRegistry.items():
		var it := raw as ItemData
		if it != null and it.max_stack > 1 and inv.backpack.count_of(it) == 0:
			return it
	return null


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
	print("[gm-give-net] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
	return ok


func _finish() -> void:
	print("[gm-give-net] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
