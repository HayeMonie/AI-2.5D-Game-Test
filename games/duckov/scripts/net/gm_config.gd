class_name GmConfig
extends RefCounted
## 服务器 GM 配置：白名单、HTTP 控制端口、控制密钥。
##
## 文件默认放在服务器可执行文件旁边（导出包）或仓库根目录（编辑器运行），
## 也可以用 `--gm-config=<path>` 指定。文件 mtime 变了就重新读，
## 改白名单不需要重启服务器。
##
## 安全默认：文件不存在 / 没配 key / 白名单为空 => GM 控制整体关闭。

const DEFAULT_PORT := 21007
const MIN_KEY_LEN := 8
## BUG.6 角色：http_key 继续是 owner，新配置可在 roles / admin_keys / observer_keys 里加。
const ROLE_OWNER := "owner"
const ROLE_ADMIN := "admin"
const ROLE_OBSERVER := "observer"
const ROLE_RANK := {ROLE_OBSERVER: 1, ROLE_ADMIN: 2, ROLE_OWNER: 3}

var enabled := false
var http_port := DEFAULT_PORT
var http_key := ""
var allow: Array[String] = []
var admin_keys: Array[String] = []
var observer_keys: Array[String] = []
var trusted_proxies: Array[String] = []
var audit_dir := "user://gm_audit"
var audit_max_bytes := 4 * 1024 * 1024
var audit_keep := 7
var require_confirm: Array[String] = []
var source_path := ""
var _forced_path := ""
var _mtime := -1
var _last_error := ""


static func load_default() -> GmConfig:
	var c := GmConfig.new()
	c.reload(true)
	return c


func resolve_path() -> String:
	if _forced_path != "":
		return _forced_path
	# `start_server.bat` 把参数直接跟在 exe 后面（没有 `--` 分隔），
	# 所以引擎参数表和用户参数表都要看。
	var args := OS.get_cmdline_args()
	args.append_array(OS.get_cmdline_user_args())
	for a in args:
		if a.begins_with("--gm-config="):
			var p := str(a.split("=", false, 1)[1]).strip_edges()
			return p
	var exe_dir := OS.get_executable_path().get_base_dir()
	var beside := exe_dir.path_join("gm_config.json")
	if FileAccess.file_exists(beside):
		return beside
	var project := ProjectSettings.globalize_path("res://gm_config.json")
	if FileAccess.file_exists(project):
		return project
	return ""


## 测试 / 工具用：强制从指定文件读，不依赖命令行参数。
func load_path(p: String) -> bool:
	_forced_path = p
	return reload(true)


## 返回 true 表示当前有一份可用配置。`force` 用于启动时首次读取。
func reload(force := false) -> bool:
	var p := resolve_path()
	if p == "":
		_clear_secrets()
		enabled = false
		source_path = ""
		_last_error = "config_missing"
		return false
	var m := FileAccess.get_modified_time(p)
	if not force and p == source_path and m == _mtime:
		return enabled
	_mtime = m
	source_path = p
	var text := FileAccess.get_file_as_string(p)
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		_clear_secrets()
		enabled = false
		_last_error = "bad_json"
		push_warning("[gm] 配置文件不是 JSON 对象：%s" % p)
		return false
	var d := data as Dictionary
	http_port = clampi(int(d.get("http_port", DEFAULT_PORT)), 1, 65535)
	http_key = str(d.get("http_key", "")).strip_edges()
	admin_keys = _strings(d.get("admin_keys", []))
	observer_keys = _strings(d.get("observer_keys", []))
	trusted_proxies = _strings(d.get("trusted_proxies", []))
	require_confirm = _strings(d.get("require_confirm", []))
	audit_dir = str(d.get("audit_dir", "user://gm_audit")).strip_edges()
	audit_max_bytes = maxi(int(d.get("audit_max_bytes", 4 * 1024 * 1024)), 4096)
	audit_keep = maxi(int(d.get("audit_keep", 7)), 1)
	# `roles` 可选：{"owner":"...", "admin":"...", "observer":"..."}。
	# 旧配置只有 http_key 时，它仍是 owner，行为不变。
	var roles: Variant = d.get("roles", {})
	if roles is Dictionary:
		var rd := roles as Dictionary
		if str(rd.get(ROLE_OWNER, "")).strip_edges() != "":
			http_key = str(rd[ROLE_OWNER]).strip_edges()
		var ak := str(rd.get(ROLE_ADMIN, "")).strip_edges()
		if ak != "" and not admin_keys.has(ak):
			admin_keys.append(ak)
		var ok := str(rd.get(ROLE_OBSERVER, "")).strip_edges()
		if ok != "" and not observer_keys.has(ok):
			observer_keys.append(ok)
	allow.clear()
	allow = _strings(d.get("allow", []))
	var want := bool(d.get("enabled", true))
	enabled = want and http_key.length() >= MIN_KEY_LEN and not allow.is_empty() \
		and validate().is_empty()
	# BUG.53：热恢复后必须清掉上一次的失败原因，否则 authority_state()
	# 会把「已经启用」和「曾经缺配置」同时报出来，取证读数自相矛盾。
	if enabled:
		_last_error = ""
	elif want:
		_last_error = "key_or_allow_empty" if http_key.length() < MIN_KEY_LEN \
			or allow.is_empty() else "invalid_config"
	else:
		_last_error = "disabled_by_config"
	if not enabled:
		# 运行中禁用 / 配置坏掉时必须清掉旧密钥，避免 fail-open。
		_clear_secrets()
	print("[gm] 配置 %s：enabled=%s port=%d allow=%s" % [
		p, str(enabled), http_port, ",".join(allow)])
	return enabled


func _strings(v: Variant) -> Array[String]:
	var out: Array[String] = []
	if v is Array:
		for r in (v as Array):
			var s := str(r).strip_edges()
			if s != "":
				out.append(s)
	return out


func _clear_secrets() -> void:
	http_key = ""
	admin_keys.clear()
	observer_keys.clear()
	allow.clear()
	trusted_proxies.clear()
	require_confirm.clear()


## 配置门禁：角色 key 至少 8 位、不能重复；allow 必须是非空有效 IP/CIDR。
func validate() -> Array[String]:
	var out: Array[String] = []
	var keys := {}
	for pair in [[ROLE_OWNER, http_key]] \
			+ _key_pairs(admin_keys, ROLE_ADMIN) \
			+ _key_pairs(observer_keys, ROLE_OBSERVER):
		var role := str((pair as Array)[0])
		var key := str((pair as Array)[1])
		if key.length() < MIN_KEY_LEN:
			out.append("%s key 少于 %d 位" % [role, MIN_KEY_LEN])
		if keys.has(key):
			out.append("key 在多个角色重复（%s）" % role)
		keys[key] = true
	if allow.is_empty():
		out.append("allow 为空")
	for ip in allow:
		if not _valid_allow_entry(ip):
			out.append("allow 条目无效：%s" % ip)
	return out


func _key_pairs(keys: Array[String], role: String) -> Array:
	var out: Array = []
	for k in keys:
		out.append([role, k])
	return out


func _valid_allow_entry(entry: String) -> bool:
	var s := entry.strip_edges()
	if s.contains("/"):
		var parts := s.split("/")
		return parts.size() == 2 and _ip_to_int(normalize_ip(parts[0])) >= 0 \
			and int(parts[1]) >= 0 and int(parts[1]) <= 32
	return _ip_to_int(normalize_ip(s)) >= 0


## 常量时间匹配：先补齐到同一长度，再遍历全部候选 key。
func role_for_key(got: String) -> String:
	if got == "" or http_key == "":
		return ""
	var found := ""
	if _key_equal(got, http_key):
		found = ROLE_OWNER
	for k in admin_keys:
		if _key_equal(got, k):
			found = ROLE_ADMIN
	for k in observer_keys:
		if _key_equal(got, k):
			found = ROLE_OBSERVER
	return found


func _key_equal(a: String, b: String) -> bool:
	var n := maxi(a.length(), b.length())
	if n == 0:
		return false
	var diff := a.length() ^ b.length()
	for i in n:
		var ca := a.unicode_at(i) if i < a.length() else 0
		var cb := b.unicode_at(i) if i < b.length() else 0
		diff |= ca ^ cb
	return diff == 0


func role_rank(role: String) -> int:
	return int(ROLE_RANK.get(role, 0))


func is_trusted_proxy(ip: String) -> bool:
	var n := normalize_ip(ip)
	for p in trusted_proxies:
		if p.contains("/") and _cidr_match(n, p):
			return true
		if normalize_ip(p) == n:
			return true
	return false


static func fingerprint(key: String) -> String:
	if key == "":
		return ""
	return key.sha256_text().substr(0, 8)


func last_error() -> String:
	return _last_error


## 白名单匹配：支持精确 IP、`::ffff:` 前缀、本机回环与 IPv4 CIDR。
func is_allowed(raw_ip: String) -> bool:
	var ip := normalize_ip(raw_ip)
	if ip == "":
		return false
	for entry in allow:
		var e := normalize_ip(entry)
		if e == ip:
			return true
		if entry.contains("/") and _cidr_match(ip, entry.strip_edges()):
			return true
	return false


static func normalize_ip(raw: String) -> String:
	var s := raw.strip_edges()
	if s.begins_with("::ffff:"):
		s = s.substr(7)
	if s == "::1":
		s = "127.0.0.1"
	return s


static func _cidr_match(ip: String, cidr: String) -> bool:
	var parts := cidr.split("/")
	if parts.size() != 2:
		return false
	var bits := int(parts[1])
	if bits < 0 or bits > 32:
		return false
	var a := _ip_to_int(ip)
	var b := _ip_to_int(normalize_ip(parts[0]))
	if a < 0 or b < 0:
		return false
	var mask := (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF if bits > 0 else 0
	return (a & mask) == (b & mask)


static func _ip_to_int(ip: String) -> int:
	var octets := ip.split(".")
	if octets.size() != 4:
		return -1
	var out := 0
	for o in octets:
		var v := int(o)
		if v < 0 or v > 255:
			return -1
		out = (out << 8) | v
	return out
