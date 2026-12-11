class_name DamageTrace
extends RefCounted
## 全局伤害溯源（ENG.7 的可运行最小实现）。默认完全关闭，不改任何游戏行为。
##
## 开启方式（进程启动前设环境变量，或在自检里 OS.set_environment）：
##   DUCKOV_DAMAGE_TRACE=1            开关
##   DUCKOV_DAMAGE_TRACE_TAG=verify   日志标签，避免多进程 / 多轮互相覆盖
##
## 产物：damage_trace_<tag>_<pid>.jsonl（每行一条 JSON），按 PID 分文件，
## 专用服务器 + 两个纯客户端各写各的，不会互相踩。落盘目录按优先级取：
##   1. DUCKOV_DAMAGE_TRACE_DIR 指定的绝对磁盘路径（导出包 / 线上服推荐）
##   2. res://docs/ci/logs（编辑器 / 源码树跑，可写）
##   3. user://damage_trace（导出 .pck 后 res:// 只读时自动兜底）
## 首条记录写入时会打印一次真实绝对路径，避免「开了日志却找不到文件」。
##
## 为什么挂在 HealthComponent 而不是 Player：全工程所有改血最终都要过
## hurt() / _set_current() / set_downed()，包括联机的 net_apply_health 镜像旁路。
## 一条记录里带完整 DamageInfo + 调用栈，就能从「血条掉了」反查到唯一的业务调用点。

const ENV_ON := "DUCKOV_DAMAGE_TRACE"
const ENV_TAG := "DUCKOV_DAMAGE_TRACE_TAG"
## 可选：显式指定落盘目录（绝对磁盘路径）。导出包 / 线上服用它最稳。
const ENV_DIR := "DUCKOV_DAMAGE_TRACE_DIR"
const LOG_DIR := "res://docs/ci/logs"
const FALLBACK_DIR := "user://damage_trace"

static var _seq := 0
static var _dir := ""
static var _printed := false
static var _warned := false


static func enabled() -> bool:
	return OS.has_environment(ENV_ON) and OS.get_environment(ENV_ON) != "0"


static func log_dir() -> String:
	if _dir == "":
		_dir = _resolve_dir()
	return _dir


static func _resolve_dir() -> String:
	var override := OS.get_environment(ENV_DIR)
	if override != "":
		DirAccess.make_dir_recursive_absolute(override)
		return override
	# 编辑器 / 源码树里 res:// 可写；导出 .pck 后 res:// 只读，写不进去。
	# 探测一次，失败就退回 user://，并由首条记录把真实绝对路径打出来。
	var probe := LOG_DIR + "/.damage_trace_probe"
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f != null:
		f.close()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(probe))
		return LOG_DIR
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(FALLBACK_DIR))
	return FALLBACK_DIR


static func log_path() -> String:
	var tag := OS.get_environment(ENV_TAG)
	if tag == "":
		tag = "run"
	return "%s/damage_trace_%s_%d.jsonl" % [log_dir(), tag, OS.get_process_id()]


## 一次走 hurt() 结算的伤害。info.final_damage 已经算完，字段最全。
static func record_hurt(info: DamageInfo, host: Node, before: float,
		after: float, kind := "hurt") -> void:
	if not enabled() or host == null:
		return
	var stack := _stack()
	# 调用点在 hurt() 结算末尾：after 是真实血量，不是按 final_damage 估算的。
	var row := _base(kind, host, before, after, stack)
	row["downed_window"] = is_equal_approx(before, after)
	if info != null:
		row["dmg"] = _info(info)
	_append(row)


## 不经过 hurt() 的改血：治疗、复活、kill()、倒地置零、联机血量镜像覆盖。
## 调用栈里出现 hurt 就跳过 —— 那一笔已经由 record_hurt 记过了。
static func record_delta(host: Node, before: float, after: float, tag: String = "") -> void:
	if not enabled() or host == null or is_equal_approx(before, after):
		return
	var stack := _stack()
	for f in stack:
		if str(f.get("function", "")) == "hurt":
			return
	var row := _base("delta", host, before, after, stack)
	row["via"] = tag
	_append(row)


static func _base(kind: String, host: Node, before: float, after: float,
		stack: Array) -> Dictionary:
	_seq += 1
	var tree := host.get_tree()
	var authority := false
	var role := "offline"
	if tree != null:
		authority = NetService.simulates(tree)
		var svc := NetService.of(tree)
		if svc != null:
			role = str(svc.role)
	var caller := _caller(stack)
	return {
		"seq": _seq,
		"kind": kind,
		"ts": Time.get_unix_time_from_system(),
		"t_msec": Time.get_ticks_msec(),
		"frame": Engine.get_physics_frames(),
		"pid": OS.get_process_id(),
		"role": role,
		"authority": authority,
		"host": str(host.get_path()),
		"host_name": str(host.name),
		"before": snappedf(before, 0.001),
		"after": snappedf(after, 0.001),
		"delta": snappedf(after - before, 0.001),
		"caller": caller,
		"chain": _chain(stack),
		"stack": stack,
	}


static func _info(info: DamageInfo) -> Dictionary:
	var src := "null"
	var src_path := "null"
	var src_faction := ""
	if info.from_character != null and is_instance_valid(info.from_character):
		src = str(info.from_character.name)
		src_path = str(info.from_character.get_path())
		src_faction = FactionDefs.faction_of(info.from_character)
	var ef: Array = []
	for e in info.element_factors:
		ef.append({"element": int((e as Dictionary).get("element", -1)),
			"factor": float((e as Dictionary).get("factor", 0.0))})
	var ed: Array = []
	for e in info.element_damage:
		ed.append({"element": int((e as Dictionary).get("element", -1)),
			"damage": float((e as Dictionary).get("damage", 0.0)),
			"blunt": bool((e as Dictionary).get("blunt", false))})
	return {
		"source": src,
		"source_path": src_path,
		"source_faction": src_faction,
		"damage_type": int(info.damage_type),
		"damage_value": snappedf(info.damage_value, 0.001),
		"final_damage": snappedf(info.final_damage, 0.001),
		"blunt_damage": snappedf(info.blunt_damage, 0.001),
		"ignore_armor": info.ignore_armor,
		"ignore_difficulty": info.ignore_difficulty,
		"is_explosion": info.is_explosion,
		"crit": int(info.crit),
		"hit_part": int(info.hit_part),
		"part_name": DamageInfo.part_name(int(info.hit_part)),
		"hit_head": info.hit_head,
		"from_weapon_id": int(info.from_weapon_id),
		"armor_piercing": snappedf(info.armor_piercing, 0.001),
		"armor_break": snappedf(info.armor_break, 0.001),
		"buff_id": int(info.buff_id),
		"buff_chance": snappedf(info.buff_chance, 0.001),
		"bleed_chance": snappedf(info.bleed_chance, 0.001),
		"point": _v3(info.damage_point),
		"normal": _v3(info.damage_normal),
		"element_factors": ef,
		"element_damage": ed,
	}


static func _v3(v: Vector3) -> Dictionary:
	return {"x": snappedf(v.x, 0.001), "y": snappedf(v.y, 0.001),
		"z": snappedf(v.z, 0.001)}


static func _stack() -> Array:
	var out: Array = []
	for f in get_stack():
		out.append({"source": str((f as Dictionary).get("source", "")),
			"function": str((f as Dictionary).get("function", "")),
			"line": int((f as Dictionary).get("line", 0))})
	return out


## 第一个不在 health_component.gd / damage_trace.gd 里的帧 = 业务调用点。
static func _caller(stack: Array) -> Dictionary:
	for f in stack:
		var src := str((f as Dictionary).get("source", ""))
		if src.ends_with("damage_trace.gd") or src.ends_with("health_component.gd"):
			continue
		return {"source": src,
			"function": str((f as Dictionary).get("function", "")),
			"line": int((f as Dictionary).get("line", 0))}
	return {}


static func _chain(stack: Array) -> String:
	var parts: Array[String] = []
	for f in stack:
		parts.append("%s:%s:%d" % [
			str((f as Dictionary).get("source", "")).get_file(),
			str((f as Dictionary).get("function", "")),
			int((f as Dictionary).get("line", 0))])
	return " > ".join(parts)


static func _append(row: Dictionary) -> void:
	var path := log_path()
	var exists := FileAccess.file_exists(path)
	var f := FileAccess.open(path, FileAccess.READ_WRITE if exists else FileAccess.WRITE)
	if f == null:
		if not _warned:
			_warned = true
			var msg := ("[damage-trace] 打不开日志文件 path=%s dir=%s，"
				+ "请设 DUCKOV_DAMAGE_TRACE_DIR 指向可写目录") % [
					ProjectSettings.globalize_path(path), log_dir()]
			print(msg)
		return
	if not _printed:
		_printed = true
		print("[damage-trace] 落盘 path=%s" % ProjectSettings.globalize_path(path))
	if exists:
		f.seek_end()
	else:
		f.store_line("# DamageTrace v1 | pid=%d tag=%s | kind=hurt/delta" % [
			OS.get_process_id(), OS.get_environment(ENV_TAG)])
	f.store_line(JSON.stringify(row))
	f.close()
