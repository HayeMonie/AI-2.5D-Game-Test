class_name AssemblyProfile
extends Resource
## 一把模块枪的装配树定义。WeaponData.assembly_profile 为空时走旧平铺槽位。

@export var platform_id := ""
## 机匣自身提供的接口。
@export var receiver_interfaces: Array[String] = []
@export var nodes: Array[AssemblyNode] = []
## 出厂默认件：节点 ID -> AttachmentData。
@export var default_parts: Dictionary = {}
## Profiles with replaceable mount providers revalidate the assembled tree on edits.
@export var validate_dependencies := false
## Disable for profiles whose built-in shells stay present when a node is empty.
@export var apply_missing_part_penalties := true


func node(node_id: String) -> AssemblyNode:
	for n in nodes:
		if n != null and n.id == node_id:
			return n
	return null


func children_of(parent_id: String) -> Array[AssemblyNode]:
	var out: Array[AssemblyNode] = []
	for n in nodes:
		if n != null and n.parent_id == parent_id:
			out.append(n)
	out.sort_custom(func(a: AssemblyNode, b: AssemblyNode) -> bool:
		return a.ui_order < b.ui_order)
	return out


func roots() -> Array[AssemblyNode]:
	return children_of("")


func ordered_nodes() -> Array[AssemblyNode]:
	var out: Array[AssemblyNode] = []
	var seen: Dictionary = {}
	for n in roots():
		_visit(n, out, seen)
	# 防御：没有被根遍历到的节点也按 ui_order 补上。
	var rest: Array[AssemblyNode] = []
	for n in nodes:
		if n != null and not seen.has(n.id):
			rest.append(n)
	rest.sort_custom(func(a: AssemblyNode, b: AssemblyNode) -> bool:
		return a.ui_order < b.ui_order)
	out.append_array(rest)
	return out


func _visit(n: AssemblyNode, out: Array[AssemblyNode], seen: Dictionary) -> void:
	if n == null or seen.has(n.id):
		return
	seen[n.id] = true
	out.append(n)
	for c in children_of(n.id):
		_visit(c, out, seen)


func default_part(node_id: String) -> AttachmentData:
	return default_parts.get(node_id, null) as AttachmentData
