extends RefCounted
## 地表散布的纯规则（无节点、无 autoload 依赖）。
##
## `terrain_scatter.gd` 的运行时撒点与 `tools/terrain_mask_audit.gd` 的门禁
## 都从这里取同一组常量 / 过滤函数，避免两边各写一份数字。
## 这个文件刻意不引用 Player / NetSession / RustWire，`--script` 模式可直接加载。

## 每平米株数，按离玩家的远近分三档：近处密、远处稀
const GRASS_DENSITY := [2.0, 1.0, 0.35]
const STONE_DENSITY := [0.05, 0.03, 0.015]
## 掩码权重门槛：路面 / 夯实土 / 泥上不长草
const GRASS_MIN_W := 0.24
const ROAD_BLOCK := 0.30
const BUILT_BLOCK := 0.45
const MUD_BLOCK := 0.45
## 碎石挑秃地长：草权重超过这个值时，只有 STONE_KEEP 那一小部分概率留下
const STONE_GRASS_BLOCK := 0.55
const STONE_KEEP := 0.25


## 路面 / 夯实土 / 泥上一律不长东西（草、石、导线草共用）
static func pass_common(w: Color) -> bool:
	return not (w.r > ROAD_BLOCK or w.g > BUILT_BLOCK or w.a > MUD_BLOCK)


## 草：还得有足够的草权重，光秃秃的裸土不长
static func pass_grass(w: Color) -> bool:
	return pass_common(w) and w.b >= GRASS_MIN_W


## 碎石：草密的地方 75% 的概率被挤掉，剩下的 25% 仍然可以长
static func pass_stone(w: Color, r: float) -> bool:
	return pass_common(w) and not (w.b > STONE_GRASS_BLOCK and r > STONE_KEEP)
