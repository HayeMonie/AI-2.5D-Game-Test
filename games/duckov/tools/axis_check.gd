extends Node3D
# Dev tool: renders the character (level hidden) from the top and the side with a
# red post marking the Player origin, i.e. the axis the character rotates about.
# Usage: godot --path <proj> --rendering-driver d3d12 res://games/duckov/tools/axis_check.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(800, 800)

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
	_post(player)
	cam.set_process(false)
	cam.far = 200.0
	cam.fov = 25.0
	cam.global_position = player.global_position + Vector3(0.0, 6.0, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	_save("res://games/duckov/tools/_axis_top.png")
	cam.global_position = player.global_position + Vector3(6.0, 1.0, 0.0)
	cam.look_at(player.global_position + Vector3(0.0, 0.8, 0.0), Vector3.UP)
	await _two_frames()
	_save("res://games/duckov/tools/_axis_side.png")
	get_tree().quit(0)


func _post(player: Node3D) -> void:
	var post := MeshInstance3D.new()
	post.mesh = CylinderMesh.new()
	var cm := post.mesh as CylinderMesh
	cm.top_radius = 0.02
	cm.bottom_radius = 0.02
	cm.height = 2.6
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.05, 0.05)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	post.material_override = mat
	player.add_child(post)
	post.global_position = player.global_position + Vector3(0.0, 1.3, 0.0)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	prints("[axis] saved", path, img.save_png(path))
