class_name TutorialSteps
extends Resource
## TUT.1 步骤定义表（TU-01）。`data/tutorial/steps.tres` 的载体：
## 增删 / 改步骤只动表，不改代码。字段约定：
##   id        步骤唯一 id（存档按 id 记完成）
##   phase     所属教学阶段（start/basics/combat/loot/items/loop/world/growth/finale，
##             手册页"重看教学"按 phase 跳转）
##   text      Loc key（TUT_xxx，文案在 text_zh_en.json）
##   hint      按键提示："key:动作名" 显示当前绑定键，字面则原样显示
##   target    高亮目标：player / panel:xxx / zone:xxx / none
##   done      完成判定 {kind:..., n:..., id:...}（kind 见 tutorial_manager.gd 顶部表）
##   skippable 可否跳过（GM / UI 的跳过按钮按这个显隐）
##   est_sec   预计用时秒（15 分钟编排的估算依据，report 用）

@export var steps: Array[Dictionary] = []


func count() -> int:
	return steps.size()


func at(i: int) -> Dictionary:
	if i < 0 or i >= steps.size():
		return {}
	return steps[i]


func index_of(id: String) -> int:
	for i in steps.size():
		if str(steps[i].get("id", "")) == id:
			return i
	return -1


func first_of_phase(phase: String) -> int:
	for i in steps.size():
		if str(steps[i].get("phase", "")) == phase:
			return i
	return -1
