extends Node3D
## 联机冒烟（M1）：真起三个进程 —— 1 个专用服务器 + 2 个纯客户端，都跑真实主场景。
## 要回答的五件事：连得上 / 看得见彼此 / 按键上报得上去 / 权威状态下发得下来 / 断线会清场。
##
## 一个进程只跑一种角色（同一个进程只能有一个 multiplayer peer，所以必须三个进程），
## 角色开关和 `NetService` 用的是同一套：
##   godot --headless --path <repo> res://games/duckov/tools/net_smoke.tscn -- --server --port=7913
##   ... -- --client=127.0.0.1 --port=7913 --net-move          # 这个进程按住 W 往前走
##   ... -- --client=127.0.0.1 --port=7913 --net-peer-walks    # 这个进程站着不动，对面在走
##
## 自己这侧能判的（人数 / 队伍 / 谁动了 / 断线清场）当场判；
## "两端位置差多少"这类跨进程对拍交给 `tools/ci/net_gate_probe.py`，
## 本文件只负责把每个替身的位姿打成 `[net-smoke] pos ...` 让它去比。

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
## 等对手进场最多等多少秒（主场景冷启动慢，三个进程不是同时起来的）
const WANT_PEERS := 2
const WAIT_PEERS := 90.0
## 按住 W 走多久 / 走完再等多久（等最后一包状态落地、预测校正收敛）
const WALK_SEC := 4.0
const SETTLE_SEC := 1.5
## 走这一趟至少要走多远（米）。卡墙了会直接是 0
const WALK_MIN := 1.2
## 没让人动的时候最多许飘多远。落地那一截由 `_settle()` 提前消化掉，这里只留插值抖动
const IDLE_MAX := 0.5
## 站定判定：连续这么多帧位移都不超过 STILL_EPS 就算站稳，最多等 GROUND_SEC
const GROUND_SEC := 6.0
const STILL_FRAMES := 20
const STILL_EPS := 0.02
## 把一只锈潮挪到离替身这么远的地方，好让 AI 位姿下发这条链路真的被跑到
const AI_SEED_DIST := 6.0
## 等锈潮刷出来最多等这么久（秒）
const AI_SEED_WAIT := 30.0
## 跨进程栅栏：等齐多少人 / 最多等多久（目录由 `NET_SMOKE_DIR` 指进来）
const BARRIER_MIN := 3
const BARRIER_WAIT := 90.0
## 服务器等客户端退出最多等多久
const WAIT_GONE := 40.0

var _asserts := 0
var _fails := 0
var _net: NetService = null
var _main: Node = null
var _walk := false
var _peer_walks := false
## net_id -> 起步位置
var _from: Dictionary = {}


func _ready() -> void:
	_walk = _has_arg("--net-move")
	_peer_walks = _has_arg("--net-peer-walks")
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[net-smoke] 联机服务没起来，测不了")
		get_tree().quit(1)
		return
	print("[net-smoke] role=%s walk=%s peer_walks=%s" % [
		NetDefs.Role.keys()[_net.role], str(_walk), str(_peer_walks)])
	await _phase_connect()
	await _phase_ai_seed()
	await _phase_move()
	await _barrier("ready")
	_report()
	_check_roles()
	if _net.role == NetDefs.Role.CLIENT:
		_check_client()
	else:
		_check_authority()
	await _barrier("done")
	if _net.role == NetDefs.Role.SERVER:
		await _phase_disconnect()
	print("[net-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- ① 连得上 / 看得见


func _phase_connect() -> void:
	var ok := await _wait_until(_cond_peers, WAIT_PEERS)
	if not ok:
		_check("两个客户端都进了场、各自拿到了自己那个人", false,
			"替身=%d 本地=%s" % [_net.avatar_count(), str(_net.local_player() != null)])
		return
	var ids := _ids()
	_check("进场人数对（服务器 2 个远端替身 / 客户端看到 2 个人）",
		_net.avatar_count() == WANT_PEERS, "%d 个：%s" % [_net.avatar_count(), str(ids)])
	if _net.role == NetDefs.Role.SERVER:
		_check("服务器把两个人派进了不同队伍", _teams_differ(), str(_team_text()))
	else:
		_check("客户端看到对面和自己不同队", _teams_differ(), str(_team_text()))


# ---------------------------------------------------------------- ② 按键上报 / 状态下发


## 出生点周围 120 m 内不一定有锈潮（实测一只都没有），AI 位姿下发这条链路就压根跑不到。
## 服务器是权威，直接把一只挪到替身旁边，好让 `_broadcast_ai()` 真的有东西可发。
## 锈潮比人进场晚（要等 `RustField` 摆完），所以这里得先把它等出来再挪 ——
## 不等的话 units 是空的，下面那条"AI 位姿下发到了本机"永远测不到东西。
func _phase_ai_seed() -> void:
	if _net.role != NetDefs.Role.SERVER:
		return
	var units: Array = []
	var deadline := Time.get_ticks_msec() + int(AI_SEED_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		var field := _rust_field()
		if field != null and "_units" in field:
			units = field.get("_units") as Array
			if not units.is_empty():
				break
		await get_tree().process_frame
	if units.is_empty():
		print("[net-smoke] ai_seed 没等到锈潮，跳过")
		return
	# 每只替身旁边各放一只：AI 位姿是按各自视野裁的，只挪一只的话另一个客户端一只都收不到。
	var hosts := _net.avatar_list()
	for i in hosts.size():
		if i >= units.size():
			break
		var h := hosts[i] as Node3D
		var u := units[i] as Node3D
		if h == null or u == null:
			continue
		u.global_position = h.global_position + Vector3(AI_SEED_DIST, 0.0, 0.0)
		print("[net-smoke] ai_seed name=%s x=%.1f y=%.1f z=%.1f" % [
			u.name, u.global_position.x, u.global_position.y, u.global_position.z])
	await _sec(1.5)


func _phase_move() -> void:
	# 预热：大场景双进程最初的几十秒物理帧率崩（navmesh 首烘 + Jolt 预热），
	# 位移断言必须等两端物理稳定 —— net_gate 的 READY_TIMEOUT 就是为此。
	await _sec(45.0)
	await _settle()
	await _barrier("set")
	for p in _net.avatar_list():
		_from[p.net_id] = p.global_position
	if _walk:
		Input.action_press("move_forward")
	await _sec(WALK_SEC)
	if _walk:
		Input.action_release("move_forward")
	await _sec(SETTLE_SEC)


# ---------------------------------------------------------------- ③ 断线清场


func _phase_disconnect() -> void:
	var ok := await _wait_until(_cond_gone, WAIT_GONE)
	_check("客户端退出后服务器把替身清干净了", ok,
		"还剩 %d 个" % _net.avatar_count())


## 这里用具名函数而不是内联 lambda：Godot 4 的 GDScript 不接受多行 lambda 出现在
## 参数列表中间（parser 直接报 Expected closing ")"），踩过一次，别再改回去。
func _cond_peers() -> bool:
	return _net.avatar_count() >= WANT_PEERS and (
		_net.role == NetDefs.Role.SERVER or _net.local_player() != null)


func _cond_gone() -> bool:
	return _net.avatar_count() == 0


# ---------------------------------------------------------------- 断言


## 每个替身在本进程里的身份：自己操作的那个是 LOCAL，服务器上的远端是 PROXY，
## 客户端上的别人是 PUPPET。身份错了后面的位置断言全都没意义，所以先钉住它。
func _check_roles() -> void:
	var mine := _net.local_player()
	if _net.role == NetDefs.Role.CLIENT:
		if mine != null:
			_check("客户端把自己认成 LOCAL", mine.net_role == NetDefs.Avatar.LOCAL,
				NetDefs.Avatar.keys()[mine.net_role])
		var others := 0
		var bad := 0
		for p in _net.avatar_list():
			if p == mine:
				continue
			others += 1
			if p.net_role != NetDefs.Avatar.PUPPET:
				bad += 1
		_check("客户端把别人认成 PUPPET（不跑权威逻辑）", others == 1 and bad == 0,
			"别人 %d 个，认错 %d 个" % [others, bad])
		return
	var proxy := 0
	var bad := 0
	for p in _net.avatar_list():
		if p.net_role != NetDefs.Avatar.PROXY:
			bad += 1
		proxy += 1
	_check("服务器上的远端替身都是 PROXY（吃网络输入、出权威结果）",
		proxy == 2 and bad == 0, "%d 个，认错 %d 个" % [proxy, bad])


func _check_client() -> void:
	var mine := _net.local_player()
	if mine == null:
		_check("客户端有自己那个人", false, "")
		return
	# BUG.39：装备槽与背包必须从权威侧下发；客户端不能再是空的装备栈。
	var inv_info := _inv_info(mine)
	print("[net-smoke] inv id=%d %s" % [mine.net_id, inv_info])
	var inv := mine.get_node_or_null("InventoryComponent") as InventoryComponent
	var slots := 0 if inv == null else inv.equipment.equipped_list().size()
	var used := 0 if inv == null or inv.backpack == null else inv.backpack.used_count()
	var cells := 0 if inv == null or inv.backpack == null else inv.backpack.cells.size()
	_check("客户端：装备槽收到权威 6 件（含主 / 副 / 近战）",
		slots == 6 and _slot_id(inv, ItemDefs.EquipSlot.PRIMARY) == "wpn_m4"
		and _slot_id(inv, ItemDefs.EquipSlot.SECONDARY) == "wpn_toz66"
		and _slot_id(inv, ItemDefs.EquipSlot.MELEE) == "wpn_butcher_knife",
		"slots=%d" % slots)
	_check("客户端：背包容量 33 格且物品已同步", used >= 15 and cells == 33,
		"%d / %d" % [used, cells])
	var moved := _moved(mine.net_id)
	if _walk:
		_check("按住 W 的人在本地真的走了（预测侧）", moved >= WALK_MIN,
			"走了 %.2f m" % moved)
	else:
		_check("没按键的人在本地不动（输入没有串台）", moved <= IDLE_MAX,
			"漂了 %.2f m" % moved)
	var other: Player = null
	for p in _net.avatar_list():
		if p != mine:
			other = p
	if other == null:
		_check("客户端看得见对面那个人", false, "")
		return
	var d := _moved(other.net_id)
	if _peer_walks:
		_check("对面走动的位姿下发到了本机（puppet 跟着动了）", d >= WALK_MIN,
			"puppet 走了 %.2f m" % d)
	else:
		_check("对面没动时 puppet 也不动", d <= IDLE_MAX, "puppet 漂了 %.2f m" % d)
	_check("掉落清单下发了（客户端照单摆出了地上的东西）",
		get_tree().get_nodes_in_group(WorldItem.GROUP).size() > 0,
		"%d 件" % get_tree().get_nodes_in_group(WorldItem.GROUP).size())
	var ai := _puppet_ai_count()
	print("[net-smoke] ai_puppets=%d" % ai)
	_check("锈潮位姿下发到了本机（服务器视野里有，本机就该有 puppet）", ai > 0,
		"%d 只" % ai)


func _check_authority() -> void:
	var moved_much := 0
	var moved_little := 0
	for p in _net.avatar_list():
		var d := _moved(p.net_id)
		print("[net-smoke] moved id=%d d=%.2f" % [p.net_id, d])
		print("[net-smoke] inv id=%d %s" % [p.net_id, _inv_info(p)])
		if d >= WALK_MIN:
			moved_much += 1
		elif d <= IDLE_MAX:
			moved_little += 1
	_check("服务器上有且只有一个替身走了（按键上报→重放生效）",
		moved_much == 1 and moved_little == 1,
		"走了 %d 个，没动 %d 个" % [moved_much, moved_little])
	var field := _rust_field()
	var units := 0
	if field != null:
		units = (field.get("_units") as Array).size() if "_units" in field else 0
	_check("专用服务器等到了人，锈潮摆出来了", units > 0, "%d 只" % units)
	# 每个客户端能收到多少只（视野裁剪内），给跨进程对拍用
	for p in _net.avatar_list():
		print("[net-smoke] ai id=%d near=%d" % [p.net_id, _near_count(p)])


# ---------------------------------------------------------------- 小工具


func _ids() -> Array:
	var out: Array = []
	for p in _net.avatar_list():
		out.append(p.net_id)
	out.sort()
	return out


## BUG.39：跨进程对拍用的稳定签名。格式固定为
## `slots=槽:物品ID,... pack=已用/容量`，net_gate_probe 直接逐字比较。
func _inv_info(p: Player) -> String:
	if p == null:
		return "slots= pack=0/0"
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null or inv.equipment == null or inv.backpack == null:
		return "slots= pack=0/0"
	var worn: Array[String] = []
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s != null and s.data != null:
			worn.append("%d:%s" % [int(key), s.data.id])
	worn.sort()
	return "slots=%s pack=%d/%d" % [
		",".join(worn), inv.backpack.used_count(), inv.backpack.cells.size()]


func _slot_id(inv: InventoryComponent, slot: int) -> String:
	if inv == null or inv.equipment == null:
		return ""
	var s := inv.equipment.get_stack(slot)
	return "" if s == null or s.data == null else s.data.id


func _moved(net_id: int) -> float:
	if not _from.has(net_id):
		return 0.0
	var p := _net.avatar(net_id)
	if p == null:
		return 0.0
	return (p.global_position - (_from[net_id] as Vector3)).length()


func _teams_differ() -> bool:
	var seen := {}
	for id in _ids():
		seen[_net.team_of(id)] = true
	return seen.size() == 2


func _team_text() -> String:
	var s := ""
	for id in _ids():
		s += "%d:%s " % [id, _net.team_of(id)]
	return s


## 这个替身视野半径内的锈潮只数（服务器侧，用来判客户端该收到几只）
func _near_count(p: Player) -> int:
	var field := _rust_field()
	if field == null:
		return 0
	var units := (field.get("_units") as Array) if "_units" in field else []
	var n := 0
	var r2 := NetDefs.AI_VIEW_RADIUS * NetDefs.AI_VIEW_RADIUS
	for u in units:
		var b := u as Node3D
		if b == null or not is_instance_valid(b):
			continue
		if NetDefs.ai_kind_of(b) < 0:
			continue
		if b.global_position.distance_squared_to(p.global_position) <= r2:
			n += 1
	return n


func _puppet_ai_count() -> int:
	var field := _rust_field()
	if field == null:
		return 0
	var n := 0
	for c in field.get_children():
		if c is RustUnit and (c as RustUnit).net_puppet:
			n += 1
	return n


func _rust_field() -> Node:
	if _main == null:
		return null
	return _main.get_node_or_null("RustField")


## 每个替身的最终位姿（跨进程对拍的数据源）
func _report() -> void:
	for p in _net.avatar_list():
		var g: Vector3 = p.global_position
		print("[net-smoke] pos id=%d role=%s team=%s x=%.3f y=%.3f z=%.3f" % [
			p.net_id, NetDefs.Avatar.keys()[p.net_role], _net.team_of(p.net_id),
			g.x, g.y, g.z])


func _has_arg(flag: String) -> bool:
	for src in [OS.get_cmdline_args(), OS.get_cmdline_user_args()]:
		for a in src:
			if a as String == flag:
				return true
	return false


## 出生那一下是带下落位移的（实测三端都是 0.67 m），不先站稳的话
## "没按键的人不动"这条断言会被落地噪声打掉——那跟网络没关系。
## 三个进程推进速度不一样（服务器要摆锈潮、跑两个 PROXY，比客户端慢半拍）。
## 客户端先跑完退出了，服务器上的人就没了，位置对拍也就无从谈起。
## 所以打位置前先互相等一下：谁先到谁在共享目录里留个 .ready，等齐三份再走；
## 退出前再等一轮 .done，保证服务器已经把权威位置打完。
func _barrier(suffix: String) -> void:
	var dir := OS.get_environment("NET_SMOKE_DIR")
	if dir == "":
		return
	var tag := "%s_%d" % [NetDefs.Role.keys()[_net.role], OS.get_process_id()]
	var f := FileAccess.open("%s/%s.%s" % [dir, tag, suffix], FileAccess.WRITE)
	if f != null:
		f.close()
	var end := Time.get_ticks_msec() + int(BARRIER_WAIT * 1000.0)
	while Time.get_ticks_msec() < end:
		if _barrier_count(dir, suffix) >= BARRIER_MIN:
			print("[net-smoke] barrier %s ok" % suffix)
			return
		await get_tree().process_frame
	print("[net-smoke] barrier %s 超时，只到 %d 个" % [suffix, _barrier_count(dir, suffix)])


func _barrier_count(dir: String, suffix: String) -> int:
	var d := DirAccess.open(dir)
	if d == null:
		return 0
	var n := 0
	var tail := ".%s" % suffix
	for f in d.get_files():
		if f.ends_with(tail):
			n += 1
	return n


func _settle() -> void:
	var last := {}
	var still := 0
	var end := Time.get_ticks_msec() + int(GROUND_SEC * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		var moving := false
		for p in _net.avatar_list():
			var cur: Vector3 = p.global_position
			if last.has(p.net_id) \
					and (cur - (last[p.net_id] as Vector3)).length() > STILL_EPS:
				moving = true
			last[p.net_id] = cur
		still = 0 if moving else still + 1
		if still >= STILL_FRAMES:
			return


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


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-52s %s  %s" % [title, "OK" if ok else "BAD", detail])
