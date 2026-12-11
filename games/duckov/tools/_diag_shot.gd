extends Node3D
## 看一眼现场：出生点默认视角 + 原点/出生点俯视图，各存一张 png。
## 用法:
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/_diag_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1024, 640)
const WARMUP := 150
const SETTLE := 90

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _free: Camera3D = null
var _step := 0
var _busy := false
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _busy or _frames < WARMUP:
		return
	if _player == null:
		_player = _game.get_node("Player") as Node3D
		_cam = _game.get_node("Camera3D") as Camera3D
		print("[shot] 出生点=%s" % str(_player.global_position))
	_run()


func _run() -> void:
	_busy = true
	# 注意：await 必须写在函数最外层，塞进 if/match 分支里本引擎会直接跳过等待
	if _step == 1:
		_free = Camera3D.new()
		_game.add_child(_free)
		_free.make_current()
		_free.global_position = Vector3(20.0, 90.0, 90.0)
		_free.look_at(Vector3(20.0, 0.0, 20.0))
	elif _step == 2:
		_free.global_position = Vector3(227.0, 90.0, -361.0)
		_free.look_at(Vector3(227.0, 0.0, -451.0))
	elif _step == 3:
		_free.global_position = Vector3(227.0, 8.0, -441.0)
		_free.look_at(Vector3(227.0, 3.0, -471.0))
	elif _step > 3:
		_finish()
		return
	await _settle()
	_save(["spawn", "origin_top", "spawn_top", "spawn_eye"][_step])
	_step += 1
	_busy = false


func _save(tag: String) -> void:
	var img := _vp.get_texture().get_image()
	var path := "res://games/duckov/tools/_diag_%s.png" % tag
	img.save_png(path)
	print("[shot] 存图 %s" % path)


func _finish() -> void:
	print("[shot] 完成")
	_done = true
	get_tree().quit(0)


func _settle() -> void:
	for _i in range(SETTLE):
		await get_tree().process_frame
