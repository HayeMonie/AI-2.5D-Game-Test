extends SceneTree
## V-02：两套数值源的漂移守卫。
##
## 载具部件那七个键（V-01）是从锈潮 `rust.tres` 的 `vehicle` 分组**复制**到
## `vehicle_parts.tres` 的。承认解耦就得付这笔账：两边各自能改，改一边另一边
## 不知道，行为就悄悄分叉了 —— 而"悄悄"是最贵的那种 bug。
##
## 这个脚本把两边的**当前生效值**（代码基线 + 表覆盖之后的最终值）拉出来
## 逐键对拍，分两类报：
##   1. DRIFT  两边生效值不一致 → FAIL（已经跑偏了，载具读的和锈潮以为的不一样）
##   2. DUP    同一个键两边都显式写死 → 只报不 FAIL（值一样，但真源不明，
##             以后改哪边都说不清；清掉一边即可）
##
## 覆盖键：`VehicleParts.MIGRATED_KEYS`（V-11 之后新增的载具自有键在锈潮那边
## 不存在，不需要对拍，也就不在这个清单里）。
##
## 用法:
##   godot --headless --path <proj> --script res://games/duckov/tools/tuning_drift_check.gd
##
## 退出码 0 = 全过；1 = 有漂移。进 CI 挂 E-11。
##
## 用 preload 而不是全局类名：headless `--script` 启动时全局类缓存还没刷到，
## 依赖 class_name 会在 CI 里随机炸（tuning_editor.gd 头部同一个坑）。

const _RustDefs := preload("res://games/duckov/scripts/ai/rust/rust_defs.gd")
const _RustTuning := preload("res://games/duckov/scripts/ai/rust/rust_tuning.gd")
const _VehicleParts := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const _VehicleDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

const _RUST_GROUP := "vehicle"

var _fails := 0
var _warns := 0


func _initialize() -> void:
	_RustDefs.boot()
	var rust_t := _RustTuning.table()
	var vp_t := _VehicleParts.table()
	var tiers: Array[String] = _VehicleDefs.ORDER

	print("[drift] 两套数值源对拍：rust.tres[%s] <-> %s.tres，档位 %d 个"
		% [_RUST_GROUP, _VehicleParts.TABLE, tiers.size()])

	_check_duplicates(rust_t, vp_t, tiers)
	_check_drift(tiers)

	print("[drift] 失败=%d 提醒=%d" % [_fails, _warns])
	quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 1. 漂移

func _check_drift(tiers: Array[String]) -> void:
	for key in _VehicleParts.MIGRATED_KEYS:
		var k := str(key)
		var part: String = k.substr(0, k.length() - 3) if k.ends_with("_hp") else ""
		var rust_v := _rust_value(k, part)
		var bad := 0
		for t in tiers:
			var tier := str(t)
			var vp_v := _vp_value(k, part, tier)
			if not is_equal_approx(rust_v, vp_v):
				bad += 1
				_fail("漂移 %s [%s]：锈潮 %.4f ≠ 载具 %.4f" % [k, tier, rust_v, vp_v])
		if bad == 0:
			print("  %-20s 一致  %.4f" % [k, rust_v])


func _rust_value(field: String, part: String) -> float:
	if part != "":
		return _RustDefs.part_hp(part)
	return _RustDefs.num(_RUST_GROUP, field, 1.0)


func _vp_value(field: String, part: String, tier: String) -> float:
	if part != "":
		return _VehicleParts.part_hp(tier, part)
	return _VehicleParts.num(field, tier)


# ---------------------------------------------------------------- 2. 重复定义

func _check_duplicates(rust_t, vp_t, tiers: Array[String]) -> void:
	var rust_over := rust_t.by_key.get(_RUST_GROUP, {}) as Dictionary
	for key in _VehicleParts.MIGRATED_KEYS:
		var k := str(key)
		if not rust_over.has(k):
			continue
		var part: String = k.substr(0, k.length() - 3) if k.ends_with("_hp") else ""
		for t in tiers:
			if _vp_explicit(vp_t, str(t), part, k):
				_warn("重复定义 %s [%s]：两边都显式写死，真源不明" % [k, str(t)])
				break


## 载具表里有没有显式写这个字段（defaults / by_key[部件] / by_id[档位] 三处任一）。
## 只看显式：靠代码基线兜底的不算"定义"。
func _vp_explicit(vp_t, tier: String, part: String, field: String) -> bool:
	if (vp_t.defaults as Dictionary).has(field):
		return true
	if part != "" and ((vp_t.by_key.get(part, {}) as Dictionary)).has(field):
		return true
	if (vp_t.by_id.get(tier, {}) as Dictionary).has(field):
		return true
	return false


# ---------------------------------------------------------------- 输出

func _fail(msg: String) -> void:
	_fails += 1
	print("  [FAIL] " + msg)


func _warn(msg: String) -> void:
	_warns += 1
	print("  [WARN] " + msg)
