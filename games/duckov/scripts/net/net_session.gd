extends Node
## 联机会话管理（NET-02 · autoload `NetSession`）。
##
## 职责只管"会话"这一层：进程角色、ENet peer 的建与拆、协议版本握手、
## 玩家注册表（昵称 / 阵营 / net_id）、应用层 ping、断线重连窗口（NET-10）。
## 替身生成、状态同步、权威裁决仍在 `NetService` —— 它挂在 Main 下，两端
## 节点路径一致才能互打 RPC；会话层挂 root（autoload），两边用方法 + 信号接力。
##
## 离线单机 = 单 peer 本地会话（NET-01 的兜底口径）：`state == OFFLINE` 时
## 谁也不用连谁，注册表里只有 net_id=1 的本地玩家，`NetService` 照旧单机模拟。

signal handshake_done(id: int, ok: bool)
signal roster_changed
signal disconnected(reason: String)
signal session_error(code: int, msg: String)
signal state_changed(new_state: int)
signal reconnected
## 客户端建连 / 握手迟迟没有完成时发出，供界面告诉玩家当前卡在哪一步。
signal join_progress(stage: String, elapsed: float)

enum State { OFFLINE, HOSTING, JOINED, RECONNECTING, ERROR }
var raid_map_id := "world"

const PROFILE_PATH := "user://net_profile.cfg"
## 握手最久等多久（秒）。到点没回话的连接直接踢掉。
const HANDSHAKE_TIMEOUT := 10.0

## 会话状态机（NET-02）。ERROR 是终态，要回 OFFLINE 得显式 `reset()`。
var state: int = State.OFFLINE
## 本机昵称（主菜单输入，存 user 档；CLI --name= 直接覆盖）
var nickname := "队员"
## 最近一次应用层 ping 的往返毫秒数（客户端测服务器；服务器测各 peer 见 _rtt）
var ping_ms := 0
var last_error := ""
## 我在网络里的 net_id。OFFLINE = 0，进会后由 welcome 包指定（主机恒 1）。
var local_id := 0
## 客户端：`join()` 开始建连的时刻（毫秒）。拿到 welcome 后清零。
var _join_started_at := 0
var _join_progress_at := 0
## 注册表：net_id -> {"name": String, "faction": String}。权威侧是事实，
## 客户端存最近一次下发的副本（玩家列表 / 名牌 / 队伍豁免都读它）。
var roster := {}
## 进程级会话身份：只存在内存，同进程内稳定；进程重启一定换新。
var session_id := ""
## 重连令牌：按本进程 session_id + 单调序号生成，主动退出 / 关窗时清空。
var reconnect_token := ""
## 客户端：welcome 包带来的重连快照（位置 / 背包 / 钱包），`NetService` 落地。
var restore_snapshot := {}
## 诊断计数：跨房间拒绝、重连到期、重连传输尝试；独立回归直接读它们。
var stale_room_rejects := 0
var rejoin_expiries := 0
var rejoin_attempts := 0
var last_stale_room := ""

var _cli_role := -1
## 角色是否已经被主场景的 NetService 认领。连接必须等 `Main/NetService`
## 真的进树之后再发；在菜单里就 join 的话，服务器第一包 RPC 会打在
## 不存在的节点路径上，Godot 直接丢包并断开（"Requested node was not found"）。
var _cli_consumed := false
var _cli_port := NetDefs.DEFAULT_PORT
var _cli_host := "127.0.0.1"
var _cli_team := ""
var _cli_auto_team := false
## 服务器：握手还没完成的 peer 集合（按 id 记到达时刻）
var _handshaking := {}
## 服务器：每个 peer 的最近 RTT（毫秒），玩家列表用
var _rtt := {}
var _ping_seq := 0
var _ping_sent := {}
var _ping_timer := 0.0
## 客户端：被服务器明确踢掉（版本不符 / 房间满）时置位，不再自动重连
var _kicked := false
var _rejoin_host := ""
var _rejoin_port := 0
var _rejoin_deadline := 0.0
var _rejoin_timer := 0.0
## 断线时锁定的房间：重连 hello 要带它，房间换过就直接拒绝旧局令牌。
var _rejoin_room := ""
## 权威侧当前一局的房间 ID。HOSTING 进程内每次开新局都递增。
var _authority_room := ""
## 客户端从 welcome / 世界摘要同步的服务器房间 ID；OFFLINE 恒空。
var _server_room := ""
var _room_serial := 0
var _token_serial := 0
## BUG.56 ｜ 权威侧局号 / seed：只存在 autoload 内存，场景重载不丢；
## 只有服务器裁决「开新一局」才递增。房间 ID 由 create_host() 另算一份。
var round_index := 1
var round_seed := 0
## 客户端收到新局广播 → 完成重建之间的短标记：这段窗口不进 60 s 重连。
var _pending_new_round := false
## BUG.56 ｜ 重连窗口内「带旧房间握手却没等到 welcome」的连续次数。
## 连续失败说明服务器已经换局（NEW_ROUND 广播可能没赶上断线），
## 这时不能再拿旧局令牌撞 60 s 窗口，要按当前局重新入局。
var _rejoin_fail_streak := 0
var _drop_old_round_on_welcome := false
var _exit_notified := false
var _transport_closing := false
## 服务器：peer → 最近一次 hello 报的重连令牌（掉线快照的钥匙）
var _tokens := {}
## 刚断开的 peer 在 ENet 侧还会短暂出现在 get_peers()；ping 时跳过。
var _dead_peers := {}


func _ready() -> void:
	_load_profile()
	_ensure_session_identity()
	_ensure_reconnect_token()
	_ensure_round_seed()
	_parse_args()
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _notification(what: int) -> void:
	# 关窗、进程退出或 autoload 退树都按“主动结束进程会话”处理；会话身份、
	# 重连窗口与掉线快照只存在内存，绝不写回 user://net_profile.cfg。
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if _exit_notified:
			return
		_exit_notified = true
		end_process_session()


func _process(delta: float) -> void:
	_tick_ping(delta)
	_tick_rejoin(delta)
	_expire_handshakes()
	_tick_join_progress()


# ---------------------------------------------------------------- 进程 / 房间边界

func _ensure_session_identity() -> void:
	if session_id != "":
		return
	var stamp := int(Time.get_unix_time_from_system() * 1000.0)
	var nonce := "%08x" % (randi() & 0xFFFFFFFF)
	session_id = "%x-%x-%s" % [OS.get_process_id(), stamp, nonce]


func _ensure_reconnect_token() -> void:
	if reconnect_token != "":
		return
	_ensure_session_identity()
	_token_serial += 1
	reconnect_token = "%s-t%d" % [session_id, _token_serial]


func _ensure_authority_room() -> void:
	if state != State.HOSTING or _authority_room != "":
		return
	_ensure_session_identity()
	_room_serial += 1
	_authority_room = "%s-r%d" % [session_id, _room_serial]
	_server_room = _authority_room


## 本进程身份。同进程内主动离场 / 重开局都不变；不同进程 PID 与随机 nonce 不同。
func process_session_id() -> String:
	_ensure_session_identity()
	return session_id


## 权威房间 ID：HOSTING 返回本局房间；CLIENT 返回已同步的服务器房间；
## OFFLINE 恒返回空字符串（稳定语义，NetService 的旧局快照校验会因此拒绝空房间）。
func authority_room_id() -> String:
	if state == State.OFFLINE:
		return ""
	if state == State.HOSTING:
		_ensure_authority_room()
		return _authority_room
	return _server_room


## 我当前认的房间：HOSTING 是权威房间，CLIENT / RECONNECTING / 被踢后仍是
## 最近同步的服务器房间；OFFLINE 恒空。NetSync 用它丢掉旧局迟到的摘要。
func room_id() -> String:
	if state == State.OFFLINE:
		return ""
	if state == State.HOSTING:
		_ensure_authority_room()
		return _authority_room
	return _server_room


## 客户端从 welcome / 世界摘要同步服务器房间；同房间幂等，跨房间走拒绝路径。
func set_server_room_id(room: String) -> void:
	var clean := room.strip_edges()
	if clean == "":
		return
	if state == State.HOSTING:
		_ensure_authority_room()
		if clean != _authority_room:
			_reject_stale_server_room(clean)
		else:
			_server_room = clean
		return
	if _server_room != "" and _server_room != clean:
		_reject_stale_server_room(clean)
		return
	_server_room = clean
	if state == State.RECONNECTING and _rejoin_room == "":
		_rejoin_room = clean


## 同进程新开一局：换房间 ID，并清掉旧 peer 的令牌表，旧快照不能命中新局。
func new_room() -> String:
	_ensure_session_identity()
	_room_serial += 1
	_authority_room = "%s-r%d" % [session_id, _room_serial]
	_server_room = _authority_room
	_tokens.clear()
	print("[session] 新局房间 room=%s round=%d" % [_authority_room, round_index])
	return _authority_room


# ---------------------------------------------------------------- BUG.56 新局边界


## 进程第一次起服时给一个稳定 seed；之后只有开新局才换，不随 reload 重置。
func _ensure_round_seed() -> void:
	if round_seed != 0:
		return
	_ensure_session_identity()
	round_seed = int(hash("%s-r%d" % [session_id, round_index])) & 0x7FFFFFFF


## 权威侧裁决「开新一局」：局号 +1、seed 换新。房间 ID 由随后的
## create_host() → new_room() 递增，两者共同构成「新旧局不复用」的判据。
func mark_new_round(reason := "gm") -> int:
	_ensure_session_identity()
	round_index += 1
	round_seed = int(hash("%s-r%d-%d" % [
		session_id, round_index, Time.get_unix_time_from_system()])) & 0x7FFFFFFF
	print("[session] BUG.56 开新局 #%d seed=%d reason=%s room=%s" % [
		round_index, round_seed, reason, _authority_room])
	return round_index


## 客户端收到服务器新局广播：丢弃旧房间 / 重连令牌 / 掉线快照，
## 并标记「不进 60 s 重连窗口」——那扇门只会拿旧局令牌去撞新局。
func note_new_round(index: int, seed_value: int) -> void:
	round_index = maxi(round_index, index)
	round_seed = seed_value
	_pending_new_round = true
	_clear_rejoin_window()
	restore_snapshot = {}
	reconnect_token = ""
	_server_room = ""
	_rejoin_room = ""
	roster.clear()
	local_id = 0
	_kicked = false
	print("[session] 收到服务器新局 #%d seed=%d，清旧会话并重建入局" % [
		round_index, round_seed])


## 供 GM 状态页 / join_game.bat 探测：一次读出局号、seed、房间与进程身份。
func round_state() -> Dictionary:
	_ensure_round_seed()
	return {
		"round": round_index,
		"seed": round_seed,
		"room": authority_room_id(),
		"session": process_session_id(),
		"pending_new_round": _pending_new_round,
	}


## 开新局要重载当前场景，重载后 boot() 会再问一次 CLI 角色；
## force_role() 把已消费的角色重新挂上，避免服务器退回单机 / 客户端退回菜单。
func prepare_authority_restart(role_value: int, port_value: int) -> void:
	force_role(role_value, port_value)


## 公开给 NetService 用：断开所有 ENet peer（服务器重建世界前必须先断）。
func close_transport() -> void:
	_close_transport()


## 关窗 / 主动结束进程会话：关传输、清 CLI 意图、重连窗口、快照、令牌与房间。
func end_process_session() -> void:
	_close_transport()
	clear_cli_role()
	reset()


## 独立测试用：把 NetSession 的全部边界字段烤成可 JSON 化的字典。
func debug_state() -> Dictionary:
	var peer := multiplayer.multiplayer_peer
	# Godot 4 的 autoload 默认挂 OfflineMultiplayerPeer；它不算连着旧对局。
	var has_transport := peer != null and not (peer is OfflineMultiplayerPeer)
	return {
		"state": state,
		"is_online": is_online(),
		"is_reconnecting": is_reconnecting(),
		"has_peer": has_transport,
		"kicked": _kicked,
		"session_id": session_id,
		"reconnect_token": reconnect_token,
		"room_id": room_id(),
		"authority_room_id": authority_room_id(),
		"server_room_id": _server_room,
		"rejoin_host": _rejoin_host,
		"rejoin_port": _rejoin_port,
		"rejoin_deadline": _rejoin_deadline,
		"rejoin_left": reconnect_left(),
		"rejoin_room": _rejoin_room,
		"restore_snapshot_size": restore_snapshot.size(),
		"round_index": round_index,
		"round_seed": round_seed,
		"pending_new_round": _pending_new_round,
		"stale_room_rejects": stale_room_rejects,
		"rejoin_expiries": rejoin_expiries,
		"rejoin_attempts": rejoin_attempts,
		"last_stale_room": last_stale_room,
		"cli_role": cli_role(),
		"has_cli_role": has_cli_role(),
		"protocol": NetDefs.PROTOCOL_VERSION,
	}


func debug_set_joined_room(room: String) -> void:
	reset()
	_server_room = ""
	_kicked = false
	local_id = 2
	_set_state(State.JOINED)
	set_server_room_id(room)


func debug_arm_rejoin(host: String, port: int, seconds := 5.0) -> void:
	_ensure_reconnect_token()
	_rejoin_host = host
	_rejoin_port = port
	_rejoin_room = _server_room
	_rejoin_deadline = Time.get_ticks_msec() + int(maxf(0.0, seconds) * 1000.0)
	# 测试夹具不真的每秒敲端口；要验证尝试链时显式调 _reconnect_transport()。
	_rejoin_timer = 1.0
	_kicked = false
	_set_state(State.RECONNECTING)


func debug_expire_rejoin() -> void:
	if state != State.RECONNECTING:
		_set_state(State.RECONNECTING)
	_rejoin_deadline = Time.get_ticks_msec() - 1.0
	_tick_rejoin(0.0)


func _close_transport() -> void:
	if _transport_closing:
		return
	_transport_closing = true
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	_transport_closing = false


func _clear_rejoin_window() -> void:
	_close_rejoin_window()
	_rejoin_host = ""
	_rejoin_port = 0


func _close_rejoin_window() -> void:
	_rejoin_deadline = 0.0
	_rejoin_timer = 0.0
	_rejoin_room = ""


func _expire_rejoin_window() -> void:
	rejoin_expiries += 1
	_clear_rejoin_window()
	restore_snapshot = {}
	reconnect_token = ""
	_fail("重连窗口（%.0f s）已过，进程不再续期" % NetDefs.RECONNECT_WINDOW)


func _reject_stale_server_room(room: String) -> void:
	stale_room_rejects += 1
	last_stale_room = room
	last_error = "跨房间旧局状态 got=%s mine=%s" % [room, room_id()]
	print("[session] stale_room 拒绝：%s" % last_error)
	_kicked = true
	restore_snapshot = {}
	_clear_rejoin_window()
	reconnect_token = ""
	_close_transport()
	roster.clear()
	local_id = 0
	_set_state(State.ERROR)
	session_error.emit(3, last_error)
	disconnected.emit("stale_room")


## 服务器握手时校验客户端声明的房间：空值兼容旧工具，非空必须等于当前权威房间。
func accept_hello_room(room: String) -> bool:
	var clean := room.strip_edges()
	var mine := authority_room_id()
	if clean == "" or mine == "" or clean == mine:
		return true
	stale_room_rejects += 1
	last_stale_room = clean
	last_error = "跨房间重连令牌 got=%s mine=%s" % [clean, mine]
	print("[session] stale_room 拒绝 hello：%s" % last_error)
	return false


func _reload_for_new_round() -> void:
	get_tree().reload_current_scene()


## 拒绝旧房间 hello 时，用既有 _cli_kicked 的结构化 reason 补发当前局号再断开。
## 刻意不新增 RPC 方法：Godot 节点方法表校验和两端不一致时，整条
## NetSession RPC 链路会失效（实机报错 "The rpc node checksum failed"）。
func _notify_new_round_and_kick(id: int) -> void:
	_cli_kicked.rpc_id(id, "new_round|%d|%d" % [round_index, round_seed])
	await get_tree().create_timer(0.25).timeout
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id)


func _hello_room() -> String:
	if state == State.RECONNECTING and _rejoin_room != "":
		# BUG.56 兜底：连续两次带旧房间握手都没拿到 welcome，说明服务器已换局。
		# 丢掉旧房间 / 旧快照，改报空房间当新客户端按当前局重新入局。
		# 服务器对空房间放行并回 welcome（带新 room），客户端不再卡在
		# stale_room 拒绝 → 60 s 重连窗口耗尽的老路径。
		if _rejoin_fail_streak >= 2:
			print("[session] 旧局握手连续失败 → 丢弃旧房间，按服务器当前局重新入局")
			_drop_old_round_on_welcome = true
			_rejoin_room = ""
			_server_room = ""
			restore_snapshot = {}
			return ""
		return _rejoin_room
	# 新客户端的 welcome 才是房间事实来源；迟到摘要先写进来的旧房间不能带进 hello。
	if local_id == 0 and _rejoin_room == "":
		return ""
	return _server_room


# ---------------------------------------------------------------- CLI / 档案

func _parse_args() -> void:
	var sources: Array[PackedStringArray] = [
		OS.get_cmdline_args(), OS.get_cmdline_user_args()]
	for src in sources:
		for a in src:
			_apply_arg(a as String)


func _apply_arg(a: String) -> void:
	if a == "--server":
		_cli_role = NetDefs.Role.SERVER
	elif a == "--listen":
		_cli_role = NetDefs.Role.LISTEN
	elif a.begins_with("--client"):
		_cli_role = NetDefs.Role.CLIENT
		var v := a.split("=", false, 1)
		if v.size() > 1:
			_cli_host = v[1]
	elif a.begins_with("--port="):
		_cli_port = int(a.split("=", false, 1)[1])
	elif a.begins_with("--team="):
		_cli_team = str(a.split("=", false, 1)[1]).strip_edges()
	elif a == "--auto-team":
		# 机器人 / 自动化才用：拿到选队包就直接回话，不弹面板。
		_cli_auto_team = true
	elif a.begins_with("--name="):
		# CLI 昵称只对这次进程生效：工具 / 双开测试拉起的客户端会把
		# `--name=` 写进共享的 user://net_profile.cfg，把本机玩家的昵称也改掉。
		nickname = str(a.split("=", false, 1)[1]).strip_edges()


## CLI 指定的角色；没给参数返回 -1（主菜单 / 单机自定）。
func cli_role() -> int:
	return _cli_role


## 菜单 / 工具场景用：还有没有"待进场的角色"。主场景 boot 之后变成 false。
func has_cli_role() -> bool:
	return _cli_role >= 0 and not _cli_consumed


## 主场景的 NetService 认领一次角色；重复调用返回 -1（避免二次建服 / 二次 join）。
func take_cli_role() -> int:
	if not has_cli_role():
		return -1
	_cli_consumed = true
	return _cli_role


## 主菜单"创建主机"：只登记意图，等主场景加载完再由 NetService 起服。
func begin_menu_host(port_value: int) -> void:
	_cli_role = NetDefs.Role.LISTEN
	_cli_port = port_value
	_cli_consumed = false


## 主菜单"加入"：同理，先切场景再连接，保证 RPC 节点路径已经存在。
func begin_menu_join(host_value: String, port_value: int) -> void:
	_cli_role = NetDefs.Role.CLIENT
	_cli_host = host_value
	_cli_port = port_value
	_cli_consumed = false


## 回主菜单 / 单机：清掉待进场角色，菜单不会自动再进一局。
func clear_cli_role() -> void:
	_cli_role = -1
	_cli_consumed = false
	_clear_rejoin_window()
	restore_snapshot = {}
	reconnect_token = ""
	_server_room = ""


## 测试 / 工具注入：不经命令行直接定角色与端口（mp_smoke 的主机进程用，
## 客户端进程照常走 --client= 参数）。
func force_role(role_value: int, port_value: int) -> void:
	_cli_role = role_value
	_cli_port = port_value
	_cli_consumed = false


func cli_port() -> int:
	return _cli_port


func cli_host() -> String:
	return _cli_host


func cli_team() -> String:
	return _cli_team


## 机器人模式：`--team=` 只当默认值，还是拿到选队包就直接回话。
func cli_auto_team() -> bool:
	return _cli_auto_team


func _load_profile() -> void:
	var cf := ConfigFile.new()
	if cf.load(PROFILE_PATH) != OK:
		return
	nickname = str(cf.get_value("net", "nickname", nickname))


func _save_profile() -> void:
	var cf := ConfigFile.new()
	cf.set_value("net", "nickname", nickname)
	cf.save(PROFILE_PATH)


# ---------------------------------------------------------------- 会话状态

func is_online() -> bool:
	return state == State.HOSTING or state == State.JOINED


## 断线重连窗口进行中（NET-10）。测试 / HUD 都用它判断"被踢了还没回来"，
## 不能拿 local_player()/roster 判断 —— 那两个在断线刚发生时还是旧值。
func is_reconnecting() -> bool:
	return state == State.RECONNECTING


## 存档 / 世界推进只认权威侧（NET-11）：单机与主机的本进程算权威。
func is_authority() -> bool:
	return NetService.simulates(get_tree())


func create_host(port := NetDefs.DEFAULT_PORT, max_players := 12) -> Error:
	_close_transport()
	reset()
	new_room()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, maxi(max_players, 2))
	if err != OK:
		_fail("create_server 失败 err=%d port=%d" % [err, port])
		return err
	multiplayer.multiplayer_peer = peer
	local_id = 1
	_set_state(State.HOSTING)
	roster[local_id] = {"name": nickname, "faction": NetDefs.TEAM_BLUE}
	roster_changed.emit()
	print("[session] 主机会话就绪 port=%d 上限=%d" % [port, max_players])
	return OK


func join(host: String, port := NetDefs.DEFAULT_PORT) -> Error:
	_close_transport()
	reset()
	_server_room = ""
	_ensure_reconnect_token()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, port)
	if err != OK:
		_fail("连接 %s:%d 失败 err=%d" % [host, port, err])
		return err
	multiplayer.multiplayer_peer = peer
	_rejoin_host = host
	_rejoin_port = port
	_kicked = false
	_join_started_at = Time.get_ticks_msec()
	_join_progress_at = 0
	_set_state(State.JOINED)
	print("[session] 正在加入 %s:%d" % [host, port])
	join_progress.emit("connecting", 0.0)
	return OK


func _tick_join_progress() -> void:
	if _join_started_at <= 0 or is_reconnecting():
		return
	var elapsed := float(Time.get_ticks_msec() - _join_started_at) / 1000.0
	var stage := "connecting"
	if local_id > 0:
		# welcome 到了，但服务器还没给替身 / 选队包：仍然要显示等待原因。
		stage = "waiting_spawn"
	elif _transport_ready():
		stage = "handshake"
	var bucket := int(elapsed * 2.0)
	if bucket == _join_progress_at and elapsed > 0.5:
		return
	_join_progress_at = bucket
	join_progress.emit(stage, elapsed)


## 主动离开（NET-02 / NET-04）：回主菜单、回单机都走这里。
func leave() -> void:
	end_process_session()


## 客户端点了联机状态面板的“重试”：用同一入口重建传输，不回主菜单。
func retry_join() -> void:
	join(_cli_host, _cli_port)


## 替身已经落地或选队面板已显示：停止入场进度广播。
func mark_join_finished() -> void:
	_join_started_at = 0
	_join_progress_at = 0


## 清回离线态。主菜单「单机开始」与重新建主前都调它。
func reset() -> void:
	# BUG.56：round_index / round_seed 是进程级局号，reload 当前场景后必须保留，
	# 否则「连续 3 次开新局 3/3 递增」的判据会被 create_host() 抹掉。
	_handshaking.clear()
	_ping_sent.clear()
	_rtt.clear()
	_tokens.clear()
	roster.clear()
	restore_snapshot = {}
	local_id = 0
	ping_ms = 0
	_kicked = false
	reconnect_token = ""
	_rejoin_fail_streak = 0
	_drop_old_round_on_welcome = false
	_clear_rejoin_window()
	_server_room = ""
	_authority_room = ""
	_join_started_at = 0
	_join_progress_at = 0
	_set_state(State.OFFLINE)


func _fail(msg: String) -> void:
	last_error = msg
	_set_state(State.ERROR)
	print("[session] 错误：%s" % msg)
	session_error.emit(1, msg)


func _set_state(s: int) -> void:
	if state == s:
		return
	state = s
	state_changed.emit(s)


## 注册表别名：`NetService` / HUD 都读这份。
func player_name(net_id: int) -> String:
	var row := roster.get(net_id, {}) as Dictionary
	return str(row.get("name", "玩家%d" % net_id))


func faction_of(net_id: int) -> String:
	var row := roster.get(net_id, {}) as Dictionary
	return str(row.get("faction", ""))


## 服务器：登记一个人（建替身后由 NetService 调）。
func register_player(net_id: int, faction: String) -> void:
	var row := roster.get(net_id, {}) as Dictionary
	var nm := str(row.get("name", ""))
	if nm == "":
		nm = "玩家%d" % net_id
	roster[net_id] = {"name": nm, "faction": faction}
	roster_changed.emit()


func set_player_name(net_id: int, name: String) -> void:
	var row := roster.get(net_id, {}) as Dictionary
	row["name"] = name
	roster[net_id] = row
	roster_changed.emit()


func unregister_player(net_id: int) -> void:
	roster.erase(net_id)
	roster_changed.emit()


## 服务器：把注册表打成下发包 [[id, name, faction], ...]
func roster_payload() -> Array:
	var out: Array = []
	for id in roster:
		var row := roster[id] as Dictionary
		out.append([int(id), str(row.get("name", "")), str(row.get("faction", ""))])
	return out


func apply_roster(payload: Array) -> void:
	roster.clear()
	for e in payload:
		var row := e as Array
		if row.size() < 3:
			continue
		roster[int(row[0])] = {"name": str(row[1]), "faction": str(row[2])}
	roster_changed.emit()


## 某个 peer 的最近 RTT（服务器侧，玩家列表用）。没有就 -1。
func rtt_of(net_id: int) -> int:
	return int(_rtt.get(net_id, -1))


func set_rtt(net_id: int, ms: int) -> void:
	_rtt[net_id] = ms


# ---------------------------------------------------------------- 握手（版本 + 昵称）

func _on_peer_connected(id: int) -> void:
	print("[session] peer_connected id=%d state=%s" % [id, State.keys()[state]])
	if state != State.HOSTING:
		return
	_dead_peers.erase(id)
	# 新连接先握手再放行：版本不符 / 超时不回话的当场踢（NET-04）。
	_handshaking[id] = Time.get_ticks_msec()


func _expire_handshakes() -> void:
	if _handshaking.is_empty():
		return
	var now := Time.get_ticks_msec()
	for id in _handshaking.keys():
		if now - int(_handshaking[id]) > HANDSHAKE_TIMEOUT * 1000.0:
			_handshaking.erase(id)
			print("[session] peer %d 握手超时，踢出" % int(id))
			_kick(int(id), "handshake_timeout")
			handshake_done.emit(int(id), false)


func _kick(id: int, reason: String) -> void:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		_cli_kicked.rpc_id(id, reason)
		(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id)


## 客户端 → 服务器：报版本、昵称、重连令牌、声明的旧局房间（v19 追加，默认空）。
@rpc("any_peer", "call_remote", "reliable")
func _srv_hello(version: int, nick: String, token: String, room := "", map_id := "world") -> void:
	if state != State.HOSTING:
		return
	var id := multiplayer.get_remote_sender_id()
	if version != NetDefs.PROTOCOL_VERSION:
		print("[session] peer %d 协议版本不符（他 %d / 本机 %d），拒绝" % [
			id, version, NetDefs.PROTOCOL_VERSION])
		_kick(id, "version")
		_handshaking.erase(id)
		handshake_done.emit(id, false)
		return
	if map_id != raid_map_id:
		print("[session] map_mismatch peer=%d client=%s server=%s" % [id, map_id, raid_map_id])
		_kick(id, "地图不同，请使用与主机相同的地图")
		_handshaking.erase(id)
		handshake_done.emit(id, false)
		return
	if not accept_hello_room(room):
		# BUG.56：带旧房间来握手 = 服务器已经换过局。广播可能没赶上断开，
		# 这里单点补发当前局号，让客户端清旧会话按新局重进，而不是拿旧令牌
		# 在 60 s 重连窗口里反复撞墙（实机日志已复现这条路径）。
		_notify_new_round_and_kick(id)
		_handshaking.erase(id)
		handshake_done.emit(id, false)
		return
	_handshaking.erase(id)
	set_player_name(id, nick.strip_edges().substr(0, 16))
	_tokens[id] = token
	# 重连令牌命中快照的话，welcome 里把快照捎回去（NET-10，由 NetService 落地）。
	var svc := NetService.of(get_tree())
	var snap := {} if svc == null else svc.left_snapshot_for(token)
	_cli_welcome.rpc_id(id, NetDefs.PROTOCOL_VERSION, id, roster_payload(),
		snap, not snap.is_empty(), authority_room_id())
	handshake_done.emit(id, true)


## 服务器 → 客户端：版本确认 + net_id + 注册表 + 快照 + 房间 ID（v19 追加，默认空）。
@rpc("authority", "call_remote", "reliable")
func _cli_welcome(version: int, your_id: int, payload: Array, snap: Dictionary,
		has_snap: bool, room := "") -> void:
	if version != NetDefs.PROTOCOL_VERSION:
		_fail("服务器协议版本不符（他 %d / 本机 %d）" % [version, NetDefs.PROTOCOL_VERSION])
		leave()
		return
	if room != "" and _rejoin_room != "" and room != _rejoin_room:
		_reject_stale_server_room(room)
		return
	if room != "" and _server_room != "" and room != _server_room:
		_reject_stale_server_room(room)
		return
	if room != "":
		_server_room = room
	local_id = your_id
	# welcome 只是会话层就绪，服务器还要弹选队 / 下发替身。重新计时这一段，
	# 让 HUD 能区分“连不上服务器”和“已入会但没有角色”。
	_join_started_at = Time.get_ticks_msec()
	_join_progress_at = 0
	apply_roster(payload)
	restore_snapshot = snap if has_snap else {}
	# BUG.56：按当前局重新入局时，服务器仍可能按旧重连令牌捎回上一局快照，
	# 那一帧会把背包 / 位置回滚成旧局读数，必须丢掉。
	if _drop_old_round_on_welcome:
		restore_snapshot = {}
		_drop_old_round_on_welcome = false
	_rejoin_fail_streak = 0
	_close_rejoin_window()
	# BUG.56：已经拿着新局的 welcome 落地，短标记用完即清，别污染下一次掉线。
	_pending_new_round = false
	if state == State.RECONNECTING:
		_set_state(State.JOINED)
		reconnected.emit()
		print("[session] 重连成功，快照恢复=%s room=%s" % [str(has_snap), _server_room])
	else:
		_set_state(State.JOINED)


## 服务器 → 被踢的客户端：说明原因再断线（避免他把"被踢"当网络故障去重连）。
@rpc("authority", "call_remote", "reliable")
func _cli_kicked(reason: String) -> void:
	# BUG.56 兜底：服务器已换局、旧房间 hello 被拒。reason 带新局号 / seed，
	# 客户端清旧会话并重载主场景重新入局，而不是当成「被踢」卡死。
	if reason.begins_with("new_round|"):
		var parts := reason.split("|")
		note_new_round(int(parts[1]) if parts.size() > 1 else round_index,
			int(parts[2]) if parts.size() > 2 else round_seed)
		force_role(NetDefs.Role.CLIENT, _cli_port)
		_kicked = false
		last_error = ""
		print("[session] 服务器已开新局 #%d｜旧会话作废，客户端重建入局" % round_index)
		call_deferred("_reload_for_new_round")
		return
	_kicked = true
	last_error = "被服务器拒绝：%s" % reason
	print("[session] %s" % last_error)
	session_error.emit(2, last_error)


func wait_handshake(id: int, timeout := HANDSHAKE_TIMEOUT) -> bool:
	# 服务器侧：等 peer_connected 起算的握手结果。
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if not _handshaking.has(id):
			return true
		await get_tree().create_timer(0.05).timeout
	_handshaking.erase(id)
	return false


func _on_connected_to_server() -> void:
	# 每次重连成功握手都记一次；welcome 到位就清零。连续失败由 _hello_room
	# 判成「服务器已开新局」，避免旧房间令牌在窗口里无限撞墙。
	if state == State.RECONNECTING:
		_rejoin_fail_streak += 1
	_ensure_reconnect_token()
	_srv_hello.rpc_id(1, NetDefs.PROTOCOL_VERSION, nickname,
		reconnect_token, _hello_room(), raid_map_id)


func _on_peer_disconnected(id: int) -> void:
	if state != State.HOSTING:
		return
	# ENet 清理旧 peer 的窗口可能跨过 1 秒；ping 广播用 3 秒灰度避免刷
	# "Invalid target peer"。新 peer 用新 id，不受旧 id 过滤影响。
	_dead_peers[id] = Time.get_ticks_msec() + 10000
	_handshaking.erase(id)
	_ping_sent.erase(id)
	_rtt.erase(id)
	_tokens.erase(id)


## 服务器主动 disconnect 时 ENet 不一定回抛 peer_disconnected；由 NetService
## 在踢人前显式登记，ping / 周期包立刻跳过这个旧 id。
func note_peer_gone(id: int) -> void:
	_dead_peers[id] = Time.get_ticks_msec() + 10000
	_handshaking.erase(id)
	_ping_sent.erase(id)
	_rtt.erase(id)


## 某个 peer 最后报的重连令牌（NetService 做掉线快照时用）。没有返回 ""。
func last_token_of(id: int) -> String:
	return str(_tokens.get(id, ""))


## 客户端：服务器断了 → 60 s 窗口内自动重连（NET-10）；被踢不重连。
func _on_server_disconnected() -> void:
	if _transport_closing or state != State.JOINED:
		return
	# BUG.56：服务器已广播新局，这次断开是预期动作。绝不能进 60 s 重连窗口，
	# 否则客户端会拿旧房间令牌去撞新服务器（accept_hello_room 直接拒绝 → ERROR）。
	# 客户端重建由 NetService._cli_new_round 的 reload_current_scene() 负责。
	if _pending_new_round:
		_pending_new_round = false
		_clear_rejoin_window()
		restore_snapshot = {}
		_set_state(State.ERROR)
		disconnected.emit("new_round")
		return
	roster.clear()
	local_id = 0
	if _kicked:
		_clear_rejoin_window()
		restore_snapshot = {}
		_set_state(State.ERROR)
		disconnected.emit("kicked")
		return
	_ensure_reconnect_token()
	_rejoin_room = _server_room
	if _rejoin_host == "":
		_rejoin_host = _cli_host
		_rejoin_port = _cli_port
	_rejoin_deadline = Time.get_ticks_msec() + int(NetDefs.RECONNECT_WINDOW * 1000.0)
	_rejoin_timer = 0.0
	_rejoin_fail_streak = 0
	_set_state(State.RECONNECTING)
	print("[session] 服务器断开，%.0f 秒内自动重连 room=%s" % [
		NetDefs.RECONNECT_WINDOW, _rejoin_room])
	disconnected.emit("host_left")


func _tick_rejoin(delta: float) -> void:
	if state != State.RECONNECTING or _rejoin_deadline <= 0.0:
		return
	if Time.get_ticks_msec() > _rejoin_deadline:
		_expire_rejoin_window()
		return
	_rejoin_timer -= delta
	if _rejoin_timer > 0.0:
		return
	_rejoin_timer = 1.0
	_reconnect_transport()


## 重连只换 ENet 传输，绝不调 reset() / join()：deadline、房间、令牌必须原样保留。
func _reconnect_transport() -> bool:
	rejoin_attempts += 1
	if _rejoin_host == "":
		return false
	_close_transport()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(_rejoin_host, _rejoin_port)
	if err != OK:
		print("[session] 重连传输失败 err=%d host=%s:%d" % [
			err, _rejoin_host, _rejoin_port])
		return false
	multiplayer.multiplayer_peer = peer
	print("[session] 尝试重连 %s:%d room=%s …" % [
		_rejoin_host, _rejoin_port, _rejoin_room])
	return true


## 还剩多少秒进重连窗口（HUD 进度条用）。不在窗口期返回 -1。
func reconnect_left() -> float:
	if state != State.RECONNECTING or _rejoin_deadline <= 0.0:
		return -1.0
	return maxf(0.0, float(_rejoin_deadline - Time.get_ticks_msec()) / 1000.0)


# ---------------------------------------------------------------- 应用层 ping（NET-20/22）

func _tick_ping(delta: float) -> void:
	_ping_timer += delta
	if _ping_timer < NetDefs.PING_INTERVAL:
		return
	_ping_timer = 0.0
	if not is_online():
		return
	# 状态机说"在线"不等于传输层真的连着：掉线到 _on_server_disconnected
	# 之间有一帧窗口，重连握手期间 peer 也可能还没 CONNECTED。对着未连接的
	# peer 发 RPC 会每帧刷 "multiplayer peer which is not connected"。
	if not _transport_ready():
		return
	_ping_seq += 1
	_ping_sent[_ping_seq] = Time.get_ticks_msec()
	if state == State.HOSTING:
		# 主机给每个远端 peer 发一轮，玩家列表里每个人的 ping 都有数
		for id in multiplayer.get_peers():
			if int(_dead_peers.get(int(id), 0)) > Time.get_ticks_msec():
				continue
			_cli_ping.rpc_id(id, _ping_seq)
	elif state == State.JOINED:
		_srv_ping.rpc_id(1, _ping_seq)


## 传输层是否真能发 RPC（peer 存在且已 CONNECTED）。
## 判断"能不能发"永远以这里为准，别只看状态机的 HOSTING / JOINED。
func _transport_ready() -> bool:
	var peer := multiplayer.multiplayer_peer
	if peer == null:
		return false
	return peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


## 客户端 → 服务器：探活。
@rpc("any_peer", "call_remote", "reliable")
func _srv_ping(seq: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if id <= 0:
		return
	_cli_pong.rpc_id(id, seq)


## 服务器 → 客户端：回应探活。
@rpc("authority", "call_remote", "reliable")
func _cli_pong(seq: int) -> void:
	var sent := int(_ping_sent.get(seq, 0))
	if sent <= 0:
		return
	_ping_sent.erase(seq)
	ping_ms = Time.get_ticks_msec() - sent


## 服务器 → 客户端：测 RTT。
@rpc("authority", "call_remote", "reliable")
func _cli_ping(seq: int) -> void:
	_srv_pong.rpc_id(1, seq)


## 双向共用：谁收到 pong 谁记 RTT。
@rpc("any_peer", "call_local", "reliable")
func _srv_pong(seq: int) -> void:
	var sent := int(_ping_sent.get(seq, 0))
	if sent <= 0:
		return
	_ping_sent.erase(seq)
	var ms := Time.get_ticks_msec() - sent
	var id := multiplayer.get_remote_sender_id()
	if id > 1:
		set_rtt(id, ms)
