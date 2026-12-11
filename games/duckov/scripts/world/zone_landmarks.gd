class_name ZoneLandmarks
extends Node3D
## 三层分区地标（v3 · `docs/01_策划设计/锈潮_分区内容与地标_设计文档_v3.md` §5；
## v4 起外围作废，哨站与路障搬进资源区最外圈，见 v4 §6）。
##
## v2 定的是"分区在哪儿"，v3 补"分区长什么样"：主城一圈墙加一座塔、能源区
## 输电塔、资源区料仓烟囱与外圈锈化哨站 / 路障。全是程序化几何，不新增
## `.tres / .tscn` 资产 —— 美术接手时替换 mesh 即可，位置与绑定关系不用动。
##
## 两种地标带状态反馈，把 v2 原有的断供 / 断电第一次变成看得见的东西：
##   输电塔顶灯：`ZoneMap.energy_cut("energy")` 为真时灭
##   料仓烟囱：`ZoneMap.supply_cut("resource")` 为真时停烟
## 反馈每 0.5 s 查一次（不接信号：分区状态本身是轮询出来的，没有事件源）。
##
## 位置一律走 `ZoneMap.sample_at()`（椭圆，不能"圆心 ± 半径"，v2 §4 的硬规则）。
## 贴地由宿主演算（`ground_fn` = 主场景的 `_ground_height`）；没给就自己打一条
## 射线兜底，这样单独挂这个节点（自检 / 冒烟）也能站起来。
##
## 用法：`build()` 一次，之后从 `depot_positions` 取补给点坐标去撒掉落。

## 地标统一进这个组，大地图与 HUD 罗盘（后续）靠它找
const LM_GROUP := "landmark"
## 补给点额外进地图 marker 组（v3 §4：最外圈要有能报点的东西）
const MARKER_GROUP := "map_marker"
## BUG-224 口径收口：补给点（resource_depot）建筑根节点直接是一份 SignalSource，
## 「蓝叉 ↔ 建筑 ↔ 按 E 领取」位置天然一一对应。只 preload、不声明全局类名（C1），
## 既避开导出 .pck 的全局类缓存依赖（C5），也不新增资源 / 脚本。
const SignalSourceScript := preload("res://games/duckov/scripts/raid/signal_source.gd")

## 资源区补给点 / 路障数量（§4 · §5.4）
const DEPOTS := 6
const BARRICADES := 8
## BUG-246：静态装饰性炮塔地标数量。只作地图点位(POINT_DEFS turret = 红 tri)，
## 不进 defense 组、不挂 AI / 伤害 / 敌对逻辑；炮塔点位全部由本文件静态几何提供。
const TURRETS := 4
## 主城城墙：沿 city 椭圆 t=0.9 摆 16 段，每 4 段留一个门（§5.1）
const WALL_SEGMENTS := 16
const WALL_T := 0.9
const WALL_THICK := 6.0
const WALL_HEIGHT := 8.0
## 中央塔：立柱围在主城圆心四周，中间留空（核心在圆心地面上，俯视要看得见）
const TOWER_RADIUS := 6.0
## 立柱环半径：比塔箍更外一圈，核心底座（4.4 m）不会被柱子挡住。
const TOWER_PILLAR_RING := 9.0
const TOWER_PILLAR_THICK := 0.9
const TOWER_HEIGHT := 30.0
## 输电塔 / 料仓离所绑设备的距离（§5.2 / §5.3）
const FACILITY_OFFSET := 12.0
const PYLON_HEIGHT := 22.0
const SILO_HEIGHT := 10.0
const CHIMNEY_HEIGHT := 18.0
## 状态反馈的轮询间隔（秒）
const STATUS_INTERVAL := 0.5
## 烟柱：上升速度（m/s）与循环高度
const SMOKE_RISE := 5.0
const SMOKE_SPAN := 14.0

const COL_METAL := Color(0.30, 0.29, 0.28)
const COL_RUST := Color(0.52, 0.30, 0.16)
const COL_WALL := Color(0.38, 0.35, 0.33)
const COL_HOT := Color(0.98, 0.74, 0.26)
const COL_SMOKE := Color(0.62, 0.58, 0.52, 0.30)

## 资源区补给点的落点（y 已贴地），主场景拿它去撒资源区档掉落
var depot_positions: Array[Vector3] = []
## 宿主给的贴地演算（主场景 `_ground_height`）
var ground_fn: Callable

var _built := false
var _lamps: Array[Node3D] = []
var _smokes: Array[Node3D] = []
var _smoke_base: Array[float] = []
var _t := 0.0
var _status_t := 0.0


## 造四层地标。重复调用只造一次（宿主与场景都想造时不冲突）。
func build() -> void:
	if _built:
		return
	_built = true
	_build_city()
	_build_energy()
	_build_resource()
	_build_resource_posts()
	_build_turrets()
	_refresh_status()
	set_process(true)
	print("[landmark] 地标 %d 座（城墙 %d 段 · 补给点 %d）"
		% [_count(), WALL_SEGMENTS - WALL_SEGMENTS / 4, depot_positions.size()])


func landmark_count() -> int:
	return _count()


func _process(delta: float) -> void:
	_t += delta
	_status_t += delta
	if _status_t >= STATUS_INTERVAL:
		_status_t = 0.0
		_refresh_status()
	for i in _smokes.size():
		var s := _smokes[i] as Node3D
		if s == null or not s.visible:
			continue
		var k := fmod(_t * SMOKE_RISE + float(i) * 4.7, SMOKE_SPAN) / SMOKE_SPAN
		s.position.y = _smoke_base[i] + k * SMOKE_SPAN
		s.scale = Vector3.ONE * lerpf(0.75, 1.9, k)


## 断电 → 输电塔顶灯灭；断供 → 烟囱停烟。
func _refresh_status() -> void:
	var dark := ZoneMap.energy_cut("energy")
	for l in _lamps:
		if l != null:
			l.visible = not dark
	var cut := ZoneMap.supply_cut("resource")
	for s in _smokes:
		if s != null:
			s.visible = not cut


# ---------------------------------------------------------------- 主城

## 环形城墙：沿 city 椭圆 t=0.9 摆 16 段，每 4 段留一个门（上下左右各一个）。
## 段长按该段实际弧长算（椭圆各方向尺度不同，不能给一个固定长度）。
func _build_city() -> void:
	if ZoneMap.zone_of("city").is_empty():
		return
	var ax := ZoneMap.axes_of("city")
	if ax.x <= 0.0 or ax.y <= 0.0:
		return
	var half := TAU / float(WALL_SEGMENTS) * 0.5
	for i in WALL_SEGMENTS:
		if i % 4 == 0:
			continue
		var ang := TAU * float(i) / float(WALL_SEGMENTS)
		var p := ZoneMap.sample_at("city", ang, WALL_T)
		p.y = _ground(p)
		var p0 := ZoneMap.sample_at("city", ang - half, WALL_T)
		var p1 := ZoneMap.sample_at("city", ang + half, WALL_T)
		var seg := p0.distance_to(p1) * 0.86
		var tangent := Vector3(-sin(ang) * ax.x, 0.0, cos(ang) * ax.y)
		if tangent.length_squared() < 0.0001:
			continue
		var yaw := atan2(tangent.x, tangent.z)
		var g := _group("Wall%d" % i, p, "city_wall")
		_box(g, Vector3(WALL_THICK, WALL_HEIGHT, seg), COL_WALL,
			Vector3(0.0, WALL_HEIGHT * 0.5, 0.0), yaw)
	_build_city_tower()


## 中央塔：4 根立柱 + 三道横梁箍。**不做实心塔顶**：核心就站在圆心地面上，
## 本机位是俯视，实心台面会把核心挡住 —— 这是 v3 §5.1"塔顶平台"的一处偏差。
func _build_city_tower() -> void:
	if ZoneMap.zone_of("city").is_empty():
		return
	var c := ZoneMap.center_of("city")
	var g := _ground(c)
	var root := _group("CityTower", Vector3(c.x, g, c.z), "city_tower")
	var off := TOWER_PILLAR_RING
	for i in 4:
		# 立柱放正东 / 正北 / 正西 / 正南，给 30° 俯视机位留出对角视线。
		var a := TAU * float(i) / 4.0
		_cyl(root, TOWER_PILLAR_THICK, TOWER_HEIGHT, COL_METAL,
			Vector3(cos(a) * off, 0.0, sin(a) * off))
	_ring(root, TOWER_HEIGHT * 0.45, TOWER_RADIUS * 1.5)
	_ring(root, TOWER_HEIGHT * 0.78, TOWER_RADIUS * 1.5)
	_ring(root, TOWER_HEIGHT, TOWER_RADIUS * 2.0)


# ---------------------------------------------------------------- 能源区

## 输电塔：每台能源设施旁 12 m 立一座（§5.2）。顶灯亮 = 供能正常。
func _build_energy() -> void:
	if ZoneMap.zone_of("energy").is_empty():
		return
	var posts := _facility_points("energy", 2)
	for i in posts.size():
		_build_pylon(posts[i], i)


func _build_pylon(base: Vector3, idx: int) -> void:
	var g := _ground(base)
	var root := _group("Pylon%d" % idx, Vector3(base.x, g, base.z), "energy_pylon")
	var half := 3.0
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_cyl(root, 0.75, PYLON_HEIGHT, COL_METAL, Vector3(sx * half, 0.0, sz * half))
	for h in [PYLON_HEIGHT * 0.55, PYLON_HEIGHT * 0.85]:
		_box(root, Vector3(11.0, 0.7, 0.7), COL_METAL, Vector3(0.0, h, 0.0))
		_box(root, Vector3(7.0, 0.7, 0.7), COL_METAL, Vector3(0.0, h + 2.6, 0.0))
	var lamp := _sphere(root, 1.1, COL_HOT, Vector3(0.0, PYLON_HEIGHT + 1.6, 0.0), 2.5)
	_lamps.append(lamp)


# ---------------------------------------------------------------- 资源区

## 料仓 + 烟囱：每台产出设备配一座（§5.3）。烟囱冒烟 = 在产。
func _build_resource() -> void:
	if ZoneMap.zone_of("resource").is_empty():
		return
	var posts := _facility_points("resource", 3)
	for i in posts.size():
		_build_silo(posts[i], i)


func _build_silo(base: Vector3, idx: int) -> void:
	var g := _ground(base)
	var root := _group("Silo%d" % idx, Vector3(base.x, g, base.z), "resource_silo")
	_cyl(root, 5.0, SILO_HEIGHT, COL_RUST, Vector3.ZERO)
	var ch := _cyl(root, 1.2, CHIMNEY_HEIGHT, COL_METAL, Vector3(6.5, 0.0, 2.0))
	ch.set_meta("lm_kind", "resource_chimney")
	var smoke := _box(root, Vector3(3.0, 3.0, 3.0), COL_SMOKE,
		Vector3(6.5, CHIMNEY_HEIGHT + 2.0, 2.0))
	_smokes.append(smoke)
	_smoke_base.append(CHIMNEY_HEIGHT + 2.0)


# ---------------------------------------------------------------- 资源区外圈

## 锈化哨站（补给点，§4 / §5.4）：按角度均分 6 座，落在资源区环带的外半圈。
## 环带下界取 `inner / 半长轴` = 0.7055，所以永远不会掉进能源区 —— 文档 §4 写的
## `t ∈ [0.35, 0.75]` 是按四层正圆估的，这里以算出来的归一化下界为准。
func _build_resource_posts() -> void:
	if ZoneMap.zone_of("resource").is_empty():
		return
	var ax := ZoneMap.axes_of("resource")
	if ax.x <= 0.0:
		return
	var lo := ZoneMap.inner_of("resource") / ax.x
	var t_lo := maxf(0.35, lo + 0.05)
	var t_hi := minf(0.92, t_lo + 0.30)
	for i in DEPOTS:
		var ang := TAU * float(i) / float(DEPOTS) + 0.26
		var t := randf_range(t_lo, t_hi)
		var p := ZoneMap.sample_at("resource", ang, t)
		p.y = _ground(p)
		_build_depot(p, ang, i)
		depot_positions.append(p)
	for i in BARRICADES:
		var ang2 := randf() * TAU
		var t2 := randf_range(t_lo, minf(0.96, t_lo + 0.12))
		var q := ZoneMap.sample_at("resource", ang2, t2)
		q.y = _ground(q)
		var b := _group("Barricade%d" % i, q, "resource_barricade")
		_box(b, Vector3(4.5, 1.6, 1.2), COL_RUST, Vector3(0.0, 0.8, 0.0), randf() * TAU)


## 哨站 = 2 个箱体 + 一根斜天线 + 一圈矮墙（约 8×6×4 m）。
## 它同时进 `map_marker` 组：资源区 89 万平方米里总得有能报点的东西。
func _build_depot(p: Vector3, ang: float, idx: int) -> void:
	# BUG-224 口径收口：补给点建筑根节点本身就是可领取的补给点实体（SignalSource）。
	# 蓝叉、建筑、E 候选三者共用同一个根节点 / 同一份坐标，位置一一对应；
	# 靠近按 E 打开补给领取界面，领取后由 signal_source.gd 的
	# _sync_claim_visual() 退出 marker 组让蓝叉熄灭。
	# sig_kind 用专用 KIND_SUPPLY，不进 SignalService.KINDS、不 register，
	# 既有信号源玩法（携带 / 交付 / 定时刷新）与撒点协议零改动。
	# 保留 lm_kind=resource_depot 与 landmark / map_marker 两组：既有冒烟断言
	# （s9_zone_content_smoke / bug87_120_map_gm_test）按未领取态硬校验，不能动。
	var src := SignalSourceScript.new() as Node3D
	src.set("sig_kind", SignalSourceScript.KIND_SUPPLY)
	src.set("auto_lit", true)
	var root := _group("Depot%d" % idx, p, "resource_depot", src)
	root.add_to_group(MARKER_GROUP)
	var yaw := -ang
	_box(root, Vector3(5.0, 3.0, 4.0), COL_METAL, Vector3(-2.0, 1.5, 0.0), yaw)
	_box(root, Vector3(3.0, 2.2, 3.0), COL_RUST, Vector3(2.4, 1.1, 0.8), yaw)
	_box(root, Vector3(0.35, 9.0, 0.35), COL_METAL, Vector3(1.0, 4.5, -0.6), yaw, 0.22)
	for i in 4:
		var a := TAU * float(i) / 4.0
		_box(root, Vector3(4.2, 1.2, 0.6), COL_RUST,
			Vector3(cos(a) * 4.4, 0.6, sin(a) * 4.4), a + PI * 0.5)


# ---------------------------------------------------------------- 主城炮塔（BUG-246 静态点位）

## BUG-246：静态装饰性炮塔地标，补齐图例「炮塔 / 红 tri」在地图上的实体。
## 只在 zone_landmarks.gd 里造纯几何：不进 defense 组、不挂 AI / 伤害 /
## 敌对逻辑，也不改 rust_defs.gd 的 DEFENSE_SPAWN_ENABLED。
## _group() 自动进 landmark 组并写 lm_kind=turret；再注册 map_marker 让
## categorized_markers() 的 MARKER_GROUP 支扫到，station_key_of() 按
## lm_kind=turret 分类成 turret，走 POINT_DEFS["turret"] 的红 tri，
## 与图例一一对应。landmark 组还让它通过 persistent 判定，不被雾 / 干扰压掉。
func _build_turrets() -> void:
	if ZoneMap.zone_of("city").is_empty():
		return
	for i in TURRETS:
		var ang := TAU * float(i) / float(TURRETS) + 0.4
		var p := ZoneMap.sample_at("city", ang, 0.6)
		p.y = _ground(p)
		var root := _group("Turret%d" % i, p, "turret")
		root.add_to_group(MARKER_GROUP)
		# 底座 + 转塔 + 双炮管：纯装饰 MeshInstance3D，无脚本 / 无碰撞体。
		_cyl(root, 2.4, 1.4, COL_METAL, Vector3.ZERO)
		_cyl(root, 1.5, 1.2, COL_RUST, Vector3(0.0, 1.4, 0.0))
		_box(root, Vector3(0.5, 0.5, 4.6), COL_METAL, Vector3(-0.7, 2.0, 2.0))
		_box(root, Vector3(0.5, 0.5, 4.6), COL_METAL, Vector3(0.7, 2.0, 2.0))


# ---------------------------------------------------------------- 内部

## 一个地标 = 一个 Node3D 根节点：它进 `landmark` 组、写 `lm_kind`，
## 几何是它的子节点。地图 / HUD 只认根节点，一座地标一个图标。
func _group(name_: String, pos: Vector3, kind: String,
		node: Node3D = null) -> Node3D:
	# BUG-224 口径收口：调用方可传入现成的节点（补给点用 SignalSource），
	# 其余地标仍走默认 Node3D.new()，五处既有调用点一行不改。
	var g := node if node != null else Node3D.new()
	g.name = name_
	g.position = pos
	add_child(g)
	g.add_to_group(LM_GROUP)
	g.set_meta("lm_kind", kind)
	return g


func _count() -> int:
	return get_tree().get_nodes_in_group(LM_GROUP).size() if get_tree() != null else 0


func _mat(col: Color, emissive := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.9
	m.metallic = 0.2
	if col.a < 0.999:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if emissive > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = emissive
	return m


func _box(parent: Node3D, size: Vector3, col: Color, at: Vector3,
		yaw := 0.0, tilt := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _mat(col)
	var b := Basis().rotated(Vector3.UP, yaw)
	if absf(tilt) > 0.0001:
		b = b * Basis().rotated(Vector3(0.0, 0.0, 1.0), tilt)
	mi.transform = Transform3D(b, at)
	parent.add_child(mi)
	return mi


func _cyl(parent: Node3D, radius: float, height: float, col: Color,
		at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	mi.mesh = cm
	mi.material_override = _mat(col)
	mi.transform = Transform3D(Basis(), at + Vector3(0.0, height * 0.5, 0.0))
	parent.add_child(mi)
	return mi


func _sphere(parent: Node3D, radius: float, col: Color, at: Vector3,
		emissive := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	mi.mesh = sm
	mi.material_override = _mat(col, emissive)
	mi.transform = Transform3D(Basis(), at)
	parent.add_child(mi)
	return mi


## 一道横箍：4 根梁围成方框，中间留空（塔要透风，也得让俯视看得见塔底的核心）
func _ring(parent: Node3D, y: float, side: float) -> void:
	var t := 0.9
	var half := side * 0.5
	for i in 4:
		var a := TAU * float(i) / 4.0
		var off := Vector3(cos(a) * half, y, sin(a) * half)
		var size := Vector3(side + t, t, t) if i % 2 == 0 else Vector3(t, t, side + t)
		_box(parent, size, COL_METAL, off)


## 设备旁的落点：优先贴着本层的产出 / 能源设施（各偏 12 m），
## 没有设备（自检 / 还没摆）就按角度均分落在本层环带里。
func _facility_points(zone_id: String, want: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var tree := get_tree()
	if tree != null:
		for n in tree.get_nodes_in_group(RustProducer.GROUP):
			var p := n as RustProducer
			if p == null or p.zone_id != zone_id:
				continue
			var a := randf() * TAU
			var base := p.global_position
			var q := Vector3(base.x + cos(a) * FACILITY_OFFSET, 0.0,
				base.z + sin(a) * FACILITY_OFFSET)
			out.append(ZoneMap.clamp_into(zone_id, q, 4.0))
			if out.size() >= want:
				return out
	var i := 0
	while out.size() < want:
		var ang := TAU * (float(i) + 0.35) / float(want)
		out.append(ZoneMap.sample_at(zone_id, ang, _ring_t(zone_id, 0.55)))
		i += 1
	return out


## 本层环带里的归一化半径：k=0 贴内界、k=1 贴外界
func _ring_t(id: String, k: float) -> float:
	var ax := ZoneMap.axes_of(id)
	if ax.x <= 0.0:
		return 0.5
	var lo := ZoneMap.inner_of(id) / ax.x
	return clampf(lerpf(lo, 1.0, k), lo + 0.03, 0.97)


func _ground(p: Vector3) -> float:
	if ground_fn.is_valid():
		return float(ground_fn.call(p))
	var space := get_world_3d().direct_space_state
	if space == null:
		return p.y
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, 260.0, p.z), Vector3(p.x, -260.0, p.z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return p.y
	return float((hit["position"] as Vector3).y)
