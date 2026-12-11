class_name GiverTable
extends Resource
## quest_giver_id -> 中文名。
##
## 名字来自 relations 图节点 `_name` 里的方括号（`#111 启动资金   [杰夫]`），
## 一张图 363 个节点把 9 个发布者全盖住了。图的 `_name` 和 `quest_giver_id`
## 是一一对应的（生成器核对过），所以这张表就是"谁在发任务"的唯一真相。

@export var ids: Array[int] = []
@export var names: Array[String] = []
## 每个发布者发过多少条任务（UI 分组时按这个排）
@export var counts: Array[int] = []
@export var note := ""
