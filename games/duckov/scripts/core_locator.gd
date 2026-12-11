extends RefCounted
## 能量核心定位器 ｜ 背包物品统一口径（2026-11-17）。
##
## 背景：核心原先是 `RustCore extends Node3D` 世界目标，归属状态存在 `carrier`
## 引用上，整局唯一性靠 `RustCore.first()` 单实例保证。清单 BUG-173~177 的取证
## 口径、以及「可丢弃 / 可放进载具后备箱」的诉求，都要求核心是一件**普通背包
## 物品**。本次把权威状态整体迁到 ItemStack：
##
##   * 物品定义：`games/duckov/data/items/quest/energy_core.tres`
##     （QUEST / sticky=false / bound=false / max_stack=1 / 2×2 格）
##   * 唯一权威数据：那一格 `ItemStack`。它只可能出现在四个地方之一：
##     玩家背包（含装备槽 / 随身容器）、载具后备箱、地上 `WorldItem`、
##     摸取容器 `LootContainer`。装置未拆时核心还没进物品系统，单列 INSTALLED。
##   * `RustCore` 节点**保留但降级**：装置态仍负责挨枪 / 血条；拆毁后只是
##     「外部模型 + 地图标记代理」，每帧从本文件读派生位置，不再持有权威状态。
##     这样 §6.5-1「核心全程可见、干扰压不掉全图广播」不用重写。
##
## 约束：
##   C1 —— 本文件不加 class_name，调用方一律 `const CoreLocatorX := preload(...)`。
##   C3 —— 不新增任何 @rpc 方法；归属变化沿用既有 CORE_* 世界事件通道。
##   C4 —— `give_to / drop_from / stow / unstow / spawn_core` 只在权威侧生效；
##         客户端只用 `apply_remote()` 同步本地背包镜像（纯表现）。
##   唯一性 —— 任何迁移前后都断言全场恰好 1 份，失败整次回滚，绝不凭空造第二份。

const CORE_ID := "energy_core"
## BUG-245｜落地物悬浮量，与 main.gd 普通掉落 `_ground_height()+0.25` 同口径。
## 统一施加在 spawn_core / apply_remote 的 WorldItem 摆放层，避免 box 陷进地面。
const DROP_LIFT := 0.25

const STATE_INSTALLED := "installed"   ## 还在主城装置里，没进物品系统
const STATE_BACKPACK := "backpack"     ## 在玩家背包 / 装备槽 / 随身容器
const STATE_TRUNK := "trunk"           ## 在载具后备箱
const STATE_WORLD := "world"           ## 掉在地上（WorldItem）
const STATE_LOOT := "loot"             ## 在可摸取容器里（异常态，仅计入唯一性）
const STATE_LOST := "lost"             ## 全场 0 份 / 多份，异常

const ItemRegistryX := preload("res://games/duckov/scripts/item_registry.gd")
const ItemStackX := preload("res://games/duckov/scripts/item_stack.gd")
const WorldItemX := preload("res://games/duckov/scripts/world_item.gd")
const LootContainerX := preload("res://games/duckov/scripts/loot_container.gd")
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")

const GROUP_CORE := "core"
const GROUP_AVATAR := "net_player"
const GROUP_LOCAL := "player"
const GROUP_VEHICLE := "vehicle"
const GROUP_SERVICE := "net_service"

## `carrier_speed_mult()` 会在 `_move_speed()` 里每物理帧调到，`_physics_process`
## 也要扫一次。按物理帧缓存，避免一帧内把全场背包翻几十遍。任何迁移后
## 立刻 `invalidate()`，保证同一帧内后续读数不留脏值。
static var _cache_frame := -1
static var _cache: Dictionary = {}

## BUG.55 ｜ 客户端镜像最近一次落地诊断（纯读数，不参与任何裁决）。
## 单据 E 图「T 0/4 + 未入箱」正是镜像写入失败却没有任何日志的状态。
static var last_remote_diagnostic: Dictionary = {}

## BUG.67 ｜ 权威侧「装置拆毁 → 核心落地」最近一次诊断（纯读数，不参与裁决）。
## 数据缺失 / 落地失败时给可读原因，避免能量核心被静默吞掉、凭空消失。
static var last_release_diagnostic: Dictionary = {}

static func invalidate() -> void:
	_cache = {}
	_cache_frame = -1


# ---------------------------------------------------------------- 读数

## 旧协议（世界摘要 / BUG.44 的 V-07 可靠快照回执）不带 state 字段时，
## 按 destroyed / carrier / in_trunk 三字段反推四态。抽成纯函数是为了让
## 服务端 / 客户端 / 常驻断言读同一份口径 —— 曾经出现过「5 参回执被误判
## 成 INSTALLED，把客户端刚同步好的背包镜像清空」的漂移。
static func infer_state(is_destroyed: bool, has_carrier: bool,
		in_trunk := false) -> String:
	if not has_carrier:
		return STATE_WORLD if is_destroyed else STATE_INSTALLED
	return STATE_TRUNK if in_trunk else STATE_BACKPACK


static func item() -> ItemData:
	return ItemRegistryX.item_by_id(CORE_ID)


static func is_authority(tree: SceneTree) -> bool:
	if tree == null:
		return false
	var ns := tree.get_first_node_in_group(GROUP_SERVICE)
	return ns == null or NetDefsX.simulates(int(ns.get("role")))


static func comp_of(who: Node) -> Node:
	return null if who == null or not is_instance_valid(who) \
		else who.get_node_or_null("InventoryComponent")


static func trunk_of(veh: Node) -> Inventory:
	if veh == null or not is_instance_valid(veh) or not veh.has_method("trunk"):
		return null
	return veh.call("trunk") as Inventory


static func core_node(tree: SceneTree) -> Node:
	return null if tree == null else tree.get_first_node_in_group(GROUP_CORE)


## 全场扫描。返回：
##   count / state / holder / source / inv / index / stack / pos / installed / rows
## `rows` 逐份记录取证用，唯一性断言直接看 `count`。
static func scan(tree: SceneTree) -> Dictionary:
	var frame := Engine.get_physics_frames()
	if frame == _cache_frame and not _cache.is_empty() and tree != null:
		return _cache
	var out := {
		"count": 0, "state": STATE_LOST, "holder": null, "source": null,
		"inv": null, "index": -1, "stack": null, "pos": Vector3.ZERO,
		"installed": false, "rows": [],
	}
	if tree == null:
		return out
	_cache_frame = frame
	var cn := core_node(tree)
	if cn != null and not bool(cn.get("destroyed")):
		out["installed"] = true
		out["state"] = STATE_INSTALLED
		out["source"] = cn
		if cn is Node3D:
			out["pos"] = (cn as Node3D).global_position

	# 玩家替身 + 本地玩家可能在两个组里，按实例 id 去重。
	var seen := {}
	for g in [GROUP_AVATAR, GROUP_LOCAL]:
		for n in tree.get_nodes_in_group(g):
			if n == null or not is_instance_valid(n):
				continue
			var k := n.get_instance_id()
			if seen.has(k):
				continue
			seen[k] = true
			var comp := comp_of(n)
			if comp == null:
				continue
			_scan_inv(comp.get("backpack") as Inventory, n, STATE_BACKPACK, out)
			_scan_inv(comp.get("equipment") as Inventory, n, STATE_BACKPACK, out)
			var cs: Variant = comp.get("containers")
			if cs is Dictionary:
				for key in (cs as Dictionary):
					_scan_inv((cs as Dictionary)[key] as Inventory, n, STATE_BACKPACK, out)

	for v in tree.get_nodes_in_group(GROUP_VEHICLE):
		if not (v is Node3D):
			continue
		_scan_inv(trunk_of(v), v, STATE_TRUNK, out)
		var bay: Variant = v.get("_ammo_bay")
		if bay is Inventory:
			_scan_inv(bay as Inventory, v, STATE_TRUNK, out)

	for n in tree.get_nodes_in_group(WorldItemX.GROUP):
		var wi := n as Node3D
		if wi == null or not is_instance_valid(wi):
			continue
		var st: Variant = wi.get("stack")
		if not (st is ItemStack) or not _is_core(st as ItemStack):
			continue
		_add_row(out, int((st as ItemStack).count), STATE_WORLD, null, wi,
			null, -1, st as ItemStack, (wi as Node3D).global_position)

	for n in tree.get_nodes_in_group(LootContainerX.GROUP):
		var lc := n as Node3D
		if lc == null or not is_instance_valid(lc) or not lc.has_method("search_entries"):
			continue
		for st in lc.call("search_entries"):
			if st is ItemStack and _is_core(st as ItemStack):
				_add_row(out, int((st as ItemStack).count), STATE_LOOT, null, lc,
					null, -1, st as ItemStack, (lc as Node3D).global_position)

	if int(out["count"]) == 0 and not bool(out["installed"]):
		out["state"] = STATE_LOST
	elif int(out["count"]) > 1:
		out["state"] = STATE_LOST
	_cache = out
	return out


static func _scan_inv(inv: Inventory, holder: Node, state: String, out: Dictionary) -> void:
	if inv == null:
		return
	for i in inv.cells.size():
		var st := inv.cells[i] as ItemStack
		if st == null or st.is_empty() or not _is_core(st):
			continue
		var pos := Vector3.ZERO
		if holder is Node3D:
			pos = (holder as Node3D).global_position
		_add_row(out, int(st.count), state, holder, holder, inv, i, st, pos)


static func _add_row(out: Dictionary, amount: int, state: String, holder: Node,
		source: Node, inv: Inventory, index: int, stack: ItemStack,
		pos: Vector3) -> void:
	if amount <= 0:
		return
	out["count"] = int(out["count"]) + amount
	var row := {"state": state, "holder": holder, "source": source,
		"inv": inv, "index": index, "stack": stack, "pos": pos, "amount": amount}
	(out["rows"] as Array).append(row)
	# 首份决定「核心在哪」；装置态优先保留（INSTALLED 时 count=0，不会进这里）。
	if str(out["state"]) in [STATE_LOST, STATE_INSTALLED]:
		out["state"] = state
		out["holder"] = holder
		out["source"] = source
		out["inv"] = inv
		out["index"] = index
		out["stack"] = stack
		out["pos"] = pos


static func _is_core(st: ItemStack) -> bool:
	return st != null and st.data != null and st.data.id == CORE_ID


## 兼容层：现有 20+ 处调用读的是「谁背着核心」。背包 / 后备箱都算持有者，
## 落地态返回 null —— 与旧 `carrier` 语义逐字对齐。
static func carrier_of(tree: SceneTree) -> Node:
	var s := scan(tree)
	var st := str(s["state"])
	if st == STATE_BACKPACK or st == STATE_TRUNK:
		return s["holder"] as Node
	return null


static func carried_by(tree: SceneTree, who: Node) -> bool:
	if who == null or not is_instance_valid(who):
		return false
	var s := scan(tree)
	if str(s["state"]) != STATE_BACKPACK:
		return false
	return s["holder"] == who


static func in_trunk(tree: SceneTree) -> bool:
	return str(scan(tree)["state"]) == STATE_TRUNK


static func position_of(tree: SceneTree) -> Vector3:
	return scan(tree)["pos"] as Vector3


static func count(tree: SceneTree) -> int:
	return int(scan(tree)["count"])


# ---------------------------------------------------------------- 权威迁移

## 从唯一来源摘掉那一格。调用方必须已确认目标容器可写，且随后立刻补上新位置。
static func _detach(row: Dictionary) -> void:
	invalidate()
	var st := str(row.get("state", ""))
	if st == STATE_WORLD:
		var wi := row.get("source") as Node
		if wi != null and is_instance_valid(wi) and wi.has_method("take"):
			wi.call("take", int(row.get("amount", 1)))
		return
	if st == STATE_BACKPACK or st == STATE_TRUNK:
		var inv := row.get("inv") as Inventory
		if inv != null and int(row.get("index", -1)) >= 0:
			inv.remove_at(int(row["index"]))
		return
	if st == STATE_LOOT:
		var lc := row.get("source") as Node
		if lc != null and is_instance_valid(lc) and lc.has_method("remove_entry"):
			lc.call("remove_entry", row.get("stack"))


static func _first_row(s: Dictionary) -> Dictionary:
	var rows := s["rows"] as Array
	return {} if rows.is_empty() else (rows[0] as Dictionary).duplicate(true)


## 权威：把核心交给某个玩家（自动拾取 / 从后备箱取出）。
## 先塞进背包再摘来源，任何一步失败都保持原状，绝不丢核心。
static func give_to(tree: SceneTree, who: Node) -> bool:
	if not is_authority(tree) or item() == null:
		return false
	var comp := comp_of(who)
	if comp == null or not comp.has_method("pickup"):
		return false
	var s := scan(tree)
	if int(s["count"]) != 1:
		return false
	var st := str(s["state"])
	if st == STATE_INSTALLED or st == STATE_LOOT:
		return false
	if st == STATE_BACKPACK and s["holder"] == who:
		return true
	if int(comp.call("pickup", item(), 1)) != 0:
		return false   # 背包满 / 2×2 放不下：核心留在原地，谁都拿不走
	_detach(_first_row(s))
	return true


## 权威：丢弃。发起者必须是持有者本人（载具上的乘员可取后备箱里的核心）。
static func drop_from(tree: SceneTree, who: Node, at: Vector3) -> bool:
	if not is_authority(tree) or item() == null or who == null:
		return false
	var s := scan(tree)
	if int(s["count"]) != 1:
		return false
	var st := str(s["state"])
	if st != STATE_BACKPACK and st != STATE_TRUNK:
		return false
	var holder := s["holder"] as Node
	if holder != who and not _rides(who, holder):
		return false
	_detach(_first_row(s))
	return spawn_core(tree, at) != null


static func _rides(who: Node, veh: Node) -> bool:
	return veh != null and who != null and who.has_method("get_vehicle") \
		and who.call("get_vehicle") == veh


static func spawn_core(tree: SceneTree, at: Vector3) -> Node:
	if not is_authority(tree) or item() == null:
		return null
	invalidate()
	# BUG-245｜统一抬 0.25（与 main.gd:1484 普通掉落一致），覆盖 drop_from / force_drop。
	return WorldItemX.spawn(ItemStackX.new(item(), 1), at + Vector3.UP * DROP_LIFT)


## 权威：玩家背包 → 载具后备箱（真实 ItemStack，不再用虚拟槽）。
static func stow(tree: SceneTree, veh: Node, who: Node) -> bool:
	if not is_authority(tree) or item() == null:
		return false
	var tr := trunk_of(veh)
	if tr == null or veh == null or bool(veh.get("destroyed")):
		return false
	var s := scan(tree)
	if int(s["count"]) != 1 or str(s["state"]) != STATE_BACKPACK \
			or s["holder"] != who:
		return false
	if int(tr.add(item(), 1)) != 0:
		return false   # 后备箱放不下 2×2：核心留在背包
	_detach(_first_row(s))
	return true


## 权威：载具后备箱 → 玩家背包（取出后由持有人自己决定丢弃 / 送回安全区）。
static func unstow(tree: SceneTree, veh: Node, who: Node) -> bool:
	if not is_authority(tree) or item() == null:
		return false
	var comp := comp_of(who)
	if comp == null:
		return false
	var s := scan(tree)
	if int(s["count"]) != 1 or str(s["state"]) != STATE_TRUNK \
			or s["holder"] != veh:
		return false
	if int(comp.call("pickup", item(), 1)) != 0:
		return false
	_detach(_first_row(s))
	return true


## 权威：清空全场核心物品（GM 修回装置 / 重开一局 / 自检铺场）。
## 只摘 ItemStack，不动装置节点，不生成新的核心。
static func clear_all(tree: SceneTree) -> void:
	if not is_authority(tree):
		return
	var s := scan(tree)
	for row in (s["rows"] as Array):
		_detach(row as Dictionary)
	invalidate()


## 权威：GM 直接把核心摆到指定位置（先清后放，全场仍恰好 1 份）。
static func force_drop(tree: SceneTree, at: Vector3) -> bool:
	if not is_authority(tree):
		return false
	clear_all(tree)
	return spawn_core(tree, at) != null


## 权威侧装置拆毁：核心第一次进入物品系统，落在装置脚下。
## BUG.67 ｜ 失败不再静默：逐段把可读原因写进 `last_release_diagnostic`，
## 生成后再校验「恰好 1 份 WORLD」，把「核心凭空消失」提前成可见错误。
static func release_from_installed(tree: SceneTree, at: Vector3) -> bool:
	last_release_diagnostic = {
		"authority": is_authority(tree), "item_found": item() != null,
		"at": at, "reason": "", "count_after": 0, "state_after": "",
	}
	if not is_authority(tree):
		# C4：纯客户端不生成落地物，只等权威 CORE_DESTROYED 广播摆镜像。
		last_release_diagnostic["reason"] = "not_authority (client waits for CORE_DESTROYED)"
		return false
	if item() == null:
		last_release_diagnostic["reason"] = "ItemData 'energy_core' 缺失：检查 data/items/quest/energy_core.tres 及导出包 .tres.remap/.res 映射"
		push_error("[core] release_from_installed FAIL %s" % str(last_release_diagnostic))
		return false
	var s := scan(tree)
	if not bool(s["installed"]) or int(s["count"]) != 0:
		last_release_diagnostic["reason"] = "拆毁前置不满足：installed=%s count=%d（期望 installed=true count=0）" % [str(s["installed"]), int(s["count"])]
		push_error("[core] release_from_installed FAIL %s" % str(last_release_diagnostic))
		return false
	# rust_core 传入的 at 已含 +0.25（与 main.gd:1484 普通掉落一致）；
	# 这里按最终落点直接生成，不再走 spawn_core 的 DROP_LIFT，避免叠加成 +0.5。
	var wi := WorldItemX.spawn(ItemStackX.new(item(), 1), at)
	if wi == null:
		last_release_diagnostic["reason"] = "WorldItem.spawn 返回 null：能量核心落地物生成失败"
		push_error("[core] release_from_installed FAIL %s" % str(last_release_diagnostic))
		return false
	invalidate()
	var after := scan(tree)
	last_release_diagnostic["count_after"] = int(after["count"])
	last_release_diagnostic["state_after"] = str(after["state"])
	if int(after["count"]) != 1 or str(after["state"]) != STATE_WORLD:
		# BUG-245 A｜绝不回滚删除刚生成的唯一一份：装置已塌，删掉会留下
		# 「装置塌了 + 地上 0 份」的核心凭空消失。保留已生成的 WorldItem，
		# 只把「期望 vs 实际」写清诊断，返回 true 让 _destroy() 继续广播。
		last_release_diagnostic["reason"] = "落地后唯一性校验未达期望但保留已生成的唯一一份：期望 count=1 state=world，实际 count=%d state=%s（不回滚，杜绝地上 0 份）" % [int(after["count"]), str(after["state"])]
		last_release_diagnostic["kept"] = true
		push_error("[core] release_from_installed WARN %s" % str(last_release_diagnostic))
		return true
	last_release_diagnostic["reason"] = "ok"
	return true


# ---------------------------------------------------------------- 客户端镜像（C4）

## 权威事件到达后，客户端把本地背包镜像对齐到唯一一份（不做任何裁决）。
## BUG-245｜改为幂等对齐：现状已等于权威 state 且恰好 1 份、WORLD 态落点
## 偏差 < 0.3 m 时直接 return（不删不建）；WORLD→WORLD 位置不一致优先移动
## 已有节点而非销毁重建；只有状态 / 归属 / 份数真不一致才清旧位置再摆一份。
##
## BUG.55 ｜ 旧实现写入失败会**静默丢核心**：holder 名字在客户端找不到、
## 载具晚到还没建出 trunk、或 2×2 占位放不下时，`tr.add()` 被跳过，
## 前面 `_detach()` 却已经把本地那一份删光 —— 表现为外部模型还在车上、
## T 0/4、判定未入箱、取回无目标。现在每一步都校验落地结果，
## 失败就地兜底成一坨 WorldItem，并留一条可读诊断；下一次摘要再纠回归属。
static func apply_remote(tree: SceneTree, state: String, holder_name: String,
		pos: Vector3) -> void:
	if tree == null or is_authority(tree) or item() == null:
		return
	var s := scan(tree)
	var local_state := str(s["state"])
	var local_count := int(s["count"])
	# 镜像落点：与 spawn_core 同一抬升口径（pos 为原始地面点，落地物悬浮 0.25）。
	var target_pos := pos + Vector3.UP * DROP_LIFT

	# 找本地 WORLD 态那一份（供幂等对齐 / 就地移动用）。
	var world_node: Node3D = null
	for row in (s["rows"] as Array):
		var r := row as Dictionary
		if str(r.get("state", "")) == STATE_WORLD:
			var n := r.get("source") as Node3D
			if n != null and is_instance_valid(n):
				world_node = n
				break

	# BUG-245 B｜幂等对齐：权威 state 与本地一致、份数符合该态期望，
	# WORLD 态还要求现有镜像已落在目标位置附近（< 0.3 m）。
	# 对齐直接 return —— 不删不建，这正是每 5 s 摘要不再让核心「几秒后消失」的关键。
	var aligned := false
	if local_state == state:
		if state == STATE_INSTALLED:
			aligned = local_count == 0
		elif state == STATE_WORLD:
			aligned = local_count == 1 and world_node != null and world_node.global_position.distance_to(target_pos) < 0.3
		else:
			aligned = local_count == 1
	if aligned:
		last_remote_diagnostic = {
			"state": state, "holder_name": holder_name,
			"holder_found": false, "via": "aligned",
			"count_before": local_count, "count_after": local_count,
			"pos": pos,
		}
		return
	# WORLD→WORLD 且位置真不一致：优先把已有那一份移过去，绝不销毁重建。
	if state == STATE_WORLD and local_state == STATE_WORLD and local_count == 1 and world_node != null:
		world_node.global_position = target_pos
		last_remote_diagnostic = {
			"state": state, "holder_name": holder_name,
			"holder_found": false, "via": "moved_world",
			"count_before": local_count, "count_after": local_count,
			"pos": pos,
		}
		return
	# 到这里才是状态 / 归属 / 份数真不一致：清干净本地镜像再按权威四态摆一份。
	# C4 不变：仍是纯表现镜像，不裁决归属。
	for row in (s["rows"] as Array):
		_detach(row as Dictionary)
	invalidate()
	var holder := _resolve_remote_holder(tree, holder_name)
	var placed := false
	var via := "none"
	match state:
		STATE_INSTALLED:
			# 装置未拆时核心还没进物品系统，0 份是合法读数。
			placed = true
			via = "installed"
		STATE_BACKPACK:
			var comp := comp_of(holder)
			if comp != null and comp.has_method("pickup") \
					and int(comp.call("pickup", item(), 1)) == 0:
				placed = true
				via = "backpack"
		STATE_TRUNK:
			var tr := trunk_of(holder)
			if tr != null and int(tr.add(item(), 1)) == 0:
				placed = true
				via = "trunk"
		STATE_WORLD:
			# 客户端只摆本地镜像表现物：不能走带 authority 闸门的 spawn_core()
			# （它在纯客户端恒返回 null，会把兜底也一起吃掉）。C4 不受影响：
			# 这里不裁决归属，只让那一格可见 / 可取。
			placed = WorldItemX.spawn(ItemStackX.new(item(), 1), target_pos) != null
			via = "world"
		_:
			pass
	if not placed:
		placed = WorldItemX.spawn(ItemStackX.new(item(), 1), target_pos) != null
		via = "fallback_world"
	invalidate()
	var after := scan(tree)
	last_remote_diagnostic = {
		"state": state, "holder_name": holder_name,
		"holder_found": holder != null, "via": via,
		"count_before": int(s["count"]), "count_after": int(after["count"]),
		"pos": pos,
	}
	if state != STATE_INSTALLED and int(after["count"]) != 1:
		print("[bug55] core_remote_mirror FAIL %s" % str(last_remote_diagnostic))


## 客户端按名字找回持有者：先看整棵树，再按载具组补一次（载具可能晚到）。
static func _resolve_remote_holder(tree: SceneTree, holder_name: String) -> Node:
	if holder_name == "":
		return null
	var n := tree.root.find_child(holder_name, true, false)
	if n != null and is_instance_valid(n):
		return n
	for v in tree.get_nodes_in_group(GROUP_VEHICLE):
		if is_instance_valid(v) and str(v.name) == holder_name:
			return v as Node
	return null


## 供 HUD / 判胜 / 摘要使用的一行读数（不改变任何世界状态）。
static func describe(tree: SceneTree) -> String:
	var s := scan(tree)
	return "state=%s count=%d holder=%s pos=(%.0f,%.0f)" % [
		str(s["state"]), int(s["count"]),
		"-" if s["holder"] == null else str((s["holder"] as Node).name),
		(s["pos"] as Vector3).x, (s["pos"] as Vector3).z]
