class_name VehicleCrew
extends RefCounted
## 载具乘员层（V-05 分层）：座位表、上下车、席位契约、挂点权限。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。**状态仍然挂在车身上**
## （`v._seats` / `v.def` / `v.destroyed`），这里只搬走"怎么判定、怎么摆人"，
## 没搬走"存在哪" —— 这样分层不动任何外部调用点，也不用把车拆成几个互相
## 持有引用的子节点。
##
## 档位侧的席位声明（`seat_role` / `seat_can` / `has_role`）留在 `vehicle.gd`，
## 这一层通过 `v.seat_role(i)` 之类的实例方法去问，不复制一份。

## 乘客坐在车体上的额外高度
## 座位高度：取车高的 ~72%，人看起来是"坐在车里"（上半身露出车顶），
## 而不是站在车顶上冲浪。占位车体没有内饰，这个高度视觉上最像驾驶姿态。
const SEAT_UP := 0.72
const FleetDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
## 下车时往车门方向挪开的距离
const EXIT_SIDE := 1.3

## V-23 车长席要借的 AID.2 设施：目标标记与 `vehicle_autogun.gd` 走同一套
## （空间哈希找候选 -> 阵营判敌我 -> 静态层射线判遮挡），不另起一套"找敌人"。
## 用 `preload` 而不是全局类名，理由同 `vehicle.gd`：不依赖 `.godot` 的类缓存。
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")


# ---------------------------------------------------------------- 座位契约

## 鸭子类型座位契约（V-04 文档化）。
##
## `Vehicle` 只认方法，不认类型 —— 乘员可以是 `Player`，也可以是
## `tools/test_driver.gd` 那种替身。headless 的驾驶测试全靠这个：
## 没有替身驾驶员，六档驾驶就没有可断言的输入源。
##
## **必选**四条（缺一条就上不了车，`enter()` 直接拒绝并报错）：
##   mount(vehicle, seat)                  上车，自己关掉碰撞（位置交给车驱动）
##   dismount(out_pos)                     下车到门边，自己恢复碰撞
##   apply_seat(pos, heading, is_driver)   每帧被车按在座位锚点上
##   get_drive_input() -> Vector2          驾驶输入（只有司机席会被读）
##
## **可选**两条（没有就用车这边的默认值，见 `role_of()` / `can_fire()`）：
##   get_role() -> String                  自己的席位角色；缺省问车的席位表
##   can_fire() -> bool                    自己能不能开火；缺省按"司机禁火"算
##
## 四条必选方法的签名不许改。想加能力就走可选方法，别动必选的。
const SEAT_CONTRACT: Array[String] = [
	"mount", "dismount", "apply_seat", "get_drive_input",
]


## V-04 加固：上车前先把必选方法查一遍。少一个就拒绝 + 报错，
## 免得车开到一半才在某次 `apply_seat()` 上空指针炸掉 —— 那种崩溃
## 在联机下会长成"客户端随机掉线"，查起来极贵。
static func fulfills_seat_contract(p: Node) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	for m in SEAT_CONTRACT:
		if not p.has_method(m):
			return false
	return true


# ---------------------------------------------------------------- 座位表

## `_ready()` 里按档位的座位数把座位表铺开（全空）
static func init_seats(v) -> void:
	v._seats.resize(v.seat_count())
	for i in v._seats.size():
		v._seats[i] = null


static func rider_count(v) -> int:
	var n := 0
	for s in v._seats:
		if s != null and is_instance_valid(s):
			n += 1
	return n


static func is_full(v) -> bool:
	return rider_count(v) >= v.seat_count()


static func is_seat_free(v, index: int) -> bool:
	if index < 0 or index >= v._seats.size():
		return false
	var s := v._seats[index] as Node
	return s == null or not is_instance_valid(s)


## 自动寻位：司机位优先、余位递补；全满返回 -1
static func first_free_seat(v) -> int:
	for i in v._seats.size():
		if is_seat_free(v, i):
			return i
	return -1


## 第一个"该角色且空着"的席位；没有返回 -1（V-26 自动副驾按这个补位）
static func first_free_seat_with_role(v, role: String) -> int:
	for i in v._seats.size():
		if is_seat_free(v, i) and v.seat_role(i) == role:
			return i
	return -1


static func seat_of(v, player: Node) -> int:
	if player == null:
		return -1
	for i in v._seats.size():
		if v._seats[i] == player:
			return i
	return -1


static func has_rider(v, player: Node) -> bool:
	return seat_of(v, player) >= 0


static func rider_at(v, index: int) -> Node:
	if index < 0 or index >= v._seats.size():
		return null
	return v._seats[index] as Node


# ---------------------------------------------------------------- 上下车

## seat < 0 = 自动寻位；成功返回座号，失败返回 -1
static func enter(v, player: Node, seat := -1) -> int:
	if player == null or v.destroyed:
		return -1
	# V-04 加固：契约不全的乘员直接挡在门外，别等每帧 apply_seat 时才炸
	if not fulfills_seat_contract(player):
		push_error("[vehicle] %s 没实现座位契约 %s，拒绝上车"
			% [player.name, str(SEAT_CONTRACT)])
		return -1
	# BUG.50 ｜ net_id 与席位一一对应：同一个人不许占两格。旧实现只查目标格
	# 空不空，显式指定座位的路径（GM / 换座 / 工具）能把一个人塞进两格，
	# `seat_net_ids()` 于是广播重复 net_id，客户端 `net_apply_seats()` 会对
	# 同一个替身 mount 两次，表现为「第二人上不去 / 乘客数对不上」。
	if seat_of(v, player) >= 0:
		return -1
	if seat < 0:
		seat = first_free_seat(v)
	if seat < 0 or not is_seat_free(v, seat):
		return -1
	v._seats[seat] = player
	player.mount(v, seat)
	# V-23：坐进车长席就把视野加成挂到这个人身上
	_commander_on_seat(v, seat, player)
	v.rider_changed.emit(v)
	return seat


static func exit(v, player: Node, manual := false) -> bool:
	var i := seat_of(v, player)
	if i < 0:
		return false
	var out := manual_exit_pos(v, player, i) if manual else door_pos(v, i)
	if out == Vector3.INF:
		return false
	var inherited: Vector3 = v.velocity
	# 实际物理零速也必须保留；FLOATING顶墙/顶棚仍可能残留请求velocity。
	if bool(v._exit_motion_sampled):
		inherited = v._exit_motion_velocity
	elif Vector2(inherited.x, inherited.z).length() < 0.01 and absf(v._speed) > 0.01:
		inherited.x = sin(float(v._heading)) * float(v._speed)
		inherited.z = cos(float(v._heading)) * float(v._speed)
	v._seats[i] = null
	# V-23：车长下车 → 视野加成与目标标记一起停掉
	_commander_off_seat(v, player)
	if manual and player.has_method("get_medical_state"):
		var medical = player.call("get_medical_state")
		if medical != null and medical.has_method("set_stabilized"):
			medical.call("set_stabilized", false)
	if manual and player.has_method("dismount_vehicle_motion"):
		player.call("dismount_vehicle_motion", out, inherited)
	else:
		player.dismount(out)
	v.rider_changed.emit(v)
	return true


## 只手动离车寻找侧面净空；空中保留席位高度，不把人传送到地面。
static func manual_exit_pos(v, player: Node, index: int) -> Vector3:
	var anchor: Vector3 = seat_anchor(v, index)
	var side := -1.0 if index % 2 == 0 else 1.0
	var hull := FleetDefs.hull_size(v.def)
	var x := maxf(absf(anchor.x) + EXIT_SIDE, hull.x * 0.5 + 0.65)
	var z := hull.z * 0.5 + 0.65
	for offset in [Vector3(side * x, anchor.y, anchor.z), Vector3(-side * x, anchor.y, anchor.z),
			Vector3(0.0, anchor.y, -z), Vector3(0.0, anchor.y, z)]:
		var out: Vector3 = v.to_global(offset)
		if not v.is_aircraft() or v.flight_grounded():
			out.y = v.global_position.y + 0.15
		if not player.has_method("vehicle_exit_clear") or bool(player.call("vehicle_exit_clear", out)):
			return out
	return Vector3.INF


## 载具冲击的统一入口：沿用Health的权威/免疫/医疗死亡链。
static func apply_vehicle_trauma(rider: Node, amount: float) -> bool:
	if rider == null or not is_instance_valid(rider) or amount <= 0.0:
		return false
	if rider.has_method("receive_vehicle_impact"):
		return bool(rider.call("receive_vehicle_impact", amount))
	if not rider.has_method("get_attributes"):
		return false
	var attrs = rider.call("get_attributes")
	if attrs == null or attrs.health == null:
		return false
	var info := DamageInfo.new()
	info.damage_value = amount
	info.damage_type = DamageInfo.DamageType.REAL
	info.ignore_armor = true
	# BUG.43 复修 ② ｜ 走 fallback 的乘员（没有 receive_vehicle_impact）同样要
	# 跳过安全区 / 阵营裁决，否则母基地里销毁载具的创伤仍是 0。
	info.ignore_raid_rules = true
	return bool(attrs.health.hurt(info))


## 换座：先下车再上目标座；目标座被占要坐回原座，不能把人丢在车外
static func swap_seat(v, player: Node, target: int) -> bool:
	var from := seat_of(v, player)
	if from < 0 or target == from:
		return false
	if target < 0 or target >= v.seat_count() or not is_seat_free(v, target):
		return false
	exit(v, player)
	if enter(v, player, target) < 0:
		enter(v, player, from)
		return false
	return true


## 把车上所有人弹下车（损毁时用）。不逐人发 `rider_changed` ——
## 车没了是一次性事件，由 `destroy()` 统一发一次。
static func eject_all(v) -> void:
	for i in v._seats.size():
		var p := v._seats[i] as Node
		if p == null or not is_instance_valid(p):
			continue
		v._seats[i] = null
		# V-23：车没了，车长的加成与标记跟着一起没
		if p.has_meta(META_VIEW_BONUS):
			p.remove_meta(META_VIEW_BONUS)
		p.dismount(door_pos(v, i))
	_clear_mark(v)


# ---------------------------------------------------------------- 锚点

## 座位锚点（车体局部坐标）：0 = 司机，1 = 副驾，2.. = 后排
static func seat_anchor(v, index: int) -> Vector3:
	return VehicleDefs.seat_anchor(v.def, index)


## 车门旁的下车点（世界坐标）：往门那侧横挪 EXIT_SIDE，落回地面高度
static func door_pos(v, index: int) -> Vector3:
	var side := -1.0 if (index % 2 == 0) else 1.0
	var out: Vector3 = v.to_global(seat_anchor(v, index) + Vector3(side * EXIT_SIDE, 0.0, 0.0))
	out.y = v.global_position.y + 0.15
	return out


## 每帧把乘员按在各自的座位锚点上
static func update_riders(v) -> void:
	for i in v._seats.size():
		var p := v._seats[i] as Node
		if p == null or not is_instance_valid(p):
			continue
		p.apply_seat(v.to_global(seat_anchor(v, i)), v._heading, i == 0)
	# V-23：车长席的目标标记每帧在这里走一次（没有车长席的车直接返回）
	_commander_tick(v)


# ---------------------------------------------------------------- 角色 / 权限

## 可选契约 `get_role()`：乘员自己说了算，没说就问席位表。
## 非乘员（不在车上）返回空串。
static func role_of(v, player: Node) -> String:
	if player != null and player.has_method("get_role"):
		return str(player.call("get_role"))
	var i := seat_of(v, player)
	return v.seat_role(i) if i >= 0 else ""


## 可选契约 `can_fire()`：乘员自己说了算；没说就按席位表算 ——
## 司机一律禁火（握方向盘的手不握枪），`no_rider_fire` 档位（摩托）全员禁火。
static func can_fire(v, player: Node) -> bool:
	if player != null and player.has_method("can_fire"):
		return bool(player.call("can_fire"))
	var i := seat_of(v, player)
	if i < 0:
		return false
	if bool(v.def.get("no_rider_fire", false)):
		return false
	return v.seat_role(i) != VehicleDefs.ROLE_DRIVER


## V-21：按角色查，不再硬编码 `seat == 1` —— 挂点归 gunner 席，
## 权限从 `vehicle_defs.gd` 的席位表来，改席位表就改权限，不用碰这里。
## 驾驶员禁火的规则在 `can_fire()` / `player.gd` 那条，跟这条是两件事。
static func can_operate_hardpoint(v, player: Node) -> bool:
	if not v.has_hardpoint() or v.destroyed:
		return false
	var i := seat_of(v, player)
	return i >= 0 and v.seat_can(i, VehicleDefs.CAP_HARDPOINT)


# ---------------------------------------------------------------- 车长席（V-23）

## 车长角色。⚠ 现在它只活在 `VehicleCrew` 这一层：`vehicle_defs.gd` 的席位表
## 还停在 V-03 的六座声明上，没有 commander 这一格（装甲车 6 座：司机 / 炮手 /
## 工程师 / 载员 ×3）。等 V-03 把席位表扩到 7 座、车长独立成座，把下面那张
## `COMMANDER_SEATS` 并进 `defs["seats"]` 即可 —— `commander_seat()` 优先认
## 席位表里声明的 commander，overlay 表自动退场，下面这些函数一个字都不用改。
const ROLE_COMMANDER := "commander"

## 车长席（overlay）：def_id -> 座号。装甲车 3 号席（载员舱前排右侧、紧挨驾驶员
## 背后那一侧）暂作车长席 —— 载员舱里视野最好的位置，也是 E3 全回转炮塔下
## "车长看、炮手打"这个分工能站住的位置。
## ⚠ 过渡写法：V-03 扩表后整表删除（见 `ROLE_COMMANDER` 的注）。
const COMMANDER_SEATS := {"vehicle_apc": 3}

## 视野加成：车长在座时**车长本人**吃到的视野 / 侦测倍率。
## 出厂值 1.25 —— 装甲车 `vision_mul` 是六档里最低的 0.75（车体闷、观察窗窄），
## 车长带观瞄把它拉回 0.75 × 1.25 ≈ 0.94：仍然低于步行基准 1.0，
## "坐在铁壳子里看不远"这个代价不抹掉，只是不再那么瞎。
const VIEW_BONUS := 1.25
## 目标标记：搜索半径（米）。与 V-26 自动副驾的 `RANGE` 同一个口径 ——
## 车组的两双眼睛（自动副驾 / 车长）看一样远，不用记两套数。
const MARK_RANGE := 60.0
## 标记保持时长（秒）：够炮手把枪转过去打一个点射；短到目标脱离接触会自己掉。
## 量级对齐 `AiPerception` 的 forgetTime（敌人忘掉你也是几秒这个量级）。
const MARK_DURATION := 6.0
## 重新扫描标记的间隔（秒）：2 Hz，跟 `AiWorld` 的思考预算同一个量级。
const MARK_SCAN_INTERVAL := 0.5
## 遮挡射线：眼高 / 瞄准点高度 + 只打关卡静态层（bit0），
## 三个数都跟 `vehicle_autogun.gd` / `AiPerception` 的同名常量一致。
const MARK_EYE_H := 1.15
const MARK_AIM_H := 1.0
const MARK_LOS_MASK := 1

## 视野加成写在乘员身上的 meta 名（HUD / 瞄准按 `view_bonus_of()` 查）
const META_VIEW_BONUS := "commander_view_bonus"
## 标记状态挂在车身上（meta），随车一起消失，不用另外清字典
const META_MARK := "commander_mark"

## 运行期可覆盖：读 `data/tuning/vehicle_crew.tres`（数值编辑器里叫"载具车组"）。
## 表里没有这张表 / 没有这个键就按上面的 const 出厂值跑 —— 同 `VehicleParts` 的模式。
## 改完 .tres 调 `VehicleCrew.reload()`（数值编辑器的"应用到数据"也走这里）。
const CREW_TABLE := "vehicle_crew"
const CREW_DIR := "res://games/duckov/data/tuning"

static var _tuning: TuningTable = null


static func reload() -> void:
	_tuning = null


static func crew_table() -> TuningTable:
	if _tuning != null:
		return _tuning
	var path := "%s/%s.tres" % [CREW_DIR, CREW_TABLE]
	var t: TuningTable = null
	if ResourceLoader.exists(path):
		t = load(path) as TuningTable
	if t == null:
		t = TuningTable.new()
		t.title = "载具车组"
	_tuning = t
	return _tuning


## 一个车长数值：优先 tuning 表（def_id 覆盖 -> 全局 defaults），没有就回出厂值。
static func crew_num(key: String, def_id: String, fallback: float) -> float:
	var m := crew_table().merged(def_id, -1, "")
	if m.has(key):
		return float(m[key])
	return fallback


## 这台车的车长席座号；这台车没有车长席返回 -1。
## 先看席位表有没有声明 commander（V-03 扩表后走这条），再看 overlay 表。
static func commander_seat(v) -> int:
	if v == null or not is_instance_valid(v):
		return -1
	var n := int(v.seat_count())
	for i in n:
		if v.seat_role(i) == ROLE_COMMANDER:
			return i
	var idx := int(COMMANDER_SEATS.get(str(v.get("def_id")), -1))
	return idx if (idx >= 0 and idx < n) else -1


## 这台车有没有车长席（V-23 只给装甲车）
static func has_commander_seat(v) -> bool:
	return commander_seat(v) >= 0


static func is_commander_seat(v, index: int) -> bool:
	return index >= 0 and index == commander_seat(v)


## 这个人是不是车长。座号优先（他正坐在车长席上），不在车上就看他自己报的
## 角色（可选契约 `get_role()`）—— 未来真 commander 席位接入后这条也成立。
static func is_commander(v, player: Node) -> bool:
	if v == null or player == null or not is_instance_valid(player):
		return false
	var i := seat_of(v, player)
	if i >= 0:
		return i == commander_seat(v)
	return role_of(v, player) == ROLE_COMMANDER


## 车上的车长（车长席空着 / 这台车没车长席 → null）
static func commander_of(v) -> Node:
	var i := commander_seat(v)
	return rider_at(v, i) if i >= 0 else null


## 视野 / 侦测加成倍率：车长在座且车没毁 → `VIEW_BONUS`（可被 tuning 覆盖），
## 否则 1.0（不打折也不加分）。HUD / 瞄准按这个数缩放视野圈或标记距离。
static func commander_view_bonus(v) -> float:
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")):
		return 1.0
	var p := commander_of(v)
	if p == null or not is_instance_valid(p):
		return 1.0
	return crew_num("commander_view_bonus", str(v.get("def_id")), VIEW_BONUS)


## 某个人当前吃到的视野加成（入座时写在他身上的 meta；没坐过车长席就是 1.0）。
## 之所以写人身上：加成跟着人走，他一下车加成立刻消失，不用每帧反查座号。
static func view_bonus_of(player: Node) -> float:
	if player == null or not is_instance_valid(player):
		return 1.0
	return float(player.get_meta(META_VIEW_BONUS, 1.0))


## 车长标记的那个敌人（没标记 / 标记过期 / 目标没了 → null）
static func marked_target(v) -> Node:
	var s := _mark_state(v)
	if int(s.get("target_id", 0)) == 0:
		return null
	if float(s.get("until", 0.0)) <= _now():
		return null
	var n := instance_from_id(int(s["target_id"])) as Node
	if n == null or not is_instance_valid(n):
		return null
	return n


## 标记最后所在的位置（目标没了也留着，够炮手朝那个点压一梭子）
static func mark_position(v) -> Vector3:
	return _mark_state(v).get("pos", Vector3.ZERO) as Vector3


## 标记还剩几秒（没标记 = 0）
static func mark_remaining(v) -> float:
	return maxf(float(_mark_state(v).get("until", 0.0)) - _now(), 0.0)


## 给 HUD / 瞄准用的一张表：{target, pos, left}。没标记就是空字典。
static func commander_mark(v) -> Dictionary:
	var t := marked_target(v)
	if t == null:
		return {}
	var n := t as Node3D
	return {
		"target": t,
		"pos": n.global_position if n != null else mark_position(v),
		"left": mark_remaining(v),
	}


# ---------------------------------------------------------------- 车长席 · 启停

## 入座（V-23 启）：坐进车长席 → 把视野倍率写到他身上。
static func _commander_on_seat(v, index: int, player: Node) -> void:
	if player == null or not is_instance_valid(player):
		return
	if index != commander_seat(v):
		return
	player.set_meta(META_VIEW_BONUS,
		crew_num("commander_view_bonus", str(v.get("def_id")), VIEW_BONUS))


## 离座（V-23 停）：车长下车 → 加成与标记一起清掉，不留残留状态。
static func _commander_off_seat(v, player: Node) -> void:
	if player == null or not is_instance_valid(player):
		return
	if player.has_meta(META_VIEW_BONUS):
		player.remove_meta(META_VIEW_BONUS)
		_clear_mark(v)


static func _clear_mark(v) -> void:
	if v != null and is_instance_valid(v) and v.has_meta(META_MARK):
		v.remove_meta(META_MARK)


static func _mark_state(v) -> Dictionary:
	if v == null or not is_instance_valid(v) or not v.has_meta(META_MARK):
		return {}
	return v.get_meta(META_MARK) as Dictionary


static func _set_mark_state(v, s: Dictionary) -> void:
	v.set_meta(META_MARK, s)


## 每帧一次（挂在 `update_riders()` 尾巴上，这样不用动 `vehicle.gd`）：
## 车长席有人 → 按 `MARK_SCAN_INTERVAL` 扫一次最近的敌方目标并刷新标记；
## 没人 / 车毁 → 标记清掉。没有车长席的车（摩托/轿车/…）这里直接返回。
static func _commander_tick(v) -> void:
	var seat := commander_seat(v)
	if seat < 0:
		return
	if bool(v.get("destroyed")):
		_clear_mark(v)
		return
	var p := rider_at(v, seat)
	if p == null or not is_instance_valid(p):
		_clear_mark(v)
		return
	var now := _now()
	var s := _mark_state(v)
	if float(s.get("next_scan", 0.0)) > now:
		return
	s["next_scan"] = now + MARK_SCAN_INTERVAL
	var t := _pick_mark_target(v)
	if t == null or not is_instance_valid(t):
		# 扫不到人：标记到点就掉，不续期（"看不见了"就是看不见了）
		if float(s.get("until", 0.0)) <= now:
			s.erase("target_id")
			s.erase("pos")
			s.erase("until")
	else:
		s["target_id"] = t.get_instance_id()
		s["pos"] = (t as Node3D).global_position
		s["until"] = now + crew_num("commander_mark_duration",
			str(v.get("def_id")), MARK_DURATION)
	_set_mark_state(v, s)


## 联机客户端：座位表下发后把视野加成摆到人身上（标记只在权威侧算）。
static func _commander_sync_net(v) -> void:
	var seat := commander_seat(v)
	var mul := crew_num("commander_view_bonus", str(v.get("def_id")), VIEW_BONUS)
	for i in v._seats.size():
		var r := v._seats[i] as Node
		if r == null or not is_instance_valid(r):
			continue
		if i == seat and not bool(v.get("destroyed")):
			r.set_meta(META_VIEW_BONUS, mul)
		elif r.has_meta(META_VIEW_BONUS):
			r.remove_meta(META_VIEW_BONUS)


# ---------------------------------------------------------------- 车长席 · 找目标

## 最近的**可见敌方**目标（照抄 `vehicle_autogun.gd` 的 `_pick_target`：
## 候选 -> 阵营 -> 遮挡 -> 最近），只是半径 / 时长换成车长的口径。
static func _pick_mark_target(v) -> Node3D:
	var did := str(v.get("def_id"))
	var rng := crew_num("commander_mark_range", did, MARK_RANGE)
	var mine := _crew_faction(v)
	var me := (v as Node3D).global_position
	var best: Node3D = null
	var best_d := rng * rng
	for u in _mark_candidates(v, rng):
		var n := u as Node3D
		if n == null or not is_instance_valid(n) or _is_gone(n):
			continue
		if not FactionDefs.is_hostile(mine, FactionDefs.faction_of(n)):
			continue
		var d := me.distance_squared_to(n.global_position)
		if d >= best_d:
			continue
		if not _mark_los(v as Node3D, n):
			continue
		best = n
		best_d = d
	return best


## 候选：有 AiWorld 就走 16 m 空间哈希，没有就按 `faction_*` 组扫（同 autogun）。
static func _mark_candidates(v, rng: float) -> Array:
	var w := AiWorldScript.of()
	if w != null and w.has_method("neighbors"):
		return w.call("neighbors", v.global_position, rng, "") as Array
	var out: Array = []
	for f in FactionDefs.factions():
		for n in (v as Node).get_tree().get_nodes_in_group("faction_%s" % f):
			if is_instance_valid(n) and not out.has(n):
				out.append(n)
	return out


## 我方阵营取车上的乘员（玩家恒为 ally）；车上没人按 ally 算（同 autogun）
static func _crew_faction(v) -> String:
	for i in int(v.seat_count()):
		var r := rider_at(v, i)
		if r == null or not is_instance_valid(r):
			continue
		var f := FactionDefs.faction_of(r)
		if f != "":
			return f
	return FactionDefs.ALLY


## 遮挡：眼高 → 目标胸高，只打关卡静态层（同 `AiPerception.has_los`）
static func _mark_los(v: Node3D, target: Node3D) -> bool:
	var world := v.get_world_3d()
	if world == null:
		return true
	var from := v.global_position + Vector3(0.0, MARK_EYE_H, 0.0)
	var to := target.global_position + Vector3(0.0, MARK_AIM_H, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, MARK_LOS_MASK)
	var ex: Array[RID] = []
	if v is CollisionObject3D:
		ex.append((v as CollisionObject3D).get_rid())
	q.exclude = ex
	return world.direct_space_state.intersect_ray(q).is_empty()


static func _is_gone(n: Node) -> bool:
	if n.has_method("is_dead"):
		return bool(n.call("is_dead"))
	if "alive" in n:
		return not bool(n.get("alive"))
	return false


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001


# ---------------------------------------------------------------- 联机

## 座位表下发：0 = 空着，其余是那一格上的人的 net_id。
## 只发 net_id —— 座位是"谁坐在哪"这一件事，客户端按 id 找回自己的替身即可。
static func seat_net_ids(v) -> Array:
	var out: Array = []
	for s in v._seats:
		var p := s as Player
		out.append(p.net_id if p != null and is_instance_valid(p) else 0)
	return out


## 客户端按服务器的座位表摆人。上车这件事本身是权威的（谁挤进哪个座由服务器定），
## 所以这里只做"把人放到座位上"的表现，不碰核心装车这类会改世界的动作。
##
## `seq` 是服务器座位事件序号（BUG.23）：`-1` 表示不携带序号的老包 / 本地调用，
## 只在车辆实例上记录最后应用的序号，供 HUD 与门禁读取。
static func net_apply_seats(v, ids: Array, seq := -1) -> void:
	var svc := NetService.current
	# BUG.43 ｜ 终态闸门：已销毁的车不接受任何座位表，无论是新包、旧包、
	# 迟到的可靠事件还是重连后的补发。所有席位一律按「空」落地，
	# 第二遍也不挂人 —— 这是「掉线重连不还原已销毁载具上的乘员」的落点。
	var terminal: bool = "destroyed" in v and bool(v.get("destroyed"))
	for i in v._seats.size():
		var want := 0 if terminal else (int(ids[i]) if i < ids.size() else 0)
		var cur := v._seats[i] as Node
		if cur != null and not is_instance_valid(cur):
			v._seats[i] = null
			cur = null
		# BUG.43：终态车无条件清座，不能用 net_id 比较。非 Player 替身 /
		# net_id 尚未回填的晚到替身 cur_id 恒为 0，与「空席 want=0」相等时
		# 会被旧的 continue 跳过 —— 人就永远挂在已销毁的车上。
		if terminal:
			if cur != null:
				v._seats[i] = null
				cur.dismount(cur.global_position)
			continue
		var cur_id := (cur as Player).net_id if cur is Player else 0
		# BUG 11.19：空席(want=0)不能靠 net_id 比较跳过 —— net_id 尚未回填的
		# 替身 cur_id 恒为 0，与空席相等会被跳过，人就永远挂在 _seats[] 里，
		# 之后 vehicle.gd:_update_riders() 每帧 apply_seat 与重力互写 = Z 轴鬼畜跳动。
		if want != 0 and cur_id == want:
			continue
		if cur != null:
			v._seats[i] = null
			cur.dismount(cur.global_position)
	# 第二遍再上人：换座时先把旧座腾干净，免得同一个人被 mount 两次
	# BUG.43：终态车整段跳过，任何 net_id 都不得重新 mount 到残骸上。
	if not terminal:
		for i in v._seats.size():
			var want := int(ids[i]) if i < ids.size() else 0
			if want == 0 or v._seats[i] != null or svc == null:
				continue
			var p := svc.avatar(want)
			if p == null or not fulfills_seat_contract(p):
				continue
			v._seats[i] = p
			p.net_mount(v, i)
	# V-23：客户端不重算标记，但视野加成要跟着座位表摆到对的人身上
	_commander_sync_net(v)
	if seq >= 0:
		v.net_seat_seq = seq
	v.net_seat_apply_count += 1
