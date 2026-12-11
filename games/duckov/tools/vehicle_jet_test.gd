extends Node3D
## V-65 喷气机 / 固定翼档位自检：带 `flight` 段方案的契约、十档（ORDER_ALL /
## 商店目录 / 货架 / 生成器）同步、fixed_wing 分流、三角翼占位早退，以及滑跑起飞 /
## 拉升不能原地拔起 / 失速下沉三段固定翼飞行时序。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_jet_test.tscn
##
## 和 `vehicle_flight_test.gd` 一个路子：TestDriver 替身输入直接给值，headless 可跑；
## 静态断言走 preload（不新增 class_name、不刷全局类缓存）。

## 时序阶段：A 拉升滑跑前 / B 满油门滑跑起飞 / B2 松手油门杆保持 / B3 压坡度转弯
## / C 收油门失速（V-66 Foxhole 式油门杆：松开 W 不会掉档，要按 S 才收油门）
const A_END := 40
const B_END := 280
const HOLD_END := 360
const TURN_END := 450
const MAX_FRAMES := 860

const VehicleJetX := preload("res://games/duckov/scripts/vehicle/vehicle_jet.gd")
const VehicleFlightX := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")

var _v: Vehicle = null
var _driver: TestDriver = null
var _frames := 0
var _n := 0
var _bad := 0
var _done := false
var _controls_checked := false

# 时序累积标志（"曾经发生过" 也算数，避免单帧抖动；没发生则收口判 BAD）
var _ground_alt_max := 0.0
var _max_speed := 0.0
var _ever_airborne := false
var _ever_stall := false
var _hold_stalled := false
var _turn_h0 := 0.0
var _early_bank := 0.0
## V-67 ｜ 第二台车：买完还没人上车的那台，摆在被物理解算顶起来的半空高度，
## 专门盯「无人时离地高度越阈值 → 误判失速 → 自己加速跑走」这个回归。
var _idle_v: Vehicle = null
var _idle_p0 := Vector3.ZERO
var _idle_max_speed := 0.0
var _idle_max_moved := 0.0


func _ready() -> void:
	if "--jet-map-runway-only" in OS.get_cmdline_user_args():
		set_physics_process(false)
		_controls_checked = true
		await _check_map_runway()
		_finish()
		return
	_build_world()
	_check_setup()
	_check_data_sync()
	_check_jet_layer()
	if "--jet-controls-only" in OS.get_cmdline_user_args():
		set_physics_process(false)
		_controls_checked = true
		await _check_controls()
		_finish()
		return
	_v = _make("vehicle_jet", Vector3(0.0, 0.0, 0.0))
	_driver = TestDriver.new()
	add_child(_driver)
	_v.enter(_driver, 0)
	_check_runtime()
	# V-67 ｜ 买完车刷在机坪上、还没上车的那台：故意放到 y=0.5（机坪厚度 +
	# depenetration 抬升后的高度），不挂驾驶员，整场自检里它必须一动不动。
	# 关掉它的碰撞层：两台 FLOATING 车身同时 move_and_slide 会互相 depenetration，
	# 把主角那台顶到 2.8 m 高（jet 碰撞盒 3.2 m），A 阶段「不能原地拔起」就成了
	# 假失败。这里只验「无人时不解算推力」，不需要它参与物理。
	_idle_v = _make("vehicle_jet", Vector3(600.0, 0.5, 600.0))
	_idle_v.collision_layer = 0
	_idle_v.collision_mask = 0
	_idle_p0 = _idle_v.global_position
	print("[veh-jet] V-65 喷气机 / 固定翼档位自检 start")


func _build_world() -> void:
	# 地板顶面在 y=0：离地高度射线量得到，滑跑有跑道可跑。
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1600.0, 2.0, 1600.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load("res://games/duckov/scenes/vehicle.tscn") as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


# ---------------------------------------------------------------- 契约（team-lead 验收抓手）

## 不依赖任何飞行实例的静态断言：两条契约 + 档位集合 + 十档唯一分流开关。
func _check_setup() -> void:
	# ① 喷气机必须被判为飞行器，否则 GM 刷地面、商店停 3×3 车位、UI 写"停在车位"，
	#    滑跑起飞玩法不成立。`is_flight` 只看 `def.flight` 非空 —— 这是全项目单一真源。
	_check("喷气机被识别为飞行器（落机坪而非车位）",
		VehicleShopService.is_flight("vehicle_jet"))

	# ② `flight` 段只是标记，不能塞任何数值；数值全在独立的 `jet` 字典里。
	var d := VehicleDefs.get_def("vehicle_jet")
	var jf := d.get("flight", {}) as Dictionary
	_check("jet 的 flight 段只是 fixed_wing 标记，数值在独立 jet 字典",
		jf.size() == 1 and bool(jf.get("fixed_wing", false)))
	_check("flight 段没混进 heli 数值键",
		not jf.has("climb_rate") and not jf.has("takeoff_time")
			and not jf.has("max_alt") and not jf.has("spool_lift"))

	# 顶层 fixed_wing 是 vehicle.gd 的分流开关，与 is_flight 的判定分开。
	_check("顶层 fixed_wing 分流开关为真", bool(d.get("fixed_wing", false)))
	var jet := d.get("jet", {}) as Dictionary
	_check("独立 jet 数值字典非空", not jet.is_empty())
	for k in ["rotate_speed", "stall_speed", "climb_speed", "dive_speed",
			"service_ceiling", "runway_clear", "throttle_accel"]:
		_check("jet 字典含 " + k, jet.has(k))
	_check("jet 字典不复用 heli 键名",
		not jet.has("climb_rate") and not jet.has("takeoff_time")
			and not jet.has("max_alt") and not jet.has("spool_lift"))
	# 数值自洽：失速线 < 抬轮线 < 极速；爬升率、升限、跑道净空为正。
	_check("失速 < 抬轮 < 极速",
		float(jet.get("stall_speed", 0.0)) < float(jet.get("rotate_speed", 0.0))
			and float(jet.get("rotate_speed", 0.0)) < float(d.get("speed", 0.0)))
	_check("爬升率 / 升限 / 跑道净空为正",
		float(jet.get("climb_speed", 0.0)) > 0.0
			and float(jet.get("service_ceiling", 0.0)) > 0.0
			and float(jet.get("runway_clear", 0.0)) > 0.0)

	# V-68 ｜ 交互半径必须盖过碰撞盒外沿：三角翼占位 12×9 m，玩家胶囊 0.45 m
	# 会被挡在离车心 4.95（侧面）/ 6.45（机头）m 外。沿用缺省 3.0 时
	# nearest_vehicle() 恒返回 null → 靠近不显示 E 提示、按 E 也上不了机。
	var reach := float(d.get("interact_range", VehicleDefs.INTERACT_RANGE))
	var half_box := maxf(float(d.get("length", 0.0)), float(d.get("width", 0.0))) * 0.5
	_check("V-68 交互半径盖过机身碰撞盒（靠近能上机）", reach > half_box + 0.45)

	# 档位集合：ORDER 六档不动，ORDER_ALL 末尾追加第十档。
	_check("ORDER 仍是六档", VehicleDefs.ORDER.size() == 6)
	_check("ORDER_ALL 是十档", VehicleDefs.ORDER_ALL.size() == 10)
	_check("ORDER_ALL 末位是 vehicle_jet",
		str(VehicleDefs.ORDER_ALL[VehicleDefs.ORDER_ALL.size() - 1]) == "vehicle_jet")
	_check("DEFS 含 vehicle_jet", VehicleDefs.DEFS.has("vehicle_jet"))
	_check("DEFS 与 ORDER_ALL 等长",
		VehicleDefs.DEFS.size() == VehicleDefs.ORDER_ALL.size())
	_check("jet 档位可读", not d.is_empty())

	# 分流唯一性：除 jet 外没人开 fixed_wing；飞行器白名单只有 heli + jet。
	var only_jet := true
	var other_air := false
	for id in VehicleDefs.ORDER_ALL:
		var dd := VehicleDefs.get_def(str(id))
		if str(id) != "vehicle_jet" and bool(dd.get("fixed_wing", false)):
			only_jet = false
		if str(id) not in ["vehicle_heli_transport", "vehicle_jet"] \
				and not (dd.get("flight", {}) as Dictionary).is_empty():
			other_air = true
	_check("只有 jet 开 fixed_wing 分流", only_jet)
	_check("除 heli / jet 外没有别的飞行器", not other_air)
	# VehicleFlight.is_aircraft 也要认 jet（HUD / 联机 / 登离机读数的单一真源）。
	_check("VehicleFlight.is_aircraft 认 jet", VehicleFlightX.is_aircraft(_probe(d)))


# ---------------------------------------------------------------- 十档同步（价格真源）

func _check_data_sync() -> void:
	var cat := VehicleShopService.catalog()
	_check("商店目录十款", cat.size() == 10)
	_check("商店目录含 vehicle_jet", cat.has("vehicle_jet"))
	_check("商店目录末位是 vehicle_jet",
		cat.size() > 0 and str(cat[cat.size() - 1]) == "vehicle_jet")
	_check("PRICES 报价 = 320000", VehicleShopService.price_of("vehicle_jet") == 320000)
	# 价格真源：900001 货架有 jet 条目，price_for 不该回落到服务价目表。
	_check("price_for 价格真源 = 320000",
		VehicleShopService.price_for("vehicle_jet") == 320000)

	# 货架：900001 的 vehicle_entries 十块，含 jet 且价格一致。
	var shop := ShopRegistry.by_path_id(900001)
	_check("900001 载具商人货架存在", shop != null and shop.is_vehicle_shop())
	if shop != null:
		var entries: Array = shop.vehicle_entries
		_check("900001 货架十块 vehicle_entries", entries.size() == 10)
		var jet_price := -1
		var jet_found := false
		for e in entries:
			if str(e.vehicle_id) == "vehicle_jet":
				jet_found = true
				jet_price = int(e.price)
		_check("900001 货架含 vehicle_jet", jet_found)
		_check("900001 货架 jet 价 = 320000", jet_price == 320000)
		_check("货架价 = price_for（无价格真源缺口）",
			jet_price == VehicleShopService.price_for("vehicle_jet"))

	# 生成器：VEHICLE_ORDER / VEHICLE_PRICES 与 ORDER_ALL / price_for 同步，
	# 否则下次重跑 gen_shop_data.gd 会把 jet 冲掉。
	var gen := load("res://games/duckov/tools/gen_shop_data.gd") as GDScript
	var gen_order: Array = gen.get_script_constant_map().get("VEHICLE_ORDER", [])
	var gen_prices: Dictionary = gen.get_script_constant_map().get("VEHICLE_PRICES", {})
	_check("生成器 VEHICLE_ORDER 十档", gen_order.size() == 10)
	_check("生成器含 vehicle_jet", gen_order.has("vehicle_jet"))
	_check("生成器 jet 价 = 320000", int(gen_prices.get("vehicle_jet", -1)) == 320000)
	var gen_same := gen_order.size() == cat.size()
	if gen_same:
		for i in gen_order.size():
			if str(gen_order[i]) != str(cat[i]):
				gen_same = false
	_check("生成器顺序 == 商店目录（十档对拍）", gen_same)


# ---------------------------------------------------------------- 固定翼层（静态纯函数）

func _check_jet_layer() -> void:
	var jet_def := VehicleDefs.get_def("vehicle_jet")
	var heli_def := VehicleDefs.get_def("vehicle_heli_transport")
	var car_def := VehicleDefs.get_def("vehicle_sedan")
	_check("is_fixed_wing 认 jet", VehicleJetX.is_fixed_wing(_probe(jet_def)))
	_check("is_fixed_wing 不认 heli", not VehicleJetX.is_fixed_wing(_probe(heli_def)))
	_check("is_fixed_wing 不认地面车", not VehicleJetX.is_fixed_wing(_probe(car_def)))
	# cfg 从独立 jet 字典读，带 fallback，不碰 flight 段。
	_check("cfg 读到 rotate_speed",
		is_equal_approx(VehicleJetX.cfg(_probe(jet_def), "rotate_speed", -1.0),
			float(jet_def.get("jet", {}).get("rotate_speed", -2.0))))
	_check("cfg 缺键走 fallback",
		is_equal_approx(VehicleJetX.cfg(_probe(jet_def), "__missing__", 7.0), 7.0))
	# phase 整数与 VehicleFlight.Phase 对齐（GROUNDED=0 / TAKEOFF=1 / CLIMB=2 /
	# CRUISE=3 / DESCEND=4 / TOUCHDOWN=5，见 vehicle_flight.gd:22）—— 这是 HUD /
	# 联机读数零改动复用的前提。对拍整数硬编码，不点访问 preload 脚本的 enum。
	_check("PH_GROUNDED 对齐 Phase.GROUNDED", int(_const_of("PH_GROUNDED")) == 0)
	_check("PH_CLIMB 对齐 Phase.CLIMB", int(_const_of("PH_CLIMB")) == 2)
	_check("PH_CRUISE 对齐 Phase.CRUISE", int(_const_of("PH_CRUISE")) == 3)
	_check("PH_DESCEND 对齐 Phase.DESCEND", int(_const_of("PH_DESCEND")) == 4)
	_check("PH_TOUCHDOWN 对齐 Phase.TOUCHDOWN", int(_const_of("PH_TOUCHDOWN")) == 5)


func _const_of(name: String):
	# `get_script_constant_map()` 是 GDScript 实例方法，不能通过 preload 类名直接调，
	# 跟 vehicle_shop_test.gd 一样先 load 成 GDScript 资源实例再问。
	var scr := load("res://games/duckov/scripts/vehicle/vehicle_jet.gd") as GDScript
	return scr.get_script_constant_map().get(name, -999)


## 轻量探针：只喂 `def`，不进场景树、不跑物理，给静态纯函数用。
class JetProbe:
	extends RefCounted
	var def: Dictionary = {}


func _probe(d: Dictionary) -> JetProbe:
	var p := JetProbe.new()
	p.def = d
	return p


# ---------------------------------------------------------------- 运行时（实例结构 / 分流生效）

func _check_runtime() -> void:
	_check("jet 被 is_aircraft 识别（HUD 显示高度行）", _v.is_aircraft())
	_check("jet 分流到 VehicleJet（fixed_wing 开关）", VehicleJetX.is_fixed_wing(_v))
	_check("init 生效：FLOATING 位移",
		_v.motion_mode == CharacterBody3D.MOTION_MODE_FLOATING)
	_check("init 生效：_flight 已初始化", not (_v._flight as Dictionary).is_empty())
	_check("接地初态 phase = grounded", _v.flight_phase() == "grounded")
	_check("接地初态 flight_grounded 可上车", _v.flight_grounded())
	_check("读数 can_land 返回字典不崩", _v.can_land() is Dictionary)

	# 三角翼占位早退：Body 下有几何体、有座舱盖，且绝无 heli 的 Rotor 节点。
	var body := _v._body as Node3D
	_check("外观 Body 节点存在", body != null and is_instance_valid(body))
	if body != null:
		var has_rotor := false
		for c in body.get_children():
			if str((c as Node).name) == "Rotor":
				has_rotor = true
		_check("三角翼占位建出几何体（>=8 片）", body.get_child_count() >= 8)
		_check("没套直升机 Rotor / FBX（早退生效）", not has_rotor)
	_check("座舱盖 _glass 已挂（供 VehicleFX 裂纹）",
		_v._glass != null and is_instance_valid(_v._glass))


# ---------------------------------------------------------------- 固定翼飞行时序

func _physics_process(_delta: float) -> void:
	if _done or _v == null:
		return
	_frames += 1
	# V-67 ｜ 无人车每帧都在，整场累计峰值：只要有一帧被推着加速就抓得到
	if _idle_v != null:
		_idle_max_speed = maxf(_idle_max_speed, absf(_idle_v._speed))
		_idle_max_moved = maxf(_idle_max_moved, _idle_p0.distance_to(_idle_v.global_position))

	if _frames <= A_END:
		# A：只给拉升、不给油门。直升机这里会原地拔起；jet 没到抬轮速度必须贴地。
		_driver.input = Vector2.ZERO
		_driver.lift = 1.0
		_ground_alt_max = maxf(_ground_alt_max, _v.altitude())
	elif _frames <= B_END:
		# B：推满油门连续滑跑35m，达速且前方支持面/净空足够后主动拉杆。
		_driver.input = Vector2(0.0, 1.0)
		_driver.lift = 1.0
		_max_speed = maxf(_max_speed, _v._speed)
		if _v.altitude() > 1.0:
			_ever_airborne = true
	elif _frames <= HOLD_END:
		# B2：松开 W / 松杆。Foxhole 式油门杆松手保持 —— 不掉档、不失速、继续平飞。
		_driver.input = Vector2.ZERO
		_driver.lift = 0.0
		if VehicleFlightX.stalled_now(_v):
			_hold_stalled = true
		if _frames == HOLD_END:
			_check("V-66 松开 W 油门杆保持满档", VehicleFlightX.throttle_now(_v) > 0.99)
			_check("V-66 油门保持时不失速", not _hold_stalled)
			_check("V-66 油门保持时仍在空中", _v.altitude() > 1.0)
			_turn_h0 = float(_v._heading)
	elif _frames <= TURN_END:
		# B3：按住 D。先压坡度、再按坡度转弯（不是直接甩机头）。
		_driver.input = Vector2(1.0, 0.0)
		_driver.lift = 0.0
		if _frames == HOLD_END + 3:
			_early_bank = float((_v._flight as Dictionary).get("bank", 0.0))
		if _frames == TURN_END:
			var bank := float((_v._flight as Dictionary).get("bank", 0.0))
			var dh := wrapf(float(_v._heading) - _turn_h0, -PI, PI)
			_check("V-66 D 键压右坡度（逐步建立）", bank > 0.5 and _early_bank < bank * 0.5)
			_check("V-66 压坡度后机头右转（heading 减小）", dh < -0.3)
	else:
		# C：收油门（S 拉到底再按住 = 减速板）。空速掉到 stall_speed 以下 → 失速下沉。
		_driver.input = Vector2(0.0, -1.0)
		_driver.lift = 0.0
		if _v.climb_rate() < -0.5 and VehicleFlightX.stalled_now(_v):
			_ever_stall = true

	if _frames >= MAX_FRAMES:
		_check("拉升不能原地拔起（未进 heli 状态机）%.3f" % _ground_alt_max, _ground_alt_max < 0.5)
		_check("滑跑加速堆到抬轮速度", _max_speed >= float(
			(VehicleDefs.get_def("vehicle_jet").get("jet", {}) as Dictionary)
				.get("rotate_speed", 30.0)))
		_check("滑跑到速后抬轮离地", _ever_airborne)
		_check("V-66 S 收油门到 0", VehicleFlightX.throttle_now(_v) <= 0.0)
		_check("空速不足强制失速下沉（固定翼不能悬停）", _ever_stall)
		# V-67 ｜ 买完车没人上车的那台：不自己加速 / 不位移 / 油门归零 / 不失速
		_check("V-67 无人喷气机不自己加速（峰值速度 < 0.1）", _idle_max_speed < 0.1)
		_check("V-67 无人喷气机停在停机点（位移 < 0.05 m）", _idle_max_moved < 0.05)
		_check("V-67 无人喷气机油门杆归零", VehicleFlightX.throttle_now(_idle_v) <= 0.0)
		_check("V-67 无人喷气机不误判失速", not VehicleFlightX.stalled_now(_idle_v))
		_check("V-67 无人喷气机保持接地可上车", _idle_v.flight_grounded())
		_finish()


# ---------------------------------------------------------------- 框架

func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-40s %s" % [what, "OK " if ok else "BAD"])


func _finish() -> void:
	_done = true
	set_physics_process(false)
	if not _controls_checked:
		_controls_checked = true
		await _check_controls()
	print("[veh-jet] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _tick_jet(v: Vehicle, frames: int) -> bool:
	var floor_seen := false
	for _i in frames:
		await get_tree().physics_frame
		if not v.destroyed:
			VehicleJetX.drive(v, 1.0 / 60.0)
		floor_seen = floor_seen or VehicleJetX._has_ground_collision(v)
	return floor_seen


func _control_pair(pos: Vector3, speed: float, airborne := true) -> Array:
	var v := _make("vehicle_jet", pos)
	v.set_physics_process(false)
	var d := TestDriver.new()
	add_child(d)
	v.enter(d, 0)
	v._speed = speed
	v._heading = 0.0
	v.rotation.y = 0.0
	v._flight["phase"] = 3 if airborne else 0
	v._flight["throttle"] = 1.0
	return [v, d]


func _check_controls() -> void:
	var pair := _control_pair(Vector3(-500.0, 0.001, -200.0), 30.0, false)
	var v := pair[0] as Vehicle
	var d := pair[1] as TestDriver
	v._flight["takeoff_roll"] = 40.0
	await _tick_jet(v, 40)
	_check("新操作 达速和滑跑够但未拉杆不自动起飞", v.altitude() < 0.05 and not v.destroyed)
	v._flight["takeoff_roll"] = 0.0
	d.lift = 1.0
	await _tick_jet(v, 1)
	_check("新操作 滑跑不足35m拒绝起飞", v.altitude() < 0.05)
	v._flight["takeoff_roll"] = 40.0
	await _tick_jet(v, 60)
	_check("新操作 足够滑跑到速主动拉杆可离地", v.altitude() > 2.0 and not v.destroyed)
	v.free()
	d.free()
	pair = _control_pair(Vector3(-500.0, 100.0, -200.0), 17.0)
	v = pair[0]
	d = pair[1]
	v._flight["stalled"] = true
	await _tick_jet(v, 1)
	_check("失速迟滞 17m/s未恢复不清失速", VehicleFlightX.stalled_now(v))
	v._speed = 18.5
	await _tick_jet(v, 1)
	_check("失速迟滞 超过18m/s可改出", not VehicleFlightX.stalled_now(v))
	v._speed = 15.5
	await _tick_jet(v, 1)
	_check("失速迟滞 低于16m/s重新进入", VehicleFlightX.stalled_now(v))
	v._flight["stalled"] = false
	v._speed = 40.0
	v._flight["bank"] = 0.0
	d.input = Vector2(1.0, 0.0)
	await _tick_jet(v, 18)
	var half_bank := rad_to_deg(float(v._flight["bank"]))
	await _tick_jet(v, 18)
	_check("横滚 约0.6s建立60度坡度", half_bank > 25.0 and half_bank < 35.0 and rad_to_deg(float(v._flight["bank"])) > 59.0)
	d.input = Vector2.ZERO
	await _tick_jet(v, 26)
	_check("横滚 松方向约0.43s改平", absf(float(v._flight["bank"])) < 0.01)
	v._flight["phase"] = 3
	v._flight["gamma"] = 0.0
	v.exit(d)
	var start := v.global_position
	await _tick_jet(v, 120)
	_check("无人 空中收油门仍滑翔下降且不grounded", VehicleFlightX.throttle_now(v) == 0.0
		and v.global_position.y < start.y - 3.0 and v.global_position.distance_to(start) > 20.0
		and not v.flight_grounded())
	v.free()
	d.free()
	# 回归原始安全着陆复现：0.12m / 30m/s / -0.6m/s，必须出现真实floor slide。
	pair = _control_pair(Vector3(-500.0, 0.12, -100.0), 30.0)
	v = pair[0]
	d = pair[1]
	v._flight["phase"] = 4
	v._flight["throttle"] = 0.0
	v._flight["gamma"] = -asin(0.6 / 30.0)
	d.lift = -asin(0.6 / 30.0) / deg_to_rad(22.0)
	var contacted := await _tick_jet(v, 90)
	_check("安全着陆 原始0.6m/s用例真实碰地且不早截下降", contacted and v.global_position.y < 0.01 and not v.destroyed)
	_check("安全着陆 不受伤且滑跑不自动弹回空中", is_equal_approx(v.hp, 300.0)
		and v.flight_phase() == "touchdown" and v._speed > 1.0)
	d.input = Vector2(0.0, -1.0)
	d.lift = 0.0
	await _tick_jet(v, 180)
	_check("安全着陆 S制动滑停后真实grounded", v.flight_grounded() and v._speed < 1.0 and v.global_position.y < 0.01)
	v.free()
	d.free()
	var hints := VehicleUI.flight_hints(true)
	_check("提示 固定翼说明主动拉杆且不声称悬停", "空格" in str(hints) and not "悬停" in str(hints)
		and not "自动抬轮" in str(VehicleDefs.get_def("vehicle_jet").get("prompt", "")))
	# 翼侧障碍以及前方断面，不能靠中心一条射线误判可起飞。
	pair = _control_pair(Vector3(-500.0, 0.001, 100.0), 30.0, false)
	v = pair[0]
	d = pair[1]
	var wall := _jet_box(Vector3(1.0, 2.0, 1.0), Vector3(-495.95, 1.0, 110.0))
	await get_tree().physics_frame
	_check("跑道 两翼前方障碍也拒绝起飞", not VehicleJetX._runway_clear(v, Vector3(0.0, 0.0, 1.0)))
	wall.free()
	var platform := _jet_box(Vector3(30.0, 1.0, 15.0), Vector3(-500.0, 10.0, 100.0))
	v.global_position.y = 10.501
	await get_tree().physics_frame
	_check("跑道 前方支持面断开拒绝起飞", not VehicleJetX._runway_clear(v, Vector3(0.0, 0.0, 1.0)))
	platform.free()
	var ramp := _jet_box(Vector3(50.0, 1.0, 100.0), Vector3(-500.0, 30.0, 100.0))
	ramp.rotation.x = deg_to_rad(5.0)
	v.global_position.y = 30.502
	await get_tree().physics_frame
	_check("跑道 连续5度缓坡可起飞（不是隐含1度高差门槛）", VehicleJetX._runway_clear(v, Vector3(0.0, 0.0, 1.0)))
	ramp.rotation.x = deg_to_rad(12.0)
	await get_tree().physics_frame
	_check("跑道 超过8度仍拒绝起飞", not VehicleJetX._runway_clear(v, Vector3(0.0, 0.0, 1.0)))
	ramp.free()
	v.global_position = Vector3(-500.0, 0.001, 90.0)
	var step := _jet_box(Vector3(20.0, 0.5, 10.0), Vector3(-500.0, 0.25, 110.0))
	await get_tree().physics_frame
	_check("跑道 半米直角台阶不能冒充8度连续坡", not VehicleJetX._runway_clear(v, Vector3(0.0, 0.0, 1.0)))
	step.free()
	v.free()
	d.free()


func _jet_box(size: Vector3, pos: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	var s := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	s.shape = box
	b.add_child(s)
	b.position = pos
	add_child(b)
	return b


func _check_map_runway() -> void:
	var old_save := VehicleShopService.save_enabled
	VehicleShopService.save_enabled = false
	var game := (load("res://games/duckov/scenes/main.tscn") as PackedScene).instantiate()
	add_child(game)
	for _i in 180:
		await get_tree().physics_frame
	var svc := VehicleShopService.of(get_tree())
	var mgr := game.get_node("VehicleManager") as VehicleManager
	var pads := get_tree().get_nodes_in_group("helipad")
	_check("实际地图 机坪和交付服务已生成", not pads.is_empty() and svc != null)
	for pad in pads:
		var buyer := JetBuyer.new()
		buyer.faction = pad.faction
		add_child(buyer)
		FactionDefs.assign(buyer, pad.faction)
		var inv := InventoryComponent.new()
		inv.name = "InventoryComponent"
		buyer.add_child(inv)
		inv.money = 1000000
		var pick := svc.jet_delivery(pad.faction)
		_check("实际地图 %s候选净空和支持面通过" % pad.name, not pick.is_empty())
		if pick.is_empty():
			_diagnose_delivery(pad)
			buyer.free()
			continue
		var expected: Vector3 = pick["pos"]
		var obstacle := _jet_box(Vector3(3.0, 3.0, 3.0), expected + Vector3.UP * 1.5)
		await get_tree().physics_frame
		var money := inv.money
		var count := mgr.vehicles().size()
		var rejected := svc.buy("vehicle_jet", buyer)
		_check("实际地图 %s障碍拒单不发货不扣款" % pad.name, not bool(rejected.get("ok", false))
			and inv.money == money and mgr.vehicles().size() == count)
		obstacle.free()
		await get_tree().physics_frame
		var result := svc.buy("vehicle_jet", buyer)
		_check("实际地图 %s真实buy扣款交付" % pad.name, bool(result.get("ok", false)) and inv.money == money - 320000)
		var v: Vehicle = null
		for vehicle in mgr.vehicles():
			if is_instance_valid(vehicle) and vehicle.def_id == "vehicle_jet" and vehicle.global_position.distance_to(expected) < 1.0:
				v = vehicle
		if v != null:
			v.set_physics_process(false)
			_check("实际地图 %s交付坐标与机头符合候选" % pad.name, v.global_position.distance_to(expected) < 0.01
				and absf(wrapf(v.heading() - deg_to_rad(float(pick["heading"])), -PI, PI)) < 0.001)
			var d := TestDriver.new()
			add_child(d)
			FactionDefs.assign(d, pad.faction)
			v.enter(d, 0)
			d.input = Vector2(0.0, 1.0)
			d.lift = 1.0
			await _tick_jet(v, 360)
			_check("实际地图 %s交付后W与空格可真实起飞" % pad.name, not v.destroyed and v.altitude() > 1.0)
			print("    · map_delivery pad=%s pos=%s heading=%.1f actual=%s altitude=%.3f speed=%.3f roll=%.3f phase=%s hp=%.1f" % [
				pad.name, str(expected), float(pick["heading"]), str(v.global_position), v.altitude(), v.speed(),
				float(v._flight.get("takeoff_roll", 0.0)), v.flight_phase(), v.hp])
			mgr.despawn_vehicle(v)
			d.free()
		else:
			_check("实际地图 交付车实体存在", false)
		buyer.free()
	VehicleShopService.save_enabled = old_save


class JetBuyer:
	extends Node3D
	var faction := ""


func _diagnose_delivery(pad: Node3D) -> void:
	var probe := _make("vehicle_jet", pad.global_position)
	probe.set_physics_process(false)
	probe.collision_layer = 0
	probe.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(9.0, 3.2, 12.0)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = 1
	query.margin = 0.0
	var offsets: Array[Vector2] = []
	for x in range(-60, 61, 10):
		for z in range(-60, 61, 10):
			var offset := Vector2(float(x), float(z))
			if offset.length() <= 60.0:
				offsets.append(offset)
	offsets.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.length_squared() < b.length_squared())
	for offset in offsets:
		var base := _map_ground(probe, pad.global_position + Vector3(offset.x, 0.0, offset.y))
		if not base.is_finite():
			continue
		for angle in range(0, 360, 15):
			for rise in [0.02, 0.12, 0.22, 0.32, 0.42, 0.52]:
				var candidate: Vector3 = base + Vector3.UP * float(rise)
				query.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(angle))), candidate + Vector3.UP * 1.6)
				var hits := probe.get_world_3d().direct_space_state.intersect_shape(query, 4)
				if offset == Vector2.ZERO and angle == 15:
					var names: Array[String] = []
					for hit in hits:
						names.append(str((hit["collider"] as Node).name))
					print("    · delivery_shape pad=%s rise=%.2f hits=%s" % [pad.name, rise, str(names)])
				if not hits.is_empty():
					continue
				if _map_corridor(probe, candidate, angle):
					print("    · delivery_candidate pad=%s offset=%s pos=%s heading=%d distance=%.3f" % [
						pad.name, str(offset), str(candidate), angle, offset.length()])
					probe.free()
					return
	print("    · delivery_candidate pad=%s bounded60m_none=true" % pad.name)
	probe.free()

func _map_ground(v: Vehicle, at: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 50.0, at + Vector3.DOWN * 100.0)
	q.exclude = [v.get_rid()]
	var hit := v.get_world_3d().direct_space_state.intersect_ray(q)
	return Vector3(at.x, (hit["position"] as Vector3).y + 0.001, at.z) if not hit.is_empty() else Vector3.INF


func _map_corridor(v: Vehicle, start: Vector3, angle: int) -> bool:
	var h := deg_to_rad(float(angle))
	var fwd := Vector3(sin(h), 0.0, cos(h))
	v._heading = h
	v.rotation.y = h
	for along in range(0, 36, 5):
		var at := _map_ground(v, start + fwd * float(along))
		if not at.is_finite():
			return false
		v.global_position = at
		if not VehicleJetX._runway_clear(v, fwd):
			return false
	return true


func _map_runway_diagnostics(v: Vehicle) -> void:
	var reasons := {}
	var space := v.get_world_3d().direct_space_state
	for angle in range(0, 360, 15):
		var fwd := Vector3(sin(deg_to_rad(float(angle))), 0.0, cos(deg_to_rad(float(angle))))
		var reason := "clear"
		for side in [-1.0, 0.0, 1.0]:
			var p: Vector3 = v.global_position + Vector3(fwd.z, 0.0, -fwd.x) * 4.05 * float(side)
			var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.6, p + Vector3.UP * 0.6 + fwd * 24.0)
			q.exclude = [v.get_rid()]
			var hit := space.intersect_ray(q)
			if not hit.is_empty():
				reason = "obstacle:" + str((hit["collider"] as Node).name)
				break
			for along in [0.0, 0.5, 1.0]:
				var at: Vector3 = p + fwd * 24.0 * float(along)
				q = PhysicsRayQueryParameters3D.create(at + Vector3.UP, at + Vector3.DOWN)
				q.exclude = [v.get_rid()]
				hit = space.intersect_ray(q)
				if hit.is_empty():
					reason = "support_missing"
				elif (hit["normal"] as Vector3).y < cos(deg_to_rad(8.0)):
					reason = "slope_gt8"
				elif absf((hit["position"] as Vector3).y - v.global_position.y) > 0.4:
					reason = "height_change_gt0.4"
				if reason != "clear":
					break
			if reason != "clear":
				break
		reasons[reason] = int(reasons.get(reason, 0)) + 1
	print("    · map_runway_diagnostics origin=%s initial24m=%s" % [str(v.global_position), str(reasons)])
