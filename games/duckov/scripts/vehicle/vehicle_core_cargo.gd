extends RefCounted
## BUG.44 ｜ 能量核心 ↔ 载具后备箱（虚拟核心槽 + 权威意图链）。
##
## 2026-11-17 背包物品统一：核心现在就是 `energy_core` 这一格真实
## ItemStack，可以直接拖进 / 拖出 `v.trunk()`。原先的「虚拟核心槽」已取消，
## 占位由物品本身的 2×2 网格决定，`CoreLocator.scan()` 是唯一权威读数。
##
## 本文件保留为 UI / 意图入口：合法性、中文拒绝原因、停车 / 空中 / 距离限制
## 仍集中在这里，服务器与客户端读同一个函数，口径不会漂移（C4）。
## `index=-1` 哨兵继续复用既有装卸 RPC，不新增 @rpc 方法表项（C3）。
##
## 意图链：UI 按钮 → request() → 权威侧 apply()；联机时 request() 复用
## `NetService.request_vehicle_transfer(车名, -1, false, 放入/取出)`，
## 服务器在 `_srv_vehicle_transfer` 的哨兵分支用自己的权威车与发起者替身重新
## 裁决，结果随 V-07 可靠快照的三个只读字段回写本地 UI 文案。
## **不新增 RPC**（RPC 方法表校验和会与旧服务器 mismatch）；单机 / 内嵌服务器
## 不需要 RPC，本地权威直接跑 apply()。

const RustCoreX := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")

## 核心在后备箱里占几格。核心不是 ItemStack，这是逻辑占位，不写 Inventory.cells。
const CORE_SLOTS := 1
## 复用 `_srv_vehicle_transfer` 时的源格哨兵：普通装卸 index >= 0，-1 = 核心操作。
## 不新增 RPC 是硬约束（Godot 会对 NetService 的 RPC 方法表做校验和）。
const CORE_TRUNK_INDEX := -1

## 缺陷注回开关（验收自证用）：打开后模拟「容器过滤掉任务物品」的旧缺陷，
## 常驻断言必须 FAIL。生产运行恒 false。
static var reject_special := false

## 最近一次权威结果，UI 每帧轮询消费。进程内静态，不参与任何网络结算。
static var _result: Dictionary = {}
static var _result_seq := 0


# ---------------------------------------------------------------- 读数

static func first_core() -> Node:
	return RustCoreX.first()


## 核心是否正放在这台车的后备箱里。carrier + in_trunk 双条件，
## 车顶挂载（V-55 / H 键）不算入后备箱，两条链互不污染。
static func is_stowed(v) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var tree := v.get_tree() as SceneTree
	if tree == null:
		return false
	var s := CoreLocatorX.scan(tree)
	return str(s["state"]) == CoreLocatorX.STATE_TRUNK and s["holder"] == v


## 后备箱还能放几格：物理空格 − 已占用的逻辑核心槽。两端同一口径。
static func free_slots(v) -> int:
	if v == null or not is_instance_valid(v) or not v.has_trunk():
		return 0
	var inv: Inventory = v.trunk()
	if inv == null:
		return 0
	# 核心是一格真实 ItemStack，used_count() 已经把它算进去了；
	# 不再额外扣「逻辑核心槽」，否则会重复计数、明明有位却报满。
	return maxi(int(inv.cells.size()) - int(inv.used_count()), 0)


## 面板用的一行状态（不改动任何世界状态）。
static func slot_text(v) -> String:
	if v == null or not is_instance_valid(v):
		return "能量核心：无载具"
	if not v.has_trunk():
		return "能量核心：这辆车没有后备箱"
	if is_stowed(v):
		return "能量核心：已在后备箱 / 剩 %d 格" % free_slots(v)
	return "能量核心：未入箱 / 剩 %d 格" % free_slots(v)


static func button_text(v) -> String:
	return "取出能量核心" if is_stowed(v) else "放入能量核心"


# ---------------------------------------------------------------- 规则（权威侧唯一口径）

## 放入的合法性。返回空串 = 合法；否则是玩家可读的中文原因，不含任何内部标识。
static func reason_to_stow(v, who: Node) -> String:
	if reject_special:
		return "任务物品不能放进容器"
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")):
		return "车已损毁"
	if not v.has_trunk():
		return "这辆车没有后备箱"
	if absf(float(v.get("_speed"))) >= VehiclePartsX.num("cargo_stop_speed", v.def_id):
		return "行驶中不能放核心（先停车）"
	if v.is_aircraft() and v.is_airborne():
		return "空中不能放核心（等接地）"
	if not (v.get("_xfer") as Dictionary).is_empty():
		return "正在装卸，稍后再放"
	var core := first_core()
	if core == null:
		return "场上没有能量核心"
	if not bool(core.get("destroyed")):
		return "核心还在装置里，先攻坚拆毁"
	# 先判「已经在车上」再判「谁背着」：并发放置时第二个人要看到真实原因，
	# 而不是被笼统的「要先背上」盖住。
	var s := CoreLocatorX.scan(v.get_tree() as SceneTree)
	var holder := s["holder"] as Node
	if holder != null and holder != v and holder.is_in_group("vehicle"):
		return "核心已经在别的车上"
	if not RustCoreX.carried_by(who):
		return "要先背上能量核心才能放入"
	if free_slots(v) < CORE_SLOTS:
		return "后备箱满了，放不下核心"
	# BUG.55R ｜ 只数空格数量不够：核心是 2×2 真实 ItemStack，必须存在一块
	# 连续的 2 行 × 2 列空位。1 行 4 列 / 有零星杂物时都会失败，旧代码只会
	# 丢一句「核心装车失败」，玩家不知道要整理货物。几何门与权威 add() 同源。
	var core_item := CoreLocatorX.item()
	if core_item != null:
		var tinv: Inventory = v.trunk()
		if tinv == null or int(tinv.find_spot_for(core_item.grid_size()).get("x", -1)) < 0:
			return "后备箱没有连成 2×2 的空位，先整理货物"
	if not _in_range(v, who):
		return "离车太远，靠近一点再放"
	return ""


## 取出的合法性。取出后核心落在发起人脚下，下一帧由权威拾取链重新背上。
static func reason_to_unstow(v, who: Node) -> String:
	if v == null or not is_instance_valid(v) or bool(v.get("destroyed")):
		return "车已损毁"
	if not is_stowed(v):
		return "这台车的后备箱里没有核心"
	if who == null or not is_instance_valid(who):
		return "没有搬运的人"
	if absf(float(v.get("_speed"))) >= VehiclePartsX.num("cargo_stop_speed", v.def_id):
		return "行驶中不能取核心（先停车）"
	if v.is_aircraft() and v.is_airborne():
		return "空中不能取核心（等接地）"
	if not _in_range(v, who):
		return "离车太远，靠近一点再取"
	return ""


static func _in_range(v, who: Node) -> bool:
	if who == null or not is_instance_valid(who) or not who is Node3D:
		return false
	if who.has_method("get_vehicle") and who.call("get_vehicle") == v:
		return true
	return (who as Node3D).global_position.distance_to((v as Node3D).global_position) \
		<= VehicleDefsX.INTERACT_RANGE + 1.5


## 与 V-32 装卸同一条权威判定：没有联机服务（单机 / 自检）即本地权威。
static func is_authority(v) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var net := _net_service(v)
	return net == null or NetDefsX.simulates(int(net.get("role")))


static func _net_service(v) -> Node:
	var tree: SceneTree = null
	if v != null and is_instance_valid(v):
		tree = v.get_tree() as SceneTree
	return null if tree == null else tree.get_first_node_in_group(NetDefsX.GROUP_SERVICE)


# ---------------------------------------------------------------- 结算

## 权威侧唯一执行口。返回空串 = 成功；否则是中文拒绝原因。
## BUG.55 ｜ 放入 / 取回直接走 CoreLocator 的原子迁移（那一格 ItemStack），
## 不再绕 RustCore 的派生 carrier / in_trunk 写一遍「外挂状态」。
## 取回是 trunk → 发起者背包的一次跃迁，不再「落地等下一帧自动拾取」：
## 放置瞬间被击倒、旁边有人抢先捡，都不会让核心丢在车边。
## 与 BUG.44 / BUG.49 / V-55 H 键挂载共用同一份容器规则，无第二套判定。
static func apply(v, who: Node, load_core: bool) -> String:
	if not is_authority(v):
		return "权限或载具不可用"
	var why := reason_to_stow(v, who) if load_core else reason_to_unstow(v, who)
	if why != "":
		return why
	var tree := v.get_tree() as SceneTree
	if tree == null:
		return "载具不可用"
	if load_core:
		if not CoreLocatorX.stow(tree, v, who):
			return "核心装车失败"
		CoreLocatorX.invalidate()
		# 车毁掉核心仍是权威链：信号连在唯一的 RustCore 节点上，
		# 与 V-55 H 键挂载共用一份连接（is_connected 去重）。
		var core := first_core()
		if core != null and v.has_signal("vehicle_destroyed"):
			var cb := Callable(core, "_on_vehicle_destroyed")
			if not (v.vehicle_destroyed as Signal).is_connected(cb):
				(v.vehicle_destroyed as Signal).connect(cb)
		print("[core-trunk] 核心已放入后备箱 car=%s by=%s state=%s" % [
			str(v.name), str(who.name), CoreLocatorX.describe(tree)])
	else:
		if not CoreLocatorX.unstow(tree, v, who):
			return "背包没有 2×2 空位，先腾一格再取回"
		CoreLocatorX.invalidate()
		print("[core-trunk] 核心已从后备箱取出 car=%s by=%s state=%s" % [
			str(v.name), str(who.name), CoreLocatorX.describe(tree)])
	return ""


## UI / 单机 / 联机共用的意图入口。纯客户端只上报，绝不在本地改 carrier（C4）。
static func request(v, who: Node, load_core: bool) -> String:
	if is_authority(v):
		var why := apply(v, who, load_core)
		push_result(why == "", why if why != "" else \
			("核心已放入后备箱" if load_core else "核心已取出"))
		return ""
	var net := _net_service(v)
	if net == null or not net.has_method("request_vehicle_transfer"):
		return "联机服务未就绪"
	# 复用 BUG.30R 既有的装卸意图 RPC：-1 是核心哨兵格，to_vehicle 是放入/取出。
	return str(net.call("request_vehicle_transfer", v, CORE_TRUNK_INDEX,
		false, load_core))


# ---------------------------------------------------------------- 结果回写（纯表现）

static func push_result(ok: bool, why: String) -> void:
	_result_seq += 1
	_result = {"seq": _result_seq, "ok": ok, "why": why}


static func take_result(since: int) -> Dictionary:
	var seq := int(_result.get("seq", 0))
	return {} if seq <= since else _result.duplicate(true)
