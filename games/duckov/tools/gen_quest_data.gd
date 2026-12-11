extends SceneTree
## 生成任务数据（SYS.5 · S-21 / S-22）：`data/quest/quest_db.tres`
## + `quest_graph.tres` + `givers.tres`，并把审计**追加**到
## `tools/_out/shop_quest_audit.txt`（商店那份由 gen_shop_data.gd 写）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_quest_data.gd
##
## 真相源 `docs/ref/data/quests.json` 有三块，各管一件事：
##   quests    316 条（1 条 id=None、1 条 id=-1 是模板，只收 id>=0 的 314 条）
##   relations 设计图：363 节点 / 387 连线。任务的**真名**和发布者写在节点
##             `_name` 里（`#111 启动资金   [杰夫]`），设计备注在 `_comment`；
##             本体 quests 表里的 `display_name` 全是 `Quest_N` 占位符，
##             所以名字优先取图、取不到才回退本地化。
##   givers    23 条（path_id + questGiverID），真正发任务的只有 9 个 id。
##
## 本体任务表混着一堆 Unity 组件噪声（`DecalProjector` / `Points` / 3 之类），
## 这里只认 `QuestDefs` 里列过的类型，其余丢弃并计数进审计。

const JSON_PATH := "res://docs/ref/data/quests.json"
const ITEMS_JSON := "res://docs/ref/data/items.json"
const DIR_QUEST := "res://games/duckov/data/quest"
const DB_PATH := DIR_QUEST + "/quest_db.tres"
const GRAPH_PATH := DIR_QUEST + "/quest_graph.tres"
const GIVER_PATH := DIR_QUEST + "/givers.tres"
const AUDIT_PATH := "res://games/duckov/tools/_out/shop_quest_audit.txt"

## 本体 `require_level` 打到 9999 的是模板任务，永远不开放
const LOCK_LEVEL := 9999

var _t2o: Dictionary = {}
var _our: Dictionary = {}
## 任务 id -> 图上节点的标题 / 备注
var _titles: Dictionary = {}
var _comments: Dictionary = {}
## 任务 id -> 图上方括号里的发布者名
var _node_giver: Dictionary = {}
var _node_ids: Array[int] = []
var _node_names: Array[String] = []
var _node_comments: Array[String] = []
var _edges: Array[Vector2i] = []
var _prereq_miss: Array[String] = []
var _noise_task: Dictionary = {}
var _noise_reward: Dictionary = {}
var _no_item: Array[String] = []
var _locked: Array[int] = []
var _givers: GiverTable = null


func _initialize() -> void:
	Loc.ensure()
	_load_item_maps()
	var raw: Variant = _read_json(JSON_PATH)
	if raw == null:
		quit(1)
		return
	_read_graph(raw.get("relations", []))
	var db := _build_db(raw.get("quests", []))
	_link_nexts(db)
	_save(db, DB_PATH)
	_save(_build_graph(), GRAPH_PATH)
	_save(_build_givers(db), GIVER_PATH)
	_write_audit(db)
	print("[gen_quest] 任务 %d 条 / 图 %d 节点 %d 连线 / 发布者 %d 个" % [
		db.quests.size(), _node_ids.size(), _edges.size(), _giver_count(db)])
	quit(0)


# ---------------------------------------------------------------- 图

## `_serializedGraph` 是一段 JSON 字符串（Unity 序列化包了一层），
## 里面才有节点 / 连线。节点下标就是连线 `$ref` 指向的编号。
func _read_graph(relations: Array) -> void:
	if relations.is_empty():
		push_warning("[gen_quest] 没有 relations，任务名只能退回 Quest_N")
		return
	var fields: Dictionary = (relations[0] as Dictionary).get("fields", {}) as Dictionary
	var txt := str(fields.get("_serializedGraph", ""))
	if txt == "":
		return
	var parsed: Variant = JSON.parse_string(txt)
	if parsed == null:
		push_warning("[gen_quest] _serializedGraph 不是合法 JSON")
		return
	var g: Dictionary = parsed as Dictionary
	var nodes: Array = g.get("nodes", []) as Array
	for i in nodes.size():
		var n: Dictionary = nodes[i] as Dictionary
		var nm := str(n.get("_name", ""))
		_node_names.append(nm)
		_node_comments.append(str(n.get("_comment", "")))
		_node_ids.append(int(n.get("questID", -1)))
		var qid := int(n.get("questID", -1))
		if qid < 0:
			continue
		var t := _title_of(nm)
		if t != "" and not _titles.has(qid):
			_titles[qid] = t
		var c := str(n.get("_comment", ""))
		if c != "" and not _comments.has(qid):
			_comments[qid] = c
		var gv := _giver_of(nm)
		if gv != "" and not _node_giver.has(qid):
			_node_giver[qid] = gv
	var conns: Array = g.get("connections", []) as Array
	for c2 in conns:
		var cd: Dictionary = c2 as Dictionary
		var s: Dictionary = cd.get("_sourceNode", {}) as Dictionary
		var t2: Dictionary = cd.get("_targetNode", {}) as Dictionary
		var si := int(s.get("$ref", -1))
		var ti := int(t2.get("$ref", -1))
		if si < 0 or ti < 0 or si >= _node_ids.size() or ti >= _node_ids.size():
			continue
		_edges.append(Vector2i(si, ti))


# ---------------------------------------------------------------- 任务

func _build_db(raw_quests: Array) -> QuestDatabase:
	var db := QuestDatabase.new()
	# 先建 path_id -> id，供 prerequisite 反查（本体 prerequisite 存的是引用
	# 的 path_id，不是任务 id）
	var p2i: Dictionary = {}
	for r in raw_quests:
		var rd: Dictionary = r as Dictionary
		if _qid_of(rd) < 0:
			continue
		p2i[int(rd.get("path_id", 0))] = _qid_of(rd)
	var out: Array[QuestData] = []
	for r in raw_quests:
		var q: Dictionary = r as Dictionary
		# id=None 与 id=-1 是本体模板，不是真任务
		var rid2 := _qid_of(q)
		if rid2 < 0:
			continue
		var d := QuestData.new()
		d.id = int(rid2)
		d.path_id = int(q.get("path_id", 0))
		d.giver_id = int(q.get("quest_giver_id", -1))
		d.require_level = int(q.get("require_level", 0))
		d.require_scene_id = str(q.get("require_scene_id", ""))
		d.lock_in_demo = bool(q.get("lock_in_demo", false))
		d.display_name = _name_of(d)
		d.description = _desc_of(d)
		if d.require_level >= LOCK_LEVEL:
			# 本体拿 9999 当"永远不开放"，这里沿用：标成 demo 锁，接不到
			d.lock_in_demo = true
			_locked.append(d.id)
		for p in (q.get("prerequisite", []) as Array):
			var pd: Dictionary = p as Dictionary
			var pp := int(pd.get("m_PathID", 0))
			if p2i.has(pp):
				var pid := int(p2i[pp])
				if pid != d.id and not d.prerequisite.has(pid):
					d.prerequisite.append(pid)
			else:
				_prereq_miss.append("任务 %d 的前置 path_id %d 翻不出任务 id（丢弃）" % [
					d.id, pp])
		d.tasks = _build_tasks(q.get("tasks", []) as Array, d.id)
		d.rewards = _build_rewards(q.get("rewards", []) as Array, d.id)
		out.append(d)
	db.quests = out
	db.note = "由 tools/gen_quest_data.gd 从 docs/ref/data/quests.json + relations 图生成：%d 条任务 / %d 个发布者。" % [
		out.size(), _giver_count(db)]
	return db


## 名字优先取图节点的标题，取不到再退回本地化 `Quest_<id>`，
## 都没有才用本体占位符 `Quest_N` —— 免得 UI 上掉出一串 Quest_805。
func _name_of(d: QuestData) -> String:
	if _titles.has(d.id):
		return str(_titles[d.id])
	var loc := Loc.t("Quest_%d" % d.id, "")
	if loc != "":
		return loc
	return "任务 %d" % d.id


## 描述：图上的设计备注最全；没有就退回本地化 `Quest_<id>_Desc`。
func _desc_of(d: QuestData) -> String:
	if _comments.has(d.id):
		return str(_comments[d.id])
	return Loc.t("Quest_%d_Desc" % d.id, "")


func _build_tasks(raw: Array, qid: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t in raw:
		var td: Dictionary = t as Dictionary
		var ty := str(td.get("type", ""))
		var d := _task_dict(ty, td, qid)
		if d.is_empty():
			continue
		d["auto"] = QuestDefs.AUTO_TYPES.has(str(d["type"]))
		out.append(d)
	return out


func _task_dict(ty: String, td: Dictionary, qid: int) -> Dictionary:
	match ty:
		"SubmitItems":
			return {
				"type": QuestDefs.TASK_SUBMIT_ITEMS,
				"amount": int(td.get("requiredAmount", 1)),
				"item_id": _item_of(td.get("itemTypeID", 0), qid),
				"item_name": _item_name(td.get("itemTypeID", 0)),
			}
		"QuestTask_UseItem":
			return {
				"type": QuestDefs.TASK_USE_ITEM,
				"amount": int(td.get("requireAmount", 1)),
				"item_id": _item_of(td.get("itemTypeID", 0), qid),
				"item_name": _item_name(td.get("itemTypeID", 0)),
			}
		"QuestTask_KillCount":
			# 本体三个 bool 里只有两个有意义：要求爆头 / 要求不爆头
			var head := 0
			if bool(td.get("requireHeadShot", false)):
				head = 1
			elif bool(td.get("withoutHeadShot", false)):
				head = 2
			return {
				"type": QuestDefs.TASK_KILL,
				"amount": int(td.get("requireAmount", 1)),
				"head": head,
				"scene": str(td.get("requireSceneID", "")),
				"enemy": int(td.get("requireEnemyType", 0)),
				"weapon": _item_of(td.get("weaponTypeID", 0), qid),
			}
		"QuestTask_TaskEvent":
			return {
				"type": QuestDefs.TASK_EVENT,
				"key": str(td.get("eventKey", "")),
				"desc": _clean_desc(str(td.get("description", ""))),
				"target": int(td.get("mapElement", 0)),
			}
		"QuestTask_ReachLocation":
			return {
				"type": QuestDefs.TASK_REACH,
				"target": str(td.get("mapElement", 0)),
				"radius": float(td.get("radius", 0.0)),
			}
		"QuestTask_ConstructBuilding":
			return {"type": QuestDefs.TASK_BUILD, "building": str(td.get("buildingID", ""))}
		"QuestTask_Evacuate":
			return {"type": QuestDefs.TASK_EVACUATE, "scene": str(td.get("requireSceneID", ""))}
		"QuestTask_UnlockBeacon":
			return {
				"type": QuestDefs.TASK_BEACON,
				"beacon": str(td.get("beaconID", "")),
				"index": int(td.get("beaconIndex", 0)),
			}
		"QuestTask_SubmitMoney":
			return {"type": QuestDefs.TASK_SUBMIT_MONEY, "amount": int(td.get("money", 0))}
		"QuestTask_UnlockPerk":
			return {
				"type": QuestDefs.TASK_PERK,
				"perk_tree": str(td.get("perkTreeID", "")),
				"perk": str(td.get("perkObjectName", "")),
			}
		"QuestTask_CheckSaveData", "QuestTask_Snake_Score", \
		"QuestTask_MouseDodger_Score", "QuestTask_GoldMiner_Level":
			# 小游戏 / 存档检查这类我们没有对应系统，标 manual：
			# 不会自己完成，但玩家能在任务日志里手动交，免得永远卡住
			return {
				"type": QuestDefs.TASK_MANUAL,
				"amount": int(td.get("targetScore", td.get("targetLevel", 1))),
				"key": ty,
				"desc": _clean_desc(str(td.get("description", ""))),
			}
	_noise_task[ty] = int(_noise_task.get(ty, 0)) + 1
	return {}


func _build_rewards(raw: Array, qid: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in raw:
		var rd: Dictionary = r as Dictionary
		var ty := str(rd.get("type", ""))
		match ty:
			"QuestReward_EXP":
				out.append({"type": QuestDefs.REWARD_EXP, "amount": int(rd.get("amount", 0))})
			"QuestReward_Money":
				out.append({"type": QuestDefs.REWARD_MONEY, "amount": int(rd.get("amount", 0))})
			"RewardItem":
				var iid := str(rd.get("item_our_id", ""))
				if iid == "" or not _our.has(iid):
					iid = _item_of(rd.get("itemTypeID", 0), qid)
				out.append({
					"type": QuestDefs.REWARD_ITEM,
					"amount": maxi(int(rd.get("amount", 1)), 1),
					"item_id": iid,
					"item_name": _reward_name(rd, iid),
				})
			"QuestReward_UnlockStockItem":
				# 本体这个奖励的 `unlockItem` 是 **Item TypeID**（17/252/784…），
				# 不是商店 path_id —— 已核对过，和商店那 13 个 quest_unlocks
				# 完全无交集。这里翻成我们的物品 id 记账，本版没有"默认锁定
				# 商品"清单，所以不改变货架可见性，见审计。
				out.append({
					"type": QuestDefs.REWARD_UNLOCK_STOCK,
					"unlock_path": int(rd.get("path_id", 0)),
					"unlock_item": _item_of(rd.get("unlockItem", 0), qid),
					"amount": 1,
				})
			_:
				_noise_reward[ty] = int(_noise_reward.get(ty, 0)) + 1
	return out


## 后继续承：本体 quests 表**没有后继字段**，只有 8 条 prerequisite，
## 真正的"做完 A 才出现 B"全在 relations 图的连线里，所以由边反推。
func _link_nexts(db: QuestDatabase) -> void:
	var by_id: Dictionary = {}
	for q in db.quests:
		by_id[q.id] = q
	for e in _edges:
		var a := _node_ids[e.x]
		var b := _node_ids[e.y]
		if a < 0 or b < 0 or a == b or not by_id.has(a) or not by_id.has(b):
			continue
		var qa: QuestData = by_id[a]
		if not qa.next_ids.has(b):
			qa.next_ids.append(b)
	for q in db.quests:
		q.next_ids.sort()


func _build_graph() -> QuestGraph:
	var g := QuestGraph.new()
	g.node_quests = _node_ids
	g.node_names = _node_names
	g.node_comments = _node_comments
	g.edges = _edges
	g.note = "relations 图：%d 节点 / %d 连线，任务名与发布者取自节点 _name。" % [
		_node_ids.size(), _edges.size()]
	return g


func _build_givers(db: QuestDatabase) -> GiverTable:
	# 只建一次：审计里还要再读一遍同一张表，重复建会把“无名”记两遍
	if _givers != null:
		return _givers
	var t := GiverTable.new()
	# 发布者中文名：图节点 `_name` 的方括号（`[杰夫]`）按 quest_giver_id 归拢；
	# 图上没有节点的发布者（目前只有 id 11）退回"无名"并写进审计。
	var names: Dictionary = {}
	var counts: Dictionary = {}
	for q in db.quests:
		counts[q.giver_id] = int(counts.get(q.giver_id, 0)) + 1
		if _node_giver.has(q.id) and not names.has(q.giver_id):
			names[q.giver_id] = str(_node_giver[q.id])
	var gids: Array[int] = []
	for k in counts.keys():
		gids.append(int(k))
	gids.sort()
	for g2 in gids:
		t.ids.append(g2)
		t.names.append(str(names.get(g2, "无名")))
		t.counts.append(int(counts[g2]))
		if not names.has(g2):
			_prereq_miss.append("发布者 id %d 在图上没有节点，名字退回“无名”" % g2)
	t.note = "%d 个发布者（名字来自 relations 图节点 _name 的方括号）" % t.ids.size()
	_givers = t
	return t


func _giver_count(db: QuestDatabase) -> int:
	var s := {}
	for q in db.quests:
		s[q.giver_id] = true
	return s.size()


# ---------------------------------------------------------------- 内部

## 从节点 `_name` 里剥出任务标题。
## 三种写法都要能处理：`#111 启动资金   [杰夫]`、`#4 猎人上路   [杰夫]`、
## `-- PROXY --\n#301\n神秘的门   [小明]`。
func _title_of(nm: String) -> String:
	for ln in nm.split("\n"):
		var t := (ln as String).replace("-- PROXY --", "").strip_edges()
		if t == "":
			continue
		if t.begins_with("#"):
			var sp := t.find(" ")
			if sp <= 0:
				continue
			t = t.substr(sp + 1).strip_edges()
		var b := t.find("[")
		if b >= 0:
			t = t.substr(0, b).strip_edges()
		if t != "":
			return t
	return ""


## 节点 `_name` 方括号里的发布者名
func _giver_of(nm: String) -> String:
	var b := nm.find("[")
	var e := nm.find("]")
	if b < 0 or e <= b:
		return ""
	return nm.substr(b + 1, e - b - 1).strip_edges()


func _clean_desc(s: String) -> String:
	if s == "" or s.begins_with("Quest_"):
		return ""
	return s


## 本体任务 id。`JSON.parse_string` 把 JSON 的数字全解成 float，
## 所以这里不能只用 `typeof(...) == TYPE_INT` 判；`id` 还可能是 null
## （本体 dump 里有一条模板任务就是 null），统一翻成 -1 表示"不是任务"。
func _qid_of(q: Dictionary) -> int:
	var v: Variant = q.get("id", null)
	if v == null:
		return -1
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return -1
	var i := int(v)
	return -1 if i < 0 else i


## 本体 Item TypeID -> 我们的物品 id；翻不出来记审计，UI 上显示本体编号
func _item_of(type_id: Variant, qid: int) -> String:
	var tid := int(type_id)
	if tid <= 0:
		return ""
	var id := str(_t2o.get(tid, ""))
	if id != "":
		return id
	_no_item.append("任务 %d 的物品 type=%d 没有我们的资源" % [qid, tid])
	return ""


func _item_name(type_id: Variant) -> String:
	var id := str(_t2o.get(int(type_id), ""))
	if id == "":
		return "物品#%d" % int(type_id)
	var d := ItemRegistry.item_by_id(id)
	if d != null:
		return d.display_name
	return id


func _reward_name(rd: Dictionary, iid: String) -> String:
	var zh := str(rd.get("item_zh", ""))
	if zh != "":
		return zh
	if iid == "":
		return "物品#%d" % int(rd.get("itemTypeID", 0))
	var d := ItemRegistry.item_by_id(iid)
	return d.display_name if d != null else iid


func _load_item_maps() -> void:
	var items: Variant = _read_json(ITEMS_JSON)
	if items != null:
		for r in items:
			var rd: Dictionary = r as Dictionary
			_t2o[int(rd.get("type_id", 0))] = str(rd.get("our_id", ""))
	ItemRegistry.ensure_loaded()
	for d in ItemRegistry.items():
		_our[d.id] = true


func _read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("[gen_quest] 读不到 %s" % path)
		return null
	var txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(txt)
	if parsed == null:
		push_error("[gen_quest] %s 不是合法 JSON" % path)
		return null
	return parsed


func _save(res: Resource, path: String) -> void:
	DirAccess.make_dir_recursive_absolute(DIR_QUEST)
	var err := ResourceSaver.save(res, path)
	if err != OK:
		push_error("[gen_quest] 存盘失败 %s（%d）" % [path, err])
		return
	print("[gen_quest] %s 已写入" % path)


## 审计追加在商店那份后面：丢弃了什么、为什么丢，都要能看见。
func _write_audit(db: QuestDatabase) -> void:
	var lines: Array[String] = []
	lines.append("")
	lines.append("=== SYS.5 任务数据审计 ===")
	var n_task := 0
	var n_reward := 0
	var n_manual := 0
	for q in db.quests:
		n_task += q.tasks.size()
		n_reward += q.rewards.size()
		if q.has_manual_task():
			n_manual += 1
	var n_next := 0
	for q in db.quests:
		n_next += q.next_ids.size()
	lines.append("任务 %d 条 / 任务行 %d / 奖励行 %d / 后继连线 %d / 含手动交付的任务 %d" % [
		db.quests.size(), n_task, n_reward, n_next, n_manual])
	lines.append("图 %d 节点 / %d 连线" % [_node_ids.size(), _edges.size()])
	lines.append("")
	lines.append("--- 发布者（%d 个）---" % _giver_count(db))
	var g := _build_givers(db)
	for i in g.ids.size():
		lines.append("  id=%-3d %-8s 发过 %d 条" % [g.ids[i], g.names[i], g.counts[i]])
	lines.append("")
	lines.append("--- require_level>=%d 的模板任务（接不到，标 demo 锁）---" % LOCK_LEVEL)
	if _locked.is_empty():
		lines.append("  （无）")
	for i in _locked:
		lines.append("  任务 %d" % i)
	lines.append("")
	lines.append("--- 翻不出来的引用（丢弃，%d 条）---" % _prereq_miss.size())
	if _prereq_miss.is_empty():
		lines.append("  （无）")
	for s in _prereq_miss:
		lines.append("  " + s)
	lines.append("")
	lines.append("--- 丢弃的任务子类型（本体 dump 噪声，非 QuestTask_*）---")
	for k in _noise_task.keys():
		lines.append("  %-24s x%d" % [str(k), int(_noise_task[k])])
	if _noise_task.is_empty():
		lines.append("  （无）")
	lines.append("--- 丢弃的奖励子类型 ---")
	for k in _noise_reward.keys():
		lines.append("  %-24s x%d" % [str(k), int(_noise_reward[k])])
	if _noise_reward.is_empty():
		lines.append("  （无）")
	lines.append("")
	lines.append("--- 翻不出物品资源的任务行（UI 显示本体 TypeID）---")
	var uniq: Array[String] = []
	for s in _no_item:
		if not uniq.has(s):
			uniq.append(s)
	lines.append("  共 %d 处，样例：%s" % [_no_item.size(),
		"；".join(uniq.slice(0, 8)) if not uniq.is_empty() else "（无）"])
	var f := FileAccess.open(AUDIT_PATH, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(AUDIT_PATH, FileAccess.WRITE)
	if f == null:
		push_error("[gen_quest] 写不了审计文件 %s" % AUDIT_PATH)
		return
	f.seek_end()
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("[gen_quest] 审计追加 -> %s" % AUDIT_PATH)
