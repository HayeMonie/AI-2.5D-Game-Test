class_name TestDriver
extends CharacterBody3D
## 测试替身驾驶员：实现载具需要的那几个方法（与 Player 同名同签名），
## 输入直接由测试脚本给，不经过 Input，这样 headless 里也能跑驾驶测试。

var input := Vector2.ZERO
## V-56 ｜ 升降输入（-1 下降 / +1 拉升）。飞行层通过 `get_lift_input()` 问它，
## 和 `input` 一样由测试脚本直接给值，不经过 Input。
var lift := 0.0
var seat_index := -1
var last_heading := 0.0
var follow_calls := 0
## BUG.37 取证用：模拟真实驾驶员会提供鼠标准星。飞行层不得读取它来决定机头。
var point := Vector3.INF
var _vehicle: Vehicle = null
var _saved_layer := 0
var _saved_mask := 0


func mount(v: Vehicle, seat: int) -> void:
	_vehicle = v
	seat_index = seat
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0


func dismount(out_pos: Vector3) -> void:
	_vehicle = null
	seat_index = -1
	collision_layer = _saved_layer
	collision_mask = _saved_mask
	global_position = out_pos


func apply_seat(pos: Vector3, heading: float, _is_driver: bool) -> void:
	global_position = pos
	last_heading = heading
	follow_calls += 1


func get_drive_input() -> Vector2:
	return input


func get_aim_point() -> Vector3:
	return point


## 可选契约（V-56）：地面档位不认这个，只有飞行层会调。
func get_lift_input() -> float:
	return lift


func get_vehicle() -> Vehicle:
	return _vehicle


func is_riding() -> bool:
	return _vehicle != null


## 可选座位契约（V-04）：替身自己没有角色概念，角色一律由车的席位表定。
func get_role() -> String:
	if _vehicle == null or seat_index < 0:
		return ""
	return _vehicle.seat_role(seat_index)


func can_fire() -> bool:
	if _vehicle == null or seat_index < 0:
		return false
	if bool(_vehicle.def.get("no_rider_fire", false)):
		return false
	return _vehicle.seat_role(seat_index) != VehicleDefs.ROLE_DRIVER
