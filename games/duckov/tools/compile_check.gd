extends SceneTree
## 快速体检：把指定脚本（默认整个 games/duckov）逐个 load 一遍，
## 把解析 / 编译错误列出来。比跑一遍游戏快得多，适合多人同时改项目时用。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/compile_check.gd

const ROOT := "res://games/duckov"


func _initialize() -> void:
	var files := _walk("res://games/duckov")
	var bad := 0
	for f in files:
		var s: Script = load(f as String)
		# load() 对解析失败的脚本照样返回一个壳子（实测 base_type 是空的），
		# 只判 null 会让写坏的脚本大摇大摆从门禁下溜过去。
		if s == null or s.get_instance_base_type() == "":
			print("[compile] FAIL %s" % (f as String))
			bad += 1
	print("[compile] scripts=%d failed=%d" % [files.size(), bad])
	quit(0 if bad == 0 else 1)


func _walk(dir: String) -> Array[String]:
	var out: Array[String] = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name.begins_with("."):
			name = da.get_next()
			continue
		var full: String = dir.path_join(name)
		if da.current_is_dir():
			out.append_array(_walk(full))
		elif (name as String).ends_with(".gd"):
			out.append(full)
		name = da.get_next()
	da.list_dir_end()
	return out
