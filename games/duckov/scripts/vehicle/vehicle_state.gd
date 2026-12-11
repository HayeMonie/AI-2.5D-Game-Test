class_name VehicleState
extends RefCounted
## 载具状态序列化层（V-07）：把一台车的运行期状态打包成字典、再从字典还原回去。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。**状态仍然挂在车身上**
## （`v.fuel` / `v.hp` / `v.parts` / `v._trunk` / `v._ammo_bay` / `v._seats` …），
## 这里只放"怎么打包、怎么还原"，跟既有的 damage / crew / logistics / cargo / fuel
## 五层是同一套路子。
##
## ⚠ 范围边界：**只做读写，不做跨局**。这层不认识任何存档系统、不落盘、不接
## SaveManager，也不负责"什么时候存"。它只保证一件事 ——
##   `deserialize(serialize(v))` 之后，逐字段和存之前一致（浮点用近似比较）。
## 跨局持久化是后面 V-08 那类条目的事，那时候它可以直接复用这里的字典。
##
## 覆盖的七类状态（括号里是存在哪）：
##   1. 油量        `v.fuel`                      （vehicle.gd，规则在 vehicle_logistics.gd）
##   2. 油料类型    `v.fuel_type`                 （vehicle.gd，规则在 vehicle_fuel.gd）
##   3. 耐久 hp     `v.hp` + destroyed / taken    （vehicle.gd，规则在 vehicle_damage.gd）
##   4. 部件 parts  `v.parts` / `v.parts_max`     （vehicle.gd，规则在 vehicle_damage.gd）
##   5. 后备箱      `v._trunk`（Inventory）       （规则在 vehicle_logistics.gd）
##   6. 专属弹槽    `v._ammo_bay`（Inventory）    （规则在 vehicle_cargo.gd）
##   7. 硬点余弹    `v._hp_ammo` / `_hp_mag` / `_hp_loose` / `_gripped`
##
## 席位**不进存档包**（BUG.23）：`_seats` 是联机权威状态，由带 `seat_seq` 的
## `_cli_vehicles` / `VEHICLE_EVENT` 单向写入。旧快照里的 `seats` 键读到时直接
## 忽略，否则一份迟到的可靠快照会把新座位表覆盖回去。读档 / 晚加入的座位恢复
## 由服务器下一次位姿包或事件包完成。
##
## ---------------------------------------------------------------- 刻意不存的
## 下面这些**不进字典**，理由是它们要么装的是节点引用、要么是每帧在走的计时器，
## 存下来只会得到悬空引用或"读档瞬间就过期"的数。列在这里是为了下一个加字段的人
## 不用重新推导一遍（也免得有人以为它们是漏项补进来）：
##   `_hose`        V-36 软管连接（{"target": Node, "why": String}）。**经 v36 确认
##                  不持久化**：`target` 是节点引用，跨局读回来必然悬空；"连着一根
##                  管子"也没有跨局意义 —— 读档时按 5 m 重新判定一次即可。
##                  ⚠ 因此这里**没有** `K_HOSE` 键：存半个（只存 why）会破坏本层的
##                  硬契约（往返后逐字段一致），宁可整个不存。
##   `_fuel_burning` / `_fuel_fuse`   V-16 油箱点燃倒计时（每帧在走）
##   `_hp_timer`    挂点射速冷却；`_xfer` / `_xfer_note`  V-32 装卸读条（读条中途
##                  存档本来就该断掉）
##   `_fx_timer` / `_oil_timer` / `_glass_cracked`  V-43 表现层
##   `_speed` / `_heading`  位姿。联机走 `Vehicle.net_apply()`，不属于"状态"
## 真要跨局的那天（V-08 那类条目）再挑有价值的补，别在这儿顺手加。

# 同 `vehicle.gd`：用 preload 引同层模块，不依赖 `.godot` 的全局类缓存
const VehicleItems := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

## 字典格式版本。以后改字段布局就 +1，读档侧按版本分流（现在只有 1）
const VERSION := 1

const K_VERSION := "v"
const K_DEF := "def_id"
const K_NODE := "node"
const K_FUEL := "fuel"
const K_FUEL_TYPE := "fuel_type"
const K_HP := "hp"
const K_DESTROYED := "destroyed"
const K_TAKEN := "taken"
const K_PARTS := "parts"
const K_PARTS_MAX := "parts_max"
const K_TRUNK := "trunk"
const K_BAY := "ammo_bay"
const K_HP_AMMO := "hp_ammo"
const K_HP_MAG := "hp_mag"
const K_HP_LOOSE := "hp_loose"
const K_GRIPPED := "gripped"
## 旧版快照遗留键：只为读时显式忽略，不再由 `serialize()` 生成。
const K_SEATS := "seats"

# 一个 Inventory 的子键
const K_CAP := "cap"
const K_COLS := "cols"
const K_NAME := "name"
const K_LOCK := "lock"
const K_CELLS := "cells"
# 一格 ItemStack 的子键
const K_ID := "id"
const K_N := "n"
const K_DUR := "dur"
const K_LOSS := "loss"
const K_GEN := "gen"
# 一个席位的子键
const K_NET := "net"
const K_PATH := "path"
const K_AMMO_STOCK := "ammo_stock"

## 买车交付的默认装弹：满弹仓 + 弹槽一箱 + 未拆封散弹 0 发。
## 三组数只在这里定一次，`stock_new_vehicle()` 与 `serialize()` 都读同一份。
const DEFAULT_BAY_BOXES := 1
const DEFAULT_LOOSE_ROUNDS := 0


# ---------------------------------------------------------------- 存

## BUG-96/97 ｜ 权威侧交车的明确装弹初值。返回 K_HP_AMMO / K_HP_MAG /
## K_HP_LOOSE 三个快照键，另带弹槽箱数，便于交付链一次读完三组读数。
## 没有挂点 / 没有弹槽的档位一律 0；客户端镜像不凭档位猜弹。
static func default_ammo_rows(v: Node) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {K_HP_AMMO: 0, K_HP_MAG: 0, K_HP_LOOSE: 0, K_AMMO_STOCK: 0}
	var def := v.get("def") as Dictionary
	if def == null:
		def = VehicleDefsX.get_def(str(v.get("def_id")))
	var hpd := def.get("hardpoint", {}) as Dictionary
	if hpd.is_empty():
		return {K_HP_AMMO: 0, K_HP_MAG: 0, K_HP_LOOSE: 0, K_AMMO_STOCK: 0}
	var mag := maxi(int(hpd.get("mag", 0)), 0)
	var stock := DEFAULT_BAY_BOXES if v.get("_ammo_bay") != null else 0
	return {
		K_HP_AMMO: mag,
		K_HP_MAG: mag,
		K_HP_LOOSE: DEFAULT_LOOSE_ROUNDS,
		K_AMMO_STOCK: stock,
	}


## 打包一台车。返回的是纯数据（Dictionary / Array / float / int / String / bool），
## 可以直接 `var_to_str` / JSON 化 —— 但这一步不在本层职责内（见类头"只做读写"）。
static func serialize(v) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {}
	var ammo := default_ammo_rows(v)
	var hp_ammo := int(v._hp_ammo)
	var hp_mag := int(v._hp_mag)
	var hp_loose := int(v._hp_loose)
	var bay := v._ammo_bay as Inventory
	# 首次快照：买车装配前的车仍是本机默认满弹仓，这里按权威默认行补齐弹槽与散弹。
	# 已装配 / 打过枪 / 改过数的车一律读运行期状态，不覆盖实际读数。
	if bay != null and not bool(v.get_meta(K_AMMO_STOCK, false)) \
			and hp_ammo == hp_mag and hp_ammo == int(ammo[K_HP_AMMO]) \
			and hp_loose == 0 and bay.used_count() == 0:
		VehicleItems.add_to(bay, VehicleItems.ammo_box(), int(ammo[K_AMMO_STOCK]))
		v.set_meta(K_AMMO_STOCK, true)
		hp_ammo = int(ammo[K_HP_AMMO])
		hp_mag = int(ammo[K_HP_MAG])
		hp_loose = int(ammo[K_HP_LOOSE])
	return {
		K_VERSION: VERSION,
		K_DEF: str(v.def_id),
		K_NODE: str(v.get_path()),
		# 1) 油量 + 2) 油料类型
		K_FUEL: float(v.fuel),
		K_FUEL_TYPE: str(v.fuel_type),
		# 3) 耐久（destroyed / taken 一起带：hp=0 但没炸、和炸过是两种状态）
		K_HP: float(v.hp),
		K_DESTROYED: bool(v.destroyed),
		K_TAKEN: bool(v.taken),
		# 4) 部件（含四轮车 "tire" 聚合镜像：它是四轮里的最低值，存回原值即可）
		K_PARTS: _num_dict(v.parts),
		K_PARTS_MAX: _num_dict(v.parts_max),
		# 5) 后备箱 + 6) 专属弹槽（没有的档位是空字典，还原回 null）
		K_TRUNK: inv_to_dict(v._trunk),
		K_BAY: inv_to_dict(v._ammo_bay),
		# 8) 硬点余弹：弹仓里剩的 / 弹仓上限 / 拆开没装进去的散弹 / 有没有人握着
		K_HP_AMMO: hp_ammo,
		K_HP_MAG: hp_mag,
		K_HP_LOOSE: hp_loose,
		K_GRIPPED: bool(v._gripped),
	}


# ---------------------------------------------------------------- 读

## 还原一台车。只写状态字段，不重建节点、不刷 spawn、不动 `def` / 外观。
## 缺键的字段保持原样（老档 / 手抄的字典不会把车洗成空车）。
static func deserialize(v, data: Dictionary) -> void:
	if v == null or not is_instance_valid(v) or data == null or data.is_empty():
		return
	# 缺弹药键的旧包 / 空弹包必须把本地镜像的出生满弹仓清掉，再按权威默认行还原。
	# 空字典仍是"整包不动"（既有 vehicle_state_test 断言），只处理有内容的包。
	var defaults := default_ammo_rows(v)
	if data.has(K_FUEL):
		v.fuel = float(data[K_FUEL])
	if data.has(K_FUEL_TYPE):
		v.fuel_type = str(data[K_FUEL_TYPE])
	if data.has(K_HP):
		v.hp = float(data[K_HP])
	if data.has(K_DESTROYED):
		v.destroyed = bool(data[K_DESTROYED])
	if data.has(K_TAKEN):
		v.taken = bool(data[K_TAKEN])
	if data.has(K_PARTS):
		v.parts = _num_dict(data[K_PARTS])
	if data.has(K_PARTS_MAX):
		v.parts_max = _num_dict(data[K_PARTS_MAX])
	if data.has(K_TRUNK):
		# BUG.55R：旧存档 / 旧服务器快照按 4 列存小容量后备箱，读回来会变回
		# 1 行，2×2 核心又放不下。这里只在后备箱分支做列数归一。
		v._trunk = inv_from_dict(data[K_TRUNK], true)
	if data.has(K_BAY):
		v._ammo_bay = inv_from_dict(data[K_BAY])
	if data.has(K_HP_AMMO) or data.has(K_HP_MAG) or data.has(K_HP_LOOSE):
		v._hp_ammo = int(data.get(K_HP_AMMO, defaults[K_HP_AMMO]))
		v._hp_mag = int(data.get(K_HP_MAG, defaults[K_HP_MAG]))
		v._hp_loose = int(data.get(K_HP_LOOSE, defaults[K_HP_LOOSE]))
	elif data.has(K_TRUNK) or data.has(K_BAY):
		v._hp_ammo = int(defaults[K_HP_AMMO])
		v._hp_mag = int(defaults[K_HP_MAG])
		v._hp_loose = int(defaults[K_HP_LOOSE])
	v.set_meta(K_AMMO_STOCK, true)
	if data.has(K_GRIPPED):
		v._gripped = bool(data[K_GRIPPED])
	# BUG.23：旧包 / 手写字典里的 seats 不写 `_seats`，席位只认带序号的联机通道。


# ---------------------------------------------------------------- Inventory

## Inventory -> 字典；null / 不存在的容器返回空字典（还原时空字典 = null）。
## 一格一堆按 `ItemData.id` 存：载具那几种补给品是代码里现造的（没有资源路径），
## 按 resource_path 认物品会互相认错（见 `VehicleItems.add_to` 的注）。
static func inv_to_dict(inv: Inventory) -> Dictionary:
	if inv == null:
		return {}
	var cells: Array = []
	for index in inv.cells.size():
		var s := inv.get_stack(index)
		if s == null or s.is_empty() or s.data == null:
			cells.append(null)
			continue
		var row := {
			K_ID: str(s.data.id),
			K_N: int(s.count),
			K_DUR: float(s.durability),
			K_LOSS: float(s.durability_loss),
			K_GEN: int(s.generation),
		}
		if inv.is_rotated(index):
			row["rotated"] = true
		if s.data.weapon != null:
			row["build_id"] = s.weapon_build_id
			row["part_ids"] = s.weapon_part_ids.duplicate()
			row["parts_weight"] = s.weapon_parts_weight
			row["ammo_id"] = s.weapon_ammo_id
		cells.append(row)
	return {
		K_CAP: int(inv.capacity),
		K_COLS: int(inv.columns),
		K_NAME: str(inv.display_name),
		K_LOCK: (inv.locked as Array).duplicate(),
		K_CELLS: cells,
	}


## 字典 -> Inventory；空字典 / null 返回 null（摩托那种没有后备箱的档位）。
static func inv_from_dict(d, normalize_trunk := false) -> Inventory:
	if d == null or typeof(d) != TYPE_DICTIONARY:
		return null
	var dd := d as Dictionary
	if dd.is_empty():
		return null
	var cap := int(dd.get(K_CAP, 1))
	var cols := int(dd.get(K_COLS, 1))
	var old_cols := cols
	# BUG.55R ｜ 兼容旧存档：cap<=4 且 cols>2 会把后备箱压成 1 行。
	# 归一到 2 列（格子数不变），再 reflow 把 1×1 货物重排进 2 行网格；
	# 旧网格本来就放不进 2×2 物品，所以 reflow 不会丢多格物品。
	if normalize_trunk and cap <= 4 and cols > 2:
		cols = 2
	var inv := Inventory.new(cap, cols)
	inv.display_name = str(dd.get(K_NAME, ""))
	var lock: Array[int] = []
	for i in (dd.get(K_LOCK, []) as Array):
		lock.append(int(i))
	inv.locked = lock
	var src := dd.get(K_CELLS, []) as Array
	inv.cells.clear()
	inv.cells.resize(inv.capacity)
	for i in mini(src.size(), inv.capacity):
		inv.cells[i] = _stack_from_dict(src[i])
		if inv.cells[i] != null and src[i] is Dictionary:
			inv.set_rotated(i, bool(src[i].get("rotated", false)))
	# 列数变过：按新网格重排一次，避免旧索引把多格物品挂在越界锚点上。
	if normalize_trunk and cols != old_cols:
		inv.reflow()
	return inv


static func _stack_from_dict(d) -> ItemStack:
	if d == null or typeof(d) != TYPE_DICTIONARY:
		return null
	var dd := d as Dictionary
	var id := str(dd.get(K_ID, ""))
	if id == "":
		return null
	var data := item_data(id)
	if data == null:
		push_warning("[vehicle_state] 未知物品 id，该格留空: %s" % id)
		return null
	var s := ItemStack.new(data, maxi(int(dd.get(K_N, 1)), 1))
	s.durability = float(dd.get(K_DUR, s.durability))
	s.durability_loss = float(dd.get(K_LOSS, 0.0))
	s.generation = int(dd.get(K_GEN, 0))
	if data.weapon != null:
		s.weapon_build_id = str(dd.get("build_id", ""))
		s.weapon_part_ids = (dd.get("part_ids", {}) as Dictionary).duplicate()
		s.weapon_parts_weight = float(dd.get("parts_weight", 0.0))
		s.weapon_ammo_id = str(dd.get("ammo_id", ""))
	return s


## 物品 id -> ItemData：先问载具补给品（代码现造的那几个），再问全局物品目录。
static func item_data(id: String) -> ItemData:
	var d := VehicleItems.by_id(id)
	if d != null:
		return d
	return ItemRegistry.item_by_id(id)


# ---------------------------------------------------------------- 比对（测试用）

## 两份存档字典逐字段相等（浮点按 eps 近似）。测试断言"往返一致"就靠它，
## 不用在测试里手抄一遍所有字段。
static func state_equal(a: Dictionary, b: Dictionary, eps := 0.0001) -> bool:
	if a.size() != b.size():
		return false
	for k in a:
		if not b.has(k):
			return false
		if not _val_equal(a[k], b[k], eps):
			return false
	return true


static func _val_equal(x, y, eps: float) -> bool:
	if typeof(x) != typeof(y):
		return false
	if typeof(x) == TYPE_FLOAT:
		return absf(float(x) - float(y)) <= eps
	if typeof(x) == TYPE_ARRAY:
		var ax := x as Array
		var ay := y as Array
		if ax.size() != ay.size():
			return false
		for i in ax.size():
			if not _val_equal(ax[i], ay[i], eps):
				return false
		return true
	if typeof(x) == TYPE_DICTIONARY:
		var dx := x as Dictionary
		var dy := y as Dictionary
		if dx.size() != dy.size():
			return false
		for k in dx:
			if not dy.has(k) or not _val_equal(dx[k], dy[k], eps):
				return false
		return true
	if typeof(x) == TYPE_VECTOR3:
		return (x as Vector3).distance_to(y as Vector3) <= eps
	return x == y


static func _num_dict(src) -> Dictionary:
	var out: Dictionary = {}
	if src == null:
		return out
	var d := src as Dictionary
	for k in d:
		out[str(k)] = float(d[k])
	return out
