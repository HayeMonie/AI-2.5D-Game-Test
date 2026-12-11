extends SceneTree
## MAP.0 一次性诊断：两份高度场逐格对拍（M-06 用）。
## 典型用法：单图自己烘的那份 vs 拼图世界在同一区域的那份，看差异有多大、
## 集中在哪儿（尤其是接缝附近）。
##   -- --a res://games/duckov/data/levels/level10_terrain_height.res \
##      --b res://games/duckov/data/terrain_height_world.res --off 1240,0
## --off 是 a 的局部坐标 → b 的世界坐标的 XZ 平移。

var _a := ""
var _b := ""
var _off := Vector2.ZERO


func _init() -> void:
	_a = _arg("--a", "")
	_b = _arg("--b", "")
	var o := _arg("--off", "0,0").split(",")
	if o.size() >= 2:
		_off = Vector2(float(o[0]), float(o[1]))


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


func _initialize() -> void:
	var A = load(_a)
	var B = load(_b)
	if A == null or B == null:
		print("[terr-ab] 读不到 %s / %s" % [_a, _b])
		quit(2)
		return
	var an: int = A.width
	var am: int = A.depth
	var ah: PackedFloat32Array = A.heights
	var ar: Rect2 = A.world_rect
	var ac: float = A.cell_size
	var bn: int = B.width
	var bm: int = B.depth
	var bh: PackedFloat32Array = B.heights
	var br: Rect2 = B.world_rect
	var bc: float = B.cell_size
	print("[terr-ab] a %dx%d 格距%.1f 覆盖%s" % [an, am, ac, str(ar)])
	print("[terr-ab] b %dx%d 格距%.1f 覆盖%s" % [bn, bm, bc, str(br)])
	print("[terr-ab] 平移 %s" % str(_off))

	var deltas := PackedFloat32Array()
	var missed := 0
	for j in range(am):
		for i in range(an):
			var wx: float = ar.position.x + float(i) * ac + _off.x
			var wz: float = ar.position.y + float(j) * ac + _off.y
			var bi: int = int(round((wx - br.position.x) / bc))
			var bj: int = int(round((wz - br.position.y) / bc))
			if bi < 0 or bj < 0 or bi >= bn or bj >= bm:
				missed += 1
				continue
			var ha: float = ah[i + j * an]
			var hb: float = bh[bi + bj * bn]
			if not is_finite(ha) or not is_finite(hb):
				missed += 1
				continue
			deltas.append(ha - hb)
	deltas.sort()
	var n := deltas.size()
	print("[terr-ab] 可比格子 %d / %d（b 覆盖不到 %d）" % [n, an * am, missed])
	if n == 0:
		quit(1)
		return
	var q := func(p: float) -> float: return deltas[clampi(int(p * float(n - 1)), 0, n - 1)]
	var absd := PackedFloat32Array(deltas)
	for k in range(n):
		absd[k] = absf(deltas[k])
	absd.sort()
	var qa := func(p: float) -> float: return absd[clampi(int(p * float(n - 1)), 0, n - 1)]
	print("[terr-ab] 差值 a-b 中位 %.3f  p05 %.3f  p95 %.3f  最小 %.3f  最大 %.3f" % [
		q.call(0.5), q.call(0.05), q.call(0.95), deltas[0], deltas[n - 1]])
	print("[terr-ab] |差| 中位 %.3f  p90 %.3f  p99 %.3f  >0.5m %d (%.2f%%)  >1.0m %d (%.2f%%)" % [
		qa.call(0.5), qa.call(0.9), qa.call(0.99),
		_count_above(absd, 0.5), 100.0 * float(_count_above(absd, 0.5)) / float(n),
		_count_above(absd, 1.0), 100.0 * float(_count_above(absd, 1.0)) / float(n)])

	# 粗网格热力图：看差异是不是集中在接缝那一带
	var BX := 16
	var BZ := 16
	var sums := PackedFloat32Array()
	var cnts := PackedInt32Array()
	sums.resize(BX * BZ)
	cnts.resize(BX * BZ)
	var ssums := PackedFloat32Array()
	ssums.resize(BX * BZ)
	for j in range(am):
		for i in range(an):
			var wx2: float = ar.position.x + float(i) * ac + _off.x
			var wz2: float = ar.position.y + float(j) * ac + _off.y
			var bi2: int = int(round((wx2 - br.position.x) / bc))
			var bj2: int = int(round((wz2 - br.position.y) / bc))
			if bi2 < 0 or bj2 < 0 or bi2 >= bn or bj2 >= bm:
				continue
			var ha2: float = ah[i + j * an]
			var hb2: float = bh[bi2 + bj2 * bn]
			if not is_finite(ha2) or not is_finite(hb2):
				continue
			var bx: int = clampi(int(float(i) * float(BX) / float(an)), 0, BX - 1)
			var bz: int = clampi(int(float(j) * float(BZ) / float(am)), 0, BZ - 1)
			sums[bx + bz * BX] += absf(ha2 - hb2)
			ssums[bx + bz * BX] += ha2 - hb2
			cnts[bx + bz * BX] += 1
	print("[terr-ab] |差| 中位热力图（行=z 从 %.0f 到 %.0f，列=x 从 %.0f 到 %.0f）" % [
		ar.position.y, ar.end.y, ar.position.x, ar.end.x])
	for bz2 in range(BZ):
		var row := ""
		for bx2 in range(BX):
			var c: int = cnts[bx2 + bz2 * BX]
			var v: float = sums[bx2 + bz2 * BX] / float(maxi(c, 1))
			row += " .:-=+*#%@"[clampi(int(v / 0.25), 0, 9)]
		print("[terr-ab] |%s|" % row)
	print("[terr-ab] 图例 ' '=0 '<0.25'=: ... '@'>=2.0m；每格代表 |差| 中位数")
	print("[terr-ab] 有符号中位差（+ = a 比 b 高，- = a 比 b 低）")
	for bz3 in range(BZ):
		var srow := ""
		for bx3 in range(BX):
			var c3: int = cnts[bx3 + bz3 * BX]
			var v3: float = ssums[bx3 + bz3 * BX] / float(maxi(c3, 1))
			if absf(v3) < 0.25:
				srow += " "
			elif v3 > 0.0:
				srow += "+-*#@"[clampi(int(v3 / 2.0), 0, 4)]
			else:
				srow += "-,;:."[clampi(int(-v3 / 2.0), 0, 4)]
		print("[terr-ab] |%s|" % srow)
	quit(0)


func _count_above(sorted_abs: PackedFloat32Array, thr: float) -> int:
	# 已升序，二分找第一个 > thr
	var lo := 0
	var hi := sorted_abs.size()
	while lo < hi:
		var mid: int = (lo + hi) / 2
		if sorted_abs[mid] <= thr:
			lo = mid + 1
		else:
			hi = mid
	return sorted_abs.size() - lo
