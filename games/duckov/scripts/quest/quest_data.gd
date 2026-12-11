class_name QuestData
extends Resource
## 一个任务（本体 `Quest`）。
##
## tasks / rewards 用 `Array[Dictionary]` 内嵌而不是再拆小资源类：本体这两张表
## 有二十几种子类型，每种字段都不一样，拆成 20 个 Resource 只会让存盘和读表
## 都变啰嗦；字典的键名在生成器里统一规整过（`scripts/quest/quest_defs.gd` 有
## 完整的键说明），运行时按 `type` 分支读。
##
## `prerequisite` 是**任务 id**（生成器把本体的 path_id 引用翻成了我们的 id，
## 翻不过来的丢掉并写进审计）；`next_ids` 由 relations 图的连线反推。

@export var id := -1
## 本体的唯一编号（PathID），任务链 / 商店解锁都靠它和别的系统对上
@export var path_id := 0
@export var display_name := ""
@export var description := ""
## 发布者（quest_giver_id）。1=杰夫 2=老吴 3=橘子 5=泥巴 6=纪念奖杯
## 7=小明 8=佛哥 10=艾力克斯 11=无名 —— 这些名字取自 relations 图的 `_name`
@export var giver_id := -1
@export var giver_name := ""
@export var require_level := 0
## 本体要求在某张图里才接得到；空 = 不限
@export var require_scene_id := ""
@export var prerequisite: Array[int] = []
## 后继任务（由 relations 图连线反推，不是本体字段）
@export var next_ids: Array[int] = []
@export var lock_in_demo := false
## [{type, amount, item_id, unlock_path}]，见 QuestDefs.REWARD_*
@export var rewards: Array[Dictionary] = []
## [{type, item_id, amount, key, scene, target, radius, money}]，见 QuestDefs.TASK_*
@export var tasks: Array[Dictionary] = []


func label() -> String:
	if display_name != "":
		return display_name
	return "任务 %d" % id


## 有没有还接不了的自动判定项（`auto=false` 的任务要靠玩家手动交，不进自动进度）
func has_manual_task() -> bool:
	for t in tasks:
		if bool((t as Dictionary).get("auto", true)) == false:
			return true
	return false
