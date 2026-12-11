extends Node3D
## ENG.7 伤害溯源全路径验证：逐条注入所有已知改血路径，读回 DamageTrace 日志，
## 校验「每一笔都能反查到唯一业务调用点 + 字段完整 + 0 遗漏」。
##
## 用法：
##   godot.windows.editor.x86_64.dotnet.mono.console.exe --headless \
##     --path <工程> res://games/duckov/tools/damage_trace_verify.tscn
## 产物：
##   res://docs/ci/logs/damage_trace_verify_<pid>.jsonl  逐笔原始记录
##   res://docs/ci/logs/damage_trace_verify_report.log   来源 → 调用点映射表

const MAIN := "res://games/duckov/scenes/main.tscn"
const REPORT := "res://docs/ci/logs/damage_trace_verify_report.log"
const WILD := Vector2(600.0, -600.0)

const BASE_KEYS := ["seq", "kind", "ts", "t_msec", "frame", "pid", "role",
	"authority", "host", "host_name", "before", "after", "delta", "caller",
	"chain", "stack"]
const DMG_KEYS := ["source", "source_path", "source_faction", "damage_type",
	"damage_value", "final_damage", "blunt_damage", "ignore_armor",
	"ignore_difficulty", "is_explosion", "crit", "hit_part", "part_name",
	"hit_head", "from_weapon_id", "armor_piercing", "armor_break", "buff_id",
	"buff_chance", "bleed_chance", "point", "normal", "element_factors",
	"element_damage"]

var _checks := 0
var _fails: Array[String] = []
var _player: Player = null
var _attrs: AttributesComponent = null
var _health: HealthComponent = null
var _enemy: Node3D = null
var _labels: Array[String] = []
var _by_label: Dictionary = {}
var _report: Array[String] = []


func _ready() -> void:
	# 必须在加载主场景之前打开开关，否则场景自身的掉血不会被记录。
	OS.set_environment("DUCKOV_DAMAGE_TRACE", "1")
	OS.set_environment("DUCKOV_DAMAGE_TRACE_TAG", "verify")
	_check("DamageTrace 开关在进程内生效", DamageTrace.enabled(),
		"path=%s" % DamageTrace.log_path())
	add_child((load(MAIN) as PackedScene).instantiate())
	await get_tree().create_timer(3.0).timeout
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null:
		print("[trace-verify] 主场景没有 player")
		get_tree().quit(1)
		return
	_attrs = _player.get_attributes() as AttributesComponent
	_health = _attrs.health
	_enemy = Node3D.new()
	_enemy.name = "TraceEnemySource"
	add_child(_enemy)
	FactionDefs.assign(_enemy, FactionDefs.ENEMY)
	_player.set_gm_flag(Player.GM_NO_SURVIVAL, true)
	var ws := WeatherService.of(get_tree())
	if ws != null:
		ws.force_weather("sunny")
		ws.set_storm_stage(0)
	_clear_hazards()
	await _reset()

	await _run("vehicle_impact", 0.4, func() -> void:
		_player.receive_vehicle_impact(93.0))
	await _run("vehicle_trauma", 0.4, func() -> void:
		VehicleCrew.apply_vehicle_trauma(_player, 93.0))
	await _run("fall_damage", 0.4, func() -> void:
		if _player.has_method("_apply_fall"):
			_player.call("_apply_fall", 6.0))
	await _run("buff_dot", 2.2, func() -> void:
		if _attrs.buffs != null:
			_attrs.buffs.add(BuffData.bleeding())
			_attrs.buffs.add(BuffData.bleeding())
			_attrs.buffs.add(BuffData.bleeding()))
	await _run("fire_patch", 2.2, func() -> void:
		FirePatch.spawn(get_tree().root, _player.global_position, 3.0, null))
	await _run("probe_hit", 0.4, func() -> void:
		_attrs.hit(10.0))
	await _run("pvp_control", 0.4, func() -> void:
		var info := DamageInfo.new()
		info.damage_value = 12.0
		info.from_character = _enemy
		info.damage_point = _player.global_position
		info.hit_part = DamageInfo.HitPart.HEAD
		info.add_element(WeaponDefs.Element.PHYSICS, 1.0)
		_attrs.take_damage(info))
	await _run("net_mirror", 0.4, func() -> void:
		_player.net_apply_health(107.0 / _health.max_health()))
	await _run("revive", 0.4, func() -> void:
		_attrs.hit(20.0)
		_health.revive(1.0))
	await _run("downed", 0.4, func() -> void:
		_health.set_downed(true))
	await _run("health_kill", 0.6, func() -> void:
		_health.kill())

	_verify_rows()
	_report_out()
	get_tree().quit(0 if _fails.is_empty() else 1)


func _clear_hazards() -> void:
	for group in ["fire_patch", "smoke_cloud"]:
		for n in get_tree().get_nodes_in_group(group):
			if is_instance_valid(n):
				n.queue_free()


func _reset() -> void:
	_clear_hazards()
	if _attrs.buffs != null:
		_attrs.buffs.clear()
	_health.downed = false
	_health.revive(1.0)
	GmPanel.teleport_to(_player, WILD)
	await get_tree().create_timer(0.3).timeout


func _run(label: String, wait: float, fn: Callable) -> void:
	await _reset()
	var n0 := _read_rows().size()
	fn.call()
	await get_tree().create_timer(wait).timeout
	var rows := _read_rows()
	_labels.append(label)
	_by_label[label] = rows.slice(n0)
	print("[trace-verify] %-16s 新增记录=%d" % [label, rows.size() - n0])


func _read_rows() -> Array:
	var path := DamageTrace.log_path()
	if not FileAccess.file_exists(path):
		return []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var out: Array = []
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var parsed: Variant = JSON.parse_string(line)
		if parsed is Dictionary:
			out.append(parsed)
	f.close()
	return out


func _verify_rows() -> void:
	var all := _read_rows()
	_check("日志有结构化记录", not all.is_empty(), "rows=%d" % all.size())
	var bad_base := 0
	var bad_dmg := 0
	var bad_caller := 0
	var hurt_n := 0
	var delta_n := 0
	var callers := {}
	for r in all:
		var row := r as Dictionary
		if not row.has_all(BASE_KEYS):
			bad_base += 1
		var kind := str(row.get("kind", ""))
		if kind == "hurt":
			hurt_n += 1
			var d: Variant = row.get("dmg", null)
			if not (d is Dictionary) or not (d as Dictionary).has_all(DMG_KEYS):
				bad_dmg += 1
		elif kind == "delta":
			delta_n += 1
		var c: Dictionary = row.get("caller", {}) as Dictionary
		if c.is_empty() or str(c.get("source", "")) == "" \
				or str(row.get("chain", "")).is_empty():
			bad_caller += 1
		else:
			callers[str(c.get("source", "")) + ":" + str(c.get("function", ""))] = true
	_check("每条记录基础字段齐全（16 键）", bad_base == 0, "bad=%d" % bad_base)
	_check("每条 hurt 记录 DamageInfo 字段齐全（24 键）", bad_dmg == 0,
		"bad=%d hurt=%d" % [bad_dmg, hurt_n])
	_check("每条记录都能反查到业务调用点", bad_caller == 0,
		"bad=%d callers=%d" % [bad_caller, callers.size()])
	_check("hurt 与 delta 两类改血路径都被覆盖", hurt_n > 0 and delta_n > 0,
		"hurt=%d delta=%d" % [hurt_n, delta_n])

	var missing: Array[String] = []
	for l in _labels:
		var rr := _by_label.get(l, []) as Array
		if rr.is_empty():
			missing.append(l)
	_check("所有 11 条注入路径 0 遗漏", missing.is_empty(),
		"missing=%s" % str(missing))

	# 关键：联机血量镜像旁路必须能被溯源到 net_apply_health。
	var mirror := _by_label.get("net_mirror", []) as Array
	var mirror_ok := false
	for r in mirror:
		var row := r as Dictionary
		var c: Dictionary = row.get("caller", {}) as Dictionary
		if str(c.get("function", "")) == "net_apply_health":
			mirror_ok = true
	_check("联机镜像旁路可溯源到 net_apply_health", mirror_ok,
		"rows=%d" % mirror.size())

	var pvp := _by_label.get("pvp_control", []) as Array
	var pvp_ok := false
	var anonymous_ok := true
	for r in pvp:
		var row := r as Dictionary
		if str(row.get("kind", "")) == "hurt":
			var d: Dictionary = row.get("dmg", {}) as Dictionary
			pvp_ok = pvp_ok or str(d.get("source", "null")) != "null"
	for l in ["vehicle_impact", "vehicle_trauma", "fall_damage", "buff_dot"]:
		for r in (_by_label.get(l, []) as Array):
			var row := r as Dictionary
			if str(row.get("kind", "")) != "hurt":
				continue
			var d: Dictionary = row.get("dmg", {}) as Dictionary
			if str(d.get("source", "null")) != "null":
				anonymous_ok = false
	_check("有来源 / 无来源伤害在日志里可区分", pvp_ok and anonymous_ok,
		"pvp=%s anonymous=%s" % [str(pvp_ok), str(anonymous_ok)])

	# 来源清单：所有业务调用点去重输出，这就是「完整的受伤来源」。
	_report.append("# ENG.7 伤害溯源验证 | 记录 %d 条 | hurt %d / delta %d" % [
		all.size(), hurt_n, delta_n])
	_report.append("# 完整业务调用点（去重）：")
	for k in callers.keys():
		_report.append("#   " + str(k))
	_report.append("# 字段：label | kind | caller(source:function:line) | source | type | final | hp | 完整调用链")
	for l in _labels:
		for r in (_by_label.get(l, []) as Array):
			var row := r as Dictionary
			var c: Dictionary = row.get("caller", {}) as Dictionary
			var d: Dictionary = row.get("dmg", {}) as Dictionary
			_report.append("%s | %s | %s:%s:%s | %s | %s | %s | %.1f→%.1f | %s" % [
				l, str(row.get("kind", "")),
				str(c.get("source", "")).get_file(),
				str(c.get("function", "")), str(c.get("line", 0)),
				str(d.get("source", "-")), str(d.get("damage_type", "-")),
				str(d.get("final_damage", "-")),
				float(row.get("before", 0.0)), float(row.get("after", 0.0)),
				str(row.get("chain", ""))])


func _report_out() -> void:
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f != null:
		for l in _report:
			f.store_line(l)
		f.close()
	for l in _report:
		print("[trace-verify] " + l)
	print("[trace-verify] 断言=%d 失败=%d" % [_checks, _fails.size()])
	if not _fails.is_empty():
		print("[trace-verify] 失败项: %s" % "、".join(_fails))
	else:
		print("[trace-verify] 报告已落盘 %s" % REPORT)


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails.append(name)
	print("[trace-verify] %-48s %s %s" % [name, "PASS" if ok else "FAIL", detail])
