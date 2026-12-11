class_name LogiVersionState
extends RefCounted
## LOG.7 的最小版本开关。默认 v2；v1 仍可在 GM 面板切回。
## 注意：这里管玩家交互与显示版本；两个后勤服务节点仍各自按 enabled 运行。
## 这个文件只放状态，不 import v1，也不 import v2，供两边共用。

static var v2 := true
const SHARED_GROUP := "logi_shared_site"


static func set_v2(on: bool) -> void:
	v2 = on


static func is_v2() -> bool:
	return v2


## 只切换显示与交互入口；两个服务节点仍按 `enabled` 各自模拟。
## 站点刚生成时和 GM 面板切换版本后都要调用一次。
## S9 信号源交付口是 v1/v2 共用设施：v2 的 trader 棚子不进账本、也不接管 E，
## 所以共用组里的实体在两种档位下都要保持可见。
static func apply_visibility(tree: SceneTree) -> void:
	if tree == null:
		return
	var use_v2 := is_v2()
	for n in tree.get_nodes_in_group("logi_site"):
		_set_site_active(n, not use_v2 or n.is_in_group(SHARED_GROUP))
	for n in tree.get_nodes_in_group("logi_v2_site"):
		_set_site_active(n, use_v2 or n.is_in_group(SHARED_GROUP))


static func _set_site_active(node: Node, active: bool) -> void:
	if node == null or not is_instance_valid(node):
		return
	var n3 := node as Node3D
	if n3 != null:
		n3.visible = active
	if not active and node.has_method("stop"):
		node.call("stop")
