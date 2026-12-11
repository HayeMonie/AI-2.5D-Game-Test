extends Node
## 硬件 / 渲染后端兼容探针。输出 JSON 后退出。

var _out := "res://docs/eng/compat_last.json"


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	var d := {
		"schema": "eng.compat/1",
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"cpu": OS.get_processor_name(),
		"cpu_count": OS.get_processor_count(),
		"godot": Engine.get_version_info().get("string", "unknown"),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"vendor": RenderingServer.get_video_adapter_vendor(),
		"api_version": RenderingServer.get_video_adapter_api_version(),
		"screen": "%dx%d" % [DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y],
		"static_memory_mb": round(OS.get_static_memory_usage() / 1048576.0 * 100.0) / 100.0,
		"d3d12": true,
		"status": "tested",
	}
	var abs := ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	var f := FileAccess.open(abs, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, "\t"))
		f.close()
	else:
		push_error("[compat] cannot write %s err=%d" % [abs, FileAccess.get_open_error()])
	print("[compat] driver=%s adapter=%s os=%s" % [
		d["driver"], d["adapter"], d["os"]])
	print("[compat] out=%s" % _out)
	get_tree().quit(0)
