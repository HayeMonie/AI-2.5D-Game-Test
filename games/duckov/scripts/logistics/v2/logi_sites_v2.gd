class_name LogiSitesV2
extends Resource
## 后勤 v2 的站点布局表（`data/logi_sites_v2_<level>.tres`）。
##
## 为什么要新开一张而不是改 v1 那张：level34 的 9 个点是 `s8_logi_smoke` 的断言对象，
## 动它等于拆上一阶段的回归红线；v2 的角色也从 4 种扩到 6 种（L-07 的最小前置），
## 旧表压根没地方存。
##
## 六类角色（§5.1）：
##   field    资源田   不收 / 产 RAW
##   refinery 精炼厂   收 RAW / 产 MAT（安全区 ×1.0，前线 ×0.45）
##   factory  兵工厂   收 MAT / 产 SUPPLY（出厂即箱，前线不设）
##   depot    仓库     全收（安全区大库 / 缓存区中转）
##   base     前线基地 只收箱 / 消耗 + 重生
##   trader   回收口   白名单（沿用 v1 商人，不进 v2 账本）
##
## `pos` 用 Vector2（x, z），高度不归布局管 —— 摆的时候射线贴地。

const ROLE_FIELD := "field"
const ROLE_REFINERY := "refinery"
const ROLE_FACTORY := "factory"
const ROLE_DEPOT := "depot"
const ROLE_BASE := "base"
const ROLE_TRADER := "trader"
## 旧 4 角色 -> 新 6 角色（L-07 的映射）
const ROLE_ALIAS := {"node": ROLE_FIELD, "refine": ROLE_REFINERY,
	"pile": ROLE_DEPOT, "outpost": ROLE_BASE}

const ROLES: Array[String] = [ROLE_FIELD, ROLE_REFINERY, ROLE_FACTORY,
	ROLE_DEPOT, ROLE_BASE, ROLE_TRADER]

const ZONE_SAFE := "safe"
const ZONE_CACHE := "cache"
const ZONE_FRONT := "front"
const ZONES: Array[String] = [ZONE_SAFE, ZONE_CACHE, ZONE_FRONT]
## 站点归属：**留空 = 全图共享**（现在的四块资源田）。两队各一套的点位写阵营 id
## （`ally` / `enemy`），由 `LogiServiceV2` 按站点分账、面板按队伍聚合。
const FACTION_SHARED := ""

@export var display_name := ""
@export var entries: Array[Dictionary] = []
@export var note := ""


func count() -> int:
	return entries.size()


func role_of(site_id: String) -> String:
	for e in entries:
		if str((e as Dictionary).get("id", "")) == site_id:
			return str((e as Dictionary).get("role", ""))
	return ""


func faction_of(site_id: String) -> String:
	for e in entries:
		if str((e as Dictionary).get("id", "")) == site_id:
			return str((e as Dictionary).get("faction", ""))
	return ""


## 某个阵营的条目（`faction` 留空 = 共享）；role 非空时再按角色筛。
func of_faction(faction: String, role := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in entries:
		var d := e as Dictionary
		if str(d.get("faction", "")) != faction:
			continue
		if role != "" and str(d.get("role", "")) != role:
			continue
		out.append(d)
	return out


## 按角色挑条目（UI / 自检用）
func of_role(role: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in entries:
		if str((e as Dictionary).get("role", "")) == role:
			out.append(e as Dictionary)
	return out


## 结构自检：返回问题列表（空 = 没问题）。只验"配错了没"，
## 不验"站不站得住" —— 那得进关卡打射线。
func problems() -> Array[String]:
	var out: Array[String] = []
	var seen: Dictionary = {}
	var i := 0
	for e in entries:
		var d := e as Dictionary
		var id := str(d.get("id", ""))
		if id == "":
			out.append("第 %d 条没填 id" % i)
			i += 1
			continue
		if seen.has(id):
			out.append("id 重复：%s" % id)
		seen[id] = true
		var role := str(d.get("role", ""))
		if not ROLES.has(role):
			out.append("%s 的角色不是 6 种之一：%s" % [id, role])
		var zone := str(d.get("zone", ""))
		if not ZONES.has(zone):
			out.append("%s 的分区不是 safe / cache / front：%s" % [id, zone])
		if role == ROLE_FIELD and not LogiMats.RAW.has(str(d.get("kind", ""))):
			out.append("资源田 %s 的 kind 不是原料：%s" % [id, str(d.get("kind", ""))])
		if role == ROLE_BASE and zone == ZONE_CACHE:
			out.append("基地 %s 不能在 cache 分区：%s" % [id, zone])
		i += 1
	if of_role(ROLE_FIELD).is_empty():
		out.append("一个资源田都没有：后勤链起不来")
	if of_role(ROLE_REFINERY).is_empty():
		out.append("一个精炼厂都没有：原料变不成材料")
	if of_role(ROLE_BASE).is_empty():
		out.append("一个前线基地都没有：补给没地方消耗")
	var has_front_base := false
	for d in of_role(ROLE_BASE):
		if str((d as Dictionary).get("zone", "")) == ZONE_FRONT:
			has_front_base = true
			break
	if not has_front_base:
		out.append("一个前线基地都没有：safe 主基地只保底重生")
	return out


## 同址判定：role_a / role_b 有没有一对在 dist 米以内（L-50 的"三点成组"）
func has_within(role_a: String, role_b: String, dist: float) -> bool:
	for a in of_role(role_a):
		for b in of_role(role_b):
			if _pos(a).distance_to(_pos(b)) <= dist:
				return true
	return false


static func _pos(d: Dictionary) -> Vector2:
	return d.get("pos", Vector2.ZERO) as Vector2
