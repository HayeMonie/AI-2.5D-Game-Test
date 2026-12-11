extends RefCounted
## 载具油料层（乙线 V-34 / V-35）：油料类型、类型乘区、按类型加油、抽油（siphon）。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。状态挂在车身上：
##   `fuel`       油量（原有）
##   `fuel_type`  油箱里是什么油（REGULAR / OCTANE）。油箱见底后它只是"上一次的油"，
##                不再限制能加什么。
##
## V-34：高辛烷 = 极速 ×1.08、加速 ×1.15、油耗 ×1.25（表驱动 octane_*）。
##       普通燃油三个乘区严格 = 1.0（V-49：六档健康车数值逐字不变）。
## V-35：油桶注入保留 2s 读条（`VehicleManager` 的 G 补给）。**不同油不能混加**：
##       油箱里还有油时只收同类油桶；要换油先抽干（`siphon()`，读条 siphon_time），
##       防止"兑一桶高辛烷就白嫖整箱加成"。

const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
## BUG.51：四档系数 / 固定步长 / 模式文案的唯一数值源（V-06 表驱动同一份 DEFS 层）。
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

const REGULAR := "regular"
const OCTANE := "octane"
const TYPES: Array[String] = [REGULAR, OCTANE]
const NAMES := {REGULAR: "普通燃油", OCTANE: "高辛烷"}
## 低于这个量就算"油箱见底"，可以换别的油
const EMPTY_EPS := 0.001


static func type_of(v) -> String:
	return str(v.fuel_type)


static func type_name(t: String) -> String:
	return str(NAMES.get(t, t))


static func is_empty(v) -> bool:
	return float(v.fuel) <= EMPTY_EPS


# ---------------------------------------------------------------- 乘区（驾驶层 / 后勤层消费）

static func speed_mult(v) -> float:
	return VehiclePartsX.num("octane_speed", v.def_id) if str(v.fuel_type) == OCTANE else 1.0


static func accel_mult(v) -> float:
	return VehiclePartsX.num("octane_accel", v.def_id) if str(v.fuel_type) == OCTANE else 1.0


static func burn_mult(v) -> float:
	return VehiclePartsX.num("octane_burn", v.def_id) if str(v.fuel_type) == OCTANE else 1.0


# ---------------------------------------------------------------- 加油 / 抽油

## 这桶油现在能不能往里加：油箱见底什么都收，否则只收同类
static func can_accept(v, t: String) -> bool:
	if not TYPES.has(t):
		return false
	return is_empty(v) or t == str(v.fuel_type)


## 按类型加油，返回实际加进去的量。类型不对（油箱里还有别的油）返回 0、什么都不动。
static func refuel_with(v, amount: float, t: String) -> float:
	if not can_accept(v, t):
		return 0.0
	if is_empty(v):
		v.fuel_type = t
	var mx := float(v.def.get("fuel_max", 1000.0))
	var before := float(v.fuel)
	v.fuel = minf(before + maxf(amount, 0.0), mx)
	return float(v.fuel) - before


## 抽干油箱，返回抽出来的量（类型不变，留作"上一次的油"；之后什么油都能加）
static func siphon(v) -> float:
	var got := maxf(float(v.fuel), 0.0)
	v.fuel = 0.0
	return got


# ---------------------------------------------------------------- 油桶 <-> 油料类型

## 油桶物品 id → 油料类型；不是油桶返回空串
static func item_type(item_id: String) -> String:
	if item_id == VehicleItems.ID_JERRYCAN:
		return REGULAR
	if item_id == VehicleItems.ID_JERRYCAN_OCTANE:
		return OCTANE
	return ""


## 油料类型 → 油桶物品 id
static func can_id(t: String) -> String:
	return VehicleItems.ID_JERRYCAN_OCTANE if t == OCTANE else VehicleItems.ID_JERRYCAN


## G 补给挑哪种油桶：油箱有油 → 只挑同类；见底 → 同类优先，没有就挑别的。
## 返回油桶 id，挑不到返回空串。
static func pick_can(v, pack: Inventory) -> String:
	if pack == null:
		return ""
	var same := can_id(str(v.fuel_type))
	if pack.count_of_id(same) > 0:
		return same
	if not is_empty(v):
		return ""
	for t in TYPES:
		if pack.count_of_id(can_id(t)) > 0:
			return can_id(t)
	return ""


## 要不要先抽油：油箱有油、背包里没有同类油桶、却有别的油桶 → 想换油
static func wants_siphon(v, pack: Inventory) -> bool:
	return switch_can(v, pack) != ""


## 想换成哪桶油：油箱有油、背包没有同类、却有别的油桶 → 返回那桶的 id；否则空串。
## G 补给据此"先抽干、再换注"一气呵成（`VehicleManager`）。
static func switch_can(v, pack: Inventory) -> String:
	if pack == null or is_empty(v):
		return ""
	if pack.count_of_id(can_id(str(v.fuel_type))) > 0:
		return ""
	for t in TYPES:
		if t != str(v.fuel_type) and pack.count_of_id(can_id(t)) > 0:
			return can_id(t)
	return ""


# ---------------------------------------------------------------- BUG.51 权威油耗结算
#
# 旧链路的断点：油耗只在权威侧 `_consume()` 里按帧扣，悬停 / 爬升 / 怠速三档
# 被 `absf(_speed) < 0.2` 早退完全不结算；且权威油量从不随常规位姿包下发，
# 客户端镜像停在 spawn / 首份快照的满值 —— 玩家看到「油量不消耗 + HUD 不刷新」。
# 现在四档系数集中在 `VehicleDefs.FUEL_BURN_MODES`，权威侧按固定步长结算，
# 客户端只由 `Vehicle.net_apply_fuel()` 吃位姿包里的权威值（C4）。


## 当前处于哪一档。纯读，不改状态；UI 与结算共用这一份判定，不会各算一套。
static func burn_mode(v) -> String:
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")) \
			or float(v.get("fuel")) <= 0.0:
		return "none"
	var spd := absf(float(v.get("_speed")))
	if spd >= VehicleDefsX.FUEL_DRIVE_MIN_SPEED:
		return "drive"
	# 飞行器：只有离地（非 grounded / touchdown）才算悬停 / 爬升。
	if v.has_method("is_aircraft") and bool(v.call("is_aircraft")):
		var phase := "grounded"
		if v.has_method("flight_phase"):
			phase = str(v.call("flight_phase"))
		if phase != "" and phase != "grounded" and phase != "touchdown":
			var vario := 0.0
			if v.has_method("climb_rate"):
				vario = float(v.call("climb_rate"))
			if vario > VehicleDefsX.FUEL_CLIMB_VARIO:
				return "climb"
			return "hover"
	return "idle"


## 每秒油耗。速度比例只在 drive 档生效（与旧公式 0.35+0.65·ratio 一致），
## 天气 / 载重 / 油料类型 / 后勤乘区由 `Vehicle.fuel_burn_factors()` 一处给出。
static func burn_rate(v, mode: String) -> float:
	var mult := float(VehicleDefsX.FUEL_BURN_MODES.get(mode, 0.0))
	if mult <= 0.0:
		return 0.0
	var f: Dictionary = {}
	if v.has_method("fuel_burn_factors"):
		f = v.call("fuel_burn_factors") as Dictionary
	var def_d: Dictionary = v.get("def") as Dictionary
	var base := 1.2
	if def_d != null:
		base = float(def_d.get("fuel_burn", 1.2))
	var speed_factor := 1.0
	if mode == "drive":
		var mx := 1.0
		if v.has_method("max_speed"):
			mx = float(v.call("max_speed"))
		var ratio := clampf(absf(float(v.get("_speed"))) / maxf(mx, 0.001), 0.0, 1.0)
		speed_factor = 0.35 + 0.65 * ratio
	return base * mult * speed_factor \
		* float(f.get("weather", 1.0)) * float(f.get("cargo", 1.0)) \
		* float(f.get("octane", 1.0)) * float(f.get("logi", 1.0))


## 权威侧固定步长结算，返回本次实际扣掉的量。喂进来的 delta 先累加到
## `_fuel_accum`，每满 FUEL_STEP 才结算一次 —— 帧率再高也不会把小 delta 丢掉。
static func settle(v, delta: float) -> float:
	var mode := burn_mode(v)
	v._fuel_mode = mode
	if float(VehicleDefsX.FUEL_BURN_MODES.get(mode, 0.0)) <= 0.0:
		v._fuel_accum = 0.0
		return 0.0
	var acc := float(v._fuel_accum) + maxf(delta, 0.0)
	var used := 0.0
	var guard := 0
	while acc + 0.000001 >= VehicleDefsX.FUEL_STEP and guard < 64:
		acc -= VehicleDefsX.FUEL_STEP
		used += burn_rate(v, mode) * VehicleDefsX.FUEL_STEP
		guard += 1
	v._fuel_accum = acc
	if used <= 0.0:
		return 0.0
	var before := float(v.fuel)
	v.fuel = maxf(before - used, 0.0)
	return before - float(v.fuel)


## HUD 口径标注：面板把当前档位写在油量行后面，玩家能看懂「怠速不耗油」。
static func mode_label(mode: String) -> String:
	return str(VehicleDefsX.FUEL_MODE_LABELS.get(mode, mode))


## BUG.51 ｜ 客户端是否接受这份权威油量。序号必须严格递增；`seq <= 0` 是
## 旧包 / 工具场景的直通口径。加油会带更大的序号，所以油量升高不会被拒。
static func accept_fuel_seq(last: int, incoming: int) -> bool:
	return incoming <= 0 or incoming > last
