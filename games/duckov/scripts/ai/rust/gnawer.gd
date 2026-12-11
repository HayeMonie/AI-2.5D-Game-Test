class_name Gnawer
extends RustUnit
## 啃食者（文档 §4）：它是一个时钟，不是一个敌人。
##
## 权重恒为 Vector3(0,0,0) —— 它根本不读玩家产生的 POI，所以**永不追活人**（约束 B）。
## 它只在残骸类目标（wreck 组：载具残骸 / 尸体 / 掉落物 / 锈潮自身残骸）上放一个倒计时：
## 拆解完成，尸体上的装备就转手了（§4.4 状态 3）。玩家的反应窗口 = 拆解耗时（45 s / 30 s）。
##
## 血厚但有关节弱点（§4.2）：打中拆解臂关节吃 3 倍伤害，这是给突击与工程的便宜解法。

## 分组名。所有数值都从 `RustDefs.num(GROUP, ...)` 读（基线 + rust.tres 覆盖层）
const GROUP := "gnawer"

enum St { WANDER, APPROACH, DISMANTLE, CARRY, UNLOAD }

const STATE_NAME := {
	St.WANDER: "游荡", St.APPROACH: "前往", St.DISMANTLE: "拆解",
	St.CARRY: "运载", St.UNLOAD: "卸载",
}

## 多久扫一次残骸（不是每帧：残骸不会突然冒出来）
const SCAN_INTERVAL := 1.5
## 扫多远。分区系统还没做，先用半径代替
const SCAN_RADIUS := 140.0
const UNLOAD_TIME := 2.0

var state: int = St.WANDER
## 产线落点（§4.2 运载 → 卸载）。S4 起指向**本分区里最近的一台产出设备**
## （§3.4：它把拆下来的东西送回产线）；那一层没设备了就退回分区中心。
var depot := Vector3.ZERO
## 本分区里最近的那一台**还没被拆**的产出设备。`depot` 跟着它走；
## 设备被拆光就退回分区中心。
var _depot_producer: RustProducer = null
var _target: Node3D = null
var _wander := Vector3.ZERO
var _progress := 0.0
var _need := 0.0
var _scan := 0.0
var _unload := 0.0
var _carried: Array[String] = []
## 拆下来的东西（尸体快照）：卸载时代数 +1 交给 `Corpse.recycle()`
var _carried_items: Array[Dictionary] = []
var _body: Node3D = null


func _ready() -> void:
	weights = RustDefs.weights_of("gnawer")
	max_hp = RustDefs.num(GROUP, "hp")
	weak_point_mult = RustDefs.num(GROUP, "weak_mult")
	super._ready()
	_refresh_depot()
	_wander = roam_point()
	_build_mesh()
	_build_weak_point()


func hit_radius() -> float:
	# 模型按 1.80 m 高摆，实车宽度约 1.7 m：命中体跟着模型，打车身不该穿过去
	return 0.80


func hit_height() -> float:
	return 1.80


# ---------------------------------------------------------------- 外观（占位几何体）

## 优先用美术模型（assets/fbx/Gnawer-bone.fbx）；载不进来才退回占位方块。
func _build_mesh() -> void:
	_body = attach_model("Gnawer", hit_height())
	if _body != null:
		return
	_build_box_body()


func _build_box_body() -> void:
	_body = Node3D.new()
	add_child(_body)
	var mat := _mat(Color(0.34, 0.30, 0.26))
	var shell := _mesh_box(Vector3(1.30, 0.80, 1.10), mat, Vector3(0.0, 0.95, 0.0))
	_body.add_child(shell)
	# 背上的收集舱：吃掉的东西装这儿，视觉上能看出"它肚子里有货"
	var sack := _mesh_box(Vector3(0.90, 0.55, 0.70), _mat(Color(0.46, 0.33, 0.18)),
		Vector3(0.0, 1.52, -0.35))
	_body.add_child(sack)
	_body.add_child(_mesh_box(Vector3(0.34, 0.52, 0.34), mat, Vector3(-0.42, 0.28, 0.28)))
	_body.add_child(_mesh_box(Vector3(0.34, 0.52, 0.34), mat, Vector3(0.42, 0.28, -0.28)))
	# 两条拆解臂：关节就是弱点
	for sx in [-1.0, 1.0]:
		_body.add_child(_mesh_box(Vector3(0.22, 0.22, 0.95), mat, Vector3(sx * 0.72, 1.05, 0.52)))
		_body.add_child(_mesh_box(Vector3(0.30, 0.26, 0.30), _mat(Color(0.62, 0.42, 0.18)),
			Vector3(sx * 0.72, 1.05, 0.98)))
	# 头灯：锈潮靠震动和热源定位，眼睛只是给玩家一个"它在看别处"的错觉
	var eye := _mesh_box(Vector3(0.5, 0.12, 0.12), _mat(Color(0.85, 0.35, 0.12)),
		Vector3(0.0, 1.18, 0.58))
	_body.add_child(eye)


## 弱点：拆解臂关节。bullet.gd 认 weak_point 组，命中即 3 倍伤害（§4.2）
func _build_weak_point() -> void:
	var area := Area3D.new()
	area.name = "WeakJoint"
	area.collision_layer = 8
	area.collision_mask = 0
	area.monitorable = true
	area.add_to_group("weak_point")
	var shape := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = 0.40
	shape.shape = sp
	# 模型的拆解臂在车头（+Z）偏上，跟着模型摆
	shape.position = Vector3(0.0, 1.05, 1.15)
	area.add_child(shape)
	add_child(area)


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	m.metallic = 0.25
	return m


func _mesh_box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi


# ---------------------------------------------------------------- 行为

func _physics_process(delta: float) -> void:
	if not alive:
		return
	if _tick_lod(delta):
		return
	_scan -= delta
	if _scan <= 0.0:
		_scan = SCAN_INTERVAL
		if state == St.WANDER:
			_pick_target()
	# 只有“拆”这个状态手臂高频抖；其余状态交给走路的低频摆动
	set_pose_busy(state == St.DISMANTLE)
	match state:
		St.WANDER:
			_st_wander(delta)
		St.APPROACH:
			_st_approach(delta)
		St.DISMANTLE:
			_st_dismantle(delta)
		St.CARRY:
			_st_carry(delta)
		St.UNLOAD:
			_st_unload(delta)


## 只锁残骸类目标（§4.3）。活着的玩家**永不**进这张表。
func _pick_target() -> void:
	var best: Node3D = null
	var bd := INF
	for n in get_tree().get_nodes_in_group("wreck"):
		var w := n as Node3D
		if w == null or not is_instance_valid(w) or _is_taken(w):
			continue
		# 安全区里的尸体 / 残骸 / 掉落物不进入目标表：啃食者不许为了拆货越界。
		if RaidZone.in_safe(w.global_position):
			continue
		var d := flat_dist(w.global_position)
		if d > SCAN_RADIUS or d >= bd:
			continue
		bd = d
		best = w
	if best == null:
		return
	_target = best
	state = St.APPROACH


func _st_wander(delta: float) -> void:
	if flat_dist(_wander) < 2.0:
		_wander = roam_point()
	_move_to(_wander, RustDefs.num(GROUP, "speed"), delta)
	if is_stuck():
		clear_stuck()
		_wander = roam_point()


func _st_approach(delta: float) -> void:
	if not _valid_target():
		state = St.WANDER
		return
	if flat_dist(_target.global_position) <= RustDefs.num(GROUP, "reach"):
		state = St.DISMANTLE
		_progress = 0.0
		_need = _dismantle_time_of(_target)
		return
	_move_to(_target.global_position, RustDefs.num(GROUP, "speed"), delta)
	if is_stuck():
		clear_stuck()
		state = St.WANDER


func _st_dismantle(delta: float) -> void:
	if not _valid_target():
		state = St.WANDER
		return
	_idle(delta)
	_progress += delta
	# 回写进度：尸体头顶那条读数（"拆解 62%"）与自检都读它
	if _need > 0.0 and _target != null and _target.has_method("set_dismantle_progress"):
		_target.call("set_dismantle_progress", _progress / _need)
	if _body != null and _pose == null:
		# 拆解动作：手臂一前一后地刨（有美术模型时交给姿态驱动）
		_body.rotation.x = sin(_progress * 6.0) * 0.18
	if _progress < _need:
		return
	# 拆解完成 → 装备进体内（§4.4 状态 3）
	var loot: Variant = _target.get("items")
	if loot is Array and not (loot as Array).is_empty():
		_carried_items = (loot as Array).duplicate(true)
	if _target.has_method("consume"):
		_target.call("consume")
	_carried.append(_target.name)
	# 进运载前先把落点重算一遍：这只啃食者刨货的几十秒里，设备可能已经被拆了
	_refresh_depot()
	state = St.CARRY
	_target = null


## 产线落点归位（§3.4）。每进一次运载都重算：
## 设备可能在它搬货的路上被拆掉，也可能卸货时还没摆上。
func _refresh_depot() -> void:
	_depot_producer = RustProducer.nearest(zone_id, global_position)
	depot = _depot_producer.global_position if _depot_producer != null else zone_center()
	if RaidZone.in_safe(depot):
		depot = ZoneMap.center_of(zone_id) if zone_id != "" else RaidZone.keep_out(
			depot, hit_radius())


func _st_carry(delta: float) -> void:
	# 目标设备在这趟路上被拆了（或本分区刚被拆光）→ 重新找一台，没有就回中心
	if _depot_producer == null or not is_instance_valid(_depot_producer) \
			or _depot_producer.destroyed:
		_refresh_depot()
	if RaidZone.in_safe(depot):
		state = St.WANDER
		_wander = roam_point()
		return
	if flat_dist(depot) <= 3.0:
		state = St.UNLOAD
		_unload = UNLOAD_TIME
		return
	_move_to(depot, RustDefs.num(GROUP, "carry_speed"), delta)
	if is_stuck():
		clear_stuck()
		# 运不回去就先卸在这儿，别卡死在路上
		state = St.UNLOAD
		_unload = UNLOAD_TIME


## 卸载 = 装备装载到新单位、代数 +1（§4.4 状态 4）。S4 起货卸到本分区的产出设备上。
func _st_unload(delta: float) -> void:
	_idle(delta)
	_unload -= delta
	if _unload > 0.0:
		return
	# 卸载 = 装到新单位上，代数 +1（§4.4 状态 4）。产线没落地，先转存到 Corpse.recycled
	if not _carried_items.is_empty():
		Corpse.recycle(_carried_items)
		_carried_items.clear()
	# §3.4：货卸到产线上，产线造出新的自己。设备被拆了就只是白跑一趟。
	if _depot_producer != null and is_instance_valid(_depot_producer) \
			and not _depot_producer.destroyed:
		_depot_producer.deliver(maxi(_carried.size(), 1))
	_carried.clear()
	state = St.WANDER
	_wander = roam_point()


func _valid_target() -> bool:
	return _target != null and is_instance_valid(_target) \
		and not _is_taken(_target) and not RaidZone.in_safe(_target.global_position)


## 尸体 45 s / 残骸 30 s（§4.2）：这就是队友抢回装备的窗口
func _dismantle_time_of(w: Node) -> float:
	var t: float = RustDefs.num(GROUP, "dismantle_wreck")
	if w != null and w.has_method("dismantle_time"):
		t = float(w.call("dismantle_time"))
	return t


static func _is_taken(n: Node) -> bool:
	return n != null and bool(n.get("taken"))


func state_name() -> String:
	return str(STATE_NAME.get(state, "游荡"))


func debug_line() -> String:
	var t: String = "-" if _target == null else _target.name
	return "啃食者 %s 目标=%s %.0f%%" % [
		state_name(), t, 0.0 if _need <= 0.0 else _progress / _need * 100.0]
