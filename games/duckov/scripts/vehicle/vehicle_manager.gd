class_name VehicleManager
extends Node
## 载具的登记处与交互入口：E 上下车 / Z 座位 / X 后备箱 / G 补给。
## 规则与 origin/Warducks 的 VehicleHandler 对齐：
##   * 按 E 自动寻位（司机位优先、余位递补）；
##   * 按 Z 只认指定座位，被占就明确拒绝，不静默改坐别的座；
##   * 骑乘中按 Z 换席要过速度门（F3），司机↔炮手优先；
##   * 车上的人也能装卸后备箱，但必须停车 + 每次 1.5s 读条，受击打断（V-32）；
##   * 补给读条（加油 2s / 维修 3s / 补弹 3s）会被移动打断。

const VEHICLE_SCENE := preload("res://games/duckov/scenes/vehicle.tscn")
## 乙线模块（preload，不依赖全局类缓存）
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleCoreMount := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")
const VehicleMedevac := preload("res://games/duckov/scripts/vehicle/vehicle_medevac.gd")
const VehicleHitch := preload("res://games/duckov/scripts/vehicle/vehicle_hitch.gd")
const RustCoreX := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")

## 玩家 E 分流时靠这个组找到载具管理器（见 Player._try_interact）。
const GROUP := "vehicle_manager"

static func of(tree: SceneTree) -> VehicleManager:
	if tree == null:
		return null
	return tree.get_first_node_in_group(GROUP) as VehicleManager

func _ready() -> void:
	add_to_group(GROUP)

## F3 换席的速度门（m/s）：车还在这个速度以上就不许在车里挪窝（方案 §4.2）。
## "瘫了"的车（见 V-25 的 `Vehicle.is_immobile()`）不受这条限制，换座逃生走得通。
const SEAT_SWAP_SPEED := 0.5

signal prompt_changed(text: String)
signal supply_changed(text: String, ratio: float)

## 用 Node 而不是 Player：载具不硬依赖角色脚本，测试里可以用替身驾驶员
var player: Node = null
var ui: VehicleUI = null

var _vehicles: Array[Vehicle] = []
var _seat_cursor := 0
var _supply_kind := ""
## V-35：这次加油用哪种油桶（普通 / 高辛烷）；抽油读完后要接着换注的那桶
var _supply_can := ""
var _supply_chain := ""
var _supply_timer := 0.0
var _supply_total := 0.0
var _supply_vehicle: Vehicle = null
## 正在补给的那个人。联机下场上不止一个人会按 G，补给状态得跟着人走，
## 否则 A 的读条会被 B 的移动打断。
var _supply_player: Node = null
var _prompt := ""
var _supply_text := ""
## 运行时刷的车给可读唯一名（V-61）：`@Vehicle@N` 里的 `@` 过不了客户端的
## setName 消毒，镜像按名字对齐会对不上。
static var _name_seq := 0
## 一次性提示（"行驶中不能换座"之类）的驻留倒计时：没有它，_tick_supply 会在
## 下一帧就把刚写进去的提示清成空串，屏幕上只剩一帧闪一下。
var _supply_hold := 0.0


func spawn(def_id: String, pos: Vector3, heading_deg := 0.0, node_name := "") -> Vehicle:
	var v := VEHICLE_SCENE.instantiate() as Vehicle
	if v == null:
		return null
	v.def_id = def_id
	v.start_heading_degrees = heading_deg
	# BUG.20 ｜ 进树之前定名：联机镜像按稳定名对齐，add_child 后改名会把
	# 同一台车在名册里认成两台。
	if node_name == "":
		v.name = "Vehicle_%d" % _name_seq
		_name_seq += 1
	else:
		v.name = node_name
	get_parent().add_child(v)
	v.global_position = pos
	_vehicles.append(v)
	return v


## 联机补车：客户端按主机同步包里的稳定节点名起镜像（V-61），
## 名字对齐之后 20 Hz 位姿包 / 座位表 / 飞行读数才能一直对上。
func spawn_named(def_id: String, pos: Vector3, yaw_deg := 0.0,
		nm := "") -> Vehicle:
	if nm != "":
		var found := find_by_name(nm)
		var existing := found as Vehicle
		if existing != null:
			# 权威名册里同一台车再次到达：只更新位姿，保留实例和它的视觉树。
			existing.global_position = pos
			existing.start_heading_degrees = yaw_deg
			existing._heading = deg_to_rad(yaw_deg)
			existing.rotation.y = existing._heading
			return existing
	return spawn(def_id, pos, yaw_deg, nm)


## BUG.20 ｜ 全量名册的稳定节点名查询；Node 返回类型便于 NetService 直接持有。
func find_by_name(nm: String) -> Node:
	if nm == "":
		return null
	for v in _vehicles:
		if v == null or not is_instance_valid(v) or v.is_queued_for_deletion():
			continue
		if str(v.name) == nm:
			return v as Node
	return null


## BUG.20 ｜ 父 agent 的 `_cli_vehicle_roster` 直接调用此入口。
## 只转发到 Vehicle 的唯一显隐入口，不建节点、不重建视觉、不改场景树。
func set_vehicle_visible(v, on: bool) -> void:
	var n := v as Node
	if n == null or n == self or not is_instance_valid(n) \
			or n.is_queued_for_deletion():
		return
	if n.has_method("set_vehicle_visible"):
		n.call("set_vehicle_visible", on)
	elif n.visible != on:
		n.visible = on


## BUG.20 ｜ 按名字显隐的薄封装，和全量名册 API 保持同一套去重语义。
func set_named_vehicle_visible(nm: String, on: bool) -> bool:
	var v := find_by_name(nm)
	if v == null:
		return false
	set_vehicle_visible(v, on)
	return true


func vehicles() -> Array[Vehicle]:
	return _vehicles


## GM / 测试用：把场上所有车一次清掉。玩家正开着的那辆先请下来，
## 然后整个数组清空——只按组 queue_free 会在 manager 里留下失效引用。
func despawn_all() -> int:
	var n := 0
	for i in range(_vehicles.size() - 1, -1, -1):
		var v := _vehicles[i] as Vehicle
		if v == null or not is_instance_valid(v):
			_vehicles.remove_at(i)
			continue
		if v.is_queued_for_deletion():
			_vehicles.remove_at(i)
			continue
		if player != null and v.seat_of(player) >= 0:
			v.exit(player)
		_vehicles.remove_at(i)
		v.queue_free()
		n += 1
	return n


## V-61 ｜ 精确删一台车（net_service 清客户端镜像用；GM 也用得上）。
## 返回是否真的删了（重复删 / 外来的节点返回 false）。
func despawn_vehicle(v: Vehicle) -> bool:
	if v == null or not is_instance_valid(v) or v.is_queued_for_deletion():
		return false
	var idx := _vehicles.find(v)
	if idx < 0:
		return false
	# 先从名册摘掉：重复删 / despawn_all 交错时不会再看见这台车。
	_vehicles.remove_at(idx)
	if player != null and v.seat_of(player) >= 0:
		v.exit(player)
	v.queue_free()
	return true


## 交互半径内最近的一辆车（残骸不算）
func nearest_vehicle(who: Node = null) -> Vehicle:
	if who == null:
		who = player
	if who == null or not (who is Node3D):
		return null
	var best: Vehicle = null
	var best_d := INF
	var from := who as Node3D
	if from == null:
		return null
	for v in _vehicles:
		if v == null or not is_instance_valid(v) or v.destroyed:
			continue
		var d := v.global_position.distance_to(from.global_position)
		# 半径按车取：多功能战车这类长车身，交互半径在档位表里放宽（4.2）
		var reach := float(v.def.get("interact_range", VehicleDefs.INTERACT_RANGE))
		if d <= reach and d < best_d:
			best_d = d
			best = v
	return best


## 载具按键跟角色一样在物理帧收：E/Z/X/G 的边沿由 `PlayerNetInput.poll()`
## 每个物理帧重算一次，放到渲染帧读会在掉帧时把整下按键吞掉
## （表现就是"车边按 E 有时有反应、有时完全没反应"）。
func _physics_process(delta: float) -> void:
	var svc := NetService.of(get_tree())
	if svc == null:
		# 没有联机服务（工具场景 / 自检）：还是原来那一个人，行为不变
		if player == null:
			return
		_tick_one(delta, player, true, true)
		return
	# 权威侧：每个"跑逻辑"的替身各自处理一遍按键。PUPPET 不算 ——
	# 客户端的上下车由服务器下发座位表反过来摆，本地按 E 只会摆出一个假的座位。
	# BUG.23：纯客户端连 LOCAL 也不能本地改 `_vehicle` / `_seats`；按键照常
	# 随 `_srv_input` 上报，服务器替身重放出唯一的权威登车 / 换座 / 下车。
	var authoritative := NetDefs.simulates(svc.role)
	for p in svc.avatar_list():
		if p == null or not is_instance_valid(p) or p.net_role == NetDefs.Avatar.PUPPET:
			continue
		_tick_one(delta, p, p.net_role == NetDefs.Avatar.LOCAL, authoritative)


func _tick_one(delta: float, who: Node, is_local: bool, allow_seat_actions := true) -> void:
	_tick_supply(delta)
	# P 手册打开时，本机玩家不再触发上下车 / 换座 / 后备箱等载具按键；
	# 驾驶输入由 Player.get_drive_input() 归零，联机中车会自然滑行减速。
	if is_local and UiGuard.manual_open():
		return
	var riding: Vehicle = who.get_vehicle()
	var near := nearest_vehicle(who)
	_handle_keys(who, riding, near, allow_seat_actions)
	# 提示只给本机那个人看：把 12 个替身的提示都往同一条 HUD 上写会闪成一团
	if is_local:
		_update_prompt(who, riding, near)


func _handle_keys(who: Node, riding: Vehicle, near: Vehicle,
		allow_seat_actions := true) -> void:
	if who.just_pressed("vehicle_interact"):
		# BUG.62：物理 E 同时绑 interact / vehicle_interact，两套分发原本同帧
		# 独立跑会抢单（开搜刮 + 上车 / 设施点被车吞）。这里向 player 的单一
		# 仲裁表 _e_candidate() 让位：只有「这一下 E 归载具（riding / vehicle /
		# 无更高优先目标）」时才执行上下车；unload / search / logi / pickup /
		# rescue / closed 一律让回 player._try_interact()。动态调用避免
		# VehicleManager→Player 的编译期依赖（C1），工具场景 who 无该方法时降级。
		# BUG.62 r2 / net_mp：仲裁只在 A 链这一帧「也」有 interact 意图时才做 ——
		# 真实物理 E 同时置位两个 action 才需要抢单裁决；单独按 vehicle_interact
		# （自检 / 直发输入 / 网络只上报 BTN_VEHICLE，见 mp_smoke.gd 的 _press_key）
		# 时 A 链根本不跑，E 必须归载具，否则上车 / 换座 / 下车整条座位链会被
		# 让位检查吞掉（net_mp 79/11 阻断项）。
		# 11/18 P0：这里**绝不能**用 just_pressed("interact")。PlayerNetInput.just()
		# 带「一次按下只兑现一次」的 _edge 闩，而 VehicleManager._physics_process
		# 与 Player._physics_process 是两条独立回调，服务器上动态生成的 PROXY
		# 顺序还不固定。谁先读谁就把 E 的上升沿吃掉，另一侧 `_just("interact")`
		# 恒为 false —— 表现为「按 E 完全没反应」。改用不消费边沿的 is_pressed()
		# 只读 held 位：语义仍是「这一下物理 E 是否也置位 interact」，但不抢边沿。
		var interact_also_down := false
		if who.has_method("is_pressed"):
			interact_also_down = bool(who.call("is_pressed", "interact"))
		else:
			interact_also_down = Input.is_action_pressed("interact")
		if interact_also_down and who.has_method("_e_candidate"):
			var c := str(who.call("_e_candidate"))
			if c != "" and c != "riding" and c != "vehicle":
				return
		# BUG.23：非权威侧只上报意图，座位只认服务器回执。
		if not allow_seat_actions:
			pass
		elif riding != null:
			riding.exit(who)
		elif near != null:
			# 商人摊前让位：车库里车位贴着柜台，摊前按 E 是交易不是上车
			var wp := who as Node3D
			if wp != null and ShopMerchant.within_reach(wp.global_position,
					ShopMerchant.COUNTER_RADIUS):
				return
			near.enter(who)
	if who.just_pressed("vehicle_seat") and allow_seat_actions:
		if riding != null:
			_try_swap_seat(who, riding)
		elif near != null:
			# 选座是显式意图：指定的座位被占就拒绝，不静默换一个
			var idx := _seat_cursor % near.seat_count()
			if near.enter(who, idx) < 0:
				_supply_text = "座位 %d 已占用" % idx
			_seat_cursor += 1
	if who.just_pressed("vehicle_trunk"):
		if ui != null and ui.is_trunk_open():
			ui.close_trunk()
		elif riding != null:
			# V-32：乘员也能装卸了，但车得先停住（每次搬运还有 1.5s 读条，见 VehicleCargo）
			var why := VehicleCargo.handle_block(riding)
			if why != "":
				_say_supply(why)
			elif not riding.has_trunk():
				_say_supply("这辆车没有后备箱")
			elif ui != null:
				ui.open_trunk(riding)
		elif near != null and near.has_trunk() and ui != null:
			ui.open_trunk(near)
	if who.just_pressed("vehicle_supply"):
		_start_supply(riding if riding != null else near, who)
	if who.just_pressed("vehicle_core"):
		_handle_core_key(who, riding, near)
	if who.just_pressed("medevac_load"):
		_handle_medevac_key(who, riding, near)
	if who.just_pressed("vehicle_hitch"):
		# V-39 拖挂只在驾驶位有意义：绞盘装在车上，人走着拉不动一台车
		if riding == null:
			_say_supply("要开车才能拖挂（K）")
		elif riding.towing() != null:
			riding.unhitch()
			_say_supply("已解除拖挂")
		else:
			var tow := _nearest_towable(riding)
			if tow == null:
				_say_supply("10 m 内没有可拖的车（要瘫痪或残骸，且车里没人）")
			else:
				var r: Dictionary = riding.hitch(tow)
				_say_supply("已挂上拖绳，跟车走；再按 K 解挂" if bool(r.get("ok", false))
					else str(r.get("why", "挂不上")))


## 附近最近的可拖目标（V-39）：瘫车 / 残骸、车里没人、不在拖挂状态里。
func _nearest_towable(tower: Vehicle) -> Vehicle:
	var best: Vehicle = null
	var best_d := VehicleHitch.TOW_RANGE
	for v in vehicles():
		if v == null or not is_instance_valid(v) or v == tower:
			continue
		if not VehicleHitch.towable(v) or VehicleHitch.towed_by(v) != null \
				or VehicleHitch.towing(v) != null:
			continue
		if v.rider_count() > 0:
			continue
		var d: float = tower.global_position.distance_to(v.global_position)
		if d < best_d:
			best_d = d
			best = v
	return best


## V-55 ｜ H 键：背着核心 + 旁边停着车 → 挂载；车顶有核心 → 卸下。
## 只在步行时有效（坐在车里没有"搬运"这个动作）。
func _handle_core_key(who: Node, riding: Vehicle, near: Vehicle) -> void:
	if riding != null:
		_say_supply("下车后再搬运核心")
		return
	if near == null:
		return
	if RustCoreX.carried_by(who):
		var why := VehicleCoreMount.start_load(near, who)
		_say_supply(why if why != "" else "挂载核心…")
	else:
		var why2 := VehicleCoreMount.start_unload(near, who)
		_say_supply(why2 if why2 != "" else "卸下核心…")


## V-58 ｜ J 键：旁边接地直升机上有伤员 → 卸下第一个；2 m 内有倒地队友 → 装载。
func _handle_medevac_key(who: Node, riding: Vehicle, near: Vehicle) -> void:
	if riding != null:
		_say_supply("下车后再装卸伤员")
		return
	if near == null or not near.is_aircraft():
		return
	# 先试卸载：机上有倒地 / 稳定的伤员就卸第一个
	for i in range(1, near.seat_count()):
		var p := near.rider_at(i) as Node
		if p != null and is_instance_valid(p) and p.has_method("is_downed") \
				and bool(p.call("is_downed")):
			var why := VehicleMedevac.unload_patient(near, p)
			_say_supply(why if why != "" else "伤员已卸下")
			return
	# 再试装载：2 m 内最近的倒地队友
	var patient := _nearest_downed_ally(who)
	if patient == null:
		_say_supply("附近没有倒地的队友")
		return
	var why2 := VehicleMedevac.load_patient(near, who, patient)
	_say_supply(why2 if why2 != "" else "伤员装载中…")


## 2 m 内最近的倒地己方（V-58 装载目标）
func _nearest_downed_ally(who: Node) -> Node:
	if who == null or not (who is Node3D):
		return null
	var tree := get_tree()
	if tree == null:
		return null
	var best: Node = null
	var best_d := 2.0
	var from := who as Node3D
	for p in tree.get_nodes_in_group("player"):
		var n := p as Node
		if n == null or n == who or not is_instance_valid(n):
			continue
		if not n.has_method("is_downed") or not bool(n.call("is_downed")):
			continue
		var n3 := n as Node3D
		if n3 == null:
			continue
		var d := from.global_position.distance_to(n3.global_position)
		if d < best_d:
			best_d = d
			best = n
	return best


# ---------------------------------------------------------------- F3 换席（V-24）

## 骑乘中按 Z：过速度门 → 挑目标席 → swap_seat。
## swap_seat 已经保证"目标有人拒绝 / 失败回原座 / 不把人甩车外"，这里不重复做。
## 瘫了的车（V-25 `Vehicle.is_immobile()`）不受速度门限制：开不动的车得让人挪窝逃生。
func _try_swap_seat(who: Node, riding: Vehicle) -> void:
	if riding.speed() >= SEAT_SWAP_SPEED and not riding.is_immobile():
		_say_supply("行驶中不能换座（停车后再按 Z）")
		return
	var target := _pick_swap_target(who, riding)
	if target < 0:
		_say_supply("没有空座位")
		return
	if not riding.swap_seat(who, target):
		_say_supply("座位 %d 已占用" % target)


## 司机 ↔ 炮手优先：换席的意义就是挪到能操挂点的那个位子。
## 没有空炮手席（或本人就是炮手）再退化成"从当前座位往后找第一个空座"。
func _pick_swap_target(who: Node, riding: Vehicle) -> int:
	var n := riding.seat_count()
	if n <= 1:
		return -1
	# 座位号以车为准：乘员契约没要求 get_seat_index（TestDriver 就没有）
	var cur := riding.seat_of(who)
	if riding.seat_role(cur) != VehicleDefs.ROLE_GUNNER:
		var gunner := riding.first_free_seat_with_role(VehicleDefs.ROLE_GUNNER)
		if gunner >= 0:
			return gunner
	for step in n:
		var t := (cur + step + 1) % n
		if t != cur and riding.is_seat_free(t):
			return t
	return -1


## 一次性提示：写进 _supply_text 并推给 HUD（UI 会亮 1.2s，见 VehicleUI）。
func _say_supply(text: String) -> void:
	_supply_text = text
	_supply_hold = 1.2
	supply_changed.emit(text, 0.0)


func _update_prompt(who: Node, riding: Vehicle, near: Vehicle) -> void:
	var text := ""
	# 摊前不抢提示：车位贴着柜台时，HUD 这一行要让给"按 E 交易 / 开车库"
	var on_merchant := who is Node3D \
		and ShopMerchant.within_reach((who as Node3D).global_position,
			ShopMerchant.COUNTER_RADIUS)
	if riding != null:
		text = "%s  E 下车" % riding.def_name()
		if riding.seat_count() > 1:
			text += "  Z 换座"
		# V-25：瘫车一定要让人看见还能挪窝和下车 —— 不然会以为自己被困死了
		if riding.is_immobile():
			text += "  车已瘫痪（可换座 / 下车）"
		if riding.is_gripped():
			text += "  瞄准中（左键打车炮）"
		elif riding.has_hardpoint() \
				and riding.seat_can(riding.seat_of(who), VehicleDefs.CAP_HARDPOINT):
			text += "  按住右键瞄准"
		# V-22：工程师席可车内维修（读条在 vehicle_engineer.gd，按 V）
		if riding.seat_can(riding.seat_of(who), VehicleDefs.CAP_REPAIR_INSIDE):
			text += "  V 车内维修"
	elif near != null and not on_merchant:
		text = near.prompt_text()
		if near.seat_count() > 1:
			text += "  Z 选座"
		text += "  G 补给"
		# V-55 ｜ 核心搬运提示：背着核心 → 挂载；车顶有核心 → 卸下
		if RustCoreX.carried_by(who):
			text += "  H 挂载核心"
		elif VehicleCoreMount.is_mounted(near):
			text += "  H 卸下核心"
		# V-58 ｜ 伤员装卸提示
		if near.is_aircraft() and near.flight_grounded():
			if VehicleMedevac.patient_count(near) > 0:
				text += "  B 卸伤员"
			elif _nearest_downed_ally(who) != null:
				text += "  B 装伤员"
	if text != _prompt:
		_prompt = text
		prompt_changed.emit(text)


# ---------------------------------------------------------------- 补给读条

func _start_supply(v: Vehicle, who: Node) -> void:
	if v == null or _supply_kind != "" or who == null:
		return
	# 同一个人正在车内维修（vehicle_engineer.gd）：两条读条都走 supply_changed，别互相覆盖
	if _engineer_busy(who):
		_say_supply("正在车内维修")
		return
	var inv0 := VehicleItems.pack_of(who)
	if inv0 == null:
		return
	var inv := VehicleItems.pack_of(who)
	var fuel_max := float(v.def.get("fuel_max", 1000.0))
	var hp_max := float(v.def.get("hp_max", 100.0))
	# V-35：挑一桶油箱现在收的油（有油只收同类；见底什么都收）
	var can := VehicleFuel.pick_can(v, inv)
	if v.fuel < fuel_max and can != "":
		_supply_kind = "fuel"
		_supply_can = can
		_supply_total = VehicleDefs.REFUEL_TIME
	elif v.hp < hp_max and inv.count_of_id(VehicleItems.ID_REPAIR_KIT) > 0:
		_supply_kind = "repair"
		_supply_total = VehicleDefs.REPAIR_TIME
	elif v.has_hardpoint() and inv.count_of_id(VehicleItems.ID_AMMO_BOX) > 0 \
			and (v.hardpoint_ammo() < v.hardpoint_mag_size()
				or VehicleCargo.bay_room(v) > 0):
		_supply_kind = "ammo"
		_supply_total = VehicleDefs.REARM_TIME
	elif VehicleFuel.wants_siphon(v, inv):
		# 手里只有别的油：先抽干旧油（防"兑一桶高辛烷白嫖整箱加成"），抽完自动接着换注
		_supply_kind = "siphon"
		_supply_chain = VehicleFuel.switch_can(v, inv)
		_supply_total = maxf(VehiclePartsX.num("siphon_time", v.def_id), 0.05)
	else:
		return
	_supply_timer = _supply_total
	_supply_vehicle = v
	_supply_player = who


func _tick_supply(delta: float) -> void:
	if _supply_kind == "":
		# 一次性提示正在驻留：先让它把时间走完，别下一帧就抹掉
		if _supply_hold > 0.0:
			_supply_hold -= delta
			return
		if _supply_text != "":
			_supply_text = ""
			supply_changed.emit("", 0.0)
		return
	var v := _supply_vehicle
	var who := _supply_player
	if who == null or not is_instance_valid(who):
		_clear_supply("补给中断")
		return
	if v == null or not is_instance_valid(v) or v.destroyed:
		_clear_supply("补给中断")
		return
	# 移动（人走 / 车动）会打断读条
	if absf(float(who.get_speed())) > 0.4:
		_clear_supply("补给被打断")
		return
	_supply_timer -= delta
	var labels := {"fuel": "加油", "repair": "维修", "ammo": "补充车载弹药", "siphon": "抽油"}
	var label: String = str(labels[_supply_kind])
	_supply_text = "%s %d%%" % [label, int(roundf(100.0 * (1.0 - _supply_timer / _supply_total)))]
	supply_changed.emit(_supply_text, clampf(1.0 - _supply_timer / _supply_total, 0.0, 1.0))
	if _supply_timer <= 0.0:
		_complete_supply(v)


func _complete_supply(v: Vehicle) -> void:
	var inv := VehicleItems.pack_of(_supply_player)
	match _supply_kind:
		"fuel":
			if VehicleItems.consume_id(inv, _supply_can, 1) > 0:
				var t := VehicleFuel.item_type(_supply_can)
				var got := v.refuel_with(VehicleDefs.JERRYCAN_FUEL, t)
				_supply_text = "加油 +%.0f（%s）" % [got, VehicleFuel.type_name(t)]
		"repair":
			if VehicleItems.consume_id(inv, VehicleItems.ID_REPAIR_KIT, 1) > 0:
				var got := v.repair(VehicleDefs.REPAIR_KIT_HP)
				_supply_text = "维修 +%.0f" % got
		"ammo":
			_supply_text = _complete_rearm(v, inv)
		"siphon":
			_supply_text = _complete_siphon(v, inv)
		_:
			_supply_text = ""
	_supply_kind = ""
	_supply_vehicle = null
	supply_changed.emit(_supply_text, 1.0)
	# V-35：抽干之后直接接一条加油读条（换注新油），不用再按一次 G
	var chain := _supply_chain
	_supply_chain = ""
	if chain != "" and is_instance_valid(v) and not v.destroyed \
			and VehicleFuel.can_accept(v, VehicleFuel.item_type(chain)) \
			and inv != null and inv.count_of_id(chain) > 0:
		_supply_kind = "fuel"
		_supply_can = chain
		_supply_total = VehicleDefs.REFUEL_TIME
		_supply_timer = _supply_total
		_supply_vehicle = v


## 挂在本节点下的车内维修（vehicle_engineer.gd，鸭子类型找 `is_busy`）是否正在给这个人读条
func _engineer_busy(who: Node) -> bool:
	for c in get_children():
		if c.has_method("is_busy") and c.has_method("repair_once") and bool(c.call("is_busy", who)):
			return true
	return false


func _clear_supply(msg: String) -> void:
	_supply_kind = ""
	_supply_chain = ""
	_supply_vehicle = null
	_supply_player = null
	_supply_text = msg
	supply_changed.emit(msg, 0.0)


## V-31 补弹：弹药箱先进专属弹槽，再由弹槽续进弹仓（挂点只从弹槽取弹）。
## 弹槽满了就不吃背包里的箱子，只用弹槽现有的备弹把弹仓续满；
## 没有弹槽的档位（表里把 ammo_slots 配成 0）退回旧路：一箱直接塞弹仓、按余量夹。
func _complete_rearm(v: Vehicle, inv: Inventory) -> String:
	if not VehicleCargo.has_bay(v):
		if VehicleItems.consume_id(inv, VehicleItems.ID_AMMO_BOX, 1) <= 0:
			return ""
		return "车载弹药 +%d" % v.reload_hardpoint(VehicleDefs.AMMO_BOX_ROUNDS)
	var boxes := VehicleCargo.deposit_box(v, inv, 1) if VehicleCargo.bay_room(v) > 0 else 0
	var got := VehicleCargo.feed_hardpoint(v)
	return "车载弹药 +%d（弹槽 +%d 箱，备弹 %d）" % [got, boxes, v.hardpoint_reserve()]


## V-35 抽油：油箱抽干，抽出来的油按整桶装回背包（同类油桶，零头和装不下的倒掉）
func _complete_siphon(v: Vehicle, inv: Inventory) -> String:
	var t := VehicleFuel.type_of(v)
	var drained := v.siphon()
	var cans := int(floorf(drained / VehicleDefs.JERRYCAN_FUEL))
	var back := 0
	if cans > 0:
		back = cans - VehicleItems.add_to(inv, VehicleItems.by_id(VehicleFuel.can_id(t)), cans)
	return "已抽干%s %.0f（回收 %d 桶），可以换油了" % [VehicleFuel.type_name(t), drained, back]
