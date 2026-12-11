extends Node3D
## 单点取证：诊断报"车被地形埋了 3.5 m"的那处 (481, -347)，
## 相机正俯视、角色挪开 60 m，地形开 / 关各拍一张，用像素差看车到底在不在。
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##            res://games/duckov/tools/_diag_car_onoff.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 120
const SIZE := Vector2i(1280, 720)
const SPOT := Vector2(481.0, -347.0)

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


func _process(_d: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	_shoot()


func _shoot() -> void:
	var cam := _game.get_node_or_null("Camera3D") as Camera3D
	cam.set_process(false)
	cam.far = 4000.0
	var terr := _game.get_node_or_null("Terrain") as Node3D
	var mi := terr.get_node_or_null("Mesh") as MeshInstance3D
	var player := _game.get_node_or_null("Player") as Node3D
	var h: float = terr.call("height_at", SPOT.x, SPOT.y)
	print("[car] 地形高 %.2f" % h)
	# 角色挪远，别站在取证点上挡镜头
	if player != null:
		player.global_position = Vector3(SPOT.x + 70.0, h + 1.0, SPOT.y + 70.0)
	var at := Vector3(SPOT.x, h, SPOT.y)
	cam.global_position = at + Vector3(0.0, 60.0, 0.01)
	cam.fov = 22.0
	cam.look_at(at, Vector3.UP)
	await _two()
	_save("res://games/duckov/tools/_car_on.png")
	# 先把地形藏掉：原关卡地面 + 车
	mi.visible = false
	await _two()
	_save("res://games/duckov/tools/_car_off.png")
	# 再把整层关卡藏掉：只剩天空，用来确认"关掉之后画面确实变了"
	var level := _game.get_node_or_null("LevelRender") as Node3D
	if level != null:
		level.visible = false
	await _two()
	_save("res://games/duckov/tools/_car_empty.png")
	get_tree().quit(0)


func _two() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[car] %s err=%d" % [path, img.save_png(path)])
