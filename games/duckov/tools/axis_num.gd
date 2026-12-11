extends Node3D
## 数值检查：角色可见网格相对 Player 原点（旋转轴）的水平偏移。
## 理想情况下偏移应接近 0，否则转身时模型会绕着偏离自身中心的轴公转。

const MAIN := "res://games/duckov/scenes/main.tscn"


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	var player := game.get_node("Player") as Node3D
	var duck := player.get_node("Duck") as Node3D
	var inv := player.global_transform.affine_inverse()
	var box := AABB()
	var started := false
	var count := 0
	for n in _all(duck):
		var mi := n as MeshInstance3D
		if mi == null or not mi.visible or mi.mesh == null:
			continue
		var m := inv * mi.global_transform
		var a := mi.mesh.get_aabb()
		var c0 := m * a.get_center()
		print("[axis]   mesh %-28s center=(%.2f, %.2f, %.2f) size=(%.2f, %.2f, %.2f)" % [
			mi.name, c0.x, c0.y, c0.z,
			(m.basis * a.size).x, (m.basis * a.size).y, (m.basis * a.size).z])
		for i in range(8):
			var p := m * a.get_endpoint(i)
			if not started:
				box = AABB(p, Vector3.ZERO)
				started = true
			else:
				box = box.expand(p)
		count += 1
	print("[axis] meshes=%d" % count)
	print("[axis] duck node tree:")
	_dump(duck, 0)
	print("[axis] aabb in player local: pos=%s size=%s" % [str(box.position), str(box.size)])
	print("[axis] center offset from rotation axis: x=%.3f z=%.3f (y center=%.3f)" % [
		box.get_center().x, box.get_center().z, box.get_center().y])
	get_tree().quit(0)


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out


func _dump(n: Node, depth: int) -> void:
	var pad := ""
	for i in range(depth):
		pad += "  "
	var kind := n.get_class()
	var extra := ""
	if n is MeshInstance3D:
		var mi2 := n as MeshInstance3D
		extra = " mesh=" + (mi2.mesh.resource_name if mi2.mesh != null else "null") + " visible=" + str(mi2.visible)
	print("[axis] %s%s %s%s" % [pad, n.name, kind, extra])
	for c in n.get_children():
		_dump(c, depth + 1)
