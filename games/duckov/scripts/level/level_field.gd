extends RefCounted
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_field.gd"
## MAP.0 / M-05 + M-09 —— 从"实例 AABB 列表"压出来的站立高度场。
##
## 烘焙（level_bake.gd 挑出生点）和审计（level_audit.gd 查悬空 / 可达性）都用
## 同一套算法，两边才不会各算一套、结论互相打架。输入只有实例的 AABB，不依赖
## 物理世界，所以 headless 下也能跑，也不必重新实例化几万节点的源场景。
##
## 高度场的语义（这两条是后面所有判定的地基）：
##   ground[c] = 覆盖该格的候选落脚面里，最低的那个"头顶还站得直"的面。
##   ceil[c]   = 那个面之上最低的遮挡底面（没有就是露天）。
##
## 候选落脚面 = 地形高度 + 每个实体实例的顶面；候选遮挡底面 = 每个实例底面。
## 从低到高逐个试，第一个"上方 clearance 米内没有遮挡"的就是地面。
##   - 取"最低顶面"会把人放到路面底下：Test_SideRoadMoulder02 这类 37x234 m、
##     只有 4 cm 厚的路面件，AABB 底面比地形高 1.9 m，整片地被判成头顶压着
##     东西，一次吃掉 877 格（level34 最大的一块走不到区）。
##   - 取"最高顶面"会把出生点放到屋顶（level10 早期探测出过 y=14.6）。
## 逐面试过去两个坑都躲掉：路面选路面上，房间选地板上。
##
## 这是 AABB 近似的高度场，不是射线测量结果：悬挑 / 镂空结构会被算成实心，
## 比 cell 薄的墙在 4 m 格上也拦不住 BFS（要抓薄墙用 tools/_walkmap.gd 的
## 胶囊射线，或者把 reach_step 调小）。

## 单个实例压进格子的上限：超过就按步长抽稀，覆盖整块而不是只压前几千格。
## 不抽稀的话大地形只会在 x 方向压出一条带子，出生点搜索范围被悄悄吃掉。
const STAMP_BUDGET := 262144

## 一轮地形压格子的上限，超过就抽稀。地形是连续面，抽稀只影响出生点/可达性
## 的采样密度，不影响结论；不设上限的话 2220x1210 m 的地形按 1 m 格能压出
## 两百多万格，光建字典就要十几秒。
const TERRAIN_BUDGET := 1048576

## 每格最多记几个"最低的候选面"。
const SURFACE_CAP := 8

## 遮挡底面要比落脚面高过这个数才算"头顶"：地板自己的底面比顶面低，不排除
## 它的话每块地面都会被自己压住。
const OVERHEAD_EPS := 0.05


## 实例列表：每项至少要有 "ab"（AABB）。solid_only=true 时只收 "solid" 为真者。
##
## terrain / terrain_off / terrain_r 是可选项：地面本来不在碰撞产物里，运行时由
## terrain.tscn 铺（世界坐标）。不传就退回"只有实例"的旧行为，传了才把地形压进
## ground 层 —— 否则露天区域一格地面都没有，可达性 0/0、出生点只能落在屋顶。
## terrain_off 是"本图局部 → 高度场坐标系"的 XZ 平移（LevelConfig.terrain_offset()），
## terrain_r 是高度场覆盖到本图局部坐标的矩形，clip 是只压这么多（一般传关卡矩形）。
## 实际格距：跨度过小的图若沿用 reach_step 这个绝对格距，整段楼梯会被压进一格，
## 起点落差就顶穿 reach_step_height，于是露台 / 二层被误判不可达。所以按图幅
## 自适应——保证至少横跨 min_across 格，同时不超过 reach_step 这个上限。
static func cell_for(extent: float, step: float, min_across: int) -> float:
	var s := maxf(0.25, step)
	if extent <= 0.0:
		return s
	# 老 .tres 里没有这个字段（取到 null → 0），回落到 16
	var across := maxi(4, min_across) if min_across > 0 else 16
	return clampf(extent / float(across), 0.25, s)


static func build(insts: Array, cell: float, solid_only := true,
		terrain: Resource = null, terrain_off := Vector2.ZERO,
		terrain_r := Rect2(), clip := Rect2(), carves: Array = [],
		clearance := 2.2) -> Dictionary:
	var c := maxf(0.25, cell)
	# tops / bots 都是"格 -> 升序数组"：一个是候选落脚面，一个是候选遮挡底面。
	# 先全压进去，最后 _resolve 再决定每格到底站哪一层。
	var tops: Dictionary = {}
	var bots: Dictionary = {}
	var solids: Array[Dictionary] = []
	# 地形先压：它是"露天那一层"，实例再压上去。
	_stamp_terrain(tops, terrain, terrain_off, _clip_rect(terrain_r, clip), c)
	for d in insts:
		var e := d as Dictionary
		if solid_only and not (e.get("solid", true) as bool):
			continue
		var ab := e.get("ab", AABB()) as AABB
		if ab.size == Vector3.ZERO:
			continue
		solids.append(e)
		# 每个实例往格子里压两张候选：顶面可以站，底面可能压头
		_stamp_box(tops, bots, ab, c)
	# 门洞：碰撞层已经挖穿了，洞里的遮挡底要删掉，不然门楣会把门口卡死
	_carve_prisms(bots, carves, c)
	var ground: Dictionary = {}
	var ceil_y: Dictionary = {}
	_resolve(tops, bots, ground, ceil_y, clearance)
	return {"ground": ground, "ceil": ceil_y, "cell": c, "cells": ground.size(),
		"candidates": tops.size(),
		"blocked_by_ceil": tops.size() - ground.size(),
		"terrain": terrain != null,
		"carves": carves.size(),
		"solid_instances": solids.size()}


## 门洞 prism：碰撞层把 (lo, hi] 这一段挖空了，落在这段里的遮挡底面就不再是
## 头顶。不删的话门楣底（正好等于洞口顶）会把门口判成"净空不够"，门永远过不去。
static func _carve_prisms(bots: Dictionary, carves: Array, cell: float) -> void:
	for cb in carves:
		var box := cb as AABB
		if box.size.x <= 0.0 or box.size.z <= 0.0:
			continue
		var lo := box.position.y
		var hi := box.end.y
		var x0 := int(floor(box.position.x / cell))
		var x1 := int(floor(box.end.x / cell))
		var z0 := int(floor(box.position.z / cell))
		var z1 := int(floor(box.end.z / cell))
		for x in range(x0, x1 + 1):
			for z in range(z0, z1 + 1):
				var k := Vector2i(x, z)
				if not bots.has(k):
					continue
				var kept: Array = []
				for o in (bots[k] as Array):
					var oy := o as float
					if oy > lo and oy <= hi:
						continue
					kept.append(oy)
				if kept.is_empty():
					bots.erase(k)
				else:
					bots[k] = kept


## 高度场矩形 ∩ 关卡矩形。两个都空就返回空（=不压地形）。
static func _clip_rect(r: Rect2, clip: Rect2) -> Rect2:
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return Rect2()
	if clip.size.x <= 0.0 or clip.size.y <= 0.0:
		return r
	return r.intersection(clip)


## 把高度场按 cell 采样压进候选落脚面。高度场是连续的，逐格查 height_at 即可，
## 不用像实例那样按 AABB 摊开。
static func _stamp_terrain(tops: Dictionary, th: Resource, off: Vector2,
		r: Rect2, cell: float) -> void:
	if th == null or r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	if not th.has_method("height_at"):
		return
	var x0 := int(floor(r.position.x / cell))
	var x1 := int(floor(r.end.x / cell))
	var z0 := int(floor(r.position.y / cell))
	var z1 := int(floor(r.end.y / cell))
	var w := x1 - x0 + 1
	var h := z1 - z0 + 1
	var step := 1
	if w > 1 and h > 1 and w * h > TERRAIN_BUDGET:
		step = int(ceil(sqrt(float(w * h) / float(TERRAIN_BUDGET))))
	for x in range(x0, x1 + 1, step):
		var wx: float = (x as float) * cell + off.x
		for z in range(z0, z1 + 1, step):
			var k := Vector2i(x, z)
			var hgt: float = th.call("height_at", wx, (z as float) * cell + off.y) as float
			_push_min(tops, k, hgt)


## 压一个实例：顶面进候选落脚面，底面进候选遮挡面。
static func _stamp_box(tops: Dictionary, bots: Dictionary, ab: AABB, cell: float) -> void:
	var bot := ab.position.y
	var top := ab.end.y
	var x0 := int(floor(ab.position.x / cell))
	var x1 := int(floor(ab.end.x / cell))
	var z0 := int(floor(ab.position.z / cell))
	var z1 := int(floor(ab.end.z / cell))
	var w := x1 - x0 + 1
	var h := z1 - z0 + 1
	var step := 1
	if w > 1 and h > 1 and w * h > STAMP_BUDGET:
		step = int(ceil(sqrt(float(w * h) / float(STAMP_BUDGET))))
	for x in range(x0, x1 + 1, step):
		for z in range(z0, z1 + 1, step):
			var k := Vector2i(x, z)
			_push_min(tops, k, top)
			# -3000 是"压根没有底"的哨兵（悬空件只有顶面有意义）
			if bot > -3000.0:
				_push_min(bots, k, bot)


## 往"格 -> 升序数组"里插一个值，只保留最低的 SURFACE_CAP 个：露天地形加几层
## 楼板 / 路面就够定"站哪"了，再高的屋顶留着只是让大图多建几万个数组。
static func _push_min(field: Dictionary, k: Vector2i, v: float) -> void:
	var got: Variant = field.get(k, null)
	if got == null:
		field[k] = [v]
		return
	var a := got as Array
	var i := 0
	while i < a.size():
		var cur: float = a[i] as float
		if absf(cur - v) < 0.01:
			return
		if cur > v:
			break
		i += 1
	a.insert(i, v)
	if a.size() > SURFACE_CAP:
		a.resize(SURFACE_CAP)


## 逐格定"站哪一层"：候选面从低到高试，第一个头顶 clearance 米内没有遮挡的
## 就是地面，那个遮挡的底面就是天花板（一个遮挡都没有 = 露天）。
## 全部试不出来 = 这格每一层都被压着（屋顶下的夹层之类），不写进 ground，
## 可达性和出生点都当它站不住。
static func _resolve(tops: Dictionary, bots: Dictionary, ground: Dictionary,
		ceil_y: Dictionary, clearance: float) -> void:
	for k in tops.keys():
		var faces := tops[k] as Array
		var occl: Array = (bots.get(k, []) as Array) if bots.has(k) else []
		for f in faces:
			var sf := f as float
			var head := sf + 1000.0
			for o in occl:
				var oy := o as float
				# 和自己同一层的底面（地板底面 / 路面底面）不算头顶
				if oy <= sf + OVERHEAD_EPS:
					continue
				head = oy
				break
			if head - sf >= clearance:
				ground[k] = sf
				ceil_y[k] = head
				break


# ---------- 出生点 ----------

## 在高度场里挑出生点。分三档放宽，返回里带着用的是哪一档：
##   flat_clear —— 四邻同高 + 头顶有净空（最理想）
##   clear      —— 只要头顶有净空（坡地 / 崎岖地形）
##   nearest    —— 只要有地面，取离 center 最近的（兜底，报告里要看得见）
##   none       —— 一张地面都没有（配置缺 / 场景没烘出来）
static func pick_spawn(field: Dictionary, spec: Resource, center: Vector2,
		scan_budget := 400000) -> Dictionary:
	var ground: Dictionary = field.get("ground", {}) as Dictionary
	var ceil_y: Dictionary = field.get("ceil", {}) as Dictionary
	var cell: float = field.get("cell", 1.0) as float
	var clearance: float = spec.get("clearance") as float
	var max_slope: float = spec.get("max_slope") as float
	var out := {"pos": Vector3.ZERO, "tier": "none", "checked": 0, "cells": ground.size()}
	var best := [INF, INF, INF]
	var best_pos := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	var checked := 0
	for key in ground.keys():
		checked += 1
		if checked > scan_budget:
			break
		var c := key as Vector2i
		var y: float = ground[key] as float
		var p := Vector3((c.x as float) * cell, y, (c.y as float) * cell)
		var d := Vector2(p.x, p.z).distance_to(center)
		if d >= best[2]:
			continue
		best[2] = d
		best_pos[2] = Vector3(p.x, y + 0.05, p.z)
		var head: float = ceil_y.get(key, y + 1000.0) as float
		if head - y < clearance:
			continue
		if d < best[1]:
			best[1] = d
			best_pos[1] = Vector3(p.x, y + 0.05, p.z)
		if not _flat(ground, c, y, max_slope):
			continue
		if d < best[0]:
			best[0] = d
			best_pos[0] = Vector3(p.x, y + 0.05, p.z)
	out["checked"] = checked
	for i in [0, 1, 2]:
		if best[i] < INF:
			out["pos"] = best_pos[i]
			out["tier"] = ["flat_clear", "clear", "nearest"][i] as String
			break
	return out


## 四邻都得有地面且高差在容差内
static func _flat(ground: Dictionary, c: Vector2i, y: float, tol: float) -> bool:
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var k: Vector2i = c + (d as Vector2i)
		if not ground.has(k):
			return false
		if absf((ground[k] as float) - y) > tol:
			return false
	return true


# ---------- 可达性（M-09） ----------

## 从出生点 BFS：能站（有地面 + 头顶净空）的格子里，有多少走得到。
##
## 相邻格之间高差超过 step_h 就当爬不上去（往下不限制：走下去 / 跳下去都算通）。
## 走不到的格子再各自泛洪成"孤立块"：一张图被沟或墙切成两半是关卡的锅，
## 台地顶 / 屋顶这种迈不上去的小平台不是。
##
## 每块再按"有没有比自己低的可走邻格"分两类：raised 抬升平台（能跳下来，只是
## 爬不上去，合法设计）、sealed 围死（四周更高或站不住，进不去也出不来，才是
## 关卡的锅）。判红只看 sealed*：sealed_ratio 与 sealed_largest_ratio。
## island_* 是不分类的总数，只用于报告；raised_* 供改图的人参考。
static func reach(field: Dictionary, spawn: Vector3, clearance: float, step_h: float,
		max_cells: int) -> Dictionary:
	var ground: Dictionary = field.get("ground", {}) as Dictionary
	var ceil_y: Dictionary = field.get("ceil", {}) as Dictionary
	var cell: float = field.get("cell", 1.0) as float
	var walkable: Dictionary = {}
	var total := 0
	# 站不住的原因要能查：头顶被压住 vs 压根没头顶，改配置时才知道动哪一边
	var blocked_by_ceil := 0
	for key in ground.keys():
		var y: float = ground[key] as float
		var head: float = ceil_y.get(key, y + 1000.0) as float
		if head - y >= clearance:
			walkable[key] = true
			total += 1
		else:
			blocked_by_ceil += 1
	var start := Vector2i(int(floor(spawn.x / cell)), int(floor(spawn.z / cell)))
	if not walkable.has(start):
		# 出生点自己站在不可站的格子上（比如压在屋檐下），就近找一个
		start = _nearest(walkable, start)
	var seen: Dictionary = {}
	var reached := 0
	var truncated := false
	if walkable.has(start):
		reached = _flood(ground, walkable, start, step_h, seen, max_cells, {})
		truncated = reached >= max_cells
	# 剩下的可走格各自成团。seen 是共用的一张表，泛洪时顺手写进去，
	# 后面的块就不会把前面走过的格子再数一遍。
	var island_count := 0
	# 最大的那一块（不论抬升还是围死）只用来出报告样例，不参与判红
	var island_largest := 0
	var island_biggest_seed := Vector2i.ZERO
	var island_box := {"min_x": 0, "max_x": 0, "min_z": 0, "max_z": 0}
	var sealed_largest := 0
	var sealed_biggest_seed := Vector2i.ZERO
	var sealed_box: Dictionary = {}
	var raised_largest := 0
	# 走不到的块分两类，判红只判"围死"：
	#   raised 抬升平台 —— 有比它低的邻居，能跳下来，只是爬不上去（屋顶 / 台地）
	#   sealed 围死     —— 四周要么更高要么站不住，进去出不来 / 根本进不去
	var raised_cells := 0
	var raised_blocks := 0
	var sealed_cells := 0
	var sealed_blocks := 0
	# 每块记一份"多大 / 从哪格起"，报告里按从大到小列，改图的人能直接跳过去看
	var island_list: Array[Dictionary] = []
	for key in walkable.keys():
		var c := key as Vector2i
		if _has(seen, c):
			continue
		var box: Dictionary = {}
		var n := _flood(ground, walkable, c, step_h, seen, max_cells, box)
		island_count += 1
		island_list.append({"cells": n, "seed": [c.x, c.y], "rect": _cells_to_rect(box, cell)})
		if box.get("drop", false) as bool:
			raised_cells += n
			raised_blocks += 1
			if n > raised_largest:
				raised_largest = n
		else:
			sealed_cells += n
			sealed_blocks += 1
			if n > sealed_largest:
				sealed_largest = n
				sealed_biggest_seed = c
				sealed_box = box
		if n > island_largest:
			island_largest = n
			island_biggest_seed = c
			island_box = box
	var orphans: Array[String] = []
	var orphan_detail: Array[Dictionary] = []
	if reached < total:
		island_list.sort_custom(func(a, b): return (a["cells"] as int) > (b["cells"] as int))
		for k in mini(island_list.size(), 20):
			var it := island_list[k] as Dictionary
			orphans.append("(%d,%d)x%d" % [it["seed"][0], it["seed"][1], it["cells"]])
		# 样例优先取最大的"围死"块 —— 那才是要改图的地方；一张图一块围死都没有
		# 时（全是屋顶台地），才退回看最大的那一块。
		if sealed_largest > 0:
			orphan_detail.append(_orphan_info(sealed_biggest_seed, ground, ceil_y,
				walkable, step_h))
		elif island_largest > 0:
			orphan_detail.append(_orphan_info(island_biggest_seed, ground, ceil_y,
				walkable, step_h))
	return {"walkable": total, "reached": reached, "blocked_by_ceil": blocked_by_ceil,
		"coverage": (float(reached) / float(total)) if total > 0 else 0.0,
		"island_count": island_count, "island_largest": island_largest,
		"island_largest_ratio": (float(island_largest) / float(total)) if total > 0 else 0.0,
		"island_largest_rect": _cells_to_rect(island_box, cell),
		"sealed_largest": sealed_largest,
		"sealed_largest_ratio": (float(sealed_largest) / float(total)) if total > 0 else 0.0,
		"sealed_largest_rect": _cells_to_rect(sealed_box, cell),
		"raised_largest": raised_largest,
		"raised_largest_ratio": (float(raised_largest) / float(total)) if total > 0 else 0.0,
		"raised_cells": raised_cells, "raised_blocks": raised_blocks,
		"sealed_cells": sealed_cells, "sealed_blocks": sealed_blocks,
		"sealed_ratio": (float(sealed_cells) / float(total)) if total > 0 else 0.0,
		"orphan_sample": orphans, "orphan_detail": orphan_detail,
		"spawn_cell": [start.x, start.y], "cell": cell,
		"truncated": truncated}


## 格子范围 -> 世界 XZ 矩形 [x, z, w, d]（含最后一格的外沿）
static func _cells_to_rect(box: Dictionary, cell: float) -> Array[float]:
	if box.is_empty():
		return []
	var x0: float = float(box.get("min_x", 0) as int) * cell
	var z0: float = float(box.get("min_z", 0) as int) * cell
	var x1: float = (float(box.get("max_x", 0) as int) + 1.0) * cell
	var z1: float = (float(box.get("max_z", 0) as int) + 1.0) * cell
	return [x0, z0, x1 - x0, z1 - z0]


## 从 seed 泛洪，返回新圈进来的格子数，并写进调用方共用的 seen。
## box 是出参：记下这一块占到的格子范围，报告才好说清"是哪一块走不到"。
## 队列元素用 int 打包：Vector2i 塞不进 Packed*Array，坐标偏移后打包会越过
## int32 上限（(x+32768)*65536），解码出来是负数，BFS 拿野格子查表会报
## "Invalid access to property or key"，所以必须是 64 位。
static func _flood(ground: Dictionary, walkable: Dictionary, seed_c: Vector2i,
		step_h: float, seen: Dictionary, max_cells: int, box: Dictionary) -> int:
	if not walkable.has(seed_c):
		return 0
	var min_x := seed_c.x
	var max_x := seed_c.x
	var min_z := seed_c.y
	var max_z := seed_c.y
	var can_drop := false
	var queue := PackedInt64Array()
	_encode(seen, seed_c, queue)
	var head_i := 0
	var got := 0
	while head_i < queue.size():
		var k := _decode(queue[head_i] as int)
		head_i += 1
		got += 1
		if got >= max_cells:
			break
		min_x = mini(min_x, k.x)
		max_x = maxi(max_x, k.x)
		min_z = mini(min_z, k.y)
		max_z = maxi(max_z, k.y)
		var y: float = ground[k] as float
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = k + (d as Vector2i)
			if not walkable.has(n):
				continue
			var ny: float = ground[n] as float
			# 有没有比自己低的邻居 = 从这块能不能跳下去。这一步必须排在 seen 判断
			# 前面：主块泛洪早就把抬升平台脚下那圈格子写进 seen 了，先判 seen 再取
			# 高度的话，屋顶 / 台地的下方出口会被整片跳过，全被误判成"围死"。
			if ny <= y:
				can_drop = true
			if _has(seen, n):
				continue
			if ny - y > step_h:
				continue
			_encode(seen, n, queue)
	box["drop"] = can_drop
	box["min_x"] = min_x
	box["max_x"] = max_x
	box["min_z"] = min_z
	box["max_z"] = max_z
	return got



## 孤儿格为什么走不到：记下它自己的地面高度和四邻的高差 / 头顶，
## 是"坡太陡迈不上去"还是"被墙围死"一眼能看出来。
static func _orphan_info(c: Vector2i, ground: Dictionary, ceil_y: Dictionary,
		walkable: Dictionary, step_h: float) -> Dictionary:
	var y: float = ground[c] as float
	var head: float = ceil_y.get(c, y + 1000.0) as float
	var nb: Array[Dictionary] = []
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = c + (d as Vector2i)
		if not ground.has(n):
			continue
		var ny: float = ground[n] as float
		nb.append({"d": [n.x, n.y], "dy": snappedf(ny - y, 0.01),
			"walk": walkable.has(n) and (ny - y) <= step_h})
	return {"cell": [c.x, c.y], "y": snappedf(y, 0.01),
		"clearance": snappedf(head - y, 0.01), "neighbors": nb}


static func _nearest(walkable: Dictionary, from: Vector2i) -> Vector2i:
	var best := from
	var bd := INF
	for key in walkable.keys():
		var c := key as Vector2i
		var d: float = Vector2(c).distance_to(Vector2(from))
		if d < bd:
			bd = d
			best = c
	return best


## 用 int 当队列元素：Vector2i 塞不进 PackedInt32Array，坐标偏移后打包
static func _encode(seen: Dictionary, c: Vector2i, queue: PackedInt64Array) -> void:
	seen[c] = true
	queue.append((c.x + 32768) * 65536 + (c.y + 32768))


static func _decode(v: int) -> Vector2i:
	return Vector2i(v / 65536 - 32768, v % 65536 - 32768)


static func _has(seen: Dictionary, c: Vector2i) -> bool:
	return seen.has(c)
