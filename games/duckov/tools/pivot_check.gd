extends Node3D
## 旋转轴校验：把模型分别绕「Player 原点」和「ModelPivot」转一圈，
## 测量身体网格在世界 XZ 平面上的质心漂移半径。轴若正好在模型中心，
## 质心应该几乎不动；轴偏心 0.23 m 时质心会画出一个半径 0.23 m 的圆。
const MAIN := "res://games/duckov/scenes/main.tscn"
const BODY := "Player_Duck_Head"


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	var player := game.get_node("Player") as Node3D
	player.set_process(false)
	player.set_physics_process(false)
	var skel: Skeleton3D = null
	var body: MeshInstance3D = null
	for n in _all(player):
		if skel == null and n is Skeleton3D:
			skel = n as Skeleton3D
		if body == null and n is MeshInstance3D and n.name == BODY:
			body = n as MeshInstance3D
	if skel == null or body == null or body.mesh == null:
		print("[pivot] missing skel=%s body=%s" % [str(skel), str(body)])
		get_tree().quit(0)
		return
	var pivot := player.get_node_or_null("ModelPivot") as Node3D
	print("[pivot] ModelPivot=%s" % str(pivot))
	var arr := body.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] as PackedInt32Array
	var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
	var bpi := 4 if bones != null and bones.size() == verts.size() * 4 else 0
	print("[pivot] verts=%d skinned=%s" % [verts.size(), str(bpi == 4)])

	_measure("绕 ModelPivot（当前实现）", player, pivot, skel, verts, bones, weights, bpi, true)
	if pivot != null:
		pivot.rotation.y = 0.0
	_measure("绕 Player 原点（修复前）", player, null, skel, verts, bones, weights, bpi, false)
	get_tree().quit(0)


## target 为 null 时直接转 player 本体；use_pivot 时转 ModelPivot。
func _measure(label: String, player: Node3D, pivot: Node3D, skel: Skeleton3D,
		verts: PackedVector3Array, bones: PackedInt32Array, weights: PackedFloat32Array,
		bpi: int, use_pivot: bool) -> void:
	var pts: Array[Vector2] = []
	var target: Node3D = pivot if use_pivot else player
	for i in range(24):
		target.rotation.y = TAU * float(i) / 24.0
		var g := skel.global_transform
		var c := Vector2.ZERO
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
			var p := g * acc
			c += Vector2(p.x, p.z)
		pts.append(c / float(verts.size()))
	target.rotation.y = 0.0
	var mean := Vector2.ZERO
	for p in pts:
		mean += p
	mean /= float(pts.size())
	var r := 0.0
	for p in pts:
		r = maxf(r, p.distance_to(mean))
	print("[pivot] %-24s 质心漂移半径=%.3f m  (轴偏心量≈半径)" % [label, r])


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out
