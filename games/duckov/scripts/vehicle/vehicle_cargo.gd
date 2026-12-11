extends RefCounted
## 载具货舱层（乙线 V-31 / V-32 / V-33）：专属弹药槽、装卸读条、载重乘区。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。状态挂在车身上：
##   `_trunk`     战利品格（Inventory，容量 = 档位 trunk − ammo_slots）
##   `_ammo_bay`  专属弹药槽（Inventory，只收弹药箱；没有挂点的档位为 null）
##   `_hp_loose`  拆开了还没装进弹仓的散弹（一箱 100 发，弹仓装不下的余量留这里）
##   `_xfer`      正在进行的装卸读条（空字典 = 没有）
##   `_xfer_note` 最近一次装卸的结果文案（UI / 测试读）
##
## V-31 弹药链：弹药箱 → 专属弹槽 → 散弹 → 弹仓（`_hp_ammo`）→ 开火。
## 挂点**只从弹槽取弹**：后备箱战利品格里的弹药箱是货，不会被枪吃掉。
## `reload_hardpoint(rounds)` 仍是"往弹仓直接塞 N 发、按余量夹"的底层入口（旧断言照旧），
## 弹槽续弹 `feed_hardpoint()` 就是走这条夹子。
##
## V-33 载重：load = 已用格 / 总格（战利品格 + 弹槽一起算，总格 = 档位 trunk）。
## ⚠ load = 0 时三个乘区严格返回 1.0，六档健康车数值逐字不变（V-49 回归底线）。

const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")
const VehicleSnapshotBridgeX := preload("res://games/duckov/scripts/vehicle/vehicle_snapshot_bridge.gd")


# ---------------------------------------------------------------- V-31 专属弹药槽

## 这个档位划出几格专属弹槽。没有挂点的档位恒 0（不看表，免得误配出一个空弹槽）。
static func ammo_slots(v) -> int:
	if (v.def.get("hardpoint", {}) as Dictionary).is_empty():
		return 0
	var total := int(v.def.get("trunk", 0))
	return clampi(int(VehiclePartsX.num("ammo_slots", v.def_id, 0.0)), 0, maxi(total - 1, 0))


## 战利品格数 = 档位 trunk − 弹槽
static func loot_slots(v) -> int:
	return maxi(int(v.def.get("trunk", 0)) - ammo_slots(v), 0)


static func init_bay(v) -> void:
	var n := ammo_slots(v)
	if n <= 0:
		return
	v._ammo_bay = Inventory.new(n, n)
	v._ammo_bay.display_name = "%s专属弹槽" % v.def_name()


static func has_bay(v) -> bool:
	return v._ammo_bay != null


static func bay(v) -> Inventory:
	return v._ammo_bay


static func bay_boxes(v) -> int:
	if v._ammo_bay == null:
		return 0
	return (v._ammo_bay as Inventory).count_of_id(VehicleItems.ID_AMMO_BOX)


## 弹槽里还能塞几箱（空格按堆叠上限算，同类堆按余量算）
static func bay_room(v) -> int:
	if v._ammo_bay == null:
		return 0
	var cap := VehicleItems.ammo_box().max_stack
	var room := 0
	for c in (v._ammo_bay as Inventory).cells:
		var s := c as ItemStack
		if s == null or s.is_empty():
			room += cap
		elif s.data != null and s.data.id == VehicleItems.ID_AMMO_BOX:
			room += maxi(cap - s.count, 0)
	return room


## 备弹（弹仓之外、挂点还能吃到的弹）= 散弹 + 弹槽箱数 × 每箱发数
static func reserve_rounds(v) -> int:
	return int(v._hp_loose) + bay_boxes(v) * VehicleDefs.AMMO_BOX_ROUNDS


## 从某个背包往弹槽里搬 n 箱，返回实际搬进去的箱数（放不下的留在原背包）
static func deposit_box(v, from: Inventory, n := 1) -> int:
	if v._ammo_bay == null or from == null or n <= 0:
		return 0
	var want := mini(mini(n, bay_room(v)), from.count_of_id(VehicleItems.ID_AMMO_BOX))
	if want <= 0:
		return 0
	var took := VehicleItems.consume_id(from, VehicleItems.ID_AMMO_BOX, want)
	var left := VehicleItems.add_to(v._ammo_bay, VehicleItems.ammo_box(), took)
	if left > 0:
		VehicleItems.add_to(from, VehicleItems.ammo_box(), left)
	return took - left


## 弹仓续弹：先吃散弹，不够再拆弹槽里的箱子。返回装进弹仓的发数。
## 真装进去了就给挂点一个续弹耗时（`ammo_feed_time`），这一下扣不了扳机。
static func feed_hardpoint(v) -> int:
	if v._build == null or v._ammo_bay == null:
		return 0
	var mx := int((v.def.get("hardpoint", {}) as Dictionary).get("mag", 0))
	var need := mx - int(v._hp_ammo)
	var fed := 0
	while need > 0:
		if int(v._hp_loose) <= 0:
			if VehicleItems.consume_id(v._ammo_bay, VehicleItems.ID_AMMO_BOX, 1) <= 0:
				break
			v._hp_loose = int(v._hp_loose) + VehicleDefs.AMMO_BOX_ROUNDS
		var take := mini(need, int(v._hp_loose))
		v._hp_loose = int(v._hp_loose) - take
		v._hp_ammo = int(v._hp_ammo) + take
		need -= take
		fed += take
	if fed > 0:
		v._hp_timer = maxf(float(v._hp_timer), VehiclePartsX.num("ammo_feed_time", v.def_id))
	return fed


# ---------------------------------------------------------------- V-33 载重

## load = 已用格 / 总格（0~1）。没有后备箱的档位恒 0。
static func load_ratio(v) -> float:
	var total := int(v.def.get("trunk", 0))
	if total <= 0:
		return 0.0
	var used := 0
	if v._trunk != null:
		used += (v._trunk as Inventory).used_count()
	if v._ammo_bay != null:
		used += (v._ammo_bay as Inventory).used_count()
	return clampf(float(used) / float(total), 0.0, 1.0)


## 加速乘区 ×(1 − k·load)
static func accel_mult(v) -> float:
	var l := load_ratio(v)
	if l <= 0.0:
		return 1.0
	return maxf(1.0 - VehiclePartsX.num("load_accel_k", v.def_id) * l, 0.05)


## turn_rate 乘区 ×(1 + k·load)。⚠ `turn_rate` 的语义是"转 180° 需要的秒数"
## （`VehicleDrive.drive()`：角速度 = π / turn_rate），所以这个乘区越大转得越**慢**。
static func turn_mult(v) -> float:
	var l := load_ratio(v)
	if l <= 0.0:
		return 1.0
	return 1.0 + VehiclePartsX.num("load_turn_k", v.def_id) * l


## 油耗乘区 ×(1 + k·load)
static func burn_mult(v) -> float:
	var l := load_ratio(v)
	if l <= 0.0:
		return 1.0
	return 1.0 + VehiclePartsX.num("load_burn_k", v.def_id) * l


# ---------------------------------------------------------------- V-32 装卸读条

## 能不能装卸：车没毁、停住了（|v| < cargo_stop_speed）。空串 = 可以，否则是拒绝原因。
static func handle_block(v) -> String:
	if v == null or v.destroyed:
		return "车已损毁"
	# V-59 ｜ 飞行器起降中与空中一律不许装卸（row 43：仅接地时在 8 m 设施范围内装卸）
	if v.is_aircraft() and v.is_airborne():
		return "空中不能装卸（等接地）"
	if absf(float(v._speed)) >= VehiclePartsX.num("cargo_stop_speed", v.def_id):
		return "行驶中不能装卸（先停车）"
	return ""


## 某件东西从背包装上车该进哪个格子：弹药箱优先进专属弹槽（有余量时），其余进战利品格
static func dest_for(v, data: ItemData) -> Inventory:
	if data != null and data.id == VehicleItems.ID_AMMO_BOX and bay_room(v) > 0:
		return v._ammo_bay
	return v._trunk


## 起一次装卸读条：把 src 第 index 格整堆搬去 dst，读条 `cargo_time`。
## 返回空串 = 已开始；否则是拒绝原因（停车门 / 正在装卸 / 空格 / 弹槽只收弹药箱）。
static func begin_transfer(v, who: Node, src: Inventory, index: int, dst: Inventory) -> String:
	var why := handle_block(v)
	if why != "":
		return why
	if not v._xfer.is_empty():
		return "正在装卸"
	if src == null or dst == null or src == dst:
		return "无处可放"
	var s := src.get_stack(index)
	if s == null or s.is_empty() or s.data == null:
		return "这格是空的"
	if dst == v._ammo_bay and s.data.id != VehicleItems.ID_AMMO_BOX:
		return "专属弹槽只放弹药箱"
	var t := VehiclePartsX.num("cargo_time", v.def_id)
	v._xfer = {"who": who, "src": src, "idx": index, "dst": dst, "id": s.data.id,
		"t": t, "total": maxf(t, 0.001), "vhp": _integrity(v), "php": _health(who)}
	v._xfer_note = ""
	return ""


static func busy(v) -> bool:
	return not v._xfer.is_empty()


static func progress(v) -> float:
	if v._xfer.is_empty():
		return 0.0
	return clampf(1.0 - float(v._xfer["t"]) / float(v._xfer["total"]), 0.0, 1.0)


static func cancel(v, why: String) -> void:
	if v._xfer.is_empty():
		return
	var transfer: Dictionary = v._xfer
	v._xfer = {}
	v._xfer_note = why
	_report(v, transfer, "interrupted", why)


## 普通装卸的请求号和进度随既有 V-07 快照返回，只给发起者，不进存档。
static func track_remote(v, peer: int, request: int) -> void:
	v._xfer["peer"] = peer
	v._xfer["request"] = request
	v._xfer["bucket"] = 0
	_report(v, v._xfer, "progress")


static func _feedback(v, transfer: Dictionary, phase: String, text := "") -> Dictionary:
	var dest := "B"
	var dst := transfer.get("dst") as Inventory
	if dst == v._trunk:
		dest = "T"
	elif dst != null and dst == v._ammo_bay:
		dest = "A"
	return {"request": int(transfer.get("request", -1)), "phase": phase, "destination": dest,
		"text": text, "ratio": progress(v), "remaining": maxf(float(transfer.get("t", 0.0)), 0.0)}


static func _report(v, transfer: Dictionary, phase: String, note := "") -> void:
	var peer := int(transfer.get("peer", 0))
	if peer <= 0:
		return
	var net := _net_service(v)
	if net != null and net.has_method("report_vehicle_transfer"):
		net.call("report_vehicle_transfer", v, peer, _feedback(v, transfer, phase, note))


## BUG-125 ｜ 每帧推进只在权威侧跑。纯客户端只发意图，等服务器 V-07 快照
## 回写后再刷新面板；单机 / 内嵌服务器仍在本地权威完成。
static func is_authority(v) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var net := _net_service(v)
	return net == null or NetDefsX.simulates(int(net.get("role")))


## 按组名找联机服务，避免与 NetService 的载具模块形成 preload 环。
static func _net_service(v) -> Node:
	var tree: SceneTree = null
	if v != null and is_instance_valid(v):
		tree = v.get_tree() as SceneTree
	return null if tree == null else tree.get_first_node_in_group(NetDefsX.GROUP_SERVICE)


## 客户端把装卸意图交给服务器；权威侧无需 RPC，直接起读条。
static func request_transfer(v, who: Node, src: Inventory, index: int, dst: Inventory) -> String:
	if is_authority(v):
		return begin_transfer(v, who, src, index, dst)
	var net := _net_service(v)
	if net == null or not net.has_method("request_vehicle_transfer"):
		return "联机服务未就绪"
	var to_vehicle: bool = dst == v._trunk or dst == v._ammo_bay
	return str(net.call("request_vehicle_transfer", v, index,
		src == v._ammo_bay, to_vehicle))


## 打断：车动了 / 车毁了 / 搬的人走开或挨打 / 车挨打（"受击打断"两头都算）。
static func tick(v, delta: float) -> void:
	if v._xfer.is_empty():
		return
	if not is_authority(v):
		return
	var who: Node = v._xfer.get("who") as Node
	if who == null or not is_instance_valid(who):
		cancel(v, "装卸中断")
		return
	var why := handle_block(v)
	if why != "":
		cancel(v, why)
		return
	var riding: bool = who.has_method("get_vehicle") and who.get_vehicle() == v
	if not riding and who is Node3D:
		if (who as Node3D).global_position.distance_to(v.global_position) > VehicleDefs.INTERACT_RANGE + 1.5:
			cancel(v, "离车太远，装卸中断")
			return
		if who.has_method("get_speed") and absf(float(who.get_speed())) > 0.4:
			cancel(v, "移动打断装卸")
			return
	if _integrity(v) < float(v._xfer["vhp"]) - 0.001 or _health(who) < float(v._xfer["php"]) - 0.0001:
		cancel(v, "受击打断装卸")
		return
	v._xfer["t"] = float(v._xfer["t"]) - delta
	if float(v._xfer["t"]) <= 0.0:
		_complete(v)
	elif v._xfer.has("peer"):
		var bucket := floori(progress(v) * 4.0)
		if bucket > int(v._xfer["bucket"]):
			v._xfer["bucket"] = bucket
			_report(v, v._xfer, "progress")


static func _complete(v) -> void:
	if not is_authority(v):
		return
	var transfer: Dictionary = v._xfer
	var who := transfer.get("who") as Node
	var src := transfer["src"] as Inventory
	var dst := transfer["dst"] as Inventory
	var idx := int(transfer["idx"])
	var want_id := str(transfer["id"])
	v._xfer = {}
	var s := src.get_stack(idx)
	if s == null or s.is_empty() or s.data == null or s.data.id != want_id:
		v._xfer_note = "东西已经不在了"
		_report(v, transfer, "interrupted", v._xfer_note)
		return
	var before := s.count
	var left := _place_transfer(dst, s)
	s.count = left
	if s.is_empty():
		src.cells[idx] = null
		src.set_rotated(idx, false)
	v._xfer_note = "装卸完成" if left == 0 else ("放不下，搬了 %d 件" % (before - left))
	if left == before:
		_report(v, transfer, "interrupted", "没有可用空间")
		return
	# 弹仓空着、刚有弹药箱进了弹槽：顺手续上
	if dst == v._ammo_bay and int(v._hp_ammo) <= 0:
		feed_hardpoint(v)
	src.changed.emit()
	dst.changed.emit()
	_publish(v, who, _feedback(v, transfer, "success", "%s ×%d" % [s.data.display_label(), before - left]))


## 真实多格物品按目标网格找位置，转移后保留原堆的耐久和实例信息。
static func _place_transfer(dst: Inventory, stack: ItemStack) -> int:
	var left := stack.count
	if not dst.accepts(stack):
		return left
	if stack.data.weapon == null and stack.data.max_durability <= 0.0:
		for item in dst.cells:
			var other := item as ItemStack
			if other != null and not other.is_empty() and other.data.id == stack.data.id \
					and other.generation == stack.generation:
				left = other.merge_amount(left)
				if left <= 0:
					return 0
	while left > 0:
		var fit := dst.find_spot_for(stack.data.grid_size())
		if int(fit.get("x", -1)) < 0:
			break
		var item := stack.clone_stack()
		item.count = mini(left, stack.data.max_stack)
		var index := int(fit["x"]) + int(fit["y"]) * dst.columns
		dst.cells[index] = item
		dst.set_rotated(index, bool(fit.get("rotated", false)))
		left -= item.count
	return left


## 权威完成一次装卸：通知联机服务推 V-07 快照；单机广播给 UI 做一次真值刷新。
static func _publish(v, who: Node, feedback: Dictionary) -> void:
	var net := _net_service(v)
	if net != null and net.has_method("publish_vehicle_transfer"):
		net.call("publish_vehicle_transfer", v, who, feedback)
	else:
		VehicleSnapshotBridgeX.emit_applied(v.get_tree(), str(v.name), 0)


## 车的"挨打"读数：车体耐久 + 全部真部件耐久（tire 聚合镜像不重复计）
static func _integrity(v) -> float:
	var sum := float(v.hp)
	var has_wheels: bool = v.parts.has("wheel_fl")
	for k in v.parts:
		if has_wheels and str(k) == "tire":
			continue
		sum += float(v.parts[k])
	return sum


## 人的"挨打"读数：鸭子类型 `health_ratio()`（Player 有，替身没有 → 恒 1）
static func _health(who: Node) -> float:
	if who != null and is_instance_valid(who) and who.has_method("health_ratio"):
		return float(who.health_ratio())
	return 1.0
