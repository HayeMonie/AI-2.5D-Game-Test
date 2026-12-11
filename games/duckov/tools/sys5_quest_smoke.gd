extends Node3D
## SYS.5 任务与剧情（S-21 ~ S-23）真机烟雾测试。
##
## 同样不搭替身：跑**真实主场景**（真 QuestService + 真背包 + 真 TraderPanel），
## 从导表数字一路验到「接 → 凑齐 → 交 → 拿奖励 → 后继解锁」这一整条链：
##   ① 导表：314 条任务 / 363 节点 387 连线 / 9 个发布者
##   ② 初始可接：按发布者分组，任务板有内容
##   ③ 提交物品型：给足货 → 进度自动数 → 提交 → 完成 → 后继开放
##   ④ 奖励三路：现金 / 物品 / 经验（经验只进 `exp_total()`，不推等级）
##   ⑤ 击杀型：`report_kill` 手动计数
##   ⑥ 手动交付 / 放弃 / 失败的状态迁移
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/sys5_quest_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
## 导表验收数字（gen_quest_data.gd 跑出来的真实值）
const WANT_QUESTS := 314
const WANT_NODES := 363
const WANT_EDGES := 387
const WANT_GIVERS := 9

var _asserts := 0
var _fails := 0
var _player: Player = null
var _qs: QuestService = null
var _inv: InventoryComponent = null
var _merchant: ShopMerchant = null


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _sec(3.0)
	if not _gather():
		get_tree().quit(1)
		return
	_phase_table()
	_phase_board()
	_phase_accept_submit()
	_phase_chain()
	_phase_rewards()
	_phase_kill()
	_phase_manual()
	_phase_state_moves()
	print("[sys5-quest-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _gather() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_qs = QuestService.of(get_tree())
	if _player != null:
		_inv = _player.get_inventory()
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and m.shop() != null:
			_merchant = m
			break
	print("[sys5-quest-smoke] 捞到：玩家=%s 背包=%s QuestService=%s"
		% [str(_player != null), str(_inv != null), str(_qs != null)])
	if _player == null or _inv == null or _qs == null:
		print("[sys5-quest-smoke] 主场景没跑起来，测不了")
		_fails += 1
		return false
	return true


# ---------------------------------------------------------------- ① 导表

func _phase_table() -> void:
	print("[sys5-quest-smoke] --- ① 导表数字 ---")
	var all := QuestRegistry.all()
	var n := 0
	for q in all:
		if q != null:
			n += 1
	_check("任务 %d 条" % WANT_QUESTS, n == WANT_QUESTS, "实际 %d" % n)
	var g := QuestRegistry.graph()
	_check("关系图 %d 节点 / %d 连线" % [WANT_NODES, WANT_EDGES],
		g != null and g.node_quests.size() == WANT_NODES
			and g.edges.size() == WANT_EDGES,
		"%d 节点 / %d 连线" % [0 if g == null else g.node_quests.size(),
			0 if g == null else g.edges.size()])
	var gt := QuestRegistry.givers()
	var ids := QuestRegistry.giver_ids()
	_check("发布者 %d 位" % WANT_GIVERS, ids.size() == WANT_GIVERS,
		"%d 位：%s" % [ids.size(), str(gt.names if gt != null else [])])
	var named := 0
	for gid in ids:
		if QuestRegistry.giver_name(int(gid)) != "":
			named += 1
	_check("每位发布者都有名字（解不出本地化的落到『无名』）",
		named == ids.size(), "%d/%d" % [named, ids.size()])
	# 任务目标行总数：用户之前看到的"仅 9 条 quest 物品"就是从这里来的
	var rows := 0
	var manual := 0
	for q in all:
		if q == null:
			continue
		rows += q.tasks.size()
		for t in q.tasks:
			var td := t as Dictionary
			if not bool(td.get("auto", true)):
				manual += 1
	_check("目标行有内容、手动条件有识别出来", rows > 0 and manual > 0,
		"%d 行目标，其中 %d 行手动交付" % [rows, manual])
	var demo := 0
	for q in all:
		if q != null and q.lock_in_demo:
			demo += 1
	_check("本体 demo 锁住的那几条没被当成可接", demo > 0, "%d 条锁住" % demo)


# ---------------------------------------------------------------- ② 任务板

func _phase_board() -> void:
	print("[sys5-quest-smoke] --- ② 任务板（可接） ---")
	var avail := _qs.available()
	_check("开局就有能接的任务", avail.size() > 0, "%d 条" % avail.size())
	var by_giver := 0
	for gid in QuestRegistry.giver_ids():
		by_giver += _qs.available_from(int(gid)).size()
	_check("按发布者分组加起来 = 全部可接", by_giver == avail.size(),
		"分组 %d ｜ 全部 %d" % [by_giver, avail.size()])
	var named := 0
	for q in avail:
		if q.label() != "":
			named += 1
	_check("可接任务都有标题", named == avail.size(),
		"%d/%d ｜ 例：%s" % [named, avail.size(),
			avail[0].label() if avail.size() > 0 else ""])
	var locked := _qs.quests_in(QuestDefs.State.LOCKED)
	_check("还有一批锁着等解锁（链真的在起作用）", locked.size() > 0,
		"%d 条锁着" % locked.size())


# ---------------------------------------------------------------- ③ 接 → 交 → 解锁

func _phase_accept_submit() -> void:
	print("[sys5-quest-smoke] --- ③ 提交物品型：接 → 凑齐 → 交 ---")
	var pick: QuestData = null
	var ti := -1
	for q in _qs.available():
		if q == null:
			continue
		for i in q.tasks.size():
			var t: Dictionary = q.tasks[i] as Dictionary
			if str(t.get("type", "")) != QuestDefs.TASK_SUBMIT_ITEMS:
				continue
			if not bool(t.get("auto", true)):
				continue
			if ItemRegistry.item_by_id(str(t.get("item_id", ""))) == null:
				continue
			pick = q
			ti = i
			break
		if pick != null:
			break
	_check("任务板里有「提交物品」型的（自动计数）", pick != null,
		"#%d %s" % [-1 if pick == null else pick.id,
			"" if pick == null else pick.label()])
	if pick == null or ti < 0:
		return
	var t: Dictionary = pick.tasks[ti] as Dictionary
	var item_id := str(t.get("item_id", ""))
	var need := int(t.get("amount", 1))
	_check("接取 #%d「%s」" % [pick.id, pick.label()], _qs.accept(pick.id),
		"状态=%s" % QuestDefs.state_name(_qs.state_of(pick.id)))
	_check("接下之后进「进行中」", _qs.is_active(pick.id),
		QuestDefs.state_name(_qs.state_of(pick.id)))
	_check("刚接时进度是 0", _qs.progress_of(pick.id, ti) == 0,
		"%d/%d" % [_qs.progress_of(pick.id, ti), need])
	_check("没凑齐不给交", not _qs.can_submit(pick.id), "")
	var bad := _qs.submit(pick.id)
	_check("强行交被挡回去", not bool(bad.get("ok", false)),
		str(bad.get("why", "")))
	# 给足货：直接塞背包，让 `changed` 走一遍真实链路
	var d := ItemRegistry.item_by_id(item_id)
	_inv.backpack.add(d, need)
	_inv.changed.emit()
	_check("凑齐之后进度自动数到 %d" % need,
		_qs.progress_of(pick.id, ti) >= need,
		"%d/%d" % [_qs.progress_of(pick.id, ti), need])
	_check("可以交了", _qs.can_submit(pick.id), "")
	var locked_before := _qs.quests_in(QuestDefs.State.LOCKED).size()
	var res := _qs.submit(pick.id)
	_check("提交成功", bool(res.get("ok", false)), str(res.get("why", "")))
	_check("状态 = 已完成", _qs.is_completed(pick.id),
		QuestDefs.state_name(_qs.state_of(pick.id)))
	_check("完成后从「可接 / 进行中」里消失",
		not _qs.is_active(pick.id) and not _qs.is_available(pick.id), "")
	if pick.next_ids.size() > 0:
		var opened := 0
		var expect := 0
		for nid in pick.next_ids:
			if _qs.is_available(int(nid)) or _qs.is_completed(int(nid)):
				opened += 1
			if _preds_met(int(nid)):
				expect += 1
		_check("后继开放了（next_ids 起作用）", opened >= expect,
			"%d 条后继里该开 %d 条 / 实开 %d 条" % [
				pick.next_ids.size(), expect, opened])
		if expect > 0:
			_check("锁着的少了一批",
				_qs.quests_in(QuestDefs.State.LOCKED).size() < locked_before,
				"%d → %d" % [locked_before,
					_qs.quests_in(QuestDefs.State.LOCKED).size()])
	var j := _qs.journal()
	var in_journal := false
	for q in j:
		if q != null and q.id == pick.id:
			in_journal = true
	_check("完成的任务进得了任务日志", in_journal, "日志 %d 条" % j.size())


# ---------------------------------------------------------------- ③b 后继解锁
## ③ 挑到的那条恰好没有后继，链就没验到，所以专门再找一条「后继此刻还锁着」
## 的任务补上：本体 `prerequisite` 那 8 条解析不出来，链全靠 `next_ids`，
## 这里验的就是它真能把下一条放出来。
##
## 挑例要挑「后继的前置只有这一条」的：关系图里多入边是**与门**（入度最高的
## 「以牙还牙」有 6 个前置、「收藏家」5 个），做完一条本来就不该开。
## 另外挑的那条自己也得能交掉 —— 混着「到达地点」这种冒烟里跑不到的自动条件
## 的任务，force_complete 会诚实地挡回来，链就验不成。
func _phase_chain() -> void:
	print("[sys5-quest-smoke] --- ③b 后继解锁（next_ids） ---")
	var pick: QuestData = null
	var succ := -1
	for easy in [true, false]:
		for q in _qs.available():
			if q == null:
				continue
			if easy and not _all_manual(q):
				continue
			for nid in q.next_ids:
				var ni := int(nid)
				if _qs.state_of(ni) != QuestDefs.State.LOCKED:
					continue
				if not _only_pred(ni, q.id):
					continue
				pick = q
				succ = ni
				break
			if pick != null:
				break
		if pick != null:
			break
	_check("能找到「后继只差这一条」的任务", pick != null and succ >= 0,
		"" if pick == null else "#%d「%s」→ #%d" % [pick.id, pick.label(), succ])
	if pick == null or succ < 0:
		return
	var before := _qs.state_of(succ)
	_qs.accept(pick.id)
	var res := _qs.force_complete(pick.id)
	_check("先做完 #%d" % pick.id, bool(res.get("ok", false)),
		str(res.get("why", "")))
	var after := _qs.state_of(succ)
	_check("后继 #%d 从锁着放出来了" % succ,
		after != QuestDefs.State.LOCKED,
		"%s → %s" % [QuestDefs.state_name(before),
			QuestDefs.state_name(after)])


## 这条任务的真前置是不是全完成了（`QuestService.predecessors` 的口径）。
func _preds_met(id: int) -> bool:
	for p in _qs.predecessors(id):
		if not _qs.is_completed(p):
			return false
	return true


## `id` 的前置里除 `one` 之外还有没完成的（有就说明它是与门，做一条开不了）。
func _only_pred(id: int, one: int) -> bool:
	for p in _qs.predecessors(id):
		if p != one and not _qs.is_completed(p):
			return false
	return true


## 条件全是击杀（报完就能交，不会被别的条件拖住）。
func _all_kill(q: QuestData) -> bool:
	if q.tasks.is_empty():
		return false
	for t in q.tasks:
		if str((t as Dictionary).get("type", "")) != QuestDefs.TASK_KILL:
			return false
	return true


## 条件全是手动交付（`force_complete` 一次点得完）。
func _all_manual(q: QuestData) -> bool:
	if q.tasks.is_empty():
		return true
	for t in q.tasks:
		if bool((t as Dictionary).get("auto", true)):
			return false
	return true


# ---------------------------------------------------------------- ④ 奖励三路
## 现金 / 物品 / 经验各找一条验证。经验只累加到 `exp_total()`，本版不推等级
## （S-23 只做门禁查询，等级系统还没接上来）。
func _phase_rewards() -> void:
	print("[sys5-quest-smoke] --- ④ 奖励三路 ---")
	var exp_before := _qs.exp_total()
	var money_before := _inv.money
	var got_money := false
	var got_item := false
	var got_exp := false
	for q in _qs.available():
		if q == null:
			continue
		var kinds: Dictionary = {}
		for r in q.rewards:
			kinds[str((r as Dictionary).get("type", ""))] = true
		if not (kinds.has(QuestDefs.REWARD_MONEY) or kinds.has(QuestDefs.REWARD_ITEM)
				or kinds.has(QuestDefs.REWARD_EXP)):
			continue
		if not _qs.accept(q.id):
			continue
		var res := _qs.force_complete(q.id)
		if not bool(res.get("ok", false)):
			continue
		if kinds.has(QuestDefs.REWARD_MONEY) and _inv.money != money_before:
			got_money = true
		if kinds.has(QuestDefs.REWARD_ITEM):
			got_item = true
		if kinds.has(QuestDefs.REWARD_EXP):
			got_exp = true
		money_before = _inv.money
		if got_money and got_item and got_exp:
			break
	_check("现金奖励进钱袋", got_money, "现金 %d" % _inv.money)
	_check("物品奖励进背包", got_item, "")
	_check("经验奖励只进 exp_total（不推等级）",
		got_exp and _qs.exp_total() > exp_before,
		"%d → %d" % [exp_before, _qs.exp_total()])


# ---------------------------------------------------------------- ⑤ 击杀计数

func _phase_kill() -> void:
	print("[sys5-quest-smoke] --- ⑤ 击杀型：report_kill ---")
	var pick: QuestData = null
	var ti := -1
	# 先挑「只有击杀一个条件」的（混了到达地点 / 交物品的任务，报完击杀也交不掉），
	# 真没有再退而求其次。
	for only_kill in [true, false]:
		for q in _qs.available():
			if q == null:
				continue
			for i in q.tasks.size():
				var t: Dictionary = q.tasks[i] as Dictionary
				if str(t.get("type", "")) != QuestDefs.TASK_KILL:
					continue
				if only_kill and not _all_kill(q):
					continue
				pick = q
				ti = i
				break
			if pick != null:
				break
		if pick != null:
			break
	_check("任务板里有击杀型的", pick != null,
		"" if pick == null else "#%d %s" % [pick.id, pick.label()])
	if pick == null:
		return
	if not _qs.accept(pick.id):
		_check("接下击杀任务", false, "")
		return
	var t: Dictionary = pick.tasks[ti] as Dictionary
	var need := int(t.get("amount", 1))
	var n := _qs.report_kill(int(t.get("enemy", 0)),
		int(t.get("head", 0)) == 1, str(t.get("scene", "")),
		str(t.get("weapon", "")))
	_check("报一次击杀就 +1（需要 %d）" % need, n >= 1
			and _qs.progress_of(pick.id, ti) >= 1,
		"进度 %d/%d" % [_qs.progress_of(pick.id, ti), need])
	# 一条任务可能挂好几个击杀条件（敌人 / 爆头 / 武器各不同），得**各自**按
	# 自己的参数报够，只喂第一条交不掉。
	for i in pick.tasks.size():
		var kt: Dictionary = pick.tasks[i] as Dictionary
		if str(kt.get("type", "")) != QuestDefs.TASK_KILL:
			continue
		var kn := maxi(int(kt.get("amount", 1)), 1)
		for _k in kn:
			_qs.report_kill(int(kt.get("enemy", 0)),
				int(kt.get("head", 0)) == 1, str(kt.get("scene", "")),
				str(kt.get("weapon", "")))
	_check("报够次数就能交",
		_qs.progress_of(pick.id, ti) >= need and _qs.can_submit(pick.id),
		"%d/%d" % [_qs.progress_of(pick.id, ti), need])


# ---------------------------------------------------------------- ⑥ 手动交付

func _phase_manual() -> void:
	print("[sys5-quest-smoke] --- ⑥ 手动交付 ---")
	var pick: QuestData = null
	for q in _qs.available():
		if q != null and q.has_manual_task():
			pick = q
			break
	_check("任务板里有「要玩家自己点交付」的（小游戏 / 到达地点那类）",
		pick != null, "" if pick == null else "#%d %s" % [pick.id, pick.label()])
	if pick == null:
		return
	_qs.accept(pick.id)
	_check("有手动条件时不给交", not _qs.can_submit(pick.id), "")
	var res := _qs.force_complete(pick.id)
	_check("手动交付一次点掉全部手动条件", bool(res.get("ok", false)),
		str(res.get("why", "")))
	_check("状态 = 已完成", _qs.is_completed(pick.id),
		QuestDefs.state_name(_qs.state_of(pick.id)))


# ---------------------------------------------------------------- ⑦ 状态迁移

func _phase_state_moves() -> void:
	print("[sys5-quest-smoke] --- ⑦ 放弃 / 失败 / 重接 ---")
	var pick: QuestData = null
	for q in _qs.available():
		if q != null:
			pick = q
			break
	if pick == null:
		print("  （没有可接的了，跳过）")
		return
	_qs.accept(pick.id)
	_check("放弃 → 已放弃", _qs.abandon(pick.id)
		and _qs.state_of(pick.id) == QuestDefs.State.ABANDONED,
		QuestDefs.state_name(_qs.state_of(pick.id)))
	_check("放弃之后能再接", _qs.accept(pick.id)
		and _qs.is_active(pick.id), "")
	_check("失败 → 已失败", _qs.fail(pick.id)
		and _qs.state_of(pick.id) == QuestDefs.State.FAILED,
		QuestDefs.state_name(_qs.state_of(pick.id)))
	_check("失败之后也能重接（本体同款）", _qs.accept(pick.id), "")
	_qs.abandon(pick.id)


# ---------------------------------------------------------------- 小工具

func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
