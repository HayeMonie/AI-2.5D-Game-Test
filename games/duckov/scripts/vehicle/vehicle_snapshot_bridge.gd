extends Node
## 权威车辆快照到达时统一广播一次，UI 不需要知道 NetService 的内部回执结构。

signal snapshot_applied(vehicle_name: String, seq: int)
signal cargo_feedback(vehicle_name: String, update: Dictionary)

var _seq := 0


static func emit_applied(tree: SceneTree, vehicle_name: String, seq := 0) -> void:
	if tree == null:
		return
	for node in tree.get_nodes_in_group("vehicle_snapshot_bridge"):
		var bridge := node as Node
		if bridge != null and is_instance_valid(bridge) and bridge.has_method("notify_applied"):
			bridge.call("notify_applied", vehicle_name, seq)


func notify_applied(vehicle_name: String, seq := 0) -> void:
	_seq = maxi(_seq + 1, seq)
	snapshot_applied.emit(vehicle_name, _seq)


static func emit_cargo_feedback(tree: SceneTree, vehicle_name: String, update: Dictionary) -> void:
	if tree == null or update.is_empty():
		return
	for bridge in tree.get_nodes_in_group("vehicle_snapshot_bridge"):
		if bridge.has_signal("cargo_feedback"):
			bridge.emit_signal("cargo_feedback", vehicle_name, update)
