extends Node3D
## 能量核心背包物品统一 · 三进程联机断言（1 服务器 + 2 纯客户端）。
##
## 覆盖 C4：权威状态是服务器替身背包里那一格 ItemStack；客户端只通过
## CORE_* 事件 / 摘要对齐本地背包镜像。纯客户端按 T 只上报意图，服务器
## 校验「发起者就是持有者」后原子裁决，双端读数必须收敛且恰好 1 份。

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const LOC_X := preload("res://games/duckov/scripts/core_locator.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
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
		print("[core-item-mp] 联机服务没起来")
		get_tree().quit(1)
		return
	var is_client: bool = _net.role == NetDefs.Role.CLIENT
	_tag = "client" if is_client else "server"
	print("[core-item-mp] role=%s pid=%d" % [_tag, OS.get_process_id()])
	if is_client:
		await _client_side()
	else:
		await _server_side()
	print("[core-item-mp] RESULT role=%s pass=%d fail=%d" % [_tag, _pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("[core-item-mp] %s %s %s %s" % [_tag, "PASS" if ok else "FAIL", label, detail])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _scan() -> Dictionary:
	LOC_X.invalidate()
	return LOC_X.scan(get_tree())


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
		_check("服务器侧核心节点存在", false)
		return
	core.call("gm_drop", p0.global_position + Vector3(1.2, 0.0, 0.0))
	await _frames(20)
	if str(_scan()["state"]) != LOC_X.STATE_BACKPACK:
		core.call("_pick_up", p0)
		await _frames(3)
	var s1 := _scan()
	_check("服务器：核心在 avatar0 背包", str(s1["state"]) == LOC_X.STATE_BACKPACK
		and s1["holder"] == p0, LOC_X.describe(get_tree()))
	_check("服务器：ItemStack 唯一 1/1", int(s1["count"]) == 1)

	# 等客户端上报丢弃意图。不是持有者的那个会被权威侧拒绝（C4 预期行为）。
	var t := 0.0
	while t < 45.0 and str(_scan()["state"]) == LOC_X.STATE_BACKPACK:
		await get_tree().create_timer(0.2).timeout
		t += 0.2
	var s2 := _scan()
	_check("服务器：客户端意图触发权威丢弃", str(s2["state"]) == LOC_X.STATE_WORLD,
		"waited=%.1fs %s" % [t, LOC_X.describe(get_tree())])
	var dbg: Dictionary = core.get("last_drop_debug")
	_check("服务器：权威读数完整", bool(dbg.get("authority", false))
		and int(dbg.get("core_count_before", -1)) == 1
		and int(dbg.get("core_count_after", -1)) == 1
		and str(dbg.get("state_after", "")) == LOC_X.STATE_WORLD, str(dbg))
	_check("服务器：丢弃后唯一 1/1", int(s2["count"]) == 1)
	await get_tree().create_timer(2.0).timeout
	_check("服务器：静置 2 s 未被自动回捡", str(_scan()["state"]) == LOC_X.STATE_WORLD)
	await get_tree().create_timer(4.0).timeout


func _client_side() -> void:
	# 等权威事件 / 摘要把本地背包镜像铺好。
	var t := 0.0
	while t < 60.0 and str(_scan()["state"]) != LOC_X.STATE_BACKPACK:
		await get_tree().create_timer(0.2).timeout
		t += 0.2
	var s1 := _scan()
	_check("客户端：背包镜像收到权威核心", str(s1["state"]) == LOC_X.STATE_BACKPACK
		and int(s1["count"]) == 1, "waited=%.1fs %s" % [t, LOC_X.describe(get_tree())])
	_check("客户端：镜像恰好 1 份", int(s1["count"]) == 1)
	# 模拟按 T：两个客户端都上报，只有真正持有者会被服务器受理。
	_net.request_core_drop()
	var t2 := 0.0
	while t2 < 15.0 and str(_scan()["state"]) != LOC_X.STATE_WORLD:
		await get_tree().create_timer(0.2).timeout
		t2 += 0.2
	var s2 := _scan()
	_check("客户端：收敛到落地态", str(s2["state"]) == LOC_X.STATE_WORLD,
		"waited=%.1fs %s" % [t2, LOC_X.describe(get_tree())])
	_check("客户端：落地后唯一 1/1", int(s2["count"]) == 1)
	await get_tree().create_timer(2.0).timeout
	_check("客户端：静置后仍为落地态", str(_scan()["state"]) == LOC_X.STATE_WORLD)
