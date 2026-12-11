extends Node3D
## 开着枪截两张图，用来肉眼确认枪的位置、枪口焰、飞行中的子弹和靶子。
## 用法: godot --path <proj> --resolution 1280x720 res://games/duckov/tools/shot_fire.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP := 110
const SIZE := Vector2i(1280, 720)

var _frames := 0
var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _target: Shootable = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player
	_cam = _game.get_node("Camera3D") as Camera3D
	for c in _game.get_children():
		var t := c as Shootable
		if t != null and _target == null:
			_target = t


func _process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	# 等相机跟稳了再挑靶子，太早挑会拿到还没归位的相机投影
	if _frames == WARMUP - 12:
		_pick_target()
	if _target == null:
		return
	# 只喂一次鼠标位置：headless / 离屏下反复 parse 同一个 MouseMotion 会被累加，
	# 累加出来的超大屏幕坐标会让相机变换变成 NaN，整个渲染卡死。
	if _frames == WARMUP - 8:
		_aim_at_target()
		print("[fire] mouse=%s" % str(get_viewport().get_mouse_position()))
	if _frames == WARMUP:
		_mouse_button(MOUSE_BUTTON_LEFT, true)
	if _frames == WARMUP + 2:
		_save("res://games/duckov/tools/_fire_01.png")
	if _frames == WARMUP + 10:
		_save("res://games/duckov/tools/_fire_02.png")
	if _frames == WARMUP + 14:
		_mouse_button(MOUSE_BUTTON_LEFT, false)
		print("[fire] shots=%d bullets=%d target_hp=%.1f" % [
			_player.get_weapon().get_shot_count(),
			get_tree().get_nodes_in_group("bullets").size(), _target.health])
		_dump_targets()
	if _frames == WARMUP + 20:
		_close_up(Vector3(0.0, 0.0, 1.0), 2.2)
	if _frames == WARMUP + 26:
		_save("res://games/duckov/tools/_fire_close.png")
	if _frames == WARMUP + 28:
		_close_up(Vector3(1.0, 0.0, 0.0), 2.6)
	if _frames == WARMUP + 34:
		_save("res://games/duckov/tools/_fire_side.png")
		_done = true
		get_tree().quit(0)


func _pick_target() -> void:
	# 优先挑一个真的在画面里的靶子，否则鼠标坐标落在视口外，瞄准点会飞掉
	var fallback: Shootable = null
	for c in _game.get_children():
		var t := c as Shootable
		if t == null:
			continue
		if fallback == null:
			fallback = t
		var sp := _cam.unproject_position(t.global_position + Vector3(0.0, 0.5, 0.0))
		if sp.x > 60.0 and sp.x < SIZE.x - 60.0 and sp.y > 60.0 and sp.y < SIZE.y - 60.0:
			_target = t
			print("[fire] picked target screen=%s" % str(sp))
			return
	_target = fallback


## local_dir 用角色本地轴：+Z 是正面，+X 是右侧。
func _close_up(local_dir: Vector3, dist: float) -> void:
	_cam.set_process(false)
	_cam.fov = 35.0
	var dir := (_player.global_transform.basis * local_dir).normalized()
	_cam.global_position = _player.global_position + dir * dist + Vector3(0.0, 1.55, 0.0)
	_cam.look_at(_player.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _dump_targets() -> void:
	var i := 0
	for c in _game.get_children():
		var t := c as Shootable
		if t == null:
			continue
		var sp := _cam.unproject_position(t.global_position + Vector3(0.0, 0.5, 0.0))
		var on_screen := sp.x > 0.0 and sp.x < SIZE.x and sp.y > 0.0 and sp.y < SIZE.y
		print("[fire] target%d pos=%s screen=%s on_screen=%s hp=%.0f" % [
			i, str(t.global_position), str(sp), str(on_screen), t.health])
		i += 1


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[fire] %s err=%d" % [path, img.save_png(path)])


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _aim_at_target() -> void:
	var aim := Vector3(_target.global_position.x, _player.global_position.y + 0.9, _target.global_position.z)
	var sp := _cam.unproject_position(aim)
	var ev := InputEventMouseMotion.new()
	ev.position = sp
	ev.global_position = sp
	Input.parse_input_event(ev)


func _mouse_button(index: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = pressed
	Input.parse_input_event(ev)
