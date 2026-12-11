extends Node3D
## V-62 ｜ 直升机运输端到端自检（row 46 的无头部分）：
##   V-58 伤员后送：装载 → 稳定 → 空中拒绝医疗卸载 → 卸载恢复倒计时 → 坠机弹射解除稳定
##   V-59 资源运输：4 箱货舱、超容拒收、空中禁止装卸
##   V-55 核心挂载：拾取 → 停车读条挂载 → 车顶位置 → 卸下 → 车毁核心掉车边
##   V-48 镜头距离常量：驾驶 25.0 / 步行 19.0（真实画面复检见 docs 报告）
##   row 40 机坪：生成点 / 判定半径；row 42 卸载点门禁（机坪外拒绝卸载）
## 用法: godot --headless --path <proj> res://games/duckov/tools/heli_transport_test.tscn

const SETTLE_FRAMES := 20
const MAX_WAIT_FRAMES := 900

const VehicleFlightX := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
const VehicleMedevacX := preload("res://games/duckov/scripts/vehicle/vehicle_medevac.gd")
const VehicleCoreMountX := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")
const VehicleCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const LogiItemsV2X := preload("res://games/duckov/scripts/logistics/v2/logi_items_v2.gd")
const LogiVehicleBridgeX := preload("res://games/duckov/scripts/logistics/v2/logi_vehicle_bridge.gd")
const VehicleItemsX := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")

var _v: Vehicle = null
var _pilot: TestDriver = null
var _phase := 0
var _frames := 0
var _busy := false
var _n := 0
var _bad := 0
var _patient: FakePatient = null
var _carrier: FakePlayer = null
var _core: RustCore = null
var _seen: Dictionary = {}
var _pad: HeliPad = null
var _spare: HeliPad = null


func _ready() -> void:
	_build_world()
	if OS.get_cmdline_user_args().has("--heli-vertical-only"):
		await _test_vertical_flight()
		_finish()
		return
	_static_checks()
	_v = _make_heli()
	_pilot = TestDriver.new()
	add_child(_pilot)
	_v.enter(_pilot, 0)
	_patient = FakePatient.new()
	add_child(_patient)
	_patient.global_position = Vector3(2.0, 0.2, 2.0)
	_carrier = FakePlayer.new()
	add_child(_carrier)
	_carrier.add_to_group("player")
	# 站位：离伤员 1.5 m（J 键装载要 2 m 内），离直升机 4.0 m（搬运打断半径 4.5 m 内）
	_carrier.global_position = Vector3(3.5, 0.2, 2.0)
	_core = (load("res://games/duckov/scenes/rust_core.tscn") as PackedScene) \
		.instantiate() as RustCore
	add_child(_core)
	print("[veh-heli] V-62 直升机运输端到端自检 start")


# ---------------------------------------------------------------- 本项目垂直控制/安全接地候选（不是Cleared Hot未公开的数值复刻）

func _vertical_box(pos: Vector3, size: Vector3, angle := 0.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	body.rotation.x = deg_to_rad(angle)
	body.collision_layer = 1
	add_child(body)
	return body


func _vertical_heli(pos: Vector3) -> Vehicle:
	var v := _make_heli()
	v.set_physics_process(false)
	var pilot := TestDriver.new()
	v.add_child(pilot)
	v.enter(pilot, 0)
	v.global_position = pos
	v._flight["phase"] = VehicleFlightX.Phase.CRUISE
	v._flight["spool"] = 4.0
	return v


func _vertical_ticks(v: Vehicle, lift: float, frames: int) -> void:
	(v._seats[0] as TestDriver).lift = lift
	for i in frames:
		await get_tree().physics_frame
		VehicleFlightX.drive(v, 1.0 / 60.0)


func _test_vertical_flight() -> void:
	print("[heli-vertical] 实际升降/顶棚/台边/足迹接地")
	var v := _vertical_heli(Vector3(-100.0, 10.0, 100.0))
	await _vertical_ticks(v, 1.0, 45)
	var up_rate := v.climb_rate()
	await _vertical_ticks(v, -1.0, 1)
	_check("反向升降保留惯性且立即减爬升率", up_rate > 4.0 and v.climb_rate() > 0.0 and v.climb_rate() < up_rate)
	await _vertical_ticks(v, -1.0, 59)
	_check("反向升降一秒内进入下降", v.climb_rate() < -4.0)
	var release_y := v.global_position.y
	await _vertical_ticks(v, 0.0, 60)
	var hover_y := v.global_position.y
	await _vertical_ticks(v, 0.0, 60)
	_check("松杆刹停后保持世界高度", absf(v.climb_rate()) < 0.02 and absf(v.global_position.y - hover_y) < 0.02)
	_check("满速下降松杆余沉受控", release_y - hover_y > 0.0 and release_y - hover_y < 1.2)
	v.free()

	var ceiling := _vertical_box(Vector3(-100.0, 14.25, 100.0), Vector3(30.0, 0.5, 30.0))
	v = _vertical_heli(Vector3(-100.0, 10.0, 100.0))
	await _vertical_ticks(v, 1.0, 90)
	_check("真实顶棚阻挡且实际爬升率归零", v.global_position.y < 11.05 and absf(v.climb_rate()) < 0.02,
		"y=%.4f vario=%.4f velocity_y=%.4f" % [v.global_position.y, v.climb_rate(), v.velocity.y])
	var ceiling_y := v.global_position.y
	await _vertical_ticks(v, 0.0, 30)
	_check("顶棚松杆不保留虚假爬升惯性", absf(v.global_position.y - ceiling_y) < 0.03)
	v.free()
	ceiling.free()

	var platform := _vertical_box(Vector3(-100.0, 1.0, 120.0), Vector3(30.0, 2.0, 12.0))
	v = _vertical_heli(Vector3(-100.0, 6.0, 114.05))
	(v._seats[0] as TestDriver).input = Vector2(0.0, 1.0)
	v._flight["vel_h"] = Vector2(0.0, -8.0)
	v._speed = 8.0
	await _vertical_ticks(v, 0.0, 1)
	_check("真实横飞台边同帧重新量离地高", v.global_position.z < 114.0 and absf(v.altitude() - v.global_position.y) < 0.05)
	(v._seats[0] as TestDriver).input = Vector2.ZERO
	await _vertical_ticks(v, 0.0, 60)
	_check("越台边悬停不自动追随地面高度", absf(v.global_position.y - 6.0) < 0.03)
	v.free()

	# 中心在平台但机尾悬空：可以下降，不得提前开舱；上升始终可以脱离。
	v = _vertical_heli(Vector3(-100.0, 2.1, 114.8))
	await _vertical_ticks(v, -1.0, 60)
	_check("平台边缘足迹不足不标安全接地", not v.flight_grounded())
	var edge_y := v.global_position.y
	await _vertical_ticks(v, 1.0, 60)
	_check("不安全触地可取消降落爬升脱困", v.global_position.y > edge_y + 1.0 and v.climb_rate() > 0.0)
	v.free()
	platform.free()

	v = _vertical_heli(Vector3(-100.0, 0.2, 100.0))
	await _vertical_ticks(v, 0.0, 30)
	_check("离地20cm松杆悬停不被自动拉地", not v.flight_grounded() and absf(v.global_position.y - 0.2) < 0.02)
	await _vertical_ticks(v, -1.0, 1)
	_check("离地20cm不会提前grounded开舱", not v.flight_grounded() and v.global_position.y > 0.15)
	await _vertical_ticks(v, -1.0, 120)
	_check("平地慢沉后真实接地并开舱", v.flight_grounded() and v.global_position.y < 0.04)
	v.free()

	for angle in [5.0, 15.0]:
		var slope := _vertical_box(Vector3(-100.0, 2.0, 160.0), Vector3(30.0, 1.0, 30.0), angle)
		v = _vertical_heli(Vector3(-100.0, 7.0, 160.0))
		await _vertical_ticks(v, -1.0, 240)
		if angle < 10.0:
			_check("5度合法斜坡实际支撑可安全接地", v.flight_grounded())
		else:
			_check("15度陡坡实际接触不误开舱", not v.flight_grounded() and not bool(v.can_land().get("ok", true)))
			var slope_y := v.global_position.y
			await _vertical_ticks(v, 1.0, 60)
			_check("陡坡接触后上升可脱困", v.global_position.y > slope_y + 1.0)
		v.free()
		slope.free()


func _build_world() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(800.0, 2.0, 800.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)
	# row 40 / row 42：一块机坪摆在直升机脚下（真实世界由 main._spawn_helipads 摆）
	_pad = HeliPad.place(self, "ally", 0.0, 0.0)
	# 另一块摆在空地上：地面那块 StaticBody 也在 1 层，用来盯住
	# "把地形算成占用"这个坑（占用只记载具）
	_spare = HeliPad.place(self, "spare", 500.0, 500.0)


func _make_heli() -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene) \
		.instantiate() as Vehicle
	v.def_id = "vehicle_heli_transport"
	add_child(v)
	v.global_position = Vector3(0.0, 0.0, 0.0)
	return v


## 不起飞机也能断言的部分：镜头常量（V-48 的代码侧）、档位声明、键位注册
func _static_checks() -> void:
	_check("V-48 镜头常量：步行 19.0", is_equal_approx(FeelTuning.CAM_DISTANCE, 19.0))
	_check("V-48 镜头常量：驾驶 25.0", is_equal_approx(FeelTuning.CAM_VEHICLE_DISTANCE, 25.0))
	var d := VehicleDefs.get_def("vehicle_heli_transport")
	_check("V-59 货舱格 4", int(d.get("trunk", 0)) == 4)
	_check("V-59 箱当量 4", int(d.get("logi_crates", 0)) == 4)
	_check("V-55 键位已注册", NetDefs.ACTION_BITS.has("vehicle_core"))
	_check("V-58 键位已注册", NetDefs.ACTION_BITS.has("medevac_load"))
	var pad := HeliPad.nearest(Vector3.ZERO)
	_check("row 40 安全区机坪已摆", pad != null)
	if pad != null:
		_check("row 40 机坪判定：圆心在坪上", pad.contains(Vector3.ZERO))
		_check("row 40 机坪判定：坪外 1 m 不算", not pad.contains(Vector3(HeliPad.PAD_RADIUS + 1.0, 0.0, 0.0)))
		_check("row 40 停机点在坪上（空闲）", pad.contains(pad.spawn_point(), 1.0))
	# 多摆一块再撤掉，验证注册表跟着进出树走（主场景与自检共用一份静态表）
	var extra := HeliPad.place(self, "probe", 400.0, 400.0)
	_check("row 40 机坪进树后注册", HeliPad.pads().size() == 3)
	extra.free()
	_check("row 40 机坪出树后反注册", HeliPad.pads().size() == 2)
	# BUG.21：place 对同一阵营幂等，地图 / 后送按阵营查询也有统一真相源。
	var ally_pad := HeliPad.pad_for("ally")
	_check("BUG.21 pad_for() 按阵营返回机坪", ally_pad == _pad)
	_check("BUG.21 world_points() 返回真实节点 XZ",
		HeliPad.world_points().size() == 2
		and HeliPad.world_points().has(Vector2.ZERO)
		and HeliPad.world_points().has(Vector2(500.0, 500.0)))
	_check("BUG.21 地图图标取点 = world_points()",
		_same_xz(MapHud.helipad_icon_points(), HeliPad.world_points()))
	# V-63 ｜ 升降交互回归：专门钉「直升机只能升不能降」那个坑。以前下降逻辑
	# 写得好好的，可 heli_lift_down 绑在按不到的修饰键上，键盘路径从没被测过。
	_check("升降动作已注册 InputMap", InputMap.has_action("heli_lift_up")
		and InputMap.has_action("heli_lift_down"))
	_check("升降键不是裸修饰键（能真正按到）",
		_has_plain_key("heli_lift_up") and _has_plain_key("heli_lift_down"))
	_check("升降动作已接入联机按键位表", NetDefs.ACTION_BITS.has("heli_lift_up")
		and NetDefs.ACTION_BITS.has("heli_lift_down"))
	Input.action_press("heli_lift_up")
	var up := VehicleFlightX.lift_input(null, null)
	Input.action_release("heli_lift_up")
	Input.action_press("heli_lift_down")
	var down := VehicleFlightX.lift_input(null, null)
	Input.action_release("heli_lift_down")
	Input.action_press("heli_lift_up")
	Input.action_press("heli_lift_down")
	var both := VehicleFlightX.lift_input(null, null)
	Input.action_release("heli_lift_up")
	Input.action_release("heli_lift_down")
	_check("按上升动作得 +1", up > 0.9, "%.2f" % up)
	_check("按下降动作得 -1", down < -0.9, "%.2f" % down)
	_check("升降同按互相抵消（悬停）", absf(both) < 0.01, "%.2f" % both)
	_check("Player 提供 get_lift_input() 契约", _player_has_lift_input())


func _physics_process(_delta: float) -> void:
	if _v == null or _busy:
		return
	_frames += 1
	_busy = true
	match _phase:
		0: await _p_medevac()
		1: await _p_cargo()
		2: await _p_unload_patient()
		3: await _p_core_pickup()
		4: await _p_core_mount()
		5: await _p_core_unload()
		6: await _p_crash()
		_: _finish()
	_busy = false


# ---------------------------------------------------------------- V-58 装载 / 稳定

func _p_medevac() -> void:
	if _frames < SETTLE_FRAMES:
		return
	# row 40：坪上停着那台直升机 → 占用；空坪不能因为脚下有地面就算占用
	if _pad != null and _spare != null:
		_check("row 40 占用：坪上有车", _pad.occupied())
		_check("row 40 占用：地形不算占用", not _spare.occupied())
	var why: String = VehicleMedevacX.load_patient(_v, _carrier, _patient)
	_check("V-58 装载伤员成功", why == "", why)
	_check("V-58 伤员占 1 号席（跳过驾驶席）", _v.seat_of(_patient) == 1)
	_check("V-58 装载后已稳定", _patient.med.is_stabilized())
	var why2: String = VehicleMedevacX.load_patient(_v, _carrier, _patient)
	_check("V-58 重复装载被拒（已稳定）", why2.contains("稳定"), why2)
	_phase = 1


# ---------------------------------------------------------------- V-59 货舱 / 空中门禁

func _p_cargo() -> void:
	var trunk: Inventory = _v.trunk()
	for i in 4:
		VehicleItemsX.add_to(trunk, LogiItemsV2X.data_for("ammo"), 1)
	_check("V-59 装了 4 箱", LogiVehicleBridgeX.crate_count(_v) == 4)
	_check("V-59 满载判定", not LogiVehicleBridgeX.can_load(_v, "ammo", 5.0))
	# 普通手动离机已放开；空中仍禁止货舱装卸和医疗卸载。
	_pilot.lift = 1.0
	var lifted := await _wait_until(func() -> bool: return _v.altitude() > 1.0)
	_check("V-59 直升机已升空（%.1f m）" % _v.altitude(), lifted)
	var block: String = VehicleCargoX.handle_block(_v)
	_check("V-59 空中禁止装卸", block.contains("空中"), block)
	var unload_block := VehicleMedevacX.unload_patient(_v, _patient)
	_check("V-58 空中拒绝医疗卸载且伤员保留在机", unload_block.contains("空中") and _v.seat_of(_patient) >= 0)
	_pilot.lift = -1.0
	var landed := await _wait_until(func() -> bool: return _v.flight_phase() == "grounded")
	_check("V-59 重新接地", landed)
	_check("V-59 接地后可装卸", VehicleCargoX.handle_block(_v) == "")
	_phase = 2


func _p_unload_patient() -> void:
	# row 42 卸载门禁：先把直升机挪到野外（不在安全区、不在机坪），应当拒绝
	var home: Vector3 = _v.global_position
	_v.global_position = home + Vector3(300.0, 0.0, 300.0)
	await get_tree().physics_frame
	var far: String = VehicleMedevacX.unload_spot_reason(_v)
	_check("row 42 机坪 / 安全区外拒绝卸载", far.contains("不能卸载"), far)
	var blocked: String = VehicleMedevacX.unload_patient(_v, _patient)
	_check("row 42 门禁挡在卸载之前", blocked == far, blocked)
	_v.global_position = home
	await get_tree().physics_frame
	_check("row 42 回到机坪上可卸载", VehicleMedevacX.unload_spot_reason(_v) == "")
	var why: String = VehicleMedevacX.unload_patient(_v, _patient)
	_check("V-58 卸载成功", why == "", why)
	_check("V-58 卸载后稳定解除", not _patient.med.is_stabilized())
	_check("V-58 伤员已下车", _v.seat_of(_patient) < 0)
	_phase = 3


# ---------------------------------------------------------------- V-55 核心挂载

func _p_core_pickup() -> void:
	_core.gm_drop(_carrier.global_position + Vector3(0.5, 0.0, 0.0))
	var picked := await _wait_until(func() -> bool: return RustCore.carried_by(_carrier))
	_check("V-55 假人背上核心（自动拾取）", picked)
	_phase = 4


func _p_core_mount() -> void:
	var why: String = VehicleCoreMountX.start_load(_v, _carrier)
	_check("V-55 挂载读条开始", why == "", why)
	var done := await _wait_until(func() -> bool: return VehicleCoreMountX.is_mounted(_v))
	_check("V-55 挂载完成（核心上车）", done)
	var expect_y := _v.global_position.y + float(_v.def.get("height", 3.0)) + 0.55
	_check("V-55 核心摆在车顶（y 差 < 0.4 m）",
		absf(_core.global_position.y - expect_y) < 0.4,
		"core=%.1f expect=%.1f" % [_core.global_position.y, expect_y])
	_phase = 5


func _p_core_unload() -> void:
	var why: String = VehicleCoreMountX.start_unload(_v, _carrier)
	_check("V-55 卸载读条开始", why == "", why)
	var back := await _wait_until(func() -> bool: return RustCore.carried_by(_carrier))
	_check("V-55 卸下后假人重新背上（自动拾取）", back)
	# 再装一次，为坠机掉落做准备
	var why2: String = VehicleCoreMountX.start_load(_v, _carrier)
	_check("V-55 二次挂载开始", why2 == "", why2)
	var mounted := await _wait_until(func() -> bool: return VehicleCoreMountX.is_mounted(_v))
	_check("V-55 核心再次上车", mounted)
	_phase = 6


func _p_crash() -> void:
	# 把伤员也装回去，验证坠机把"机载稳定"一并解除（V-58 收口）
	_patient.med.downed = true
	_patient.global_position = _carrier.global_position + Vector3(0.5, 0.0, 0.0)
	var why: String = VehicleMedevacX.load_patient(_v, _carrier, _patient)
	_check("V-58 坠机前伤员在机", why == "", why)
	VehicleDamageX.destroy(_v)
	_check("V-55 车毁核心掉车边", _core.carrier == null
		and _core.global_position.distance_to(_v.global_position) < 6.0)
	_check("V-58 坠机弹射伤员", _v.seat_of(_patient) < 0)
	_check("V-58 坠机解除稳定（倒计时恢复）", not _patient.med.is_stabilized())
	_phase = 7


# ---------------------------------------------------------------- 工具

## 把修饰键本身当主键（KEY_SHIFT / KEY_CTRL / KEY_META / KEY_ALT）时，Godot 的
## InputEventKey 匹配要连修饰键标志一起比；按下去的事件自带那个标志，于是永远
## 匹配不上。V-63 之前 heli_lift_down 就是这么坏的：动作在表里、下降逻辑也在，
## 但键盘怎么按都给不出 -1。钉住：每个升降动作至少要有一个普通键。
func _has_plain_key(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	var modifier_codes := [4194325, 4194326, 4194327, 4194328]
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey and not modifier_codes.has((ev as InputEventKey).keycode):
			return true
	return false


## 联机下飞行层只认驾驶员的 get_lift_input()：Player 不实现这个契约就会退回
## 读服务器本机的 Input，客户端按什么键都传不上来。
func _player_has_lift_input() -> bool:
	var s := load("res://games/duckov/scripts/player.gd") as Script
	if s == null:
		return false
	for m in s.get_script_method_list():
		if str(m.get("name", "")) == "get_lift_input":
			return true
	return false


func _wait_until(pred: Callable) -> bool:
	for _i in MAX_WAIT_FRAMES:
		await get_tree().physics_frame
		if pred.call():
			return true
	return false


func _check(what: String, ok: bool, detail := "") -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s %s" % [what, "OK " if ok else "BAD", detail])


func _same_xz(a: Array[Vector2], b: Array[Vector2]) -> bool:
	if a.size() != b.size():
		return false
	for p in a:
		if not b.has(p):
			return false
	return true


func _finish() -> void:
	for k in _seen:
		_check(str(k), bool(_seen[k]))
	print("[veh-heli] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	print("[helipad-audit] 断言=%d 失败=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


# ================================================================ 测试替身

## 倒地伤员：座位契约四件套 + 医疗状态（鸭子类型，与 Player 同名同签名）
class FakePatient:
	extends CharacterBody3D
	var med := FakeMedical.new()
	var _vehicle: Vehicle = null
	var seat_index := -1

	func mount(v: Vehicle, seat: int) -> void:
		_vehicle = v
		seat_index = seat
		collision_layer = 0
		collision_mask = 0

	func dismount(out_pos: Vector3) -> void:
		_vehicle = null
		seat_index = -1
		collision_layer = 1
		collision_mask = 1
		global_position = out_pos

	func apply_seat(pos: Vector3, _heading: float, _is_driver: bool) -> void:
		global_position = pos

	func get_drive_input() -> Vector2:
		return Vector2.ZERO

	func get_vehicle() -> Vehicle:
		return _vehicle

	func is_riding() -> bool:
		return _vehicle != null

	func is_downed() -> bool:
		return med.downed

	func get_medical_state() -> FakeMedical:
		return med


## 最小医疗状态：只有 V-58 读的那几个面
class FakeMedical:
	extends RefCounted
	var downed := true
	var _stabilized := false

	func is_downed() -> bool:
		return downed

	func is_stabilized() -> bool:
		return _stabilized

	func set_stabilized(on: bool) -> void:
		_stabilized = on


## 背核心的假人：进 player 组（RustCore 的自动拾取认这个组）+ 血量契约
class FakePlayer:
	extends CharacterBody3D

	func _ready() -> void:
		collision_layer = 0
		collision_mask = 0

	func get_attributes() -> FakeAttrs:
		return FakeAttrs.new()

	func is_downed() -> bool:
		return false


class FakeAttrs:
	extends RefCounted
	func health_ratio() -> float:
		return 1.0
