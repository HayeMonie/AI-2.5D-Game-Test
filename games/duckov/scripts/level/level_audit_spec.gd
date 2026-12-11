extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_audit_spec.gd"
## MAP.0 / M-05 —— 几何审计四条门禁的阈值（资源化）。
##
## 四条：空气墙 0、悬空物 0、门洞可通行、重叠面清理。
## 阈值放进资源，是为了让"新图先过宽松档、稳定后收紧"不需要改代码。

# ---------- 1) 空气墙 ----------
## 允许存在的"有碰撞但看不见"的体数量（隐形代理混进碰撞层就是空气墙）
@export var airwall_max := 0
## 有碰撞的体必须能在渲染层找到 AABB 相交的伙伴，容差（米）
@export var airwall_skin := 0.5

# ---------- 2) 悬空物 ----------
## 底部下方这个距离内（米）探不到支撑就算悬空
@export var float_probe := 3.0
## 贴身那一档探不到时再往下探这么远（米）。探到 = "远支撑"，只报数不判红；
## 探不到 = 底下整个是空的，才是真悬空。
## 只留 3 m 一档的话，站在柱子 / 管道 / 岩壁上的件会被全判成悬空：level34
## 有 247 件底面离支撑 3.0~10.8 m（钢架柱、水管、岩壁），底下其实都踩着东西。
@export var float_deep_probe := 30.0
## 允许存在的悬空物数量
@export var float_max := 0
## 这些类别不参与悬空检查（屋顶 / 天花板本来就没有地面支撑）
@export var float_skip_regex := "(?i)(roof|ceiling|terrain|road|ground)"

# ---------- 3) 门洞可通行 ----------
## 门洞抽查通过率下限（0~1），低于就红
@export var door_pass_min := 0.85
## 一扇门最多抽查多少个"穿门"样本
@export var door_samples := 4
@export var door_limit := 400

# ---------- 4) 重叠面 ----------
## 允许的完全重合三角面数量（去重后重复计数的总和）
@export var overlap_max := 0
## 判定"重合"时顶点量化的格距（米）
@export var overlap_eps := 0.002
## 抽查上限：0 = 全部
@export var overlap_sample_limit := 0

# ---------- 5) 可达性（M-09） ----------
@export var reach_step := 4.0
## 可达场至少要横跨图幅这么多格。小图用固定的 4 m 格会把整段楼梯压进一格，
## 起点落差直接超过 reach_step_height，露台 / 二层被误判成不可达（size 32 的
## 合成图实测：可达 82.3% 判红，实际只是场太粗）。实际格距取
## min(reach_step, 图幅跨度 / reach_min_cells_across)，所以大图与 level10 /
## level34 的既有结果不变（跨度 ≥ 64 m 时 64/16 = 4.0，正好等于上限）。
@export var reach_min_cells_across := 16
## 从出生点 BFS 的覆盖率下限（0~1）。
## 这一条是兜底，不是主判据：屋顶 / 台地这种"能跳下来、爬不上去"的平台，
## 在新高度场里是合法的可站格，却永远走不到，level34 因此稳稳有 10% 的格子
## 落在 339 块抬升平台上（0 块围死）。要求 98% 等于要求"不许有屋顶"。
## 真正判红的是下面两条：围死占比（进去出不来）和最大孤立块（地图被切开）。
@export var reach_coverage_min := 0.85
## 走不到的格子里，"围死"（四周没有比自己更低的邻居，既进不去也出不来）
## 占可走格的比例上限。抬升平台不算 —— 那是有意的高台 / 屋顶。
@export var reach_sealed_ratio_max := 0.02
## 走不到的格子按连通块算，其中"围死"块里最大的那一块占可走格的比例上限（0~1）。
## 只数围死块：抬升平台（屋顶 / 台地）连成片是合法设计，level10 最大的一块
## 就有 1184 格（一整片谷仓屋顶，落差 1.3 m），拿它判红等于不许有连片屋顶。
## "关卡被切成两半"一定是巨大的围死块，这条抓得住。
@export var reach_island_ratio_max := 0.02
## BFS 预算：撞到这个数就截断，覆盖率与孤立块统计都会失真（level10 可走格
## 就有 49208，40000 根本走不完）。给到 400k，覆盖 8 图里最密的一张还有余量。
@export var reach_max_cells := 400000
## 相邻格高差超过这么多（米）视为不连通
@export var reach_step_height := 1.2

# ---------- 6) 尺度一致性（M-15） ----------
## 关卡包围盒水平尺寸至少要是竖直尺寸的这么多倍（判 Y-up）
@export var up_axis_ratio := 2.0
## 关卡包围盒中心离世界原点的允许距离（米），超出就是原点没归零
@export var origin_tolerance := 4000.0
## 竖直尺寸上限（米）：超过基本是把 Unity 的厘米当米用了
@export var max_height := 400.0


func summary() -> Dictionary:
	return {
		"airwall_max": airwall_max, "airwall_skin": airwall_skin,
		"float_probe": float_probe, "float_deep_probe": float_deep_probe,
		"float_max": float_max,
		"door_pass_min": door_pass_min, "door_samples": door_samples,
		"overlap_max": overlap_max, "overlap_eps": overlap_eps,
		"reach_step": reach_step, "reach_coverage_min": reach_coverage_min,
		"reach_min_cells_across": reach_min_cells_across,
		"reach_sealed_ratio_max": reach_sealed_ratio_max,
		"reach_island_ratio_max": reach_island_ratio_max,
		"up_axis_ratio": up_axis_ratio, "max_height": max_height,
	}


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_audit_spec"
	return s
