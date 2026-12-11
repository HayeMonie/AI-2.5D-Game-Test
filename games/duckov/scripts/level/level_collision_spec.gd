extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_collision_spec.gd"
## MAP.0 / M-04 —— 碰撞层生成规范（资源化）。
##
## 渲染层与碰撞层是两份产物：渲染层按唯一网格分组出 MultiMesh，碰撞层按
## trimesh 出 StaticBody3D。这里定的是碰撞层这侧的预算与分类口径，
## 烘焙工具读它，审计工具也读它（预算超了就红）。

## 碰撞体按这个尺寸分块（米）。分块是为了让物理 broadphase 有东西可剪。
@export var chunk_size := 128.0
## 全关碰撞三角面预算，超了审计报红
## 150 万是拿 level34 实测基线定的：level34 全图 18075 个实例烘出
## 1,204,201 个三角（去重后），留 ~25% 余量给新图。新图超了先查是不是
## 该图的网格本来就密，别直接抬这个数；确实要抬，改这份资源而不是改代码。
@export var tri_budget := 1500000
## 每个碰撞体允许的最大三角面数，0 = 不限（地形那种大块另说）
@export var max_tris_per_body := 0
## 凸包简化阈值（米）：大于这个尺度的小起伏可以塌成简化体。
## 0 = 不做简化，全部按 trimesh 走（level34 现状）
@export var convex_simplify_threshold := 0.0
## 静态 / 动态分类：命中名字的走动态体（升降台 / 可推车），其余是静态
@export var dynamic_name_regex := "(?i)(elevator|lift_|platform_move|movable|pushable|cart_move)"
## 动态体所在的物理层（默认 1）
@export var static_collision_layer := 1
@export var dynamic_collision_layer := 2
## 门洞开凿后的残片小于这个体量就整块丢掉，免得留下锯齿碎片
@export var carve_fragment_footprint := 0.05

var _re_dyn: RegEx = null


func is_dynamic(node_name: String) -> bool:
	if dynamic_name_regex.is_empty():
		return false
	if _re_dyn == null:
		_re_dyn = RegEx.create_from_string(dynamic_name_regex)
	return _re_dyn.search(node_name) != null


func in_budget(tris: int) -> bool:
	return tris <= tri_budget


func body_tris_ok(tris: int) -> bool:
	return max_tris_per_body <= 0 or tris <= max_tris_per_body


func summary() -> Dictionary:
	return {
		"chunk_size": chunk_size,
		"tri_budget": tri_budget,
		"max_tris_per_body": max_tris_per_body,
		"convex_simplify_threshold": convex_simplify_threshold,
		"dynamic_name_regex": dynamic_name_regex,
		"static_collision_layer": static_collision_layer,
		"dynamic_collision_layer": dynamic_collision_layer,
		"carve_fragment_footprint": carve_fragment_footprint,
	}


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_collision_spec"
	return s
