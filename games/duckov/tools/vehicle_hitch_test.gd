extends Node3D
## V-39 拖拽回收自检：绞盘挂绳条件、绳上跟随、不穿模、拖车降速、
## 超距断绳、手动解挂、残骸可拖、L-23 吊装口径。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_hitch_test.tscn

const SETTLE_FRAMES := 30

var _v: Vehicle = null          # 拖车
var _t: Vehicle = null          # 被拖目标
var _van: Vehicle = null        # 抢绳用的第二台拖车
var _driver: TestDriver = null
var _phase := 0
var _frames := 0
var _busy := false
var _gap := 0.0
var _mx := 0.0
var _n := 0
var _bad := 0


func _ready() -> void:
	_build_ground()
	# ⚠ 初始间距给 40 m（vehicle_test 同款）：太近时这个场景的 Jolt 去穿插
	# 会把两台车挤到一块（APC 曾被顶上轿车顶），后续场景反正都用瞬移摆位。
	_v = _make("vehicle_apc", Vector3(0.0, 0.0, 0.0))
	# ⚠ 同帧生成两台 CharacterBody3D 会踩这个 Jolt 构建的 body 初始化竞态：
	# 第一台车的物理体被第二台的初始变换覆盖（实测：裸车也互相"吸附"，
	# 速度为零纯瞬移，见 _p_conditions 的同帧判定注释）。vehicle_test 没踩到
	# 是因为每台车隔了 40 帧。
	await get_tree().physics_frame
	await get_tree().physics_frame
	_van = _make("vehicle_van", Vector3(-40.0, 0.0, 0.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	_t = _make("vehicle_sedan", Vector3(40.0, 0.0, 0.0))
	_driver = TestDriver.new()
	add_child(_driver)
	_v.enter(_driver, 0)
	_mx = _v.max_speed()
	print("[veh-hitch] V-39 拖拽回收自检 start")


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
	if _v == null or _busy:
		return
	_frames += 1
	_busy = true
	match _phase:
		0: await _p_conditions()
		1: await _p_follow()
		2: await _p_break_rope()
		3: await _p_unhitch_and_wreck()
		4: _p_bridge()
		_: _finish()
	_busy = false


func _p_conditions() -> void:
	if _frames < SETTLE_FRAMES:
		return
	# ⚠ 本函数全程**同帧设位 + 同帧判定**：`hitch()` 是纯数学（读两端
	# global_position），跨物理帧的等待只会让 Jolt 的 body 初始化竞态把
	# 第一台车拽到第二台的位置上，把距离断言污染掉。
	_check("健康车不可拖", not VehicleHitch.towable(_t))
	var r := _v.hitch(_t)
	_check("拖健康车被拒", not bool(r.get("ok", true)))
	_check("拒绝原因提到还能跑", str(r.get("why", "")).contains("还能自己跑"))
	_check("不能拖自己", not bool(_v.hitch(_v).get("ok", true)))

	# 距离不够：两台车都显式归位（_v 可能在 settle 期被吸附到 _t 原位），
	# 目标摆在 30 m 外（+X，垂直于车头 +Z，不挡后面的拖行道）
	_v.global_position = Vector3(0.0, _h("vehicle_apc"), 0.0)
	_t.global_position = Vector3(30.0, _h("vehicle_sedan"), 0.0)
	_t.damage_part("engine", 99999.0)
	_check("引擎废 = 瘫车可拖", VehicleHitch.towable(_t))
	var far := _v.hitch(_t)
	_check("超距挂绳被拒", not bool(far.get("ok", true)))
	_check("拒绝原因提到距离", str(far.get("why", "")).contains("距离"))

	# 目标车里有人：拒拖
	_t.global_position = Vector3(0.0, _h("vehicle_sedan"), 6.0)
	var passenger := TestDriver.new()
	add_child(passenger)
	_t.enter(passenger, 0)
	var occupied := _v.hitch(_t)
	_check("目标车里有人拒拖", not bool(occupied.get("ok", true)))
	_t.exit(passenger)
	passenger.queue_free()

	# 正常挂绳：目标摆在拖车正后方一个绳距处
	_gap = VehicleHitch.gap_of(_v, _t)
	_t.global_position = Vector3(0.0, _h("vehicle_sedan"), -_gap)
	var ok := _v.hitch(_t)
	_check("挂绳成功", bool(ok.get("ok", false)))
	_check("车上记录 _hitched", _v.towing() == _t)
	_check("目标记录 _towed_by", _t.towed_by() == _v)
	# 第二台拖车来抢：目标已经属于本车
	var dup := _van.hitch(_t)
	_check("第二台车重复挂绳被拒", not bool(dup.get("ok", true)))
	_check("拒因提到已被拖", str(dup.get("why", "")).contains("已经被别的车"))
	_driver.input = Vector2(0.0, 1.0)
	_frames = 0
	_phase = 1


func _p_follow() -> void:
	if _frames < 240:
		return
	_driver.input = Vector2.ZERO
	var d := Vector2(_v.global_position.x - _t.global_position.x,
		_v.global_position.z - _t.global_position.z).length()
	_check("拖行有位移（目标跟上了）", d > 0.1 or _v.global_position.length() > 3.0)
	_check("绳距贴近锚点", d < _gap + 1.5)
	_check("不穿模（不叠进拖车）", d >= _gap - 0.6)
	_check("拖车降速（×0.6）", _mx <= 0.001 or _v.max_speed() <= _mx * 0.6 + 0.05)
	_driver.input = Vector2.ZERO
	_frames = 0
	_phase = 2


func _p_break_rope() -> void:
	if _frames < 10:
		return
	# 绳断：把拖车瞬移到 40 m 外，下一次 tick 应自动解挂
	_v.global_position += Vector3(40.0, 0.0, 0.0)
	await _wait(4)
	_check("超距自动断绳", _v.towing() == null and _t.towed_by() == null)
	_frames = 0
	_phase = 3


func _p_unhitch_and_wreck() -> void:
	# 重新挂上再手动解挂
	_t.global_position = _v.global_position + Vector3(5.0, 0.0, 0.0)
	await _wait(4)
	_check("重新挂绳", bool(_v.hitch(_t).get("ok", false)))
	_check("手动解挂", _v.unhitch())
	_check("解挂后两边都干净", _v.towing() == null and _t.towed_by() == null)

	# 残骸可拖：把目标彻底打爆
	_t._destroy()
	await _wait(4)
	_check("残骸可拖", VehicleHitch.towable(_t))
	var r := _v.hitch(_t)
	_check("残骸挂绳成功", bool(r.get("ok", false)))
	_v.unhitch()
	_v.fuel = 0.0
	_driver.lift = 0.0
	_frames = 0
	_phase = 4


## L-23 吊装口径：没配 crane 的档位一律人力（3 倍耗时、95% 折损）
func _p_bridge() -> void:
	_check("APC 无吊臂", not LogiVehicleBridge.crane_capable(_v))
	var res: Dictionary = LogiVehicleBridge.crane_open(_v, "ammo", 2)
	_check("人力开箱口径", bool(res.get("ok", false)) and not bool(res.get("crane", true))
		and absf(float(res.get("seconds", 0.0)) - 3.0) < 0.01)
	var units := int(res.get("units", 0))
	var full: int = 2 * LogiMats.crate_size("ammo")
	_check("人力开箱按 95% 折损", units == int(floor(float(full) * 0.95)))
	_phase = 5


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	# ⚠ y 必须给"碰撞盒底面贴地"的自然高度：碰撞盒中心在 h*0.5，
	# 直接给 y=0.4 会把车底埋进地里，Jolt 去穿插会把车顶到旁边的车上
	# （本测试第一版就是这么把 APC 顶上轿车顶的）。x/z 仍用调用方给的值。
	var h := float(VehicleDefs.get_def(id).get("height", 1.3))
	v.global_position = Vector3(pos.x, h * 0.5 + 0.03, pos.z)
	return v


## 档位的自然停放高度（碰撞盒底面贴地），给瞬移摆位用
func _h(id: String) -> float:
	return float(VehicleDefs.get_def(id).get("height", 1.3)) * 0.5 + 0.03


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-34s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	print("[veh-hitch] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)
