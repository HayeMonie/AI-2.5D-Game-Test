extends Node3D
## 纯 CPU 求解：对角色本体网格做蒙皮变换，算出它在 Player 局部空间里的真实质心，
## 用来判断旋转轴（Player 原点）是不是落在模型中心。不需要 GPU。

const MAIN := "res://games/duckov/scenes/main.tscn"
const BODY_PATH := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D/Player_Duck_Head"
const SKEL_PATH := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D"

var _to_pivot := Transform3D()
var _has_pivot := false
var _pivot_offset := Vector3.ZERO


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	var player := game.get_node("Player") as Node3D
	var body: MeshInstance3D = null
	var skel: Skeleton3D = null
	for n in _all(player):
		if skel == null and n is Skeleton3D:
			skel = n as Skeleton3D
		if body == null and n is MeshInstance3D and (n as MeshInstance3D).name == "Player_Duck_Head":
			body = n as MeshInstance3D
	if body == null or skel == null or body.mesh == null:
		print("[skin] missing nodes body=%s skel=%s" % [str(body), str(skel)])
		get_tree().quit(0)
		return

	var inv := player.global_transform.affine_inverse()
	var to_local := inv * skel.global_transform
	var pivot := player.get_node_or_null("ModelPivot") as Node3D
	var kids := ""
	for k in player.get_children():
		kids += k.name + " "
	print("[skin] player children: %s" % kids)
	print("[skin] player script=%s scene=%s" % [
		str(player.get_script()), str(player.scene_file_path)])
	print("[skin] pivot=%s duck_local_z=%.3f skel_local_z=%.3f" % [
		str(pivot),
		(skel.global_position - player.global_position).z,
		(skel.global_position - player.global_position).z])
	if pivot != null:
		print("[skin] pivot local z=%.3f" % (pivot.global_position - player.global_position).z)
		_has_pivot = true
		_pivot_offset = pivot.global_position - player.global_position
		_to_pivot = pivot.global_transform.affine_inverse() * skel.global_transform

	# 骨骼（已按当前姿态求解）
	print("[skin] bones=%d" % skel.get_bone_count())
	for i in range(mini(skel.get_bone_count(), 12)):
		var bp := skel.get_bone_global_pose(i)
		var p := to_local * bp.origin
		print("[skin]   bone %-22s local=(%.3f, %.3f, %.3f)" % [
			skel.get_bone_name(i), p.x, p.y, p.z])

	var arr := body.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] as PackedInt32Array
	var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
	if verts == null or verts.is_empty():
		print("[skin] no vertices")
		get_tree().quit(0)
		return
	var bpi := 4 if bones != null and bones.size() == verts.size() * 4 else 0
	var sum := Vector3.ZERO
	var box := AABB()
	var started := false
	for vi in range(verts.size()):
		var acc := Vector3.ZERO
		if bpi == 4:
			for k in range(4):
				var w: float = weights[vi * 4 + k]
				if w <= 0.0:
					continue
				var bi: int = bones[vi * 4 + k]
				var t := skel.get_bone_global_pose(bi) * skel.get_bone_rest(bi).affine_inverse()
				acc += (t * verts[vi]) * w
		else:
			acc = verts[vi]
		var p2 := to_local * acc
		sum += p2
		if not started:
			box = AABB(p2, Vector3.ZERO)
			started = true
		else:
			box = box.expand(p2)
	var c := sum / float(verts.size())
	print("[skin] verts=%d" % verts.size())
	print("[skin] body aabb local: pos=%s size=%s" % [str(box.position), str(box.size)])
	print("[skin] body centroid in player local: x=%+.3f y=%.3f z=%+.3f" % [c.x, c.y, c.z])
	print("[skin] aabb center offset: x=%+.3f z=%+.3f" % [box.get_center().x, box.get_center().z])
	_silhouette(arr, verts, bones, weights, bpi, skel, to_local, player)
	get_tree().quit(0)


## 把所有三角形投影到 XZ 平面，按面积加权求质心 —— 近似俯视轮廓的视觉中心
func _silhouette(arr: Array, verts: PackedVector3Array, bones: PackedInt32Array,
		weights: PackedFloat32Array, bpi: int, skel: Skeleton3D, to_local: Transform3D,
		player: Node3D) -> void:
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] as PackedInt32Array
	var n := idx.size() if idx != null and not idx.is_empty() else verts.size()
	var posed := PackedVector3Array()
	posed.resize(verts.size())
	for vi in range(verts.size()):
		var acc := Vector3.ZERO
		if bpi == 4:
			for k in range(4):
				var w: float = weights[vi * 4 + k]
				if w <= 0.0:
					continue
				var bi: int = bones[vi * 4 + k]
				var t := skel.get_bone_global_pose(bi) * skel.get_bone_rest(bi).affine_inverse()
				acc += (t * verts[vi]) * w
		else:
			acc = verts[vi]
		posed[vi] = to_local * acc
	var ax := 0.0
	var az := 0.0
	var area := 0.0
	var high_ax := 0.0
	var high_az := 0.0
	var high_area := 0.0
	for t in range(0, n - 2, 3):
		var i0 := idx[t] as int if idx != null and not idx.is_empty() else t
		var i1 := idx[t + 1] as int if idx != null and not idx.is_empty() else t + 1
		var i2 := idx[t + 2] as int if idx != null and not idx.is_empty() else t + 2
		var p0 := posed[i0]
		var p1 := posed[i1]
		var p2 := posed[i2]
		var a2 := absf((p1.x - p0.x) * (p2.z - p0.z) - (p2.x - p0.x) * (p1.z - p0.z)) * 0.5
		if a2 <= 0.0:
			continue
		var cx := (p0.x + p1.x + p2.x) / 3.0
		var cz := (p0.z + p1.z + p2.z) / 3.0
		area += a2
		ax += cx * a2
		az += cz * a2
		if (p0.y + p1.y + p2.y) / 3.0 > 0.45:
			high_area += a2
			high_ax += cx * a2
			high_az += cz * a2
	if area <= 0.0:
		print("[skin] no triangles")
		return
	print("[skin] top-down silhouette centroid: x=%+.3f z=%+.3f (tris=%d)" % [
		ax / area, az / area, n / 3])
	_all_meshes(player, skel)
	if _has_pivot:
		var off := _pivot_offset
		print("[skin] silhouette centroid relative to ModelPivot (rotation axis): x=%+.3f z=%+.3f" % [
			ax / area - off.x, az / area - off.z])
	if high_area > 0.0:
		print("[skin] upper-body (y>0.45) silhouette centroid: x=%+.3f z=%+.3f" % [
			high_ax / high_area, high_az / high_area])


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out


## 全部可见网格（本体 + 帽子 + 衣服 + 自带枪）投影到 XZ 后的面积质心
func _all_meshes(player: Node3D, skel: Skeleton3D) -> void:
	var skel_to_player := player.global_transform.affine_inverse() * skel.global_transform
	var ax := 0.0
	var az := 0.0
	var area := 0.0
	var tris := 0
	for nd in _all(player):
		var mi := nd as MeshInstance3D
		if mi == null or not mi.visible or mi.mesh == null:
			continue
		if mi.get_parent() is Skeleton3D or mi.name.begins_with("Player_Duck"):
			pass
		for s in range(mi.mesh.get_surface_count()):
			var arr := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] as PackedInt32Array
			if verts == null or verts.is_empty():
				continue
			var braw = arr[Mesh.ARRAY_BONES]
			var bones: PackedInt32Array = (braw as PackedInt32Array) if (braw is PackedInt32Array) else PackedInt32Array()
			var wraw = arr[Mesh.ARRAY_WEIGHTS]
			var weights: PackedFloat32Array = (wraw as PackedFloat32Array) if (wraw is PackedFloat32Array) else PackedFloat32Array()
			var bpi := 4 if bones != null and bones.size() == verts.size() * 4 else 0
			var skinned := bpi == 4 and mi.get_parent() is Skeleton3D
			var m2p := Transform3D()
			if skinned:
				m2p = skel_to_player
			else:
				m2p = player.global_transform.affine_inverse() * mi.global_transform
			var posed := PackedVector3Array()
			posed.resize(verts.size())
			for vi in range(verts.size()):
				var acc := Vector3.ZERO
				if skinned:
					for k in range(4):
						var w: float = weights[vi * 4 + k]
						if w <= 0.0:
							continue
						var bi: int = bones[vi * 4 + k]
						var t := skel.get_bone_global_pose(bi) * skel.get_bone_rest(bi).affine_inverse()
						acc += (t * verts[vi]) * w
				else:
					acc = verts[vi]
				posed[vi] = m2p * acc
			var n := idx.size() if idx != null and not idx.is_empty() else verts.size()
			for t2 in range(0, n - 2, 3):
				var i0 := idx[t2] as int if idx != null and not idx.is_empty() else t2
				var i1 := idx[t2 + 1] as int if idx != null and not idx.is_empty() else t2 + 1
				var i2 := idx[t2 + 2] as int if idx != null and not idx.is_empty() else t2 + 2
				var p0 := posed[i0]
				var p1 := posed[i1]
				var p2 := posed[i2]
				var a2 := absf((p1.x - p0.x) * (p2.z - p0.z) - (p2.x - p0.x) * (p1.z - p0.z)) * 0.5
				if a2 <= 0.0:
					continue
				area += a2
				ax += (p0.x + p1.x + p2.x) / 3.0 * a2
				az += (p0.z + p1.z + p2.z) / 3.0 * a2
				tris += 1
	if area <= 0.0:
		return
	print("[skin] ALL visible meshes silhouette centroid: x=%+.3f z=%+.3f (tris=%d)" % [
		ax / area, az / area, tris])
	if _has_pivot:
		print("[skin]   -> relative to rotation axis: x=%+.3f z=%+.3f" % [
			ax / area - _pivot_offset.x, az / area - _pivot_offset.z])
