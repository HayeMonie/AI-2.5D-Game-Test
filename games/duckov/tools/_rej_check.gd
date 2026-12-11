extends SceneTree
## 查被判"放弃开洞"(REJ) 的门：沿门法线两侧各 0.6 m 处，从 +30 m 往下打一条长射线，
## 看到底有没有落脚面、两侧差多少。用来判断"两侧没地面"是真没地面，还是探测距离不够。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_rej_check.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
## 名字|px,py,pz|sx,sy,sz|ya|yb|axis|thick
const REJ := [
	["SM_SnowCar01_Door_R", "318.87,-4.65,-355.96", "3.48,3.24,4.96", "X", 0.28],
	["SM_Barn_05_Door01", "569.75,0.09,-216.11", "4.53,2.97,1.99", "X", 1.33],
	["SM_School_Door_06_12", "88.57,1.20,-143.60", "3.71,2.40,1.66", "X", 0.51],
	["Pfb_Door_01", "550.70,11.77,-727.85", "4.65,2.81,4.99", "Z", 1.79],
	["SM_School_Door_06_23", "526.25,0.40,-1091.29", "3.73,2.40,1.83", "X", 0.53],
	["SM_School_Door_06_25", "317.27,0.40,-30.30", "3.71,2.40,1.82", "X", 0.51],
	["SM_School_Door_02_4", "184.27,0.23,-69.53", "1.66,2.40,3.70", "Z", 0.50],
	["SM_School_Door_06_26", "98.90,1.20,-157.80", "3.71,2.40,1.66", "X", 0.51],
	["SM_Dormit_01_Door_02_34", "460.54,0.09,-65.29", "4.04,2.40,1.40", "X", 0.84],
	["SM_Dormit_01_Door_02_35", "477.53,0.09,-122.48", "1.40,2.40,3.64", "Z", 0.44],
]
const STEP_OUT := 0.6

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_st = PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	for r in REJ:
		_check(r as Array)
	quit(0)
	return true


func _initialize() -> void:
	var ps := load(COLLISION) as PackedScene
	root.add_child(ps.instantiate())


func _check(r: Array) -> void:
	var pp := (r[1] as String).split(",")
	var ss := (r[2] as String).split(",")
	var pos := Vector3(float(pp[0]), float(pp[1]), float(pp[2]))
	var size := Vector3(float(ss[0]), float(ss[1]), float(ss[2]))
	var c := pos + size * 0.5
	var axis := Vector3(1.0, 0.0, 0.0)
	if r[3] as String == "Z":
		axis = Vector3(0.0, 0.0, 1.0)
	var reach := (r[4] as float) * 0.5 + STEP_OUT
	var ya := _down(c + axis * reach)
	var yb := _down(c - axis * reach)
	# 门洞中心上方 1.2 m 处横向打一条，看门扇本身还在不在（没开洞就是实体）
	var solid := _seg(c - axis * reach + Vector3(0.0, 1.2, 0.0),
		c + axis * reach + Vector3(0.0, 1.2, 0.0))
	print("[rej] %-28s @ (%.1f, %.1f) 轴%s  外侧地面=%s  内侧地面=%s  门扇仍挡路=%s" % [
		r[0] as String, c.x, c.z, r[3] as String, _s(ya), _s(yb), str(solid)])


func _s(y: float) -> String:
	if is_nan(y):
		return "无"
	return "%.2f" % y


func _down(at: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(at.x, 30.0, at.z), Vector3(at.x, -30.0, at.z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := _st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


func _seg(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return not _st.intersect_ray(q).is_empty()
