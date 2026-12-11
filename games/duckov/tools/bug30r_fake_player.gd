extends Node
## BUG.30R 专项测试的轻量玩家夹具：只暴露 VehicleItems / VehicleCargo 需要的接口。

var inventory: Inventory = null


func setup(pack: Inventory) -> void:
	inventory = pack


func get_vehicle() -> Node:
	return null


func is_riding() -> bool:
	return false


func get_speed() -> float:
	return 0.0


func health_ratio() -> float:
	return 1.0
