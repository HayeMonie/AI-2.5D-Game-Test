extends SceneTree
## MAP.0 一次性诊断：地形高度场对不对得上实例。
## 用法：--level level10 [--step 40]

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")


func _init() -> void:
	var id := _arg("--level", "level10")
	var step := int(_arg("--step", "40"))
	var cfg: Resource = LevelRegistry.load_config(id)
	if cfg == null:
		print("[terrain-probe] 没有这张图：%s" % id)
		quit(2)
		return
	var th: Resource = cfg.terrain_height()
	var off: Vector2 = cfg.terrain_offset()
	var tr: Rect2 = cfg.terrain_rect()
	var wr: Rect2 = cfg.effective_world_rect()
	print("[terrain-probe] id=%s offset=%s" % [id, str(off)])
	print("[terrain-probe] 本图矩形 %s" % str(wr))
	print("[terrain-probe] 高度场 world_rect=%s 覆盖本图矩形=%s" % [
		str(th.get("world_rect") if th != null else "无"), str(tr)])
	if th == null or not th.has_method("height_at"):
		print("[terrain-probe] 高度场没有 height_at")
		quit(0)
		return
	# 实例里"地面类"的 y 中位，当作这张图真实的地面基准
	var dir: String = ProjectSettings.globalize_path(cfg.reports_dir)
	var ys := _floor_ys(dir)
	ys.sort()
	var base: float = ys[ys.size() / 2] as float
	print("[terrain-probe] 实例地面（floor/ground 名）顶 y 中位=%.3f（%d 个）" % [base, ys.size()])
	# 决定性的对拍：每张地板实例的中心，地形高度 - 地板顶面
	var diffs := _floor_gap(dir, th, off)
	diffs.sort()
	if not diffs.is_empty():
		var med: float = diffs[diffs.size() / 2] as float
		var q1: float = diffs[diffs.size() / 4] as float
		var q3: float = diffs[(diffs.size() * 3) / 4] as float
		print("[terrain-probe] 地形-地板顶：n=%d 中位%+.2f 四分位[%+.2f,%+.2f] 范围[%+.2f,%+.2f]" % [
			diffs.size(), med, q1, q3, diffs[0] as float, diffs[diffs.size() - 1] as float])
	# 粗网格：地形 - 实例基准
	var lo := 1e9
	var hi := -1e9
	var rows: Array[String] = []
	var z: float = wr.position.y
	while z < wr.position.y + wr.size.y:
		var line := ""
		var x: float = wr.position.x
		while x < wr.position.x + wr.size.x:
			var h: float = th.call("height_at", x + off.x, z + off.y) as float
			lo = minf(lo, h)
			hi = maxf(hi, h)
			var d := h - base
			line += "." if absf(d) < 0.75 else ("+" if d >= 0.75 else "-")
			x += step
		rows.append(line)
		z += step
	print("[terrain-probe] 地形高度 %.2f ~ %.2f；网格（行=z 从%.0f 步长%d，列=x 从%.0f）'.'=对得上基准 +/-=高/低于基准0.75m" % [
		lo, hi, wr.position.y, step, wr.position.x])
	for r in rows:
		print("    %s" % r)
	quit(0)


func _floor_ys(dir: String) -> Array[float]:
	var out: Array[float] = []
	var f := FileAccess.open("%s/instances.csv" % dir, FileAccess.READ)
	if f == null:
		return out
	var head: Array = (f.get_line() as String).split(",")
	while not f.eof_reached():
		var line := f.get_line() as String
		if line.is_empty():
			continue
		var vals := line.split(",")
		var row := {}
		for i in mini(vals.size(), head.size()):
			row[(head[i] as String).strip_edges()] = (vals[i] as String).strip_edges()
		var n := (row.get("name", "") as String).to_lower()
		if n.contains("floor") or n.contains("ground"):
			out.append((row.get("max_y", "0") as String).to_float())
	f.close()
	return out


## 每张地板实例中心处的 (地形高度 - 地板顶面)。两者对得上就该在 0 附近。
func _floor_gap(dir: String, th: Resource, off: Vector2) -> Array[float]:
	var out: Array[float] = []
	var f := FileAccess.open("%s/instances.csv" % dir, FileAccess.READ)
	if f == null:
		return out
	var head: Array = (f.get_line() as String).split(",")
	while not f.eof_reached():
		var line := f.get_line() as String
		if line.is_empty():
			continue
		var vals := line.split(",")
		var row := {}
		for i in mini(vals.size(), head.size()):
			row[(head[i] as String).strip_edges()] = (vals[i] as String).strip_edges()
		if (row.get("solid", "N") as String) != "Y":
			continue
		var n := (row.get("name", "") as String).to_lower()
		if not (n.contains("floor") or n.contains("ground")):
			continue
		var x0: float = (row.get("min_x", "0") as String).to_float()
		var x1: float = (row.get("max_x", "0") as String).to_float()
		var z0: float = (row.get("min_z", "0") as String).to_float()
		var z1: float = (row.get("max_z", "0") as String).to_float()
		var top: float = (row.get("max_y", "0") as String).to_float()
		if x1 - x0 > 30.0 or z1 - z0 > 30.0:
			continue
		out.append((th.call("height_at", (x0 + x1) * 0.5 + off.x,
			(z0 + z1) * 0.5 + off.y) as float) - top)
	f.close()
	return out


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
