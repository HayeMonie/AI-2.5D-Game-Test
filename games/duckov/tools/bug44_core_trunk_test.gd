extends Node3D
## BUG.44 / BUG.55 ｜ 能量核心 ↔ 载具后备箱 常驻断言（2026-11-17 新口径）。
##
## 旧版断言建立在「核心是 Node3D + 虚拟核心槽」上，核心统一为背包物品后
## 已失效（42 条里 21 条红）。本版按唯一权威口径重写：
##   核心 = energy_core 这一格真实 ItemStack（2×2 / QUEST / max_stack=1）
##   权威读数 = CoreLocator.scan()；UI / HUD / 挂载指示一律读它
##   放入 / 取回 = CoreLocator.stow() / unstow() 的原子迁移
## 覆盖：数据模型、合法 / 非法放置、三处读数一致、唯一性、并发、车毁打捞、
## 客户端只发意图、回执镜像兜底、注回自证、0 内部标识外泄、无新增 RPC。

const CoreCargo := preload("res://games/duckov/scripts/vehicle/vehicle_core_cargo.gd")
const CoreMount := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")
const LOC := preload("res://games/duckov/scripts/core_locator.gd")
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")
const ItemRegistryX := preload("res://games/duckov/scripts/item_registry.gd")
const ItemStackX := preload("res://games/duckov/scripts/item_stack.gd")
const VehicleLogisticsX := preload("res://games/duckov/scripts/vehicle/vehicle_logistics.gd")
const CORE_SCENE := "res://games/duckov/scenes/rust_core.tscn"
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"

## 纯客户端替身：只记「意图有没有上报」，绝不落地任何状态。
class FakeNet extends Node:
	var role: int = 3  # NetDefs.Role.CLIENT
	var calls := 0
	var last_load := false
	func request_vehicle_transfer(_v, index: int, _from_bay: bool,
			to_vehicle: bool) -> String:
		calls += 1
		last_load = to_vehicle
		return "" if index == -1 else "无效的装卸请求"


## 简化场景里的玩家替身：带真实 InventoryComponent，pickup / 2×2 占格都走真链。
class FakePlayer extends Node3D:
	func _init() -> void:
		add_to_group("player")
	func _ready() -> void:
		var comp := InventoryComponent.new()
		comp.name = "InventoryComponent"
		add_child(comp)


var _checks := 0
var _fails := 0
var _core: Node = null
var _v: Node = null
var _v2: Node = null
var _a: Node3D = null
var _b: Node3D = null
var _reasons: Array[String] = []


func _ready() -> void:
	ItemRegistryX.ensure_loaded()
	CoreCargo.reject_special = false
	_core = (load(CORE_SCENE) as PackedScene).instantiate()
	add_child(_core)
	# 简化场景里不要自动拾取 / 每帧派生同步来抢状态，只测意图与迁移。
	_core.set_physics_process(false)
	_a = FakePlayer.new()
	_a.name = "P_A"
	add_child(_a)
	_a.global_position = Vector3(1.0, 0.0, 0.0)
	_b = FakePlayer.new()
	_b.name = "P_B"
	add_child(_b)
	_b.global_position = Vector3(1.5, 0.0, 0.0)
	_v = _vehicle("V_ONE")
	_v2 = _vehicle("V_TWO")
	await get_tree().process_frame

	await _test_trunk_geometry()
	_test_forensics()
	_test_happy_path()
	_test_transport_and_unload()
	_test_rejections()
	_test_concurrent_and_wreck()
	_test_injection()
	await _test_client_intent()
	_test_rejoin_state()
	_test_no_internal_leak()
	_test_no_new_rpc()
	# 破坏性用例放最后：它会把本地栈改写成客户端镜像，后续不再依赖权威态。
	_test_remote_mirror()
	print("[bug44-core-trunk] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _vehicle(nm: String) -> Node:
	var v := (load(VEHICLE_SCENE) as PackedScene).instantiate()
	v.def_id = "vehicle_sedan"
	v.name = nm
	add_child(v)
	v.global_position = Vector3(0.0, 0.0, 1.0)
	v.set_physics_process(false)
	return v


func _reset() -> void:
	LOC.clear_all(get_tree())
	_core.call("gm_drop", Vector3.ZERO)
	_core.set("destroyed", true)
	_core.set("carrier", null)
	_core.set("in_trunk", false)
	LOC.invalidate()
	LOC.give_to(get_tree(), _a)
	LOC.invalidate()
	_v.global_position = Vector3(0.0, 0.0, 1.0)
	_v2.global_position = Vector3(0.0, 0.0, 1.0)
	_a.global_position = Vector3(1.0, 0.0, 0.0)
	_b.global_position = Vector3(1.5, 0.0, 0.0)
	_v.set("_speed", 0.0)
	_v2.set("_speed", 0.0)
	_v.set("destroyed", false)
	_v2.set("destroyed", false)
	_clear_trunk(_v)
	_clear_trunk(_v2)
	LOC.invalidate()


func _clear_trunk(v) -> void:
	var inv: Inventory = v.trunk()
	if inv == null:
		return
	for i in inv.cells.size():
		inv.cells[i] = null
	LOC.invalidate()


func _fill_trunk(v) -> void:
	var inv: Inventory = v.trunk()
	if inv == null:
		return
	var d := ItemData.new()
	d.id = "bug44_filler"
	for i in inv.cells.size():
		var s := ItemStack.new()
		s.data = d
		s.count = 1
		inv.cells[i] = s
	LOC.invalidate()


func _trunk_has_core(v) -> bool:
	var inv: Inventory = v.trunk()
	if inv == null:
		return false
	for s in inv.cells:
		var st := s as ItemStack
		if st != null and not st.is_empty() and st.data != null \
				and st.data.id == LOC.CORE_ID:
			return true
	return false


func _pack_has_core(who: Node) -> bool:
	var comp := who.get_node_or_null("InventoryComponent")
	if comp == null:
		return false
	var inv: Inventory = comp.get("backpack") as Inventory
	if inv == null:
		return false
	for s in inv.cells:
		var st := s as ItemStack
		if st != null and not st.is_empty() and st.data != null \
				and st.data.id == LOC.CORE_ID:
			return true
	return false


func _scan() -> Dictionary:
	LOC.invalidate()
	return LOC.scan(get_tree())


# ---------------------------------------------------------------- 0. 后备箱几何（BUG.55R）

## 用户截图：运输直升机 T 0/4 四格全空却报「核心装车失败」。
## 不是格子数不够，是 4 格被建成 1 行 × 4 列，2×2 需要 2 行。
func _test_trunk_geometry() -> void:
	var d := LOC.item()
	_check("核心物品确实是 2×2 占格", d != null \
		and d.grid_size() == Vector2i(2, 2), str(d.grid_size() if d != null else "null"))
	var narrow := Inventory.new(4, 4)
	var left4 := int(narrow.add(d, 1)) if d != null else -1
	_check("4 格 / 4 列 = 1 行 → 复现截图：4 个空格全空仍放不下核心",
		narrow.rows() == 1 and left4 == 1,
		"rows=%d cols=%d add_left=%d" % [narrow.rows(), narrow.columns, left4])
	var square := Inventory.new(4, 2)
	var left2 := int(square.add(d, 1)) if d != null else -1
	_check("同样 4 格 / 2 列 = 2 行 → 核心放得下（格子数不变）",
		square.rows() == 2 and left2 == 0,
		"rows=%d cols=%d add_left=%d" % [square.rows(), square.columns, left2])
	_check("小容量档位列数规则：4 格→2 列 / 8 格→4 列",
		VehicleLogisticsX.trunk_columns(4) == 2 \
			and VehicleLogisticsX.trunk_columns(8) == 4,
		"%d / %d" % [VehicleLogisticsX.trunk_columns(4),
			VehicleLogisticsX.trunk_columns(8)])

	var heli := (load(VEHICLE_SCENE) as PackedScene).instantiate()
	heli.def_id = "vehicle_heli_transport"
	heli.name = "Bug55Heli"
	add_child(heli)
	heli.set_physics_process(false)
	await get_tree().process_frame
	var hi: Inventory = heli.trunk()
	_check("运输直升机后备箱实建 4 格 / 2 列",
		hi != null and hi.capacity == 4 and hi.columns == 2,
		"cap=%d cols=%d rows=%d" % [hi.capacity, hi.columns, hi.rows()] if hi != null else "null")
	if hi != null and d != null:
		_check("运输直升机后备箱存在 2×2 连续空位",
			int(hi.find_spot_for(d.grid_size()).get("x", -1)) >= 0,
			str(hi.find_spot_for(d.grid_size())))
		_check("运输直升机后备箱 add(核心) 成功", int(hi.add(d, 1)) == 0, "")


# ---------------------------------------------------------------- 1. 数据模型 / 取证

func _test_forensics() -> void:
	_reset()
	var d := LOC.item()
	_check("ItemRegistry 里确实有 energy_core（不再是 Node3D 虚拟槽）", d != null)
	if d != null:
		_check("QUEST 类 / max_stack=1 / 2×2 占格", int(d.category) == 13 \
			and d.max_stack == 1 and d.grid_w == 2 and d.grid_h == 2,
			"cat=%d stack=%d grid=%dx%d" % [int(d.category), d.max_stack, d.grid_w, d.grid_h])
		_check("核心可丢弃（sticky=false / bound=false）",
			not d.sticky and not d.bound, "sticky=%s bound=%s" % [str(d.sticky), str(d.bound)])
	var inv: Inventory = _v.trunk()
	_check("后备箱是 Inventory 且无类别白名单（任务物品未被过滤）",
		inv != null and (inv.only_categories as Array).is_empty(),
		"only_categories=%s" % str(inv.only_categories if inv != null else "null"))
	_check("准备态：核心在玩家背包 / 唯一性 1/1",
		str(_scan()["state"]) == LOC.STATE_BACKPACK and int(_scan()["count"]) == 1,
		LOC.describe(get_tree()))
	_check("未入箱时面板读数正确", CoreCargo.slot_text(_v).contains("未入箱"),
		CoreCargo.slot_text(_v))
	_check("后备箱有可用空格", CoreCargo.free_slots(_v) > 0,
		str(CoreCargo.free_slots(_v)))
	_check("未入箱时 HUD 挂载指示为 false", not CoreMount.is_mounted(_v), "")


# ---------------------------------------------------------------- 2. 合法放置 / 三处读数

func _test_happy_path() -> void:
	_reset()
	var why := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(why)
	_check("背着核心 + 停车 + 有空格 = 合法放入", why == "", why)
	var used_before := int((_v.trunk() as Inventory).used_count())
	var why2 := CoreCargo.apply(_v, _a, true)
	_reasons.append(why2)
	_check("权威放入返回成功", why2 == "", why2)
	var s := _scan()
	_check("放入后权威态 TRUNK / 持有者是这台车 / 1/1",
		str(s["state"]) == LOC.STATE_TRUNK and s["holder"] == _v \
			and int(s["count"]) == 1, LOC.describe(get_tree()))
	_check("后备箱里是真实 ItemStack（非虚拟槽）", _trunk_has_core(_v))
	_check("玩家背包已空（原子迁移，不复制）", not _pack_has_core(_a))
	_check("面板判定已在后备箱", CoreCargo.is_stowed(_v) \
		and CoreCargo.slot_text(_v).contains("已在后备箱"), CoreCargo.slot_text(_v))
	_check("HUD 挂载指示读同一份权威栈", CoreMount.is_mounted(_v))
	_check("按钮切换为取出（放入/取回互斥）",
		CoreCargo.button_text(_v) == "取出能量核心", CoreCargo.button_text(_v))
	_check("free_slots 按真实占格扣减（不重复计逻辑槽）",
		CoreCargo.free_slots(_v) == int((_v.trunk() as Inventory).cells.size()) \
			- used_before - 1, str(CoreCargo.free_slots(_v)))


func _test_transport_and_unload() -> void:
	# 承接上一节入箱态：车开走后核心仍在权威栈里，取回是原子跃迁。
	_v.global_position = Vector3(12.0, 0.0, -7.0)
	_a.global_position = Vector3(13.0, 0.0, -7.0)
	_check("运输中权威态仍是 TRUNK", str(_scan()["state"]) == LOC.STATE_TRUNK,
		LOC.describe(get_tree()))
	var why := CoreCargo.apply(_v, _a, false)
	_reasons.append(why)
	_check("取回返回成功", why == "", why)
	var s := _scan()
	_check("取回 → BACKPACK / 持有者是发起人 / 1/1",
		str(s["state"]) == LOC.STATE_BACKPACK and s["holder"] == _a \
			and int(s["count"]) == 1, LOC.describe(get_tree()))
	_check("取回后后备箱已空", not _trunk_has_core(_v))
	_check("取回后玩家背包里确有其物", _pack_has_core(_a))
	_check("取回后面板 / HUD 同为未入箱",
		not CoreCargo.is_stowed(_v) and not CoreMount.is_mounted(_v)
			and CoreCargo.button_text(_v) == "放入能量核心",
		CoreCargo.slot_text(_v))
	# 往返 5 轮：任意时刻全场核心恰好 1 份。
	var stable := true
	for _i in 5:
		if CoreCargo.apply(_v, _a, true) != "" or int(_scan()["count"]) != 1:
			stable = false
		if CoreCargo.apply(_v, _a, false) != "" or int(_scan()["count"]) != 1:
			stable = false
	_check("放入/取出往返 5 轮核心数量恒定 1", stable, LOC.describe(get_tree()))


# ---------------------------------------------------------------- 3. 非法放置

func _test_rejections() -> void:
	_reset()
	LOC.clear_all(get_tree())
	LOC.invalidate()
	var r1 := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(r1)
	# 装置节点仍在（表现代理），但权威 ItemStack 已被清掉：拒绝原因按
	# 「谁背着核心」这一层给，玩家可读即可，不要求它复述内部状态。
	_check("权威栈无核心时拒绝且给中文原因",
		r1 != "" and (r1.contains("没有") or r1.contains("背上")), r1)
	_reset()
	_v.set("_speed", 99.0)
	var r2 := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(r2)
	_check("行驶中拒绝", r2.contains("行驶中"), r2)
	_v.set("_speed", 0.0)
	_fill_trunk(_v)
	var r3 := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(r3)
	_check("后备箱满拒绝", r3.contains("满"), r3)
	_clear_trunk(_v)
	_v.set("destroyed", true)
	var r4 := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(r4)
	_check("车已损毁拒绝", r4.contains("损毁"), r4)
	_v.set("destroyed", false)
	_a.global_position = Vector3(80.0, 0.0, 80.0)
	var r5 := CoreCargo.reason_to_stow(_v, _a)
	_reasons.append(r5)
	_check("离车太远拒绝", r5.contains("太远"), r5)
	_a.global_position = Vector3(1.0, 0.0, 0.0)
	var r6 := CoreCargo.reason_to_unstow(_v, _a)
	_reasons.append(r6)
	_check("箱里没核心时取回拒绝", r6.contains("没有核心"), r6)
	_check("非法放置不落地任何状态",
		str(_scan()["state"]) == LOC.STATE_BACKPACK and int(_scan()["count"]) == 1,
		LOC.describe(get_tree()))


# ---------------------------------------------------------------- 4. 并发 / 爆炸打捞

func _test_concurrent_and_wreck() -> void:
	_reset()
	_check("A 先放入成功", CoreCargo.apply(_v, _a, true) == "", "")
	var r := CoreCargo.reason_to_stow(_v2, _b)
	_reasons.append(r)
	_check("并发第二人 / 第二台车被拒", r.contains("已经在别的车上"), r)
	_check("并发后核心仍只在第一台车上",
		str(_scan()["state"]) == LOC.STATE_TRUNK \
			and _scan()["holder"] == _v and not CoreCargo.is_stowed(_v2) \
			and int(_scan()["count"]) == 1, LOC.describe(get_tree()))
	_core.call("_on_vehicle_destroyed", _v)
	var s := _scan()
	_check("车毁 → 核心掉车边（WORLD / 1/1）",
		str(s["state"]) == LOC.STATE_WORLD and int(s["count"]) == 1,
		LOC.describe(get_tree()))
	_check("车毁后面板 / HUD 都不认在箱",
		not CoreCargo.is_stowed(_v) and not CoreMount.is_mounted(_v), "")


# ---------------------------------------------------------------- 5. 注回自证

func _test_injection() -> void:
	_reset()
	CoreCargo.reject_special = true
	var why := CoreCargo.apply(_v, _a, true)
	_reasons.append(why)
	_check("注回「容器过滤掉任务物品」时放置被拒且核心留在背包",
		why != "" and why.contains("任务物品") \
			and str(_scan()["state"]) == LOC.STATE_BACKPACK, why)
	CoreCargo.reject_special = false
	_check("撤销注回后放置恢复成功", CoreCargo.apply(_v, _a, true) == "", "")
	CoreCargo.apply(_v, _a, false)

	# BUG.55 ｜ 「只改挂载表现」注回：权威栈没动，三处读数必须都不认。
	LOC.clear_all(get_tree())
	LOC.invalidate()
	_core.set("carrier", _v)
	_core.set("in_trunk", true)
	_check("注回：只改表现时面板不认已入箱", not CoreCargo.is_stowed(_v))
	_check("注回：只改表现时 HUD 不认已挂载", not CoreMount.is_mounted(_v))
	_check("注回：伪造态下按钮仍是放入",
		CoreCargo.button_text(_v) == "放入能量核心", CoreCargo.button_text(_v))
	_check("注回：权威栈 0 份，唯一性不被表现伪造",
		int(_scan()["count"]) == 0, LOC.describe(get_tree()))
	_core.set("carrier", null)
	_core.set("in_trunk", false)
	CoreMount.say(_v, "")


# ---------------------------------------------------------------- 6. 客户端只发意图（C4）

func _test_client_intent() -> void:
	_reset()
	var fake := FakeNet.new()
	fake.name = "Bug44FakeNet"
	fake.add_to_group(NetDefsX.GROUP_SERVICE)
	add_child(fake)
	_check("假联机服务让 is_authority=false", not CoreCargo.is_authority(_v), "")
	var why := CoreCargo.request(_v, _a, true)
	_reasons.append(why)
	_check("纯客户端请求返回空（已上报）", why == "", why)
	_check("意图只上报 1 次且方向正确", fake.calls == 1 and fake.last_load,
		"calls=%d load=%s" % [fake.calls, str(fake.last_load)])
	_check("客户端本地绝不改权威栈",
		str(_scan()["state"]) == LOC.STATE_BACKPACK \
			and _scan()["holder"] == _a and not CoreCargo.is_stowed(_v),
		LOC.describe(get_tree()))
	fake.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------- 7. 客户端镜像回执兜底（BUG.55）

func _test_remote_mirror() -> void:
	var fake := FakeNet.new()
	fake.name = "Bug55RemoteMirror"
	fake.add_to_group(NetDefsX.GROUP_SERVICE)
	add_child(fake)
	_reset()
	LOC.apply_remote(get_tree(), LOC.STATE_TRUNK, "V_ONE", Vector3.ZERO)
	_check("客户端 TRUNK 回执 → 镜像 1 份 / is_stowed 成立",
		int(_scan()["count"]) == 1 and CoreCargo.is_stowed(_v),
		LOC.describe(get_tree()))
	LOC.apply_remote(get_tree(), LOC.STATE_TRUNK, "NoSuchVehicle", Vector3.ZERO)
	_check("holder 找不到时兜底不丢核心（T 不再莫名 0/4）",
		int(_scan()["count"]) == 1, str(LOC.last_remote_diagnostic))
	_check("镜像写入留可读诊断", str(LOC.last_remote_diagnostic.get("via", "")) != "",
		str(LOC.last_remote_diagnostic))
	fake.queue_free()


# ---------------------------------------------------------------- 8. 文案 / 协议 / 晚加入

func _test_no_internal_leak() -> void:
	var leak := false
	for r in _reasons:
		for bad in ["res://", "Inventory", "in_trunk", "FLAG", "seq", "null", "rpc", "ERROR"]:
			if r.contains(bad):
				leak = true
	_check("失败原因 0 次内部标识外泄，全部玩家可读中文", not leak, str(_reasons))


func _test_no_new_rpc() -> void:
	var f := FileAccess.open("res://games/duckov/scripts/net/net_service.gd", FileAccess.READ)
	var src := "" if f == null else f.get_as_text()
	if f != null:
		f.close()
	_check("未新增核心专属 RPC 方法（混版兼容）",
		src != "" and not src.contains("_srv_core_trunk") \
			and not src.contains("_cli_core_trunk_result"), "")
	_check("核心操作确实复用装卸 RPC 哨兵分支",
		src.contains("CORE_TRUNK_INDEX") and src.contains("core_trunk_note"), "")
	_check("回执补显式四态（不再靠三字段反推）",
		src.contains("core_trunk_state") and src.contains("core_trunk_holder"), "")
	var ui := FileAccess.open(
		"res://games/duckov/scripts/vehicle/vehicle_ui.gd", FileAccess.READ)
	var usrc := "" if ui == null else ui.get_as_text()
	if ui != null:
		ui.close()
	_check("后备箱面板保留可见的核心槽按钮与点击入口",
		usrc.contains("CoreTrunkBar") and usrc.contains("CoreTrunkButton") \
			and usrc.contains("_on_core_trunk_pressed") \
			and usrc.contains("_poll_core_trunk"), "")
	_check("核心槽按钮不做静默吞点击（状态文案常驻）",
		usrc.contains("_set_trunk_status(why") \
			and usrc.contains("_set_trunk_status(text"), "")


func _test_rejoin_state() -> void:
	_reset()
	_check("放入后再取准备快照", CoreCargo.apply(_v, _a, true) == "", "")
	var snap: Dictionary = _core.call("net_state")
	_check("权威状态快照带 in_trunk=true", bool(snap.get("in_trunk", false)), str(snap))
	_check("权威状态快照带 carrier 车名",
		str(snap.get("carrier", "")) == str(_v.name), str(snap))
	CoreCargo.apply(_v, _a, false)


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug44-core-trunk] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
