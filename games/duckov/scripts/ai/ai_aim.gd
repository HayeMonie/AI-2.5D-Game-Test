extends RefCounted
## AID.2 / A-13 瞄准误差与反应时间（含难度档）。
##
## 散布（度）= 武器当前散布（weapon.get_spread_degrees()：腰射散布 + 连射累积 + 自身移动散布，
##            和玩家开枪是同一个数）× gunScatterMultiplier
##            × (自己在玩家屏幕外 ? scatterMultiIfOffScreen : 1)
##            × (目标在跑 ? scatterMultiIfTargetRunning : 1) × 难度系数
## 每发误差角 ~ 均匀 U(-散布, +散布)（与 weapon._fire() 给弹丸加散布的分布一致）；横向偏差 = tan(误差) × 距离，
## 小于目标半径才算命中（再过一次枪口 → 目标的遮挡射线）。
## 反应：首次看见 / 丢失 ≥ 1 s 后重新看见 → 等 reactionTime × U(0.8, 1.4) × 夜间系数 × 难度系数
## 再开第一枪；原作的 shootDelay 叠在每次开火段的开头。
## 难度系数：easy 1.4 / normal 1.0 / hard 0.7（AiWorld.DIFFICULTY）。

const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")

## 武器散布读不到时的兜底（度）
const BASE_SPREAD := 3.0
## 目标水平速度超过它算"在跑"
const RUN_SPEED := 4.0
const TARGET_RADIUS := 0.4

var cfg: Dictionary = {}
var difficulty := 1.0
## 统计（对拍用）：开了几枪、命中几枪
var shots := 0
var hits := 0


func _init(p_cfg: Dictionary, p_difficulty := 1.0) -> void:
	cfg = p_cfg
	difficulty = p_difficulty


func reaction_delay(night_factor := 1.0) -> float:
	return EnemyDefs.f(cfg, "reactionTime") * randf_range(0.8, 1.4) * night_factor * difficulty


func scatter_deg(weapon_spread_deg: float, offscreen: bool, target_running: bool) -> float:
	var s := (weapon_spread_deg if weapon_spread_deg > 0.0 else BASE_SPREAD) * EnemyDefs.f(cfg, "gunScatterMultiplier")
	if offscreen:
		s *= EnemyDefs.f(cfg, "scatterMultiIfOffScreen")
	if target_running:
		s *= EnemyDefs.f(cfg, "scatterMultiIfTargetRunning")
	return s * difficulty


## 一发的误差角（度）：与 weapon._fire() 一样在 ±散布 里均匀取
func sample_error(scatter: float) -> float:
	return randf_range(-scatter, scatter)


## 结算一发：返回 {hit: bool, miss: 横向偏差米, error_deg}
func resolve(scatter: float, distance: float) -> Dictionary:
	var err := sample_error(scatter)
	var miss := tan(deg_to_rad(err)) * distance
	var hit := absf(miss) < TARGET_RADIUS
	shots += 1
	if hit:
		hits += 1
	return {"hit": hit, "miss": miss, "error_deg": err}


func hit_rate() -> float:
	return float(hits) / float(maxi(shots, 1))


static func is_running(t: Node) -> bool:
	if t == null or not ("velocity" in t):
		return false
	var v: Vector3 = t.get("velocity")
	return Vector2(v.x, v.z).length() > RUN_SPEED
