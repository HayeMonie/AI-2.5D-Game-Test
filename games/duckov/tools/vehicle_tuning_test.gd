extends Node3D
## V-06 ｜ 载具数值接入 tuning_editor 热重载的自检（vehicle_parts + vehicle_defs）。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_tuning_test.tscn
##
## 三件事，按这个顺序证：
##   1. **表是空的 = 代码基线**：六档 8 键 0 偏差（V-49 回归底线，和
##      `vehicle_test.gd` 的 `BASELINE` 是同一张表）；
##   2. **改表 -> apply_all() -> 生效**：数据层与**场上那台车**同时吃到新值，
##      且损伤比例不变（上限 120->200，半血的 60 变 100，不是被修好也不是被压满）；
##   3. **还原 -> 回到基线**：证明旧字典没被挂在任何地方（无泄漏引用）。
##
## 改表落盘写的是 `path_override` 指向的替身文件（`user://`），真配置一个字节都不动。

const VehicleTuning := preload("res://addons/tuning_editor/vehicle_tuning.gd")
const VehicleParts := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const VEHICLE_SCENE := preload("res://games/duckov/scenes/vehicle.tscn")

## 替身表路径（`path_override` 指向这里，避免把真配置改了）
const SCRATCH_DEFS := "user://vt_test_vehicle_defs.tres"
const SCRATCH_PARTS := "user://vt_test_vehicle_parts.tres"

## V-49 ｜ 六档健康车基线（`vehicle_test.gd` 里同一张表，别改）
const BASELINE_KEYS: Array[String] = ["speed", "accel", "brake", "turn_rate",
	"fuel", "hp", "seats", "trunk"]
const BASELINE := {
	"vehicle_moto": {"speed": 11.25, "accel": 7.81, "brake": 12.61, "turn_rate": 0.50,
		"fuel": 100.0, "hp": 120.0, "seats": 1, "trunk": 0},
	"vehicle_sedan": {"speed": 9.00, "accel": 5.41, "brake": 9.61, "turn_rate": 0.90,
		"fuel": 140.0, "hp": 250.0, "seats": 3, "trunk": 8},
	"vehicle_van": {"speed": 8.10, "accel": 4.20, "brake": 7.81, "turn_rate": 1.40,
		"fuel": 180.0, "hp": 320.0, "seats": 4, "trunk": 16},
	"vehicle_pickup": {"speed": 8.55, "accel": 5.11, "brake": 9.01, "turn_rate": 1.00,
		"fuel": 160.0, "hp": 400.0, "seats": 2, "trunk": 12},
	"vehicle_buggy": {"speed": 9.90, "accel": 9.01, "brake": 13.81, "turn_rate": 0.45,
		"fuel": 110.0, "hp": 160.0, "seats": 2, "trunk": 4},
	"vehicle_apc": {"speed": 6.75, "accel": 3.30, "brake": 6.61, "turn_rate": 1.80,
		"fuel": 220.0, "hp": 900.0, "seats": 6, "trunk": 10},
}

var _n := 0
var _bad := 0


func _ready() -> void:
	_build_ground()
	print("[v-tuning] 载具数值热重载自检 start")

	# ---------------------------------------------------------------- 1. 空表 = 基线
	_check("空表：六档 8 键与迁移版基线 0 偏差（V-49）", _baseline_ok())

	# ---------------------------------------------------------------- 2. 改表前：场上实例
	var v := _make("vehicle_sedan", Vector3(0.0, 0.4, 0.0))
	_check("改表前 实例 engine 上限 = 代码基线 120",
		is_equal_approx(float(v.parts_max.get("engine", -1.0)), 120.0))
	_check("改表前 实例 def.speed = 9.00",
		is_equal_approx(float(v.def.get("speed", -1.0)), 9.0))
	v.damage_part("engine", 60.0)
	_check("引擎打掉一半 ratio = 0.5", is_equal_approx(v.part_ratio("engine"), 0.5))

	# ---------------------------------------------------------------- 3. 改表 + 落盘
	_override(true)
	# ⚠ 必须按值复制一份再改：`load()` 有资源缓存，直接改 `table()` 返回的那张
	# 会把真表在内存里改脏，还原时 `load()` 又把脏的那份递回来（第一次跑就踩了）。
	var pt := _copy(VehicleTuning.parts_table())
	var dt := _copy(VehicleTuning.defs_table())
	_entry(pt, "vehicle_sedan")["engine_hp"] = 200.0
	_entry(dt, "vehicle_sedan")["speed"] = 12.0
	_entry(dt, "vehicle_sedan")["hp_max"] = 300.0
	_check("两张表落盘到替身路径",
		VehicleTuning.save(pt, VehicleTuning.parts_path()) == OK
		and VehicleTuning.save(dt, VehicleTuning.defs_path()) == OK)
	# ⚠ 走 `VehicleTuning.apply_all()`：内部调各表的 `apply()`。
	# 别从外部调 `VehicleParts.reload()` —— 那会命中 GDScript 原生的 reload()
	# （重编译脚本，静态变量归零），不是清缓存。
	var n := VehicleTuning.apply_all()
	_check("apply_all() 重读两张表并刷新场上 1 台车", n == 1)
	_check("档位表 boot 序号已递增（旧字典整份重建）", VehicleDefs.seq > 0)

	# ---------------------------------------------------------------- 4. 数据层吃到新值
	_check("数据层 part_hp(sedan,engine) = 200",
		is_equal_approx(VehicleParts.part_hp("vehicle_sedan", "engine"), 200.0))
	_check("数据层 未改的档不受影响（van engine 仍 120）",
		is_equal_approx(VehicleParts.part_hp("vehicle_van", "engine"), 120.0))
	_check("数据层 get_def(sedan).speed = 12",
		is_equal_approx(VehicleDefs.value("vehicle_sedan", "speed"), 12.0))
	_check("数据层 未改的档不受影响（van speed 仍 8.10）",
		is_equal_approx(VehicleDefs.value("vehicle_van", "speed"), 8.1))
	_check("数据层 get_def(sedan).hp_max = 300",
		is_equal_approx(VehicleDefs.value("vehicle_sedan", "hp_max"), 300.0))

	# ---------------------------------------------------------------- 5. 场上实例就地刷新
	_check("实例 def 已换掉（speed = 12）",
		is_equal_approx(float(v.def.get("speed", -1.0)), 12.0))
	_check("实例 max_speed() 跟着变成 12", is_equal_approx(v.max_speed(), 12.0))
	_check("实例 engine 上限 = 200",
		is_equal_approx(float(v.parts_max.get("engine", -1.0)), 200.0))
	_check("实例 engine 当前 = 100（ratio 0.5 保住，没被修好）",
		is_equal_approx(float(v.parts.get("engine", -1.0)), 100.0))
	_check("实例 四轮 tire 镜像同步成四轮最低",
		is_equal_approx(float(v.parts.get("tire", -1.0)),
			float(v.parts.get("wheel_fl", 0.0))))
	_check("实例 油量不溢出新上限",
		float(v.fuel) <= float(v.def.get("fuel_max", 1.0e18)) + 0.001)

	# ---------------------------------------------------------------- 6. 还原 -> 回到基线
	_override(false)
	VehicleTuning.apply_all()
	_check("还原后 数据层 part_hp 回到 120",
		is_equal_approx(VehicleParts.part_hp("vehicle_sedan", "engine"), 120.0))
	_check("还原后 数据层 speed 回到 9.00",
		is_equal_approx(VehicleDefs.value("vehicle_sedan", "speed"), 9.0))
	_check("还原后 实例 engine 上限回到 120",
		is_equal_approx(float(v.parts_max.get("engine", -1.0)), 120.0))
	_check("还原后 实例 engine 当前回到 60（ratio 仍 0.5）",
		is_equal_approx(float(v.parts.get("engine", -1.0)), 60.0))
	_check("还原后 实例 def.speed 回到 9.00",
		is_equal_approx(float(v.def.get("speed", -1.0)), 9.0))
	_check("还原后 六档 8 键仍 0 偏差（V-49 不回退）", _baseline_ok())

	v.queue_free()
	_finish()


# ---------------------------------------------------------------- 断言

## V-49：六档逐档逐键比对（fuel / hp / seats 三个键名对不上，单独取）
func _baseline_ok() -> bool:
	var bad := 0
	for id in BASELINE:
		var want := BASELINE[id] as Dictionary
		for k in BASELINE_KEYS:
			var got: Variant = _baseline_value(id, k)
			var w: Variant = want.get(k, null)
			if k == "seats" or k == "trunk":
				if int(got) != int(w):
					bad += 1
					print("    ! %s / %s  期望 %s  实际 %s" % [id, k, str(w), str(got)])
			elif not is_equal_approx(float(got), float(w)):
				bad += 1
				print("    ! %s / %s  期望 %s  实际 %s" % [id, k, str(w), str(got)])
	return bad == 0


func _baseline_value(id: String, key: String) -> Variant:
	match key:
		"fuel":
			return VehicleDefs.get_def(id).get("fuel_max", -1.0)
		"hp":
			return VehicleDefs.get_def(id).get("hp_max", -1.0)
		"seats":
			return VehicleDefs.seat_count(id)
		_:
			return VehicleDefs.get_def(id).get(key, null)


# ---------------------------------------------------------------- 工具

func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := VEHICLE_SCENE.instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


## 替身路径开关：开 = 两张表改读 `user://` 下的副本，真配置不动。
func _override(on: bool) -> void:
	VehicleParts.path_override = SCRATCH_PARTS if on else ""
	VehicleDefs.path_override = SCRATCH_DEFS if on else ""


func _entry(t: TuningTable, id: String) -> Dictionary:
	if not t.by_id.has(id):
		t.by_id[id] = {}
	return t.by_id[id] as Dictionary


## 按值复制一张表（四个字典都深拷），改副本不动真表。
func _copy(src: TuningTable) -> TuningTable:
	var t := TuningTable.new()
	t.title = src.title
	t.note = src.note
	t.defaults = src.defaults.duplicate(true)
	t.by_level = src.by_level.duplicate(true)
	t.by_key = src.by_key.duplicate(true)
	t.by_id = src.by_id.duplicate(true)
	return t


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-42s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	print("[v-tuning] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
