class_name HeliPad
extends Node3D
## V-56 ｜ 安全区机坪（row 40「安全区机坪可生成」+ row 42「可在医疗站或安全区
## 落地卸载」的落点）。
##
## 这两条需求缺的是同一个东西：**一个看得见、站得上去的落点**。row 40 要机坪
## 实体，row 42 要"医疗站或安全区"这个卸载范围 —— 项目里没有医疗站实体（全仓
## 只有 `vehicle_medevac.gd` 提过一次这个词），所以两者收敛成一块机坪：
## **安全区机坪 = 医疗后送点**，卸载门禁认它，直升机生成也认它。
##
## 几何是程序化的（和 `ZoneLandmarks` 一个路子），不新增 `.tres / .tscn` 资产：
## 美术到位后替换 mesh 与材质即可，位置、半径、判定一条都不用动。
## 判定与几何同一条来源：**XZ 距离 <= PAD_RADIUS**，y 不参与（机坪是"站上去"，
## 不是"飞多高"）。
##
## 摆点由主场景 `_spawn_helipads()` 按 `FactionDefs.safe_circle()` 给；
## 自检里 `HeliPad.place(...)` 直接摆一块就能跑门禁断言。

## 平台半径（判定与几何同一条来源，改这里两处一起变）
const PAD_RADIUS := 9.0
## 平台厚度（m）。贴地铺一层，不挡车也不挡人
const PAD_THICK := 0.18
const SURFACE_Y := 0.012
const SPAWN_Y := SURFACE_Y + 0.02
## 标记体积的高度（Area3D）：只用来记"谁停在坪上"
const MARK_HEIGHT := 6.0
## 圈线宽度
const RIM_WIDTH := 0.45
## BUG.36 ｜ 全圆净空采样：16 方位 × 0.33 / 0.66 / 1.0 半径，连同圆心共 49 点。
## 主场景摆点与车商拒单诊断都复用这里，避免两套口径漂移。
const CLEAR_RINGS: Array[float] = [0.33, 0.66, 1.0]
const CLEAR_DIRECTIONS := 16
const CLEAR_LOW := 0.45
const CLEAR_HIGH := 3.2
const CLEAR_SLOPE := 1.2
const CLEAR_GROUND_UP := 1.0
const CLEAR_GROUND_DOWN := 2.0
const CLEAR_HIT_MARGIN := 0.05

const COL_PAD := Color(0.20, 0.21, 0.22)
const COL_RIM := Color(0.95, 0.78, 0.20)
const COL_MARK := Color(0.97, 0.97, 0.95)

## 机坪统一进这个组，HUD / 大地图要找落点时靠它
const PAD_GROUP := "helipad"

static var _pads: Array[HeliPad] = []

var faction := ""
var _area: Area3D = null


func _enter_tree() -> void:
	if not _pads.has(self):
		_pads.append(self)
	add_to_group(PAD_GROUP)


func _exit_tree() -> void:
	_pads.erase(self)


# ---------------------------------------------------------------- 查询

static func pads() -> Array[HeliPad]:
	return _pads


## BUG.21 ｜ 按阵营取机坪。地图 / 后送 / 自检都用这一份注册表。
static func pad_for(faction: String) -> HeliPad:
	for p in _pads:
		if p == null or not is_instance_valid(p):
			continue
		if p.faction == faction:
			return p
	return null


## 所有有效机坪的真实 XZ；H 图标不得另算一套坐标。
static func world_points() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for p in _pads:
		if p == null or not is_instance_valid(p):
			continue
		out.append(Vector2(p.global_position.x, p.global_position.z))
	return out


## 离 pos 最近的一块机坪（没有就是 null）
static func nearest(pos: Vector3) -> HeliPad:
	var best: HeliPad = null
	var best_d := INF
	for p in _pads:
		if p == null or not is_instance_valid(p):
			continue
		var d := p.distance_to(pos)
		if d < best_d:
			best_d = d
			best = p
	return best


## pos 站在某块机坪上吗（slack 是额外放宽的余量）
static func on_pad(pos: Vector3, slack := 0.0) -> bool:
	for p in _pads:
		if p == null or not is_instance_valid(p):
			continue
		if p.contains(pos, slack):
			return true
	return false


## XZ 平面距离（y 不参与）
func distance_to(pos: Vector3) -> float:
	var dx := pos.x - global_position.x
	var dz := pos.z - global_position.z
	return sqrt(dx * dx + dz * dz)


func contains(pos: Vector3, slack := 0.0) -> bool:
	return distance_to(pos) <= PAD_RADIUS + slack


## 停机点。坪上没车就停圆心；被占了就往外挪一格（PAD_RADIUS + 5 m）
func spawn_point() -> Vector3:
	if parked().is_empty():
		return global_position + Vector3(0.0, SPAWN_Y, 0.0)
	return global_position + Vector3(PAD_RADIUS + 5.0, SPAWN_Y, 0.0)


## 坪上停着的载具（占用提示 / 停机点选位用）
func parked() -> Array[Node]:
	return blockers()


## BUG.36 ｜ 占用判定只认真实载具 / 残骸；装饰物、摊位和地形不再误报。
## 登记表与物理 Area3D 互补：刚刷出来还没进物理帧的车也能挡住连续提车。
func blockers() -> Array[Node]:
	var out: Array[Node] = []
	if _area != null:
		for b in _area.get_overlapping_bodies():
			if _is_vehicle(b) and can_occupy(b as Node3D) and not out.has(b as Node):
				out.append(b as Node)
	var tree := get_tree()
	if tree == null:
		return out
	for group in ["vehicle", "wreck"]:
		for n in tree.get_nodes_in_group(group):
			if n is not Node3D or not _is_vehicle(n) or not can_occupy(n as Node3D):
				continue
			if not out.has(n):
				out.append(n)
	return out


func can_occupy(n: Node3D) -> bool:
	if n == null or not is_instance_valid(n) or n.is_queued_for_deletion():
		return false
	var at := Vector2(n.global_position.x - global_position.x,
		n.global_position.z - global_position.z)
	return at.length() <= PAD_RADIUS


func occupied() -> bool:
	return not blockers().is_empty()


## 全圆静态净空的采样点；center 是候选落点，ground_fn 是主场景贴地演算。
static func clearance_probes(center: Vector2) -> Array[Vector2]:
	var probes: Array[Vector2] = [center]
	for ring in CLEAR_RINGS:
		for i in CLEAR_DIRECTIONS:
			var a := TAU * float(i) / float(CLEAR_DIRECTIONS)
			probes.append(center + Vector2(cos(a), sin(a)) * PAD_RADIUS
				* float(ring))
	return probes


## 购买 / 提示复用的全圆静态净空：地面高差 + 0.45→3.2m 射线。
## 只查询已有碰撞层，不改任何原始关卡资产。
## hits 可选：记录射线碰到的静态实体，供实体清单取证。
static func clearance_check(space: PhysicsDirectSpaceState3D, center: Vector2,
		ground_fn: Callable, hits: Array = [], require_ground := true) -> bool:
	if space == null or not ground_fn.is_valid():
		return false
	var first_hit := hits.size()
	var y := float(ground_fn.call(Vector3(center.x, 0.0, center.y)))
	var probes := clearance_probes(center)
	for q in probes:
		var qy := float(ground_fn.call(Vector3(q.x, 0.0, q.y)))
		if absf(qy - y) > CLEAR_SLOPE:
			return false
		if require_ground:
			var ground := PhysicsRayQueryParameters3D.create(
				Vector3(q.x, qy + CLEAR_GROUND_UP, q.y),
				Vector3(q.x, qy - CLEAR_GROUND_DOWN, q.y), 1)
			ground.collide_with_bodies = true
			if space.intersect_ray(ground).is_empty():
				return false
		var from := Vector3(q.x, qy + CLEAR_LOW, q.y)
		var to := Vector3(q.x, qy + CLEAR_HIGH, q.y)
		var ray := PhysicsRayQueryParameters3D.create(from, to, 1)
		ray.collide_with_bodies = true
		var hit := space.intersect_ray(ray)
		if not hit.is_empty() and float((hit["position"] as Vector3).y) \
				< to.y - CLEAR_HIT_MARGIN:
			hits.append(hit)
	return hits.size() == first_hit


func clearance_ok(ground_fn := Callable(), hits: Array = [],
		require_ground := true) -> bool:
	var center := Vector2(global_position.x, global_position.z)
	if not ground_fn.is_valid():
		ground_fn = Callable(self, "_pad_ground")
	return clearance_check(get_world_3d().direct_space_state, center,
		ground_fn, hits, require_ground)


func _pad_ground(_p: Vector3) -> float:
	return global_position.y


# ---------------------------------------------------------------- 摆放

## 摆一块机坪。`ground_fn` 是宿主的贴地演算（主场景 `_ground_height`）；
## 没给就用平台自己的高度（自检 / 冒烟里地面是平的）。
static func place(parent: Node, faction_id: String, x: float, z: float,
		ground_fn: Callable = Callable()) -> HeliPad:
	var existing := _pad_in_parent(faction_id, parent)
	if existing != null:
		if ground_fn.is_valid():
			existing.global_position.y = float(ground_fn.call(Vector3(x, 0.0, z)))
		existing.global_position.x = x
		existing.global_position.z = z
		existing.faction = faction_id
		existing.build()
		return existing
	var pad := HeliPad.new()
	pad.name = "HeliPad_%s" % faction_id
	pad.faction = faction_id
	parent.add_child(pad)
	var y := 0.0
	if ground_fn.is_valid():
		y = float(ground_fn.call(Vector3(x, 0.0, z)))
	pad.global_position = Vector3(x, y, z)
	pad.build()
	return pad


## 幂等只限同一宿主：两个主场景实例并存时，不能把前一个场景的机坪搬过来。
static func _pad_in_parent(faction: String, parent: Node) -> HeliPad:
	for p in _pads:
		if p == null or not is_instance_valid(p):
			continue
		if p.faction == faction and p.get_parent() == parent \
				and p.name == "HeliPad_%s" % faction:
			return p
	return null


## 程序化几何：平台 + 圈线 + H 标记 + 四角灯，另加一个 Area3D 记占用。
## 重复调用只造一次（宿主与场景都想造时不冲突）。
func build() -> void:
	if _area != null:
		return
	# 平台：一层薄圆柱，贴地铺
	var slab := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = PAD_RADIUS
	cyl.bottom_radius = PAD_RADIUS
	cyl.height = PAD_THICK
	slab.mesh = cyl
	# Physical support is the terrain. Keep the deck flush with it; the spawn
	# clearance above the pad is independent of the painted landing surface.
	slab.position = Vector3(0.0, SURFACE_Y - PAD_THICK * 0.5, 0.0)
	slab.material_override = _mat(COL_PAD, 0.0)
	add_child(slab)

	# 圈线：比平台大一圈的扁环，夜视 / 俯视都看得出边界
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = PAD_RADIUS - RIM_WIDTH
	torus.outer_radius = PAD_RADIUS
	torus.rings = 64
	torus.ring_segments = 8
	rim.mesh = torus
	rim.position = Vector3(0.0, SURFACE_Y + 0.012, 0.0)
	rim.scale.y = 0.09
	rim.material_override = _mat(COL_RIM, 0.35)
	add_child(rim)

	# H 标记：两根立柱 + 一根横杠，摆在平台面上
	var bar := 0.9
	var span := 5.0
	var y := SURFACE_Y + 0.013
	for s in [-1.0, 1.0]:
		var post := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(bar, 0.04, span)
		post.mesh = pb
		post.position = Vector3(s * span * 0.5, y, 0.0)
		post.material_override = _mat(COL_MARK, 0.25)
		add_child(post)
	var cross := MeshInstance3D.new()
	var cb := BoxMesh.new()
	cb.size = Vector3(span, 0.04, bar)
	cross.mesh = cb
	cross.position = Vector3(0.0, y, 0.0)
	cross.material_override = _mat(COL_MARK, 0.25)
	add_child(cross)

	# 四角灯：给夜里 / 雾里一个能认出来的轮廓
	for i in 4:
		var a := TAU * float(i) / 4.0 + PI * 0.25
		var lamp := MeshInstance3D.new()
		var sb := BoxMesh.new()
		sb.size = Vector3(0.5, 0.5, 0.5)
		lamp.mesh = sb
		lamp.position = Vector3(cos(a) * (PAD_RADIUS - 1.2), 0.25, sin(a) * (PAD_RADIUS - 1.2))
		lamp.material_override = _mat(COL_RIM, 1.2)
		add_child(lamp)

	# 标记体积：只记"谁停在坪上"（占用提示 / 停机点选位），不参与任何碰撞
	_area = Area3D.new()
	_area.name = "Marker"
	var shape := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = PAD_RADIUS
	cs.height = MARK_HEIGHT
	shape.shape = cs
	_area.add_child(shape)
	_area.position = Vector3(0.0, MARK_HEIGHT * 0.5, 0.0)
	_area.collision_layer = 0
	_area.collision_mask = 1  # 载具 / 角色都在 1 层
	_area.monitoring = true
	add_child(_area)


func _is_vehicle(b: Node) -> bool:
	if b == null or not is_instance_valid(b):
		return false
	return b is Vehicle or b.has_method("seat_count")


func _mat(col: Color, emission: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = emission
	return m
