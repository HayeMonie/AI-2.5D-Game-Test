extends Node3D
## 朝向探针：把骨架所有骨骼在 Player 局部空间的位置打出来（看头/尾谁在前），
## 再渲一张顶视图，用四色柱子标出模型局部 +X / +Z / -X / -Z 分别指向哪。
const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(900, 900)
const SKEL := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D"
const BODY := "Player_Duck_Head"

var _frames := 0
var _done := false
var _vp: SubViewport = null
var _game: Node = null


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < 150 or _done:
		return
	_done = true
	var player := _game.get_node("Player") as Node3D
	var cam := _game.get_node("Camera3D") as Camera3D
	var skel := player.get_node(SKEL) as Skeleton3D
	var to_local := player.global_transform.affine_inverse() * skel.global_transform
	print("[face] player yaw(root)=%.1f pivot_yaw=%.1f" % [
		rad_to_deg(player.rotation.y),
		rad_to_deg((player.get_node("ModelPivot") as Node3D).rotation.y)])
	for i in range(skel.get_bone_count()):
		var p := to_local * skel.get_bone_global_pose(i).origin
		print("[face]   %-20s local=(%+.3f, %+.3f, %+.3f)" % [skel.get_bone_name(i), p.x, p.y, p.z])
	# 头部（高处）顶点相对整体质心的偏移 = 模型正面的经验方向
	var body := player.get_node("ModelPivot/Duck/Art/DuckV2_2/Skeleton3D/" + BODY) as MeshInstance3D
	if body != null and body.mesh != null:
		_head_dir(body, to_local, skel)
	var level := _game.get_node("LevelRender") as Node3D
	if level != null:
		level.visible = false
	var base := _game.get_node_or_null("Terrain") as Node3D
	if base != null:
		base.visible = false
	cam.set_process(false)
	cam.far = 200.0
	cam.fov = 24.0
	var pivot := player.get_node("ModelPivot") as Node3D
	var c := pivot.global_position
	_post(c, Vector3(1.3, 0.0, 0.0), Color(1.0, 0.1, 0.1))    # +X 红
	_post(c, Vector3(0.0, 0.0, 1.3), Color(0.1, 1.0, 0.1))    # +Z 绿
	_post(c, Vector3(-1.3, 0.0, 0.0), Color(0.2, 0.3, 1.0))   # -X 蓝
	_post(c, Vector3(0.0, 0.0, -1.3), Color(1.0, 0.9, 0.1))   # -Z 黄
	cam.global_position = c + Vector3(0.0, 6.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two()
	_save("D:/GodotProject/_facing_top.png")
	# 侧后方 3/4 视角，便于看清喙和枪的朝向
	cam.fov = 40.0
	cam.global_position = c + Vector3(0.0, 2.2, 4.0)
	cam.look_at(c + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	await _two()
	_save("D:/GodotProject/_facing_side.png")
	get_tree().quit(0)


func _head_dir(body: MeshInstance3D, to_local: Transform3D, skel: Skeleton3D) -> void:
	var arr := body.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] as PackedInt32Array
	var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
	var bpi := 4 if bones != null and bones.size() == verts.size() * 4 else 0
	var lo := Vector2.ZERO
	var lo_n := 0
	var hi := Vector2.ZERO
	var hi_n := 0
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
		var p := to_local * acc
		if p.y > 1.05:
			hi += Vector2(p.x, p.z)
			hi_n += 1
		elif p.y < 0.45:
			lo += Vector2(p.x, p.z)
			lo_n += 1
	if lo_n == 0 or hi_n == 0:
		return
	lo /= float(lo_n)
	hi /= float(hi_n)
	var d := hi - lo
	print("[face] 上半身(头部)质心=(%+.3f, %+.3f) 下半身(脚)=(%+.3f, %+.3f)" % [hi.x, hi.y, lo.x, lo.y])
	print("[face] 头相对脚的偏移方向=(%+.3f, %+.3f) -> 该方向即模型正面" % [d.x, d.y])


func _post(c: Vector3, off: Vector3, col: Color) -> void:
	var post := MeshInstance3D.new()
	post.mesh = CylinderMesh.new()
	var cm := post.mesh as CylinderMesh
	cm.top_radius = 0.03
	cm.bottom_radius = 0.03
	cm.height = 2.4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	post.material_override = mat
	add_child(post)
	post.global_position = c + off + Vector3(0.0, 1.2, 0.0)


func _two() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	prints("[face] saved", path, img.save_png(path))
