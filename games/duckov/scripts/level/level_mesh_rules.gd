extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_mesh_rules.gd"
## MAP.0 / M-03 —— 网格分类规则产品化。
##
## level34 那 18075 个网格原本靠 `bake_level.gd` 顶部的一排 `const` 正则分类，
## 换一张图就得去改代码。这里把它变成资源：规则 + 阈值一起存进
## `data/levels/_default_mesh_rules.tres`，新图直接引用，要调就改资源。
##
## 判据顺序是硬性的（改顺序等于改结果）：
##   1. exclude  —— 隐形代理 / 触发盒，优先级压过一切
##   2. door     —— 门扇：不参与碰撞，但形状用来开洞
##   3. window   —— 窗：装饰件
##   4. structure—— 名字命中结构类 → 参与碰撞
##   5. 大件兜底—— 非结构但体量 >= big_prop_footprint（车厢 / 水箱 / 车）
##   6. 其余 → prop（道具）/ vegetation（植被），默认不参与碰撞
##
##  vegetation 只是一个标签，不改变碰撞结论：level34 现状是"树只要够大就有碰撞"，
##  想让新图的树一律不挡路，把 `vegetation_exempt` 打开即可（level34 保持 false
##  = 与现状逐字节一致）。

enum Category {
	INVISIBLE_PROXY,
	DOOR,
	WINDOW,
	STRUCTURE,
	VEGETATION,
	PROP,
}

const CATEGORY_NAMES := {
	Category.INVISIBLE_PROXY: "invisible_proxy",
	Category.DOOR: "door",
	Category.WINDOW: "window",
	Category.STRUCTURE: "structure",
	Category.VEGETATION: "vegetation",
	Category.PROP: "prop",
}

## 隐形代理 / 触发盒 / 遮挡体：一律排除，优先级最高
@export var exclude_regex := "(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)"
## 门：必须整词匹配，写成 "door" 会把 Indoors / Bedroom 全误判成门
@export var door_regex := "(?i)(^|[^a-z])(door|gate|shutter)"
## 窗：装饰件
@export var window_regex := "(?i)window|windnow|glass|blinds|curtain"
## 植被：只做标签，默认不改变碰撞（见 vegetation_exempt）
@export var vegetation_regex := "(?i)tree|bush|grass|plant|foliage|branch|leaf|vine|flower|shrub|palm|cactus|weed"
## 结构类：命中名字就配拥有碰撞
@export var structure_regex := "(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof"

## 参与射线（出生点 / 门洞校验）的最小体量
@export var raycast_footprint := 1.0
## 小于这个体量的实例连碰撞都懒得建
@export var min_collision_footprint := 0.15
## 大件的判定基准（MIN / BIG 供报告与后续规则用）
@export var min_footprint := 1.0
@export var big_footprint := 8.0
## 非结构类里，只有体量 >= 这个值的（车厢 / 水箱 / 车）才保留碰撞
@export var big_prop_footprint := 3.0
## 打开后植被一律不参与碰撞（新图可用；level34 为保持现状关闭）
@export var vegetation_exempt := false

var _re_cache: Dictionary = {}


func _rx(key: String, pattern: String) -> RegEx:
	if pattern.is_empty():
		return null
	var hit: RegEx = _re_cache.get(key) as RegEx
	if hit != null:
		return hit
	var re := RegEx.create_from_string(pattern)
	_re_cache[key] = re
	return re


func _hit(key: String, pattern: String, text: String) -> bool:
	var re := _rx(key, pattern)
	return re != null and re.search(text) != null


## 最大的那条边当作"体量"
static func footprint_of(size: Vector3) -> float:
	return maxf(size.x, maxf(size.y, size.z))


## 分类一个网格实例。返回 {category, category_name, reason, footprint}。
## reason 是给人看的判据，审计报"误分类清单"时直接拿它当列。
func classify(node_name: String, size: Vector3) -> Dictionary:
	var fp := footprint_of(size)
	if _hit("ex", exclude_regex, node_name):
		return _out(Category.INVISIBLE_PROXY, "exclude_regex", fp)
	if _hit("door", door_regex, node_name):
		return _out(Category.DOOR, "door_regex", fp)
	if _hit("win", window_regex, node_name):
		return _out(Category.WINDOW, "window_regex", fp)
	if _hit("struct", structure_regex, node_name):
		return _out(Category.STRUCTURE, "structure_regex", fp)
	if _hit("veg", vegetation_regex, node_name):
		return _out(Category.VEGETATION, "vegetation_regex", fp)
	if fp >= big_prop_footprint:
		return _out(Category.PROP, "big_prop(%.2f>=%.2f)" % [fp, big_prop_footprint], fp)
	return _out(Category.PROP, "prop", fp)


## 这个网格配不配拥有碰撞。返回 {solid, category, category_name, reason}。
## 结论与旧版 bake_level.gd 的 _solid() 完全一致（vegetation_exempt=false 时）。
func collision_of(node_name: String, size: Vector3) -> Dictionary:
	var c := classify(node_name, size)
	var cat: int = c["category"] as int
	var fp: float = c["footprint"] as float
	var solid := true
	var reason := "structure"
	match cat:
		Category.INVISIBLE_PROXY:
			solid = false
			reason = "invisible_proxy"
		Category.DOOR:
			solid = false
			reason = "door"
		Category.WINDOW:
			solid = false
			reason = "window"
		Category.VEGETATION:
			if vegetation_exempt:
				solid = false
				reason = "vegetation_exempt"
			elif fp < big_prop_footprint:
				solid = false
				reason = "vegetation_small"
			else:
				reason = "vegetation_big"
		Category.PROP:
			if fp < big_prop_footprint:
				solid = false
				reason = "prop_small"
			else:
				reason = "big_prop"
		_:
			reason = "structure"
	if fp < min_collision_footprint:
		solid = false
		reason = "tiny"
	c["solid"] = solid
	c["reason"] = reason
	return c


func _out(cat: Category, reason: String, fp: float) -> Dictionary:
	return {
		"category": cat as int,
		"category_name": CATEGORY_NAMES[cat],
		"reason": reason,
		"footprint": fp,
	}


## 规则摘要，写进烘焙报告 / 文档用
func summary() -> Dictionary:
	return {
		"exclude_regex": exclude_regex,
		"door_regex": door_regex,
		"window_regex": window_regex,
		"vegetation_regex": vegetation_regex,
		"structure_regex": structure_regex,
		"min_collision_footprint": min_collision_footprint,
		"big_prop_footprint": big_prop_footprint,
		"raycast_footprint": raycast_footprint,
		"vegetation_exempt": vegetation_exempt,
	}


## 与 level34 现状等价的默认规则
static func defaults() -> Resource:
	var r: Resource = (load(SCRIPT_PATH) as Script).new()
	r.resource_name = "default_mesh_rules"
	return r
