extends Node3D
## 一次性诊断：开一枪，看子弹离靶心最近有多远（XYZ 分开报）。
## 用法: godot --headless --path <proj> res://games/duckov/tools/_feel_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"

var _main: Node = null
var _player: Player = null
var _weapon: Weapon = null
var _camera: Camera3D = null
var _target: Shootable = null
var _frames := 0
var _shot_frame := 0
var _best := 999.0
var _best_y := 999.0
var _shot := false
var _dir_log := ""


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_player = _main.get_node("Player") as Player
	_camera = _main.get_node("Camera3D") as Camera3D
	_weapon = _player.get_weapon()


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames < 8:
		return
	if _target == null:
		for c in _main.get_children():
			if c is Shootable:
				_target = c as Shootable
				break
		if _target == null:
			if _frames > 300:
				get_tree().quit(1)
			return
		_main.set_process(false)
		print("[probe] target=%s player_y=%.3f" % [_target.global_position, _player.global_position.y])
	var aim := Vector3(_target.global_position.x, _player.global_position.y + 0.9,
		_target.global_position.z)
	_player.set_aim_point(aim)
	_camera.set_aim_point(aim)
	if not _shot and (_player.is_on_floor() or _frames > 40):
		_hold(true)
	elif _shot and _frames - _shot_frame > 12:
		_hold(false)
	elif _shot and _frames - _shot_frame == 14:
		print("[probe] fired shots=%d" % _weapon.get_shot_count())
	for b in get_tree().get_nodes_in_group("bullets"):
		var p := (b as Node3D).global_position
		var d := Vector3(p.x - _target.global_position.x, 0.0, p.z - _target.global_position.z).length()
		_best = minf(_best, d)
		_best_y = minf(_best_y, absf(p.y - _target.global_position.y))
		if _dir_log == "":
			var bd := (b as Bullet).get_direction()
			var want := (_target.global_position - p)
			want.y = 0.0
			_dir_log = "bullet_dir=%s 与'枪口->靶心'夹角=%.2f°" % [
				bd, rad_to_deg(bd.angle_to(want.normalized()))]
	if _frames > 120:
		print("[probe] closest xz=%.3f m, |dy| vs target origin=%.3f m, muzzle_y=%.3f, target_y=%.3f" % [
			_best, _best_y, _muzzle_y(), _target.global_position.y])
		print("[probe] %s" % _dir_log)
		get_tree().quit(0)


func _muzzle_y() -> float:
	var m := _weapon.get_node_or_null("Model/Muzzle") as Node3D
	return 0.0 if m == null else m.global_position.y


func _hold(pressed: bool) -> void:
	if pressed and not _shot:
		_shot = true
		_shot_frame = _frames
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	Input.parse_input_event(ev)
