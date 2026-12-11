extends Node3D
## 沿一条直线扫描地面高度，找到地形与基底的交界（落差），然后把角色放在
## 低的一侧朝高的一侧走，检验它能不能上这个台阶 —— 关卡原本是靠 Unity
## CharacterController 的 step offset 上台阶的，Godot 侧没有等价物。
## 用法: godot --headless --path <proj> res://games/duckov/tools/step_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SCAN_RANGE := 40.0
const SCAN_STEP := 1.0
const SETTLE := 60
const WALK := 240

var _player: Player = null
var _start := Vector3.ZERO
var _dir_key := 0
var _dir_name := ""
var _timer := 0
var _done := false
var _min_y := 1e9
var _max_y := -1e9
var _land_y := 0.0


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	_player = game.get_node("Player") as Player
	var s := _player.global_position
	var prof := _profile(s)
	_print_profile(prof, s)
	_pick_test(prof, s)
	print("[step] start=%s key=%s" % [str(_start), _dir_name])
	if _dir_key == 0:
		print("[step] no step found near spawn")
		_done = true
		get_tree().quit(0)


func _physics_process(_delta: float) -> void:
	if _done:
		return
	_timer += 1
	if _timer == 1:
		_player.global_position = _start
		_player.velocity = Vector3.ZERO
	if _timer == SETTLE:
		_land_y = _player.global_position.y
		_key(_dir_key, true)
	if _timer > SETTLE and _timer < SETTLE + WALK:
		_min_y = minf(_min_y, _player.global_position.y)
		_max_y = maxf(_max_y, _player.global_position.y)
	if _timer == SETTLE + WALK:
		_key(_dir_key, false)
		var p := _player.global_position
		var dx: float = absf(p.x - _start.x)
		print("[step] walked dx=%.2f end_y=%.3f y_range=(%.2f, %.2f) on_floor=%s -> %s" % [
			dx, p.y, _min_y, _max_y, str(_player.is_on_floor()),
			"CLIMBED" if p.y > _land_y + 0.2 else "BLOCKED"])
		_done = true
		get_tree().quit(0)


func _profile(s: Vector3) -> Array[float]:
	var space := get_world_3d().direct_space_state
	var out: Array[float] = []
	var x: float = s.x - SCAN_RANGE
	while x <= s.x + SCAN_RANGE:
		var q := PhysicsRayQueryParameters3D.create(
			Vector3(x, 60.0, s.z), Vector3(x, -60.0, s.z))
		var hit := space.intersect_ray(q)
		out.append(-999.0 if hit.is_empty() else (hit["position"] as Vector3).y)
		x += SCAN_STEP
	return out


func _print_profile(prof: Array[float], s: Vector3) -> void:
	var line := ""
	for v in prof:
		var y: float = v as float
		line += "." if y < -900.0 else ("b" if y < -0.2 else "T")
	print("[step] profile along X at z=%.1f (1 m/char, T=terrain b=base .=none)" % s.z)
	print("[step] %s" % line)


## 找到第一个落差超过 0.3 m 的位置，把角色放在低的一侧朝高的一侧走。
func _pick_test(prof: Array[float], s: Vector3) -> void:
	for i in range(prof.size() - 1):
		var a: float = prof[i] as float
		var b: float = prof[i + 1] as float
		if a < -900.0 or b < -900.0:
			continue
		if absf(a - b) < 0.3:
			continue
		var x_a: float = s.x - SCAN_RANGE + float(i) * SCAN_STEP
		var x_b: float = x_a + SCAN_STEP
		if a > b:
			# 高处（地形）在左，低处（基底）在右 -> 从右往左走 (A = -X)
			_start = Vector3(x_b + 3.0, 4.0, s.z)
			_dir_key = KEY_A
			_dir_name = "-X (A)"
		else:
			_start = Vector3(x_a - 3.0, 4.0, s.z)
			_dir_key = KEY_D
			_dir_name = "+X (D)"
		print("[step] step found: x=%.1f y=%.2f -> x=%.1f y=%.2f (drop %.2f m)" % [
			x_a, a, x_b, b, absf(a - b)])
		return


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)
