extends RefCounted
## AID.2 / A-14 小队协同：共享目标 + 角色分配（压制 / 左翼 / 右翼）。
##
## 组长 = 第一个活着的成员。进入战斗时按顺序发角色：组长 anchor（就近掩体压制），
## 第 2、3 人 flank_l / flank_r（先绕到目标朝向 ±60°、0.7 × combatMoveRange 的侧翼点，
## 再在那附近找掩体），其余 anchor。侧翼点每 4 s 按目标新位置重算；
## 成员离组长超过 SPREAD_MAX 视为掉队，退回 anchor。

const FLANK_ANGLE := deg_to_rad(60.0)
const FLANK_REFRESH := 4.0
const SPREAD_MAX := 40.0

var members: Array = []
var name := ""
var target: Node3D = null
var target_pos := Vector3.INF
var _roles := {}
var _flank_pts := {}
var _flank_left := 0.0


func _init(p_name := "") -> void:
	name = p_name


func add(u: Node3D) -> void:
	if not members.has(u):
		members.append(u)
	_assign()


func remove(u: Node3D) -> void:
	members.erase(u)
	_roles.erase(u.get_instance_id())
	_assign()


func leader() -> Node3D:
	for m in members:
		if is_instance_valid(m) and bool(m.get("alive")):
			return m
	return null


func alive_count() -> int:
	var n := 0
	for m in members:
		if is_instance_valid(m) and bool(m.get("alive")):
			n += 1
	return n


## 有成员看见 / 被打：整组共享目标
func share_target(t: Node3D, pos: Vector3, from: Node3D) -> void:
	target = t
	target_pos = pos
	for m in members:
		if m != from and is_instance_valid(m) and m.has_method("on_squad_target"):
			m.call("on_squad_target", t, pos)


func role_of(u: Node3D) -> String:
	var l := leader()
	if l != null and u != l and u.global_position.distance_to(l.global_position) > SPREAD_MAX:
		return "anchor"
	return str(_roles.get(u.get_instance_id(), "anchor"))


## 侧翼点（世界坐标）；anchor 返回 INF
func flank_point(u: Node3D, threat: Vector3, move_range: float, dt: float) -> Vector3:
	var role := role_of(u)
	if role == "anchor":
		return Vector3.INF
	_flank_left -= dt
	var id := u.get_instance_id()
	if _flank_left <= 0.0 or not _flank_pts.has(id):
		_flank_left = FLANK_REFRESH
		_recompute_flanks(threat, move_range)
	return _flank_pts.get(id, Vector3.INF) as Vector3


func _recompute_flanks(threat: Vector3, move_range: float) -> void:
	var l := leader()
	if l == null:
		return
	var base := Vector3(l.global_position.x - threat.x, 0.0, l.global_position.z - threat.z)
	if base.length_squared() < 0.01:
		base = Vector3(0, 0, 1)
	base = base.normalized()
	for m in members:
		if not is_instance_valid(m):
			continue
		var role := str(_roles.get(m.get_instance_id(), "anchor"))
		if role == "anchor":
			continue
		var ang := FLANK_ANGLE if role == "flank_l" else -FLANK_ANGLE
		var dir := base.rotated(Vector3.UP, ang)
		_flank_pts[m.get_instance_id()] = threat + dir * maxf(move_range * 0.7, 5.0)


func _assign() -> void:
	_roles.clear()
	var i := 0
	for m in members:
		if not is_instance_valid(m):
			continue
		var r := "anchor"
		if i == 1:
			r = "flank_l"
		elif i == 2:
			r = "flank_r"
		_roles[m.get_instance_id()] = r
		i += 1
	_flank_left = 0.0
