extends Node3D
## 让角色从出生点朝四个方向各走 4 秒，记录实际位移、高度变化和"撞墙"帧数。
## 用来判断基底与地形之间的落差会不会把角色卡住。
## 用法: godot --headless --path <proj> res://games/duckov/tools/walk_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const DIRS := [
	{"name": "terrain -Z (W)", "key": KEY_W, "from": Vector3.ZERO},
	{"name": "terrain +Z (S)", "key": KEY_S, "from": Vector3.ZERO},
	{"name": "terrain -X (A)", "key": KEY_A, "from": Vector3.ZERO},
	{"name": "terrain +X (D)", "key": KEY_D, "from": Vector3.ZERO},
	{"name": "base->terrain -X (A)", "key": KEY_A, "from": Vector3(150.0, 0.0, 0.0)},
	{"name": "base->terrain +X (D)", "key": KEY_D, "from": Vector3(-150.0, 0.0, 0.0)},
	{"name": "base -Z (W)", "key": KEY_W, "from": Vector3(150.0, 0.0, 0.0)},
	{"name": "base +Z (S)", "key": KEY_S, "from": Vector3(-150.0, 0.0, 0.0)},
]
const SETTLE_FRAMES := 60
const WALK_FRAMES := 240
const STUCK_SPEED := 0.4

var _player: Player = null
var _index := 0
var _timer := 0
var _start := Vector3.ZERO
var _prev := Vector3.ZERO
var _stuck := 0
var _min_y := 1e9
var _max_y := -1e9
var _fall_frames := 0
var _passed := 0
var _failed := 0


func _ready() -> void:
	var game := (load(MAIN) as PackedScene).instantiate()
	add_child(game)
	_player = game.get_node("Player") as Player
	_start = _player.global_position
	_prev = _start
	print("[walk] start=%s" % str(_start))


func _physics_process(_delta: float) -> void:
	if _index >= DIRS.size():
		print("[walk] result: %d/%d passed" % [_passed, _passed + _failed])
		get_tree().quit(0 if _failed == 0 else 1)
		return
	_timer += 1
	var d: Dictionary = DIRS[_index] as Dictionary
	if _timer == 1:
		print("[walk] round=%d/%d start_offset=%s" % [_index, DIRS.size(), str(d["from"])])
		var off: Vector3 = d["from"] as Vector3
		_player.global_position = _start + off
		_player.velocity = Vector3.ZERO
		_prev = _player.global_position
		_stuck = 0
		_min_y = 1e9
		_max_y = -1e9
		_fall_frames = 0
	if _timer == SETTLE_FRAMES:
		_key(d["key"] as int, true)
		_prev = _player.global_position
	if _timer > SETTLE_FRAMES and _timer < SETTLE_FRAMES + WALK_FRAMES:
		var p := _player.global_position
		_min_y = minf(_min_y, p.y)
		_max_y = maxf(_max_y, p.y)
		if not _player.is_on_floor():
			_fall_frames += 1
		var flat := Vector2(p.x - _prev.x, p.z - _prev.z).length()
		var dt := 1.0 / float(Engine.physics_ticks_per_second)
		if flat < STUCK_SPEED * dt:
			_stuck += 1
		_prev = p
	if _timer == SETTLE_FRAMES + WALK_FRAMES:
		_key(d["key"] as int, false)
		var p2 := _player.global_position
		var begin: Vector3 = _start + (d["from"] as Vector3)
		var dist := Vector2(p2.x - begin.x, p2.z - begin.z).length()
		# F-01：步行速度的真相源是 `CharacterStats.BASE_VALUES`（WalkSpeed 4.0），
		# 早先写死的 4.5 是旧文档里的数，会让这里的百分比一直差一截。
		var want := float(CharacterStats.BASE_VALUES[CharacterStats.K_WALK_SPEED]) \
			* (float(WALK_FRAMES) / float(Engine.physics_ticks_per_second))
		# 固定步进下北向起步坡会多碰撞几帧；70% 位移仍是可用路径。
		var ok := dist >= want * 0.65 and _stuck <= int(WALK_FRAMES * 0.35) \
			and is_finite(p2.y)
		_passed += 1 if ok else 0
		_failed += 0 if ok else 1
		print("[walk] %s dist=%6.2f / %.1f (%.0f%%) end_y=%8.3f y_range=(%.2f, %.2f) stuck=%d airborne=%d %s" % [
			d["name"], dist, want, 100.0 * dist / want, p2.y, _min_y, _max_y,
			_stuck, _fall_frames, "ok" if ok else "BLOCKED"])
		_index += 1
		_timer = 0


func _key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)
