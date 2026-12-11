extends SceneTree
## 碰撞层体检：沿某条轴打射线，看烘焙出来的静态体到底实体不实体。
##
##   CPROBE="轴:Z|X,起点,终点,步长,另一轴,高度" 例: CPROBE="Z,-521,-530,260.3,1.0"
##   CPROBE="S<步>;" 支持多段，分号分隔
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_cprobe.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const CAP_R := 0.35
const CAP_H := 1.4
const STAND_Y := 1.0

var _frame := 0
var _cap: CapsuleShape3D = null


func _initialize() -> void:
	root.add_child((load(COLLISION) as PackedScene).instantiate())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	var st := root.get_world_3d().direct_space_state
	if st == null:
		quit(1)
		return true
	_diag(st)
	_shapes(st)
	_run(st)
	quit(0)
	return true


## CPROBE_SHAPE="x,z;x,z"：这些点上用角色胶囊问"谁挡住了"
func _shapes(st: PhysicsDirectSpaceState3D) -> void:
	var raw := OS.get_environment("CPROBE_SHAPE")
	if raw.is_empty():
		return
	_cap = CapsuleShape3D.new()
	_cap.radius = CAP_R
	_cap.height = CAP_H
	for item in raw.split(";", false):
		var p := (item as String).split(",", false)
		if p.size() < 2:
			continue
		var x := float(p[0])
		var z := float(p[1])
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = _cap
		q.transform = Transform3D(Basis.IDENTITY, Vector3(x, STAND_Y, z))
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.margin = 0.02
		var res := st.intersect_shape(q, 8)
		if res.is_empty():
			print("[cprobe] (%.2f,%.2f) 空" % [x, z])
			continue
		var names := PackedStringArray()
		for r in res:
			var col = r.get("collider", null)
			names.append((col as Node).name if col != null else "?")
		print("[cprobe] (%.2f,%.2f) 挡住的有: %s" % [x, z, " ".join(names)])


func _diag(st: PhysicsDirectSpaceState3D) -> void:
	var bodies := 0
	for n in root.get_children():
		if n is Node3D:
			for c in (n as Node).find_children("*", "Node3D", true, false):
				if c is CollisionObject3D:
					bodies += 1
	print("[cprobe] CollisionObject3D=%d" % bodies)
	var q := PhysicsRayQueryParameters3D.create(Vector3(262.7, 8.0, -525.0), Vector3(262.7, -5.0, -525.0))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := st.intersect_ray(q)
	print("[cprobe] 垂线自检: %s" % (str(hit) if not hit.is_empty() else "空"))
	var q2 := PhysicsRayQueryParameters3D.create(Vector3(262.7, 1.0, -521.0), Vector3(262.7, 1.0, -530.0))
	q2.collide_with_bodies = true
	q2.collide_with_areas = false
	var hit2 := st.intersect_ray(q2)
	print("[cprobe] 门洞横穿自检: %s" % (str(hit2) if not hit2.is_empty() else "空"))


func _ray(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> Array:
	var out: Array = []
	var from := a
	for _i in range(12):
		var q := PhysicsRayQueryParameters3D.create(from, b)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit := st.intersect_ray(q)
		if hit.is_empty():
			break
		var pos: Vector3 = hit["position"] as Vector3
		var who := "?"
		var col = hit.get("collider", null)
		if col != null:
			who = (col as Node).name
		out.append([pos, who])
		from = pos + (b - a).normalized() * 0.01
	return out


func _run(st: PhysicsDirectSpaceState3D) -> void:
	var raw := OS.get_environment("CPROBE")
	if raw.is_empty():
		print("[cprobe] CPROBE 为空")
		return
	for item in raw.split(";", false):
		var p := (item as String).split(",", false)
		if p.size() < 5:
			continue
		var axis: String = (p[0] as String).strip_edges().to_upper()
		var a0 := float(p[1])
		var a1 := float(p[2])
		var oth := float(p[3])
		var y := float(p[4])
		var step := 0.25
		if p.size() > 5:
			step = float(p[5])
		var n: int = maxi(1, int(round(absf(a1 - a0) / step)))
		print("[cprobe] 轴=%s 另一轴=%.2f y=%.2f  %.2f -> %.2f  步 %.2f" % [
			axis, oth, y, a0, a1, step])
		for i in range(n + 1):
			var t: float = a0 + (a1 - a0) * float(i) / float(n)
			var src := Vector3()
			var dst := Vector3()
			if axis == "Z":
				src = Vector3(oth, y, t)
				dst = Vector3(oth, y, a1)
			else:
				src = Vector3(t, y, oth)
				dst = Vector3(a1, y, oth)
			var hits := _ray(st, src, dst)
			var parts := PackedStringArray()
			for h in hits:
				var pos: Vector3 = h[0] as Vector3
				parts.append("%s@%.2f" % [h[1] as String, pos.z if axis == "Z" else pos.x])
			print("   %s=%.2f hits=%d  %s" % [
				axis, t, hits.size(), " ".join(parts)])
