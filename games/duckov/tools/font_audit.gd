extends SceneTree
## 字体字形审计（U-14）：duckov_ui.ttf 对本地化表（zh/en）与 UI 硬编码文案
## 的覆盖检查。缺字清单打到 stdout，退出码 1 = 有缺字。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/font_audit.gd

const FONT_PATH := "res://games/duckov/art/ui/fonts/duckov_ui.ttf"
const LOC_CSV := "res://docs/ref/data/localization_zh_en.csv"
const UI_GLOB := "res://games/duckov/scripts"


func _initialize() -> void:
	var font := load(FONT_PATH) as Font
	if font == null:
		print("[font-audit] 字体加载失败：%s" % FONT_PATH)
		quit(1)
		return
	var chars := {}
	var n_rows := _scan_csv(chars)
	var n_scripts := _scan_scripts(chars)
	var missing: Array[String] = []
	for c in chars.keys():
		var ch := str(c)
		if not font.has_char(ch.unicode_at(0)):
			missing.append(ch)
	print("[font-audit] 字符来源：本地化 %d 行 + UI 脚本 %d 个，去重 %d 字"
		% [n_rows, n_scripts, chars.size()])
	print("[font-audit] 缺字 %d 个%s" % [missing.size(),
		"" if missing.is_empty() else "：" + "".join(missing)])
	quit(0 if missing.is_empty() else 1)


func _scan_csv(chars: Dictionary) -> int:
	var f := FileAccess.open(LOC_CSV, FileAccess.READ)
	if f == null:
		return 0
	var n := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		n += 1
		_collect(line, chars)
	f.close()
	return n


func _scan_scripts(chars: Dictionary) -> int:
	var n := 0
	for f in _walk(UI_GLOB):
		n += 1
		_collect(FileAccess.open(f, FileAccess.READ).get_as_text(), chars)
	return n


func _walk(dir: String) -> Array[String]:
	var out: Array[String] = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		var p := dir + "/" + name
		if da.current_is_dir() and not name.begins_with("."):
			out.append_array(_walk(p))
		elif name.ends_with(".gd"):
			out.append(p)
		name = da.get_next()
	da.list_dir_end()
	return out


func _collect(s: String, chars: Dictionary) -> void:
	for i in s.length():
		var u := s.unicode_at(i)
		# CJK + 常用全角标点 + ASCII 可见区
		if u >= 0x20 and (u < 0x7F or u >= 0x3000):
			chars[s[i]] = true
