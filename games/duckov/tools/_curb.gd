extends Node3D
## 临时诊断：出生点朝各方向量地面剖面与挡车立面，区分"矮路缘"和"真高墙"。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_curb.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 90

var _main: Node3D = null
var _spawn := Vector3.ZERO
var _n := 0
var _done := false


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT or _done:
		return
	_done = true
	var lv := _main.get_node("LevelCollision") as LevelCollision
	_spawn = lv.spawn_position
	print("== 出生点 (%.1f, %.2f, %.1f)" % [_spawn.x, _spawn.y, _spawn.z])
	for i in 16:
		var a := TAU * float(i) / 16.0
		_scan(a)
	get_tree().quit(0)


func _scan(a: float) -> void:
	var fwd := Vector3(sin(a), 0.0, cos(a))
	var space := get_world_3d().direct_space_state
	var line := "方向 %3d°: " % int(rad_to_deg(a))
	var d := 0.0
	while d <= 12.0:
		var p := _spawn + fwd * d
		line += "%.1f:%s " % [d, _stack(space, p)]
		d += 0.5
	print(line)
	var hit := _wall(space, _spawn, fwd)
	print("   立面: %s" % hit)


## 竖直向下穿最多 3 层，返回 "顶层高/次层高/..."（区分雨棚与真地面）
func _stack(space: PhysicsDirectSpaceState3D, p: Vector3) -> String:
	var out := ""
	var y := 8.0
	for k in 3:
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(p.x, y, p.z), Vector3(p.x, -2.0, p.z), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			break
		var hp: Vector3 = r["position"]
		out += "%.2f" % hp.y
		var cn: Node3D = r["collider"] as Node3D
		var nm: String = str(cn.name) if cn != null else "?"
		if k == 0:
			out += "(%s)" % nm.substr(0, mini(nm.length(), 18))
		y = hp.y - 0.02
		if y < -1.5:
			break
		out += "/"
	return out if out != "" else "-"


## 车头高度处（底部 0.1 / 半高 0.6）水平前探 14 m，找最先挡住的立面
func _wall(space: PhysicsDirectSpaceState3D, from: Vector3, fwd: Vector3) -> String:
	var out := ""
	for h in [0.1, 0.35, 0.7]:
		var q := PhysicsRayQueryParameters3D.create(
			from + fwd * 1.7 + Vector3(0.0, h, 0.0),
			from + fwd * 15.0 + Vector3(0.0, h, 0.0), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			out += "y%.2f:通 " % h
			continue
		var hp: Vector3 = r["position"]
		var nr: Vector3 = r["normal"]
		var cn: Node3D = r["collider"] as Node3D
		out += "y%.2f:%.1fm %s n(%.2f,%.2f,%.2f)  " % [
			h, hp.distance_to(from), cn.name if cn != null else "?", nr.x, nr.y, nr.z]
	return out
