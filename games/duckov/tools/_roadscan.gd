extends Node3D
## 临时诊断：沿出生点的两条轴扫地面高度 + 找出挡车的碰撞体。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_roadscan.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 90

var _main: Node3D = null
var _n := 0
var _spawn := Vector3.ZERO


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n > WAIT:
		return
	var lv := _main.get_node("LevelCollision") as LevelCollision
	_spawn = lv.spawn_position
	var space := get_world_3d().direct_space_state
	print("[roadscan] spawn=%s" % str(_spawn))
	_scan(space, Vector3(1.0, 0.0, 0.0), "东 +X")
	_scan(space, Vector3(-1.0, 0.0, 0.0), "西 -X")
	_scan(space, Vector3(0.0, 0.0, 1.0), "北 +Z")
	_scan(space, Vector3(0.0, 0.0, -1.0), "南 -Z")
	_what_blocks(space, Vector3(235.0, 0.0, -451.6), 0.0)
	_what_blocks(space, Vector3(232.7, 0.0, -446.4), deg_to_rad(45.0))
	get_tree().quit(0)


## 沿一个方向每 0.5 m 取一次地面高度，看有没有台阶
func _scan(space: PhysicsDirectSpaceState3D, dir: Vector3, label: String) -> void:
	var out: Array[String] = []
	for i in 61:
		var p := _spawn + dir * (float(i) * 0.5)
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(p.x, 40.0, p.z), Vector3(p.x, -40.0, p.z), 1)
		q.collide_with_bodies = true
		var r := space.intersect_ray(q)
		if r.is_empty():
			out.append("--")
			continue
		var name := str((r["collider"] as Node).name)
		var tag := "T" if name == "Terrain" else "L"
		out.append("%s%.2f" % [tag, float((r["position"] as Vector3).y)])
	print("[roadscan] %s: %s" % [label, " ".join(out)])


func _what_blocks(space: PhysicsDirectSpaceState3D, at: Vector3, yaw: float) -> void:
	var box := BoxShape3D.new()
	box.size = Vector3(1.9, 1.25, 3.2)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.transform = Transform3D(Basis.IDENTITY.rotated(Vector3.UP, yaw), at + Vector3(0.0, 0.63, 0.0))
	q.collision_mask = 1
	var hits := space.intersect_shape(q, 16)
	print("[roadscan] (%s) 车身占位处重叠 %d 个：" % [str(at), hits.size()])
	for h in hits:
		var b := h["collider"] as Node3D
		if b == null:
			continue
		print("    %s owner=%s shape=%s depth=%.2f" % [
			b.name, str(b.owner.name if b.owner != null else "-"),
			str(h["shape"]), float(h.get("depth", 0.0))])

	# 车头前方 1 m 处，从车顶到车底打一排水平射线，看撞的是什么、在哪一层
	for h in [0.1, 0.3, 0.6, 0.9, 1.2]:
		var a := 1.0
		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var f := at + fwd * (1.6 + a) + Vector3(0.0, h, 0.0)
		var t := at + fwd * 6.0 + Vector3(0.0, h, 0.0)
		var rq := PhysicsRayQueryParameters3D.create(f, t, 1)
		rq.collide_with_bodies = true
		var rr := space.intersect_ray(rq)
		if rr.is_empty():
			print("    y+%.1f 无命中" % h)
			continue
		var hp: Vector3 = rr["position"]
		var nn: Vector3 = rr["normal"]
		print("    y+%.1f 撞 %s 于 (%.1f, %.2f, %.1f) 法线=(%.2f,%.2f,%.2f)" % [
			h, str((rr["collider"] as Node).name), hp.x, hp.y, hp.z, nn.x, nn.y, nn.z])
