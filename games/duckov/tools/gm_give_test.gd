extends Node3D
## GM.6 自定义物品发放专项：面板分批 / 满包、服务器白名单与权威结算。
##
## 用法:
##   godot --headless --path <repo> res://games/duckov/tools/gm_give_test.tscn

const MAIN := preload("res://games/duckov/scenes/main.tscn")

var _main: Node = null
var _panel: GmPanel = null
var _net: NetService = null
var _checks := 0
var _fails := 0


func _ready() -> void:
	_main = MAIN.instantiate()
	add_child(_main)
	for _i in 360:
		await get_tree().process_frame
		_panel = _main.get_node_or_null("GM/Panel") as GmPanel
		if _panel != null:
			break
	if _panel == null:
		_note("GM 面板挂载", false, "null")
		_finish()
		return
	_net = _main.get_node_or_null("NetService") as NetService
	await get_tree().create_timer(0.2).timeout
	_test_panel()
	await _test_authority()
	_test_client_no_local_add()
	_finish()


func _test_panel() -> void:
	var inv := _panel._inv()
	_note("单机 GM 自定义发放区可见", _panel._give_wrap != null
		and _panel._give_wrap.visible)
	_panel._clear_backpack()
	var data := _pick_stackable()
	if not _note("找到可堆叠物品", data != null and data.max_stack > 1,
			str(data.id if data != null else "null")):
		return
	_panel._give_search.text = data.id
	_panel._fill_give_items()
	var found := _panel._selected_give_item()
	_note("按 ID 检索命中", found != null and found.id == data.id,
		str(found.id if found != null else "null"))
	var amount := data.max_stack * 2 + 3
	_panel._give_count.value = amount
	_panel._give_target_opt.select(0)
	var got := _panel._grant_custom_item()
	_note("按 max_stack 分批入包", int(got.get("given", 0)) == amount
		and inv.backpack.count_of(data) == amount,
		"%d / %d" % [inv.backpack.count_of(data), amount])
	_note("超堆叠占多格", inv.backpack.used_count() >= 3,
		"used=%d" % inv.backpack.used_count())
	# 满包：先塞不可堆叠的 1×1 物品，直到没有空格。
	_panel._clear_backpack()
	var filler := _pick_filler()
	if filler != null:
		for _i in inv.backpack.capacity + 4:
			if inv.pickup(filler, 1) > 0:
				break
	_note("满包用例就绪", filler != null and inv.backpack.is_full(),
		str(filler.id if filler != null else "null"))
	var full := _panel._grant_custom_item()
	_note("满包立即返回", int(full.get("left", 0)) == amount
		and inv.backpack.count_of(data) == 0,
		"left=%d" % int(full.get("left", 0)))
	_panel._apply_give_access(false)
	_note("未授权入口隐藏", not _panel._give_wrap.visible
		and not _panel._give_wrap.is_visible_in_tree())
	var blocked := _panel._grant_custom_item()
	_note("未授权不发放", not bool(blocked.get("ok", false))
		and str(blocked.get("reason", "")) == "not_authorized",
		str(blocked))
	_panel._apply_give_access(true)
	_note("授权后入口恢复", _panel._give_wrap.visible)
	_panel._clear_backpack()
	_panel._fill_current_ammo()


func _test_authority() -> void:
	if not _note("拿到 NetService", _net != null):
		return
	var gm := ServerGm.new()
	gm.name = "GmGiveTestAuthority"
	var cfg := GmConfig.new()
	cfg.enabled = true
	cfg.http_key = "gm_give_test_key_0123456789"
	var allow: Array[String] = ["127.0.0.1"]
	cfg.allow = allow
	gm.net = _net
	gm.config = cfg
	_net.add_child(gm)
	await get_tree().process_frame

	var inv := _panel._inv()
	_panel._clear_backpack()
	var data := _pick_stackable()
	if data == null:
		_note("权威用例物品", false, "null")
		return
	var amount := data.max_stack * 2 + 3
	var args := {"item_id": data.id, "amount": amount, "target_id": 1}

	var deny_roster := gm.execute_client(1, "8.8.8.8", "gm.roster", {})
	_note("非白名单拿不到玩家名册", not bool(deny_roster.get("ok", false))
		and str(deny_roster.get("reason", "")) == "ip_not_allowed",
		str(deny_roster.get("reason", "")))
	var deny_give := gm.execute_client(1, "8.8.8.8", "gm.give_item", args)
	_note("非白名单不能发放", not bool(deny_give.get("ok", false))
		and str(deny_give.get("reason", "")) == "ip_not_allowed"
		and inv.backpack.count_of(data) == 0,
		str(deny_give.get("reason", "")))

	var roster := gm.execute_client(1, "127.0.0.1", "gm.roster", {})
	var rows: Array = roster.get("result", {}).get("players", [])
	_note("白名单能拿玩家名册", bool(roster.get("ok", false)) and rows.size() >= 1,
		"players=%d" % rows.size())
	var got := gm.execute_client(1, "127.0.0.1", "gm.give_item", args)
	var out: Dictionary = got.get("result", {})
	_note("白名单服务器权威入包", bool(got.get("ok", false))
		and int(out.get("given", 0)) == amount
		and inv.backpack.count_of(data) == amount,
		"given=%d count=%d" % [int(out.get("given", 0)),
			inv.backpack.count_of(data)])
	_note("权威结果带目标与格数", int(out.get("target_id", 0)) == 1
		and int(out.get("stacks_after", 0)) >= 3, str(out))

	# 客户端限流 4 次/秒；这里按窗口分组，避免把限流误判成业务失败。
	await _wait_wall(1200)
	var bad_item := gm.execute_client(1, "127.0.0.1", "gm.give_item",
		{"item_id": "__no_such_item__", "amount": 1, "target_id": 1})
	_note("未知物品返回 no_item", not bool(bad_item.get("ok", false))
		and str(bad_item.get("reason", "")) == "no_item",
		str(bad_item.get("reason", "")))
	var bad_amount := gm.execute_client(1, "127.0.0.1", "gm.give_item",
		{"item_id": data.id, "amount": 0, "target_id": 1})
	_note("非法数量返回 bad_amount", not bool(bad_amount.get("ok", false))
		and str(bad_amount.get("reason", "")) == "bad_amount",
		str(bad_amount.get("reason", "")))
	var no_player := gm.execute_client(1, "127.0.0.1", "gm.give_item",
		{"item_id": data.id, "amount": 1, "target_id": 99999})
	_note("不存在的目标返回 no_such_player", not bool(no_player.get("ok", false))
		and str(no_player.get("reason", "")) == "no_such_player",
		str(no_player.get("reason", "")))

	await _wait_wall(1200)
	_panel._clear_backpack()
	var filler := _pick_filler()
	if filler != null:
		for _i in inv.backpack.capacity + 4:
			if inv.pickup(filler, 1) > 0:
				break
	var full := gm.execute_client(1, "127.0.0.1", "gm.give_item",
		{"item_id": data.id, "amount": 10, "target_id": 1})
	var full_out: Dictionary = full.get("result", {})
	_note("服务器满包返回 inventory_full",
		not bool(full.get("ok", false))
			and str(full.get("reason", "")) == "inventory_full"
			and int(full_out.get("left", 0)) == 10,
		"%s left=%d" % [str(full.get("reason", "")),
			int(full_out.get("left", 0))])
	_panel._clear_backpack()
	_panel._fill_current_ammo()
	gm.queue_free()


## CLIENT 分支只发请求：没有 peer 时 request_gm 立刻回调 not_connected，
## 但本地背包必须保持原样，等服务端 pack 快照回填。
func _test_client_no_local_add() -> void:
	if _net == null or _panel == null:
		return
	var inv := _panel._inv()
	_panel._clear_backpack()
	var data := _pick_stackable()
	if data == null:
		return
	var old_role := _net.role
	var old_online := _panel._online_client
	var old_peer := multiplayer.multiplayer_peer
	_net.role = NetDefs.Role.CLIENT
	_panel._online_client = true
	_panel._apply_give_access(true)
	_panel._give_search.text = data.id
	_panel._fill_give_items()
	_panel._give_count.value = data.max_stack + 1
	# 模拟"客户端未连服务器"的分支：没有 peer 时 request_gm 不应打自己，
	# 面板也不能在本地预加物品。
	multiplayer.multiplayer_peer = null
	var rep := _panel._grant_custom_item()
	multiplayer.multiplayer_peer = old_peer
	_net.role = old_role
	_panel._online_client = old_online
	var client_path := bool(rep.get("pending", false)) \
		or str(rep.get("reason", "")) == "not_connected"
	_note("客户端只发请求 / 未连接不预加", client_path, str(rep))
	_note("客户端不本地预加物品", inv.backpack.count_of(data) == 0,
		"count=%d" % inv.backpack.count_of(data))
	_panel._clear_backpack()
	_panel._fill_current_ammo()


func _pick_stackable() -> ItemData:
	var pref := ItemRegistry.item_by_id("ammo_ar_1")
	if pref != null and pref.max_stack > 1:
		return pref
	for raw in ItemRegistry.items():
		var it := raw as ItemData
		if it != null and it.max_stack > 1:
			return it
	return null


func _pick_filler() -> ItemData:
	for raw in ItemRegistry.items():
		var it := raw as ItemData
		if it != null and it.max_stack <= 1 and it.grid_size() == Vector2i(1, 1):
			return it
	return null


func _note(desc: String, ok: bool, detail := "") -> bool:
	_checks += 1
	if not ok:
		_fails += 1
	print("[gm-give] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
	return ok


## 限流按服务器墙钟计时；headless 的 process delta 可能跑得比墙钟快，
## 所以这里等到真实毫秒数，避免把 4 次/秒的窗口误判成业务失败。
func _wait_wall(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _finish() -> void:
	print("[gm-give] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)
