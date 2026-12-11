class_name LogiTransport
extends RefCounted
## 运输（第 4 环）：徒步 / 自驾 / NPC 托运 三档的容量与价格。
##
## 前四环里只有这一段的东西**不在 LogiService 账本上**——它在玩家背包和后
## 备箱里，那是玩家自己的东西。本文件是这一段的唯一规则来源：
##   · 徒步：一趟最多背 `foot_slots` 个单位（六类物资合计）；
##   · 自驾：后备箱每格装 `trunk_per_slot` 个，总上限 = 格数 × 每格；
##   · 托运：起步价 + 单位 × 距离 × 雾系数，锈雾越浓越贵（S2 的咬合点）。
##
## 为什么要有徒步上限：没有它，"多跑几趟"永远是最优解，车队就没意义了。
## 有了它，一条 8 格背包装不下据点一轮的消耗，玩家才有理由去找车。
##
## 战地分（出口）也放在这里算：后勤**不新增胜利条件**，只给金币和经验
## 两个出口（经济文档 §7.3），不引入第三种货币。


## 徒步一趟能背多少个单位（六类物资合计，不是按种类各算一份）
static func foot_limit() -> int:
	return maxi(LogiDefs.int_num("transport", "foot_slots", 8), 0)


## 某个背包（或后备箱）里现在装了多少单位后勤物资。
static func carried(pack: Inventory) -> int:
	if pack == null:
		return 0
	var n := 0
	for k in LogiDefs.KINDS:
		n += LogiItems.count_of(pack, k)
	return n


## 徒步还能再背多少。搬运类操作的统一夹子——**取货、采集都过这一道**，
## 否则上限只在 UI 里生效，绕过面板照样能一趟搬空。
static func foot_room(pack: Inventory) -> int:
	return maxi(foot_limit() - carried(pack), 0)


# ---------------------------------------------------------------- 自驾

## 后备箱容量（格数 × 每格装几个）。没有后备箱的车给 0。
static func trunk_limit(v: Vehicle) -> int:
	if v == null or not v.has_trunk():
		return 0
	return maxi(int(float(v.trunk_slots()) * LogiDefs.num("transport", "trunk_per_slot", 3.0)), 0)


static func trunk_carried(v: Vehicle) -> int:
	if v == null or not v.has_trunk():
		return 0
	return carried(v.trunk())


static func trunk_room(v: Vehicle) -> int:
	return maxi(trunk_limit(v) - trunk_carried(v), 0)


## 形态 × 载具档位（S-50）：长材塞不进越野车、液体只有面包车能拉。
## 0 = 拒装；0~1 = 打折（后备箱按这个倍折算有效格数，不是扣东西）。
static func trunk_room_for(v: Vehicle, kind: String) -> int:
	if v == null:
		return 0
	var fit := LogiDefs.form_mult(kind, v.trunk_slots())
	if fit <= 0.0:
		return 0
	var eff := int(floorf(float(trunk_limit(v)) * fit))
	return maxi(eff - trunk_carried(v), 0)


## 装车的门禁：人要站在车边（默认 8 m）。隔着一栋楼往车里塞货说不过去。
## `at` 传 Vector3.INF 表示"调用方已经在别处验过了"（自检 / 脚本搬运）。
static func in_load_range(v: Vehicle, at: Vector3, reach := 8.0) -> bool:
	if v == null or at == Vector3.INF:
		return v != null
	return v.global_position.distance_to(at) <= reach + 0.001


## 背包 → 后备箱。返回搬上去的个数（受后备箱余量 + 格子堆叠两道夹）。
static func load_trunk(v: Vehicle, pack: Inventory, kind: String, amount: int,
		at := Vector3.INF) -> int:
	if v == null or pack == null or amount <= 0:
		return 0
	if not in_load_range(v, at):
		return 0
	# 形态拒装（S-50）：拒了就是 0，不吞玩家的东西
	if not LogiDefs.form_fits(kind, v.trunk_slots()):
		return 0
	var trunk := v.trunk()
	if trunk == null:
		return 0
	var want := mini(amount, LogiItems.count_of(pack, kind))
	want = mini(want, trunk_room_for(v, kind))
	want = mini(want, LogiItems.room_for(trunk, kind))
	if want <= 0:
		return 0
	var used := LogiItems.consume(pack, kind, want)
	if used <= 0:
		return 0
	# 后备箱没全装下：塞回背包，别让它凭空蒸发
	var left := LogiItems.add_to(trunk, kind, used)
	if left > 0:
		LogiItems.add_to(pack, kind, left)
		return used - left
	return used


## 后备箱 → 背包。下车搬最后一段路时用，所以还要过徒步上限这一道。
static func unload_trunk(v: Vehicle, pack: Inventory, kind: String, amount: int,
		at := Vector3.INF) -> int:
	if v == null or pack == null or amount <= 0:
		return 0
	if not in_load_range(v, at):
		return 0
	var trunk := v.trunk()
	if trunk == null:
		return 0
	var want := mini(amount, LogiItems.count_of(trunk, kind))
	want = mini(want, foot_room(pack))
	want = mini(want, LogiItems.room_for(pack, kind))
	if want <= 0:
		return 0
	var used := LogiItems.consume(trunk, kind, want)
	if used <= 0:
		return 0
	var left := LogiItems.add_to(pack, kind, used)
	if left > 0:
		LogiItems.add_to(trunk, kind, left)
		return used - left
	return used


## 附近能装货的车（8 m 内、没报废、有后备箱）。没有返回 null。
## 面板用它在仓库界面上开"装车 / 卸车"两个按钮——车停够近才给操作，
## 免得出现"隔着一栋楼往车里塞货"。
static func nearest_vehicle(at: Vector3, reach := 8.0) -> Vehicle:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var best: Vehicle = null
	var bd := reach
	for n in tree.get_nodes_in_group("vehicle"):
		var v := n as Vehicle
		if v == null or not is_instance_valid(v):
			continue
		if not v.has_trunk() or v.destroyed:
			continue
		var d := at.distance_to(v.global_position)
		if d <= bd:
			bd = d
			best = v
	return best


# ---------------------------------------------------------------- 托运

## 托运价：起步价 + 单位 × 距离 × 雾系数。
## 雾系数 = 1 → 全程无雾按起步价那段算；= fog_mult → 全程穿雾。
## 走 `RustFog.path_fog_ratio` 沿线采样，所以"绕开雾"是真的能省钱的。
static func haul_price(from: Vector3, to: Vector3, units: int) -> float:
	if units <= 0:
		return 0.0
	var d := from.distance_to(to)
	var fog := clampf(RustFog.path_fog_ratio(from, to,
		LogiDefs.int_num("transport", "fog_samples", 16)), 0.0, 1.0)
	var mult := 1.0 + (LogiDefs.num("transport", "fog_mult", 1.8) - 1.0) * fog
	return LogiDefs.num("transport", "haul_base", 15.0) \
		+ float(units) * d * LogiDefs.num("transport", "haul_per_unit_m", 0.05) * mult


## 沿线的雾占比 0~1，给面板显示"这趟要穿多少雾"。
static func haul_fog(from: Vector3, to: Vector3) -> float:
	return clampf(RustFog.path_fog_ratio(from, to,
		LogiDefs.int_num("transport", "fog_samples", 16)), 0.0, 1.0)


# ---------------------------------------------------------------- 出口

## 往据点投 1 单位补给的金币。原料不给——原料得先精炼，投了也不烧。
static func coins_for_deliver(units: float) -> float:
	return maxf(units, 0.0) * LogiDefs.num("score", "coin_per_deliver", 4.0)


## 跑运输的金币：按"单位 × 米"算，所以远距离大批量才划算。
static func coins_for_haul(units: float, meters: float) -> float:
	return maxf(units, 0.0) * maxf(meters, 0.0) * LogiDefs.num("score", "coin_per_haul_m", 0.02)


## 精炼完一批的金币（给下单的人，或者没人认领就进公共账）
static func coins_for_batch() -> float:
	return LogiDefs.num("score", "coin_per_batch", 6.0)


## 运输 → 驾驶经验
static func drive_exp(units: float) -> float:
	return maxf(units, 0.0) * LogiDefs.num("score", "exp_drive_per_unit", 0.6)


## 精炼 → 工程经验
static func eng_exp_per_batch() -> float:
	return LogiDefs.num("score", "exp_eng_per_batch", 3.0)
