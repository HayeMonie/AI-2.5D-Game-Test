class_name FactionDefs
extends RefCounted
## 阵营的唯一入口（SYS.1b · S-35）。和 `RustDefs` / `LogiDefs` 同一套路子：
## 静态查询，不挂节点，headless 自检能直接调。
##
## 三件事：谁跟谁能打（`is_hostile`）、每个阵营的安全区在哪（`safe_circle`）、
## 一个实体属于哪边（`faction_of`）。全部读 `data/faction.tres`；读不到就退回
## 下面这份出厂基线 + `RaidDefs` 的安全区几何，所以**没配表也能跑**。
##
## 关系设定：竞争非战争 —— 蓝队内部互不伤害、橙队内部互不伤害、锈潮对**双方**
## 敌对；蓝队 vs 橙队是敌对（抢核心 / 截胡都要能动手）。单机下玩家恒为蓝队。

const DATA_PATH := "res://games/duckov/data/faction.tres"

const ALLY := "ally"
const ENEMY := "enemy"
const RUST := "rust"
const FACTIONS: Array[String] = [ALLY, ENEMY, RUST]

## 显示名跟着 v2 分区走：蓝队守左上、橙队守右下（面板 / 地图图例都读它）
const BASE_NAME := {
	ALLY: "蓝队",
	ENEMY: "橙队",
	RUST: "锈潮",
}
## 出厂敌对关系：蓝队↔橙队 敌对；锈潮对双方敌对；同阵营内部不打。
const BASE_HOSTILE: Array[String] = ["ally>enemy", "ally>rust", "enemy>rust"]
## 实体上读阵营的字段名（`faction`）。没有这个字段就退回分组 / 阵营组。
const PROP := "faction"

static var _cache: FactionData = null
static var _tried := false
static var _level_data: FactionData = null


# ---------------------------------------------------------------- 装载

static func data() -> FactionData:
	if _level_data != null:
		return _level_data
	if _cache == null and not _tried:
		_tried = true
		var r := load(DATA_PATH) as FactionData
		if r != null:
			_cache = r
	if _cache == null:
		_cache = fallback()
	return _cache


## The raid scene owns this override; editor/legacy scenes still read faction.tres.
static func set_level_data(value: FactionData) -> void:
	_level_data = value


## 改完 `faction.tres` 之后调一次（数值编辑器的「应用到数据」也走这里）。
static func reload() -> void:
	_cache = null
	_tried = false


## 没配表时的出厂表（安全区几何来自 `RaidDefs` 的 safe 分组，不另起一套数值源）
static func fallback() -> FactionData:
	var d := FactionData.new()
	d.factions = FACTIONS.duplicate()
	for f in FACTIONS:
		d.display_name[f] = str(BASE_NAME.get(f, f))
	d.hostile_pairs = BASE_HOSTILE.duplicate()
	var s := RaidDefs.effective("safe")
	if float(s.get("ally_r", 0.0)) > 0.0:
		d.safe_zone[ALLY] = {
			"x": float(s.get("ally_x", 0.0)),
			"z": float(s.get("ally_z", 0.0)),
			"r": float(s.get("ally_r", 0.0)),
		}
	if float(s.get("enemy_r", 0.0)) > 0.0:
		d.safe_zone[ENEMY] = {
			"x": float(s.get("enemy_x", 0.0)),
			"z": float(s.get("enemy_z", 0.0)),
			"r": float(s.get("enemy_r", 0.0)),
		}
	return d


# ---------------------------------------------------------------- 查询

static func factions() -> Array[String]:
	var d := data()
	if d.factions.is_empty():
		return FACTIONS.duplicate()
	return d.factions.duplicate()


static func display_name(faction: String) -> String:
	if faction == "":
		return "无阵营"
	return data().name_of(faction)


## 两边能互相伤害吗。空 / 未知阵营一律 false —— 环境伤害、世界伤害不该被
## 阵营规则挡掉，也不该因为"不认识"就把人打死。
static func is_hostile(a: String, b: String) -> bool:
	return data().hostile(a, b)


## 这个阵营的安全区圆 {"x","z","r"}。没有安全区的阵营返回 {}。
static func safe_circle(faction: String) -> Dictionary:
	var c := data().circle_of(faction)
	if not c.is_empty():
		return c
	# 表里没写这个阵营的圆：退回 RaidDefs（ally_ / enemy_ 那两组基线）
	var s := RaidDefs.effective("safe")
	var pre := "ally_" if faction == ALLY else ("enemy_" if faction == ENEMY else "")
	if pre == "":
		return {}
	var r := float(s.get(pre + "r", 0.0))
	if r <= 0.0:
		return {}
	return {"x": float(s.get(pre + "x", 0.0)), "z": float(s.get(pre + "z", 0.0)), "r": r}


## SYS.15 ｜ 出生 / 复活圆心 = 安全区圆心，不再有第二套坐标。
## SYS.13 曾因「safe_circle 挪动会连带机坪 / 商人 / 分区回归」，用 RESPAWN_FIELD
## 把橙队出生点单独覆盖到 (1758,-174)，安全区仍留在 (1740,-180) 建筑群里。
## 那只是半个修复：玩家不卡墙了，但整颗安全区仍压在主城建筑群上。
## SYS.15 直接把安全区圆心迁到 (1740,-84)（真实主场景圆级扫描 90 m 内 100% 净空），
## 机坪 / 商人排线 / 分区几何全部按 safe_circle 自动跟随，双坐标覆盖因此撤除。
## 现在首次出生（_spawn_for）、死亡复活（base_safe_o）、安全区判定三者同源同点。
## 保留函数名是为了不动 net_service.gd 的调用点（并行开发避让）。
static func respawn_circle(faction: String) -> Dictionary:
	return safe_circle(faction)


static func has_safe(faction: String) -> bool:
	return not safe_circle(faction).is_empty()


## 这个实体属于哪个阵营。读不到就当无阵营（""）—— 箱子、车、树都不参战，
## 它们落在谁的安全区里都一样。
static func faction_of(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	if node.has_method("get_faction"):
		var v := str(node.call("get_faction"))
		if v != "":
			return v
	if PROP in node:
		var p := str(node.get(PROP))
		if p != "":
			return p
	for f in factions():
		if node.is_in_group("faction_%s" % f):
			return f
	# 单机：玩家恒为己方（S-35「多人只留接口」）
	if node.is_in_group("player"):
		return ALLY
	return ""


## 两个实体之间能打吗（`health_component.hurt()` 的阵营豁免用它）
static func nodes_hostile(a: Node, b: Node) -> bool:
	return is_hostile(faction_of(a), faction_of(b))


## 给实体打阵营标记（顺带进 `faction_<id>` 组，方便按组扫）
static func assign(node: Node, faction: String) -> void:
	if node == null or faction == "":
		return
	if PROP in node:
		node.set(PROP, faction)
	for f in factions():
		if node.is_in_group("faction_%s" % f):
			node.remove_from_group("faction_%s" % f)
	node.add_to_group("faction_%s" % faction)


## 一张给人看的关系表（结算面板 / 自检打印用）
static func dump() -> String:
	var out: Array[String] = []
	for a in factions():
		var foes: Array[String] = []
		for b in factions():
			if is_hostile(a, b):
				foes.append(display_name(b))
		var c := safe_circle(a)
		var zone := "无安全区" if c.is_empty() else "(%.0f, %.0f) r%.0f" % [
			float(c.get("x", 0.0)), float(c.get("z", 0.0)), float(c.get("r", 0.0))]
		out.append("%s：敌对[%s] · 安全区 %s" % [
			display_name(a), "、".join(foes) if not foes.is_empty() else "无", zone])
	return " ｜ ".join(out)
