class_name QuestDatabase
extends Resource
## 全部任务（本体 `QuestDatabase` 的全量导出，315 条有 id 的）。
## 由 `tools/gen_quest_data.gd` 生成。

@export var quests: Array[QuestData] = []
@export var note := ""
