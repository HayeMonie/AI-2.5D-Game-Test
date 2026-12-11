extends Node3D
## BUG.44 ~ BUG.46：雨点体积参数与目标值回归。
## 2026-11-07 追加：在 BUG.44 基础上，宽度与长度都缩到 1/4。
##
## 验收口径：宽度 / 长度 = BUG.44 基线的 25%；同时仍 ≤ 原始值 60% / 75%；
## amount / alpha 不变；
## rainy / storm_i / storm_ii 仍可区分，storm 相对 rainy 不超过 1.5 倍；
## `data/tuning/weather.tres` 的 rain_fx 真能覆盖 QuadMesh。
##
## 用法：godot --headless --path <proj> res://games/duckov/tools/rain_fx_test.tscn

const RAIN := "res://games/duckov/art/weather/particles/wx_rain.tscn"
## 改版前的实际尺寸（0.22 × TIER.scale / TIER.length）
const OLD := {
	"rainy": {"width": 0.132, "length": 1.6, "amount": 1200.0, "alpha": 0.50},
	"storm_i": {"width": 0.165, "length": 1.9, "amount": 3000.0, "alpha": 0.62},
	"storm_ii": {"width": 0.198, "length": 2.2, "amount": 5200.0, "alpha": 0.75},
}
## BUG.44 落地后的尺寸；本轮目标是它的 1/4。
const CURRENT := {
	"rainy": {"width": 0.0792, "length": 1.20},
	"storm_i": {"width": 0.0990, "length": 1.425},
	"storm_ii": {"width": 0.1188, "length": 1.65},
}

var _rain: GPUParticles3D = null
var _checks := 0
var _fails := 0


func _ready() -> void:
	_rain = (load(RAIN) as PackedScene).instantiate() as GPUParticles3D
	add_child(_rain)
	await get_tree().process_frame
	for key in OLD:
		_test_tier(key)
	_test_ratios()
	_test_table_override()
	print("[rain-fx-test] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _test_tier(key: String) -> void:
	var old: Dictionary = OLD[key]
	_rain.call("apply_weather", key)
	var got: Vector2 = _rain.call("streak_size")
	var amount := int(_rain.get("amount"))
	var alpha := float((_rain.get("_mat") as ShaderMaterial).get_shader_parameter("u_alpha"))
	_check("%s 宽度 ≤ 旧值 60%%" % key,
		got.x <= float(old["width"]) * 0.60 + 0.000001,
		"%.4f ≤ %.4f" % [got.x, float(old["width"]) * 0.60])
	_check("%s 长度 ≤ 旧值 75%%" % key,
		got.y <= float(old["length"]) * 0.75 + 0.000001,
		"%.4f ≤ %.4f" % [got.y, float(old["length"]) * 0.75])
	var cur: Dictionary = CURRENT[key]
	_check("%s 宽度 = 当前 1/4" % key,
		is_equal_approx(got.x, float(cur["width"]) * 0.25),
		"%.5f = %.5f" % [got.x, float(cur["width"]) * 0.25])
	_check("%s 长度 = 当前 1/4" % key,
		is_equal_approx(got.y, float(cur["length"]) * 0.25),
		"%.5f = %.5f" % [got.y, float(cur["length"]) * 0.25])
	_check("%s 数量不变" % key, amount == int(float(old["amount"])), "%d" % amount)
	_check("%s alpha 不变" % key, is_equal_approx(alpha, float(old["alpha"])), "%.3f" % alpha)


func _test_ratios() -> void:
	_rain.call("apply_weather", "rainy")
	var rainy: Vector2 = _rain.call("streak_size")
	_rain.call("apply_weather", "storm_i")
	var s1: Vector2 = _rain.call("streak_size")
	_rain.call("apply_weather", "storm_ii")
	var s2: Vector2 = _rain.call("streak_size")
	_check("三档宽度可区分", rainy.x < s1.x and s1.x < s2.x,
		"%.4f < %.4f < %.4f" % [rainy.x, s1.x, s2.x])
	_check("三档长度可区分", rainy.y < s1.y and s1.y < s2.y,
		"%.4f < %.4f < %.4f" % [rainy.y, s1.y, s2.y])
	_check("风暴 I 宽度 ≤ 雨 1.5 倍", s1.x <= rainy.x * 1.5 + 0.000001,
		"%.3f×" % (s1.x / rainy.x))
	_check("风暴 II 宽度 = 雨 1.5 倍以内", s2.x <= rainy.x * 1.5 + 0.000001,
		"%.3f×" % (s2.x / rainy.x))
	_rain.call("set_density_mult", 1.0)
	_check("密度倍率 1.0 不缩水", int(_rain.get("amount")) == 5200,
		"%d" % int(_rain.get("amount")))


func _test_table_override() -> void:
	WeatherDefs.boot()
	var fx := WeatherDefs.effective("rain_fx")
	_check("rain_fx 已进配置表", not fx.is_empty(), "%d 项" % fx.size())
	var old_width := float(fx.get("rainy_width_m", 0.0))
	fx["rainy_width_m"] = 0.051
	_rain.call("apply_weather", "rainy")
	var got: Vector2 = _rain.call("streak_size")
	_check("配置表覆盖 QuadMesh 宽度", is_equal_approx(got.x, 0.051), "%.4f" % got.x)
	fx["rainy_width_m"] = old_width
	_rain.call("apply_weather", "rainy")


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[rain-fx-test] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
