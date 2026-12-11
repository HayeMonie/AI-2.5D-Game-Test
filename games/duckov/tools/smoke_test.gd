extends Node3D
# Headless smoke test: runs the real main scene for ~200 frames, feeds scripted
# input and prints player / camera / animation state.
# Usage: godot --headless --path <proj> res://games/duckov/tools/smoke_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SKELETON := "ModelPivot/Duck/Art/DuckV2_2/Skeleton3D"

var _frames := 0
var _player: Player = null
var _cam: Camera3D = null
var _skel: Skeleton3D = null
var _dir_index := 0
var _dir_results: Array = []

# key used to walk along +Z / +X / -X / -Z while the duck faces +Z
const DIRS := [
	{"name": "forward(+Z)", "key": KEY_S, "want": Vector2(0.0, 1.0)},
	{"name": "right(+X)", "key": KEY_D, "want": Vector2(1.0, 0.0)},
	{"name": "left(-X)", "key": KEY_A, "want": Vector2(-1.0, 0.0)},
	{"name": "backward(-Z)", "key": KEY_W, "want": Vector2(0.0, -1.0)},
]


func _ready() -> void:
	var packed := load(MAIN) as PackedScene
	var inst: Node = packed.instantiate()
	add_child(inst)
	_player = inst.get_node("Player") as Player
	_cam = inst.get_node("Camera3D") as Camera3D
	_skel = _player.get_node(SKELETON) as Skeleton3D
	print("[smoke] skeleton=%s bones=%d" % [
		str(_skel != null), _skel.get_bone_count() if _skel != null else 0])


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 210:
		_dir_phase()
	match _frames:
		1:
			print("[smoke] spawn=%s" % str(_player.global_position))
		40:
			print("[smoke] idle  hip=%s blend=%s" % [_bone(), str(_player.debug_blend())])
		60:
			print("[smoke] settled: pos=%s on_floor=%s" % [
				str(_player.global_position), str(_player.is_on_floor())])
		61:
			_key(KEY_W, true)
		100, 105, 110:
			print("[smoke] walk%d hip=%s hipRot=%s legRot=%s blend=%s" % [
				_frames, _pos("Hip"), _rot("Hip"), _rot("Leg.Upper.L"), str(_player.debug_blend())])
		120:
			print("[smoke] walking W: pos=%s speed=%.2f on_floor=%s" % [
				str(_player.global_position), _player.get_speed(), str(_player.is_on_floor())])
			print("[smoke] camera pos=%s rot_deg=%s" % [
				str(_cam.global_position), str(_cam.rotation_degrees)])
		121:
			_key(KEY_W, false)
			_key(KEY_A, true)
		125:
			_key(KEY_SPACE, true)
		126:
			_key(KEY_SPACE, false)
		129, 138, 147:
			print("[smoke] dodge%d hipRot=%s hip=%s" % [_frames, _rot("Hip"), _pos("Hip")])
		150:
			print("[smoke] after dodge: pos=%s speed=%.2f" % [
				str(_player.global_position), _player.get_speed()])
			_key(KEY_A, false)
		190:
			print("[smoke] idle again hip=%s blend=%s" % [_bone(), str(_player.debug_blend())])
		200:
			print("[smoke] anims=%s" % str(_player._anim_player.get_animation_list()))
		210:
			_start_dir_test()
		460:
			# CI 门禁（R-25）：方向动画没全过就退回非零，让流水线红掉，
			# 而不是只在日志里留一行 FAIL 让人自己发现。
			get_tree().quit(0 if _report_dir_test() else 1)


# ---------- four-direction walk clip check ----------
# The duck faces +Z (aim point 10 m ahead), then each key walks it along one axis.
# At a pure axis the BlendSpace2D drives exactly one clip at full weight.

func _start_dir_test() -> void:
	print("[smoke] --- four direction clips ---")


func _dir_phase() -> void:
	var start := 210
	var slot: int = (_frames - start) / 60
	if slot < 0 or slot >= DIRS.size():
		return
	var d: Dictionary = DIRS[slot] as Dictionary
	var in_slot: int = (_frames - start) % 60
	# re-aim every frame so the facing stays locked on +Z while walking.
	# The target sits on main.gd's aim plane and far away, so the camera's
	# 0.6 m aim-lead can only tilt the facing by ~0.5 degrees.
	_aim_along(Vector3(0.0, 0.9, 60.0))
	match in_slot:
		30:
			_key(d["key"] as int, true)
		54:
			var want: Vector2 = d["want"] as Vector2
			var got: Vector2 = _player.debug_blend()
			var err: float = (got - want).length()
			var ok: bool = err < 0.15 and absf(got.length() - 1.0) < 0.15
			_dir_results.append({"dir": d["name"], "want": want, "got": got, "ok": ok})
			print("[smoke] %-12s want=%s got=%s yaw=%.1f hipRot=%s legRot=%s -> %s" % [
				d["name"] as String, str(want), str(got), _player.rotation_degrees.y,
				_rot("Hip"), _rot("Leg.Upper.L"), "OK" if ok else "FAIL"])
		59:
			_key(d["key"] as int, false)


func _report_dir_test() -> bool:
	var passed := 0
	for r in _dir_results:
		var e := r as Dictionary
		if e["ok"] as bool:
			passed += 1
	print("[smoke] direction clips: %d/%d passed" % [passed, _dir_results.size()])
	return passed == DIRS.size() and _dir_results.size() == DIRS.size()


# Drives main.gd's mouse aim by feeding a mouse motion at the screen position of
# the requested world offset (main.gd raycasts from the camera through the mouse).
func _aim_along(offset: Vector3) -> void:
	var target := _player.global_position + offset
	var sp := _cam.unproject_position(target)
	var ev := InputEventMouseMotion.new()
	ev.position = sp
	ev.global_position = sp
	Input.parse_input_event(ev)


func _bone() -> String:
	return "hip=%s legL=%s" % [_pos("Hip"), _pos("Leg.Upper.L")]


func _pos(bone_name: String) -> String:
	if _skel == null:
		return "n/a"
	var i := _skel.find_bone(bone_name)
	if i < 0:
		return "?"
	var p := _skel.get_bone_pose_position(i)
	return "(%.6f, %.6f, %.6f)" % [p.x, p.y, p.z]


func _rot(bone_name: String) -> String:
	if _skel == null:
		return "n/a"
	var i := _skel.find_bone(bone_name)
	if i < 0:
		return "?"
	var r := _skel.get_bone_pose_rotation(i)
	return "(%.5f, %.5f, %.5f, %.5f)" % [r.x, r.y, r.z, r.w]


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)
