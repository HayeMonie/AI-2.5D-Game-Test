extends SceneTree
## 地形坑洞体检：找出"掉进去走不出来"的封闭洼地。
##
## 判定用的不是水文洼地，而是角色的真实能力（player.gd 的 STEP_HEIGHT = 0.7）：
## 把格子当成图，边 c->n 可走 当且仅当 h[n] <= h[c] + STEP（往上不超过上台高度，
## 往下随便跳）。从地形边界反向 BFS，凡是走不到边界的格子就是陷阱洼地。
## BFS 而不是洼地填充，是为了让"判定"和"修补"用两套独立算法——修补错了体检能查出来。
##
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/terrain_pit_audit.gd -- --level level10
##
## 不给 --level（或给 world）：体检拼图世界地形，报告 res://_pit_audit.txt
## --level <id>：体检单图自己那份高度场（LevelConfig.terrain_height_out），
##               报告进 res://tools/_out/level/<id>/terrain_pit.txt
## --all：体检注册表里所有配置（没有高度场产物的跳过），最后再体检世界那份。
##        CI（tools/ci/run_ci.py 的 map0_terrain 门禁）用这条。
## 退出码：0 = 覆盖率 100% 且无封闭洼地；1 = 有洞或有坑；2 = 配置/资源缺失。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
var HEIGHT_RES := "res://games/duckov/data/terrain_height_world.res"
var OUT_TXT := "res://_pit_audit.txt"
## 拼图世界那份：不在 LevelConfig 的规范路径上，--all 时单独查这一份
const WORLD_HEIGHT := "res://games/duckov/data/terrain_height_world.res"
## 角色能迈上去的高度（player.gd STEP_HEIGHT）
const STEP := 0.7
## M-06：--level <id> 时按单图体检
var _level_id := "world"
var _cfg = null
## 门禁结论：有没填到的格子 / 有封闭洼地就置 false
var _ok := true
## M-05：CI 一次跑完所有图
var _all := false


func _init() -> void:
	_all = _has("--all")
	_level_id = _arg("--level", "world")
	if _all or _level_id == "world":
		return
	_cfg = LevelRegistry.load_config(_level_id)
	if _cfg == null:
		push_error("[pit] 配置不存在：" + _level_id)
		quit(2)
		return
	HEIGHT_RES = _cfg.terrain_height_out
	OUT_TXT = _cfg.report_path("terrain_pit.txt")
	_cfg.ensure_report_dir()


func _has(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


## 命令行取一个 --flag 值
func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	if _all:
		_run_all()
		return
	if not _run_one():
		quit(1)
		return
	quit(0)


## M-05 / CI：一张一张跑，最后汇总。缺产物的图跳过而不是判红——
## 没烘过地形不是地形的锅。
func _run_all() -> void:
	var total := 0
	var passed := 0
	var failed := 0
	var skipped: Array[String] = []
	for id in LevelRegistry.ids():
		var one := _prepare(id as String)
		if one == "":
			total += 1
			if _run_one():
				passed += 1
			else:
				failed += 1
		else:
			skipped.append("%s(%s)" % [id, one])
	# 拼图世界那份不在注册表路径里（data/terrain_height_world.res），单独查
	if FileAccess.file_exists(WORLD_HEIGHT):
		HEIGHT_RES = WORLD_HEIGHT
		OUT_TXT = "res://_pit_audit.txt"
		_level_id = "world"
		_ok = true
		total += 1
		if _run_one():
			passed += 1
		else:
			failed += 1
	else:
		skipped.append("world(无高度场)")
	print("[pit] 图=%d 通过=%d 失败=%d 跳过=[%s]" % [
		total, passed, failed, ", ".join(skipped)])
	quit(1 if failed > 0 else 0)


## 把一份配置接到本轮体检上。返回 "" = 就绪；否则返回跳过原因。
func _prepare(id: String) -> String:
	if id == "world":
		return "走世界专用路径"
	var cfg := LevelRegistry.load_config(id)
	if cfg == null:
		return "配置不存在"
	if not FileAccess.file_exists(cfg.terrain_height_out):
		return "无高度场"
	_cfg = cfg
	_level_id = id
	HEIGHT_RES = cfg.terrain_height_out
	OUT_TXT = cfg.report_path("terrain_pit.txt")
	cfg.ensure_report_dir()
	_ok = true
	return ""


## 体检当前 HEIGHT_RES 一份高度场。返回是否通过。
func _run_one() -> bool:
	var data = load(HEIGHT_RES)
	if data == null:
		print("[pit] 读不到 %s" % HEIGHT_RES)
		return false
	var nx: int = data.width
	var nz: int = data.depth
	var h: PackedFloat32Array = data.heights
	var cell: float = data.cell_size
	var rect: Rect2 = data.world_rect
	print("[pit] 高度场 %dx%d 格距 %.1f 覆盖 %s (%s)" % [nx, nz, cell, str(rect), _level_id])
	_check_coverage(nx, nz, h, cell, rect)
	_audit(nx, nz, h, cell, rect)
	return _ok


## M-06 验收一：覆盖率 100% —— 高度场里不能有没填到的（NAN）格子。
## 烘焙自己打印的那句"覆盖率"是烘焙内部的口径，这里从产物重新数一遍，
## 免得"烘焙说满了、存盘时丢了"这种情况查不出来。
func _check_coverage(nx: int, nz: int, h: PackedFloat32Array, cell: float, rect: Rect2) -> void:
	var n: int = nx * nz
	var bad := 0
	for k in range(n):
		if not is_finite(h[k]):
			bad += 1
	print("[pit] 覆盖率 %d/%d (%.3f%%) 空洞 %d 格 (%.0f m2)" % [
		n - bad, n, 100.0 * float(n - bad) / float(n), bad, float(bad) * cell * cell])
	if bad > 0:
		_ok = false
		print("[pit] 覆盖率不达标：%d 格没填到，覆盖 %s" % [bad, str(rect)])


func _audit(nx: int, nz: int, h: PackedFloat32Array, cell: float, rect: Rect2) -> void:
	var n: int = nx * nz
	var esc := PackedByteArray()
	esc.resize(n)
	esc.fill(0)
	var queue := PackedInt32Array()
	for i in range(nx):
		for j in [0, nz - 1]:
			var k: int = i + j * nx
			if esc[k] == 0:
				esc[k] = 1
				queue.append(k)
	for j in range(nz):
		for i in [0, nx - 1]:
			var k2: int = i + j * nx
			if esc[k2] == 0:
				esc[k2] = 1
				queue.append(k2)
	var head := 0
	while head < queue.size():
		var k3: int = queue[head]
		head += 1
		var ci: int = k3 % nx
		var cj: int = k3 / nx
		var hc: float = h[k3]
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ai: int = ci + d.x
			var aj: int = cj + d.y
			if ai < 0 or aj < 0 or ai >= nx or aj >= nz:
				continue
			var ak: int = ai + aj * nx
			if esc[ak] == 1:
				continue
			# 反边：ak 能走到 k3 吗？只要 k3 不比 ak 高过 STEP 就行
			if h[ak] >= hc - STEP:
				esc[ak] = 1
				queue.append(ak)
	var trapped := 0
	for k4 in range(n):
		if esc[k4] == 0:
			trapped += 1
	print("[pit] 走不到边界的格子 %d / %d (%.3f%%) = %.0f m2" % [
		trapped, n, 100.0 * float(trapped) / float(n), float(trapped) * cell * cell])
	if trapped == 0:
		_write(["[pit] 没有封闭洼地：任意一点都能靠迈步走到地形边界"])
		return
	_ok = false

	# ---- 连通分量：一个分量 = 一个坑 ----
	var seen := PackedByteArray()
	seen.resize(n)
	seen.fill(0)
	var basins: Array[Dictionary] = []
	for start in range(n):
		if esc[start] == 1 or seen[start] == 1:
			continue
		var stack := PackedInt32Array([start])
		seen[start] = 1
		var cells := PackedInt32Array()
		var lo := 1e9
		var hi := -1e9
		var rim := 1e9
		var sx := 0.0
		var sz := 0.0
		var xmin := 1e9
		var xmax := -1e9
		var zmin := 1e9
		var zmax := -1e9
		while stack.size() > 0:
			var k5: int = stack[stack.size() - 1]
			stack.remove_at(stack.size() - 1)
			cells.append(k5)
			var hv: float = h[k5]
			lo = minf(lo, hv)
			hi = maxf(hi, hv)
			var ci2: int = k5 % nx
			var cj2: int = k5 / nx
			var wx: float = rect.position.x + float(ci2) * cell
			var wz: float = rect.position.y + float(cj2) * cell
			sx += wx
			sz += wz
			xmin = minf(xmin, wx)
			xmax = maxf(xmax, wx)
			zmin = minf(zmin, wz)
			zmax = maxf(zmax, wz)
			for d2 in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var bi: int = ci2 + d2.x
				var bj: int = cj2 + d2.y
				if bi < 0 or bj < 0 or bi >= nx or bj >= nz:
					continue
				var bk: int = bi + bj * nx
				if esc[bk] == 0:
					if seen[bk] == 0:
						seen[bk] = 1
						stack.append(bk)
				else:
					# 坑沿：相邻的可走格子，最低的那个就是爬出去要够到的高度
					rim = minf(rim, h[bk])
		basins.append({
			"n": cells.size(),
			"lo": lo,
			"hi": hi,
			"rim": rim,
			"cx": sx / float(cells.size()),
			"cz": sz / float(cells.size()),
			"xmin": xmin, "xmax": xmax, "zmin": zmin, "zmax": zmax,
		})
	basins.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["n"] > b["n"])

	var lines: Array[String] = []
	lines.append("[pit] 封闭洼地 %d 处，共 %d 格 (%.0f m2)" % [
		basins.size(), trapped, float(trapped) * cell * cell])
	lines.append("[pit] 面积 m2 | 格数 | 坑底 y | 坑沿 y | 深度 m | 中心 x,z | 包围盒 x,z")
	var deep := 0
	for b in basins:
		var depth: float = (b["rim"] as float) - (b["lo"] as float)
		if depth > 1.0:
			deep += 1
		lines.append("[pit] %8.0f | %6d | %7.2f | %7.2f | %6.2f | %.0f,%.0f | x(%.0f..%.0f) z(%.0f..%.0f)" % [
			float(b["n"]) * cell * cell, b["n"], b["lo"], b["rim"], depth,
			b["cx"], b["cz"], b["xmin"], b["xmax"], b["zmin"], b["zmax"]])
	lines.append("[pit] 深度 >1 m 的坑 %d 处" % deep)
	for line in lines:
		print(line)
	_write(lines)


func _write(lines: Array[String]) -> void:
	var f := FileAccess.open(OUT_TXT, FileAccess.WRITE)
	if f == null:
		return
	for line in lines:
		f.store_line(line)
	f.close()
	print("[pit] 报告写入 %s" % OUT_TXT)
