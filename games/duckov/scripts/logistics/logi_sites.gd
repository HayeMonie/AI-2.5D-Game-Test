class_name LogiSites
extends Resource
## 一张后勤站点布局表（`data/logi_sites_level34.tres`）。
##
## 为什么落在 .tres：和 `RustZoneLayout` 一个道理——采集点 / 精炼厂摆哪儿是会反复
## 挪的东西（落在楼顶或水里就得换点），挪一次不该改一次代码。
##
## 四张表各是一条 Dictionary：
##   nodes      {id, kind("scrap"|"cell"), pos: Vector2(x, z)}
##   refineries {id, front: bool, pos}
##   stockpiles {id, safe: bool, pos}
##   outposts   {id, pos}   ← 据点是**固定点**，本版不建造 / 不升级，只摆位置
##   traders    {id, pos}   ← 商人 / 回收口：信号源在这里交付（S9 · SYS.1c）
## `pos` 用 Vector2（x, z）：高度不归布局管，摆的时候射线贴地。

@export var display_name := ""
@export var nodes: Array[Dictionary] = []
@export var refineries: Array[Dictionary] = []
@export var stockpiles: Array[Dictionary] = []
@export var outposts: Array[Dictionary] = []
@export var traders: Array[Dictionary] = []
@export var note := ""

const ROLES := ["node", "refine", "pile", "outpost"]


func count() -> int:
	return (nodes.size() + refineries.size() + stockpiles.size()
		+ outposts.size() + traders.size())


## 结构自检：返回问题列表（空 = 没问题）。只验"配错了没"，
## 不验"站不站得住"——那得进关卡打射线。
func problems() -> Array[String]:
	var out: Array[String] = []
	var seen: Dictionary = {}
	var i := 0
	for n in nodes:
		var d := n as Dictionary
		var id := str(d.get("id", ""))
		out.append_array(_id_problems("采集点", i, id, seen))
		if not LogiDefs.is_raw(str(d.get("kind", ""))):
			out.append("采集点 %s 的 kind 不是原料（scrap / cell）：%s" % [
				id, str(d.get("kind", ""))])
		i += 1
	i = 0
	for r in refineries:
		out.append_array(_id_problems("精炼厂", i, str((r as Dictionary).get("id", "")), seen))
		i += 1
	i = 0
	for s in stockpiles:
		out.append_array(_id_problems("仓库", i, str((s as Dictionary).get("id", "")), seen))
		i += 1
	i = 0
	for o in outposts:
		out.append_array(_id_problems("据点", i, str((o as Dictionary).get("id", "")), seen))
		i += 1
	i = 0
	for t in traders:
		out.append_array(_id_problems("商人", i, str((t as Dictionary).get("id", "")), seen))
		i += 1
	if nodes.is_empty():
		out.append("一个采集点都没有：后勤链起不来")
	if stockpiles.is_empty():
		out.append("一个仓库都没有：采到的东西没地方存")
	return out


func _id_problems(role: String, index: int, id: String, seen: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if id == "":
		out.append("%s 第 %d 条没填 id" % [role, index])
		return out
	if seen.has(id):
		out.append("id 重复：%s" % id)
	seen[id] = true
	return out
