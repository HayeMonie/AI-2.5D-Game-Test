extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_spawn_spec.gd"
## MAP.0 / M-01 —— 出生点探测参数（资源化）。
##
## 烘焙工具在没有地形高度场的情况下，靠射线在关卡里"试站"来挑出生点。
## 这些阈值决定"什么地方算能站人"，换地图（室内图 / 山地）时是要调的，
## 所以跟着 LevelConfig 走，不再写死在 bake_level.gd 里。

## 采样候选点数量
@export var candidates := 400
## 候选点四邻的探测距离（米）：四个方向都得站得住才算平地
@export var neighbor := 1.2
## 四邻与自己脚下地面的高差上限
@export var max_slope := 0.6
## 头顶净空低于这个高度（米）就不要（别把出生点放到屋檐下）
@export var clearance := 2.2
## 探测射线的最高起点（相对候选点）
@export var ray_up := 1.5
## 探测射线的向下长度
@export var ray_down := 4.0


func summary() -> Dictionary:
	return {
		"candidates": candidates, "neighbor": neighbor, "max_slope": max_slope,
		"clearance": clearance, "ray_up": ray_up, "ray_down": ray_down,
	}


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_spawn_spec"
	return s
