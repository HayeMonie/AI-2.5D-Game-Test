extends Node3D
## 拼接世界的实拍截图：跑真实 main 场景，把角色依次丢到 desert 出生点、接缝、
## farm 落地点，每个点等它站稳再截一张；最后开大地图截两张（默认 2 倍 + 缩到最小看全图）。
##
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##              res://games/duckov/tools/_world_shot.tscn
const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "res://games/duckov/tools/"

## 站点：名字 + 世界 XZ。y 由射线找地面后抬高 2 m 落下去。
const SPOTS: Array = [
	["01_desert_spawn", 227.7, -451.6],
	["02_seam_west", 1170.0, -400.0],
	["03_seam_east", 1230.0, -400.0],
	["04_farm_west", 1500.0, -420.0],
	["05_farm_spawn", 2133.6, -333.3],
]
## 大地图默认开在 2 倍，看不到整张拼接图，滚轮往下缩这么多下才能全览。
const ZOOM_OUT := 10

var _main: Node = null
var _player: Player = null
var _frames := 0
var _spot := -1
var _state := 0
var _state_frame := 0
var _ground := 0.0
var _wheel := 0


func _ready() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames > 5000:
		get_tree().quit(0)
		return
	if _state == 0:
		_player = _main.get_node_or_null("Player") as Player
		if _player == null:
			return
		_go(1)
		return
	if _state == 1:  # 等角色在出生点站稳
		if _held() > 180 or _player.is_on_floor():
			if _held() < 30:
				return
			_shot("00_spawn_default")
			_next_spot()
		return
	if _state == 2:  # 传送过去，等落地
		if _held() > 240 or (_player.is_on_floor() and _held() > 20):
			_shot(SPOTS[_spot][0])
			_next_spot()
		return
	if _state == 3:  # 开大地图
		if _held() == 8:
			_press_key(KEY_M)
			return
		if _held() > 90:
			if not MapHud.is_open:
				print("[shot] 大地图没打开，补一次 M")
				_press_key(KEY_M)
				_go(3)
				return
			_shot("06_bigmap")
			print("[shot] bigmap open=%s" % str(MapHud.is_open))
			_go(4)
		return
	if _state == 4:  # 缩到最小，看整张拼接图
		if _wheel < ZOOM_OUT:
			if _held() > _wheel * 6:
				_wheel_event(MOUSE_BUTTON_WHEEL_DOWN)
				_wheel += 1
			return
		if _held() > ZOOM_OUT * 6 + 30:
			_shot("07_bigmap_full")
			_go(5)
		return
	if _state == 5:
		if _held() > 5:
			get_tree().quit(0)


func _next_spot() -> void:
	_spot += 1
	if _spot >= SPOTS.size():
		_go(3)
		return
	var s: Array = SPOTS[_spot]
	var x: float = s[1]
	var z: float = s[2]
	_ground = _ground_y(x, z)
	print("[shot] -> %s (%.0f, %.0f) 地面 y=%.2f" % [s[0], x, z, _ground])
	_player.velocity = Vector3.ZERO
	_player.global_position = Vector3(x, _ground + 2.0, z)
	_go(2)


func _ground_y(x: float, z: float) -> float:
	var st := get_viewport().get_world_3d().direct_space_state
	if st == null:
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 60.0, z), Vector3(x, -30.0, z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var excl: Array[RID] = []
	if _player != null:
		excl.append(_player.get_rid())
	q.exclude = excl
	var hit := st.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return (hit["position"] as Vector3).y


func _shot(tag: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := "%s_world_%s.png" % [OUT_DIR, tag]
	var err := img.save_png(path)
	print("[shot] %s %s err=%d pos=%s" % [tag, str(img.get_size()), err,
		str(_player.global_position) if _player != null else "-"])


func _go(s: int) -> void:
	_state = s
	_state_frame = _frames
	_wheel = 0


func _held() -> int:
	return _frames - _state_frame


## 必须 press + release 都发：只发 pressed 的话，下一次按键会被当成 echo 忽略。
func _press_key(code: int) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = pressed
		get_viewport().push_input(ev)


func _wheel_event(btn: int) -> void:
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = btn
		ev.pressed = pressed
		ev.position = Vector2(640.0, 360.0)
		ev.global_position = ev.position
		get_viewport().push_input(ev)
