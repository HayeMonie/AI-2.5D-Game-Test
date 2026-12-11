extends Node3D
## 诊断：在给定坐标向 8 个方向打水平射线（多个高度），看是什么挡住了角色。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _space: PhysicsDirectSpaceState3D = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	_space = get_world_3d().direct_space_state
	var spots: Array[Vector3] = [
		Vector3(237.2, 0.0, -692.4),
		Vector3(237.2, 0.0, -690.0),
		Vector3(240.0, 0.0, -692.4),
		Vector3(237.2, 0.0, -686.0),
	]
	for s in spots:
		_dump(s as Vector3)
	# 高度剖面：z=-692 沿 x 从 225 到 260
	var line := ""
	for x in range(225, 261):
		var h := _down(Vector3(float(x), 0.0, -692.0))
		line += "%d:%.2f  " % [x, h]
	print("[probe] height profile z=-692\n" + line)
	var line2 := ""
	for z in range(-700, -679):
		var h2 := _down(Vector3(237.0, 0.0, float(z)))
		line2 += "%d:%.2f  " % [z, h2]
	print("[probe] height profile x=237\n" + line2)
	get_tree().quit(0)


func _dump(p: Vector3) -> void:
	print("[probe] at %s" % str(p))
	var dirs := {
		"+Z": Vector3(0, 0, 1), "-Z": Vector3(0, 0, -1),
		"+X": Vector3(1, 0, 0), "-X": Vector3(-1, 0, 0),
	}
	for k in dirs.keys():
		var d: Vector3 = dirs[k] as Vector3
		var out := ""
		for hy in [0.25, 0.9, 1.5]:
			var q := PhysicsRayQueryParameters3D.create(
				p + Vector3.UP * hy, p + Vector3.UP * hy + d * 16.0)
			var hit := _space.intersect_ray(q)
			if hit.is_empty():
				out += "y%.2f:clear  " % hy
			else:
				var hp: Vector3 = hit["position"] as Vector3
				out += "y%.2f:%.1fm(%s)  " % [hy, p.distance_to(hp), str(hit["collider"])]
		print("   %s %s" % [k, out])


func _down(p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, 420.0, p.z), Vector3(p.x, -320.0, p.z))
	var hit := _space.intersect_ray(q)
	return NAN if hit.is_empty() else (hit["position"] as Vector3).y
