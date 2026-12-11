class_name QuestService
extends Node
## 任务运行时账本（SYS.5 · S-21 / S-22）。
##
## 挂在主场景里的一个纯 Node，和 `ShopService` 一个路子：任务**定义**在
## `QuestRegistry` 读资源，任务**状态**（接到没、哪一条进度到几、奖励发没发）
## 只活在这里，不写回 .tres —— 我们没有存档，写回去会让上一次跑冒烟的
## 结果变成下一次的基线。
##
## 状态机：LOCKED → AVAILABLE → ACTIVE → COMPLETED / FAILED / ABANDONED。
## 门禁只有两道真的（`lock_in_demo` 与前置任务），`require_level` 只记录
## 不门禁 —— 等级曲线是 S-27 的活，那一块还没落地，拿 0 级去卡会把
## 绝大多数任务一次性锁死。

const GROUP := "quest_service"

## 任务 id -> QuestDefs.State
var _state: Dictionary = {}
## 任务 id -> 真前置任务 id 数组（见 `_build_preds`）
var _preds: Dictionary = {}
## 任务 id -> 每条 task 的进度（Array[int]，和 QuestData.tasks 同序）
var _progress: Dictionary = {}
## 任务 id -> 这条是手动交付被玩家点掉的（manual 任务才用得上）
var _forced: Dictionary = {}
## 经验账本：S-27 的等级曲线没做，先只进账不入等级
var _exp := 0
## 被 `UnlockStockItem` 记过账的物品 id（our_id -> true）
var _unlocked_items: Dictionary = {}
var _log_lines: Array[Dictionary] = []
var _player: Node = null

signal quest_changed(id: int, state: int)


func _ready() -> void:
	add_to_group(GROUP)
	_reset()


## 场景里那一个任务服务；没有就返回 null（工具脚本常常不挂主场景）。
static func of(tree: SceneTree) -> QuestService:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as QuestService
		if s != null:
			return s
	return null


## 面板 / 冒烟都要认玩家身上的包，所以由主场景开局绑一次。
func bind(player: Node) -> void:
	_player = player


func player() -> Node:
	return _player


func _inv() -> InventoryComponent:
	if _player == null or not is_instance_valid(_player):
		return null
	if _player.has_method("get_inventory"):
		return _player.get_inventory() as InventoryComponent
	return null


# ---------------------------------------------------------------- 状态机

## 全表初始化：没有前置、也没被 demo 锁的任务一开始就可接。
func _reset() -> void:
	_state.clear()
	_progress.clear()
	_forced.clear()
	_build_preds()
	for q in QuestRegistry.all():
		if q == null:
			continue
		_state[q.id] = QuestDefs.State.LOCKED
	for q in QuestRegistry.all():
		if q == null or q.lock_in_demo:
			continue
		if _preds_of(q).is_empty():
			_state[q.id] = QuestDefs.State.AVAILABLE


## 真前置表：任务链**本体没有"前驱"字段**，`prerequisite` 那 8 条在生成器里
## 就因为 path_id 翻不出任务 id 全被丢掉了，唯一能用的链来自 relations 图反推
## 的 `next_ids` —— 把它按入边翻一遍就是前驱。本体 `prerequisite` 留着一起并
## 进去（将来生成器修好解析就自动生效）。
##
## 两个排除：前驱任务 `lock_in_demo`（永远交不掉，算前置会把后继永久锁死）；
## 前驱 id 在表里查不到（悬空引用）。
func _build_preds() -> void:
	_preds.clear()
	for q in QuestRegistry.all():
		if q == null:
			continue
		for p in q.prerequisite:
			_add_pred(q.id, int(p))
		for n in q.next_ids:
			_add_pred(int(n), q.id)


func _add_pred(id: int, pred: int) -> void:
	if id == pred or pred < 0:
		return
	var src := QuestRegistry.by_id(pred)
	if src == null or src.lock_in_demo:
		return
	if not _preds.has(id):
		_preds[id] = []
	var arr: Array = _preds[id] as Array
	if not arr.has(pred):
		arr.append(pred)


## 这个任务的真前置（对外的查询口，UI 想显示"还差谁"就问它）。
func predecessors(id: int) -> Array[int]:
	var out: Array[int] = []
	for p in (_preds.get(id, []) as Array):
		out.append(int(p))
	return out


func _preds_of(q: QuestData) -> Array:
	return _preds.get(q.id, []) as Array


func state_of(id: int) -> int:
	return int(_state.get(id, QuestDefs.State.LOCKED))


func is_available(id: int) -> bool:
	return state_of(id) == QuestDefs.State.AVAILABLE


func is_active(id: int) -> bool:
	return state_of(id) == QuestDefs.State.ACTIVE


func is_completed(id: int) -> bool:
	return state_of(id) == QuestDefs.State.COMPLETED


## 接取。已放弃 / 已失败的可以重接（本体这两档都能再来一次）。
func accept(id: int) -> bool:
	var s := state_of(id)
	if s != QuestDefs.State.AVAILABLE and s != QuestDefs.State.ABANDONED \
			and s != QuestDefs.State.FAILED:
		return false
	var q := QuestRegistry.by_id(id)
	if q == null:
		return false
	_progress[id] = _blank_progress(q)
	_forced[id] = {}
	_set_state(id, QuestDefs.State.ACTIVE)
	_recount(id)
	return true


func abandon(id: int) -> bool:
	if state_of(id) != QuestDefs.State.ACTIVE:
		return false
	# 放弃 = 进度归零但任务还在（本体放弃后能重新接），所以不删 _progress，
	# 只把数组清零，重新接时不用再建一次
	var p: Array = _progress.get(id, []) as Array
	for i in p.size():
		p[i] = 0
	_forced[id] = {}
	_set_state(id, QuestDefs.State.ABANDONED)
	return true


func fail(id: int) -> bool:
	if state_of(id) != QuestDefs.State.ACTIVE:
		return false
	_set_state(id, QuestDefs.State.FAILED)
	_note("任务「%s」失败" % QuestRegistry.by_id(id).label())
	return true


## 提交。自动类型的进度不够就不给交；手动类型（`auto=false`）靠玩家点。
func submit(id: int) -> Dictionary:
	var bad := func(why: String) -> Dictionary:
		return {"ok": false, "why": why}
	if state_of(id) != QuestDefs.State.ACTIVE:
		return bad.call("任务不在进行中")
	var q := QuestRegistry.by_id(id)
	if q == null:
		return bad.call("没有这条任务")
	_recount(id)
	if not _all_done(q):
		return bad.call("还有条件没完成")
	if not _pay_submit(q):
		return bad.call("钱不够交")
	_set_state(id, QuestDefs.State.COMPLETED)
	_grant(q)
	_open_successors(q)
	return {"ok": true, "why": ""}


## 手动交付：把这条任务里所有 `auto=false` 的条件一次性点掉，然后照常提交。
func force_complete(id: int) -> Dictionary:
	if state_of(id) != QuestDefs.State.ACTIVE:
		return {"ok": false, "why": "任务不在进行中"}
	var q := QuestRegistry.by_id(id)
	if q == null:
		return {"ok": false, "why": "没有这条任务"}
	var f: Dictionary = _forced.get(id, {}) as Dictionary
	for i in q.tasks.size():
		var t: Dictionary = q.tasks[i] as Dictionary
		if not bool(t.get("auto", true)):
			f[i] = true
	_forced[id] = f
	return submit(id)


func _blank_progress(q: QuestData) -> Array:
	var out: Array = []
	out.resize(q.tasks.size())
	out.fill(0)
	return out


func _set_state(id: int, s: int) -> void:
	_state[id] = s
	quest_changed.emit(id, s)


## 一个任务完成后，它的后继只要前置全完成就开放。
## 前置有两套：`prerequisite`（本体字段，8 条且全都翻不出任务 id）和
## 关系图反推的 `next_ids`（真正起作用的那套）。
func _open_successors(q: QuestData) -> void:
	for nid in q.next_ids:
		var n := QuestRegistry.by_id(int(nid))
		if n == null or n.lock_in_demo:
			continue
		if state_of(n.id) != QuestDefs.State.LOCKED:
			continue
		if not _prereq_done(n):
			continue
		_set_state(n.id, QuestDefs.State.AVAILABLE)


func _prereq_done(q: QuestData) -> bool:
	for p in _preds_of(q):
		if not is_completed(int(p)):
			return false
	return true


# ---------------------------------------------------------------- 进度

func progress_of(id: int, index: int) -> int:
	var p: Array = _progress.get(id, []) as Array
	return 0 if index < 0 or index >= p.size() else int(p[index])


func forced_of(id: int, index: int) -> bool:
	var f: Dictionary = _forced.get(id, {}) as Dictionary
	return bool(f.get(index, false))


## 这条任务现在能不能交（UI 拿它决定"提交"按钮亮不亮）。
func can_submit(id: int) -> bool:
	if not is_active(id):
		return false
	var q := QuestRegistry.by_id(id)
	return false if q == null else _all_done(q)


func _all_done(q: QuestData) -> bool:
	for i in q.tasks.size():
		var t: Dictionary = q.tasks[i] as Dictionary
		var need := int(t.get("amount", 1))
		if bool(t.get("auto", true)):
			if progress_of(q.id, i) < need:
				return false
		elif not forced_of(q.id, i):
			return false
	return true


## 重数这条任务的自动条件。背包一变就喊一次（`InventoryComponent.changed`）。
func _recount(id: int) -> void:
	var q := QuestRegistry.by_id(id)
	if q == null:
		return
	var p: Array = _progress.get(id, []) as Array
	if p.is_empty():
		p = _blank_progress(q)
		_progress[id] = p
	var inv := _inv()
	for i in q.tasks.size():
		var t: Dictionary = q.tasks[i] as Dictionary
		if not bool(t.get("auto", true)):
			continue
		match str(t.get("type", "")):
			QuestDefs.TASK_SUBMIT_ITEMS, QuestDefs.TASK_USE_ITEM:
				var have := 0 if inv == null or inv.backpack == null \
					else inv.backpack.count_of_id(str(t.get("item_id", "")))
				p[i] = mini(have, int(t.get("amount", 1)))
			QuestDefs.TASK_SUBMIT_MONEY:
				var cash := 0 if inv == null else inv.money
				p[i] = mini(cash, int(t.get("amount", 1)))


## 击杀上报。由敌人死亡那条线调（本体 `QuestTask_KillCount` 按
## requireAmount / requireHeadShot / requireSceneID / weaponTypeID 判）。
## 冒烟测试直接调它，不用真的打死一个。
func report_kill(enemy_type := 0, head := false, scene := "",
		weapon_id := "") -> int:
	var n := 0
	for id in _state.keys():
		if state_of(int(id)) != QuestDefs.State.ACTIVE:
			continue
		var q := QuestRegistry.by_id(int(id))
		if q == null:
			continue
		var p: Array = _progress.get(int(id), []) as Array
		for i in q.tasks.size():
			var t: Dictionary = q.tasks[i] as Dictionary
			if str(t.get("type", "")) != QuestDefs.TASK_KILL:
				continue
			if not _kill_match(t, enemy_type, head, scene, weapon_id):
				continue
			var need := int(t.get("amount", 1))
			if int(p[i]) < need:
				p[i] = int(p[i]) + 1
				n += 1
	return n


func _kill_match(t: Dictionary, enemy_type: int, head: bool, scene: String,
		weapon_id: String) -> bool:
	var head_mode := int(t.get("head", 0))
	if head_mode == 1 and not head:
		return false
	if head_mode == 2 and head:
		return false
	var want_enemy := int(t.get("enemy", 0))
	if want_enemy > 0 and want_enemy != enemy_type:
		return false
	var want_scene := str(t.get("scene", ""))
	if want_scene != "" and want_scene != scene:
		return false
	var want_weapon := str(t.get("weapon", ""))
	if want_weapon != "" and want_weapon != weapon_id:
		return false
	return true


## 背包变了就把所有在跑的任务重数一遍。任务最多 314 条、每条最多 8 行，
## 一次全扫比"挑着更新"省心，也不会漏掉"卖掉了又要重新凑"这种情况。
func on_inventory_changed() -> void:
	for id in _state.keys():
		if state_of(int(id)) == QuestDefs.State.ACTIVE:
			_recount(int(id))


# ---------------------------------------------------------------- 奖励

func _pay_submit(q: QuestData) -> bool:
	var inv := _inv()
	var need := 0
	for t in q.tasks:
		var td: Dictionary = t as Dictionary
		if str(td.get("type", "")) == QuestDefs.TASK_SUBMIT_MONEY:
			need += int(td.get("amount", 0))
	if need <= 0:
		return true
	if inv == null or inv.money < need:
		return false
	inv.money -= need
	return true


func _grant(q: QuestData) -> void:
	var inv := _inv()
	var parts: Array[String] = []
	for r in q.rewards:
		var rd: Dictionary = r as Dictionary
		match str(rd.get("type", "")):
			QuestDefs.REWARD_MONEY:
				var amt := int(rd.get("amount", 0))
				if inv != null:
					inv.money += amt
				parts.append("金币 +%d" % amt)
			QuestDefs.REWARD_ITEM:
				var n := _give_item(inv, str(rd.get("item_id", "")),
					int(rd.get("amount", 1)))
				parts.append("%s x%d" % [str(rd.get("item_name", "物品")), n])
			QuestDefs.REWARD_EXP:
				var e := int(rd.get("amount", 0))
				_exp += e
				parts.append("经验 +%d" % e)
			QuestDefs.REWARD_UNLOCK_STOCK:
				_unlock_stock(rd)
	if inv != null:
		inv.changed.emit()
	_note("完成任务「%s」：%s" % [q.label(),
		"（无奖励）" if parts.is_empty() else "、".join(parts)])


func _give_item(inv: InventoryComponent, item_id: String, amount: int) -> int:
	if item_id == "" or amount <= 0:
		return 0
	var d := ItemRegistry.item_by_id(item_id)
	if d == null:
		return 0
	if inv == null:
		return 0
	var left := amount
	var got := 0
	# 一次塞不下就多塞几次（不可堆叠的东西 `pickup` 一次只进一个）
	for _i in amount:
		var n := inv.pickup(d, left)
		if n <= 0:
			break
		got += n
		left -= n
		if left <= 0:
			break
	return got


## `UnlockStockItem` 的 `unlockItem` 是 Item TypeID，翻出来是我们的物品 id。
## 本版没有"默认锁定商品"清单，所以这里只记账（不改动货架可见性），
## 见 `tools/_out/shop_quest_audit.txt`。
func _unlock_stock(rd: Dictionary) -> void:
	var item_id := str(rd.get("unlock_item", ""))
	if item_id != "":
		_unlocked_items[item_id] = true
	var path_id := int(rd.get("unlock_path", 0))
	var shop := ShopService.of(get_tree())
	if shop != null and path_id > 0:
		shop.unlock_by_quest(path_id)


func unlocked_items() -> Array[String]:
	var out: Array[String] = []
	for k in _unlocked_items.keys():
		out.append(str(k))
	return out


func exp_total() -> int:
	return _exp


# ---------------------------------------------------------------- 查询

func quests_in(state: int) -> Array[QuestData]:
	var out: Array[QuestData] = []
	for q in QuestRegistry.all():
		if q == null:
			continue
		if state_of(q.id) == state:
			out.append(q)
	return out


func available() -> Array[QuestData]:
	return quests_in(QuestDefs.State.AVAILABLE)


func active() -> Array[QuestData]:
	return quests_in(QuestDefs.State.ACTIVE)


## 某个发布者现在能接的任务（商人面板按发布者分组用）
func available_from(giver_id: int) -> Array[QuestData]:
	var out: Array[QuestData] = []
	for q in available():
		if q.giver_id == giver_id:
			out.append(q)
	return out


## 任务日志（野外按 J 打开）：进行中 + 已完成 + 已失败，按状态排
func journal() -> Array[QuestData]:
	var out: Array[QuestData] = []
	out.append_array(active())
	out.append_array(quests_in(QuestDefs.State.COMPLETED))
	out.append_array(quests_in(QuestDefs.State.FAILED))
	return out


func log_lines(n: int) -> Array[Dictionary]:
	return _log_lines.slice(maxi(_log_lines.size() - n, 0), _log_lines.size())


func _note(text: String) -> void:
	_log_lines.append({"t": Time.get_ticks_msec() / 1000.0, "text": text})
	if _log_lines.size() > 40:
		_log_lines.remove_at(0)
	var inv := _inv()
	if inv != null:
		inv.notice.emit(text)
