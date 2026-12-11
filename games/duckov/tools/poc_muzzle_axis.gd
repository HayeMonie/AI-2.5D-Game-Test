extends Node3D
## 测量枪模型的真实枪口轴：Muzzle 标记相对 Model 原点的方向，在 Model 局部坐标里是哪个轴。
## 这是弹道/对齐器方向判断的地基 —— 之前一直假设是 +Z，从未验证。

func _ready() -> void:
	var weapon := (load("res://games/duckov/scenes/weapon.tscn") as PackedScene).instantiate()
	add_child(weapon)
	await get_tree().process_frame
	var model := weapon.get_node_or_null("Model") as Node3D
	var muzzle := weapon.get_node_or_null("Model/Muzzle") as Node3D
	if model == null or muzzle == null:
		print("MUAXIS missing Model/Muzzle")
		get_tree().quit(1)
		return
	# 强制应用一把枪（默认 loadout）
	if weapon.has_method("get_build"):
		var build = weapon.call("get_build")
		print("MUAXIS build=%s" % str(build))
	var mp: Vector3 = model.position
	var mz: Vector3 = muzzle.position
	var local_dir := mz - mp
	print("MUAXIS model.pos=%s muzzle.pos=%s" % [str(mp), str(mz)])
	print("MUAXIS muzzle local dir=%s (from Model origin)" % str(local_dir))
	var n := local_dir.normalized()
	# 判断最接近哪个主轴
	var axes := {"+X": Vector3.RIGHT, "-X": Vector3.LEFT, "+Y": Vector3.UP,
		"-Y": Vector3.DOWN, "+Z": Vector3.BACK, "-Z": Vector3.FORWARD}
	var best := ""
	var best_dot := -2.0
	for k in axes.keys():
		var d := n.dot(axes[k])
		if d > best_dot:
			best_dot = d
			best = k
	print("MUAXIS dominant axis=%s dot=%.3f" % [best, best_dot])
	# 枪 mesh 的包围盒长轴（枪身方向）
	var gun := weapon.get_node_or_null("Model/Gun") as MeshInstance3D
	if gun != null and gun.mesh != null:
		var aabb := gun.mesh.get_aabb()
		print("MUAXIS gun aabb size=%s center=%s" % [str(aabb.size), str(aabb.position)])
	print("MUAXIS DONE")
	get_tree().quit(0)
