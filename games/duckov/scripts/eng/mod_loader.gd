extends Node
## 本地 Mod v1：manifest + 可选 PCK + 启用列表。
##
## Mod 只能来自本机目录，不做远程下载。PCK 加载发生在 autoload 阶段；
## 启用/停用需要重启客户端才能完整生效。

const API_VERSION := 1
const USER_ROOT := "user://mods"
const DEV_ROOT := "res://mods"
const STATE_PATH := "user://eng/mods_enabled.json"

var _enabled: Dictionary = {}
var _active: Dictionary = {}
var _errors: Array[String] = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(USER_ROOT))
	_load_state()


func scan() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_scan_root(USER_ROOT, out)
	_scan_root(DEV_ROOT, out)
	return out


func load_enabled() -> void:
	_errors.clear()
	for entry in scan():
		var d := entry as Dictionary
		var id := str(d.get("id", ""))
		if id.is_empty() or not bool(d.get("enabled", false)):
			continue
		var pack := str(d.get("pack", ""))
		if pack.is_empty():
			_active[id] = d
			continue
		var p := str(d.get("_dir", "")).path_join(pack)
		if not FileAccess.file_exists(p):
			_errors.append("%s: 缺少 %s" % [id, pack])
			continue
		var ok := ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(p), true)
		if not ok:
			_errors.append("%s: PCK 加载失败" % id)
			continue
		_active[id] = d
		print("[mod] loaded id=%s pack=%s" % [id, pack])


func set_enabled(id: String, enabled: bool) -> void:
	_enabled[id] = enabled
	_save_state()


func is_enabled(id: String) -> bool:
	return bool(_enabled.get(id, false))


func active_mods() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _active.keys():
		out.append((_active[id] as Dictionary).duplicate(true))
	out.sort_custom(func(a, b): return str((a as Dictionary).get("id", "")) < str((b as Dictionary).get("id", "")))
	return out


func errors() -> Array[String]:
	return _errors.duplicate()


func _scan_root(root: String, out: Array[Dictionary]) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(root)):
		return
	var da := DirAccess.open(root)
	if da == null:
		return
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if not name.begins_with("."):
			var dir := root.path_join(name)
			if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
				var d := _read_manifest(dir)
				if not d.is_empty():
					out.append(d)
		name = da.get_next()
	da.list_dir_end()


func _read_manifest(dir: String) -> Dictionary:
	var p := dir.path_join("manifest.json")
	if not FileAccess.file_exists(p):
		return {}
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return {}
	var d := parsed as Dictionary
	var id := str(d.get("id", "")).strip_edges()
	if id.is_empty() or id.validate_node_name() != id:
		return {}
	if int(d.get("api", 0)) != API_VERSION:
		return {}
	d["_dir"] = dir
	d["installed"] = true
	if _enabled.has(id):
		d["enabled"] = bool(_enabled[id])
	elif d.has("enabled_by_default"):
		d["enabled"] = bool(d.get("enabled_by_default", false))
	else:
		d["enabled"] = bool(d.get("enabled", false))
	return d


func _load_state() -> void:
	if not FileAccess.file_exists(STATE_PATH):
		return
	var f := FileAccess.open(STATE_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		_enabled = parsed as Dictionary


func _save_state() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://eng"))
	var f := FileAccess.open(STATE_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_enabled, "\t"))
	f.close()
