class_name GmHttpServer
extends Node
## 服务器内嵌的极小 HTTP 控制口（默认 TCP 21007）。
##
## 只服务状态页代理：`GET /health`、`GET /state`、`POST /cmd`。
## 不引入线程，全部在 `_process` 里非阻塞轮询；GM 流量很小，
## 分摊到每帧只有几次 `poll()`，不会影响服务器 tick。
##
## 安全：
##  · 所有请求先看 TCP 来源 IP（部署时防火墙只放行状态机 21.214.81.227）；
##  · `/state` `/cmd` 还要 `X-GM-Key` 与配置一致；
##  · 状态页会把浏览器真实 IP 放在 `X-GM-Client-IP`，再按同一份白名单校验。

const MAX_CONNECTIONS := 24
const MAX_HEADER := 4096
const MAX_BODY := 8192
const CONN_TIMEOUT := 5.0
const RATE_PER_SEC := 10
const GM_CFG := preload("res://games/duckov/scripts/net/gm_config.gd")
const FAIL_MAX := 5
const FAIL_WINDOW_SEC := 60.0
const FAIL_LOCK_SEC := 60.0
const CONFIRM_TTL_SEC := 30.0
const DANGEROUS_OPS: Array[String] = [
	"players.kick", "economy.grant", "logi.fill_all",
	"rust.clear", "rust.reset", "rust.repair_all",
	"weather.force", "weather.storm",
]

var _server := TCPServer.new()
var _conns: Array[Dictionary] = []
var _gm: Node = null
var _config: RefCounted = null
var _port := 0
var _rate: Dictionary = {}
var _fail_rate: Dictionary = {}
var _confirm: Dictionary = {}
var _cfg_t := 0.0


func setup(gm: Node, config: RefCounted) -> Error:
	_gm = gm
	_config = config
	if not bool(config.get("enabled")):
		print("[gm-http] 配置未启用，不监听")
		return ERR_UNAVAILABLE
	_port = int(config.get("http_port"))
	var err := _server.listen(_port, "0.0.0.0")
	if err != OK:
		push_error("[gm-http] 监听 0.0.0.0:%d 失败 err=%d" % [_port, err])
		set_process(false)
		return err
	print("[gm-http] listening on 0.0.0.0:%d" % _port)
	return OK


func _process(delta: float) -> void:
	if _gm == null or _config == null:
		return
	# 配置热重载：每秒 stat 一次 mtime，改白名单不用重启
	_cfg_t += delta
	if _cfg_t >= 1.0:
		_cfg_t = 0.0
		_config.call("reload")
	while _server.is_connection_available():
		if _conns.size() >= MAX_CONNECTIONS:
			var extra := _server.take_connection()
			if extra != null:
				extra.disconnect_from_host()
			break
		var peer := _server.take_connection()
		if peer == null:
			break
		peer.set_no_delay(true)
		_conns.append({"peer": peer, "buf": PackedByteArray(), "t": 0.0})
	var i := _conns.size() - 1
	while i >= 0:
		var c := _conns[i]
		var peer := c["peer"] as StreamPeerTCP
		peer.poll()
		c["t"] = float(c["t"]) + delta
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_conns.remove_at(i)
			i -= 1
			continue
		var avail := peer.get_available_bytes()
		if avail > 0:
			var got: Array = peer.get_partial_data(avail)
			if int(got[0]) == OK:
				var buf: PackedByteArray = c["buf"]
				buf.append_array(got[1] as PackedByteArray)
				c["buf"] = buf
		var buf2: PackedByteArray = c["buf"]
		if buf2.size() > MAX_HEADER + MAX_BODY:
			_respond(peer, 413, {"ok": false, "reason": "too_large"})
			_conns.remove_at(i)
			i -= 1
			continue
		var req := _try_parse(buf2)
		if req.is_empty():
			if float(c["t"]) > CONN_TIMEOUT:
				_respond(peer, 408, {"ok": false, "reason": "timeout"})
				_conns.remove_at(i)
			i -= 1
			continue
		if req.has("too_large"):
			_respond(peer, 413, {"ok": false, "reason": "too_large"})
			_conns.remove_at(i)
			i -= 1
			continue
		_handle(peer, req)
		_conns.remove_at(i)
		i -= 1


func _try_parse(buf: PackedByteArray) -> Dictionary:
	if buf.is_empty():
		return {}
	var head_bytes := buf.slice(0, mini(buf.size(), MAX_HEADER))
	var head_text := head_bytes.get_string_from_utf8()
	var split := head_text.find("\r\n\r\n")
	if split < 0:
		return {}
	var body_start := split + 4
	var lines := head_text.substr(0, split).split("\r\n")
	if lines.is_empty():
		return {}
	var req_line := lines[0].split(" ")
	if req_line.size() < 2:
		return {}
	var headers := {}
	for li in range(1, lines.size()):
		var line := lines[li]
		var colon := line.find(":")
		if colon <= 0:
			continue
		headers[line.substr(0, colon).strip_edges().to_lower()] = line.substr(colon + 1).strip_edges()
	var clen := int(headers.get("content-length", "0"))
	if clen < 0 or clen > MAX_BODY:
		return {"too_large": true}
	if buf.size() < body_start + clen:
		return {}
	var body := buf.slice(body_start, body_start + clen).get_string_from_utf8()
	return {
		"method": req_line[0].to_upper(),
		"path": req_line[1],
		"headers": headers,
		"body": body,
	}


func _handle(peer: StreamPeerTCP, req: Dictionary) -> void:
	var remote := GM_CFG.normalize_ip(peer.get_connected_host())
	var path := str(req["path"])
	var q := path.find("?")
	if q >= 0:
		path = path.substr(0, q)
	var method := str(req["method"])
	var headers := req["headers"] as Dictionary
	if path == "/health":
		# BUG.56：无凭据可读的当局读数。join_game.bat 启动前用它对拍服务器，
		# 不再靠「看起来像新局」猜；追加字段，旧状态页解析不受影响。
		var rs: Dictionary = NetSession.call("round_state") \
			if NetSession.has_method("round_state") else {}
		_respond(peer, 200, {"ok": true, "role": "server",
			"protocol": NetDefs.PROTOCOL_VERSION,
			"gm_enabled": bool(_config.get("enabled")),
			"round": int(rs.get("round", 0)),
			"seed": int(rs.get("seed", 0)),
			"room": str(rs.get("room", "")),
			"session": str(rs.get("session", ""))})
		return
	if not bool(_config.get("enabled")):
		_respond(peer, 401, {"ok": false, "reason": "disabled"})
		_audit("", remote, method + " " + path, false, "disabled")
		return
	# 只信任可信代理传来的客户端 IP；不可信来源伪造这个头会被忽略。
	var client_ip := remote
	if bool(_config.call("is_trusted_proxy", remote)):
		var forwarded := GM_CFG.normalize_ip(str(headers.get("x-gm-client-ip", "")))
		if forwarded != "":
			client_ip = forwarded
	if not bool(_config.call("is_allowed", client_ip)):
		_respond(peer, 401, {"ok": false, "reason": "ip_denied", "ip": client_ip})
		_audit("", client_ip, method + " " + path, false, "ip_denied")
		return
	if _fail_locked(client_ip):
		_respond(peer, 429, {"ok": false, "reason": "rate_limited"})
		_audit("", client_ip, method + " " + path, false, "rate_limited")
		return
	var key := str(headers.get("x-gm-key", ""))
	var role := str(_config.call("role_for_key", key))
	if role == "":
		_note_fail(client_ip)
		_respond(peer, 401, {"ok": false, "reason": "bad_key"})
		_audit("", client_ip, method + " " + path, false, "bad_key")
		return
	_clear_fail(client_ip)
	if not _rate_ok(client_ip):
		_respond(peer, 429, {"ok": false, "reason": "rate_limited"})
		_audit(role, client_ip, method + " " + path, false, "rate_limited")
		return
	if method == "GET" and path == "/state":
		var st := _gm.call("state") as Dictionary
		st["client_ip"] = client_ip
		st["gm_role"] = role
		_respond(peer, 200, st)
		_audit(role, client_ip, "state", true, "")
		return
	if method == "POST" and path == "/cmd":
		var data: Variant = JSON.parse_string(str(req["body"]))
		if typeof(data) != TYPE_DICTIONARY:
			_respond(peer, 400, {"ok": false, "reason": "bad_json"})
			_audit(role, client_ip, "cmd", false, "bad_json")
			return
		var d := data as Dictionary
		var op := str(d.get("op", "")).strip_edges()
		var args: Dictionary = d.get("args", {}) as Dictionary
		if role == GM_CFG.ROLE_OBSERVER:
			_respond(peer, 403, {"ok": false, "reason": "role_forbidden"})
			_audit(role, client_ip, op, false, "role_forbidden")
			return
		if _gm.has_method("op_known") and not bool(_gm.call("op_known", op)):
			_respond(peer, 403, {"ok": false, "reason": "unknown_op"})
			_audit(role, client_ip, op, false, "unknown_op")
			return
		if _gm.has_method("op_allowed") and not bool(_gm.call("op_allowed", role, op)):
			_respond(peer, 403, {"ok": false, "reason": "role_forbidden"})
			_audit(role, client_ip, op, false, "role_forbidden")
			return
		if DANGEROUS_OPS.has(op):
			var token := str(headers.get("x-gm-confirm", ""))
			if not _confirm_ok(token, role, op, args):
				var fresh := _issue_confirm(role, op, args)
				_respond(peer, 409, {"ok": false, "reason": "confirm_required",
					"confirm": fresh, "expires_sec": int(CONFIRM_TTL_SEC)})
				_audit(role, client_ip, op, false, "confirm_required")
				return
		var res := _gm.call("execute_as", op, args, client_ip, role) as Dictionary
		res["client_ip"] = client_ip
		res["gm_role"] = role
		_respond(peer, 200, res)
		_audit(role, client_ip, op, bool(res.get("ok", false)),
			str(res.get("reason", "")))
		return
	_respond(peer, 404, {"ok": false, "reason": "not_found"})


## 一次性确认 token：绑定角色 / op / 参数摘要，30 s 过期，成功一次即作废。
func _issue_confirm(role: String, op: String, args: Dictionary) -> String:
	var crypto := Crypto.new()
	var token := crypto.generate_random_bytes(16).hex_encode()
	_confirm[token] = {
		"role": role, "op": op, "hash": _args_hash(args),
		"exp": Time.get_ticks_msec() * 0.001 + CONFIRM_TTL_SEC, "used": false,
	}
	return token


func _confirm_ok(token: String, role: String, op: String, args: Dictionary) -> bool:
	if token == "" or not _confirm.has(token):
		return false
	var row: Dictionary = _confirm[token] as Dictionary
	if bool(row.get("used", false)):
		return false
	if float(row.get("exp", 0.0)) < Time.get_ticks_msec() * 0.001:
		_confirm.erase(token)
		return false
	if str(row.get("role", "")) != role or str(row.get("op", "")) != op:
		return false
	if str(row.get("hash", "")) != _args_hash(args):
		return false
	row["used"] = true
	_confirm[token] = row
	_confirm.erase(token)
	return true


func _args_hash(args: Dictionary) -> String:
	return JSON.stringify(args, "", true).sha256_text()


func _fail_locked(ip: String) -> bool:
	var now := Time.get_ticks_msec() * 0.001
	var row: Array = _fail_rate.get(ip, [0, now, 0.0]) as Array
	return float(row[2]) > now


func _note_fail(ip: String) -> void:
	var now := Time.get_ticks_msec() * 0.001
	var row: Array = _fail_rate.get(ip, [0, now, 0.0]) as Array
	if now - float(row[1]) > FAIL_WINDOW_SEC:
		row = [0, now, 0.0]
	row[0] = int(row[0]) + 1
	if int(row[0]) >= FAIL_MAX:
		row[2] = now + FAIL_LOCK_SEC
	_fail_rate[ip] = row


func _clear_fail(ip: String) -> void:
	_fail_rate.erase(ip)


## 审计：认证失败也写；只写角色 / IP / op / 结果，不写 key 与确认 token。
func _audit(role: String, ip: String, op: String, ok: bool, reason: String,
		extra := {}) -> void:
	var dir := str(_config.get("audit_dir"))
	if dir == "":
		dir = "user://gm_audit"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var day := Time.get_datetime_string_from_system(false, true).substr(0, 10)
	var path := "%s/audit-%s.jsonl" % [dir, day]
	_rotate(path)
	var f := FileAccess.open(path, FileAccess.READ_WRITE) \
		if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	var row := {
		"at": Time.get_datetime_string_from_system(false, true),
		"role": role, "ip": ip, "op": op, "ok": ok, "reason": reason,
	}
	for k in extra:
		row[str(k)] = extra[k]
	f.store_line(JSON.stringify(row))
	f.close()


func _rotate(path: String) -> void:
	var abs := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(path):
		return
	var max_bytes := int(_config.get("audit_max_bytes"))
	if max_bytes <= 0 or FileAccess.get_size(path) < max_bytes:
		return
	var keep := maxi(int(_config.get("audit_keep")), 1)
	for i in range(keep - 1, 0, -1):
		var src := "%s.%d" % [abs, i]
		var dst := "%s.%d" % [abs, i + 1]
		if FileAccess.file_exists(src):
			DirAccess.rename_absolute(src, dst)
	DirAccess.rename_absolute(abs, abs + ".1")


func _rate_ok(ip: String) -> bool:
	var now := Time.get_ticks_msec()
	var row: Array = _rate.get(ip, [0, 0])
	if int(row[1]) <= now - 1000:
		row = [0, now]
	row[0] = int(row[0]) + 1
	_rate[ip] = row
	return int(row[0]) <= RATE_PER_SEC


func _respond(peer: StreamPeerTCP, code: int, obj: Dictionary) -> void:
	var body := JSON.stringify(obj)
	var reason := "OK"
	match code:
		400: reason = "Bad Request"
		401: reason = "Unauthorized"
		403: reason = "Forbidden"
		404: reason = "Not Found"
		408: reason = "Request Timeout"
		409: reason = "Conflict"
		413: reason = "Payload Too Large"
		429: reason = "Too Many Requests"
		500: reason = "Internal Server Error"
	var head := "HTTP/1.1 %d %s\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" % [
		code, reason, body.to_utf8_buffer().size()]
	peer.put_data((head + body).to_utf8_buffer())
	peer.disconnect_from_host()


func bound_port() -> int:
	return _port
