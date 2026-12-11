extends Node3D
## 载具状态序列化自检（V-07）：存读档往返一致。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_state_test.tscn
##
## 结构照 `vehicle_logistics_test.gd`：`_physics_process` 按 `_phase` 推进，
## `_check()` 即时打印 OK/BAD，末尾一行汇总然后 quit(0/1)。
##
## 断言的硬指标是"往返一致"：构造若干台不同损伤 / 油量 / 载货状态的车 →
## `serialize()` → 改脏 → `deserialize()` → 逐字段比对。逐字段比对走
## `VehicleState.state_equal`（浮点近似），不在测试里手抄一遍字段表。
##
## ⚠ 每台车都额外断言一次"改脏有效"（脏化后快照必须和原快照不同）——
## 否则"改脏 → 还原 → 相同"可能只是因为压根没改到，那条往返断言是空的。

const VehicleState := preload("res://games/duckov/scripts/vehicle/vehicle_state.gd")
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")

## 八档：V-03 的六档 + 多功能战车 + V-36 新增的油罐车。
## ⚠ 油罐车那根软管（`Vehicle._hose`）**不在**序列化范围内（经 v36 确认不持久化），
## 所以这里只断言它的油量 / 部件 / 后备箱那些常规字段往返一致 —— 不碰 hose 连接。
const TIERS := ["vehicle_moto", "vehicle_sedan", "vehicle_van",
	"vehicle_pickup", "vehicle_buggy", "vehicle_apc", "vehicle_multigunner",
	"vehicle_tanker"]

var _phase := 0
var _busy := false
var _n := 0
var _bad := 0


func _ready() -> void:
	_build_ground()
	print("[vehicle_state] start")


func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800.0, 2.0, 800.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _physics_process(_delta: float) -> void:
	if _busy:
		return
	match _phase:
		0: _run(_test_tiers)
		1: _run(_test_damage_fuel)
		2: _run(_test_cargo)
		3: _run(_test_hardpoint)
		4: _run(_test_seats)
		5: _run(_test_moto)
		_: _finish()


## 每个阶段包一层闸：阶段函数里有 await，不挡的话每帧会再起一个协程
func _run(step: Callable) -> void:
	_busy = true
	await step.call()
	_phase += 1
	_busy = false


# ---------------------------------------------------------------- 六档健康车

func _test_tiers() -> void:
	for i in TIERS.size():
		var v := _make(TIERS[i], Vector3(float(i) * 12.0, 0.4, 0.0))
		var r := _roundtrip(v)
		_check("往返 档位 %s（改脏有效 + 还原一致）" % v.def_name(),
			bool(r[0]) and bool(r[1]))
		v.queue_free()
	var moto := _make("vehicle_moto", Vector3(80.0, 0.4, 0.0))
	var sedan := _make("vehicle_sedan", Vector3(92.0, 0.4, 0.0))
	var pk := _make("vehicle_pickup", Vector3(104.0, 0.4, 0.0))
	_check("容器 无后备箱档位 trunk / 弹槽都是空字典，还原回 null",
		moto.serialize()["trunk"].is_empty() and moto.serialize()["ammo_bay"].is_empty()
		and sedan.serialize()["trunk"].is_empty() == false
		and sedan.serialize()["ammo_bay"].is_empty()
		and pk.serialize()["ammo_bay"].is_empty() == false)
	for v in [moto, sedan, pk]:
		(v as Node).queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 损伤 / 油量 / 油料类型

func _test_damage_fuel() -> void:
	var v := _make("vehicle_apc", Vector3(0.0, 0.4, 40.0))
	v.fuel = 37.5
	v.fuel_type = VehicleFuel.OCTANE
	v.apply_damage(60.0)
	v.damage_part("engine", 30.0, 0.4)
	v.damage_part("wheel_fl", 999.0)
	var hp0 := v.hp
	var engine0 := v.part_hp("engine")
	var r := _roundtrip(v)
	_check("往返 损伤 / 油量 / 油料类型（改脏有效 + 还原一致）",
		bool(r[0]) and bool(r[1]))
	_check("还原后 fuel / fuel_type 逐字段相等",
		is_equal_approx(float(v.fuel), 37.5) and v.fuel_type == VehicleFuel.OCTANE)
	_check("还原后 hp / destroyed 逐字段相等",
		is_equal_approx(float(v.hp), float(hp0)) and not v.destroyed)
	_check("还原后 parts 逐字段相等（引擎掉血、左前轮打废、tire 镜像跟上）",
		is_equal_approx(v.part_hp("engine"), float(engine0))
		and v.is_part_dead("wheel_fl") and v.is_part_dead("tire")
		and v.parts_max.has("hull") and float(v.parts_max["hull"]) > 0.0)
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 后备箱 / 专属弹槽 / 散弹

func _test_cargo() -> void:
	var v := _make("vehicle_pickup", Vector3(0.0, 0.4, 80.0))
	VehicleItems.add_to(v.trunk(), VehicleItems.repair_kit(), 2)
	VehicleItems.add_to(v.trunk(), VehicleItems.jerrycan(), 1)
	VehicleItems.add_to(v.trunk(), VehicleItems.jerrycan_octane(), 1)
	var pack := Inventory.new(4, 4)
	VehicleItems.add_to(pack, VehicleItems.ammo_box(), 3)
	VehicleCargo.deposit_box(v, pack, 3)
	v._hp_loose = 40
	v.trunk().set_locked(1, true)
	var r := _roundtrip(v)
	_check("往返 后备箱 / 专属弹槽 / 散弹（改脏有效 + 还原一致）",
		bool(r[0]) and bool(r[1]))
	_check("还原后 战利品格：容量 10、维修包 2 / 油桶 1 / 高辛烷 1、1 格锁着",
		v.trunk().capacity == 10 and v.trunk().columns == 4
		and v.trunk().count_of_id(VehicleItems.ID_REPAIR_KIT) == 2
		and v.trunk().count_of_id(VehicleItems.ID_JERRYCAN) == 1
		and v.trunk().count_of_id(VehicleItems.ID_JERRYCAN_OCTANE) == 1
		and v.trunk().is_locked(1) and v.trunk().display_name == "皮卡后备箱")
	_check("还原后 专属弹槽：3 箱弹药箱、名字是专属弹槽",
		v.ammo_bay() != null and v.ammo_bay().capacity == 2
		and VehicleCargo.bay_boxes(v) == 3
		and v.ammo_bay().display_name == "皮卡专属弹槽")
	_check("还原后 散弹 40 发，备弹 = 散弹 + 弹槽箱数 × 100",
		int(v._hp_loose) == 40 and v.hardpoint_reserve() == 340)
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 硬点余弹

func _test_hardpoint() -> void:
	var v := _make("vehicle_buggy", Vector3(0.0, 0.4, 120.0))
	v._hp_ammo = 17
	v._hp_loose = 60
	v.set_gripped(true)
	var r := _roundtrip(v)
	_check("往返 硬点余弹 / 散弹 / 握持（改脏有效 + 还原一致）",
		bool(r[0]) and bool(r[1]))
	_check("还原后 弹仓 17 / 弹仓上限 60 / 备弹 60 / 握持中",
		v.hardpoint_ammo() == 17 and int(v._hp_mag) == 60
		and v.hardpoint_reserve() == 60 and v.is_gripped())
	var snap := v.serialize()
	_check("硬点 三件套都在字典里（ammo / mag / loose）",
		int(snap["hp_ammo"]) == 17 and int(snap["hp_mag"]) == 60
		and int(snap["hp_loose"]) == 60 and bool(snap["gripped"]))
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 席位

func _test_seats() -> void:
	var v := _make("vehicle_apc", Vector3(0.0, 0.4, 160.0))
	var d0 := _new_driver()
	var d1 := _new_driver()
	v.enter(d0, 0)
	v.enter(d1, 2)
	var r := _roundtrip(v)
	_check("往返 非席位状态（改脏有效 + 还原一致）", bool(r[0]) and bool(r[1]))
	_check("BUG.23 席位不进入存档包（快照无 seats 键）",
		not v.serialize().has("seats"))
	# 旧快照 / 手写字典夹带 seats：读时必须忽略，座位只认带序号的联机通道。
	var forged := v.serialize()
	forged["seats"] = [{}, {}, {}, {}, {}, {}]
	v.deserialize(forged)
	_check("BUG.23 旧快照 seats 键被忽略，乘员不被快照洗掉",
		v.rider_at(0) == d0 and v.rider_at(2) == d1 and v.rider_count() == 2
		and v.seat_of(d1) == 2 and v.rider_at(1) == null)
	v.exit(d0)
	v.exit(d1)
	v.queue_free()
	d0.queue_free()
	d1.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 无后备箱档位 / 纯数据 / 空字典不洗车

func _test_moto() -> void:
	var v := _make("vehicle_moto", Vector3(0.0, 0.4, 200.0))
	v.fuel = 12.5
	var r := _roundtrip(v)
	_check("往返 摩托（无后备箱 / 无弹槽 / 单座）", bool(r[0]) and bool(r[1]))
	_check("还原后 摩托仍然没有后备箱和弹槽（空字典不能还原出一个空 Inventory）",
		v.trunk() == null and v.ammo_bay() == null and v.has_trunk() == false
		and is_equal_approx(float(v.fuel), 12.5))
	var snap := v.serialize()
	var copy = str_to_var(var_to_str(snap))
	_check("存档字典是纯数据（var_to_str → str_to_var 往返一致，不含节点引用）",
		copy != null and VehicleState.state_equal(snap, copy as Dictionary))
	# 空字典 / 缺键不能把车洗成空车
	v.deserialize({})
	_check("空字典 / 缺键不洗车（字段保持原样）",
		is_equal_approx(float(v.fuel), 12.5) and v.trunk() == null
		and v._seats.size() == 1 and not v.parts.is_empty())
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 工具

func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


func _new_driver() -> TestDriver:
	var d := TestDriver.new()
	add_child(d)
	return d


## 存 → 改脏 → 还原 → 比对。返回 [往返一致（含"存完立刻还原不动状态"）, 改脏有效]
func _roundtrip(v: Vehicle) -> Array:
	var a := v.serialize()
	v.deserialize(a)
	var noop := VehicleState.state_equal(a, v.serialize())
	_dirty(v)
	var dirtied := not VehicleState.state_equal(a, v.serialize())
	v.deserialize(a)
	var back := VehicleState.state_equal(a, v.serialize())
	return [noop and back, dirtied]


## 把七个字段全改一遍（改得越脏，"还原一致"这条断言越有含金量）
func _dirty(v: Vehicle) -> void:
	v.fuel = 0.0
	v.fuel_type = VehicleFuel.OCTANE
	v.hp = 1.0
	v.destroyed = true
	v.taken = true
	for k in v.parts:
		v.parts[k] = 0.0
	for k in v.parts_max:
		v.parts_max[k] = 999.0
	v._trunk = null
	v._ammo_bay = null
	v._hp_ammo = 0
	v._hp_mag = 0
	v._hp_loose = 0
	v._gripped = not v._gripped


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-52s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	if _bad == 0:
		print("[vehicle_state] 全部通过  断言=%d  失败项=0" % _n)
	else:
		print("[vehicle_state] 有失败项  断言=%d  失败项=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
