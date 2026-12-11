extends SceneTree
## MAP.0 / M-15 —— 关卡尺度与一致性体检。
##
## 一张图能不能进量产，先看四件事对不对：单位（米，不是厘米）、朝向（Y-up）、
## 原点（不会离世界原点几千米）、命名（产物前缀 == 关卡 id）。这些都是"配置
## 错了要等烘焙跑完才发现"的东西，所以单独做一道快检，CI 每轮都跑。
##
## 判据全部来自 LevelConfig.audit_spec（阈值资源化，新图可以先宽松后收紧）：
##   up_axis_ratio     水平尺寸 / 竖直尺寸 的下限（不是 Y-up 就会很小）
##   origin_tolerance  包围盒中心离原点的允许距离（米）
##   max_height        竖直尺寸上限（超过基本是把厘米当米）
##
## 用法: godot --headless --path . --script res://games/duckov/tools/map0_consistency.gd
##       （--level <id> 只看一张；--strict 把警告也判红）
## 退出码：0 = 全过；1 = 有红灯；2 = 注册表读不出来。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
const LevelConfig := preload("res://games/duckov/scripts/level/level_config.gd")

const REPORT := "res://tools/_out/map0_consistency.md"

var _only := ""
var _strict := false
var _red := 0
var _warn := 0
var _rows: Array[String] = []
var _notes: Array[String] = []


func _init() -> void:
	_only = _arg("--level", "")
	_strict = OS.get_cmdline_user_args().has("--strict")


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	var cfgs := LevelRegistry.all()
	if cfgs.is_empty():
		print("[map0-consistency] 注册表里一份配置都没有：" + LevelRegistry.CONFIG_DIR)
		quit(2)
		return
	for c in cfgs:
		var cfg := c as LevelConfig
		if not _only.is_empty() and cfg.id != _only:
			continue
		_check(cfg)
	print("[map0-consistency] 图=%d 红=%d 警告=%d" % [_rows.size(), _red, _warn])
	for n in _notes:
		print("[map0-consistency] %s" % n)
	_write_report()
	quit(1 if _red > 0 else 0)


func _check(cfg: LevelConfig) -> void:
	var bad: Array[String] = []
	var warn: Array[String] = []
	for e in cfg.validate():
		bad.append("配置：" + (e as String))
	if not FileAccess.file_exists(cfg.source_scene):
		bad.append("源场景不在盘上：%s" % cfg.source_scene)

	var art: Dictionary = cfg.artifacts()
	var box := _robust_aabb(cfg)
	if box["empty"] as bool:
		# 没烘过：尺度无从谈起，只做命名 / 源场景检查
		warn.append("未烘焙（无 bake_manifest.json），跳过尺度检查")
	else:
		var ab: AABB = box["aabb"] as AABB
		if ab.size.x > 0.0 and ab.size.y > 0.0:
			var horiz := maxf(ab.size.x, ab.size.z)
			var ratio := horiz / ab.size.y
			if ratio < (cfg.audit_spec.up_axis_ratio as float):
				bad.append("不是 Y-up：水平/竖直 = %.2f < %.2f（单位或朝向错了）" % [
					ratio, cfg.audit_spec.up_axis_ratio as float])
			if ab.size.y > (cfg.audit_spec.max_height as float):
				bad.append("竖直尺寸 %.1f m 超过上限 %.1f（把厘米当米了？）" % [
					ab.size.y, cfg.audit_spec.max_height as float])
			var c := ab.get_center()
			var d := Vector2(c.x, c.z).length()
			if d > (cfg.audit_spec.origin_tolerance as float):
				bad.append("包围盒中心离原点 %.0f m > %.0f（原点没归零）" % [
					d, cfg.audit_spec.origin_tolerance as float])
		else:
			warn.append("作用域内没有实体实例，算不出包围盒")
		var out_n: int = box["outliers"] as int
		if out_n > 0:
			# 源场景里的远景装饰会飘到几百米高、几公里外（level34 的
			# RandomGeneratorMesh_* 就是）。尺度门禁不该被它们绑架，但数量
			# 要摆在报告里：涨了说明源场景变了，得重新看一眼。
			warn.append("%d / %d 个实例落在关卡矩形外（远景装饰），已排除在尺度判据外" % [
				out_n, box["total"] as int])
		if not (art["render"] as bool):
			bad.append("烘焙过但没有渲染层产物：%s" % cfg.render_out)
		if not (art["collision"] as bool):
			bad.append("烘焙过但没有碰撞层产物：%s" % cfg.collision_out)

	# 地形三件套（M-06）：缺了不判红，但要点名，免得"地形没烘"被当成过了。
	# 用 terrain_height() 而不是只看 terrain_height_out：拼图世界那份不在
	# 规范路径上，但地面确实在，不该报"没有高度场"。
	if cfg.terrain_height() != null:
		if FileAccess.file_exists(cfg.terrain_height_out):
			if not FileAccess.file_exists(cfg.terrain_mesh_out):
				warn.append("有高度场但没有地形网格：%s" % cfg.terrain_mesh_out)
			if not FileAccess.file_exists(cfg.terrain_mask_out):
				warn.append("有高度场但没有地表掩码：%s" % cfg.terrain_mask_out)
	else:
		warn.append("没有高度场（先跑 bake_terrain.gd -- --level %s）" % cfg.id)

	if _strict:
		for w in warn:
			bad.append("警告（--strict）：" + (w as String))
	_red += bad.size()
	_warn += warn.size()
	_rows.append("| %s | %s | %d | %s |" % [
		cfg.id, "红" if not bad.is_empty() else ("警告" if not warn.is_empty() else "过"),
		cfg.tile_count(), _join(bad, warn)])
	for b in bad:
		_notes.append("%s：%s" % [cfg.id, b])
	for w2 in warn:
		_notes.append("%s：（警告）%s" % [cfg.id, w2])


func _join(bad: Array, warn: Array) -> String:
	var out: Array[String] = []
	for b in bad:
		out.append("**" + (b as String) + "**")
	for w in warn:
		out.append(w as String)
	return "；".join(out) if not out.is_empty() else "—"


## 尺度判据用的包围盒：只收"关卡矩形内的实体实例"，与 level_audit.gd 的
## _check_scale 同一口径。读烘焙报告 instances.csv，不用 manifest 的原始
## level_aabb —— 后者把飘在关卡外的远景装饰也算进去，竖直能虚高到 500 m。
func _robust_aabb(cfg: LevelConfig) -> Dictionary:
	var path := "%s/instances.csv" % cfg.reports_dir
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"aabb": AABB(), "empty": true, "outliers": 0, "total": 0}
	var scope := cfg.effective_world_rect()
	var out := AABB()
	var first := true
	var outliers := 0
	var total := 0
	var head := f.get_line().split(",")
	var ix: Dictionary = {}
	for i in head.size():
		ix[(head[i] as String).strip_edges()] = i
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges().is_empty():
			continue
		var c := line.split(",")
		if c.size() < head.size():
			continue
		total += 1
		if _cell(c, ix, "solid") != "Y":
			continue
		var mn := Vector3(_num(c, ix, "min_x"), _num(c, ix, "min_y"), _num(c, ix, "min_z"))
		var mx := Vector3(_num(c, ix, "max_x"), _num(c, ix, "max_y"), _num(c, ix, "max_z"))
		var ab := AABB(mn, mx - mn)
		var ctr := ab.get_center()
		if scope.size.x > 0.0 and not scope.has_point(Vector2(ctr.x, ctr.z)):
			outliers += 1
			continue
		out = ab if first else out.merge(ab)
		first = false
	f.close()
	return {"aabb": out, "empty": first, "outliers": outliers, "total": total}


func _cell(c: Array, ix: Dictionary, key: String) -> String:
	if not ix.has(key):
		return ""
	return (c[ix[key] as int] as String).strip_edges()


func _num(c: Array, ix: Dictionary, key: String) -> float:
	return _cell(c, ix, key).to_float()


func _manifest(cfg: LevelConfig) -> Dictionary:
	var p := cfg.bake_manifest()
	if not FileAccess.file_exists(p):
		return {}
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return {}
	var txt := f.get_as_text()
	f.close()
	var d: Variant = JSON.parse_string(txt)
	return d if d is Dictionary else {}


## manifest 里存的是 min/max 两端，AABB 要 (position, size)
func _aabb_of(man: Dictionary) -> AABB:
	if not man.has("level_aabb"):
		return AABB()
	var d: Dictionary = man["level_aabb"]
	var mn: Array = d.get("min", []) as Array
	var mx: Array = d.get("max", []) as Array
	if mn.size() < 3 or mx.size() < 3:
		return AABB()
	var lo := Vector3(mn[0] as float, mn[1] as float, mn[2] as float)
	var hi := Vector3(mx[0] as float, mx[1] as float, mx[2] as float)
	return AABB(lo, hi - lo)


func _write_report() -> void:
	var abs := ProjectSettings.globalize_path(REPORT)
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	var lines: Array[String] = []
	lines.append("# MAP.0 关卡尺度与一致性体检（M-15）")
	lines.append("")
	lines.append("- 生成命令：`godot --headless --path . --script res://games/duckov/tools/map0_consistency.gd`")
	lines.append("- 判据：`LevelConfig.audit_spec`（up_axis_ratio / origin_tolerance / max_height）")
	lines.append("- 结果：红 %d，警告 %d" % [_red, _warn])
	lines.append("")
	lines.append("| 关卡 | 结论 | tile | 明细 |")
	lines.append("|---|---|---:|---|")
	lines.append_array(_rows)
	var f := FileAccess.open(REPORT, FileAccess.WRITE)
	if f == null:
		print("[map0-consistency] 报告写不进去：%s" % REPORT)
		return
	for line in lines:
		f.store_line(line)
	f.close()
	print("[map0-consistency] 报告写入 %s" % REPORT)
