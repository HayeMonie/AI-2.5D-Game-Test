extends Node
## BUG.6 GM 授权回归：401 原因 / 角色 / 可信代理 / 二次确认 / 审计 / 运行中禁用。
## 用本机回环真实 TCP，不加载主场景。

class FakeGm extends Node:
	var calls: Array[String] = []
	func state() -> Dictionary:
		return {"ok": true, "weather": {"key": "sunny"}}
	func op_known(op: String) -> bool:
		return op in ["weather.force", "economy.grant", "players.kick", "fog.pause"]
	func op_allowed(role: String, op: String) -> bool:
		if role == "observer":
			return false
		if role == "admin":
			return op in ["weather.force", "players.kick", "fog.pause"]
		return true
	func execute_as(op: String, _args: Dictionary, _ip: String, _role: String) -> Dictionary:
		calls.append(op)
		return {"ok": true, "reason": "", "result": {"op": op}}

const PORT := 23107
const CFG := "user://gm_auth_test.json"
const OWNER := "owner_key_0123456789abcdef"
const ADMIN := "admin_key_0123456789abcdef"
const OBS := "observer_key_0123456789abcdef"

var _checks := 0
var _fails := 0
var _cfg: GmConfig = null
var _http: GmHttpServer = null
var _gm: FakeGm = null
var _owner_token := ""
var _audit_dir := "user://gm_audit_test_%d" % Time.get_ticks_msec()


func _ready() -> void:
	_write_cfg(true, ["127.0.0.1"], [])
	_cfg = GmConfig.new()
	_check("配置加载成功", _cfg.load_path(CFG), _cfg.last_error())
	_gm = FakeGm.new()
	add_child(_gm)
	_http = GmHttpServer.new()
	add_child(_http)
	_http.setup(_gm, _cfg)
	await get_tree().create_timer(0.2).timeout
	await _test_auth()
	await _test_roles()
	await _test_proxy()
	await _test_confirm()
	await _test_audit_rotation()
	await _test_disabled()
	_test_audit()
	print("[gm-auth] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _write_cfg(enabled: bool, allow: Array, proxies: Array) -> void:
	var d := {
		"enabled": enabled, "http_port": PORT,
		"http_key": OWNER, "admin_keys": [ADMIN], "observer_keys": [OBS],
		"allow": allow, "trusted_proxies": proxies,
		"audit_dir": _audit_dir,
		"audit_max_bytes": 4096, "audit_keep": 2,
	}
	var f := FileAccess.open(CFG, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()


func _test_auth() -> void:
	var r := await _req("GET", "/state", {})
	_check("无 key → 401 bad_key", r.code == 401 and r.body.reason == "bad_key",
		str(r))
	r = await _req("GET", "/state", {"X-GM-Key": "wrong_key_0123456789"})
	_check("错 key → 401 bad_key", r.code == 401 and r.body.reason == "bad_key",
		str(r))
	r = await _req("GET", "/health", {})
	_check("/health 不需 key 且报告 enabled", r.code == 200
		and bool(r.body.get("gm_enabled", false)), str(r))


func _test_roles() -> void:
	var r := await _req("GET", "/state", {"X-GM-Key": OBS})
	_check("observer 可读 state", r.code == 200 and r.body.get("gm_role") == "observer",
		str(r))
	r = await _req("POST", "/cmd", {"X-GM-Key": OBS},
		{"op": "weather.force", "args": {"key": "rainy"}})
	_check("observer 不能执行命令", r.code == 403
		and r.body.reason == "role_forbidden", str(r))
	r = await _req("POST", "/cmd", {"X-GM-Key": ADMIN},
		{"op": "economy.grant", "args": {"id": 2, "amount": 10}})
	_check("admin 不能碰经济账", r.code == 403
		and r.body.reason == "role_forbidden", str(r))
	r = await _req("POST", "/cmd", {"X-GM-Key": ADMIN},
		{"op": "bogus.op", "args": {}})
	_check("未注册 op → 403 unknown_op", r.code == 403
		and r.body.reason == "unknown_op", str(r))


func _test_proxy() -> void:
	# 不可信来源带伪造头：头被忽略，仍按 127.0.0.1 通过。
	var r := await _req("GET", "/state",
		{"X-GM-Key": OBS, "X-GM-Client-IP": "8.8.8.8"})
	_check("不可信代理的 X-GM-Client-IP 被忽略", r.code == 200
		and str(r.body.get("client_ip", "")) == "127.0.0.1", str(r))
	_write_cfg(true, ["127.0.0.1"], ["127.0.0.1"])
	_cfg.reload(true)
	r = await _req("GET", "/state",
		{"X-GM-Key": OBS, "X-GM-Client-IP": "8.8.8.8"})
	_check("可信代理转发到非白名单 IP → 401 ip_denied", r.code == 401
		and r.body.reason == "ip_denied", str(r))
	_write_cfg(true, ["127.0.0.1"], [])
	_cfg.reload(true)


func _test_confirm() -> void:
	var hdr := {"X-GM-Key": ADMIN}
	var r := await _req("POST", "/cmd", hdr,
		{"op": "weather.force", "args": {"key": "storm_i"}})
	_check("危险命令第一次返回 409 confirm_required", r.code == 409
		and r.body.reason == "confirm_required"
		and str(r.body.get("confirm", "")) != "", str(r))
	var token := str(r.body.get("confirm", ""))
	hdr["X-GM-Confirm"] = token
	r = await _req("POST", "/cmd", hdr,
		{"op": "weather.force", "args": {"key": "storm_i"}})
	_check("带正确确认 token 才执行", r.code == 200
		and bool(r.body.get("ok", false)), str(r))
	r = await _req("POST", "/cmd", hdr,
		{"op": "weather.force", "args": {"key": "storm_i"}})
	_check("确认 token 不能重放", r.code == 409, str(r))
	# 参数被换掉也不能复用同一个 token
	hdr = {"X-GM-Key": ADMIN}
	r = await _req("POST", "/cmd", hdr,
		{"op": "weather.force", "args": {"key": "rainy"}})
	token = str(r.body.get("confirm", ""))
	hdr["X-GM-Confirm"] = token
	r = await _req("POST", "/cmd", hdr,
		{"op": "weather.force", "args": {"key": "storm_ii"}})
	_check("确认 token 绑定参数摘要", r.code == 409, str(r))
	# 连接级限流是 10 次/秒；上面的鉴权矩阵已经把它用满，等一个窗口再测 owner。
	# 限流窗口按服务器真实时间计；并行测试 CPU 抢占时会略晚于 1 s，
	# 留 2.2 s 再测 owner，避免把窗口边界误判成权限失败。
	await get_tree().create_timer(2.2).timeout
	# owner 的经济命令也需要确认
	hdr = {"X-GM-Key": OWNER}
	r = await _req("POST", "/cmd", hdr,
		{"op": "economy.grant", "args": {"id": 2, "amount": 100}})
	_check("owner 危险命令同样要确认", r.code == 409, str(r))
	hdr["X-GM-Confirm"] = str(r.body.get("confirm", ""))
	r = await _req("POST", "/cmd", hdr,
		{"op": "economy.grant", "args": {"id": 2, "amount": 100}})
	_check("owner 确认后执行", r.code == 200 and bool(r.body.get("ok", false)), str(r))


func _test_disabled() -> void:
	_write_cfg(false, ["127.0.0.1"], [])
	_cfg.reload(true)
	var r := await _req("GET", "/state", {"X-GM-Key": OWNER})
	_check("运行中禁用 → 401 disabled", r.code == 401
		and r.body.reason == "disabled", str(r))


func _test_audit_rotation() -> void:
	# 每行审计约 100–150 B；配置上限 4096 B，发 45 条足以轮转，
	# 同时覆盖"轮转后旧日志仍可读"。限流 10 次/秒，每 9 条歇一拍。
	for i in range(45):
		await _req("GET", "/state", {"X-GM-Key": OBS})
		if i % 9 == 8:
			await get_tree().create_timer(1.05).timeout
	var names := _audit_files()
	var rotated := ""
	for n in names:
		if n.ends_with(".jsonl.1"):
			rotated = n
			break
	_check("审计超过上限后轮转出 .1", rotated != "", str(names))
	if rotated == "":
		return
	var old_text := FileAccess.get_file_as_string(_audit_dir + "/" + rotated)
	var old_lines := old_text.strip_edges().split("\n")
	var parsed := 0
	for line in old_lines:
		var v: Variant = JSON.parse_string(line)
		if v is Dictionary:
			parsed += 1
	_check("轮转后的旧日志仍可逐行解析", parsed > 0 and parsed == old_lines.size(),
		"%d/%d 行" % [parsed, old_lines.size()])
	var cur := ""
	for n in names:
		if n.ends_with(".jsonl") and not n.ends_with(".jsonl.1"):
			cur = n
			break
	var cur_text := FileAccess.get_file_as_string(_audit_dir + "/" + cur) \
		if cur != "" else ""
	_check("新日志继续写入且与旧日志不同", cur_text != "" and cur_text != old_text,
		"old=%d B current=%d B" % [old_text.length(), cur_text.length()])


func _audit_files() -> Array[String]:
	var names: Array[String] = []
	var dir := DirAccess.open(_audit_dir)
	if dir != null:
		for f in dir.get_files():
			names.append(f)
	return names


func _test_audit() -> void:
	var names := _audit_files()
	var text := ""
	for n in names:
		text += FileAccess.get_file_as_string(_audit_dir + "/" + n)
	_check("审计文件已落盘", not names.is_empty(), str(names))
	_check("审计含成功与失败两类", text.contains("\"bad_key\"")
		and text.contains("\"ok\":true"), str(names.slice(0, 3)))
	_check("审计不含任何 key",
		not text.contains(OWNER) and not text.contains(ADMIN) and not text.contains(OBS),
		"%d 字" % text.length())


func _req(method: String, path: String, headers: Dictionary,
		body: Variant = null) -> Dictionary:
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host("127.0.0.1", PORT) != OK:
		return {"code": -1, "body": {}}
	var wait := Time.get_ticks_msec() + 4000
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < wait:
		peer.poll()
		await get_tree().process_frame
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return {"code": -1, "body": {}}
	var body_text := "" if body == null else JSON.stringify(body)
	var h := "Host: 127.0.0.1\r\nConnection: close\r\n"
	for k in headers:
		h += "%s: %s\r\n" % [k, headers[k]]
	if body != null:
		h += "Content-Type: application/json\r\n"
		h += "Content-Length: %d\r\n" % body_text.to_utf8_buffer().size()
	peer.put_data((("%s %s HTTP/1.1\r\n" % [method, path]) + h + "\r\n" + body_text).to_utf8_buffer())
	var buf := PackedByteArray()
	wait = Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < wait:
		peer.poll()
		var avail := peer.get_available_bytes()
		if avail > 0:
			var got := peer.get_partial_data(avail)
			if int(got[0]) == OK:
				buf.append_array(got[1] as PackedByteArray)
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED and avail <= 0:
			break
		await get_tree().process_frame
	peer.disconnect_from_host()
	var text := buf.get_string_from_utf8()
	var code := 0
	var first := text.split("\r\n")[0] if text.contains("\r\n") else text
	var parts := first.split(" ")
	if parts.size() >= 2:
		code = int(parts[1])
	var body_pos := text.find("\r\n\r\n")
	var parsed: Variant = {}
	if body_pos >= 0:
		parsed = JSON.parse_string(text.substr(body_pos + 4))
	return {"code": code, "body": parsed if parsed is Dictionary else {}}


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[gm-auth] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
