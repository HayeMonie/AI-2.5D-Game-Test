extends SceneTree
## audio_config.csv -> Godot 资源。真相源是 CSV，这里只负责导出，生成物不手改。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_audio_config.gd
##
## 产出：
##   data/audio/default_bus_layout.tres  七条总线 + 效果链（project.godot 已指向它）
##   data/audio/audio_events.tres        373 事件 + 7 总线 + 全局参数（运行时读）
##   data/audio/audio_events.json        同上，给 GM 面板与合规台账用
##
## 为什么总线布局是手写文本而不是 ResourceSaver：
## 这台机器上 `AudioBusLayout.new()` 在另一个 Godot 实例开着时会死锁（AudioServer
## 拿不到设备锁，headless / 窗口模式都复现）。写文本资源是唯一稳定的路子，
## 因此下面的 _emit_bus_layout 就是照 AudioBusLayout 的文本格式拼字符串。
## 万一格式出错，AudioConfig.ensure_bus_layout() 会在游戏里按表重建，不会卡启动。
##
## 放心重跑：三个产物全量覆盖，CSV 是唯一输入。

const CSV := "res://docs/ref/audio/audio_config.csv"
const OUT_DIR := "res://games/duckov/data/audio"
const OUT_LAYOUT := OUT_DIR + "/default_bus_layout.tres"
const OUT_TABLE := OUT_DIR + "/audio_events.tres"
const OUT_JSON := OUT_DIR + "/audio_events.json"


func _init() -> void:
	var rows := _read_csv()
	if rows.is_empty():
		printerr("[gen_audio_config] 读不到 CSV：" + CSV)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	var bus_rows: Array[Dictionary] = []
	for r in rows:
		if str(r["row_type"]) == "bus":
			bus_rows.append(r as Dictionary)

	var err := _write_text(OUT_LAYOUT, _emit_bus_layout(bus_rows))
	var table := _build_table(rows)
	if err == OK:
		err = ResourceSaver.save(table, OUT_TABLE)
	_write_json(table)

	var counts := {"event": 0, "bus": 0, "global": 0}
	for r in rows:
		counts[str(r["row_type"])] += 1
	print("[gen_audio_config] %s -> %d 行 %s" % [CSV, rows.size(), counts])
	print("[gen_audio_config] %s：%d 条总线" % [OUT_LAYOUT, bus_rows.size()])
	print("[gen_audio_config] %s：%d 事件" % [OUT_TABLE, table.events.size()])
	quit(0 if err == OK else 1)


# ------------------------------------------------------------------ CSV
func _read_csv() -> Array[Dictionary]:
	var path := CSV
	if not FileAccess.file_exists(path):
		path = ProjectSettings.globalize_path(CSV)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		printerr("[gen_audio_config] 打不开：" + path)
		return []
	var header := _split_csv_line(f.get_line())
	if header.size() > 0:
		header[0] = header[0].strip_edges().lstrip("﻿")
	var rows: Array[Dictionary] = []
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges() == "":
			continue
		var cells := _split_csv_line(line)
		var row := {}
		for i in header.size():
			row[header[i]] = cells[i] if i < cells.size() else ""
		rows.append(row)
	f.close()
	return rows


## 支持引号与转义双引号的最小 RFC4180 切分。
func _split_csv_line(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var cur := ""
	var in_quotes := false
	var i := 0
	while i < line.length():
		var c := line[i]
		if in_quotes:
			if c == "\"":
				if i + 1 < line.length() and line[i + 1] == "\"":
					cur += "\""
					i += 2
					continue
				in_quotes = false
				i += 1
				continue
			cur += c
			i += 1
			continue
		if c == "\"":
			in_quotes = true
		elif c == ",":
			out.append(cur)
			cur = ""
		else:
			cur += c
		i += 1
	out.append(cur)
	return out


# ------------------------------------------------------------------ 总线布局（文本）
func _emit_bus_layout(bus_rows: Array[Dictionary]) -> String:
	var blocks := PackedStringArray()    ## 每个元素是一整个 [sub_resource] 块
	var body := PackedStringArray()      ## [resource] 里的 bus/N/... 行
	var effect_no := 0
	for idx in bus_rows.size():
		var row := bus_rows[idx]
		var num := idx + 1
		body.append("bus/%d/name = \"%s\"" % [num, str(row.get("name", ""))])
		body.append("bus/%d/solo = false" % num)
		body.append("bus/%d/mute = false" % num)
		body.append("bus/%d/bypass_fx = false" % num)
		body.append("bus/%d/volume_db = %s" % [num, _fmt_float(str(row.get("gain_db", "0")))])
		var parent := str(row.get("parent", ""))
		body.append("bus/%d/send = \"%s\"" % [num, parent])
		var slot := 1
		for entry in str(row.get("effects", "")).split(";", false):
			var raw := str(entry).strip_edges()
			if raw == "":
				continue
			var type := _effect_type(raw)
			if type == "":
				push_warning("[gen_audio_config] 未知效果器：" + raw)
				continue
			effect_no += 1
			var sid := "%s_%d" % [type, effect_no]
			var block := "[sub_resource type=\"%s\" id=\"%s\"]\n" % [type, sid]
			var args := _effect_args(raw)
			for key in args.keys():
				block += "%s = %s\n" % [key, _fmt_value(type, key, str(args[key]))]
			blocks.append(block)
			body.append("bus/%d/effect/%d/effect = SubResource(\"%s\")" % [num, slot, sid])
			body.append("bus/%d/effect/%d/enabled = true" % [num, slot])
			slot += 1

	var out := "[gd_resource type=\"AudioBusLayout\" load_steps=%d format=3]\n\n" % (blocks.size() + 1)
	for block in blocks:
		out += block + "\n"
	out += "[resource]\n"
	for line in body:
		out += line + "\n"
	return out


## effects 语法：`name(p=v,p=v)`。
func _effect_name(raw: String) -> String:
	var open := raw.find("(")
	return raw.substr(0, open).strip_edges() if open >= 0 else raw.strip_edges()


func _effect_args(raw: String) -> Dictionary:
	var out := {}
	var open := raw.find("(")
	if open < 0 or not raw.ends_with(")"):
		return out
	for pair in raw.substr(open + 1, raw.length() - open - 2).split(",", false):
		var kv := str(pair).split("=", false, 2)
		if kv.size() == 2:
			out[str(kv[0]).strip_edges()] = str(kv[1]).strip_edges()
	return out


func _effect_type(raw: String) -> String:
	match _effect_name(raw):
		"limiter":
			return "AudioEffectLimiter"
		"lowpass":
			return "AudioEffectLowPassFilter"
		"compressor":
			return "AudioEffectCompressor"
		"reverb":
			return "AudioEffectReverb"
		_:
			return ""


## CSV 里全是字符串，落到文本资源要还原成 true/false / 浮点 / 引号字符串。
func _fmt_value(type: String, key: String, value: String) -> String:
	var bool_props := ["soft_clip"]
	if key in bool_props:
		return "true" if value in ["1", "true", "yes"] else "false"
	if key == "sidechain":
		return "\"%s\"" % value
	return _fmt_float(value)


func _fmt_float(value: String) -> String:
	return str(value.to_float())


# ------------------------------------------------------------------ 表 / JSON
func _build_table(rows: Array) -> AudioEventTable:
	var t := AudioEventTable.new()
	t.source_csv = CSV
	t.generated_at = Time.get_datetime_string_from_system()
	for r in rows:
		var row := r as Dictionary
		match str(row.get("row_type", "")):
			"event":
				t.events[StringName(str(row.get("id", "")))] = row
			"bus":
				t.buses[StringName(str(row.get("name", "")))] = row
			"global":
				t.globals[StringName(str(row.get("name", "")))] = str(row.get("value", ""))
	return t


func _write_text(path: String, text: String) -> int:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[gen_audio_config] 写不出：" + path)
		return FAILED
	f.store_string(text)
	f.close()
	return OK


func _write_json(t: AudioEventTable) -> void:
	var payload := {
		"source_csv": t.source_csv,
		"generated_at": t.generated_at,
		"events": t.events,
		"buses": t.buses,
		"globals": t.globals,
	}
	var f := FileAccess.open(OUT_JSON, FileAccess.WRITE)
	if f == null:
		push_warning("[gen_audio_config] 写不出 JSON：" + OUT_JSON)
		return
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
