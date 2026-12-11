extends Node3D
## BUG.49 三进程联机断言：1 专用服务器 + 2 纯客户端。
##
## 覆盖 C4：纯客户端按 T 只上报丢弃意图，服务器校验「发起者就是携带者」后
## 原子裁决落地并广播 CORE_DROPPED；双端读数必须收敛一致，核心恰好 1 份。
## 由 tools/ci/bug49_core_drop_probe.py 的 mp 段驱动。

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
## 危险区坐标：避开「背上核心即判胜利」的结算面板，也避开出生点人群。
const SPOT := Vector3(991.748, 2.678, -380.228)

var _net: NetService = null
var _pass := 0
var _fail := 0
var _tag := ""


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_net = NetService.of(get_tree())
	if _net == null:
		print("[bug49-mp] 联机服务没起来")
		get_tree().quit(1)
		return
	var is_client: bool = _net.role == NetDefs.Role.CLIENT
	_tag = "client" if is_client else "server"
	print("[bug49-mp] role=%s pid=%d" % [_tag, OS.get_process_id()])
	if is_client:
		await _client_side()
	else:
		await _server_side()
	print("[bug49-mp] RESULT role=%s pass=%d fail=%d" % [_tag, _pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("[bug49-mp] %s %s %s %s" % [_tag, "PASS" if ok else "FAIL", label, detail])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _count() -> int:
	return get_tree().get_nodes_in_group("core").size()


func _carrier_name(core: Node) -> String:
	var c: Node = core.get("carrier")
	return "null" if c == null else str(c.name)


func _server_side() -> void:
	var waited := 0.0
	while waited < 90.0 and _net.avatar_count() < 2:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	_check("双 avatar 进场", _net.avatar_count() >= 2,
		"avatars=%d waited=%.1fs" % [_net.avatar_count(), waited])
	if _net.avatar_count() < 2:
		return
	RULES.set_player_damage_enabled(false)
	var list: Array = NetService.players(get_tree())
	if list.is_empty():
		_check("拿到 avatar 列表", false)
		return
	var p0 := list[0] as Node3D
	if p0 == null:
		_check("拿到 avatar0", false)
		return
	p0.global_position = SPOT
	await _frames(4)
	var core := CORE_X.first()
	if core == null:
		_check("服务器侧核心存在", false)
		return
	core.call("gm_drop", p0.global_position + Vector3(1.2, 0.0, 0.0))
	await _frames(20)
	if core.get("carrier") != p0:
		core.call("_pick_up", p0)
		await _frames(3)
	_check("服务器：核心被 avatar0 背负", core.get("carrier") == p0,
		"carrier=%s" % _carrier_name(core))
	_check("服务器：背负态唯一", _count() == 1)

	# 等任一客户端上报丢弃意图。不是 carrier 的那个客户端会被权威侧拒绝，
	# 这是 C4 的预期行为，不会改世界状态。
	var t := 0.0
	while t < 45.0 and core.get("carrier") != null:
		await get_tree().create_timer(0.2).timeout
		t += 0.2
	_check("服务器：客户端意图触发权威丢弃", core.get("carrier") == null, "waited=%.1fs" % t)
	var dbg: Dictionary = core.get("last_drop_debug")
	_check("服务器：权威链路读数完整", bool(dbg.get("authority", false))
		and str(dbg.get("carrier_after", "")) == "null"
		and int(dbg.get("core_count_after", -1)) == 1, str(dbg))
	_check("服务器：丢弃后唯一", _count() == 1)
	await get_tree().create_timer(2.0).timeout
	_check("服务器：静置 2 s 未被自动回捡", core.get("carrier") == null)
	# 给两个客户端留足收敛 / 退出时间。
	await get_tree().create_timer(4.0).timeout


func _client_side() -> void:
	var core := CORE_X.first()
	var t := 0.0
	while t < 60.0 and (core == null or core.get("carrier") == null):
		await get_tree().create_timer(0.2).timeout
		core = CORE_X.first()
		t += 0.2
	_check("客户端：收到权威背负态", core != null and core.get("carrier") != null,
		"waited=%.1fs" % t)
	if core == null:
		return
	_check("客户端：核心唯一", _count() == 1)
	# 模拟按 T：两个客户端都上报，只有真正背着核心的那个会被服务器受理。
	_net.request_core_drop()
	# CORE_DROPPED 事件与 5 s 摘要到达有先后，固定等 1.5 s 会误判成失败；
	# 改成轮询收敛，超时才判 FAIL。
	var t2 := 0.0
	while t2 < 12.0 and core.get("carrier") != null:
		await get_tree().create_timer(0.2).timeout
		t2 += 0.2
	_check("客户端：收敛到落地态", core.get("carrier") == null,
		"carrier=%s waited=%.1fs" % [_carrier_name(core), t2])
	_check("客户端：落地后核心唯一", _count() == 1)
	await get_tree().create_timer(2.0).timeout
	_check("客户端：静置后仍为落地态", core.get("carrier") == null)
