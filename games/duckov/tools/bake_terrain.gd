extends SceneTree
## 地形烘焙：把"关卡自带地面 + 空缺填充"合成一张规则高度场，替代临时平板地基。
##
## 流程：
##   1) 光栅化：把名字像地面的网格（terrain / road / ground / floor / plat ...）里
##      所有朝上的三角面投影到 2 m 网格，取每格最低值（= 地面层，不是屋顶）；
##   2) 补射线：还空着的格用"从上往下反复打、取最低朝上面"补一次；
##   3) 剔离群：3x3 中位数差 > 2.5 m 的（岩石顶 / 车顶 / 集装箱顶）丢掉；
##   4) 填空缺：从已有锚点做多源 BFS，空格取最近锚点的高度，同时记下距离；
##   5) 加起伏：填充区按距离加权叠两层低频噪声（锚点处权重为 0，接缝无硬坎）；
##   6) 建筑地基裙边：把建筑地坪抬到地形上（脚下的地形抬到门槛高度，外围
##      5~10 m 做缓坡），让没有跳跃的角色也能走进去；
##   7) 填平坑洞：从边界往里做优先洪水，把"掉进去走不出来"的封闭洼地垫出
##      一道迈得上去的台阶（体检脚本 tools/terrain_pit_audit.gd）；
##   8) 坡度约束平滑：相邻落差 > MAX_STEP 就双向拉平，锚点与裙边保持钉住。
##
## 产物：
##   data/terrain_height_world.res —— TerrainHeight 高度场
##   art/level/terrain_mesh_world.res —— 渲染用的 ArrayMesh，顶点色只存遮蔽（AO）
##   art/level/terrain_mask_world.res —— 地表分类掩码（1 m 纹素，RGBA 四类权重）
##   像素级的斑块 / 岩石 / 法线扰动由 art/level/terrain.gdshader 补
## 装饰物（草丛 / 碎石）不在这里烘：scripts/terrain_scatter.gd 在运行时按掩码撒点，
## 想改密度 / 尺寸改那个脚本的常量就行，不用重新烘焙。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/bake_terrain.gd -- --level level10
## BUG.52 绝对平坦（新默认）:
##   ... -- --level level10 --flat 1 --flat-mode absolute --flat-base 0
## 需要旧的“只压填充区”行为时显式传 --flat-mode fill。

## --level 不给 / 给 world：拼图世界老路，产物 *_world.res；
## --level level10：单图，产物 res://games/duckov/data/levels/<id>_terrain_height.res
##                        res://games/duckov/art/level/<id>_terrain_mesh.res / <id>_terrain_mask.res
## 单图高度场用的是**本图局部坐标**，world_rect 就是这张图的烘焙矩形，
## 和 LevelConfig.terrain_offset()==(0,0) 配套，审计能直接盖到源场景实例上。

## 用 preload 而不是 class_name：脚本是刚建的，全局类缓存还没刷新时 class_name 会找不到
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
const TERRAIN_HEIGHT := preload("res://games/duckov/scripts/terrain_height.gd")
const TERRAIN_MASK := preload("res://games/duckov/scripts/terrain_mask.gd")
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
# 产物带 _world 后缀：这是拼接世界的地形，不是单图 level34 的。
# 旧的 terrain_*.res 留着当回退，terrain.tscn 改指向新文件即可。
var HEIGHT_OUT := "res://games/duckov/data/terrain_height_world.res"
var MESH_OUT := "res://games/duckov/art/level/terrain_mesh_world.res"
var MASK_OUT := "res://games/duckov/art/level/terrain_mask_world.res"

# 覆盖范围与精度：范围不再写死，由 world_tiles.gd 里各图世界矩形取并集，
# 世界变大了这里自动跟着变（2 m 网格）
var X0 := 0.0
var X1 := 0.0
var Z0 := 0.0
var Z1 := 0.0
## M-06：--level <id> 时按单图烘焙（本图局部坐标 + <id>_terrain_* 产物）；
## 不给或给 world 就走拼图世界老路，产物仍是 *_world.res，行为完全不变。
var _level_id := "world"
var _cfg = null
## 单图烘焙要不要带上相邻图的几何当上下文。接缝那一带的地面本来就是邻居的
## 地盘（大块 terrain/road 网格常常越过分界线），只烘自己就会把那儿变成从
## 远处外推的高台，可达性会掉几个点。带上之后单图产物和世界产物在重叠区
## 基本一致。--neighbors 0 可以关掉，做纯单图烘焙（不依赖 world_tiles）。
var _neighbors := true
## BUG.5 / BUG.52 平坦模式：默认关闭，原烘焙路径逐字节不变。
## `--flat 1 --flat-mode absolute`（新默认）把 terrain 写成统一基准面；
## `--flat-mode fill` 保留 BUG.5 的“只压非锚点填充区”旧行为。
var _flat := false
var _flat_mode := "absolute"
var _flat_base := 0.0
var _flat_window := 2
var _flat_ramp := 4
var _flat_max_delta := 0.6
var _flat_noise := 0.0
var _flat_min_samples := 12
## 邻居图参与烘焙的范围（在烘焙矩形外还留多少米）。默认和自己的裙边一样宽，
## 只想拿接缝那一条就够；调大（--neighbor-margin 600）能更接近世界烘焙，
## 代价是把邻居整张图的网格都拉进来，慢，而且邻居的大地块会盖到本图地面上。
## 300 m 是拿 level10/level34 量出来的：再宽（试到 1400 m，把邻居整张图都
## 拉进来）可达性一模一样（0.9180），进来的网格却从 7 个涨到 18075 个；
## 窄到 80 m 只能拿到 1 个，接缝带会外推成高台，可达性掉到 0.9088。
var _neighbor_margin := 300.0
const CELL := 2.0
## 矩形外还多收这么远的实例：裙边要用到边界外 40 m 内的建筑地坪，
## 留 80 m 保证边界处的产物和单图烘焙完全一致
const CULL_MARGIN := 80.0

const MIN_FOOTPRINT := 1.0
const GROUND_NAME := "(?i)terrain|road|ground|floor|plat|bridge|moulder|polybrush|track|pavement"
const FLOOR_NAME := "(?i)floor|ground"
const MIN_NORMAL_Y := 0.7
const H_MIN := -6.0
const H_MAX := 14.0
const OUTLIER := 2.5
## 地形比参考地面略低一点，避免和路面 / 地坪同高打架（5 cm，远小于上台高度）
const BIAS := -0.05

const NOISE_AMP1 := 0.8
const NOISE_FREQ1 := 1.0 / 120.0
const NOISE_AMP2 := 0.25
const NOISE_FREQ2 := 1.0 / 35.0
const NOISE_RAMP_CELLS := 12.0

const MAX_STEP := 0.45
## 角色能迈上去的极限（player.gd 的 STEP_HEIGHT）：报告里按这个数判定"过不去"
const PLAYER_STEP := 0.6
## 填坑按这个高度留台阶：和 player.gd 的 STEP_HEIGHT 一致，坑沿往下每 0.7 m 一级，
## 角色踩着就能走出来。用体检脚本（terrain_pit_audit.gd）的同一把尺子判定。
const PIT_STEP := 0.7
## 留 1 cm 余量：高度场存的是 float32，正好卡在 0.7 上会被舍入翻过去
const PIT_EPS := 0.01
## 落差超过这个数就当成"真崖壁"：不动它，原版关卡里本来就爬不上去。
## 只修 MAX_STEP ~ FIXABLE 这一档——正是"迈不上去又说不通"的那种坎。
const FIXABLE := 1.8
const SMOOTH_ROUNDS := 160

## 地坪比周边地形高多少还肯垫。原版没有跳跃，集装箱地坪 / 加油站这类抬高的地面
## 只能靠地形垫上去，所以上限放到一层楼；再高的（大仓库 4.6~8.8 m）留给阶段 3 的楼梯。
const SKIRT_MAX_RISE := 4.0
const SKIRT_MIN_RISE := 0.05
const SKIRT_MAX_SIZE := 40.0
const SKIRT_MIN_SIZE := 2.0
## 路面网格的名字：这些格子刷成路肩碎石，两侧再带一圈渐变的踩秃带
const ROAD_NAME := "(?i)road|moulder|track|pavement|asphalt|bridge"
## 路肩渐变半径（格）：2 m 网格下 4 格 = 8 m
const ROAD_BAND := 4
## 距最近真实地面多少格以上算"荒地"（原版压根没地面的地方，草更野）
const WILD_CELLS := 25

# ---- 地表掩码：1 m 一个纹素。2 m 的高度场用来走路够用，用来分类就太糙了 ----
## 掩码格距（米）。1 m = 84 万纹素，4 MB，再细下去收益衰减、内存翻倍
const MASK_CELL := 1.0
## 建筑裙边夯实土往外渐变的宽度（米）
const BUILT_BAND_M := 2.5
## 裙边缓坡宽度（格）的上下限
const SKIRT_RING_MIN := 4
const SKIRT_RING_MAX := 12
## 宽度按图幅缩放的参考图幅（米）：≥ 它的图用原宽度，更小的图等比收窄。
## 收窄的必要性是实测出来的：裙边是绝对宽度，而合成图里房子跟着图幅等比缩小，
## 于是 32 m 图上 8 m 宽的裙边比房子本身还宽，夯实土占到 61%（上限 40%）。
## 真图（level10 980 m / level34 680 m）都远大于参考图幅，取值不变。
const SKIRT_REF_EXTENT := 64.0
## 夯实土渐变收窄的下限：再窄就看不出"房子周边被踩实"这一圈了
const BUILT_BAND_MIN_M := 1.0
## 路缘 / 建筑边界的噪声抖动幅度（米）：把直线边界揉碎，看得出格子才怪
const EDGE_JITTER := 1.6
## 遮蔽（AO）：往 8 个方向看出去，坡越高遮得越狠。存在顶点色里
const AO_DIRS := 8
const AO_RADII := [2, 5, 11]
const AO_GAIN := 1.6
const AO_FLOOR := 0.45

# 调色板不在这里：分类结果存进掩码权重，颜色统一由 art/level/terrain.gdshader 决定。
# 以前颜色也烘进顶点色，改色就得重烘一次，现在调参是实时的。

var _nx := 0
var _nz := 0
var _h := PackedFloat32Array()
var _anchor := PackedFloat32Array()
var _dist := PackedInt32Array()
## 地表分类用的三张图：路面、建筑裙边（夯实土）、到路面的距离（格）
var _road := PackedByteArray()
var _road_dist := PackedInt32Array()
var _built := PackedByteArray()
## 到最近建筑裙边的距离（格），用来给夯实土做亚格精度的边缘渐变
var _built_dist := PackedInt32Array()
## 裙边缓坡宽度上下限、夯实土渐变宽度：按图幅缩放之后的实际值（见 SKIRT_REF_EXTENT）
var _ring_min := SKIRT_RING_MIN
var _ring_max := SKIRT_RING_MAX
var _built_band_m := BUILT_BAND_M
## 光栅化当前这个网格是不是路面
var _cur_road := false
var _space := RID()
var _bodies: Array[RID] = []
## ConcavePolygonShape3D 是引用计数的：一旦被释放，引用它的 server 刚体就变空壳
var _shapes: Array[Shape3D] = []
## 填坑用的小根堆。放成员而不是当参数传：packed 数组是写时复制，
## 传进函数里 append / 改下标只会改到副本上。
var _pq_pri := PackedFloat32Array()
var _pq_cell := PackedInt32Array()
var _pq_esc := PackedByteArray()


func _init() -> void:
	_level_id = _arg("--level", "world")
	_neighbors = _arg("--neighbors", "1") != "0"
	_neighbor_margin = maxf(float(_arg("--neighbor-margin", "300")), CULL_MARGIN)
	_flat = _arg("--flat", "0") != "0"
	_flat_mode = _arg("--flat-mode", "absolute")
	_flat_base = float(_arg("--flat-base", "0"))
	_flat_window = maxi(int(_arg("--flat-window", "2")), 1)
	_flat_ramp = maxi(int(_arg("--flat-ramp", "4")), 0)
	_flat_max_delta = maxf(float(_arg("--flat-max-delta", "0.6")), 0.05)
	_flat_noise = maxf(float(_arg("--flat-noise", "0")), 0.0)
	_flat_min_samples = maxi(int(_arg("--flat-min-samples", "12")), 1)
	if _level_id != "world":
		_cfg = LevelRegistry.load_config(_level_id)
		if _cfg == null:
			push_error("[terr] 配置不存在：" + _level_id)
			quit(2)
			return
		HEIGHT_OUT = _cfg.terrain_height_out
		MESH_OUT = _cfg.terrain_mesh_out
		MASK_OUT = _cfg.terrain_mask_out
		var lr: Rect2 = _cfg.terrain_bake_rect()
		if lr.size.x <= 0.0 or lr.size.y <= 0.0:
			push_error("[terr] 这张图没有烘焙范围（world_rect / tiles.rect 都空）：" + _level_id)
			quit(2)
			return
		X0 = lr.position.x
		Z0 = lr.position.y
		X1 = lr.end.x
		Z1 = lr.end.y
	else:
		var r := WORLD_TILES.world_rect()
		X0 = r.position.x
		Z0 = r.position.y
		X1 = r.end.x
		Z1 = r.end.y
	_scale_bands()
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


## 裙边 / 夯实土的宽度随图幅收窄。参考图幅往上一点不动，往下等比缩：
## 图纸小一半，裙边也该窄一半，否则"房子周边"会比房子还大。
func _scale_bands() -> void:
	var ext: float = minf(X1 - X0, Z1 - Z0)
	var s: float = clampf(ext / SKIRT_REF_EXTENT, 0.0, 1.0)
	_ring_min = maxi(2, int(round(float(SKIRT_RING_MIN) * s)))
	_ring_max = maxi(_ring_min, int(round(float(SKIRT_RING_MAX) * s)))
	_built_band_m = maxf(BUILT_BAND_MIN_M, BUILT_BAND_M * s)


## 命令行取一个 --flag 值
func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback


## 烘焙范围（局部坐标）。单图取 LevelConfig，拼图世界取 world_tiles。
func _bake_rect() -> Rect2:
	return _cfg.terrain_bake_rect() if _cfg != null else WORLD_TILES.world_rect()


## 统一的 tile 计划 [{name, scene, offset}]：拼图世界读 world_tiles.gd（只读，
## 那边改拼法这边跟着变），单图读 LevelConfig.tiles。
func _tile_plan() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _cfg != null:
		for i in _cfg.tile_count():
			out.append({
				"name": _cfg.tile_name(i),
				"scene": _cfg.tile_scene(i),
				"offset": _cfg.tile_offset(i),
			})
		if _neighbors:
			out.append_array(_neighbor_plan())
		return out
	for i in WORLD_TILES.count():
		out.append({
			"name": WORLD_TILES.name_of(i),
			"scene": WORLD_TILES.scene_of(i),
			"offset": WORLD_TILES.offset_of(i),
		})
	return out


## 本图在拼图世界里的 XZ 平移量；world_tiles.gd 里没有这张图就返回 null
## （纯单图、还没进拼图世界时就是这种情况）。
func _my_world_offset() -> Vector2:
	for i in WORLD_TILES.count():
		var t := WORLD_TILES.tile(i) as Dictionary
		if (t.get("scene", "") as String) == _cfg.source_scene:
			return t.get("offset", Vector2.ZERO) as Vector2
	return Vector2(INF, INF)


## 相邻图在本图局部坐标里的 tile 计划：拿 world_tiles.gd 的平移量减掉自己的。
## 只加进来还不够，_initialize() 那道 cull 会把边界外的都丢掉，实际参与烘焙的
## 就是分界线附近那一条。
func _neighbor_plan() -> Array[Dictionary]:
	var mine := _my_world_offset()
	if not is_finite(mine.x):
		print("[terr] %s 不在 world_tiles.gd 里，没有邻居上下文" % _level_id)
		return []
	var out: Array[Dictionary] = []
	for i in WORLD_TILES.count():
		var t := WORLD_TILES.tile(i) as Dictionary
		var scene: String = t.get("scene", "") as String
		if scene == _cfg.source_scene:
			continue
		var o: Vector2 = t.get("offset", Vector2.ZERO) as Vector2
		out.append({
			"name": "+" + (t.get("name", "?") as String),
			"scene": scene,
			"offset": Vector3(o.x - mine.x, 0.0, o.y - mine.y),
		})
	if out.is_empty():
		print("[terr] %s 没有相邻图" % _level_id)
	return out


func _initialize() -> void:
	_nx = int(round((X1 - X0) / CELL)) + 1
	_nz = int(round((Z1 - Z0) / CELL)) + 1
	_h.resize(_nx * _nz)
	_h.fill(NAN)
	_anchor.resize(_nx * _nz)
	_anchor.fill(NAN)
	_dist.resize(_nx * _nz)
	_dist.fill(-1)
	_road.resize(_nx * _nz)
	_road.fill(0)
	_built.resize(_nx * _nz)
	_built.fill(0)
	_road_dist.resize(_nx * _nz)
	_road_dist.fill(-1)
	_built_dist.resize(_nx * _nz)
	_built_dist.fill(-1)
	print("[terr] 网格 %d x %d (%d 格) 覆盖 x=(%.0f, %.0f) z=(%.0f, %.0f) 面积 %.2f km2" % [
		_nx, _nz, _nx * _nz, X0, X1, Z0, Z1,
		float(_nx * _nz) * CELL * CELL / 1e6])

	# 多图拼接：每张图实例化后把世界平移量烘进网格的局部变换，_base 保持
	# 单位矩阵（MeshInstance3D 都是 tscn 根的直接子节点，已核对）
	var meshes: Array[MeshInstance3D] = []
	var base := Transform3D.IDENTITY
	var plan := _tile_plan()
	for ti in plan.size():
		var t := plan[ti] as Dictionary
		var scene: String = t.get("scene", "") as String
		var tname: String = t.get("name", "") as String
		var cull := _bake_rect().grow(
			_neighbor_margin if tname.begins_with("+") else CULL_MARGIN)
		var ps := load(scene) as PackedScene
		if ps == null:
			push_error("[terr] 无法加载 " + scene)
			quit(1)
			return
		var inst := ps.instantiate()
		var off3: Vector3 = t.get("offset", Vector3.ZERO) as Vector3
		inst.transform = Transform3D(Basis(), off3) * inst.transform
		root.add_child(inst)
		var tile_meshes: Array[MeshInstance3D] = []
		_collect(inst, tile_meshes)
		var kept := 0
		for m in tile_meshes:
			m.transform = inst.transform * m.transform
			if cull.has_point(Vector2(m.transform.origin.x, m.transform.origin.z)):
				meshes.append(m)
				kept += 1
		root.remove_child(inst)
		print("[terr] tile#%d %-12s %s %d / %d" % [
			ti, tname, _level_id, kept, tile_meshes.size()])
	_build_space(meshes, base)
	var st := PhysicsServer3D.space_get_direct_state(_space)

	_rasterize(meshes, base)
	_ray_fill(st)
	_drop_outliers()
	_bfs_fill()
	if _flat and _flat_mode == "absolute":
		# BUG.52：绝对平坦不叠噪声、不做裙边、不做坡度 / 填坑。
		# 只把 BFS 覆盖到的 terrain 采样写成同一基准面，原始 level 网格不动。
		# 高度不动，但建筑地坪仍要写进掩码，否则草会铺到房子里面。
		_mark_built_footprints(meshes, base)
		_flatten_absolute()
	else:
		_add_noise()
		if _flat:
			_flatten_fill()
		_skirts(st, meshes, base)
		_slope_smooth()
		# 填坑放在平滑之后：平滑会把坑沿压低，等于把刚填好的洼地又封回去
		_fill_pits(true)
		_fill_pits(false)
		_apply_bias()
	_report()
	_save()
	_free_space()
	quit(0)


# ---------- 1. 三角面光栅化 ----------

func _rasterize(meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var rx := RegEx.create_from_string(GROUND_NAME)
	var rr := RegEx.create_from_string(ROAD_NAME)
	var tris := 0
	var t0 := Time.get_ticks_msec()
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var path: String = mesh.resource_path
		if rx.search(path) == null and rx.search(m.name) == null:
			continue
		_cur_road = rr.search(path) != null or rr.search(m.name) != null
		var xf: Transform3D = base * m.transform
		for s in range(mesh.get_surface_count()):
			var arrays: Array = mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
			if verts == null or verts.is_empty():
				continue
			var wv := PackedVector3Array()
			wv.resize(verts.size())
			for k in range(verts.size()):
				wv[k] = xf * verts[k]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
			var count: int = idx.size() if idx != null else verts.size()
			var t := 0
			while t + 2 < count:
				var a: Vector3 = wv[idx[t]] if idx != null else wv[t]
				var b: Vector3 = wv[idx[t + 1]] if idx != null else wv[t + 1]
				var c: Vector3 = wv[idx[t + 2]] if idx != null else wv[t + 2]
				t += 3
				tris += 1
				_splat_triangle(a, b, c)
	var rc := 0
	for v in _road:
		rc += int(v)
	print("[terr] 光栅化: 三角面=%d 用时 %.1fs 已填 %d 格" % [
		tris, (Time.get_ticks_msec() - t0) / 1000.0, _filled_count()])
	print("[terr] 路面格子 %d 格" % rc)


## 把一个朝上的三角面写进高度场：小面逐格判定，大面退化成顶点/中点采样。
func _splat_triangle(a: Vector3, b: Vector3, c: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-9:
		return
	var nn := n.normalized()
	# OBJ 导入会翻转绕序，所以看 |normal.y|：只要是接近水平的面就收，不管朝上朝下
	if absf(nn.y) < MIN_NORMAL_Y:
		return
	var d: float = nn.dot(a)
	# 先把三个顶点写进去：三角面常常比格子还小，只判格心会漏
	_write(a.x, a.z, a.y)
	_write(b.x, b.z, b.y)
	_write(c.x, c.z, c.y)
	var minx: float = minf(a.x, minf(b.x, c.x))
	var maxx: float = maxf(a.x, maxf(b.x, c.x))
	var minz: float = minf(a.z, minf(b.z, c.z))
	var maxz: float = maxf(a.z, maxf(b.z, c.z))
	var i0: int = maxi(0, int(floor((minx - X0) / CELL)))
	var i1: int = mini(_nx - 1, int(ceil((maxx - X0) / CELL)))
	var j0: int = maxi(0, int(floor((minz - Z0) / CELL)))
	var j1: int = mini(_nz - 1, int(ceil((maxz - Z0) / CELL)))
	if i1 < i0 or j1 < j0:
		return
	var cells: int = (i1 - i0 + 1) * (j1 - j0 + 1)
	if cells > 40000:
		# 超大三角面（比如整条路的包围盒）：退化成采样几个特征点
		_write(a.x, a.z, a.y)
		_write(b.x, b.z, b.y)
		_write(c.x, c.z, c.y)
		var mid := (a + b + c) / 3.0
		_write(mid.x, mid.z, mid.y)
		return
	for j in range(j0, j1 + 1):
		var wz: float = Z0 + float(j) * CELL
		for i in range(i0, i1 + 1):
			var wx: float = X0 + float(i) * CELL
			if not _point_in_tri(wx, wz, a.x, a.z, b.x, b.z, c.x, c.z):
				continue
			var y: float = (d - nn.x * wx - nn.z * wz) / nn.y
			if y < H_MIN or y > H_MAX:
				continue
			var k: int = i + j * _nx
			if is_nan(_h[k]) or y < _h[k]:
				_h[k] = y
			if _cur_road:
				_road[k] = 1


func _write(wx: float, wz: float, y: float) -> void:
	if y < H_MIN or y > H_MAX:
		return
	var i: int = int(round((wx - X0) / CELL))
	var j: int = int(round((wz - Z0) / CELL))
	if i < 0 or j < 0 or i >= _nx or j >= _nz:
		return
	var k: int = i + j * _nx
	if is_nan(_h[k]) or y < _h[k]:
		_h[k] = y
	if _cur_road:
		_road[k] = 1


func _point_in_tri(px: float, pz: float,
		ax: float, az: float, bx: float, bz: float, cx: float, cz: float) -> bool:
	var d1: float = (px - bx) * (az - bz) - (ax - bx) * (pz - bz)
	var d2: float = (px - cx) * (bz - cz) - (bx - cx) * (pz - cz)
	var d3: float = (px - ax) * (cz - az) - (cx - ax) * (pz - az)
	var neg: bool = d1 < 0.0 or d2 < 0.0 or d3 < 0.0
	var pos: bool = d1 > 0.0 or d2 > 0.0 or d3 > 0.0
	return not (neg and pos)


# ---------- 2. 射线补样 ----------

func _ray_fill(st: PhysicsDirectSpaceState3D) -> void:
	var before := _filled_count()
	var t0 := Time.get_ticks_msec()
	for j in range(_nz):
		var wz: float = Z0 + float(j) * CELL
		for i in range(_nx):
			var k: int = i + j * _nx
			if not is_nan(_h[k]):
				continue
			var y := _lowest_floor(st, X0 + float(i) * CELL, wz)
			if not is_nan(y):
				_h[k] = y
	print("[terr] 射线补样: %d -> %d 格 (%.1fs)" % [
		before, _filled_count(), (Time.get_ticks_msec() - t0) / 1000.0])


## 从上往下反复打，返回最低那层"朝上"的面；没有就返回 NAN。
func _lowest_floor(st: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var from_y := H_MAX + 6.0
	var found := NAN
	for _i in range(8):
		var q := PhysicsRayQueryParameters3D.new()
		q.from = Vector3(x, from_y, z)
		q.to = Vector3(x, H_MIN - 6.0, z)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.collision_mask = 0xFFFFFFFF
		var r := st.intersect_ray(q)
		if r.is_empty():
			break
		var p: Vector3 = r["position"] as Vector3
		if (r["normal"] as Vector3).y > MIN_NORMAL_Y and p.y > H_MIN and p.y < H_MAX:
			found = p.y
		from_y = p.y - 0.05
		if from_y <= H_MIN - 6.0:
			break
	return found


# ---------- 3. 剔离群 ----------

func _drop_outliers() -> void:
	var before := _filled_count()
	var vals: Array[float] = []
	for j in range(_nz):
		for i in range(_nx):
			var k: int = i + j * _nx
			if is_nan(_h[k]):
				continue
			vals.clear()
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var ai: int = i + di
					var aj: int = j + dj
					if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
						continue
					var v: float = _h[ai + aj * _nx]
					if not is_nan(v):
						vals.append(v)
			if vals.size() < 4:
				continue
			vals.sort()
			if absf(_h[k] - vals[vals.size() / 2]) > OUTLIER:
				_h[k] = NAN
	print("[terr] 剔离群: %d -> %d 格" % [before, _filled_count()])


# ---------- 4. BFS 填充 ----------

func _bfs_fill() -> void:
	var before := _filled_count()
	var t0 := Time.get_ticks_msec()
	for k in range(_h.size()):
		if is_nan(_h[k]):
			_dist[k] = -1
		else:
			_dist[k] = 0
			_anchor[k] = _h[k]
	var queue := PackedInt32Array()
	for k in range(_h.size()):
		if _dist[k] == 0:
			queue.append(k)
	var head := 0
	while head < queue.size():
		var k: int = queue[head]
		head += 1
		var i: int = k % _nx
		var j: int = k / _nx
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ai: int = i + d.x
			var aj: int = j + d.y
			if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
				continue
			var ak: int = ai + aj * _nx
			if _dist[ak] != -1:
				continue
			_dist[ak] = _dist[k] + 1
			_h[ak] = _h[k]
			queue.append(ak)
	print("[terr] BFS 填充: %d -> %d 格 (%.1fs) 最远填充距离 %d 格 (%.0f m)" % [
		before, _filled_count(), (Time.get_ticks_msec() - t0) / 1000.0,
		_dist[queue[queue.size() - 1]] if queue.size() > 0 else 0,
		float(_dist[queue[queue.size() - 1]]) * CELL if queue.size() > 0 else 0.0])


# ---------- 5. 填充区加起伏 ----------

func _add_noise() -> void:
	var amp1 := NOISE_AMP1 * (_flat_noise if _flat else 1.0)
	var amp2 := NOISE_AMP2 * (_flat_noise if _flat else 1.0)
	var n1 := FastNoiseLite.new()
	n1.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n1.frequency = NOISE_FREQ1
	var n2 := FastNoiseLite.new()
	n2.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n2.frequency = NOISE_FREQ2
	var touched := 0
	for j in range(_nz):
		var wz: float = Z0 + float(j) * CELL
		for i in range(_nx):
			var k: int = i + j * _nx
			if _dist[k] <= 0:
				continue
			var w: float = clampf(float(_dist[k]) / NOISE_RAMP_CELLS, 0.0, 1.0)
			if w <= 0.0:
				continue
			var wx: float = X0 + float(i) * CELL
			_h[k] += (n1.get_noise_2d(wx, wz) * amp1
				+ n2.get_noise_2d(wx, wz) * amp2) * w
			touched += 1
	print("[terr] 起伏: %d 格加权叠加噪声" % touched)


## BUG.5：把非锚点填充区压到局部中位数。锚点（_dist==0）与外围 _flat_ramp 格
## 完全不写；单格改动受 _flat_max_delta 限制，避免把建筑地坪抬成台阶。
## 调用点必须在 _skirts() 之前，让裙边按新地形重新算。
## BUG.52：绝对平坦下仍要把建筑地坪 / 地面片标成"夯实土"。
## 只写掩码，不改高度；与 _skirts 的地坪筛选用同一套名字与尺寸门槛。
func _mark_built_footprints(meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var rx := RegEx.create_from_string(FLOOR_NAME)
	var t0 := Time.get_ticks_msec()
	var done := 0
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		if rx.search(mesh.resource_path) == null and rx.search(m.name) == null:
			continue
		var xf: Transform3D = base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		if maxf(ab.size.x, ab.size.z) > SKIRT_MAX_SIZE \
				or minf(ab.size.x, ab.size.z) < SKIRT_MIN_SIZE:
			continue
		var raw_i0: int = maxi(0, int(round((ab.position.x - X0) / CELL)))
		var raw_i1: int = mini(_nx - 1, int(round((ab.end.x - X0) / CELL)))
		var raw_j0: int = maxi(0, int(round((ab.position.z - Z0) / CELL)))
		var raw_j1: int = mini(_nz - 1, int(round((ab.end.z - Z0) / CELL)))
		# 铺满整张图的 ground 是地基盒，不是建筑；和 mask 审计的
		# built_ref_share_max = 25% 同一口径。
		var cover := float((raw_i1 - raw_i0 + 1) * (raw_j1 - raw_j0 + 1)) \
			/ float(maxi(_nx * _nz, 1))
		if cover > 0.25:
			continue
		# 外扩一圈当作建筑夯实土带；只影响掩码分类，不改高度。
		# 小图（32~64 m 试片）建筑挤在一起，外扩会把整张图刷成夯土，所以收窄。
		var pad := _ring_min
		var ext_cells: int = mini(_nx, _nz)
		if ext_cells < 64:
			pad = 0
		elif ext_cells < 120:
			pad = mini(_ring_min, 1)
		var i0: int = maxi(0, raw_i0 - pad)
		var i1: int = mini(_nx - 1, raw_i1 + pad)
		var j0: int = maxi(0, raw_j0 - pad)
		var j1: int = mini(_nz - 1, raw_j1 + pad)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				_built[i + j * _nx] = 1
		done += 1
	print("[terr] 绝对平坦掩码: 标出 %d 处建筑地坪 (%.1fs)" % [
		done, (Time.get_ticks_msec() - t0) / 1000.0])


## BUG.52：绝对平坦写入统计。调用后所有非 NAN 采样都等于 `_flat_base`。
func _flatten_absolute() -> void:
	var t0 := Time.get_ticks_msec()
	var changed := 0
	var total := 0.0
	var worst := 0.0
	for k in range(_h.size()):
		if is_nan(_h[k]):
			continue
		var diff := _flat_base - _h[k]
		if absf(diff) > 0.000001:
			changed += 1
			total += absf(diff)
			worst = maxf(worst, absf(diff))
		_h[k] = _flat_base
	print("[terr] 绝对平坦: 基准 y=%.3f，改动 %d 格，平均 %.3f m，最大 %.3f m (%.1fs)" % [
		_flat_base, changed, total / maxf(1.0, float(changed)), worst,
		(Time.get_ticks_msec() - t0) / 1000.0])


func _flatten_fill() -> void:
	var t0 := Time.get_ticks_msec()
	var base := _h.duplicate()
	var changed := 0
	var raised := 0
	var lowered := 0
	var total := 0.0
	var worst := 0.0
	var w2 := _flat_window
	for j in range(_nz):
		for i in range(_nx):
			var k: int = i + j * _nx
			if _dist[k] <= _flat_ramp or is_nan(base[k]):
				continue
			var vals: Array[float] = []
			for dj in range(-w2, w2 + 1):
				for di in range(-w2, w2 + 1):
					var ai: int = i + di
					var aj: int = j + dj
					if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
						continue
					var ak: int = ai + aj * _nx
					if _dist[ak] > 0 and not is_nan(base[ak]):
						vals.append(base[ak])
			if vals.size() < _flat_min_samples:
				continue
			vals.sort()
			var med := vals[vals.size() / 2]
			var ramp := maxf(float(_flat_ramp), 1.0)
			var weight := clampf(float(_dist[k] - _flat_ramp) / ramp, 0.0, 1.0)
			var want := lerpf(base[k], med, weight)
			want = clampf(want, base[k] - _flat_max_delta, base[k] + _flat_max_delta)
			var diff := want - base[k]
			if absf(diff) < 0.02:
				continue
			_h[k] = want
			changed += 1
			total += absf(diff)
			worst = maxf(worst, absf(diff))
			if diff > 0.0:
				raised += 1
			else:
				lowered += 1
	print("[terr] 平坦化: 改动 %d 格（抬 %d / 压 %d），平均 %.3f m，最大 %.3f m (%.1fs)" % [
		changed, raised, lowered, total / maxf(1.0, float(changed)), worst,
		(Time.get_ticks_msec() - t0) / 1000.0])


# ---------- 6. 建筑地基裙边 ----------

func _skirts(st: PhysicsDirectSpaceState3D, meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var rx := RegEx.create_from_string(FLOOR_NAME)
	var t0 := Time.get_ticks_msec()
	var done := 0
	var skipped := 0
	var high: Array[String] = []
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		if rx.search(mesh.resource_path) == null and rx.search(m.name) == null:
			continue
		var xf: Transform3D = base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		if maxf(ab.size.x, ab.size.z) > SKIRT_MAX_SIZE \
				or minf(ab.size.x, ab.size.z) < SKIRT_MIN_SIZE:
			skipped += 1
			continue
		var h_floor := _floor_height(st, ab)
		if is_nan(h_floor):
			skipped += 1
			continue
		var ht := _median_under(ab)
		var rise: float = h_floor - ht
		var max_rise := SKIRT_MAX_RISE + (_flat_max_delta if _flat else 0.0)
		if rise > max_rise:
			high.append("%s rise=%.2f (太高，留给楼梯)" % [
				mesh.resource_path.get_file(), rise])
			skipped += 1
			continue
		if rise < SKIRT_MIN_RISE:
			skipped += 1
			continue
		_raise_skirt(ab, h_floor, rise)
		done += 1
	print("[terr] 裙边: 抬高 %d 处，跳过 %d 处 (%.1fs)" % [
		done, skipped, (Time.get_ticks_msec() - t0) / 1000.0])
	for line in high.slice(0, mini(10, high.size())):
		print("[terr]   %s" % line)


## 地坪顶面高度：在地坪 AABB 内打 9 个点向下射线，取命中高度的中位数。
func _floor_height(st: PhysicsDirectSpaceState3D, ab: AABB) -> float:
	var vals: Array[float] = []
	for gz in range(3):
		for gx in range(3):
			var x: float = ab.position.x + (float(gx) + 0.5) / 3.0 * ab.size.x
			var z: float = ab.position.z + (float(gz) + 0.5) / 3.0 * ab.size.z
			var q := PhysicsRayQueryParameters3D.new()
			q.from = Vector3(x, ab.end.y + 1.0, z)
			q.to = Vector3(x, ab.position.y - 1.0, z)
			q.collide_with_bodies = true
			q.collide_with_areas = false
			q.collision_mask = 0xFFFFFFFF
			var r := st.intersect_ray(q)
			if r.is_empty():
				continue
			if (r["normal"] as Vector3).y < MIN_NORMAL_Y:
				continue
			vals.append((r["position"] as Vector3).y)
	if vals.size() < 3:
		return NAN
	vals.sort()
	return vals[vals.size() / 2]


func _median_under(ab: AABB) -> float:
	var vals: Array[float] = []
	var i0: int = maxi(0, int(round((ab.position.x - X0) / CELL)))
	var i1: int = mini(_nx - 1, int(round((ab.end.x - X0) / CELL)))
	var j0: int = maxi(0, int(round((ab.position.z - Z0) / CELL)))
	var j1: int = mini(_nz - 1, int(round((ab.end.z - Z0) / CELL)))
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var v: float = _h[i + j * _nx]
			if not is_nan(v):
				vals.append(v)
	if vals.is_empty():
		return 0.0
	vals.sort()
	return vals[vals.size() / 2]


## 把地坪脚下垫到门槛高度，外圈做缓坡：ring 圈由内向外线性降到周边地形高度。
func _raise_skirt(ab: AABB, h_floor: float, rise: float) -> void:
	# 缓坡宽度（格）：每米高差约 3 m 的坡，最多 12 格（24 m），免得把半张图都抬平
	# 上下限按图幅收窄（_scale_bands），小图上房子也小，坡跟着窄
	var ring: int = clampi(int(ceil(rise * 3.0)), _ring_min, _ring_max)
	var i0: int = maxi(0, int(round((ab.position.x - X0) / CELL)))
	var i1: int = mini(_nx - 1, int(round((ab.end.x - X0) / CELL)))
	var j0: int = maxi(0, int(round((ab.position.z - Z0) / CELL)))
	var j1: int = mini(_nz - 1, int(round((ab.end.z - Z0) / CELL)))
	# 外圈基准：环形最外一圈之外的地形高度中位数
	var out_vals: Array[float] = []
	for j in range(j0 - ring - 2, j1 + ring + 3):
		for i in range(i0 - ring - 2, i1 + ring + 3):
			if i >= i0 - ring and i <= i1 + ring and j >= j0 - ring and j <= j1 + ring:
				continue
			if i < 0 or j < 0 or i >= _nx or j >= _nz:
				continue
			out_vals.append(_h[i + j * _nx])
	out_vals.sort()
	var h_out: float = 0.0 if out_vals.is_empty() else out_vals[out_vals.size() / 2]
	for j in range(j0 - ring, j1 + ring + 1):
		for i in range(i0 - ring, i1 + ring + 1):
			if i < 0 or j < 0 or i >= _nx or j >= _nz:
				continue
			var k: int = i + j * _nx
			var inside: bool = i >= i0 and i <= i1 and j >= j0 and j <= j1
			if inside:
				_h[k] = h_floor
				_anchor[k] = h_floor
				_dist[k] = 0
				_built[k] = 1
				continue
			var r: int = maxi(maxi(i0 - i, i - i1), maxi(j0 - j, j - j1))
			var t: float = float(r) / float(ring + 1)
			var target: float = lerpf(h_floor, h_out, clampf(t, 0.0, 1.0))
			if target > _h[k]:
				_h[k] = target
				_built[k] = 1


# ---------- 7. 填平坑洞 ----------

## 封闭洼地填平：凡是从里面走不到地形边界的格子（掉进去出不来）都得垫出一条路。
## 做法是从边界往里做优先洪水（priority flood）：小根堆每次弹出"已经走得出去"的
## 最低格 c，把没处理过的邻居 n 抬到 h[c] - PIT_STEP（刚好还迈得上去 c），再入堆。
## 这样每个格子都有一条每级不高于 PIT_STEP、通往边界的路，而且抬高量是所有填法里
## 最小的——深坑中心不会被平白垫平，只是多出一道踩得上去的台阶。
## 锚点（真实地面 / 建筑裙边）抬不动，只能靠别的方向绕，绕不出去的会在报告里报出来。
## pin_anchors = true 时钉住锚点、尽量绕开真实地面走；还剩下走不出去的，再跑一遍
## 放开锚点的（那种洼地只能垫实，不然角色掉进去照样出不来）。
func _fill_pits(pin_anchors: bool = false) -> void:
	var t0 := Time.get_ticks_msec()
	var n: int = _h.size()
	_pq_pri = PackedFloat32Array()
	_pq_cell = PackedInt32Array()
	_pq_esc = PackedByteArray()
	_pq_esc.resize(n)
	_pq_esc.fill(0)
	# 边界格天生算"走得出去"：它们本身就是出口
	for i in range(_nx):
		for j in [0, _nz - 1]:
			_pq_push(i + j * _nx)
	for j in range(_nz):
		for i in [0, _nx - 1]:
			_pq_push(i + j * _nx)
	var raised := 0
	var total := 0.0
	var raised_anchor := 0
	while _pq_pri.size() > 0:
		var k: int = _pq_pop()
		var hk: float = _h[k]
		var ci: int = k % _nx
		var cj: int = k / _nx
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ai: int = ci + d.x
			var aj: int = cj + d.y
			if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
				continue
			var ak: int = ai + aj * _nx
			if _pq_esc[ak] == 1:
				continue
			var want: float = hk - PIT_STEP + PIT_EPS
			var pinned: bool = not is_nan(_anchor[ak])
			if is_nan(_h[ak]):
				# 理论上走不到：bfs_fill 之后不该还有空格
				_h[ak] = want
				raised += 1
			elif _h[ak] < want:
				if pin_anchors and pinned:
					# 锚点抬不动：只能等更低的一侧来接它，接不上就留着（报告里会体现）
					continue
				total += want - _h[ak]
				_h[ak] = want
				raised += 1
				if pinned:
					raised_anchor += 1
			_pq_push(ak)
	var stuck := 0
	for k2 in range(n):
		if _pq_esc[k2] == 0:
			stuck += 1
	print("[terr] 填坑%s 抬高 %d 格 (合计 %.1f m，其中真实地面 %d 格)，仍走不出去 %d 格 (%.1fs)" % [
		"（钉住锚点）" if pin_anchors else "（可动锚点）",
		raised, total, raised_anchor, stuck, (Time.get_ticks_msec() - t0) / 1000.0])


func _pq_push(k: int) -> void:
	if _pq_esc[k] == 1:
		return
	_pq_esc[k] = 1
	_pq_pri.append(_h[k])
	_pq_cell.append(k)
	var i: int = _pq_pri.size() - 1
	while i > 0:
		var parent: int = (i - 1) / 2
		if _pq_pri[parent] <= _pq_pri[i]:
			break
		_pq_swap(i, parent)
		i = parent


func _pq_pop() -> int:
	var top: int = _pq_cell[0]
	var last: int = _pq_pri.size() - 1
	_pq_pri[0] = _pq_pri[last]
	_pq_cell[0] = _pq_cell[last]
	_pq_pri.resize(last)
	_pq_cell.resize(last)
	var i := 0
	var size: int = _pq_pri.size()
	while true:
		var l: int = i * 2 + 1
		var r: int = l + 1
		var m: int = i
		if l < size and _pq_pri[l] < _pq_pri[m]:
			m = l
		if r < size and _pq_pri[r] < _pq_pri[m]:
			m = r
		if m == i:
			break
		_pq_swap(i, m)
		i = m
	return top


func _pq_swap(a: int, b: int) -> void:
	var tp: float = _pq_pri[a]
	_pq_pri[a] = _pq_pri[b]
	_pq_pri[b] = tp
	var tc: int = _pq_cell[a]
	_pq_cell[a] = _pq_cell[b]
	_pq_cell[b] = tc


# ---------- 8. 坡度约束平滑 ----------

## 坡度约束：每轮把"非锚点格"投影到"与四邻落差都不超过 MAX_STEP"的区间里。
## 锚点（关卡真实几何、建筑裙边）一动不动，只有我们生成的那部分地形去迁就它们，
## 这样既不会过冲震荡，也不会改动原版已有的地面。
func _slope_smooth() -> void:
	var t0 := Time.get_ticks_msec()
	print("[terr] 平滑前: %s" % _step_stat())
	var movable := PackedByteArray()
	movable.resize(_h.size())
	for k in range(_h.size()):
		movable[k] = 0 if not is_nan(_anchor[k]) else 1
	for _round in range(SMOOTH_ROUNDS):
		var changed := 0
		for j in range(_nz):
			for i in range(_nx):
				var k: int = i + j * _nx
				if movable[k] == 0:
					continue
				var lo := -1e9
				var hi := 1e9
				for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var ai: int = i + d.x
					var aj: int = j + d.y
					if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
						continue
					var nh: float = _h[ai + aj * _nx]
					lo = maxf(lo, nh - MAX_STEP)
					hi = minf(hi, nh + MAX_STEP)
				var v: float = (lo + hi) * 0.5 if lo > hi else clampf(_h[k], lo, hi)
				if lo > hi and (lo - hi) > FIXABLE:
					v = _h[k]
				if absf(v - _h[k]) > 0.001:
					_h[k] = v
					changed += 1
		if changed == 0:
			print("[terr] 平滑第 %d 轮收敛" % [_round + 1])
			break
	print("[terr] 平滑后: %s (%.1fs)" % [_step_stat(), (Time.get_ticks_msec() - t0) / 1000.0])


func _apply_bias() -> void:
	for k in range(_h.size()):
		_h[k] += BIAS


# ---------- 报告 ----------

func _filled_count() -> int:
	var n := 0
	for k in range(_h.size()):
		if not is_nan(_h[k]):
			n += 1
	return n


func _step_stat() -> String:
	var edges := 0
	var bad := 0
	var small := 0
	var blocked := 0
	var worst := 0.0
	for j in range(_nz):
		for i in range(_nx):
			var k: int = i + j * _nx
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var ai: int = i + d.x
				var aj: int = j + d.y
				if ai >= _nx or aj >= _nz:
					continue
				var ak: int = ai + aj * _nx
				var diff: float = absf(_h[ak] - _h[k])
				edges += 1
				if diff > MAX_STEP:
					bad += 1
					if diff <= FIXABLE:
						small += 1
				if diff > PLAYER_STEP:
					blocked += 1
				worst = maxf(worst, diff)
	return "落差>%.2f 的边 %d (%.2f%%)，其中可修 %d / 崖壁 %d；迈不上去(>%.2f) %d (%.2f%%)，最大 %.2f m" % [
		MAX_STEP, bad, 100.0 * float(bad) / float(maxi(edges, 1)),
		small, bad - small, PLAYER_STEP, blocked,
		100.0 * float(blocked) / float(maxi(edges, 1)), worst]


func _report() -> void:
	var lo := -6.0
	var hi := 14.0
	var bin := 0.5
	var n := int(ceil((hi - lo) / bin))
	var counts := PackedInt32Array()
	counts.resize(n)
	var total := 0
	var ymin := 1e9
	var ymax := -1e9
	for k in range(_h.size()):
		if is_nan(_h[k]):
			continue
		total += 1
		ymin = minf(ymin, _h[k])
		ymax = maxf(ymax, _h[k])
		var b: int = int(floor((_h[k] - lo) / bin))
		if b >= 0 and b < n:
			counts[b] += 1
	print("[terr] 覆盖率 %d/%d (%.1f%%) 高度范围 (%.2f, %.2f)" % [
		total, _h.size(), 100.0 * float(total) / float(_h.size()), ymin, ymax])
	for b in range(n):
		if counts[b] == 0:
			continue
		var a: float = lo + float(b) * bin
		print("[terr] y[%5.1f,%5.1f) %7d %5.1f%% %s" % [
			a, a + bin, counts[b], 100.0 * float(counts[b]) / float(maxi(total, 1)),
			_bar(counts[b], total)])
	# 出生点：单图用配置里的那个（本图局部坐标），拼图世界沿用旧的观察点
	if _cfg != null and _cfg.spawn != Vector3.ZERO:
		var sp: Vector3 = _cfg.spawn
		print("[terr] 出生点 (%.1f, %.1f) 地形高度 = %.3f" % [
			sp.x, sp.z, _sample(sp.x, sp.z)])
	else:
		print("[terr] 观察点 (227.7, -451.6) 地形高度 = %.3f" % _sample(227.7, -451.6))


func _sample(wx: float, wz: float) -> float:
	var i: int = int(round((wx - X0) / CELL))
	var j: int = int(round((wz - Z0) / CELL))
	if i < 0 or j < 0 or i >= _nx or j >= _nz:
		return NAN
	return _h[i + j * _nx]


func _bar(v: int, total: int) -> String:
	var n := int(round(float(v) / float(maxi(total, 1)) * 36.0))
	var s := ""
	for _i in range(n):
		s += "#"
	return s


# ---------- 保存 ----------

func _save() -> void:
	var rect := Rect2(X0, Z0, float(_nx - 1) * CELL, float(_nz - 1) * CELL)
	var res := TERRAIN_HEIGHT.new(rect, CELL, _h.duplicate() as PackedFloat32Array, _nx, _nz)
	var err := ResourceSaver.save(res, HEIGHT_OUT)
	print("[terr] 高度场 %s err=%d (%.2f MB)" % [
		HEIGHT_OUT, err, float(FileAccess.get_size(HEIGHT_OUT)) / 1048576.0])

	_road_distance()
	_built_distance()
	var mask: Resource = _build_mask()
	var err3 := ResourceSaver.save(mask, MASK_OUT)
	print("[terr] 地表掩码 %s err=%d (%.2f MB)" % [
		MASK_OUT, err3, float(FileAccess.get_size(MASK_OUT)) / 1048576.0])
	var mesh := _build_mesh()
	var err2 := ResourceSaver.save(mesh, MESH_OUT)
	print("[terr] 网格 %s err=%d (%.2f MB)" % [
		MESH_OUT, err2, float(FileAccess.get_size(MESH_OUT)) / 1048576.0])


## 多源 BFS 距离场：out[k] = k 到最近的"src[k]==1"的格数，只算 band 以内。
## 存成整数是为了掩码里能双线性插值出亚格精度——路面边界不再是 2 m 的台阶。
func _distance_field(src: PackedByteArray, out: PackedInt32Array, band: int) -> void:
	out.fill(-1)
	var queue := PackedInt32Array()
	for k in range(src.size()):
		if src[k] == 1:
			out[k] = 0
			queue.append(k)
	var head := 0
	while head < queue.size():
		var k: int = queue[head]
		head += 1
		var d: int = out[k]
		if d >= band:
			continue
		var i: int = k % _nx
		var j: int = k / _nx
		for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ni: int = i + (dir as Vector2i).x
			var nj: int = j + (dir as Vector2i).y
			if ni < 0 or nj < 0 or ni >= _nx or nj >= _nz:
				continue
			var nk: int = ni + nj * _nx
			if out[nk] != -1:
				continue
			out[nk] = d + 1
			queue.append(nk)


func _road_distance() -> void:
	_distance_field(_road, _road_dist, ROAD_BAND)


func _built_distance() -> void:
	_distance_field(_built, _built_dist, int(ceil(_built_band_m / CELL)) + 1)


# ---------- 地表掩码 ----------

## 1 m 一个纹素的地表分类图。高度场只有 2 m，但分类不该被它绑住：
## 这里按世界坐标重新采样高度 / 坡度 / 距离场（都做双线性），再叠自己的噪声，
## 于是草与土的边界、路缘、建筑夯实土都能有 1 m 以内的形状，而不是 2 m 的方块。
func _build_mask() -> Resource:
	var t0 := Time.get_ticks_msec()
	var mx: int = int(round((X1 - X0) / MASK_CELL)) + 1
	var mz: int = int(round((Z1 - Z0) / MASK_CELL)) + 1
	var img := Image.create(mx, mz, false, Image.FORMAT_RGBA8)
	# 四张噪声：大斑块、中频草量、边界抖动、荒野度
	var n_patch := _noise_of(1.0 / 26.0, 1337)
	var n_grass := _noise_of(1.0 / 9.0, 5150)
	var n_edge := _noise_of(1.0 / 6.0, 24680)
	var n_wild := _noise_of(1.0 / 60.0, 97531)
	var band_road_m: float = float(ROAD_BAND) * CELL
	var stats := [0.0, 0.0, 0.0, 0.0]
	for pj in range(mz):
		for pi in range(mx):
			var wx: float = X0 + float(pi) * MASK_CELL
			var wz: float = Z0 + float(pj) * MASK_CELL
			var gi: float = (wx - X0) / CELL
			var gj: float = (wz - Z0) / CELL
			var h: float = _sample_grid(_h, gi, gj)
			var slope: float = _slope_at(gi, gj)
			var jit: float = n_edge.get_noise_2d(wx, wz) * EDGE_JITTER
			# --- 路面 / 路肩：距离场插值出亚格距离，抖动让路缘不是直线 ---
			var d_road: float = _sample_i(_road_dist, gi, gj) * CELL
			var road_w: float = 0.0
			if d_road < 0.5:
				road_w = 1.0
			elif d_road < band_road_m + EDGE_JITTER:
				road_w = clampf(1.0 - (d_road - 0.5 + jit) / band_road_m, 0.0, 1.0)
				road_w *= road_w
			# --- 建筑裙边夯实土 ---
			var d_built: float = _sample_i(_built_dist, gi, gj) * CELL
			var built_w: float = 0.0
			if d_built < 0.5:
				built_w = 1.0
			elif d_built < _built_band_m + EDGE_JITTER:
				built_w = clampf(1.0 - (d_built - 0.5 + jit * 0.6) / _built_band_m, 0.0, 1.0)
			# --- 草量：大斑块定"这片是草还是土"，中频加水印，坡度 / 高度再削一刀 ---
			var patch: float = clampf(0.52 + n_patch.get_noise_2d(wx, wz) * 0.72, 0.0, 1.0)
			var fine: float = clampf(0.5 + n_grass.get_noise_2d(wx, wz) * 0.55, 0.0, 1.0)
			var wild: float = clampf(float(maxi(_nearest_i(_dist, gi, gj), 0)) / float(WILD_CELLS),
				0.0, 1.0)
			# 系数是调出来的：自然地面里草占七成、裸土三成，太满会糊成一张绿毯
			var g: float = clampf(patch * 0.78 + fine * 0.58 + 0.02, 0.0, 1.0)
			g *= 1.0 - clampf(slope * 1.9, 0.0, 0.85)
			g *= 1.0 - clampf((h - 5.0) / 7.0, 0.0, 0.55)
			g *= 1.0 - wild * 0.25 * (0.4 + 0.6 * n_wild.get_noise_2d(wx, wz))
			g *= 1.0 - clampf((-1.0 - h) / 3.0, 0.0, 0.7)
			# --- 湿泥：低洼 + 噪声，别整片糊 ---
			var mud: float = clampf((-1.2 - h) / 2.8, 0.0, 1.0)
			mud *= clampf(0.35 + n_grass.get_noise_2d(wx * 0.7, wz * 0.7) * 0.8, 0.0, 1.0)
			# 归一化：四类加起来不超过 1，剩下的留给裸土
			var rest: float = maxf(0.0, 1.0 - road_w - built_w)
			g *= rest
			mud *= rest
			img.set_pixel(pi, pj, Color(road_w, built_w, g, mud))
			stats[0] += road_w
			stats[1] += built_w
			stats[2] += g
			stats[3] += mud
	var total: float = float(mx * mz)
	print("[terr] 掩码 %dx%d 覆盖 路面 %.0f%% 夯实土 %.0f%% 草 %.0f%% 泥 %.0f%% 余下裸土 %.0f%% (%.1fs)" % [
		mx, mz, 100.0 * stats[0] / total, 100.0 * stats[1] / total,
		100.0 * stats[2] / total, 100.0 * stats[3] / total,
		100.0 * maxf(0.0, total - stats[0] - stats[1] - stats[2] - stats[3]) / total,
		(Time.get_ticks_msec() - t0) / 1000.0])
	return TERRAIN_MASK.new(img, Vector2(X0, Z0),
		Vector2(float(mx - 1) * MASK_CELL, float(mz - 1) * MASK_CELL), MASK_CELL)


func _noise_of(freq: float, seed: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.seed = seed
	return n


## 双线性取高度场（浮点坐标，单位=格）
func _sample_grid(arr: PackedFloat32Array, gi: float, gj: float) -> float:
	var i0: int = clampi(int(floor(gi)), 0, _nx - 1)
	var j0: int = clampi(int(floor(gj)), 0, _nz - 1)
	var i1: int = mini(i0 + 1, _nx - 1)
	var j1: int = mini(j0 + 1, _nz - 1)
	var fx: float = clampf(gi - float(i0), 0.0, 1.0)
	var fz: float = clampf(gj - float(j0), 0.0, 1.0)
	var a: float = arr[i0 + j0 * _nx]
	var b: float = arr[i1 + j0 * _nx]
	var c: float = arr[i0 + j1 * _nx]
	var d: float = arr[i1 + j1 * _nx]
	if is_nan(a) or is_nan(b) or is_nan(c) or is_nan(d):
		var vals := PackedFloat32Array([a, b, c, d])
		var v: float = 0.0
		var n := 0
		for vv in vals:
			if not is_nan(vv):
				v += vv
				n += 1
		return v / float(maxi(n, 1))
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


## 双线性取整数距离场。距离场只算到 band，外面是 -1：把它当成 band+1 才不会插出 0
func _sample_i(arr: PackedInt32Array, gi: float, gj: float) -> float:
	var i0: int = clampi(int(floor(gi)), 0, _nx - 1)
	var j0: int = clampi(int(floor(gj)), 0, _nz - 1)
	var i1: int = mini(i0 + 1, _nx - 1)
	var j1: int = mini(j0 + 1, _nz - 1)
	var fx: float = clampf(gi - float(i0), 0.0, 1.0)
	var fz: float = clampf(gj - float(j0), 0.0, 1.0)
	var far: float = 1e6
	var vals: Array[float] = []
	for p in [Vector2i(i0, j0), Vector2i(i1, j0), Vector2i(i0, j1), Vector2i(i1, j1)]:
		var v: int = arr[(p as Vector2i).x + (p as Vector2i).y * _nx]
		vals.append(far if v < 0 else float(v))
	return lerpf(lerpf(vals[0], vals[1], fx), lerpf(vals[2], vals[3], fx), fz)


func _nearest_i(arr: PackedInt32Array, gi: float, gj: float) -> int:
	var i0: int = clampi(int(round(gi)), 0, _nx - 1)
	var j0: int = clampi(int(round(gj)), 0, _nz - 1)
	return arr[i0 + j0 * _nx]


## 掩码用的坡度：直接查高度场的梯度，和网格顶点法线同一套算法
func _slope_at(gi: float, gj: float) -> float:
	var hl: float = _sample_grid(_h, gi - 1.0, gj)
	var hr: float = _sample_grid(_h, gi + 1.0, gj)
	var hd: float = _sample_grid(_h, gi, gj - 1.0)
	var hu: float = _sample_grid(_h, gi, gj + 1.0)
	var n := Vector3(-(hr - hl) / (2.0 * CELL), 1.0, -(hu - hd) / (2.0 * CELL)).normalized()
	return 1.0 - clampf(n.y, 0.0, 1.0)


## 遮蔽：往 AO_DIRS 个方向、AO_RADII 三档距离看出去，坡度越高挡得越狠。
## 只影响明暗不影响几何，所以 2 m 精度完全够用——这是低频的"这处洼不洼"。
func _occlusion(i: int, j: int) -> float:
	var h: float = _h[i + j * _nx]
	if is_nan(h):
		return 1.0
	var occ := 0.0
	var wsum := 0.0
	for r in AO_RADII:
		var rr: int = int(r)
		var w: float = 1.0 / float(rr)
		for d in range(AO_DIRS):
			var ang: float = TAU * float(d) / float(AO_DIRS) + 0.3927
			var ai: int = i + int(round(cos(ang) * float(rr)))
			var aj: int = j + int(round(sin(ang) * float(rr)))
			if ai < 0 or aj < 0 or ai >= _nx or aj >= _nz:
				continue
			var hn: float = _h[ai + aj * _nx]
			if is_nan(hn):
				continue
			var rise: float = (hn - h) / (float(rr) * CELL)
			occ += clampf(rise * AO_GAIN, 0.0, 1.0) * w
			wsum += w
	if wsum <= 0.0:
		return 1.0
	return clampf(1.0 - occ / wsum, AO_FLOOR, 1.0)


func _build_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	verts.resize(_h.size())
	var normals := PackedVector3Array()
	normals.resize(_h.size())
	var colors := PackedColorArray()
	colors.resize(_h.size())
	for j in range(_nz):
		for i in range(_nx):
			var k: int = i + j * _nx
			verts[k] = Vector3(X0 + float(i) * CELL, _h[k], Z0 + float(j) * CELL)
			var hl: float = _h[maxi(i - 1, 0) + j * _nx]
			var hr: float = _h[mini(i + 1, _nx - 1) + j * _nx]
			var hd: float = _h[i + maxi(j - 1, 0) * _nx]
			var hu: float = _h[i + mini(j + 1, _nz - 1) * _nx]
			var grad := Vector3(-(hr - hl) / (2.0 * CELL), 1.0, -(hu - hd) / (2.0 * CELL))
			normals[k] = grad.normalized()
			# 顶点色只存遮蔽：分类已经烘进 1 m 的掩码贴图，这里再算一遍纯属浪费
			var ao: float = _occlusion(i, j)
			colors[k] = Color(ao, ao, ao, ao)
	var idx := PackedInt32Array()
	idx.resize((_nx - 1) * (_nz - 1) * 6)
	var t := 0
	for j in range(_nz - 1):
		for i in range(_nx - 1):
			var a: int = i + j * _nx
			var b: int = a + 1
			var c: int = a + _nx
			var d: int = c + 1
			idx[t] = a
			# 从 +Y 往下看要成正面：a=(x,z) b=(x+1,z) c=(x,z+1) 这个方向才是正面，
			# 反过来写会被背面剔除，地形整块看不见（碰撞照常，所以很容易漏掉）
			idx[t + 1] = b
			idx[t + 2] = c
			idx[t + 3] = b
			idx[t + 4] = d
			idx[t + 5] = c
			t += 6
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	print("[terr] 网格: %d 顶点 %d 三角面" % [_h.size(), idx.size() / 3])
	return mesh


# ---------- 物理空间 ----------

func _build_space(meshes: Array[MeshInstance3D], base: Transform3D) -> void:
	var shape_of: Dictionary = {}
	var added := 0
	for m in meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		if maxf(ab.size.x, maxf(ab.size.y, ab.size.z)) < MIN_FOOTPRINT:
			continue
		var key := mesh.get_instance_id()
		if not shape_of.has(key):
			var faces := PackedVector3Array()
			_append_triangles(mesh, Transform3D.IDENTITY, faces)
			if faces.size() < 3:
				shape_of[key] = null
				continue
			var sh := ConcavePolygonShape3D.new()
			sh.backface_collision = true
			sh.set_faces(faces)
			shape_of[key] = sh
			_shapes.append(sh)
		var s: Shape3D = shape_of[key] as Shape3D
		if s == null:
			continue
		var b := PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
		PhysicsServer3D.body_set_space(b, _space)
		PhysicsServer3D.body_add_shape(b, s.get_rid(), xf, false)
		_bodies.append(b)
		added += 1
	print("[terr] 物理空间: %d 个刚体 / %d 份 trimesh" % [added, _shapes.size()])


func _append_triangles(mesh: Mesh, xf: Transform3D, out: PackedVector3Array) -> void:
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null or verts.is_empty():
			continue
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx != null and idx.size() >= 3:
			var i := 0
			while i + 2 < idx.size():
				out.append(xf * verts[idx[i]])
				out.append(xf * verts[idx[i + 1]])
				out.append(xf * verts[idx[i + 2]])
				i += 3
		elif verts.size() >= 3:
			var j := 0
			while j + 2 < verts.size():
				out.append(xf * verts[j])
				out.append(xf * verts[j + 1])
				out.append(xf * verts[j + 2])
				j += 3


func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		_collect(c, out)


func _free_space() -> void:
	for b in _bodies:
		PhysicsServer3D.free_rid(b)
	_bodies.clear()
	if _space.is_valid():
		PhysicsServer3D.free_rid(_space)
		_space = RID()
