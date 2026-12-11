extends Node3D
## 俯视/侧视渲染，在角色前方若干位置插彩色标柱，用来目视判断旋转轴在哪。
## 红=当前轴(z=0)，随后依次为 z=0.2/0.4/0.6/0.8。

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(900, 900)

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
	if _frames < WARMUP or _done:
		return
	_done = true
	var player := _game.get_node("Player") as Node3D
	var cam := _game.get_node("Camera3D") as Camera3D
	var level := _game.get_node("LevelRender") as Node3D
	if level != null:
		level.visible = false
	var base := _game.get_node_or_null("Terrain") as Node3D
	if base != null:
		base.visible = false
	var cols := [Color(1, 0.05, 0.05), Color(1, 0.6, 0.05), Color(1, 1, 0.05),
		Color(0.1, 1, 0.1), Color(0.2, 0.4, 1)]
	var zs := [0.0, 0.2, 0.4, 0.6, 0.8]
	for i in range(zs.size()):
		_post(player, Vector3(0.0, 0.0, zs[i]), cols[i])
	# 洋红色柱子标出真正的旋转轴（ModelPivot）所在位置
	var pivot := player.get_node_or_null("ModelPivot") as Node3D
	if pivot != null:
		_post(player, pivot.global_position - player.global_position, Color(1.0, 0.0, 1.0))
		print("[axis] pivot offset local=%s" % str(pivot.global_position - player.global_position))
	cam.set_process(false)
	cam.far = 200.0
	cam.fov = 22.0
	cam.global_position = player.global_position + Vector3(0.0, 7.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	_save("D:/GodotProject/_axis_top2.png")
	cam.global_position = player.global_position + Vector3(7.0, 1.2, 0.0)
	cam.look_at(player.global_position + Vector3(0.0, 0.9, 0.0), Vector3.UP)
	await _two_frames()
	_save("D:/GodotProject/_axis_side2.png")
	get_tree().quit(0)


func _post(player: Node3D, off: Vector3, col: Color) -> void:
	var post := MeshInstance3D.new()
	post.mesh = CylinderMesh.new()
	var cm := post.mesh as CylinderMesh
	cm.top_radius = 0.025
	cm.bottom_radius = 0.025
	cm.height = 3.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	post.material_override = mat
	player.add_child(post)
	post.global_position = player.global_position + off + Vector3(0.0, 1.5, 0.0)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	prints("[axis] saved", path, img.save_png(path))
