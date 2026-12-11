extends SceneTree
## 把 unity_level34.tscn 烘焙成两层：
##   1) level34_render.scn     —— 按唯一网格分组的 MultiMesh
##   2) level34_collision.scn  —— trimesh 静态碰撞 + 自动探测的出生点
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/bake_level.gd
##
## 碰撞语义（2026-10 修订）：
##   关卡里 18075 个网格不区分用途。旧版把它们全部烘成实体，结果门扇、
##   Unity 隐形碰撞代理（Col_* / Trigger / FowBlock）、花盆沙发这类道具
##   统统变成墙：建筑进不去，地图里到处是空气墙。现在只给"结构"烘焙碰撞：
##     - EXCLUDE_RE   : 隐形代理一律排除（优先级最高，压过 NAME_PATTERN）
##     - DOOR/WINDOW  : 装饰件，不参与碰撞
##     - NAME_PATTERN : 结构类名字才烘焙；非结构但体量 >= BIG_PROP_FOOTPRINT
##                      的大件（车厢、水箱、车）也保留
##   门扇不参与碰撞还不够：这关的墙体本身没有门洞，门只是贴上去的装饰件。
##   所以再按每扇门生成一个 prism，把落在 prism 里的三角从墙体上剔除（开门洞）；
##   只有门洞两侧都能站住脚时才开，避免开出通向虚空的洞。
##
## 注意：自建物理空间要跑过几帧之后射线才命中，所以出生点探测和门洞校验
## 都放在 _physics_process 里做；留在 _initialize 里会静默产出假的出生点。
##
## 多图拼接（2026-10）：关卡不再只有一张，world_tiles.gd 里列着每张图的
## 场景与世界平移量。这里把每张图实例化后先把平移量烘进每个网格的局部
## 变换（_base 保持单位矩阵），后面渲染 / 碰撞 / AABB / 门洞开凿全都在世界
## 坐标里跑，不需要各自再记一次偏移。共享网格（672 个 obj 两张图都用）会
## 按 mesh 实例 id 自动合并成同一个 MultiMesh 组。
## 用 preload 而不是 class_name：脚本刚建时全局类缓存可能还没刷新
const WORLD_TILES := preload("res://games/duckov/scripts/world_tiles.gd")
const RENDER_OUT := "res://games/duckov/scenes/world_render.scn"
const COLLISION_OUT := "res://games/duckov/scenes/world_collision.scn"
const COLLISION_SCRIPT := "res://games/duckov/scripts/level_collision.gd"

const CHUNK_SIZE := 128.0
const TRI_BUDGET := 1000000
## 结构类：只有这些名字的网格才配拥有碰撞（另见 EXCLUDE_RE / BIG_PROP_FOOTPRINT）
## 注意：不要在这里放 room——Bedroom / LivingRoom 全是家具，会把床和书架当墙烤进去。
const NAME_PATTERN := "(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof"
## 隐形代理 / 触发盒 / 遮挡体：一律不参与碰撞，优先级高于 NAME_PATTERN
const EXCLUDE_RE := "(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)"
## 门 / 窗：装饰件，不参与碰撞；门的位置用来开凿门洞
## 必须整词匹配：写成 "door" 会把 Indoors / Bedroom（含 door 子串）全误判成门。
const DOOR_RE := "(?i)(^|[^a-z])(door|gate|shutter)"
const WINDOW_RE := "(?i)window|windnow|glass|blinds|curtain"
const MIN_FOOTPRINT := 1.0
const BIG_FOOTPRINT := 8.0
const MIN_COLLISION_FOOTPRINT := 0.15
## 非结构类里，只有体量够大的（车厢、水箱、车）才保留碰撞
const BIG_PROP_FOOTPRINT := 3.0
## 参与射线（出生点 / 门洞校验）的网格最小体量
const RAYCAST_FOOTPRINT := 1.0
# ---------- 门洞开凿 ----------
## 门扇宽度。实测有 0.42 m 的窄门（拖车房）和 4.3 m 的双开门，
## 卡得太紧会把真门整扇漏掉 —— 漏掉的门就是"看得见出口却出不去"。
## 上限放到 7 m：关卡里有 4.67 m 的石门（Stone_Door）和 6 m 的
## Accelerate_Door1，都是真的能走的门洞，按 4.5 卡掉就是"出口焊死"。
const DOOR_MIN_W := 0.4
const DOOR_MAX_W := 7.0
const DOOR_MIN_H := 1.2
## 石门 / 破门 6.5~7 m 高，按 4 m 卡掉同样开不出洞
const DOOR_MAX_H := 8.0
## 门扇厚度上限。门扇本身很薄，但转过 45° 之后世界 AABB 会被撑成
## √2 倍（1.0 m 的门变成 1.41 m），1.2 会把所有斜着放的门全否掉。
## 再放宽到 2.6：SM_Door_01_2_2 这类双层门框的世界厚度有 2.38。
const DOOR_MAX_T := 2.6
const CARVE_MIN_W := 1.4
const CARVE_W_PAD := 0.35
const CARVE_H := 2.5
## prism 底比门坎高一点，免得把门槛处的地板一起切掉
const CARVE_BOTTOM := 0.1
## 洞底再往下挖这么多：门扇网格的 AABB 常常比真正的地面高一截（门槛 / 抬高地基 /
## 门楣被当成了地面），只挖到"门扇底 - 0.45"会在洞口留下齐膝高的一道墙，
## 视觉上门开着，胶囊的底部却照样卡在上面。地板是水平三角，法线判据会保住它，
## 所以往下多挖是安全的。
const CARVE_UNDER := 1.0
## prism 沿法线向外多切这么多（单侧），保证切穿墙体。
## 墙常常比门扇厚得多（双层墙 / 带门框），0.5 m 切不透，实测留 1.0 m 才够。
## 再往上加是因为门扇网格经常压根不在墙面上（往里往外偏半米到一米），
## 1.0 m 开出来的洞擦不到墙：视觉上门开着，胶囊照样撞在那一层上。
## 体检（tools/door_probe.gd）实测 1.0 时洞外 0.6 m 处还有 54 扇门被墙挡着。
## 再放宽到 2.4：体检实测 1.6 时门中心线外 1.8~2.3 m 仍有一层墙没切到
## （双层墙 / 门框外再砌一层 / 门口紧贴的隔壁墙），门看着开着，人还是出不去。
const CARVE_PAD := 1.6
## 开凿时"哪片算地板"的容差：顶面不高于门口落脚面这么多就当地板留着，
## 再高的（门槛、门楣、抬高地板、斜屋檐）一律开掉。
const CARVE_KEEP_FLOOR := 0.25
## 门洞两侧落脚面的高差上限（米）。烘焙空间里没有地形高度场，门外是野地的门
## 两侧都探不到地面；带台阶的门两侧又会差出一两米。原来硬卡 1.5 m 太紧，
## 把带台阶的真门整片焊死，正是“看得见出口出不去”。
const MAX_DOOR_STEP := 3.0
const PRISM_CELL := 8.0
## 开凿前把"碰到门洞"的大三角递归细分到这个尺度以下，否则整面墙就两个三角，
## 质心全在洞外，一刀也开不出来。
## 开凿尺寸上限：加油站 21 m 宽的车行开口、旋转后 AABB 被撑到 22 m 的破石门，
## 人其实只需要一个两米多宽、两米半高的洞，按上限截断照样开。
const CARVE_W_MAX := 3.2
const CARVE_H_MAX := 4.0
const CARVE_T_MAX := 8.0
const CARVE_MAX_EDGE := 0.5
const CARVE_MAX_DEPTH := 6
## 门扇绕铰链转：闭合时能扫到的那一段才是真正的门框。
## 门扇网格的局部原点常常就落在铰链上（商店那对左右双开门正是如此），
## 于是"铰链 + 门扇真实宽度"就能还原门框，不用拿世界 AABB 去猜。
## 世界 AABB 做不到这件事：半开的叶片沿墙方向被压扁、中心还往外偏，
## 照它开出来的洞比门框宽出一米，正好犁掉旁边好端端的墙。
const HINGE_PAD := 0.1
## 单扇门洞至少开这么宽：玩家胶囊直径 0.8 m，留点余量
const HINGE_MIN_W := 1.15
## 局部原点离门扇最近一端的距离小于这个比例，才认定原点在铰链上
const HINGE_END_RATIO := 0.25

# ---------- 渲染层开洞 ----------
## 碰撞层开了洞、渲染层没开，就是"看得见的墙走不过去 / 走得过去却画着墙"。
## 所以渲染层按同一批盒子再开一遍，画面跟碰撞才对得上。
## 只在"墙上本来没有洞"的盒子上动刀（src != hole）：美术已经做好门洞的墙
## 再削一遍只会把门框削掉。
const RENDER_CARVE_RE := "(?i)wall|build|house|roof"
## 地面类一律不碰：在门口的地上开个洞，画面上就是一块黑洞
const RENDER_CARVE_SKIP_RE := "(?i)terrain|road|ground|floor|plat|bridge|stair|step"
## 画面上的洞只开到门楣：碰撞要留出胶囊高度（2.5 m），画面上开那么高
## 门楣上方会露出一条一米高的透空
const RENDER_CARVE_H_PAD := 0.12
## 碰撞层为了切穿双层墙 / 偏移的门框，沿法线两头各外扩 1.6 m（盒子有 4 m 厚）。
## 画面上照搬会把门口周围一米内的东西一起削掉（矮石墙、岗亭顶被削掉大半）。
## 渲染层只按门扇自身厚度留这点余量，够切穿一面墙就停。
const RENDER_CARVE_PAD := 0.6
## 碰撞层 0.5 m 的锯齿边无所谓，画面上太糙，细分到这个尺度
## 0.1 m 太细：一面墙的三角数翻两三倍，烘出来的场景从 2 MB 涨到 47 MB。
## 0.2 m 的锯齿边在这种低模画面上看不出来，代价却小得多。
const RENDER_CARVE_MAX_EDGE := 0.2
const RENDER_CARVE_MAX_DEPTH := 8

# ---------- 门洞盒子：向附近的墙体问路 ----------
## 门扇在 Unity 里常常是歪着摆的（半开的双开门叶片，转 60° 很常见），
## 拿"门自己的世界包围盒短轴"当法线，短轴指向转完之后偶然变短的那一边，
## 跟真正该开的墙一点关系都没有。商店那面 5.3 m 长的隐形豁口就是这么来的：
## 门洞盒子被摆到了顺着墙的方向，沿法线再外扩 ±1.6 m，等于沿着墙犁了一刀。
## 所以改成：先看门周围真实存在的竖直墙面，由它们决定墙朝哪边、豁口开在哪。
## 在门周围这么大的 XZ 范围里收集竖直面
const AXIS_PROBE_R := 2.6
## 竖直面的判据：|n.y| 超过法线长度这个比例就当它是地板 / 天花板
const VFACE_MAX_TILT := 0.55
## 判定"这里到底堵不堵"取的高度带：从门扇底往上 HOLE_BAND_LO ~ +HOLE_BAND_H。
## 只有当这个高度上还横着墙时，才算"这里堵着"；否则就是现成的洞口。
const HOLE_BAND_LO := 0.15
const HOLE_BAND_H := 0.75
## 认出来的"现成洞口"至少这么宽才肯信，超过 HOLE_MAX_W 的按上限截
const HOLE_MIN_W := 0.55
const HOLE_MAX_W := 6.0
## 认到的洞口要落在门附近这么近才算（半开的门扇本体常常已经在洞外了）
const HOLE_NEAR := 1.1
## 只看和门处在同一片墙上的面（通过方向 ± 这么多米），别把对面那堵外墙算进来
const AXIS_THROUGH := 1.2
## 找洞口边缘时，先按这个步长往两侧走，再二分细化
const HOLE_STEP := 0.2
## 单个实例的解包上限：地形那种几十万面的怪物直接跳过
const PROBE_MAX_TRIS := 200000
## 临时开关：DBG_DOOR=某个门节点名时打印它的问路结果
const DBG_DOOR := ""

const SPAWN_CANDIDATES := 400
const SPAWN_NEIGHBOR := 1.2
const SPAWN_MAX_SLOPE := 0.6
const SPAWN_CLEARANCE := 2.2

const PROGRESS := "res://_bake_progress.txt"
## 门洞体检报告：每扇门一个 prism，记录最终盒子 / 两侧落脚面 / 是留是拒
const DOOR_REPORT := "res://_bake_doors.txt"
## 没有碰撞的实例清单（含原因），排查"看得见却撞不上"时直接翻这个文件
const NO_COLLISION_REPORT := "res://_nocollision.txt"
## 开凿账：每个被开门洞削过的实例损失了多少面积
const CARVE_REPORT := "res://_carve.txt"

var _meshes: Array[MeshInstance3D] = []
var _base := Transform3D()
var _space := RID()
var _st: PhysicsDirectSpaceState3D = null
var _temp_bodies: Array[RID] = []
var _temp_shapes: Array[Shape3D] = []
var _frame := 0
var _level_ab := AABB()
## 开凿用的门洞盒子（世界坐标 AABB）
var _prisms: Array[AABB] = []
var _prism_floor: Array[float] = []
## 和 _prisms 一一对应的门网格名，排查"某扇门为什么没开"时直接打印
var _prism_names: Array[String] = []
## 和 _prisms 一一对应的法线轴（true = 法线沿世界 X）。
## 不能拿 prism 盒子的长短轴反推：盒子的"厚"被 CARVE_PAD 外扩过，
## 通常比"宽"长，但宽 4.5 m 的双开门又会反过来 —— 反推时错时不错。
var _prism_axis: Array[bool] = []
## 和 _prisms 一一对应：这一刀是按什么开的
## hole = 照墙上现成的洞口；wall = 用了附近墙面的朝向；guess = 附近没墙，退回包围盒
## hinge = 按门扇铰链还原出来的门框
var _prism_src: Array[String] = []
## 和 _prisms 一一对应的门扇自身高度：渲染层开洞只开到门楣，用得着
var _prism_h: Array[float] = []
## 和 _prisms 一一对应的门扇自身厚度：渲染层的洞按它定进深，不用 CARVE_PAD
var _prism_t: Array[float] = []
## 实例的竖直面清单缓存（见 _vfaces_of），避免同一堵墙被反复解包
var _vface_cache: Dictionary = {}
var _prism_grid: Dictionary = {}
## 渲染层被开过门洞的实例数
var _rcarved := 0
## 最近一次渲染开洞用到的最大盒子 footprint（打日志用）
var _box_w := Vector2.ZERO
var _re_ex: RegEx = null
var _re_struct: RegEx = null
var _re_door: RegEx = null
var _re_win: RegEx = null
var _re_rcarve: RegEx = null
var _re_rskip: RegEx = null
var _prog: FileAccess = null
var _door_log: FileAccess = null
var _nocollision_log: FileAccess = null
var _carve_log: FileAccess = null
## 每个唯一网格的局部三角，只解包一次（开凿会反复用到同一堵墙）
var _face_cache: Dictionary = {}


## 进度写到文件：stdout 被重定向时是缓冲的，进程卡住就什么都看不到
func _mark(s: String) -> void:
	if _prog == null:
		_prog = FileAccess.open(PROGRESS, FileAccess.WRITE)
	if _prog != null:
		_prog.store_line(s)
		_prog.flush()
	print("[bake/进度] " + s)


func _faces_of(mesh: Mesh) -> PackedVector3Array:
	var key := mesh.get_instance_id()
	if _face_cache.has(key):
		return _face_cache[key] as PackedVector3Array
	var faces := PackedVector3Array()
	_append_triangles(mesh, Transform3D.IDENTITY, faces)
	_face_cache[key] = faces
	return faces


## 在世界坐标下按门洞 prism 剔除三角。碰到 prism 的大三角先细分，
## 免得"整面墙两个三角、质心都在洞外"，一刀也开不出门来。
func _carve(faces: PackedVector3Array, prism_idx: Array) -> PackedVector3Array:
	# 门洞底边通常比地面高十几厘米，直接开会在脚踝位置留一条"门槛"把胶囊卡住。
	# 所以开凿盒下探到地面以下；同时只对法线接近水平的三角（墙面）动刀，
	# 地板/天花板三角留着，免得把门口的地板一起开穿。
	var boxes: Array[AABB] = []
	var floors: Array[float] = []
	for i in prism_idx:
		var b: AABB = _prisms[i as int] as AABB
		var bottom: float = minf(b.position.y, _prism_floor[i as int] as float) - CARVE_UNDER
		boxes.append(AABB(
			Vector3(b.position.x, bottom, b.position.z),
			Vector3(b.size.x, b.end.y - bottom, b.size.z)))
		floors.append(_prism_floor[i as int] as float)
	var out := PackedVector3Array()
	var i := 0
	while i + 2 < faces.size():
		_emit_tri(faces[i], faces[i + 1], faces[i + 2], boxes, floors, 0, out)
		i += 3
	return out


func _emit_tri(a: Vector3, b: Vector3, c: Vector3, boxes: Array, floors: Array, depth: int, out: PackedVector3Array) -> void:
	var tab := AABB(a, Vector3.ZERO)
	tab = tab.expand(b)
	tab = tab.expand(c)
	var touch := false
	var touch_i := -1
	for bi in boxes.size():
		if (boxes[bi] as AABB).intersects(tab):
			touch = true
			touch_i = bi
			break
	if not touch:
		_push_tri(a, b, c, out)
		return
	var longest := maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))
	if depth >= CARVE_MAX_DEPTH or longest <= CARVE_MAX_EDGE:
		# 判据：只要这片墙三角碰到了门洞盒子就整片丢掉，不再看质心。
		# 质心判据会在洞口留下一些"质心在盒外、实体压在洞上"的薄片，
		# 视觉上门开着，胶囊却照样撞在这一层上（门洞没开透的那部分就是这么来的）。
		# 地板 / 天花板法线接近垂直，本来要留着，免得开出通向虚空的洞；
		# 但"接近水平"这条判据太宽：门楣、门槛、拖车房抬高的地板（离地 0.9 m）、
		# 斜屋檐都被当成地板留下来，视觉上大门开着，人却卡在齐腰高的那道面上。
		# 所以改成"只有真的踩在门口地面上（顶面不高于门口落脚面）才留"，
		# 其余一律开掉 —— 下面有地形接住，不会掉进虚空。
		var nrm2: Vector3 = (b - a).cross(c - a).normalized()
		var top := maxf(a.y, maxf(b.y, c.y))
		var fl: float = floors[touch_i] as float if touch_i >= 0 else top
		if absf(nrm2.y) >= 0.7 and top <= fl + CARVE_KEEP_FLOOR:
			_push_tri(a, b, c, out)
		return
	var ab := (a + b) * 0.5
	var bc := (b + c) * 0.5
	var ca := (c + a) * 0.5
	_emit_tri(a, ab, ca, boxes, floors, depth + 1, out)
	_emit_tri(ab, b, bc, boxes, floors, depth + 1, out)
	_emit_tri(ca, bc, c, boxes, floors, depth + 1, out)
	_emit_tri(ab, bc, ca, boxes, floors, depth + 1, out)


func _push_tri(a: Vector3, b: Vector3, c: Vector3, out: PackedVector3Array) -> void:
	out.append(a)
	out.append(b)
	out.append(c)


func _initialize() -> void:
	_mark("init start")
	_base = Transform3D.IDENTITY
	for ti in WORLD_TILES.count():
		_load_tile(ti)
	_level_ab = _bounds()
	_mark("meshes=%d" % _meshes.size())
	print("[bake] mesh instances: %d" % _meshes.size())
	print("[bake] level AABB: %s size=%s" % [str(_level_ab), str(_level_ab.size)])
	_re_ex = RegEx.create_from_string(EXCLUDE_RE)
	_re_struct = RegEx.create_from_string(NAME_PATTERN)
	_re_door = RegEx.create_from_string(DOOR_RE)
	_re_win = RegEx.create_from_string(WINDOW_RE)
	_init_space()
	# 渲染层要照门洞盒子开洞，所以门洞必须先算出来
	_build_prisms()
	_mark("prisms done")
	_add_temp_shapes()
	_mark("temp bodies done, 等待物理帧")


## 实例化一张图，把世界平移量烘进每个网格的局部变换后并入 _meshes。
## tscn 里所有 MeshInstance3D 都是根节点的直接子节点（已核对过两张图），
## 所以改子节点的 transform 等价于改 _base，_base 就一直保持单位矩阵：
## 后面 _base * m.transform 的每一处都自动拿到世界坐标。
func _load_tile(index: int) -> void:
	var scene: String = WORLD_TILES.scene_of(index)
	var ps := load(scene) as PackedScene
	if ps == null:
		push_error("无法加载 " + scene)
		quit(1)
		return
	var off: Vector3 = WORLD_TILES.offset_of(index)
	var inst := ps.instantiate()
	inst.transform = Transform3D(Basis(), off) * inst.transform
	root.add_child(inst)
	var tile_meshes: Array[MeshInstance3D] = []
	_collect(inst, tile_meshes)
	var cull := WORLD_TILES.cull_of(index)
	var do_cull: bool = cull.size.x > 0.0 and cull.size.y > 0.0
	var kept := 0
	for m in tile_meshes:
		if do_cull and not cull.has_point(
				Vector2(m.transform.origin.x, m.transform.origin.z)):
			continue
		m.transform = inst.transform * m.transform
		m.set_meta("tile", index)
		_meshes.append(m)
		kept += 1
	root.remove_child(inst)
	print("[bake] tile#%d %-6s 实例 %d / %d  offset=(%.0f, %.0f, %.0f)" % [
		index, WORLD_TILES.name_of(index), kept, tile_meshes.size(),
		off.x, off.y, off.z])


## 自建物理空间要跑过几帧才响应射线查询，所以出生点探测 / 门洞校验都挪到这里。
func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 3:
		return false
	if _st == null:
		_st = PhysicsServer3D.space_get_direct_state(_space)
	if _st == null:
		push_error("[bake] 物理空间拿不到 direct state，射线会全部落空")
		quit(1)
		return true
	_mark("frame=%d 开始校验门洞" % _frame)
	_validate_prisms()
	_mark("门洞校验完成")
	_build_render()
	_mark("render done, 渲染层开洞 %d 个实例" % _rcarved)
	# BAKE_DRY=1 只跑门洞校验就收工，几秒钟出报告，不用等整关烘焙
	if OS.get_environment("BAKE_DRY") == "1":
		print("[bake] BAKE_DRY：跳过碰撞烘焙")
		quit(0)
		return true
	_build_collision(_level_ab)
	_mark("碰撞烘焙完成")
	_free_space()
	_mark("临时体释放完成")
	_verify()
	_mark("verify 完成")
	quit(0)
	return true


# ---------- 渲染层 ----------

func _build_render() -> void:
	const RENDER_SCRIPT := "res://games/duckov/scripts/level_render.gd"
	if _re_rcarve == null:
		_re_rcarve = RegEx.create_from_string(RENDER_CARVE_RE)
		_re_rskip = RegEx.create_from_string(RENDER_CARVE_SKIP_RE)
	var groups: Dictionary = {}
	var meshes_by_id: Dictionary = {}
	var next_key := -1
	for m in _meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = _base * m.transform
		# 开过门洞的墙不能跟同网格的其它副本共享：顶点已经是世界坐标了
		var carved: Mesh = _render_carved(m, mesh, xf)
		var key: int
		if carved != null:
			mesh = carved
			xf = Transform3D.IDENTITY
			key = next_key
			next_key -= 1
		else:
			key = mesh.get_instance_id()
		var list: Array
		if groups.has(key):
			list = groups[key] as Array
		else:
			list = []
			groups[key] = list
			meshes_by_id[key] = mesh
		list.append(xf)

	var out_root := Node3D.new()
	out_root.name = "WorldRender"
	out_root.set_script(load(RENDER_SCRIPT))
	var render := out_root as LevelRender
	var names := PackedStringArray()
	var counts := PackedInt32Array()
	var transforms := PackedFloat32Array()
	var aabbs := PackedFloat32Array()
	var total := 0
	var index := 0
	for key in groups.keys():
		var list: Array = groups[key] as Array
		var mesh: Mesh = meshes_by_id[key] as Mesh
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = list.size()
		var group_ab := AABB()
		var first := true
		for i in range(list.size()):
			var xf := list[i] as Transform3D
			_push_transform(transforms, xf)
			var b: AABB = xf * mesh.get_aabb()
			if first:
				group_ab = b
				first = false
			else:
				group_ab = group_ab.merge(b)
		var node_name := "G%d" % index
		names.append(node_name)
		counts.append(list.size())
		aabbs.append(group_ab.position.x)
		aabbs.append(group_ab.position.y)
		aabbs.append(group_ab.position.z)
		aabbs.append(group_ab.size.x)
		aabbs.append(group_ab.size.y)
		aabbs.append(group_ab.size.z)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = node_name
		mmi.multimesh = mm
		out_root.add_child(mmi)
		mmi.owner = out_root
		total += list.size()
		index += 1

	render.group_names = names
	render.group_counts = counts
	render.instance_transforms = transforms
	render.group_aabbs = aabbs
	_save_scene(out_root, RENDER_OUT)
	print("[bake] render: %d groups, %d instances, %d floats" % [
		groups.size(), total, transforms.size()])


## 渲染层也把门洞开出来。碰撞开了洞而画面没开，玩家就会"撞在看不见的墙上"；
## 反过来画面开洞、碰撞没开，就是现在商店这样"看得见的墙直接走过去"。
## 只切竖直结构（墙 / 楼 / 房 / 顶），地面类跳过；只在"墙上本来没洞"的
## 盒子上动刀，美术已经做好门洞的墙不再削一遍。
## 返回开过洞的世界坐标网格，不需要开洞时返回 null。
func _render_carved(m: MeshInstance3D, mesh: Mesh, xf: Transform3D) -> Mesh:
	if _prisms.is_empty():
		return null
	if _re_rskip.search(m.name) != null or _re_rcarve.search(m.name) == null:
		return null
	var ab: AABB = xf * mesh.get_aabb()
	var near := _prisms_for(ab)
	if near.is_empty():
		return null
	var why: Dictionary = {}
	if not _solid(m, ab, why):
		return null
	var picks: Array = []
	for i in near:
		if (_prism_src[i as int] as String) != "hole":
			picks.append(i)
	if picks.is_empty():
		return null
	var boxes: Array[AABB] = []
	var floors: Array[float] = []
	for i in picks:
		var b: AABB = _prisms[i as int] as AABB
		var bottom: float = minf(b.position.y, _prism_floor[i as int] as float) - CARVE_UNDER
		# 画面上只开到门楣：碰撞洞有 2.5 m 高，照搬到画面上门楣上方会露一条透空
		var top: float = minf(b.end.y, (_prism_h[i as int] as float) + RENDER_CARVE_H_PAD)
		# 进深同理只留门扇厚度 + 余量，别把门口前后一米的东西一起削掉
		# 门扇厚度不能直接用：斜放的大石门 AABB 能撑到 22 m，照它开进深
		# 会把门口前后十米的墙、屋顶、石墙一起削光（实测削掉 82% 的三角）
		var half_t: float = clampf((_prism_t[i as int] as float) * 0.5, 0.35, 1.5) \
			+ RENDER_CARVE_PAD
		var cx: float = b.get_center().x
		var cz: float = b.get_center().z
		var sx: float = half_t if (_prism_axis[i as int] as bool) else b.size.x * 0.5
		var sz: float = b.size.z * 0.5 if (_prism_axis[i as int] as bool) else half_t
		boxes.append(AABB(Vector3(cx - sx, bottom, cz - sz),
			Vector3(sx * 2.0, top - bottom, sz * 2.0)))
		floors.append(_prism_floor[i as int] as float)
		_box_w = Vector2(maxf(_box_w.x, sx * 2.0), maxf(_box_w.y, sz * 2.0))

	var out := ArrayMesh.new()
	var touched := false
	var before_tris := _tri_of(mesh)
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null or verts.is_empty():
			continue
		var nrms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array
		var idxs: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		var n: int = idxs.size() if (idxs != null and idxs.size() >= 3) else verts.size()
		var dst := {"v": PackedVector3Array(), "n": PackedVector3Array(), "uv": PackedVector2Array()}
		var p := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
		var nn := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
		var uu := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
		var k := 0
		while k + 2 < n:
			var i0: int = (idxs[k] if idxs != null else k) as int
			var i1: int = (idxs[k + 1] if idxs != null else k + 1) as int
			var i2: int = (idxs[k + 2] if idxs != null else k + 2) as int
			k += 3
			p[0] = xf * verts[i0]
			p[1] = xf * verts[i1]
			p[2] = xf * verts[i2]
			var fn: Vector3 = (p[1] - p[0]).cross(p[2] - p[0]).normalized()
			for q in range(3):
				var vi: int = [i0, i1, i2][q] as int
				if nrms != null and nrms.size() > vi:
					nn[q] = (xf.basis * nrms[vi]).normalized()
				else:
					nn[q] = fn
				uu[q] = uvs[vi] if (uvs != null and uvs.size() > vi) else Vector2.ZERO
			_emit_attr(p, nn, uu, boxes, floors, 0, dst)
		var kept: PackedVector3Array = dst["v"] as PackedVector3Array
		if kept.is_empty():
			continue
		# 细分会把共享顶点复制得到处都是，重新焊接成带索引的网格，
		# 文件体积和显存都能省下两三倍
		var welded: Array = _weld(kept, dst["n"] as PackedVector3Array, dst["uv"] as PackedVector2Array)
		var packed: Array = []
		packed.resize(Mesh.ARRAY_MAX)
		packed[Mesh.ARRAY_VERTEX] = welded[0] as PackedVector3Array
		packed[Mesh.ARRAY_NORMAL] = welded[1] as PackedVector3Array
		packed[Mesh.ARRAY_TEX_UV] = welded[2] as PackedVector2Array
		packed[Mesh.ARRAY_INDEX] = welded[3] as PackedInt32Array
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, packed)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
		touched = true
	if not touched:
		return null
	# 材质库是按网格文件名查的，运行时生成的网格没有 resource_path，
	# 把原网格的路径记下来，level_render.gd 才能照旧取到材质
	out.set_meta("mat_key", mesh.resource_path)
	var out_tris := 0
	for s in range(out.get_surface_count()):
		out_tris += _tri_of_mesh(out, s)
	_rcarved += 1
	print("[bake/render] 开洞 %s: 盒子 %d 个, 最大 %.2fx%.2f m, 三角 %d -> %d" % [
		m.name, boxes.size(), _box_w.x, _box_w.y, before_tris, out_tris])
	if OS.get_environment("RENDER_DBG") != "" and m.name.contains(OS.get_environment("RENDER_DBG")):
		for bi in boxes.size():
			var bb: AABB = boxes[bi] as AABB
			print("    box[%d] x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f] floor=%.2f" % [
				bi, bb.position.x, bb.end.x, bb.position.y, bb.end.y,
				bb.position.z, bb.end.z, floors[bi] as float])
		var pa: AABB = _prisms[picks[0] as int] as AABB
		print("    碰撞盒 x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f] src=%s" % [
			pa.position.x, pa.end.x, pa.position.y, pa.end.y, pa.position.z, pa.end.z,
			_prism_src[picks[0] as int] as String])
	return out


## 把非索引三角按 (位置, 法线, UV) 焊接成索引网格。
## 量化到毫米 / 万分之一 UV：这个精度下的顶点本来就该合并，
## 画面上看不出差别，但顶点数能降到三分之一。
func _weld(v: PackedVector3Array, n: PackedVector3Array, u: PackedVector2Array) -> Array:
	var map: Dictionary = {}
	var ov := PackedVector3Array()
	var on := PackedVector3Array()
	var ou := PackedVector2Array()
	var oi := PackedInt32Array()
	oi.resize(v.size())
	for i in range(v.size()):
		var k := "%d,%d,%d,%d,%d,%d,%d,%d" % [
			int(round(v[i].x * 1000.0)), int(round(v[i].y * 1000.0)), int(round(v[i].z * 1000.0)),
			int(round(n[i].x * 1000.0)), int(round(n[i].y * 1000.0)), int(round(n[i].z * 1000.0)),
			int(round(u[i].x * 10000.0)), int(round(u[i].y * 10000.0))]
		var at: int
		if map.has(k):
			at = map[k] as int
		else:
			at = ov.size()
			map[k] = at
			ov.append(v[i])
			on.append(n[i])
			ou.append(u[i])
		oi[i] = at
	return [ov, on, ou, oi]


## 带法线 / UV 的门洞开凿。判据跟碰撞层的 _emit_tri 完全一致，
## 两个层才会开出一模一样的洞；区别只在细分更细，画面上的洞口边缘才干净。
func _emit_attr(p: PackedVector3Array, n: PackedVector3Array, u: PackedVector2Array,
		boxes: Array, floors: Array, depth: int, dst: Dictionary) -> void:
	var tab := AABB(p[0], Vector3.ZERO)
	tab = tab.expand(p[1])
	tab = tab.expand(p[2])
	var touch := false
	var touch_i := -1
	for bi in boxes.size():
		if (boxes[bi] as AABB).intersects(tab):
			touch = true
			touch_i = bi
			break
	if not touch:
		_push_attr(p, n, u, dst)
		return
	var longest := maxf(p[0].distance_to(p[1]), maxf(p[1].distance_to(p[2]), p[2].distance_to(p[0])))
	if depth >= RENDER_CARVE_MAX_DEPTH or longest <= RENDER_CARVE_MAX_EDGE:
		# 跟碰撞层同一条规则：只有真的踩在门口地面上的水平面才留着
		var nrm2: Vector3 = (p[1] - p[0]).cross(p[2] - p[0]).normalized()
		var top := maxf(p[0].y, maxf(p[1].y, p[2].y))
		var fl: float = floors[touch_i] as float if touch_i >= 0 else top
		if absf(nrm2.y) >= 0.7 and top <= fl + CARVE_KEEP_FLOOR:
			_push_attr(p, n, u, dst)
		return
	var ab := (p[0] + p[1]) * 0.5
	var bc := (p[1] + p[2]) * 0.5
	var ca := (p[2] + p[0]) * 0.5
	var nab := (n[0] + n[1]) * 0.5
	var nbc := (n[1] + n[2]) * 0.5
	var nca := (n[2] + n[0]) * 0.5
	var uab := (u[0] + u[1]) * 0.5
	var ubc := (u[1] + u[2]) * 0.5
	var uca := (u[2] + u[0]) * 0.5
	_split_attr(p[0], ab, ca, n[0], nab, nca, u[0], uab, uca, boxes, floors, depth, dst)
	_split_attr(ab, p[1], bc, nab, n[1], nbc, uab, u[1], ubc, boxes, floors, depth, dst)
	_split_attr(ca, bc, p[2], nca, nbc, n[2], uca, ubc, u[2], boxes, floors, depth, dst)
	_split_attr(ab, bc, ca, nab, nbc, nca, uab, ubc, uca, boxes, floors, depth, dst)


func _split_attr(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
		ua: Vector2, ub: Vector2, uc: Vector2, boxes: Array, floors: Array,
		depth: int, dst: Dictionary) -> void:
	var p := PackedVector3Array([a, b, c])
	var n := PackedVector3Array([na, nb, nc])
	var u := PackedVector2Array([ua, ub, uc])
	_emit_attr(p, n, u, boxes, floors, depth + 1, dst)


func _push_attr(p: PackedVector3Array, n: PackedVector3Array, u: PackedVector2Array,
		dst: Dictionary) -> void:
	var dv: PackedVector3Array = dst["v"] as PackedVector3Array
	var dn: PackedVector3Array = dst["n"] as PackedVector3Array
	var du: PackedVector2Array = dst["uv"] as PackedVector2Array
	dv.append(p[0]); dv.append(p[1]); dv.append(p[2])
	dn.append(n[0]); dn.append(n[1]); dn.append(n[2])
	du.append(u[0]); du.append(u[1]); du.append(u[2])
	dst["v"] = dv
	dst["n"] = dn
	dst["uv"] = du


func _tri_of_mesh(mesh: Mesh, s: int) -> int:
	var arrays: Array = mesh.surface_get_arrays(s)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	return verts.size() / 3 if verts != null else 0


func _cmp_cand(a: Dictionary, b: Dictionary) -> bool:
	var na: bool = a["named"]
	var nb: bool = b["named"]
	if na != nb:
		return na
	var fa: float = a["fp"]
	var fb: float = b["fp"]
	return fa > fb


func _push_transform(out: PackedFloat32Array, xf: Transform3D) -> void:
	out.append(xf.basis.x.x)
	out.append(xf.basis.x.y)
	out.append(xf.basis.x.z)
	out.append(xf.basis.y.x)
	out.append(xf.basis.y.y)
	out.append(xf.basis.y.z)
	out.append(xf.basis.z.x)
	out.append(xf.basis.z.y)
	out.append(xf.basis.z.z)
	out.append(xf.origin.x)
	out.append(xf.origin.y)
	out.append(xf.origin.z)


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


# ---------- 门洞 prism ----------

## 每个"看起来像门"的网格生成一个世界坐标 AABB，用来把墙挖穿。
##
## 朝向不再由门自己的包围盒决定（门扇常常是斜着摆的，短轴指向纯属偶然），
## 而是先看 _probe_wall() 从周围墙面上问出来的结果：
##   - 墙的法线轴：盒子"薄"的那一边要对着墙，不能顺着墙犁一道；
##   - 墙上本来就有的洞口：直接用它的横向范围，画面有多宽就开多宽。商店那面
##     墙被刮掉 4.5 m 的碰撞体，就是因为盒子宽 5.3 m、而真洞口只有 1.85 m。
## 周围找不到墙可参考时才退回老办法（按包围盒猜）。
func _build_prisms() -> void:
	var raw := 0
	var with_hole := 0
	var with_hinge := 0
	var no_wall := 0
	for m in _meshes:
		if _re_door.search(m.name) == null:
			continue
		if m.mesh == null:
			continue
		var xf: Transform3D = _base * m.transform
		var ab: AABB = xf * m.mesh.get_aabb()
		var hint := _probe_wall(m.get_instance_id(), ab, m.name)
		var axis_x := ab.size.x <= ab.size.z
		if not hint.is_empty():
			axis_x = hint["axis_x"] as bool
		else:
			no_wall += 1
		var thick: float = ab.size.x if axis_x else ab.size.z
		var width: float = ab.size.z if axis_x else ab.size.x
		var mid: float = ab.get_center().z if axis_x else ab.get_center().x
		var hole := false
		var hinge := false
		var span: float = (hint["hi"] as float) - (hint["lo"] as float) if not hint.is_empty() else 0.0
		if span >= HOLE_MIN_W and span <= HOLE_MAX_W:
			width = clampf((hint["hi"] as float) - (hint["lo"] as float), HOLE_MIN_W, HOLE_MAX_W)
			mid = ((hint["lo"] as float) + (hint["hi"] as float)) * 0.5
			hole = true
			with_hole += 1
		else:
			# 墙上没有现成的洞：门扇自己的铰链能还原门框，比世界 AABB 准得多
			var hs := _hinge_span(m.mesh, xf, axis_x)
			if not hs.is_empty():
				width = (hs["hi"] as float) - (hs["lo"] as float) + HINGE_PAD * 2.0
				mid = ((hs["lo"] as float) + (hs["hi"] as float)) * 0.5
				hinge = true
				with_hinge += 1
		var height: float = ab.size.y
		# 太窄 / 太矮的不是能走的门（半截门、柜门），放弃；
		# 超宽 / 超厚 / 超高的只是 AABB 大，按上限截断照样开洞。
		if width < DOOR_MIN_W or height < DOOR_MIN_H:
			_log_nosize(m.name, width, thick, height)
			continue
		raw += 1
		# 现成的洞口是不掺水的精确值，再加 CARVE_W_PAD 会把边上的实墙也带走；
		# 猜出来的宽度才需要留这么些余量。
		var wpad := 0.0 if (hole or hinge) else CARVE_W_PAD
		var wmin := CARVE_MIN_W if not hinge else HINGE_MIN_W
		var w := clampf(width + wpad, wmin, CARVE_W_MAX)
		var h := clampf(maxf(height, CARVE_H), CARVE_H, CARVE_H_MAX)
		var t := clampf(thick + CARVE_PAD * 2.0, CARVE_PAD * 2.0, CARVE_T_MAX)
		var c: Vector3 = ab.get_center()
		var pos := Vector3.ZERO
		var size := Vector3.ZERO
		if axis_x:
			pos = Vector3(c.x - t * 0.5, ab.position.y + CARVE_BOTTOM, mid - w * 0.5)
			size = Vector3(t, h - CARVE_BOTTOM, w)
		else:
			pos = Vector3(mid - w * 0.5, ab.position.y + CARVE_BOTTOM, c.z - t * 0.5)
			size = Vector3(w, h - CARVE_BOTTOM, t)
		_prisms.append(AABB(pos, size))
		_prism_floor.append(ab.position.y)
		_prism_names.append(m.name)
		_prism_axis.append(axis_x)
		_prism_h.append(height)
		_prism_t.append(thick)
		_prism_src.append("hole" if hole else (
			"hinge" if hinge else ("wall" if not hint.is_empty() else "guess")))
		_grid_prism(_prisms.size() - 1, AABB(pos, size))
	print("[bake] door prisms: %d (door 类网格 %d, 照现有洞口开 %d, 按铰链还原 %d, 附近没墙可参考 %d)" % [
		_prisms.size(), raw, with_hole, with_hinge, no_wall])


## 门扇网格的局部原点常常正好落在铰链上（左开 / 右开各一份网格），
## 于是"铰链 + 门扇真实宽度"就能还原门框：叶片闭合时扫过的那一段，
## 正是墙上该开的洞。世界 AABB 还原不了 —— 半开的叶片沿墙方向被压扁，
## 中心还往外偏，照它开出来的洞比门框宽出一米，白白犁掉旁边的实墙。
## 商店那对双开门就是典型：两片叶子各开 60°，AABB 中心被甩到门框外侧，
## 老办法算出 5.3 m 的豁口，按铰链算则是 1.78 m 的真门框。
## 返回沿墙方向的世界区间 {"lo": float, "hi": float}；认不出铰链时返回空字典。
func _hinge_span(mesh: Mesh, xf: Transform3D, axis_x: bool) -> Dictionary:
	var lab: AABB = mesh.get_aabb()
	# 门扇的"宽"是局部 X / Z 里长的那一边，短的那边是门厚
	var wide_x := lab.size.x >= lab.size.z
	var w: float = maxf(lab.size.x, lab.size.z)
	if w < DOOR_MIN_W:
		return {}
	var t0: float = lab.position.x if wide_x else lab.position.z
	var t1: float = lab.end.x if wide_x else lab.end.z
	# 原点要贴着门扇某一端才算铰链；落在叶片中间的是"以中心为原点"的整框门
	var near: float = minf(absf(t0), absf(t1))
	var far: float = maxf(absf(t0), absf(t1))
	if far < 0.05 or near > HINGE_END_RATIO * far:
		return {}
	var dir_local := Vector3(1.0, 0.0, 0.0) if wide_x else Vector3(0.0, 0.0, 1.0)
	if absf(t1) < absf(t0):
		dir_local = -dir_local
	var dir_w: Vector3 = (xf.basis * dir_local).normalized()
	# 沿墙方向的分量决定叶片往哪边扫；几乎垂直说明这扇门根本没贴在墙上
	var s: float = dir_w.z if axis_x else dir_w.x
	if absf(s) < 0.25:
		return {}
	var at: float = xf.origin.z if axis_x else xf.origin.x
	if s > 0.0:
		return {"lo": at, "hi": at + w}
	return {"lo": at - w, "hi": at}


## 一个实例的竖直面按法线轴分成两组缓存：[a,b,c] 三个 Vector3 是一个三角。
## 同一堵墙会被挨着的几扇门反复问到，所以这里按实例缓存一次。
func _vfaces_of(m: MeshInstance3D) -> Dictionary:
	var key := m.get_instance_id()
	if _vface_cache.has(key):
		return _vface_cache[key] as Dictionary
	var xs := PackedVector3Array()
	var zs := PackedVector3Array()
	if m.mesh != null:
		var faces := _faces_of(m.mesh)
		if faces.size() <= PROBE_MAX_TRIS * 3:
			var xf: Transform3D = _base * m.transform
			var i := 0
			while i + 2 < faces.size():
				var a: Vector3 = xf * faces[i]
				var b: Vector3 = xf * faces[i + 1]
				var c: Vector3 = xf * faces[i + 2]
				i += 3
				var nrm: Vector3 = (b - a).cross(c - a)
				if nrm.length() <= 1e-5:
					continue
				# 只要竖着的面：地板 / 天花板不参与"这里是不是墙"的判断
				if absf(nrm.y) > VFACE_MAX_TILT * nrm.length():
					continue
				if absf(nrm.x) >= absf(nrm.z):
					xs.append(a)
					xs.append(b)
					xs.append(c)
				else:
					zs.append(a)
					zs.append(b)
					zs.append(c)
	var out := {"x": xs, "z": zs}
	_vface_cache[key] = out
	return out


## Moller-Trumbore：这条线段有没有穿过这个三角
func _seg_hit_tri(o: Vector3, d: Vector3, a: Vector3, b: Vector3, c: Vector3) -> bool:
	var e1 := b - a
	var e2 := c - a
	var h := d.cross(e2)
	var det := e1.dot(h)
	if absf(det) < 1e-9:
		return false
	var inv := 1.0 / det
	var s := o - a
	var u := inv * s.dot(h)
	if u < 0.0 or u > 1.0:
		return false
	var q := s.cross(e1)
	var v := inv * d.dot(q)
	if v < 0.0 or u + v > 1.0:
		return false
	var t := inv * e2.dot(q)
	return t > 0.0 and t <= 1.0


## 在"沿着墙"的某个位置 ip、某个高度 y 上，顺着穿墙方向打一小段线，
## 看这段墙在这个位置到底是实心还是已经通了。
##
## 这里必须老老实实做三角求交，不能拿面的包围盒投影来判：一整片外墙常常就是
## 两个大斜三角，包围盒横跨整面墙，会把本来存在的洞口彻底糊住。
func _solid_at(tris: PackedVector3Array, axis_x: bool, ip: float, y: float, through: float) -> bool:
	var o: Vector3
	var d: Vector3
	if axis_x:
		o = Vector3(through - AXIS_THROUGH, y, ip)
		d = Vector3(AXIS_THROUGH * 2.0, 0.0, 0.0)
	else:
		o = Vector3(ip, y, through - AXIS_THROUGH)
		d = Vector3(0.0, 0.0, AXIS_THROUGH * 2.0)
	var i := 0
	while i + 2 < tris.size():
		if _seg_hit_tri(o, d, tris[i], tris[i + 1], tris[i + 2]):
			return true
		i += 3
	return false


## 门周围到底有没有墙、墙朝哪边、这扇门的位置上是不是本来就有洞口。
##
## 先按法线轴（X / Z）把门身边 AXIS_PROBE_R 以内的竖直面面积累计起来，多的一边
## 就是这片墙的朝向；再从门的位置开始，沿着墙一格一格试 SMALL step：左右走到
## 撞不动为止，中间这段通着的范围就是墙上现成的洞口。
##
## 返回 {"axis_x": bool, "lo": float, "hi": float, "nx": float, "nz": float}；
## hi <= lo 表示没认出洞口；附近压根没有墙可参考时返回空字典。
func _probe_wall(self_id: int, ab: AABB, who: String = "") -> Dictionary:
	var c: Vector3 = ab.get_center()
	var y_lo := ab.position.y - AXIS_PROBE_R
	var y_hi := minf(c.y + HOLE_BAND_H + HOLE_BAND_LO + 0.6, ab.end.y + 0.3)
	var band_lo := ab.position.y + HOLE_BAND_LO
	var band_hi := band_lo + HOLE_BAND_H
	var probe_y := (band_lo + band_hi) * 0.5
	var area_x := 0.0
	var area_z := 0.0
	var tx := PackedVector3Array()
	var tz := PackedVector3Array()
	for m in _meshes:
		if m.mesh == null or m.get_instance_id() == self_id:
			continue
		# 门 / 窗 / 隐形代理一律不算墙
		if _re_door.search(m.name) != null or _re_win.search(m.name) != null:
			continue
		if _re_ex.search(m.name) != null:
			continue
		var mxf: Transform3D = _base * m.transform
		var mab: AABB = mxf * m.mesh.get_aabb()
		if mab.position.x > c.x + AXIS_PROBE_R or mab.end.x < c.x - AXIS_PROBE_R:
			continue
		if mab.position.z > c.z + AXIS_PROBE_R or mab.end.z < c.z - AXIS_PROBE_R:
			continue
		if mab.position.y > y_hi or mab.end.y < y_lo:
			continue
		var pack := _vfaces_of(m)
		var groups := [pack["x"] as PackedVector3Array, pack["z"] as PackedVector3Array]
		var gi := 0
		for g in groups:
			var arr: PackedVector3Array = g as PackedVector3Array
			var i := 0
			while i + 2 < arr.size():
				var a: Vector3 = arr[i]
				var b: Vector3 = arr[i + 1]
				var cc: Vector3 = arr[i + 2]
				i += 3
				var loy := minf(a.y, minf(b.y, cc.y))
				var hiy := maxf(a.y, maxf(b.y, cc.y))
				if hiy < band_lo or loy > band_hi:
					continue
				if hiy < y_lo or loy > y_hi:
					continue
				var mx := (a.x + b.x + cc.x) / 3.0
				var mz := (a.z + b.z + cc.z) / 3.0
				if absf(mx - c.x) > AXIS_PROBE_R or absf(mz - c.z) > AXIS_PROBE_R:
					continue
				var area := 0.5 * ((b - a).cross(cc - a)).length()
				if gi == 0:
					area_x += area
					tx.append(a)
					tx.append(b)
					tx.append(cc)
				else:
					area_z += area
					tz.append(a)
					tz.append(b)
					tz.append(cc)
			gi += 1
	if maxf(area_x, area_z) <= 0.0:
		return {}
	var axis_x := area_x >= area_z
	var tris: PackedVector3Array = tx if axis_x else tz
	var through_c: float = c.x if axis_x else c.z
	var along_c: float = c.z if axis_x else c.x
	var res := {"axis_x": axis_x, "lo": 0.0, "hi": -1.0, "nx": area_x, "nz": area_z}
	# 沿着墙扫一遍通断。注意不能要求"门自己的位置就是通的"：双开门的叶片常常是
	# 敞开的，本体甩在洞口一侧的实墙前面，洞口在它旁边。
	var steps: int = int(ceil(AXIS_PROBE_R * 2.0 / HOLE_STEP))
	var free_at := PackedByteArray()
	free_at.resize(steps + 1)
	for k in range(steps + 1):
		var p: float = along_c - AXIS_PROBE_R + HOLE_STEP * float(k)
		free_at[k] = 1 if not _solid_at(tris, axis_x, p, probe_y, through_c) else 0
	var run_lo := -1
	for k in range(steps + 2):
		var open_here := k <= steps and free_at[k] == 1
		if open_here and run_lo < 0:
			run_lo = k
		if run_lo < 0 or open_here:
			continue
		_consider_run(res,
			along_c - AXIS_PROBE_R + HOLE_STEP * float(run_lo),
			along_c - AXIS_PROBE_R + HOLE_STEP * float(k - 1),
			along_c)
		run_lo = -1
	var lo := res["lo"] as float
	var hi := res["hi"] as float
	if hi > lo:
		# 二分细化两个边界：0.2 m 的粗步长会让洞口尺寸差出小半米
		var stp := HOLE_STEP
		for _n in range(5):
			stp *= 0.5
			if not _solid_at(tris, axis_x, lo - stp, probe_y, through_c):
				lo -= stp
			if not _solid_at(tris, axis_x, hi + stp, probe_y, through_c):
				hi += stp
		res["lo"] = lo
		res["hi"] = hi
	if DBG_DOOR != "" and who == DBG_DOOR:
		var prof := ""
		for q in range(steps + 1):
			prof += "." if free_at[q] == 1 else "#"
		print("[dbg] %s 轴=%s 面积 X=%.2f Z=%.2f 面 %d 个 洞口 %.2f..%.2f (%.2f m)" % [
			who, "X" if axis_x else "Z", area_x, area_z, tris.size() / 3, lo, hi, hi - lo])
		print("[dbg] 剖面 (%.2f..%.2f, 每格 %.2f m) 门在 %.2f：%s" % [
			along_c - AXIS_PROBE_R, along_c + AXIS_PROBE_R, HOLE_STEP, along_c, prof])
	return res


## 一段连续通着的区间够宽、又离门够近，就记进 res（多条里留离门最近的那条）
func _consider_run(res: Dictionary, lo: float, hi: float, at: float) -> void:
	var w := hi - lo
	if w < HOLE_MIN_W or w > HOLE_MAX_W:
		return
	var d := 0.0
	if at < lo:
		d = lo - at
	elif at > hi:
		d = at - hi
	var best := 1e30
	if res.has("score"):
		best = res["score"] as float
	if d > HOLE_NEAR or d >= best:
		return
	res["lo"] = lo
	res["hi"] = hi
	res["score"] = d

func _grid_prism(idx: int, ab: AABB) -> void:
	var x0 := int(floor(ab.position.x / PRISM_CELL))
	var x1 := int(floor(ab.end.x / PRISM_CELL))
	var z0 := int(floor(ab.position.z / PRISM_CELL))
	var z1 := int(floor(ab.end.z / PRISM_CELL))
	for iz in range(z0, z1 + 1):
		for ix in range(x0, x1 + 1):
			var k := "%d,%d" % [ix, iz]
			if not _prism_grid.has(k):
				_prism_grid[k] = []
			(_prism_grid[k] as Array).append(idx)


## 取出与实例 AABB 相交的 prism（去重）
## 返回 prism 下标，开凿时要连它的地面高度一起用。
func _prisms_for(ab: AABB) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	var x0 := int(floor(ab.position.x / PRISM_CELL))
	var x1 := int(floor(ab.end.x / PRISM_CELL))
	var z0 := int(floor(ab.position.z / PRISM_CELL))
	var z1 := int(floor(ab.end.z / PRISM_CELL))
	for iz in range(z0, z1 + 1):
		for ix in range(x0, x1 + 1):
			var k := "%d,%d" % [ix, iz]
			if not _prism_grid.has(k):
				continue
			for i in (_prism_grid[k] as Array):
				if seen.has(i):
					continue
				seen[i] = true
				if (_prisms[i as int] as AABB).intersects(ab):
					out.append(i as int)
	return out


## 门洞两侧都能站住脚才开洞，否则这个洞会通向虚空。
## 射线必须在物理空间 step 过之后打，所以这里由 _physics_process 调用。
func _validate_prisms() -> void:
	var kept: Array[AABB] = []
	var kept_floor: Array[float] = []
	var kept_names: Array[String] = []
	var kept_axis: Array[bool] = []
	var kept_src: Array[String] = []
	var kept_h: Array[float] = []
	var kept_t: Array[float] = []
	var rejected := 0
	var rejected_names: Array[String] = []
	for idx in _prisms.size():
		var p = _prisms[idx]
		var box: AABB = p as AABB
		var c: Vector3 = box.get_center()
		var axis_x: bool = _prism_axis[idx] as bool
		var n := Vector3(0.0, 0.0, 1.0)
		var thick := box.size.z
		if axis_x:
			n = Vector3(1.0, 0.0, 0.0)
			thick = box.size.x
		# 门扇本身的厚度：prism 的厚 = 门厚 + 两侧外扩，减回去才是真门厚。
		# 写进报告，体检工具拿它算"该探多远"，不用再猜盒子长短轴。
		var dthick: float = maxf(0.1, thick - CARVE_PAD * 2.0)
		var sill: float = box.position.y - CARVE_BOTTOM
		# 沿法线往外扫，两侧都探得到落脚面、且两侧高度差不多（人真的能走过去）才开洞。
		# 不要拿门坎高度当地面基准：门口带台阶、房子整体抬高时会把好门误杀。
		var ya := NAN
		var yb := NAN
		var i := 0
		while i < 28 and (is_nan(ya) or is_nan(yb)):
			# 从门中心 0.25 m 起探：有些门口只有很窄的一级台阶，
			# 起点再往外就会被判成"通向虚空"，好门被白白放弃。
			var d: float = 0.25 + 0.1 * float(i)
			if is_nan(ya):
				ya = _floor_y(c + n * d, sill)
			if is_nan(yb):
				yb = _floor_y(c - n * d, sill)
			i += 1
		# 只有两侧都是虚空（门开在半空）才放弃；单侧探不到地面多半是
		# 门口外挑 / 台阶缺失，开个洞最多是走出去要跳一下，比把门焊死强。
		var yfloor: float = NAN
		if is_nan(ya) and is_nan(yb):
			# 两侧都探不到地面：门外就是野地，玩家其实站在地形上，照样开洞
			yfloor = sill
		elif not is_nan(ya) and not is_nan(yb) and absf(ya - yb) > MAX_DOOR_STEP:
			rejected += 1
			rejected_names.append(_prism_names[idx] as String)
			_log_door(_prism_names[idx] as String, box, ya, yb, false, axis_x, dthick)
			continue
		if is_nan(ya) and not is_nan(yb):
			yfloor = yb
		elif is_nan(yb) and not is_nan(ya):
			yfloor = ya
		elif not is_nan(ya) and not is_nan(yb):
			yfloor = minf(ya, yb)
		kept.append(box)
		kept_floor.append(yfloor)
		kept_names.append(_prism_names[idx] as String)
		kept_axis.append(axis_x)
		kept_src.append(_prism_src[idx] as String)
		kept_h.append(_prism_h[idx] as float)
		kept_t.append(_prism_t[idx] as float)
		_log_door(_prism_names[idx] as String, box, ya, yb, true, axis_x, dthick,
			_prism_src[idx] as String)
	_prisms = kept
	_prism_floor = kept_floor
	_prism_names = kept_names
	_prism_axis = kept_axis
	_prism_src = kept_src
	_prism_h = kept_h
	_prism_t = kept_t
	# prism 变过了，重建网格
	_prism_grid.clear()
	for i in _prisms.size():
		_grid_prism(i, _prisms[i] as AABB)
	print("[bake] prisms: %d 通过地面校验, %d 被拒（有一侧没有落脚面）" % [
		_prisms.size(), rejected])
	for n in rejected_names:
		print("[bake/拒] %s" % n)


## 尺寸没过关、连 prism 都没生成的门，单独记一笔，方便事后放宽阈值。
func _log_nosize(nm: String, w: float, t: float, h: float) -> void:
	if _door_log == null:
		_door_log = FileAccess.open(DOOR_REPORT, FileAccess.WRITE)
	if _door_log == null:
		return
	_door_log.store_line("NOSIZE|%s|%.2f|%.2f|%.2f" % [nm, w, t, h])
	_door_log.flush()


## 门洞体检报告：每扇门的盒子 / 两侧落脚面 / 法线 / 门厚 / 是留是拒，排查用
func _log_door(nm: String, box: AABB, ya: float, yb: float, keep: bool,
		axis_x: bool, dthick: float, src: String = "") -> void:
	if _door_log == null:
		_door_log = FileAccess.open(DOOR_REPORT, FileAccess.WRITE)
	if _door_log == null:
		return
	## 最后一列（src）是后加的，door_probe.gd 只读前 8 列，不会受影响
	_door_log.store_line("%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%.2f|%.2f|%s|%.2f|%s" % [
		"KEEP" if keep else "REJ", nm,
		box.position.x, box.position.y, box.position.z,
		box.size.x, box.size.y, box.size.z, ya, yb,
		"X" if axis_x else "Z", dthick, src])
	_door_log.flush()


## 从门坎上方 1.5 m 往下探 4 m 找落脚面（别打到屋顶上去）

## 三角形面积之和：开凿前后比一下，就知道这一刀到底削掉了多少实体经济
func _area_sum(faces: PackedVector3Array) -> float:
	var sum := 0.0
	var i := 0
	while i + 2 < faces.size():
		sum += 0.5 * ((faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i])).length()
		i += 3
	return sum


## 开凿账：每个被开凿实例记一笔，方便事后查"哪堵墙被削没了"
func _log_carve(nm: String, before: int, kept: int, area_before: float, area_kept: float, prisms_n: int) -> void:
	if _carve_log == null:
		_carve_log = FileAccess.open(CARVE_REPORT, FileAccess.WRITE)
	if _carve_log == null:
		return
	var lost := 100.0
	if area_before > 0.0001:
		lost = 100.0 * (1.0 - area_kept / area_before)
	_carve_log.store_line("%s|%d|%d|%.2f|%.2f|%.1f|%d" % [nm, before, kept, area_before, area_kept, lost, prisms_n])

## 这个网格为什么没被烘成碰撞（"" = 应该要有碰撞）
func _nosolid_reason(m: MeshInstance3D, ab: AABB) -> String:
	if _re_ex.search(m.name) != null:
		return "invisible_proxy"
	if _re_door.search(m.name) != null:
		return "door"
	if _re_win.search(m.name) != null:
		return "window"
	var fp: float = maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
	if _re_struct.search(m.name) == null and fp < BIG_PROP_FOOTPRINT:
		return "prop"
	return ""


## 记一笔"这块没有碰撞"，带世界位置，方便定位到具体那堵墙
func _log_nosolid(nm: String, ab: AABB, reason: String) -> void:
	if _nocollision_log == null:
		_nocollision_log = FileAccess.open(NO_COLLISION_REPORT, FileAccess.WRITE)
	if _nocollision_log == null:
		return
	var c: Vector3 = ab.get_center()
	_nocollision_log.store_line("%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f" % [
		reason, nm, c.x, c.y, c.z, ab.size.x, ab.size.y, ab.size.z])

func _floor_y(at: Vector3, sill: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(at.x, sill + 1.5, at.z), Vector3(at.x, sill - 4.0, at.z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


# ---------- 出生点探测 ----------

func _flat_enough(p: Vector3, from_y: float, to_y: float) -> bool:
	var offs: Array[Vector2] = [
		Vector2(SPAWN_NEIGHBOR, 0.0), Vector2(-SPAWN_NEIGHBOR, 0.0),
		Vector2(0.0, SPAWN_NEIGHBOR), Vector2(0.0, -SPAWN_NEIGHBOR),
	]
	for o in offs:
		var hit := _ray_down(Vector3(p.x + o.x, from_y, p.z + o.y), to_y)
		if hit.is_empty():
			return false
		var hp: Vector3 = hit["position"]
		if absf(hp.y - p.y) > SPAWN_MAX_SLOPE:
			return false
	return true


func _has_ceiling(p: Vector3) -> bool:
	var hit := _ray_segment(
		Vector3(p.x, p.y + 0.4, p.z), Vector3(p.x, p.y + SPAWN_CLEARANCE, p.z))
	return not hit.is_empty()


func _ray_down(from: Vector3, to_y: float) -> Dictionary:
	return _ray_segment(from, Vector3(from.x, to_y, from.z))


func _ray_segment(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return _st.intersect_ray(q)


func _init_space() -> void:
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)


func _free_space() -> void:
	for b in _temp_bodies:
		PhysicsServer3D.free_rid(b)
	_temp_bodies.clear()
	_temp_shapes.clear()
	if _space.is_valid():
		PhysicsServer3D.free_rid(_space)
		_space = RID()


# ---------- 工具 ----------

func _save_scene(root_node: Node, path: String) -> void:
	if OS.get_environment("BAKE_NO_SAVE") == "1":
		print("[bake] BAKE_NO_SAVE：跳过写盘 %s" % path)
		return
	var ps := PackedScene.new()
	var err := ps.pack(root_node)
	if err != OK:
		push_error("[bake] pack 失败: %s (err=%d)" % [path, err])
		return
	var err2 := ResourceSaver.save(ps, path)
	if err2 != OK:
		push_error("[bake] 保存失败: %s (err=%d)" % [path, err2])
	else:
		print("[bake] saved %s (%.1f MB)" % [path, float(FileAccess.get_size(path)) / 1048576.0])


func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		_collect(c, out)


## 节点名不能带 . : @ / " % 等字符，烘焙时把来源网格名洗一遍塞进 body 名，
## 事后排查"这堵墙是谁"时直接看名字就行。
func _safe_name(raw: String) -> String:
	var bad := [".", ":", "@", "/", "\"", "%", "[", "]", "=", "*"]
	var s := raw
	for b in bad:
		s = s.replace(b as String, "_")
	return s.substr(0, mini(s.length(), 48))


func _bounds() -> AABB:
	var ab := AABB()
	var first := true
	for m in _meshes:
		var b: AABB = (_base * m.transform) * m.get_aabb()
		if first:
			ab = b
			first = false
		else:
			ab = ab.merge(b)
	return ab


func _tri_of(mesh: Mesh) -> int:
	var t := 0
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
		if idx != null and idx.size() > 0:
			t += idx.size() / 3
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts != null:
			t += verts.size() / 3
	return t


# ---------- 碰撞层 ----------
# 每个唯一 mesh 只存一份 trimesh（局部坐标），每个实例一个 StaticBody3D 引用同一
# 份 shape 并带上自己的世界变换。开凿门洞的实例不能共享，单独存一份剔过三角的
# shape，否则同一堵墙的所有副本都会被开洞。
## 这个网格配不配拥有碰撞
func _solid(m: MeshInstance3D, ab: AABB, why: Dictionary) -> bool:
	if _re_ex.search(m.name) != null:
		why["excluded"] = (why.get("excluded", 0) as int) + 1
		return false
	if _re_door.search(m.name) != null:
		why["door"] = (why.get("door", 0) as int) + 1
		return false
	if _re_win.search(m.name) != null:
		why["window"] = (why.get("window", 0) as int) + 1
		return false
	var fp: float = maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
	if _re_struct.search(m.name) == null and fp < BIG_PROP_FOOTPRINT:
		why["prop"] = (why.get("prop", 0) as int) + 1
		return false
	return true


func _build_collision(level_ab: AABB) -> void:
	var out_root := Node3D.new()
	out_root.name = "WorldCollision"
	out_root.set_script(load(COLLISION_SCRIPT))
	var col := out_root as LevelCollision

	var shape_of: Dictionary = {}
	# 每张图各自挑出生点：世界是拼的，一个出生点只落在一张图里就跑不到另一张
	var n_tiles: int = WORLD_TILES.count()
	var ray_by_tile: Array = []
	var ab_by_tile: Array = []
	var ab_init: Array = []
	for _t in n_tiles:
		ray_by_tile.append([])
		ab_by_tile.append(AABB())
		ab_init.append(false)
	var tri_stored := 0
	var tri_covered := 0
	var body_count := 0
	var skipped := 0
	var why: Dictionary = {}
	var carved_bodies := 0
	var carved_tris := 0
	var done := 0

	for m in _meshes:
		done += 1
		if done % 2000 == 0:
			_mark("collision %d/%d bodies=%d carved=%d" % [
				done, _meshes.size(), body_count, carved_bodies])
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = _base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		var ti: int = int(m.get_meta("tile", 0))
		if not (ab_init[ti] as bool):
			ab_by_tile[ti] = ab
			ab_init[ti] = true
		else:
			ab_by_tile[ti] = (ab_by_tile[ti] as AABB).merge(ab)
		var fp: float = maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
		if fp < MIN_COLLISION_FOOTPRINT:
			_log_nosolid(m.name, ab, "tiny")
			skipped += 1
			continue
		if not _solid(m, ab, why):
			_log_nosolid(m.name, ab, _nosolid_reason(m, ab))
			continue
		var prisms_here := _prisms_for(ab)
		var shape: ConcavePolygonShape3D = null
		var tris := 0
		var body_xf := xf
		if prisms_here.is_empty():
			# 常规路径：按 mesh 去重，共享 shape
			var key := mesh.get_instance_id()
			if not shape_of.has(key):
				var faces := _faces_of(mesh)
				if faces.size() >= 3:
					var sh := ConcavePolygonShape3D.new()
					sh.set_faces(faces)
					tri_stored += faces.size() / 3
					shape_of[key] = {"shape": sh, "tris": faces.size() / 3}
				else:
					shape_of[key] = {"shape": null, "tris": 0}
			var entry: Dictionary = shape_of[key] as Dictionary
			shape = entry["shape"] as ConcavePolygonShape3D
			tris = entry["tris"] as int
			if shape == null:
				_log_nosolid(m.name, ab, "nofaces")
				skipped += 1
				continue
		else:
			# 开凿路径：三角先搬到世界坐标，碰到门洞的大三角细分后再按质心剔除。
			# 结果直接存世界坐标，body 自身变换回到单位矩阵。
			var faces2 := _faces_of(mesh)
			var world_faces := PackedVector3Array()
			var i := 0
			while i + 2 < faces2.size():
				world_faces.append(xf * faces2[i])
				world_faces.append(xf * faces2[i + 1])
				world_faces.append(xf * faces2[i + 2])
				i += 3
			var before := world_faces.size() / 3
			var before_area := _area_sum(world_faces)
			var kept := _carve(world_faces, prisms_here)
			var kept_area := _area_sum(kept)
			_log_carve(m.name, before, kept.size() / 3, before_area, kept_area, prisms_here.size())
			var dropped := before - kept.size() / 3
			if kept.size() < 3:
				_log_nosolid(m.name, ab, "carved_away")
				skipped += 1
				continue
			var sh2 := ConcavePolygonShape3D.new()
			sh2.set_faces(kept)
			shape = sh2
			tris = kept.size() / 3
			tri_stored += tris
			body_xf = Transform3D.IDENTITY
			carved_bodies += 1
			carved_tris += dropped

		var body := StaticBody3D.new()
		body.name = "B%d_%s" % [body_count, _safe_name(m.name)]
		body.set_meta("src_mesh", m.name)
		body.transform = body_xf
		var cs := CollisionShape3D.new()
		cs.name = "S"
		cs.shape = shape
		body.add_child(cs)
		out_root.add_child(body)
		body.owner = out_root
		cs.owner = out_root
		body_count += 1
		tri_covered += tris
		if fp >= RAYCAST_FOOTPRINT:
			(ray_by_tile[ti] as Array).append({
				"shape": shape, "xform": xf, "fp": fp,
				"named": _re_struct.search(m.name) != null,
				"center": ab.get_center(),
			})

	col.collision_triangles = tri_stored
	col.collision_bodies = body_count
	col.collision_coverage_triangles = tri_covered
	col.collision_chunks = 0
	col.level_min_y = level_ab.position.y
	col.level_max_y = level_ab.end.y
	var spawns: Array[Vector3] = []
	for ti2 in n_tiles:
		# _find_spawn 收的是 Array[Dictionary]，ray_by_tile 是无元素类型的 Array，
		# 直接传 GDScript 会拒绝调用（整段碰撞烘焙白跑），先转成带类型的数组
		var cands: Array[Dictionary] = []
		cands.assign(ray_by_tile[ti2] as Array)
		var sp: Vector3 = _find_spawn(cands, ab_by_tile[ti2] as AABB)
		spawns.append(sp)
		print("[bake] tile#%d %-6s spawn=%s" % [
			ti2, WORLD_TILES.name_of(ti2), str(sp)])
	col.spawn_position = spawns[0] if spawns.size() > 0 else Vector3.ZERO
	col.extra_spawns = spawns.slice(1)

	print("[bake] collision: bodies=%d stored_tris=%d coverage_tris=%d skipped=%d" % [
		body_count, tri_stored, tri_covered, skipped])
	print("[bake] collision: 排除 隐形代理=%d 门=%d 窗=%d 道具=%d" % [
		why.get("excluded", 0) as int, why.get("door", 0) as int,
		why.get("window", 0) as int, why.get("prop", 0) as int])
	print("[bake] carve: 开凿实例=%d 剔除三角=%d prisms=%d" % [
		carved_bodies, carved_tris, _prisms.size()])
	_save_scene(out_root, COLLISION_OUT)
	print("[bake] collision: %s (%.1f MB) spawn=%s" % [
		COLLISION_OUT, float(FileAccess.get_size(COLLISION_OUT)) / 1048576.0,
		str(col.spawn_position)])


func _find_spawn(cands: Array[Dictionary], level_ab: AABB) -> Vector3:
	var ground: Array[Dictionary] = []
	for c in cands:
		if c["named"] as bool:
			ground.append(c)
	if ground.size() < SPAWN_CANDIDATES / 4:
		ground = cands.duplicate()
	ground.sort_custom(_cmp_cand)
	var top := ground.slice(0, mini(SPAWN_CANDIDATES, ground.size()))
	var from_y := level_ab.end.y + 50.0
	var to_y := level_ab.position.y - 50.0
	var tried := 0
	for c in top:
		var center: Vector3 = c["center"] as Vector3
		var hit := _ray_down(Vector3(center.x, from_y, center.z), to_y)
		tried += 1
		if hit.is_empty():
			continue
		var p: Vector3 = hit["position"] as Vector3
		if not _flat_enough(p, from_y, to_y):
			continue
		if _has_ceiling(p):
			continue
		print("[bake] spawn: 第 %d 个候选通过 (fp=%.1f) -> %s" % [tried, c["fp"] as float, str(p)])
		return p
	push_warning("[bake] no ideal spawn found after %d candidates, using fallback" % tried)
	if not top.is_empty():
		var c0: Dictionary = top[0] as Dictionary
		var c0c: Vector3 = c0["center"] as Vector3
		var h0 := _ray_down(Vector3(c0c.x, from_y, c0c.z), to_y)
		if not h0.is_empty():
			return h0["position"] as Vector3
	# 世界是拼的，兜底点落在 (0, y, 0) 会掉进另一张图里，用本图自己 center
	return Vector3(level_ab.get_center().x, level_ab.end.y, level_ab.get_center().z)


## 射线用的临时体：只要体量够大就行，开凿校验只关心门附近的地板
func _add_temp_shapes() -> void:
	var shape_of: Dictionary = {}
	var added := 0
	for m in _meshes:
		var mesh: Mesh = m.mesh
		if mesh == null:
			continue
		var xf: Transform3D = _base * m.transform
		var ab: AABB = xf * mesh.get_aabb()
		var fp: float = maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
		if fp < RAYCAST_FOOTPRINT:
			continue
		var key := mesh.get_instance_id()
		var sh: Shape3D = null
		if shape_of.has(key):
			sh = shape_of[key] as Shape3D
		else:
			var faces := _faces_of(mesh)
			if faces.size() < 3:
				shape_of[key] = null
				continue
			var csh := ConcavePolygonShape3D.new()
			csh.set_faces(faces)
			_temp_shapes.append(csh)
			shape_of[key] = csh
			sh = csh
		if sh == null:
			continue
		var b := PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
		PhysicsServer3D.body_set_space(b, _space)
		PhysicsServer3D.body_add_shape(b, sh.get_rid(), xf, false)
		_temp_bodies.append(b)
		added += 1
	print("[bake] raycast temp bodies=%d" % added)


func _verify() -> void:
	var rps := load(RENDER_OUT) as PackedScene
	if rps != null:
		var r := rps.instantiate()
		var lr := r as LevelRender
		var count := 0
		var instances := 0
		for c in r.get_children():
			if c is MultiMeshInstance3D:
				count += 1
				instances += (c as MultiMeshInstance3D).multimesh.instance_count
		print("[verify] render: %d MultiMesh, %d instances" % [count, instances])
		print("[verify] render data: groups=%d transforms=%d" % [
			lr.group_names.size(), lr.instance_transforms.size()])
		r.free()
	else:
		push_error("[verify] render scene load failed")

	var cps := load(COLLISION_OUT) as PackedScene
	if cps == null:
		push_error("[verify] collision scene load failed")
		return
	var c := cps.instantiate()
	var col := c as LevelCollision
	if col == null:
		push_error("[verify] collision root script missing")
		return
	var bodies := 0
	var shapes: Dictionary = {}
	for ch in c.get_children():
		if not (ch is StaticBody3D):
			continue
		bodies += 1
		for sub in (ch as Node).get_children():
			var cs := sub as CollisionShape3D
			if cs != null and cs.shape != null:
				shapes[cs.shape.get_instance_id()] = true
	print("[verify] collision: bodies=%d unique_shapes=%d" % [bodies, shapes.size()])
	print("[verify] collision: stored_tris=%d coverage_tris=%d" % [
		col.collision_triangles, col.collision_coverage_triangles])
	print("[verify] spawn=%s level_y=(%.1f, %.1f)" % [
		str(col.spawn_position), col.level_min_y, col.level_max_y])
	c.free()
