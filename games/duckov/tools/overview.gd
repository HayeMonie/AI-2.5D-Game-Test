extends Node3D
## 把整个关卡（含基底）从高空渲染成一张俯视图，用来直观判断地形覆盖范围。
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 res://games/duckov/tools/overview.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 80
const SIZE := Vector2i(1280, 720)
const CENTER := Vector3(516.0, 0.0, -214.0)
const ALT := 1400.0

var _vp: SubViewport = null
var _game: Node = null
var _frames := 0
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	var hud := _game.get_node_or_null("ShootingHud")
	if hud != null:
		hud.visible = false


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	var cam := _game.get_node("Camera3D") as Camera3D
	cam.set_process(false)
	cam.far = 5000.0
	cam.near = 1.0
	cam.fov = 60.0
	cam.global_position = CENTER + Vector3(0.0, ALT, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	var img := _vp.get_texture().get_image()
	var err := img.save_png("res://games/duckov/tools/_overview.png")
	print("[overview] saved err=%d size=%s" % [err, str(SIZE)])
	var player := _game.get_node("Player") as Node3D
	print("[overview] player=%s" % str(player.global_position))
	get_tree().quit(0)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
