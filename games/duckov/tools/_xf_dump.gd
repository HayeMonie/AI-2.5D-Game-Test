extends SceneTree
## 打印 unity_level34.tscn 里某个节点的世界变换和世界 AABB，用来核对
## tools/_tscn.py 的解析结果跟引擎一致不一致。
##
##   XF_NAME=SM_Shop_01_Wall
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_xf_dump.gd

const LEVEL := "res://games/duckov/art/level/unity_level34.tscn"


func _initialize() -> void:
	var want := OS.get_environment("XF_NAME")
	var ps := load(LEVEL) as PackedScene
	if ps == null:
		push_error("读不到 " + LEVEL)
		quit(1)
		return
	var inst := ps.instantiate()
	root.add_child(inst)
	var base: Transform3D = inst.transform
	var hits := 0
	for m in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if not mi.name.contains(want):
			continue
		hits += 1
		var xf: Transform3D = base * mi.transform
		var ab: AABB = xf * mi.mesh.get_aabb()
		print("[xf] %s parent=%s" % [mi.name, mi.get_parent().name])
		print("     local=%s" % str(mi.transform))
		print("     base=%s" % str(base))
		print("     world=%s" % str(xf))
		print("     aabb x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % [
			ab.position.x, ab.end.x, ab.position.y, ab.end.y, ab.position.z, ab.end.z])
	print("[xf] 命中 %d 个实例" % hits)
	quit(0)
