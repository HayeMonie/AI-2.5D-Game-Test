extends SceneTree
## MAP.0 / M-10 —— 可破坏墙 / 钥匙门 / 凭证门：提取标记 + 字段统一 + 审计。
## 一条命令干三件事：从烘焙报告 instances.csv 里按命名认出候选 → 合并人工标记
## → 写统一字段的 markers.csv 与 <id>_markers.tres，顺手把字段完整性审一遍。
## 用法:
##   godot --headless --path . --script res://games/duckov/tools/level_markers.gd -- --level m0synth
##   godot --headless --path . --script res://games/duckov/tools/level_markers.gd -- --all
##   （人工标记放 data/levels/<id>_markers_manual.json，--dry 只出报告不写 tres）
## 退出码：0 = 无红灯；1 = 有红灯；2 = 注册表读不出来。
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")
const LevelMarkerLib := preload("res://games/duckov/scripts/level/level_marker_lib.gd")
const LevelMarkerSpec := preload("res://games/duckov/scripts/level/level_marker_spec.gd")
## 原作物品表：type_id ↔ our_id 的映射工厂（docs/ref/data/items.json）
const ITEMS_JSON := "res://docs/ref/data/items.json"
var _FAM := RegEx.create_from_string("(?:_\\d+)+$")
var _all := false
var _only := ""
var _dry := false
var _strict := false
var _passed := 0
var _failed := 0
var _skipped: Array[String] = []
var _red_all := 0
var _yellow_all := 0
var _gates_all := 0
var _audited: Array[String] = []
var _dropped := 0
var _families: Dictionary = {}
## 每张图最多打印多少条提示，其余只报条数（详情看 markers.csv）
var _note_limit := 12
## our_id -> {type_id, dir, tags}
var _items: Dictionary = {}

func _init() -> void:
	_all = _has("--all")
	_only = _arg("--level", "")
	_dry = _has("--dry")
	_strict = _has("--strict")

func _initialize() -> void:
	if _all:
		for c in LevelRegistry.all():
			_run_one((c as LevelConfig).id)
	elif not _only.is_empty():
		_run_one(_only)
	else:
		_run_one(LevelRegistry.current_id())
	print("[markers] 图=%d 通过=%d 失败=%d 红=%d 黄=%d 门禁=%d 跳过=[%s]" % [
		_passed + _failed + _skipped.size(), _passed, _failed, _red_all, _yellow_all,
		_gates_all, ", ".join(_skipped)])
	quit(1 if _failed > 0 else 0)

# ---------- 一张图 ----------

func _run_one(id: String) -> void:
	_dropped = 0
	_families = {}
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		_skipped.append("%s(无配置)" % id)
		return
	var inst := _read_instances(cfg)
	if inst.is_empty():
		_skipped.append("%s(未烘焙/无 instances.csv)" % id)
		return
	var spec := cfg.marker_spec
	var manual := _read_manual(cfg)
	_items = _load_items()
	var entries: Array[Dictionary] = []
	var unknown_manual: Array[String] = []
	var used_manual: Dictionary = {}
	for row in inst:
		var d := row as Dictionary
		var name: String = d.get("name", "") as String
		var t := _classify(name, spec)
		if t.is_empty():
			continue
		var e := LevelMarkerLib.empty_row()
		e["type"] = t
		e["source_name"] = name
		e["family"] = _family(name)
		e["tile"] = d.get("tile", "0")
		_fill_geometry(e, d)
		if t == "destructible" and not _looks_like_wall(e, spec):
			_dropped += 1
			continue
		if t == "destructible":
			_families[str(e["family"])] = int(_families.get(str(e["family"]), 0)) + 1
		e["origin"] = "auto_name"
		var m: Dictionary = _manual_for(manual, name, d.get("tile", "0") as String)
		if not m.is_empty():
			used_manual[_manual_key(m)] = true
			_apply_manual(e, m, spec)
		_settle(e, spec)
		if bool(m.get("remove", false)):
			continue
		entries.append(e)
	## 人工标记里补的实例（源场景里没有对应实例 = 指错了）
	for m2 in manual:
		var md := m2 as Dictionary
		var k := _manual_key(md)
		if used_manual.has(k):
			continue
		if not md.has("pos"):
			unknown_manual.append(str(md.get("source_name", "?")))
			continue
		var e2 := LevelMarkerLib.empty_row()
		e2["type"] = str(md.get("type", ""))
		e2["source_name"] = str(md.get("source_name", ""))
		e2["family"] = _family(str(md.get("source_name", "")))
		e2["tile"] = str(md.get("tile", "0"))
		var p: Array = md["pos"] as Array
		e2["pos_x"] = _num(p[0]); e2["pos_y"] = _num(p[1]); e2["pos_z"] = _num(p[2])
		_apply_manual(e2, md, spec)
		e2["origin"] = "manual"
		_settle(e2, spec)
		entries.append(e2)
	entries.sort_custom(func(a, b): return _sort_key(a) < _sort_key(b))
	_number(entries, id)
	var res := _audit(cfg, entries, spec, unknown_manual)
	var red: int = res["red"]
	var yellow: int = res["yellow"]
	if _strict:
		red += yellow
	_red_all += red
	_yellow_all += yellow
	_gates_all += int(res["gates"])
	if red > 0:
		_failed += 1
	else:
		_passed += 1
	_audited.append(id)
	_write_csv(cfg, entries)
	if not _dry:
		_save_lib(cfg, entries, spec)
	var by := _count_types(entries)
	print("[markers] id=%s 候选=%d 普通门=%d 钥匙门=%d 凭证门=%d 可破坏=%d 人工=%d 欠债=%d 红=%d 黄=%d 丢弃=%d" % [
		id, entries.size(), by["door_open"], by["door_key"], by["door_credential"],
		by["destructible"], manual.size(), int(res["debts"]), red, yellow, _dropped])
	if not _families.is_empty():
		print("[markers] %s：可破坏候选家族 %d 个，前 5：%s" % [id, _families.size(), _fam_top()])
	var notes: Array[String] = res["notes"]
	for i in mini(_note_limit, notes.size()):
		print("[markers] %s：%s" % [id, notes[i]])
	if notes.size() > _note_limit:
		print("[markers] %s：…另有 %d 条提示未打印，详情见该图 markers.csv 的 notes 列" % [
			id, notes.size() - _note_limit])

# ---------- 分类 ----------

func _classify(name: String, spec) -> String:
	if _match(spec.door_skip_regex, name):
		return ""
	if _match(spec.door_regex, name):
		return "door_key" if _match(spec.locked_door_regex, name) else "door_open"
	if _match(spec.destructible_regex, name) and not _match(spec.destructible_skip_regex, name):
		return "destructible"
	return ""


## 预制体家族名：去掉尾部一串实例号（Pfb_WoodBoards_01_9 -> Pfb_WoodBoards），
## 同一家族的候选在报告里能归并看，省得设计对着 2000 行同款木板。
func _family(name: String) -> String:
	return _FAM.sub(name, "", true)


## 可破坏件得像一堵墙：够高、够薄。地板 / 台面 / 招牌直接丢掉并计数。
func _looks_like_wall(e: Dictionary, spec) -> bool:
	var h := float(str(e.get("size_y", "0")))
	var sx := float(str(e.get("size_x", "0")))
	var sz := float(str(e.get("size_z", "0")))
	return h >= (spec.min_destructible_height as float) \
		and minf(sx, sz) <= (spec.max_destructible_thickness as float)

func _match(pattern: String, s: String) -> bool:
	var re := RegEx.create_from_string(pattern)
	return re.search(s) != null

func _fill_geometry(e: Dictionary, d: Dictionary) -> void:
	var mn := Vector3(_f(d, "min_x"), _f(d, "min_y"), _f(d, "min_z"))
	var mx := Vector3(_f(d, "max_x"), _f(d, "max_y"), _f(d, "max_z"))
	var c := (mn + mx) * 0.5
	var sz := mx - mn
	e["pos_x"] = "%.3f" % c.x
	e["pos_y"] = "%.3f" % c.y
	e["pos_z"] = "%.3f" % c.z
	e["size_x"] = "%.3f" % sz.x
	e["size_y"] = "%.3f" % sz.y
	e["size_z"] = "%.3f" % sz.z

func _apply_manual(e: Dictionary, m: Dictionary, spec) -> void:
	if m.has("type"):
		e["type"] = str(m["type"])
	if m.has("require_item_id"):
		e["require_item_id"] = str(m["require_item_id"])
		e["require_item_type_id"] = _type_id_of(str(m["require_item_id"]))
		if _match(spec.credential_tag_regex, _tags_of(str(m["require_item_id"]))):
			if e["type"] == "door_key":
				e["type"] = "door_credential"
			e["credential_level"] = _credential_level(str(m["require_item_id"]))
	if m.has("credential_level"):
		e["credential_level"] = str(m["credential_level"])
	if m.has("hp"):
		e["hp"] = _num(m["hp"])
	if m.has("breach_tool"):
		e["breach_tool"] = str(m["breach_tool"])
	if m.has("breach_radius"):
		e["breach_radius"] = _num(m["breach_radius"])
	if m.has("save_key"):
		e["save_key"] = str(m["save_key"])
	if m.has("notes"):
		e["notes"] = str(m["notes"])
	if e["origin"] == "auto_name" and (m.has("require_item_id") or m.has("hp") or m.has("type")):
		e["origin"] = "manual"
## 收尾：填默认值、判 status

func _settle(e: Dictionary, spec) -> void:
	var t: String = e.get("type", "") as String
	var declared := str(e.get("origin", "")) != "auto_name"
	if t == "destructible":
		if str(e.get("hp", "")).is_empty() and declared:
			e["hp"] = "%.0f" % (spec.default_hp as float)
		if str(e.get("breach_tool", "")).is_empty() and declared:
			e["breach_tool"] = spec.default_breach_tool
		if str(e.get("breach_radius", "")).is_empty() and declared:
			e["breach_radius"] = "%.2f" % (spec.default_breach_radius as float)
		if str(e.get("danger_hp", "")).is_empty() and not str(e.get("hp", "")).is_empty():
			e["danger_hp"] = "%.0f" % (float(str(e["hp"])) * (spec.danger_ratio as float))
		e["passage_w"] = "%.2f" % (spec.breach_passage_w as float)
		e["passage_h"] = "%.2f" % (spec.breach_passage_h as float)
	else:
		e["passage_w"] = "%.2f" % (spec.breach_passage_w as float)
		e["passage_h"] = "%.2f" % (spec.breach_passage_h as float)
		if str(e.get("breach_tool", "")).is_empty():
			e["breach_tool"] = "none"
	var miss := _missing(e)
	e["status"] = "debt" if not miss.is_empty() else "ok"
	e["notes"] = _join_notes(str(e.get("notes", "")), miss)

func _join_notes(base: String, miss: Array) -> String:
	if miss.is_empty():
		return base
	var s := "缺字段：" + ",".join(miss)
	return (base + " " + s).strip_edges()

func _missing(e: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var t: String = e.get("type", "") as String
	for f in LevelMarkerSpec.required_fields(t):
		var s := str(e.get(f, ""))
		if s.is_empty() or s == "0" or s == "-1":
			out.append(f)
	return out

func _number(entries: Array, id: String) -> void:
	var n := {}
	var i := 0
	for e in entries:
		var d := e as Dictionary
		i += 1
		var t: String = d.get("type", "") as String
		var k := int(n.get(t, 0)) + 1
		n[t] = k
		d["marker_id"] = "%s:%s:%04d" % [id, t, k]

func _sort_key(e: Dictionary) -> String:
	return "%s|%s|%s" % [e.get("type", ""), e.get("source_name", ""), e.get("tile", "")]

## 家族归并：按实例数从多到少，取前 5，给设计一眼看全
func _fam_top() -> String:
	var arr: Array[Dictionary] = []
	for k in _families:
		arr.append({"name": k as String, "n": int(_families[k])})
	arr.sort_custom(func(a, b): return int(a["n"]) > int(b["n"]))
	var out: Array[String] = []
	for i in mini(5, arr.size()):
		out.append("%s×%d" % [(arr[i] as Dictionary)["name"], (arr[i] as Dictionary)["n"]])
	return " ".join(out)


func _count_types(entries: Array) -> Dictionary:
	var out := {"door_open": 0, "door_key": 0, "door_credential": 0, "destructible": 0}
	for e in entries:
		var t: String = (e as Dictionary).get("type", "") as String
		if out.has(t):
			out[t] = int(out[t]) + 1
	return out

# ---------- 审计 ----------

func _audit(cfg: LevelConfig, entries: Array, spec, unknown_manual: Array) -> Dictionary:
	var red := 0
	var yellow := 0
	var debts := 0
	var gates := 0
	var notes: Array[String] = []
	var seen: Dictionary = {}
	var scope := cfg.effective_world_rect()
	for e in entries:
		var d := e as Dictionary
		gates += 1
		var t: String = d.get("type", "") as String
		if not LevelMarkerSpec.types().has(t):
			red += 1
			notes.append("未知类型：%s（%s）" % [t, d.get("source_name", "")])
			continue
		var mid: String = d.get("marker_id", "") as String
		if seen.has(mid):
			red += 1
			notes.append("marker_id 重复：%s" % mid)
		seen[mid] = true
		var miss := _missing(d)
		if not miss.is_empty():
			debts += 1
			if str(d.get("origin", "")) == "manual":
				## 人工声明必须完整：写了 require_item_id 却解析不出 TypeID 就是真错
				red += 1
				notes.append("人工标记字段不全：%s 缺 %s" % [mid, ",".join(miss)])
			else:
				yellow += 1
		if t == "destructible":
			## 空字段上面已经记成欠债（黄），这里只校验"填了的值"对不对，
			## 否则自动候选（hp 留空等人工补）会被同一件事判两次红。
			var hps: String = d.get("hp", "") as String
			if not hps.is_empty():
				var hp := float(hps)
				if hp <= 0.0:
					red += 1
					notes.append("可破坏件耐久非正：%s hp=%s" % [mid, hps])
			var span := maxf(float(str(d.get("size_x", "0"))), float(str(d.get("size_z", "0"))))
			var thick := minf(float(str(d.get("size_x", "0"))), float(str(d.get("size_z", "0"))))
			if span > (spec.max_destructible_span as float):
				yellow += 1
				notes.append("可破坏件跨度 %.1f m 超过 %.1f（整栋房子？）：%s" % [
					span, spec.max_destructible_span as float, mid])
			if thick > (spec.max_destructible_thickness as float):
				yellow += 1
				notes.append("可破坏件厚 %.2f m 超过 %.2f（不像一炸就开）：%s" % [
					thick, spec.max_destructible_thickness as float, mid])
			var tool: String = d.get("breach_tool", "") as String
			if not tool.is_empty() and not (["explosive", "melee", "none"] as Array).has(tool):
				red += 1
				notes.append("未知破坏手段 %s：%s" % [tool, mid])
		elif t.begins_with("door") and not str(d.get("require_item_id", "")).is_empty():
			if _type_id_of(str(d.get("require_item_id", ""))) == "-1":
				red += 1
				notes.append("钥匙物品 id 在原作物品表里查不到：%s（%s）" % [
					d.get("require_item_id", ""), mid])
		if scope.size.x > 0.0:
			var px := Vector2(float(str(d.get("pos_x", "0"))), float(str(d.get("pos_z", "0"))))
			if not scope.has_point(px):
				yellow += 1
				notes.append("标记落在关卡矩形外：%s (%s)" % [mid, d.get("source_name", "")])
	for u in unknown_manual:
		red += 1
		notes.append("人工标记指向不存在的实例：%s" % u)
	if not entries.is_empty():
		var ratio := float(debts) / float(entries.size())
		if ratio > (spec.max_debt_ratio as float):
			red += 1
			notes.append("欠债占比 %.2f 超过 %.2f" % [ratio, spec.max_debt_ratio as float])
	return {"red": red, "yellow": yellow, "debts": debts, "gates": gates, "notes": notes}

# ---------- 读 / 写 ----------

func _read_instances(cfg: LevelConfig) -> Array:
	var p := "%s/instances.csv" % cfg.reports_dir
	if not FileAccess.file_exists(p):
		return []
	var f := FileAccess.open(p, FileAccess.READ)
	var head := f.get_csv_line()
	var out: Array = []
	while not f.eof_reached():
		var row := f.get_csv_line()
		if row.size() < head.size():
			continue
		var d := {}
		for i in head.size():
			d[head[i] as String] = row[i] as String
		out.append(d)
	f.close()
	return out

func _read_manual(cfg: LevelConfig) -> Array:
	var p := cfg.markers_manual_path()
	if not FileAccess.file_exists(p):
		return []
	var txt := FileAccess.get_file_as_string(p)
	var v: Variant = JSON.parse_string(txt)
	if v == null or not (v is Dictionary):
		push_warning("[markers] 人工标记解析失败：%s" % p)
		return []
	var e: Variant = (v as Dictionary).get("entries", [])
	return e as Array if e is Array else []

func _manual_for(manual: Array, name: String, tile: String) -> Dictionary:
	for m in manual:
		var d := m as Dictionary
		if str(d.get("source_name", "")) != name:
			continue
		if d.has("tile") and str(d["tile"]) != tile:
			continue
		return d
	return {}

func _manual_key(m: Dictionary) -> String:
	return "%s|%s" % [m.get("source_name", ""), m.get("tile", "0")]

func _load_items() -> Dictionary:
	if not _items.is_empty():
		return _items
	if not FileAccess.file_exists(ITEMS_JSON):
		push_warning("[markers] 原作物品表不在：%s" % ITEMS_JSON)
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(ITEMS_JSON))
	if not (v is Array):
		return {}
	for it in (v as Array):
		var d := it as Dictionary
		var our: String = str(d.get("our_id", ""))
		if our.is_empty():
			continue
		_items[our] = {
			"type_id": "%d" % int(float(str(d.get("type_id", -1)))),
			"dir": str(d.get("dir", "")),
			"tags": _tags_text(d.get("tags", [])),
		}
	return _items

func _tags_text(v: Variant) -> String:
	if v is Array:
		return ",".join(v as Array)
	return str(v)

func _tags_of(our_id: String) -> String:
	if not _items.has(our_id):
		return ""
	return (_items[our_id] as Dictionary).get("tags", "") as String

func _type_id_of(our_id: String) -> String:
	if our_id.is_empty():
		return ""
	if not _items.has(our_id):
		return "-1"
	return (_items[our_id] as Dictionary).get("type_id", "-1") as String
## 凭证等级：从 our_id 里取最后一段数字（key_card_j_lab_lv3 → 3），取不到就 1

func _credential_level(our_id: String) -> String:
	var re := RegEx.create_from_string("(\\d+)$")
	var m := re.search(our_id)
	if m != null:
		return m.get_string(1)
	return "1"

func _write_csv(cfg: LevelConfig, entries: Array) -> void:
	cfg.ensure_report_dir()
	var lines: Array[String] = []
	lines.append(",".join(LevelMarkerLib.FIELDS))
	for e in entries:
		var d := e as Dictionary
		var cells: Array[String] = []
		for f in LevelMarkerLib.FIELDS:
			cells.append(_esc(str(d.get(f, ""))))
		lines.append(",".join(cells))
	_write("%s/markers.csv" % cfg.reports_dir, lines)

func _save_lib(cfg: LevelConfig, entries: Array, spec) -> void:
	var lib: Resource = LevelMarkerLib.defaults()
	lib.id = cfg.id
	lib.entries = entries
	lib.generated_at = Time.get_datetime_string_from_system()
	lib.spec_summary = spec.summary()
	lib.resource_name = "%s_markers" % cfg.id
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(cfg.markers_out.get_base_dir()))
	var err := ResourceSaver.save(lib, cfg.markers_out)
	if err != OK:
		push_warning("[markers] 写 %s 失败(err=%d)" % [cfg.markers_out, err])

func _write(path: String, lines: Array[String]) -> void:
	var abs := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	var f := FileAccess.open(abs, FileAccess.WRITE)
	if f == null:
		push_warning("[markers] 写不了：%s" % abs)
		return
	for l in lines:
		f.store_line(l)
	f.close()

func _esc(s: String) -> String:
	if s.contains(",") or s.contains("\"") or s.contains("\n"):
		return "\"%s\"" % s.replace("\"", "\"\"")
	return s

func _f(d: Dictionary, k: String) -> float:
	return float(str(d.get(k, "0")))

func _num(v: Variant) -> String:
	if v is float:
		var f := v as float
		if is_equal_approx(f, roundf(f)):
			return "%d" % int(f)
		return "%.2f" % f
	return str(v)

func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)

func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback