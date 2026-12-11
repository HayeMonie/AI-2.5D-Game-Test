extends SceneTree
## 查"尺寸超限、连洞都没开"的大门（石门 / 破门 / 加油站门）到底通不通：
## 先在关卡网格里找到它们的世界位置，再到烘焙好的碰撞体里横穿打射线。
## 用法:
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/_gate_check.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"
const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const TARGETS := [
	"Pfb_Stone_Door_Broken",
	"Stone_Door_Bro",
	"Stone_Door_Bro_1",
	"DesertGasStation_Door",
	"SM_School_Door_02_1",
]
const HEIGHTS := [0.3, 0.9, 1.5]

var _frame := 0
var _st: PhysicsDirectSpaceState3D = null
var _found: Array = []


func _initialize() -> void:
	var lv := (load(LEVEL) as PackedScene).instantiate()
	root.add_child(lv)
	for n in _all(lv):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if TARGETS.has(mi.name):
			_found.append({"name": mi.name, "ab": _world_xf(mi) * mi.mesh.get_aabb()})
	root.remove_child(lv)
	lv.free()
	var co := (load(COLLISION) as PackedScene).instantiate()
	root.add_child(co)
	print("[gate] 找到 %d 个" % _found.size())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 5:
		return false
	_st = PhysicsServer3D.space_get_direct_state(root.get_world_3d().space)
	for f in _found:
		_check(f as Dictionary)
	quit(0)
	return true


func _check(f: Dictionary) -> void:
	var ab: AABB = f["ab"] as AABB
	var c := ab.get_center()
	# 沿较薄的那条水平轴穿过去
	var axis := Vector3(1.0, 0.0, 0.0)
	if ab.size.z < ab.size.x:
		axis = Vector3(0.0, 0.0, 1.0)
	var reach := maxf(3.0, (ab.size.x if axis.x > 0.5 else ab.size.z) * 0.5 + 1.0)
	var blocked := false
	var who := ""
	var base := Vector3(c.x, ab.position.y, c.z)
	for h in HEIGHTS:
		var a := base + Vector3(0.0, h as float, 0.0) - axis * reach
		var b := base + Vector3(0.0, h as float, 0.0) + axis * reach
		var q := PhysicsRayQueryParameters3D.create(a, b)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit := _st.intersect_ray(q)
		if hit.is_empty():
			continue
		blocked = true
		var body := hit["collider"] as Node
		if body != null and body.has_meta("src_mesh"):
			who = body.get_meta("src_mesh") as String
		break
	print("[gate] %-24s @ (%.1f, %.1f, %.1f) 尺寸 %.1fx%.1fx%.1f  %s%s" % [
		f["name"] as String, c.x, ab.position.y, c.z,
		ab.size.x, ab.size.y, ab.size.z,
		"能穿过" if not blocked else "被挡住",
		"" if who.is_empty() else (" -> " + who)])


func _world_xf(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = n
	while cur != null:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
