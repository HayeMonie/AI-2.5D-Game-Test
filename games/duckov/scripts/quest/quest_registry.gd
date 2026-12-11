class_name QuestRegistry
extends RefCounted
## 任务目录 -> 资源索引。表由 `tools/gen_quest_data.gd` 生成。

const DB_PATH := "res://games/duckov/data/quest/quest_db.tres"
const GRAPH_PATH := "res://games/duckov/data/quest/quest_graph.tres"
const GIVER_PATH := "res://games/duckov/data/quest/givers.tres"

static var _db: QuestDatabase = null
static var _db_tried := false
static var _graph: QuestGraph = null
static var _graph_tried := false
static var _givers: GiverTable = null
static var _giver_tried := false


static func db() -> QuestDatabase:
	if not _db_tried:
		_db_tried = true
		_db = load(DB_PATH) as QuestDatabase
		if _db == null:
			push_warning("[quest_registry] 没有 %s，先跑 gen_quest_data.gd" % DB_PATH)
	return _db


static func graph() -> QuestGraph:
	if not _graph_tried:
		_graph_tried = true
		_graph = load(GRAPH_PATH) as QuestGraph
	return _graph


static func givers() -> GiverTable:
	if not _giver_tried:
		_giver_tried = true
		_givers = load(GIVER_PATH) as GiverTable
	return _givers


static func all() -> Array[QuestData]:
	var d := db()
	return [] if d == null else d.quests


static func by_id(id: int) -> QuestData:
	for q in all():
		if q != null and q.id == id:
			return q
	return null


static func by_path_id(path_id: int) -> QuestData:
	for q in all():
		if q != null and q.path_id == path_id:
			return q
	return null


static func by_giver(giver_id: int) -> Array[QuestData]:
	var out: Array[QuestData] = []
	for q in all():
		if q != null and q.giver_id == giver_id:
			out.append(q)
	return out


static func giver_name(giver_id: int) -> String:
	var g := givers()
	if g == null:
		return "无名"
	var i := g.ids.find(giver_id)
	if i < 0:
		return "无名"
	return g.names[i]


static func giver_ids() -> Array[int]:
	var g := givers()
	return [] if g == null else g.ids


## 一个任务接了之后会解锁哪些后继（`prerequisite` + relations 图连线）
static func successors(id: int) -> Array[int]:
	var q := by_id(id)
	return [] if q == null else q.next_ids
