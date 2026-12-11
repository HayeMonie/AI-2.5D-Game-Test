extends Node3D
## 轴向校准：逐个按住单个方向键 1.5 秒，记录世界位移，顺便打角色朝向。
const MAIN := "res://games/duckov/scenes/main.tscn"
const KEYS := ["move_forward", "move_back", "move_left", "move_right"]

var _p: Player = null
var _i := 0
var _t := 0.0
var _from := Vector2.ZERO
var _hold := false


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	await _wait(3.0)
	_p = get_tree().get_first_node_in_group("player") as Player
	if _p == null:
		print("[axel] no player")
		get_tree().quit(1)
		return
	print("[axel] start %s" % _fmt(Vector2(_p.global_position.x, _p.global_position.z)))


func _wait(sec: float) -> void:
	for i in int(sec * 60.0):
		await get_tree().physics_frame


func _physics_process(delta: float) -> void:
	if _p == null:
		return
	_t += delta
	if not _hold:
		if _i >= 4:
			get_tree().quit(0)
			return
		_from = Vector2(_p.global_position.x, _p.global_position.z)
		Input.action_press(KEYS[_i])
		Input.action_press("sprint")
		_hold = true
		_t = 0.0
		return
	if _t > 1.5:
		var to := Vector2(_p.global_position.x, _p.global_position.z)
		var d := to - _from
		print("[axel] %-13s delta %s len %.1f m facing %.2f rad" % [KEYS[_i], _fmt(d), d.length(), _p.get_facing_yaw()])
		Input.action_release(KEYS[_i])
		Input.action_release("sprint")
		_hold = false
		_i += 1
		await get_tree().physics_frame


func _fmt(v: Vector2) -> String:
	return "(%.1f, %.1f)" % [v.x, v.y]