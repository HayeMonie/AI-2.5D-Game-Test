extends Node3D
## 临时诊断：把挡车的 B1773_Test_RoadMoulder02 翻出来看它的碰撞体形态，
## 并在车被卡住的那一段做精细横断面。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_moulder.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 90
const NAME := "B1773_Test_RoadMoulder02"

var _main: Node3D = null
var _n := 0


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n > WAIT:
		return
	var space := get_world_3d().direct_space_state
	var lv := _main.get_node("LevelCollision")
	print("[moulder] 找 %s" % NAME)
	for b in lv.get_children():
		var sb := b as StaticBody3D
		if sb == null:
			continue
		var found := false
		for c in sb.get_children():
			if c is CollisionShape3D or c is CollisionPolygon3D:
				found = true
		if not found:
			continue
		if not _has(sb):
			continue
		print("  body=%s  pos=%s" % [sb.name, str(sb.global_position)])
		var i := 0
		for c in sb.get_children():
			var cs := c as CollisionShape3D
			if cs == null or cs.shape == null:
				continue
			var aabb: AABB = cs.shape.get_debug_mesh().get_aabb()
			var gt: Transform3D = cs.global_transform
			var mn: Vector3 = gt * aabb.position
			var mx: Vector3 = gt * aabb.end
			print("    shape#%d %s local_aabb=%s  world min=(%.2f,%.2f,%.2f) max=(%.2f,%.2f,%.2f)" % [
				i, cs.shape.get_class(), str(aabb.size), mn.x, mn.y, mn.z, mx.x, mx.y, mx.z])
			i += 1
	_cross(space)
	get_tree().quit(0)


func _has(n: Node) -> bool:
	if n.name == NAME:
		return true
	for c in n.get_children():
		if _has(c):
			return true
	return false


## 沿 +X 每 0.1 m 取地面最高点，找台阶
func _cross(space: PhysicsDirectSpaceState3D) -> void:
	var out: Array[String] = []
	for i in 81:
		var x := 233.0 + float(i) * 0.1
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(x, 20.0, -451.6), Vector3(x, -20.0, -451.6), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			out.append("--")
			continue
		out.append("%.2f" % float((r["position"] as Vector3).y))
	print("[moulder] z=-451.6 沿 +X 每 0.1 m 地面高度 (x=233.0 起)：")
	print("  " + " ".join(out))
