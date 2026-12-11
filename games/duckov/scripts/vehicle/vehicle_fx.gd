class_name VehicleFX
extends RefCounted
## 载具损伤表现层（V-43 ｜ 行 41：冒烟 / 起火 / 漏油 / 抖动 / 玻璃）。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。症状数值在 `VehicleDamage`，
## 表现只负责"看得见"：读症状档位，驱动车身抖动 / 漏油烟 / 玻璃碎裂。
## 起火（点燃倒计时的火焰）在 `VehicleDamage.tick()` 里，这里不重复。
## 声音分层是 V-45（AUD 总线）的事 —— 本层不新增 Sfx 调用，只发既有信号。

const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")

const JITTER_INTERVAL := 0.12
## 抖动幅度（米）：引擎 warn 轻抖 / dead 重抖 / 爆胎行驶中最猛
const JITTER_ENGINE_WARN := 0.015
const JITTER_ENGINE_DEAD := 0.035
const JITTER_WHEEL := 0.05
const OIL_WARN_INTERVAL := 1.6
const OIL_DEAD_INTERVAL := 0.7


## 每帧表现（`vehicle.gd` 的 `_physics_process` 权威侧调用，紧挨 `VehicleLogistics.effects`）
static func effects(v, delta: float) -> void:
	if v == null or v.destroyed or v._body == null:
		return
	var jitter := _jitter_amount(v)
	if jitter > 0.0:
		v._fx_timer -= delta
		if v._fx_timer <= 0.0:
			v._fx_timer = JITTER_INTERVAL
			v._body.position = Vector3(
				randf_range(-jitter, jitter), randf_range(-jitter, jitter) * 0.5,
				randf_range(-jitter, jitter))
	elif v._body.position != Vector3.ZERO:
		v._body.position = Vector3.ZERO  # 症状消失：车身归位，健康车一毫米不抖
	_oil_drip(v, delta)
	_crack_glass(v)


## 抖动幅度：引擎症状 + 爆胎行驶抖动叠加（健康车 = 0）
static func _jitter_amount(v) -> float:
	var amt := 0.0
	if v.parts.has("engine"):
		var lvl: int = VehicleDamageX.symptom_level(v, "engine")
		if lvl == 1:
			amt += JITTER_ENGINE_WARN
		elif lvl == 2:
			amt += JITTER_ENGINE_DEAD
	if v.parts.has("wheel_fl"):
		for w in VehiclePartsX.WHEELS:
			if VehicleDamageX.symptom_level(v, str(w)) > 0 and absf(float(v._speed)) > 1.0:
				amt += JITTER_WHEEL
				break
	elif v.parts.has("tire") and VehicleDamageX.symptom_level(v, "tire") > 0 \
			and absf(float(v._speed)) > 1.0:
		amt += JITTER_WHEEL
	return amt


## 漏油痕迹：油箱 warn 慢漏（稀）/ dead 快漏（密），车底冒深色油烟
static func _oil_drip(v, delta: float) -> void:
	if not v.parts.has("fuel_tank") or float(v.fuel) <= 0.0:
		return
	var lvl: int = VehicleDamageX.symptom_level(v, "fuel_tank")
	if lvl == 0:
		v._oil_timer = 0.0
		return
	v._oil_timer -= delta
	if v._oil_timer <= 0.0:
		v._oil_timer = OIL_WARN_INTERVAL if lvl == 1 else OIL_DEAD_INTERVAL
		CombatFX.flame_puff(
			v.global_position + Vector3(randf_range(-0.4, 0.4), 0.1, randf_range(-0.6, 0.6)),
			Color(0.16, 0.14, 0.12))


## 玻璃碎裂：车身任意主部件进 warn 档的那一刻，座舱玻璃换成裂纹色（一次性）
static func _crack_glass(v) -> void:
	if v._glass_cracked or v._glass == null:
		return
	for key in ["hull", "armor", "engine"]:
		if v.parts.has(key) and VehicleDamageX.symptom_level(v, str(key)) >= 1:
			v._glass_cracked = true
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.30, 0.34, 0.38, 0.9)
			m.roughness = 0.4
			(v._glass as MeshInstance3D).material_override = m
			return
