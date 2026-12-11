class_name VehicleLogistics
extends RefCounted
## 载具后勤层（V-05 分层）：油量 / 油耗 / 后备箱 / 挂点弹药 / 行驶噪音与冒烟。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。`fuel` / `_trunk` /
## `_hp_ammo` 这些状态仍然挂在车身上（外部 UI 直接读 `v.fuel`），
## 这里只放"怎么耗、怎么补、怎么响"。
##
## 资源（B1）：油量 + 耐久双模型，只按行驶里程消耗；油尽熄火。
## 车体弹仓是**车**的资源，不是射手的：补给按"还能装多少"夹，不溢出。

# 同 `vehicle.gd`：用 preload 引同层模块，不依赖 `.godot` 的全局类缓存
const VehicleCrew := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")
const VehicleDamage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehicleDrive := preload("res://games/duckov/scripts/vehicle/vehicle_drive.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")


# ---------------------------------------------------------------- 后备箱

## 档位的后备箱总格数（含 V-31 划出去的专属弹槽；V-49 基线对拍的就是这个数）
static func trunk_slots(v) -> int:
	return int(v.def.get("trunk", 0))


## 后备箱列数：格子数不变，只修几何。
## BUG.55R ｜ 运输直升机 loot_slots=4 时，旧写法 `Inventory.new(4, 4)` 得到
## **1 行 × 4 列**，`rows() = ceil(4/4) = 1`。能量核心是 2×2，
## `find_spot_for()` 要求 `p.y + 2 <= rows()`，于是 4 个空格全空却永远放不下，
## 玩家点「放入能量核心」只看到「核心装车失败」。小容量档位改用 2 列 →
## 2 行 × 2 列，恰好容得下 2×2；>4 格的档位原本 rows() 就 >= 2，保持 4 列。
static func trunk_columns(loot_slots: int) -> int:
	return 2 if loot_slots <= 4 else 4


## `_ready()` 里按档位建后备箱；没有后备箱的档位（摩托）保持 null。
## V-31：总格里划出 `ammo_slots` 给专属弹槽（`VehicleCargo`），战利品格 = 其余。
static func init_trunk(v) -> void:
	if trunk_slots(v) <= 0:
		return
	var n := maxi(VehicleCargo.loot_slots(v), 1)
	v._trunk = Inventory.new(n, trunk_columns(n))
	v._trunk.display_name = "%s后备箱" % v.def_name()
	VehicleCargo.init_bay(v)


static func trunk(v) -> Inventory:
	return v._trunk


static func has_trunk(v) -> bool:
	return v._trunk != null


# ---------------------------------------------------------------- 油 / 耐久补给

static func refuel(v, amount: float) -> float:
	var mx := float(v.def.get("fuel_max", 1000.0))
	var before: float = v.fuel
	v.fuel = minf(v.fuel + amount, mx)
	return v.fuel - before


## 行驶的资源代价：只按行驶里程消耗（油 + 行驶磨损）。油尽 / 磨穿都在这收口。
## V-16：油箱 warn（慢漏）行驶油耗 ×1.3；dead 的持续漏油在 `VehicleDamage.tick()`。
## V-33：载重 ×(1 + 0.4·load)；V-34：高辛烷 ×1.25（空载 + 普通燃油都是 ×1.0）。
static func burn(v, delta: float) -> void:
	if v.destroyed or absf(v._speed) < 0.2:
		return
	var ratio := clampf(absf(v._speed) / maxf(VehicleDrive.max_speed(v), 0.001), 0.0, 1.0)
	var burn_mul := 1.0
	if v.parts.has("fuel_tank") and VehicleDamage.symptom_level(v, "fuel_tank") == 1:
		burn_mul = VehiclePartsX.num("fuel_warn_burn", v.def_id)
	burn_mul *= VehicleCargo.burn_mult(v) * VehicleFuel.burn_mult(v)
	v.fuel = maxf(v.fuel - float(v.def.get("fuel_burn", 1.2)) * burn_mul * delta
		* (0.35 + 0.65 * ratio), 0.0)
	var wear := float(v.def.get("wear", 0.3)) * delta * ratio
	v.hp = maxf(v.hp - wear, 0.0)
	if v.hp <= 0.0:
		VehicleDamage.destroy(v)


# ---------------------------------------------------------------- 车载挂点（弹药侧）

static func has_hardpoint(v) -> bool:
	return v._build != null


static func hardpoint_mag_size(v) -> int:
	return int((v.def.get("hardpoint", {}) as Dictionary).get("mag", 0))


static func hardpoint_ammo(v) -> int:
	return v._hp_ammo


static func hardpoint_name(v) -> String:
	return "车载 %s" % v._build.data.display_name if v._build != null and v._build.data != null else ""


static func is_gripped(v) -> bool:
	return v._gripped


static func set_gripped(v, on: bool) -> void:
	if on and not has_hardpoint(v):
		return
	v._gripped = on


## 弹药箱补给：弹仓是车的资源，补给量按"还能装多少"夹，不会溢出。
## V-31 起这是"往弹仓直接塞 N 发"的底层夹子：弹槽续弹（`VehicleCargo.feed_hardpoint`）
## 和没有弹槽的兜底补给都走它；G 键补给先把弹药箱放进专属弹槽，再由弹槽续进弹仓。
static func reload_hardpoint(v, rounds: int) -> int:
	if not has_hardpoint(v):
		return 0
	var mx := hardpoint_mag_size(v)
	var before: int = v._hp_ammo
	v._hp_ammo = mini(v._hp_ammo + rounds, mx)
	return v._hp_ammo - before


# ---------------------------------------------------------------- 噪音 / 冒烟

## 开车引怪的接线点（文档 §2.2 / §5.2）：
## 行驶 = 震动 12 / 热源 10 / 半径 90 m，是屠夫的主要诱因；
## 停车不熄火（怠速）热源仍有 8，照样会被找到。
## 写进 NoiseBus 的是一个会衰减的 POI，不是仇恨：车开走了，那个坐标就过期了。
static func emit_noise(v, delta: float) -> void:
	if v.destroyed:
		return
	var src := str(v.get_instance_id())
	if absf(v._speed) > 0.2:
		v._noise_timer -= delta
		if v._noise_timer <= 0.0:
			v._noise_timer = clampf(float(v.def.get("noise_interval", 3.0)), 0.8, 2.0)
			NoiseBus.emit("vehicle_move", v.global_position, src)
			v.noise_emitted.emit(v.global_position, noise_radius(v, "vehicle_move"))
		return
	if VehicleCrew.rider_count(v) > 0:
		v._noise_timer -= delta
		if v._noise_timer <= 0.0:
			v._noise_timer = 1.5
			NoiseBus.emit("vehicle_idle", v.global_position, src)
			v.noise_emitted.emit(v.global_position, noise_radius(v, "vehicle_idle"))
		return
	v._noise_timer = 0.0


static func noise_radius(v, behavior: String) -> float:
	return float(RustDefs.noise_of(behavior).get("radius", 0.0))


## 残血冒烟
static func effects(v, delta: float) -> void:
	if v.destroyed:
		return
	if v.hp < float(v.def.get("hp_max", 100.0)) * 0.3:
		v._smoke_timer -= delta
		if v._smoke_timer <= 0.0:
			v._smoke_timer = 0.7
			CombatFX.flame_puff(v.global_position + Vector3(0.0, float(v.def.get("height", 1.3)), 0.0),
				Color(0.32, 0.32, 0.34))
