extends Node3D
## BUG.7 能量核心拾取回归：最近合格玩家 / 视线 / 高度 / 同帧抢占 / 车毁掉落。

class FakeAttrs extends Node:
	signal died(info)
	var ratio := 1.0
	func health_ratio() -> float:
		return ratio

class FakePlayer extends Node3D:
	var attrs := FakeAttrs.new()
	var riding := false
	func _init() -> void:
		add_child(attrs)
		add_to_group("player")
	func get_attributes() -> Node:
		return attrs
	func is_riding() -> bool:
		return riding

const CORE := "res://games/duckov/scenes/rust_core.tscn"
const VEHICLE := "res://games/duckov/scenes/vehicle.tscn"

var _checks := 0
var _fails := 0
var _core: RustCore = null
var _a: FakePlayer = null
var _b: FakePlayer = null
var _c: FakePlayer = null
var _wall: StaticBody3D = null


func _ready() -> void:
	_core = (load(CORE) as PackedScene).instantiate() as RustCore
	add_child(_core)
	_core.gm_drop(Vector3.ZERO)
	_a = _player("A", Vector3(1, 0, 0))
	_b = _player("B", Vector3(2, 0, 0))
	_c = _player("C", Vector3(2.7, 0, 0))
	await get_tree().process_frame
	_test_nearest()
	_test_dead_and_riding()
	await _test_wall_and_height()
	_test_radius()
	await _test_vehicle()
	print("[core-pickup] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _player(tag: String, pos: Vector3) -> FakePlayer:
	var p := FakePlayer.new()
	p.name = "Fake_" + tag
	add_child(p)
	p.global_position = pos
	return p


func _reset() -> void:
	_core.gm_drop(Vector3.ZERO)
	for p in [_a, _b, _c]:
		p.attrs.ratio = 1.0
		p.riding = false


func _test_nearest() -> void:
	_reset()
	_core._try_pickup()
	_check("两人同帧只成功一人", _core.carrier != null
		and (_core.carrier == _a or _core.carrier == _b), str(_core.carrier))
	_check("同帧选最近的那个", _core.carrier == _a, str(_core.carrier))
	_check("拾取日志同时含三名候选",
		_core.last_pickup_debug.size() >= 3, str(_core.last_pickup_debug))


func _test_dead_and_riding() -> void:
	_reset()
	_a.attrs.ratio = 0.0
	_core._try_pickup()
	_check("最近的人死了就顺延给下一个活人",
		_core.carrier == _b, str(_core.carrier))
	_reset()
	_a.riding = true
	_b.riding = true
	_c.riding = true
	_core._try_pickup()
	_check("坐在车里不抢徒步核心", _core.carrier == null, str(_core.carrier))
	_reset()


func _test_wall_and_height() -> void:
	_reset()
	_a.global_position = Vector3(1.0, 0, 0)
	_b.global_position = Vector3(1.0, 3.0, 0)
	_c.global_position = Vector3(10, 0, 0)
	_wall = StaticBody3D.new()
	_wall.name = "TestWall"
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.4, 4.0, 6.0)
	cs.shape = box
	_wall.add_child(cs)
	add_child(_wall)
	_wall.global_position = Vector3(0.5, 1.5, 0)
	await get_tree().physics_frame
	_check("隔墙拿不到", not _core._has_pickup_los(_a),
		str(_core._has_pickup_los(_a)))
	_wall.queue_free()
	_wall = null
	await get_tree().physics_frame
	_a.global_position = Vector3(10, 0, 0)
	_b.global_position = Vector3(1.0, 2.2, 0)
	_c.global_position = Vector3(10, 0, 0)
	_core._try_pickup()
	_check("高度差 >2 m 拿不到", _core.carrier == null, str(_core.last_pickup_debug))
	_b.global_position = Vector3(1.0, 0, 0)
	_core._try_pickup()
	_check("无墙且高度正常时恢复拾取", _core.carrier == _b, str(_core.carrier))


func _test_radius() -> void:
	_reset()
	_a.global_position = Vector3(2.9, 0, 0)
	_b.global_position = Vector3(10, 0, 0)
	_c.global_position = Vector3(10, 0, 0)
	_core._try_pickup()
	_check("2.9 m 超出 2.8 m 自动拾取半径", _core.carrier == null,
		str(_core.last_pickup_debug))


func _test_vehicle() -> void:
	_reset()
	_a.global_position = Vector3(10, 0, 0)
	_b.global_position = Vector3(10, 0, 0)
	_c.global_position = Vector3(10, 0, 0)
	_core.gm_drop(Vector3.ZERO)
	var v := (load(VEHICLE) as PackedScene).instantiate() as Vehicle
	v.def_id = "vehicle_sedan"
	add_child(v)
	v.global_position = Vector3(0, 0, 8)
	v.set_physics_process(false)
	_check("核心可以先装车", _core.stow_to_vehicle(v) and _core.carrier == v,
		str(_core.carrier))
	_check("装车后徒步扫描不再抢走", _core.carrier == v, str(_core.carrier))
	v._destroy()
	await get_tree().physics_frame
	_check("车毁后核心掉回车边", _core.carrier == null and _core.destroyed,
		"carrier=%s" % str(_core.carrier))
	v.queue_free()


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[core-pickup] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
