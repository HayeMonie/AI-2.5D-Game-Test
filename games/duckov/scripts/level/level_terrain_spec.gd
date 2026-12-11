extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_terrain_spec.gd"
## MAP.0 / M-07 —— 地表掩码与散布规则的验收阈值（资源化）。
##
## 掩码四个通道 = 四类地表权重（R 路面 / G 建筑裙边夯实土 / B 草 / A 湿泥，
## 余下算裸土），由 tools/bake_terrain.gd 烘；运行时 scripts/terrain_scatter.gd
## 按同一张掩码撒草 / 碎石。这一份资源定的是"烘成什么样算合格"：
##   * 各类占比区间（材质分布对拍）
##   * 掩码判类与关卡几何的一致率（mask ↔ geometry 对拍）
##   * 按散布规则实算出来的近景密度区间（散布对拍）
##
## 阈值取自 level10 / level34 实测（见本报告同目录的 mask_audit.csv），
## 并留出余量：新图地形气质不同（雪地 / 沙漠 / 室内）不该被旧图的数字卡死。

# ---------- 1) 材质分布 ----------
## 每类占地比例（0~1），四类加起来不必为 1，余下是裸土
@export var road_share_min := 0.01
@export var road_share_max := 0.35
@export var built_share_min := 0.01
@export var built_share_max := 0.40
@export var grass_share_min := 0.15
@export var grass_share_max := 0.80
@export var mud_share_min := 0.0
@export var mud_share_max := 0.12
## 裸土（四类都没盖住）占比上限：太高说明掩码基本没生效
@export var bare_share_max := 0.75

# ---------- 2) 掩码 ↔ 几何 对拍 ----------
## 掩码判"路"的格子里，这个半径（米）内能找到路几何的比例下限（精度）
@export var road_precision_min := 0.60
## 有路几何的格子里，掩码也判"路"的比例下限（召回）
@export var road_recall_min := 0.45
@export var built_precision_min := 0.45
@export var built_recall_min := 0.45
## 对拍容差（米）：掩码的距离场带宽是 ROAD_BAND*CELL=8 m，再加抖动
@export var geo_tol := 10.0
## 参与"建筑裙边"对拍的结构件最小水平投影（米）：小道具不算建筑
@export var built_min_footprint := 4.0
## 建筑参照集排除门槛：单块结构件的投影占全图格数超过这个比例，就当地基 /
## 地面片，不进"建筑"参照。真实图里 category=structure + solid 也会命中
## Terrain_* / D1_Ground 这类整幅地面盒，它们的 AABB 铺满全图，会把
## built_recall 压成"掩码建筑占比"本身（合成图实测 recall ≡ share 到小数点
## 后三位），指标就失去意义。地基是烘焙的输入，不是要被掩码还原的对象。
@export var built_ref_share_max := 0.25

# ---------- 3) 散布密度 ----------
## 近景（第一档密度）每 100 m² 的株数 / 块数区间。
## 由 terrain_scatter.gd 的密度常量 × 掩码通过率实算，不是拍脑袋的常数。
@export var grass_density_min := 20.0
@export var grass_density_max := 180.0
@export var stone_density_min := 0.1
@export var stone_density_max := 10.0
## 掩码采样步长（纹素）：1 = 全采，越大越快
@export var scatter_stride := 2


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_terrain_spec"
	return s


func summary() -> Dictionary:
	return {
		"road_share": [road_share_min, road_share_max],
		"built_share": [built_share_min, built_share_max],
		"grass_share": [grass_share_min, grass_share_max],
		"mud_share": [mud_share_min, mud_share_max],
		"bare_share_max": bare_share_max,
		"road_precision_min": road_precision_min,
		"road_recall_min": road_recall_min,
		"built_precision_min": built_precision_min,
		"built_recall_min": built_recall_min,
		"built_ref_share_max": built_ref_share_max,
		"geo_tol": geo_tol,
		"grass_density": [grass_density_min, grass_density_max],
		"stone_density": [stone_density_min, stone_density_max],
		"scatter_stride": scatter_stride,
	}
