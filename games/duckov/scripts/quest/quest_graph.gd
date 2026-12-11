class_name QuestGraph
extends Resource
## 任务关系图（本体 `QuestRelations` 的 `_serializedGraph`，363 节点 / 387 连线）。
##
## 为什么要单独存：任务链**本体自己没有后继字段**，`prerequisite` 只有 8 条，
## 真正的"做完 A 才出现 B"全在这张设计图里。图上的 `_name` 还写着每个任务的
## 真实中文标题与发布者（`[杰夫]`），`_comment` 是设计备注 —— 比 `Quest_N`
## 这种占位符好用得多，所以任务名优先取这里。
##
## `edges` 存的是节点下标对，`node_quests` 把下标翻回任务 id。

## 节点下标 -> 任务 id（-1 = 这个节点不对应任何已导出的任务）
@export var node_quests: Array[int] = []
@export var node_names: Array[String] = []
## 节点上的中文设计备注（`_comment`），UI 里当任务描述用
@export var node_comments: Array[String] = []
## [from 节点下标, to 节点下标]
@export var edges: Array[Vector2i] = []
@export var note := ""
