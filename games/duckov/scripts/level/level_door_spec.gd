extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_door_spec.gd"
## MAP.0 / M-08 —— 门洞开凿与门片处理规范（资源化）。
##
## 这关的墙体本身没有门洞，门只是贴上去的装饰件。所以烘焙时要按每扇门生成
## 一个 prism，把落在 prism 里的三角从墙体上剔掉。下面这些数全是实测调出来的
## （原注释在 bake_level.gd 顶部，这里原样搬过来），新图想改就改资源，不改代码。

# ---------- 门扇筛选 ----------
## 门扇宽度上下限：实测有 0.42 m 的窄门（拖车房）和 4.3 m 的双开门，
## 卡太紧会把真门整扇漏掉 —— 漏掉的门就是"看得见出口却出不去"。
## 上限 7 m：关卡里有 4.67 m 的石门和 6 m 的 Accelerate_Door1。
@export var door_min_w := 0.4
@export var door_max_w := 7.0
@export var door_min_h := 1.2
## 石门 / 破门 6.5~7 m 高
@export var door_max_h := 8.0
## 门扇厚度上限。转过 45° 后世界 AABB 会被撑成 √2 倍，双层门框有 2.38
@export var door_max_t := 2.6

# ---------- 开凿盒 ----------
@export var carve_min_w := 1.4
@export var carve_w_pad := 0.35
@export var carve_h := 2.5
## prism 底比门坎高一点，免得把门槛处的地板一起切掉
@export var carve_bottom := 0.1
## 洞底再往下挖这么多：门扇 AABB 常常比真地面高一截，只挖到门扇底会留一道齐膝墙
@export var carve_under := 1.0
## 沿法线向外多切这么多（单侧），保证切穿双层墙 / 偏移的门框
@export var carve_pad := 1.6
## 顶面不高于门口落脚面这么多就当地板留着
@export var carve_keep_floor := 0.25
## 门洞两侧落脚面高差上限（米），超过就判定"通向虚空"，不开
@export var max_door_step := 3.0
@export var prism_cell := 8.0
## 开凿尺寸上限：加油站 21 m 宽的车行开口也按上限截成两米多的洞
@export var carve_w_max := 3.2
@export var carve_h_max := 4.0
@export var carve_t_max := 8.0
## 开凿前把大三角递归细分到这个尺度以下
@export var carve_max_edge := 0.5
@export var carve_max_depth := 6

# ---------- 铰链还原门框 ----------
@export var hinge_pad := 0.1
## 单扇门洞至少这么宽：玩家胶囊直径 0.8 m，留点余量
@export var hinge_min_w := 1.15
## 局部原点离门扇最近一端的距离小于这个比例，才认定原点在铰链上
@export var hinge_end_ratio := 0.25

# ---------- 渲染层开洞 ----------
## 碰撞开了洞、渲染没开，就是"撞在看不见的墙上"；反过来就是"看得见的墙走过去"
@export var render_carve_regex := "(?i)wall|build|house|roof"
## 地面类一律不碰：在门口的地上开个洞，画面上就是一块黑洞
@export var render_carve_skip_regex := "(?i)terrain|road|ground|floor|plat|bridge|stair|step"
@export var render_carve_h_pad := 0.12
@export var render_carve_pad := 0.6
@export var render_carve_max_edge := 0.2
@export var render_carve_max_depth := 8

# ---------- 门洞盒子向附近墙体问路 ----------
@export var axis_probe_r := 2.6
@export var vface_max_tilt := 0.55
@export var hole_band_lo := 0.15
@export var hole_band_h := 0.75
@export var hole_min_w := 0.55
@export var hole_max_w := 6.0
@export var hole_near := 1.1
@export var axis_through := 1.2
@export var hole_step := 0.2
## 单个实例的解包上限：地形那种几十万面的怪物直接跳过
@export var probe_max_tris := 200000


## 门洞开口至少要这么宽这么高才算"人能过"（审计用）
func min_passage() -> Vector2:
	return Vector2(carve_min_w, carve_h)


func summary() -> Dictionary:
	return {
		"door_min_w": door_min_w, "door_max_w": door_max_w,
		"door_min_h": door_min_h, "door_max_h": door_max_h, "door_max_t": door_max_t,
		"carve_min_w": carve_min_w, "carve_h": carve_h, "carve_pad": carve_pad,
		"carve_under": carve_under, "max_door_step": max_door_step,
		"render_carve_regex": render_carve_regex,
		"render_carve_skip_regex": render_carve_skip_regex,
	}


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_door_spec"
	return s
