extends Node3D
## 统计关卡渲染体在水平面上的朝向，重点看角色出生点附近的建筑摆向。
## 用法:
##   godot --headless --path D:\GodotProject\warducks res://games/duckov/tools/_orient_probe.tscn

const LEVEL := "res://games/duckov/scenes/level34_render.scn"
const CX := 227.7
const CZ := -451.6
const R := 70.0


func _ready() -> void:
	var n := (load(LEVEL) as PackedScene).instantiate()
	add_child(n)
	var lr := n as LevelRender
	if lr == null:
		print("[orient] 根节点不是 LevelRender: ", n.get_class())
		get_tree().quit(0)
		return
	var f: PackedFloat32Array = lr.instance_transforms
	var names: PackedStringArray = lr.group_names
	var counts: PackedInt32Array = lr.group_counts
	# 每个组的网格本地 AABB（用来估算实例尺寸）
	var sizes := {}
	for child in n.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			if mmi.multimesh != null and mmi.multimesh.mesh != null:
				sizes[mmi.name] = mmi.multimesh.mesh.get_aabb().size
	var hist_all := {}
	var hist_near := {}
	var hist_near_big := {}
	var big := []
	var cursor := 0
	for gi in range(names.size()):
		var cnt: int = counts[gi]
		var lsize: Vector3 = sizes.get(names[gi], Vector3.ONE)
		for _j in range(cnt):
			var t := Transform3D(
				Vector3(f[cursor], f[cursor + 1], f[cursor + 2]),
				Vector3(f[cursor + 3], f[cursor + 4], f[cursor + 5]),
				Vector3(f[cursor + 6], f[cursor + 7], f[cursor + 8]),
				Vector3(f[cursor + 9], f[cursor + 10], f[cursor + 11]))
			cursor += 12
			var deg := rad_to_deg(t.basis.get_euler().y)
			var mod := fmod(deg, 90.0)
			if mod < 0.0:
				mod += 90.0
			var bin := int(mod / 5.0) * 5
			hist_all[bin] = hist_all.get(bin, 0) + 1
			var p := t.origin
			if absf(p.x - CX) > R or absf(p.z - CZ) > R:
				continue
			hist_near[bin] = hist_near.get(bin, 0) + 1
			var sc := t.basis.get_scale()
			var span := maxf(lsize.x * sc.x, lsize.z * sc.z)
			var hgt := lsize.y * sc.y
			if span > 2.5 and hgt > 1.2:
				hist_near_big[bin] = hist_near_big.get(bin, 0) + 1
				big.append([span, names[gi], snappedf(deg, 0.1), p, lsize * sc])
	big.sort_custom(func(a, b): return a[0] > b[0])
	_dump("全图", hist_all)
	_dump("出生点 %d m 内" % int(R), hist_near)
	_dump("出生点附近的大竖向构件(墙/楼)", hist_near_big)
	print("[orient] 附近最大的 40 个构件:")
	for i in mini(40, big.size()):
		var e = big[i]
		var s: Vector3 = e[4]
		var p: Vector3 = e[3]
		print("   %-42s yaw=%7.1f  pos=(%.0f, %.0f) size=(%.1f, %.1f, %.1f)" % [
			str(e[1]), e[2], p.x, p.z, s.x, s.y, s.z])
	get_tree().quit(0)


func _dump(tag: String, h: Dictionary) -> void:
	var keys := h.keys()
	keys.sort()
	var total := 0
	for k in keys:
		total += h[k]
	print("[orient] %s 共 %d 件, 朝向直方图(对90取模, 5度一档):" % [tag, total])
	var line := "   "
	for k in keys:
		line += "%d:%d  " % [k, h[k]]
	print(line)
