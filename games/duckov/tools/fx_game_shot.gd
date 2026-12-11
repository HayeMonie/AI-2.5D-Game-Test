extends Node3D
## 实机截图：在真实 main 场景里开火，抓枪口焰 / 曳光 / 弹着。
##
## 和 `shot_fire.gd` 的区别：这里锁 `ReplayLock` 并由脚本每帧喂瞄准点，
## 不依赖操作系统光标（真窗口下光标位置是垃圾值，瞄准会飞）。
##
## 用法：
##   godot --path <proj> --resolution 1280x720 --fixed-fps 60 \
##     res://games/duckov/tools/fx_game_shot.tscn
##
## 输出：docs/04_开发报告/FX_截图/05_实战_*.png

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "res://docs/04_开发报告/FX_截图"
const WARMUP := 90

var _frames := 0
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _target: Shootable = null
var _aim := Vector3.ZERO
var _out_abs := ""
var _done := false


func _ready() -> void:
	ReplayLock.active = true
	_out_abs = ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(_out_abs)
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)
	_player = _game.get_node_or_null("Player") as Player
	_cam = _game.get_node_or_null("Camera3D") as Camera3D
	get_tree().create_timer(150.0).timeout.connect(func() -> void:
		if not _done:
			print("[fx-game] TIMEOUT")
			get_tree().quit(1)
	)


func _process(_delta: float) -> void:
	_frames += 1
	if _done or _player == null:
		return
	# 瞄准点每帧喂一次：main 在 ReplayLock 下不会用光标覆盖
	if _aim != Vector3.ZERO:
		_player.set_aim_point(_aim)
	if _frames == WARMUP - 20:
		_pick_target()
	if _frames == WARMUP:
		_mouse(true)
	if _frames == WARMUP + 2:
		_save("05_实战_开火.png")
	if _frames == WARMUP + 7:
		_save("06_实战_曳光.png")
	if _frames == WARMUP + 16:
		_mouse(false)
		print("[fx-game] shots=%d bullets=%d" % [
			_player.get_weapon().get_shot_count(),
			get_tree().get_nodes_in_group("bullets").size()])
	if _frames == WARMUP + 12:
		_save("07_实战_弹着.png")
	if _frames == WARMUP + 26:
		_done = true
		ReplayLock.active = false
		get_tree().quit(0)


## 挑一个在画面里的靶子，把瞄准点定在它胸口高度。
func _pick_target() -> void:
	for c in _game.get_children():
		var t := c as Shootable
		if t == null:
			continue
		var sp := _cam.unproject_position(t.global_position + Vector3(0.0, 0.6, 0.0))
		if sp.x > 120.0 and sp.x < 1160.0 and sp.y > 120.0 and sp.y < 600.0:
			_target = t
			_aim = t.global_position + Vector3(0.0, 0.6, 0.0)
			print("[fx-game] target=%s screen=%s" % [t.name, str(sp)])
			return
	# 画面里没有靶子就朝正前方 14 m 打，至少能看到弹道
	var fwd := _player.global_transform.basis * Vector3(0.0, 0.0, 1.0)
	_aim = _player.global_position + Vector3(fwd.x, 0.9, fwd.z).normalized() * 14.0
	print("[fx-game] 无靶，指向正前方 %s" % str(_aim))


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := _out_abs.path_join(name)
	print("[fx-game] %s err=%d" % [path, img.save_png(path)])


func _mouse(pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	Input.parse_input_event(ev)
