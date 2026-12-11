class_name ParkingLot
extends Node3D
## 停车场：把 `VehicleShopService.lot_spots()` 那组数学坐标变成看得见、能查占用的实体。
##
## 沿用甲线 SYS 那一版的手感（六个深灰停车位带黄色前缘线），几何照
## `HeliPad` / `ZoneLandmarks` 的程序化路子，不新增 .tscn / .tres 资产。
##
## 为什么必须有实体：车位原来只是 `Array[Vector3]`，判空只看车管登记表，
## 而且 `destroyed` 的车被跳过 —— 残骸节点和碰撞体明明还留在原地，车位却
## "空了"，新车直接刷在残骸正上方。两层碰撞体把玩家挡在 INTERACT_RANGE
## 之外，按 E 连提示都没有，进不去车。这里给每个位补一个 Area3D 标记盒，
## 判空同时查「车管登记表 + 物理盒」（甲线口径），残骸 / 刚生成还没进物理
## 世界的车都算占位。
##
## ⚠ 车位坐标的唯一真相源仍是 `VehicleShopService.lot_spots()`：这里只是照着
## 它画，`main.gd._spawn_parking_lots()` 把 `lot_spots(faction)` 直接喂进来。
## 自检 / 工具场景没摆停车场时，服务退回纯登记表判空，行为不变。

const GROUP := "parking_lot"

## 车位尺寸（间距 6.5 × 7.5，四周各留约 1 m 缝，不会互相压住）
const SLOT_W := 5.4
const SLOT_L := 6.4
const SLOT_THICK := 0.06
const LINE_W := 0.16
const LINE_H := 0.02
## 占用盒高度：车 / 残骸 / 玩家都在这一层里被看见
const MARK_H := 5.0

const COL_SLOT := Color(0.17, 0.18, 0.20)    # 深灰地面
const COL_FRONT := Color(0.95, 0.78, 0.20)   # 黄色前缘线
const COL_SIDE := Color(0.72, 0.74, 0.78)    # 两侧白线

static var _lots: Array[ParkingLot] = []

var faction := ""
var _centers: Array[Vector3] = []
var _areas: Array[Area3D] = []
var _built := false


func _enter_tree() -> void:
	if not _lots.has(self):
		_lots.append(self)
	add_to_group(GROUP)


func _exit_tree() -> void:
	_lots.erase(self)


static func lots() -> Array[ParkingLot]:
	return _lots


## 这一队的停车场；自检 / 工具场景没摆就返回 null。
static func of(faction: String) -> ParkingLot:
	for l in _lots:
		if l != null and is_instance_valid(l) and l.faction == faction:
			return l
	return null


## 摆一队停车场。`spots` 来自 `VehicleShopService.lot_spots(faction)`，
## 每个点已经过了「安全区内 + 脚下有实地」，这里不再重复问地面。
static func place(parent: Node, faction_id: String, spots: Array, ground_height := Callable()) -> ParkingLot:
	var lot := ParkingLot.new()
	lot.name = "ParkingLot_%s" % faction_id
	lot.faction = faction_id
	parent.add_child(lot)
	lot.build(spots, ground_height)
	return lot


# ---------------------------------------------------------------- 查询

func slot_count() -> int:
	return _centers.size()


func slot_position(index: int) -> Vector3:
	if index < 0 or index >= _centers.size():
		return Vector3.ZERO
	return _centers[index]


## 这个坐标属于哪个车位（XZ 距离）；不在停车场里返回 -1。
func slot_of(pos: Vector3, tol := 3.5) -> int:
	var best := -1
	var bd := tol
	for i in _centers.size():
		var d := Vector2(_centers[i].x - pos.x, _centers[i].z - pos.z).length()
		if d < bd:
			bd = d
			best = i
	return best


## 物理盒里停着的载具（含残骸）。玩家 / 摊位按 `_is_vehicle` 过滤掉。
func bodies_at(index: int) -> Array:
	var out: Array = []
	if index < 0 or index >= _areas.size():
		return out
	var a := _areas[index]
	if a == null or not is_instance_valid(a):
		return out
	for b in a.get_overlapping_bodies():
		# `queue_free` 的节点要等帧末才离开物理世界；拖车 / GM 清场后同帧
		# 再查车位，得把这批残影过滤掉，否则会误报"车位还占着"。
		if b == null or not is_instance_valid(b) or b.is_queued_for_deletion():
			continue
		if _is_vehicle(b):
			out.append(b as Node)
	return out


func occupied(index: int) -> bool:
	return not bodies_at(index).is_empty()


## 本场里停着的残骸（车库拖车让位用）。
func wrecks() -> Array:
	var out: Array = []
	for i in _areas.size():
		for b in bodies_at(i):
			if bool(b.get("destroyed")) and not out.has(b):
				out.append(b)
	return out


# ---------------------------------------------------------------- 几何

func build(spots: Array, ground_height := Callable()) -> void:
	if _built:
		return
	_built = true
	var slot_mat := _mat(COL_SLOT, 0.0)
	var front_mat := _mat(COL_FRONT, 0.30)
	var side_mat := _mat(COL_SIDE, 0.12)
	for p in spots:
		var center := Vector3(float((p as Vector3).x), float((p as Vector3).y),
			float((p as Vector3).z))
		_centers.append(center)
		var root := Node3D.new()
		root.name = "Slot_%d" % _centers.size()
		add_child(root)
		# 用世界坐标落位：宿主场景根节点万一有 transform，车位也不会整体漂移
		root.global_position = center
		# Spawn coordinates include an anti-intersection lift. Paint sits on terrain;
		# the stored spawn/occupancy coordinates intentionally keep their old values.
		var paint_y := (float(ground_height.call(center))-center.y if ground_height.is_valid() else 0.0)+.007
		# 深灰地面
		root.add_child(_box(Vector3(SLOT_W, SLOT_THICK, SLOT_L), slot_mat,
			Vector3(0.0, paint_y-SLOT_THICK*.5, 0.0)))
		# 黄色前缘线：画在玩家从摊子走来的这一侧（+Z），俯视 / 近景都认得出
		root.add_child(_box(Vector3(SLOT_W, LINE_H, LINE_W), front_mat,
			Vector3(0.0, paint_y+.003, SLOT_L * 0.5)))
		# 两侧白线
		for sx in [-1.0, 1.0]:
			root.add_child(_box(Vector3(LINE_W, LINE_H, SLOT_L), side_mat,
				Vector3(sx * SLOT_W * 0.5, paint_y+.003, 0.0)))
		# 占用盒：只记谁停在这儿，不参与任何碰撞
		var area := Area3D.new()
		area.name = "Marker"
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(SLOT_W, MARK_H, SLOT_L)
		cs.shape = box
		area.add_child(cs)
		area.position = Vector3(0.0, MARK_H * 0.5, 0.0)
		area.collision_layer = 0
		area.collision_mask = 1
		area.monitoring = true
		root.add_child(area)
		_areas.append(area)


func _is_vehicle(b: Node) -> bool:
	if b == null or not is_instance_valid(b):
		return false
	return b is Vehicle or b.has_method("seat_count")


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi


func _mat(col: Color, emission: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.9
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = emission
	return m
