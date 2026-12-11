extends Node
## BUG.19 独立门禁：进程 / 房间边界、关窗重启、NET-10 重连窗口与旧局快照。
## 不加载 main.tscn；只跑 autoload NetSession 的状态机与 NetService 快照夹具。
## 结束打印 `[session-boundary] 断言=N 失败=0`，失败时退出码 1。

const SELF_SCENE := "res://games/duckov/tools/net_session_boundary_test.tscn"
const CHILD_FLAG := "--session-boundary-child="
const CHILD_MARK := "[session-boundary-child] "
const RESTARTS := 10

var _asserts := 0
var _fails := 0
var _log_anomalies := 0
var _session: Node = null


func _ready() -> void:
	_session = get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with(CHILD_FLAG):
			_run_child(str(a))
			return
	_run()


func _run_child(flag: String) -> void:
	print(CHILD_MARK + JSON.stringify(_state()))
	get_tree().quit(0)


func _state() -> Dictionary:
	return _session.call("debug_state") as Dictionary


func _check(desc: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	var suffix := "" if detail == "" else " detail=" + detail
	print("[session-boundary] %s %s%s" % ["PASS" if ok else "FAIL", desc, suffix])


func _as_int(d: Dictionary, key: String) -> int:
	return int(d.get(key, 0))


func _as_float(d: Dictionary, key: String) -> float:
	return float(d.get(key, 0.0))


func _as_str(d: Dictionary, key: String) -> String:
	return str(d.get(key, ""))


func _as_bool(d: Dictionary, key: String) -> bool:
	return bool(d.get(key, false))


func _finish() -> void:
	print("[session-boundary] 断言=%d 失败=%d" % [_asserts, _fails])
	print("[session-boundary] 日志异常=%d" % _log_anomalies)
	get_tree().quit(0 if _fails == 0 else 1)


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if str(a) == "--session-boundary-fail-probe":
			_check("失败退出码探针", false, "forced_fail")
			_finish()
			return
	_test_protocol_and_offline()
	_test_rejoin_window()
	_test_debug_expire()
	_test_restarts()
	_test_room_contract()
	_test_stale_client_room()
	_test_stale_hello_and_snapshot()
	_test_active_leave()
	_test_rejoin_deadline_no_extension()
	_test_host_rooms()
	_session.call("leave")
	_finish()


func _test_protocol_and_offline() -> void:
	_check("协议版本不低于 21", NetDefs.PROTOCOL_VERSION >= 21,
		"protocol=%d" % NetDefs.PROTOCOL_VERSION)
	var s1 := _session.call("process_session_id") as String
	var s2 := _session.call("process_session_id") as String
	_check("进程 session_id 稳定且非空", s1 != "" and s1 == s2, "session_id=%s" % s1)
	_session.call("end_process_session")
	var d := _state()
	_check("OFFLINE 无 peer / 无自动重连 / 无快照 / 无房间",
		_as_int(d, "state") == 0 and not _as_bool(d, "is_online")
			and not _as_bool(d, "is_reconnecting") and not _as_bool(d, "has_peer")
			and _as_float(d, "rejoin_deadline") == 0.0
			and _as_int(d, "restore_snapshot_size") == 0
			and _as_str(d, "room_id") == "" and _as_str(d, "authority_room_id") == ""
			and _as_str(d, "server_room_id") == "" and _as_str(d, "rejoin_host") == "",
		JSON.stringify(d))


func _test_rejoin_window() -> void:
	_session.call("debug_set_joined_room", "room-a")
	_session.call("debug_arm_rejoin", "127.0.0.1", 45671, 5.0)
	var d := _state()
	_check("同进程网络掉线窗口允许 rejoin",
		_as_int(d, "state") == 3 and _as_bool(d, "is_reconnecting")
			and _as_float(d, "rejoin_left") > 0.0
			and _as_str(d, "reconnect_token") != ""
			and _as_str(d, "rejoin_room") == "room-a"
			and _as_str(d, "rejoin_host") == "127.0.0.1"
			and _as_int(d, "rejoin_port") == 45671
			and _as_int(d, "rejoin_attempts") == 0,
		JSON.stringify(d))


func _test_debug_expire() -> void:
	var before := _as_int(_state(), "rejoin_expiries")
	_session.call("debug_expire_rejoin")
	var d := _state()
	_check("debug_expire_rejoin 到期后不自动回到旧局",
		_as_int(d, "state") == 4 and _as_int(d, "rejoin_expiries") == before + 1
			and _as_float(d, "rejoin_left") == -1.0
			and _as_float(d, "rejoin_deadline") == 0.0
			and _as_str(d, "reconnect_token") == ""
			and _as_str(d, "rejoin_host") == ""
			and _as_int(d, "rejoin_port") == 0,
		JSON.stringify(d))
	var expires := _as_int(d, "rejoin_expiries")
	var attempts := _as_int(d, "rejoin_attempts")
	_session.call("_tick_rejoin", 0.0)
	var after := _state()
	_check("到期后再 tick 不续期 / 不重连",
		_as_int(after, "rejoin_expiries") == expires
			and _as_int(after, "rejoin_attempts") == attempts,
		JSON.stringify(after))


func _test_restarts() -> void:
	var parent := _state()
	var parent_sid := _as_str(parent, "session_id")
	var parent_token := _as_str(parent, "reconnect_token")
	var child_ids: Array[String] = []
	var clean_children := 0
	var good_tokens := 0
	var unique_ids := true
	var child_rc_ok := true
	for i in range(RESTARTS):
		var args: PackedStringArray = [
			"--path", ProjectSettings.globalize_path("res://"),
			SELF_SCENE, "--", "--client=127.0.0.1", "--port=7777",
			"--name=Bug19Restart", CHILD_FLAG + str(i),
		]
		if DisplayServer.get_name() == "headless":
			args.insert(0, "--headless")
		var output: Array = []
		var rc := OS.execute(OS.get_executable_path(), args, output, true)
		if rc != 0:
			child_rc_ok = false
		var lines := PackedStringArray()
		for item in output:
			lines.append_array(str(item).split("\n", false))
		for raw in lines:
			var line := str(raw).strip_edges()
			if _is_log_anomaly(line):
				_log_anomalies += 1
			if not line.begins_with(CHILD_MARK):
				continue
			var parsed: Variant = JSON.parse_string(line.substr(CHILD_MARK.length()))
			if typeof(parsed) != TYPE_DICTIONARY:
				continue
			var d := parsed as Dictionary
			var sid := _as_str(d, "session_id")
			var token := _as_str(d, "reconnect_token")
			var offline := (_as_int(d, "state") == 0
				and not _as_bool(d, "is_online") and not _as_bool(d, "is_reconnecting")
				and not _as_bool(d, "has_peer") and _as_float(d, "rejoin_deadline") == 0.0
				and _as_int(d, "restore_snapshot_size") == 0
				and _as_str(d, "room_id") == "" and _as_str(d, "authority_room_id") == ""
				and _as_str(d, "server_room_id") == "" and _as_str(d, "rejoin_host") == ""
				and _as_str(d, "rejoin_room") == "" and _as_int(d, "rejoin_port") == 0)
			if offline and sid != "" and sid != parent_sid:
				clean_children += 1
			if (sid != "" and sid != parent_sid and token.begins_with(sid + "-t")
					and token != parent_token and token != ""):
				good_tokens += 1
			child_ids.append(sid)
	for sid in child_ids:
		if child_ids.count(sid) != 1:
			unique_ids = false
	_check("10 次关窗重启均不自动加入旧局且退出码正常",
		child_rc_ok and child_ids.size() == RESTARTS
			and clean_children == RESTARTS and unique_ids,
		"runs=%d clean=%d unique=%s rc_ok=%s" % [
			child_ids.size(), clean_children, str(unique_ids), str(child_rc_ok)])
	_check("10 个新进程 session_id 与旧令牌互不相同",
		good_tokens == RESTARTS,
		"valid_tokens=%d parent_token=%s" % [good_tokens, parent_token])
	_check("重启子进程日志无脚本 / 编译异常", _log_anomalies == 0,
		"anomalies=%d" % _log_anomalies)


func _is_log_anomaly(line: String) -> bool:
	if line.contains("resources still in use at exit") \
			or line.contains("ObjectDB instances were leaked"):
		return false
	return (line.begins_with("SCRIPT ERROR:") or line.begins_with("ERROR:")
		or line.contains("Failed to compile") or line.contains("push_error")
		or line.contains("Parse Error"))


func _test_room_contract() -> void:
	_session.call("debug_set_joined_room", "room-a")
	var before := _as_int(_state(), "stale_room_rejects")
	var d := _state()
	_check("CLIENT room_id / authority_room_id / server_room_id 一致",
		_as_str(d, "room_id") == "room-a" and _as_str(d, "authority_room_id") == "room-a"
			and _as_str(d, "server_room_id") == "room-a",
		JSON.stringify(d))
	_session.call("set_server_room_id", "room-a")
	var same := _state()
	_check("同房间 set_server_room_id 幂等",
		_as_str(same, "room_id") == "room-a"
			and _as_int(same, "stale_room_rejects") == before
			and _as_int(same, "state") == 2,
		JSON.stringify(same))


func _test_stale_client_room() -> void:
	_session.set("restore_snapshot", {"room": "old-room", "hp": 1.0})
	_session.call("debug_arm_rejoin", "127.0.0.1", 45672, 5.0)
	var before := _as_int(_state(), "stale_room_rejects")
	_session.call("set_server_room_id", "room-b")
	var d := _state()
	_check("跨房间 stale_room 踢出并清快照 / 窗口 / peer",
		_as_int(d, "state") == 4 and _as_bool(d, "kicked")
			and _as_int(d, "stale_room_rejects") == before + 1
			and _as_str(d, "last_stale_room") == "room-b"
			and _as_int(d, "restore_snapshot_size") == 0
			and _as_float(d, "rejoin_deadline") == 0.0
			and _as_str(d, "rejoin_host") == "" and _as_int(d, "rejoin_port") == 0
			and _as_str(d, "rejoin_room") == ""
			and _as_str(d, "reconnect_token") == ""
			and not _as_bool(d, "has_peer")
			and str(_session.get("last_error")).contains("跨房间旧局状态"),
		JSON.stringify(d))


func _test_stale_hello_and_snapshot() -> void:
	_session.call("leave")
	var err := _open_host()
	if err != OK:
		_check("测试主机端口可用", false, "err=%d" % err)
		return
	var room := _session.call("room_id") as String
	var before := _as_int(_state(), "stale_room_rejects")
	_check("HOSTING 接受本房间 hello", bool(_session.call("accept_hello_room", room)),
		"room=%s" % room)
	var rejected := not bool(_session.call("accept_hello_room", "old-room"))
	var after := _state()
	_check("HOSTING 拒绝跨房间旧 token / hello",
		rejected and _as_int(after, "stale_room_rejects") == before + 1
			and _as_str(after, "last_stale_room") == "old-room",
		JSON.stringify(after))
	var svc := NetService.new()
	svc.role = NetDefs.Role.SERVER
	var now := Time.get_ticks_msec() + 60000
	svc._left[7] = {"room": "old-room", "until": now}
	svc._left_by_token["old-token"] = 7
	var stale := svc.left_snapshot_for("old-token", true) as Dictionary
	_check("NetService 拒绝跨房间旧局快照", stale.is_empty()
			and not svc._left_by_token.has("old-token"),
		"stale_size=%d token_erased=%s" % [
			stale.size(), str(not svc._left_by_token.has("old-token"))])
	svc._left[7] = {"room": room, "until": now}
	svc._left_by_token["old-token"] = 7
	var same := svc.left_snapshot_for("old-token", true) as Dictionary
	_check("NetService 接受同房间掉线快照", not same.is_empty()
			and str(same.get("room", "")) == room,
		"snap_room=%s" % str(same.get("room", "")))
	svc.free()
	_session.call("leave")


func _open_host() -> int:
	var base := 41000 + OS.get_process_id() % 1000
	for i in range(24):
		var err := int(_session.call("create_host", base + i, 2))
		if err == OK:
			return OK
		_session.call("leave")
	return ERR_CANT_CREATE


func _test_active_leave() -> void:
	_session.call("debug_set_joined_room", "room-a")
	_session.set("restore_snapshot", {"room": "room-a", "hp": 1.0})
	_session.call("debug_arm_rejoin", "127.0.0.1", 45673, 5.0)
	var before := _session.call("process_session_id") as String
	_session.call("leave")
	var d := _state()
	_check("主动 leave 清快照 / 窗口 / 令牌 / peer 并回 OFFLINE",
		_as_int(d, "state") == 0 and not _as_bool(d, "has_peer")
			and _as_int(d, "restore_snapshot_size") == 0
			and _as_str(d, "reconnect_token") == ""
			and _as_float(d, "rejoin_deadline") == 0.0
			and _as_str(d, "rejoin_host") == "" and _as_int(d, "rejoin_port") == 0
			and _as_str(d, "rejoin_room") == ""
			and _as_str(d, "room_id") == "" and _as_int(d, "cli_role") == -1
			and _as_str(d, "session_id") == before,
		JSON.stringify(d))


func _test_rejoin_deadline_no_extension() -> void:
	_session.call("debug_set_joined_room", "room-a")
	_session.call("debug_arm_rejoin", "127.0.0.1", 45674, 30.0)
	var before := _state()
	var deadline := _as_float(before, "rejoin_deadline")
	var attempts := _as_int(before, "rejoin_attempts")
	var ok := bool(_session.call("_reconnect_transport"))
	var after := _state()
	_check("NET-10 重连传输不重置 deadline / 不进 join()",
		ok and _as_int(after, "rejoin_attempts") == attempts + 1
			and _as_float(after, "rejoin_deadline") == deadline
			and _as_int(after, "state") == 3
			and _as_str(after, "rejoin_room") == "room-a"
			and _as_str(after, "reconnect_token") == _as_str(before, "reconnect_token"),
		"before=%s after=%s" % [JSON.stringify(before), JSON.stringify(after)])
	_session.call("leave")
	var clean := _state()
	_check("重连传输经 leave 干净关闭",
		_as_int(clean, "state") == 0 and not _as_bool(clean, "has_peer"),
		JSON.stringify(clean))


func _test_host_rooms() -> void:
	var rooms: Array[String] = []
	var err1 := _open_host()
	if err1 == OK:
		rooms.append(_session.call("room_id") as String)
	_session.call("leave")
	var err2 := _open_host()
	if err2 == OK:
		rooms.append(_session.call("room_id") as String)
	_check("create_host 两次房间 ID 非空且不同",
		err1 == OK and err2 == OK and rooms.size() == 2
			and rooms[0] != "" and rooms[1] != "" and rooms[0] != rooms[1],
		"rooms=%s err=%d/%d" % [str(rooms), err1, err2])
	if err2 != OK:
		return
	var room2 := rooms[1]
	var d := _state()
	_check("HOSTING authority / room / server room 一致且在线",
		_as_int(d, "state") == 1 and _as_bool(d, "is_online")
			and _as_bool(d, "has_peer") and _as_str(d, "room_id") == room2
			and _as_str(d, "authority_room_id") == room2
			and _as_str(d, "server_room_id") == room2,
		JSON.stringify(d))
	(_session.get("_tokens") as Dictionary)[9] = "old-token"
	var room3 := _session.call("new_room") as String
	var after := _state()
	_check("父 agent new_room() 调用模式换新局并清旧 token",
		room3 != "" and room3 != room2 and _as_str(after, "room_id") == room3
			and _as_str(after, "authority_room_id") == room3
			and str(_session.call("last_token_of", 9)) == "",
		"room2=%s room3=%s last_token=%s" % [
			room2, room3, str(_session.call("last_token_of", 9))])
	_session.call("set_server_room_id", room3)
	_check("HOSTING 同房间摘要幂等",
		_as_int(_state(), "state") == 1 and _as_str(_state(), "room_id") == room3)
	_session.call("leave")
	var clean := _state()
	_check("HOSTING leave 后 peer / room / rejoin 全清",
		_as_int(clean, "state") == 0 and not _as_bool(clean, "has_peer")
			and _as_str(clean, "room_id") == ""
			and _as_str(clean, "authority_room_id") == ""
			and _as_float(clean, "rejoin_deadline") == 0.0,
		JSON.stringify(clean))
