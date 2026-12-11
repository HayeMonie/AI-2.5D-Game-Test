class_name QuestDefs
extends RefCounted
## 任务的枚举与类型常量（SYS.5 · S-21 / S-22 / S-23）。
##
## 常量值就是 `docs/ref/data/quests.json` 里的 type 字符串，生成器照抄、
## 运行时照比，中间不做"翻译层" —— 以后本体导表多一种任务类型，加一个常量
## 和一个分支就接上了，不用改数据。

enum State { LOCKED, AVAILABLE, ACTIVE, COMPLETED, FAILED, ABANDONED }

## 奖励类型（本体 `QuestReward_*`）
const REWARD_EXP := "exp"
const REWARD_MONEY := "money"
const REWARD_ITEM := "item"
## 桥接商店：把某一家商店 / 某个货架解锁成可购买（本体 `QuestReward_UnlockStockItem`）
const REWARD_UNLOCK_STOCK := "unlock_stock"

## 任务类型（本体 `QuestTask_*`）
const TASK_SUBMIT_ITEMS := "submit_items"
const TASK_KILL := "kill"
const TASK_EVENT := "event"
const TASK_REACH := "reach"
const TASK_BUILD := "build"
const TASK_EVACUATE := "evacuate"
const TASK_BEACON := "beacon"
const TASK_SUBMIT_MONEY := "submit_money"
const TASK_PERK := "perk"
const TASK_USE_ITEM := "use_item"
## 小游戏 / 存档检查这类我们没有对应系统的，标 manual：不会自动完成，
## 但玩家可以在任务日志里手动交付（`force_complete`），免得永远卡住
const TASK_MANUAL := "manual"

## 哪些类型能自动判定完成
const AUTO_TYPES: Array[String] = [TASK_SUBMIT_ITEMS, TASK_KILL, TASK_SUBMIT_MONEY]
## 哪些类型在当前版本里只能靠玩家手动交（S-23 只做门禁查询，不改关卡几何）
const MANUAL_TYPES: Array[String] = [
	TASK_EVENT, TASK_REACH, TASK_BUILD, TASK_EVACUATE, TASK_BEACON,
	TASK_PERK, TASK_USE_ITEM, TASK_MANUAL,
]


static func state_name(s: int) -> String:
	match s:
		State.LOCKED:
			return "未解锁"
		State.AVAILABLE:
			return "可接取"
		State.ACTIVE:
			return "进行中"
		State.COMPLETED:
			return "已完成"
		State.FAILED:
			return "已失败"
		State.ABANDONED:
			return "已放弃"
	return "?"


static func state_color(s: int) -> Color:
	match s:
		State.LOCKED:
			return Color(0.52, 0.54, 0.58)
		State.AVAILABLE:
			return Color(1.0, 0.84, 0.32)
		State.ACTIVE:
			return Color(0.55, 0.85, 1.0)
		State.COMPLETED:
			return Color(0.48, 0.86, 0.52)
		State.FAILED:
			return Color(0.92, 0.42, 0.40)
		State.ABANDONED:
			return Color(0.75, 0.55, 0.85)
	return Color(0.8, 0.8, 0.8)


## 任务类型的中文名（UI 列表用）
static func task_name(t: String) -> String:
	match t:
		TASK_SUBMIT_ITEMS:
			return "提交物品"
		TASK_KILL:
			return "击杀"
		TASK_EVENT:
			return "触发事件"
		TASK_REACH:
			return "到达地点"
		TASK_BUILD:
			return "建造设施"
		TASK_EVACUATE:
			return "撤离"
		TASK_BEACON:
			return "解锁信标"
		TASK_SUBMIT_MONEY:
			return "提交金币"
		TASK_PERK:
			return "解锁天赋"
		TASK_USE_ITEM:
			return "使用物品"
		TASK_MANUAL:
			return "手动交付"
	return t


## 这一行任务现在的文字。自动类型显示进度，手动类型提示去哪儿交。
static func task_line(t: Dictionary, progress: int) -> String:
	var type := str(t.get("type", ""))
	var amount := int(t.get("amount", 0))
	var head := task_name(type)
	match type:
		TASK_SUBMIT_ITEMS:
			return "%s：%s %d/%d" % [head, str(t.get("item_name", "物品")),
				mini(progress, amount), amount]
		TASK_KILL:
			var tail := ""
			if int(t.get("head", 0)) == 1:
				tail = "（爆头）"
			elif int(t.get("head", 0)) == 2:
				tail = "（非爆头）"
			return "%s：%d/%d%s" % [head, mini(progress, amount), amount, tail]
		TASK_SUBMIT_MONEY:
			return "%s：%d/%d" % [head, mini(progress, amount), amount]
		TASK_REACH:
			return "%s：目标 #%s（半径 %.0f m）" % [head, str(t.get("target", "")),
				float(t.get("radius", 0.0))]
		TASK_BUILD:
			return "%s：%s" % [head, str(t.get("building", ""))]
		TASK_BEACON:
			return "%s：%s" % [head, str(t.get("beacon", ""))]
		TASK_EVACUATE:
			return "%s：%s" % [head, str(t.get("scene", ""))]
		TASK_PERK:
			return "%s：%s / %s" % [head, str(t.get("perk_tree", "")), str(t.get("perk", ""))]
		TASK_USE_ITEM:
			return "%s：%s x%d" % [head, str(t.get("item_name", "物品")), amount]
		TASK_EVENT, TASK_MANUAL:
			var d := str(t.get("desc", ""))
			if d != "" and not d.begins_with("Quest_"):
				return "%s：%s" % [head, d]
			return "%s：%s" % [head, str(t.get("key", ""))]
	return "%s x%d" % [head, amount]


## 奖励行文字
static func reward_line(r: Dictionary) -> String:
	match str(r.get("type", "")):
		REWARD_EXP:
			return "经验 +%d" % int(r.get("amount", 0))
		REWARD_MONEY:
			return "金币 +%d" % int(r.get("amount", 0))
		REWARD_ITEM:
			var n := str(r.get("item_name", ""))
			if n == "":
				n = str(r.get("item_id", "物品"))
			return "%s x%d" % [n, int(r.get("amount", 1))]
		REWARD_UNLOCK_STOCK:
			return "解锁商店货架 #%d" % int(r.get("unlock_path", 0))
	return str(r.get("type", ""))
