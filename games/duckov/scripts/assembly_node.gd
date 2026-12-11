class_name AssemblyNode
extends Resource
## 装配树的一个节点。节点本身不是物品；节点上装的是 AttachmentData。

@export var id := ""
@export var display_name := ""
## 父节点 ID；空 = 直接挂在机匣上。
@export var parent_id := ""
@export var part_kind: int = -1
## 相对父部件原点的安装变换（枪口朝 +Z，上方 +Y）。
@export var socket_transform := Transform3D.IDENTITY
## 优先使用父部件 `child_sockets` 里同名插座；父件没提供（或名字为空）时
## 回退到 socket_transform。枪管长度、护木导轨数量这类会随部件变化的挂点
## 都走这里，节点本身不写死坐标。
@export var socket_name := ""
## Optional sibling that supplies this node's mount when installed (e.g. a rail).
@export var socket_provider_id := ""
@export var dependency_hint_id := ""
## 这个节点要求父级提供的接口。
@export var required_interfaces: Array[String] = []
## 只要父级提供其中任意一个接口就能装（用于 AR/AK 通用枪托）。
@export var any_interfaces: Array[String] = []
@export var required := false
@export var ui_order := 0
## 旧 7 槽映射；用于旧构建/旧预设迁移，-1 表示没有对应槽位。
@export var legacy_slot := -1
## 空节点在 UI 里的提示，例如“需要 AR15_BARREL_NUT”。
@export var empty_hint := ""


func kind_name() -> String:
	return AssemblyDefs.kind_name(part_kind)
