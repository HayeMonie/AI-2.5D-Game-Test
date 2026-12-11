extends Node
## 会话心跳与本地崩溃报告。引擎原生崩溃无法在 GDScript 内捕获，
## 所以用「上次会话仍是 running」判断非正常退出，并在下次启动生成报告。

const DIR := "user://eng"
const SESSION := "user://eng/session.json"
const REPORTS := "user://eng/crash_reports"

var last_report := ""


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	_check_previous()
	_write_session()


func _exit_tree() -> void:
	mark_clean()


func _check_previous() -> void:
	if not FileAccess.file_exists(SESSION):
		return
	var f := FileAccess.open(SESSION, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	if str(d.get("status", "")) != "running":
		return
	var stamp := str(d.get("started_at", "unknown")).replace(":", "-").replace(" ", "_")
	var out_dir := REPORTS.path_join(stamp)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	d["status"] = "unclean_exit"
	d["detected_at"] = Time.get_datetime_string_from_system()
	var p := out_dir.path_join("report.json")
	var of := FileAccess.open(p, FileAccess.WRITE)
	if of != null:
		of.store_string(JSON.stringify(d, "\t"))
		of.close()
		last_report = p
		print("[crash] previous session did not exit cleanly -> %s" % p)


func update_context(extra: Dictionary) -> void:
	if not FileAccess.file_exists(SESSION):
		return
	var f := FileAccess.open(SESSION, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	for k in extra.keys():
		d[k] = extra[k]
	var of := FileAccess.open(SESSION, FileAccess.WRITE)
	if of != null:
		of.store_string(JSON.stringify(d, "\t"))
		of.close()


func mark_clean() -> void:
	if not FileAccess.file_exists(SESSION):
		return
	var f := FileAccess.open(SESSION, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	d["status"] = "clean"
	d["ended_at"] = Time.get_datetime_string_from_system()
	var of := FileAccess.open(SESSION, FileAccess.WRITE)
	if of != null:
		of.store_string(JSON.stringify(d, "\t"))
		of.close()


func _write_session() -> void:
	var d := {
		"status": "running",
		"pid": OS.get_process_id(),
		"started_at": Time.get_datetime_string_from_system(),
		"godot": Engine.get_version_info().get("string", "unknown"),
		"executable": OS.get_executable_path(),
	}
	var f := FileAccess.open(SESSION, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, "\t"))
		f.close()
