extends Node3D
# 临时诊断：在真实关卡里把角色放稳，分别测
#   1) 物理碰撞地面的高度（决定 player.y 停在哪）
#   2) 关卡"看得见"的可视地面高度（对渲染网格做三角求交）
# 两者之差 + 模型脚底偏移，就能判断角色站立时到底离不离地。
# 用法: godot --headless --path <proj> res://games/duckov/tools/ground_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const CHAR_SCALE := 108.79469
const FOOT_LOCAL_Y := 0.416  # 静止轮廓底（模型空间）
const WAIT := 150

var _player: Node3D = null
var _n := 0


func _ready() -> void:
	var inst := (load(MAIN) as PackedScene).instantiate()
	add_child(inst)
	_player = inst.get_node("Player") as Node3D


func _physics_process(_delta: float) -> void:
	_n += 1
	if _n < WAIT:
		return
	if _n > WAIT:
		return
	var p: Vector3 = _player.global_position
	print("[ground] player.y=%.3f  is_on_floor=%s" % [
		p.y, str((_player as CharacterBody3D).is_on_floor())])

	# 1) 碰撞地面
	var st := _player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, p.y + 40.0, p.z), Vector3(p.x, p.y - 40.0, p.z))
	q.exclude = [(_player as CharacterBody3D).get_rid()]
	var r := st.intersect_ray(q)
	if not r.is_empty():
		print("[ground] collision floor y=%.3f  (player.y - floor = %.3f)" % [
			(r["position"] as Vector3).y, p.y - (r["position"] as Vector3).y])
	else:
		print("[ground] collision floor: no hit")

	# 2) 可视地面（只看角色脚下附近，别把屋顶当成地面）
	var vy := _visual_floor(get_tree().current_scene,
		Vector3(p.x, p.y + 20.0, p.z), p.y + 1.0)
	if vy == -1e9:
		print("[ground] visual floor: no hit")
	else:
		print("[ground] visual floor y=%.3f" % vy)
		print("[ground] feet(player.y + %.3f) - visual floor = %.3f" % [
			FOOT_LOCAL_Y, p.y + FOOT_LOCAL_Y - vy])
	get_tree().quit(0)


# 向下打射线，对附近的可视网格手工做三角求交，返回最高的命中高度
func _visual_floor(root: Node, from: Vector3, ceiling: float) -> float:
	var best := -1e9
	var meshes: Array[MeshInstance3D] = []
	_collect(root, meshes)
	for mi in meshes:
		var m := mi.mesh
		if m == null:
			continue
		var gp: Vector3 = mi.global_position
		if Vector2(gp.x - from.x, gp.z - from.z).length() > 60.0:
			continue
		var inv := mi.global_transform.affine_inverse()
		var o := inv * from
		var d := (inv.basis * Vector3(0.0, -1.0, 0.0)).normalized()
		var faces := m.get_faces()
		var n: int = faces.size() / 3
		for i in n:
			var a: Vector3 = faces[i * 3]
			var b: Vector3 = faces[i * 3 + 1]
			var c: Vector3 = faces[i * 3 + 2]
			var hit: Variant = _tri(o, d, a, b, c)
			if hit == null:
				continue
			var wy: float = (mi.global_transform * (hit as Vector3)).y
			if wy > best and wy < ceiling:
				best = wy
	return best


# Moller-Trumbore，返回交点或是 null
func _tri(o: Vector3, d: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Variant:
	var e1 := b - a
	var e2 := c - a
	var pv := d.cross(e2)
	var det: float = e1.dot(pv)
	if absf(det) < 1e-9:
		return null
	var inv_det: float = 1.0 / det
	var tv := o - a
	var uu: float = tv.dot(pv) * inv_det
	if uu < 0.0 or uu > 1.0:
		return null
	var qv := tv.cross(e1)
	var vv: float = d.dot(qv) * inv_det
	if vv < 0.0 or uu + vv > 1.0:
		return null
	var tt: float = e2.dot(qv) * inv_det
	if tt <= 0.0:
		return null
	return o + d * tt


func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	var mi := n as MeshInstance3D
	if mi != null:
		out.append(mi)
	for c in n.get_children():
		_collect(c, out)
