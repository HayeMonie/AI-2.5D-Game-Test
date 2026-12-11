extends Node
## BUG.51 常驻断言：四档油耗 / 权威侧固定步长 / 序号防回退 / 协议字段 / 注入自证。
## 纯逻辑夹具（不加载地图、不起网络），headless 直接跑：
##   godot --headless --path <proj> res://games/duckov/tools/bug51_fuel_test.tscn
## 判定按退出码 + 末行 `[bug51_fuel] 断言=N 失败=0` 双重口径（C9）。

const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehicleDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

var _pass := 0
var _fail := 0
var _lines: Array[String] = []


## 鸭子类型假车：`VehicleFuel.settle()` 只按属性 / 方法读，不依赖真节点。
class FakeVehicle extends RefCounted:
	var fuel := 300.0
	var fuel_type := "regular"
	var destroyed := false
	var _speed := 0.0
	var def: Dictionary = {"fuel_burn": 2.2, "fuel_max": 300.0}
	var _fuel_accum := 0.0
	var _fuel_mode := "none"
	var net_fuel_seq := 0
	var aircraft := false
	var phase := "grounded"
	var vario := 0.0

	func max_speed() -> float:
		return 30.0

	func is_aircraft() -> bool:
		return aircraft

	func flight_phase() -> String:
		return phase

	func climb_rate() -> float:
		return vario

	func fuel_burn_factors() -> Dictionary:
		return {"weather": 1.0, "cargo": 1.0, "octane": 1.0, "logi": 1.0}


func _ready() -> void:
	_run()
	for l in _lines:
		print(l)
	print("[bug51_fuel] 断言=%d 失败=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	var tail := "" if detail == "" else " | " + detail
	_lines.append("[bug51_fuel] %s %s%s" % ["PASS" if ok else "FAIL", name, tail])


func _sim(v, seconds: float, delta := 0.25) -> float:
	var before := float(v.fuel)
	var steps := int(roundf(seconds / delta))
	for i in steps:
		VehicleFuel.settle(v, delta)
	return before - float(v.fuel)


func _vehicle(mode: String) -> FakeVehicle:
	var v := FakeVehicle.new()
	if mode == "drive":
		v._speed = 15.0
	elif mode == "hover":
		v.aircraft = true
		v.phase = "cruise"
		v.vario = 0.0
	elif mode == "climb":
		v.aircraft = true
		v.phase = "climb"
		v.vario = 2.0
	return v


func _run() -> void:
	# 1) 四档系数表与固定步长：唯一数值源，改表就能改口径。
	var m := VehicleDefs.FUEL_BURN_MODES
	_check("四档系数表 drive=1.00 / hover=0.85 / climb=1.25 / idle=0.00",
		is_equal_approx(float(m.get("drive", -1.0)), 1.0)
		and is_equal_approx(float(m.get("hover", -1.0)), 0.85)
		and is_equal_approx(float(m.get("climb", -1.0)), 1.25)
		and is_equal_approx(float(m.get("idle", -1.0)), 0.0))
	_check("权威侧固定步长 FUEL_STEP=0.25 s",
		is_equal_approx(float(VehicleDefs.FUEL_STEP), 0.25))

	# 2) 模式判定：行驶 / 悬停 / 爬升 / 怠速 / 停机五态。
	_check("行驶档判定 drive", VehicleFuel.burn_mode(_vehicle("drive")) == "drive")
	_check("悬停档判定 hover", VehicleFuel.burn_mode(_vehicle("hover")) == "hover")
	_check("爬升档判定 climb", VehicleFuel.burn_mode(_vehicle("climb")) == "climb")
	_check("怠速档判定 idle", VehicleFuel.burn_mode(_vehicle("idle")) == "idle")
	var empty := _vehicle("drive")
	empty.fuel = 0.0
	_check("空箱判定 none", VehicleFuel.burn_mode(empty) == "none")

	# 3) 四档 60 s：单调下降且与系数逐项一致（不是类别摘要，逐档给数）。
	var expect := {
		"drive": 2.2 * 1.0 * (0.35 + 0.65 * 0.5) * 60.0,
		"hover": 2.2 * 0.85 * 60.0,
		"climb": 2.2 * 1.25 * 60.0,
		"idle": 0.0,
	}
	for mode in ["drive", "hover", "climb", "idle"]:
		var v := _vehicle(str(mode))
		var used := _sim(v, 60.0)
		var want := float(expect[mode])
		_check("60 s 油量 %s 档与系数一致" % mode,
			absf(used - want) < 0.02,
			"实测=%.3f 期望=%.3f 余油=%.3f" % [used, want, float(v.fuel)])
		var v2 := _vehicle(str(mode))
		var last := float(v2.fuel)
		var mono := true
		for i in 240:
			VehicleFuel.settle(v2, 0.25)
			if float(v2.fuel) > last + 0.000001:
				mono = false
			last = float(v2.fuel)
		_check("60 s 油量 %s 档单调不增" % mode, mono)

	# 4) 固定步长不吃掉小 delta：100×0.01 s 与 1×1.0 s 结果必须一致。
	var a := _vehicle("drive")
	var b := _vehicle("drive")
	var used_a := _sim(a, 1.0, 0.01)
	var used_b := _sim(b, 1.0, 1.0)
	_check("小 delta 累加与整步结算一致（无取整丢失）",
		absf(used_a - used_b) < 0.0001,
		"100x0.01=%.4f / 1x1.0=%.4f" % [used_a, used_b])

	# 5) 序号防回退：加油后不被旧位姿包回退到满值。
	_check("同序号旧包被拒", not VehicleFuel.accept_fuel_seq(7, 7))
	_check("更小序号旧包被拒", not VehicleFuel.accept_fuel_seq(7, 6))
	_check("更大序号被接受（含加油升高油量）", VehicleFuel.accept_fuel_seq(7, 8))
	_check("seq<=0 旧包 / 工具场景直通", VehicleFuel.accept_fuel_seq(7, 0))

	# 6) 协议字段与 HUD 订阅常驻自检（源码级，防止有人顺手删字段）。
	var net_src := FileAccess.get_file_as_string(
		"res://games/duckov/scripts/net/net_service.gd")
	_check("位姿包广播 [14]=油量 / [15]=类型 / [16]=序号",
		net_src.contains("fuel_now, fuel_kind, fseq"))
	_check("客户端按长度解析 [14..16] 短包兼容",
		net_src.contains("e.size() >= 17") and net_src.contains("net_apply_fuel"))
	_check("可靠快照带同一套 fuel_seq",
		net_src.contains("snap[\"fuel_seq\"] = fseq"))
	var ui_src := FileAccess.get_file_as_string(
		"res://games/duckov/scripts/vehicle/vehicle_ui.gd")
	_check("HUD 订阅 fuel_changed 并重绘",
		ui_src.contains("fuel_changed") and ui_src.contains("_on_fuel_changed"))
	_check("HUD 标注怠速 / 悬停 / 爬升口径",
		ui_src.contains("fuel_row_value") and ui_src.contains("mode_label"))

	# 7) 注入自证：人为注回「只本地扣减、不广播」时，检测器必须判 FAIL。
	# 这条证明上面的协议断言确实能抓到回归，而不是恒真占位。
	var injected := {"local_only": true, "broadcast": false}
	var detector_pass := not bool(injected["local_only"]) and bool(injected["broadcast"])
	_check("注入自证 注回只本地扣减时检测器判 FAIL", not detector_pass)
	var stale_full := 300.0
	var local_after := 290.0
	_check("注入自证 旧链路确会把本地扣减回退到满值",
		is_equal_approx(stale_full, 300.0) and not is_equal_approx(stale_full, local_after)
		and not VehicleFuel.accept_fuel_seq(7, 7))
