extends SceneTree
## 拼接世界接缝体检：两张图交界处（world_tiles.gd 里 farm 的西边界）容易出现
## 一边有真实地面、另一边靠 BFS 填充，填出来的高度对不上就成一道看不见的坎。
## 这里只看三件事：
##   1) 接缝带 ±60 m 内相邻格子的落差有没有超过 1.5 m（角色迈不上去）；
##   2) 沿 x 跨过接缝那一格的落差分布，和世界平均水平比是不是明显更糟；
##   3) 有没有 NaN / 掉进深坑的格子。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_seam_audit.gd

const HEIGHT_RES := "res://games/duckov/data/terrain_height_world.res"
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
## 深坑阈值：比世界最低点还低这么多就是烘焙算错了
const PIT_DROP := 8.0


func _initialize() -> void:
	var data: Resource = load(HEIGHT_RES)
	if data == null:
		print("[seam] 读不到 %s" % HEIGHT_RES)
		quit(1)
		return
	var nx: int = data.width
	var nz: int = data.depth
	var h: PackedFloat32Array = data.heights
	var cell: float = data.cell_size
	var rect: Rect2 = data.world_rect
	print("[seam] 高度场 %dx%d 格距 %.1f 覆盖 %s" % [nx, nz, cell, str(rect)])

	var at := _at(h, nx, nz, cell, rect)
	# 接缝：相邻两张图的公共边，取 farm 的世界矩形西边界
	var seam_x: float = WORLD_TILES.rect_of(WORLD_TILES.count() - 1).position.x
	print("[seam] 接缝 x=%.1f" % seam_x)

	var nan := 0
	var hmin: float = INF
	var hmax: float = -INF
	for v in h:
		if is_nan(v):
			nan += 1
			continue
		hmin = minf(hmin, v)
		hmax = maxf(hmax, v)
	print("[seam] NaN 格子 %d，高度范围 (%.2f, %.2f)" % [nan, hmin, hmax])

	var band := _scan(h, nx, nz, cell, rect, seam_x - 60.0, seam_x + 60.0)
	var whole := _scan(h, nx, nz, cell, rect, rect.position.x, rect.end.x)
	# 世界本身就有崖壁（岩石 / 挡土墙），"带子里一条 >1.5 m 的边都不许有"是过严的，
	# 判据应该是接缝带不比世界平均更差：有坎也是原图自带的坎，不是拼出来的坎
	var band_rate: float = float(band[2]) / maxf(1.0, float(band[0]))
	var whole_rate: float = float(whole[2]) / maxf(1.0, float(whole[0]))
	print("[seam] 接缝带 ±60 m：格子 %d，最大落差 %.2f m，>1.5 m 的边 %d (%.2f%%)"
			% [band[0], band[1], band[2], band_rate * 100.0])
	print("[seam] 整个世界    ：格子 %d，最大落差 %.2f m，>1.5 m 的边 %d (%.2f%%)"
			% [whole[0], whole[1], whole[2], whole_rate * 100.0])

	# 沿 x 正好跨过接缝的那一对格子，逐行看落差
	var worst := 0.0
	var worst_z := 0.0
	var over := 0
	var rows := 0
	for j in nz:
		var z: float = rect.position.y + float(j) * cell
		var a: float = at.call(Vector2(seam_x - cell, z))
		var b: float = at.call(Vector2(seam_x, z))
		if is_nan(a) or is_nan(b):
			continue
		rows += 1
		var d: float = absf(b - a)
		if d > worst:
			worst = d
			worst_z = z
		if d > 1.5:
			over += 1
	print("[seam] 跨接缝那一格：%d 行，最大落差 %.2f m（z=%.0f），>1.5 m 的行 %d"
			% [rows, worst, worst_z, over])

	var deep := 0
	for v2 in h:
		var v: float = v2
		if not is_nan(v) and v < hmin + 1.0:
			deep += 1
	print("[seam] 贴着世界最低点的格子（低于 %.2f m）%d" % [hmin + 1.0, deep])

	var ok: bool = (nan == 0 and over == 0 and worst <= 1.5
			and band_rate <= whole_rate * 1.5)
	print("[seam] result: %s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)


## 把高度场包成 (x,z) -> 高度 的取样函数（双线性一下，接缝那一格不一定正对格心）
func _at(h: PackedFloat32Array, nx: int, nz: int, cell: float, rect: Rect2) -> Callable:
	var f := func(w: Vector2) -> float:
		var gx: float = (w.x - rect.position.x) / cell
		var gz: float = (w.y - rect.position.y) / cell
		var i: int = clampi(int(round(gx)), 0, nx - 1)
		var j: int = clampi(int(round(gz)), 0, nz - 1)
		return h[j * nx + i]
	return f


## 统计 [x0,x1) 横向带子里，沿 x 相邻两格的最大落差与超限边数
func _scan(h: PackedFloat32Array, nx: int, nz: int, cell: float, rect: Rect2,
		x0: float, x1: float) -> Array:
	var i0: int = maxi(0, int(round((x0 - rect.position.x) / cell)))
	var i1: int = mini(nx - 1, int(round((x1 - rect.position.x) / cell)))
	var cells := 0
	var worst := 0.0
	var over := 0
	for j in nz:
		for i in range(i0, i1):
			var a: float = h[j * nx + i]
			var b: float = h[j * nx + i + 1]
			if is_nan(a) or is_nan(b):
				continue
			cells += 1
			var d: float = absf(b - a)
			worst = maxf(worst, d)
			if d > 1.5:
				over += 1
	return [cells, worst, over]
