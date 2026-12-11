extends Node
## 联机丢包回归：首个 is_new 包丢失后，后续位姿包仍能补建锈潮影子。
## 结束打印 `[ai-puppet-recovery] 断言=N 失败=0`，失败时退出码 1。

const SWARM_SCENE := "res://games/duckov/scenes/rust_swarm.tscn"

var _asserts := 0
var _fails := 0


func _ready() -> void:
	var main := Node3D.new()
	main.name = "AiPuppetRecoveryMain"
	add_child(main)
	var field := Node3D.new()
	field.name = "RustField"
	main.add_child(field)
	var svc := NetService.new()
	svc.name = "AiPuppetRecoveryNetService"
	add_child(svc)
	svc.role = NetDefs.Role.CLIENT
	svc._main = main

	# 先送两包 is_new=false，模拟首个建节点包在不可靠通道里丢失。
	var lost := ["MissingSwarm", 0, Vector3(12.0, 0.0, 8.0), 0.25, 1.0, false]
	svc._cli_ai([lost])
	svc._cli_ai([lost.duplicate()])
	var node := field.get_node_or_null("MissingSwarm")
	_check("丢掉首包后，后续位姿包补建影子", node != null)
	if node != null:
		_check("补建的影子标记为 net_puppet", bool(node.get("net_puppet")))
		_check("补建的影子不跑权威物理", not node.is_physics_processing())
		var safe := RaidZone.keep_out(Vector3(12.0, 0.0, 8.0), (node as RustUnit).hit_radius())
		_check("补建的影子拿到权威位姿目标",
			Vector3(node.get("_net_target_pos")).distance_to(safe) < 0.001)
	_check("重复丢包只建一个同名影子", field.get_children().filter(func(n): return n.name == "MissingSwarm").size() == 1)

	# 正常 is_new 包仍按原路径工作，且不重建已有节点。
	var normal := ["NormalSwarm", 0, Vector3(20.0, 0.0, 8.0), 0.0, 1.0, true]
	svc._cli_ai([lost, normal])
	_check("正常首次下发仍可建第二个影子", field.get_node_or_null("NormalSwarm") != null)
	_check("已有节点不被重复创建", field.get_children().filter(func(n): return n.name == "MissingSwarm").size() == 1)
	var existing := field.get_node_or_null("MissingSwarm")
	_check("已有影子继续复用", existing == node)

	# 旧格式缺 kind 时仍拒绝补建，避免误用未知场景。
	var bad := ["BadSwarm", -1, Vector3.ZERO, 0.0, 1.0, false]
	svc._cli_ai([bad])
	_check("未知种类不会凭空建节点", field.get_node_or_null("BadSwarm") == null)

	print("[ai-puppet-recovery] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(desc: String, ok: bool) -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[ai-puppet-recovery] %s %s" % ["PASS" if ok else "FAIL", desc])
