class_name Sc2Silhouette
extends RefCounted
## A 阶段：把锈潮单位的美术临时换成 SC2 剪影（单色、无贴图的 glTF）。
##
## 存在的理由：`assets/fbx/` 下的正式模型还没定，单位现在挂的是方块占位体。
## 这里给一条"不改业务代码就能整批换皮"的路 —— `RustUnit.attach_model_to()`
## 在没传资源路径时先问这张表，表里有就用剪影，没有才退回 fbx。
##
## 默认关（`enabled = false`）。跑过一轮之后这更像"备选风格"而不是占位：
##   * `assets/fbx/` 里那批（AI 生成的）单位模型是完整的、带贴图的，而且
##     剪影宽 / 命中体直径 ≈ 1.03~1.07，跟策划给的胶囊体是对上的；
##   * 这批 SC2 剪影只有尺寸和贴地对，网格本身还是零件级的
##     （体素连通块 3~164，见 _a_tight2.txt），贴图也还指不上号。
## 要比两套就跑 `scenes/sc2_rust_test.tscn`，场景会把这个开关打开。

const UNIT_DIR := "res://assets/sc2/units/"
## fbx 那批导出时正面朝 +X，所以要补 -90°
const FBX_YAW := -PI * 0.5
## SC2 是 Z-up，导出脚本烘成了 (x, z, -y)；原始模型正面通常朝 m3 的 +Y，
## 也就是 Godot 的 -Z，所以默认补 180°。逐模型的真值还得看渲染再调。
const DEFAULT_SC2_YAW := 180.0

## 单位类型 -> [模型名, 正面补偿角(度)]
## 模型按"体素连通块数"挑的（_a_tight2.py）：块数越少越完整。
##   Husk    人形 1.80 m  -> Marine_M2   （连通块 6）
##   Gnawer  爬行者 1.80 m -> Zergling_Z1（连通块 9）
##   Butcher 大型 2.30 m  -> Hydralisk_H3（连通块 3）
##   Swarm   小型 0.35 m  -> Zergling_Z2
const MAP := {
	"Husk": ["Marine_M2", 180.0],
	"Gnawer": ["Zergling_Z1", 180.0],
	"Butcher": ["Hydralisk_H3", 180.0],
	"Swarm": ["Zergling_Z2", 180.0],
}

## 关掉就退回 fbx / 占位方块
static var enabled := false
## 场景里现场试角度用：非 NAN 时覆盖表里的补偿角
static var yaw_override := NAN


## 单位类型对应的剪影条目；没配或开关关着时返回空数组。
static func entry_for(unit_name: String) -> Array:
	if not enabled:
		return []
	var e := MAP.get(unit_name, []) as Array
	return e if e.size() >= 1 else []


## 这条资源路径该补的偏航角（弧度）。SC2 剪影按模型查表，fbx 一律 -90°。
static func yaw_for(res_path: String, unit_name: String) -> float:
	if not is_nan(yaw_override):
		return deg_to_rad(yaw_override)
	if res_path.begins_with(UNIT_DIR):
		var e := MAP.get(unit_name, []) as Array
		if e.size() >= 2:
			return deg_to_rad(float(e[1]))
		return deg_to_rad(DEFAULT_SC2_YAW)
	return FBX_YAW
