extends Node
class_name InventoryComponent
## 角色身上的"背包 + 装备"：一个 Node 把两者串起来，UI 和外围系统都问它。
##
## 数值基准照搬鸭科夫（角色 StatCollection 解包值）：
## 背包基准 10 格、负重上限 45 kg、生命 40、能量 100、水分 100；
## 背包格数由背包槽那件装备提供，负重超出上限会降移速（Buff_Weight_* 四档）。
##
## 身上挂了 AttributesComponent（属性表 / 血量 / 耐力 / buff）时，
## 负重、护甲、背包格数这些全部推给它，这里只管"东西在哪一格"；
## 没挂就退回 ItemDefs 的常量自己算，方便单独跑数据自检。

## BUG.64 r2：WeaponBuildStore 用 preload 静态引用（C1）；后缀 Script 避开与
## 其 class_name 的重名冲突（同名 const 会遮蔽全局类，导致脚本解析失败）。
const Gunstxn := preload("res://games/duckov/scripts/gunsmith_transaction.gd")
signal gunsmith_result(build_id: String, ok: bool, message: String)
const WeaponBuildStoreScript := preload("res://games/duckov/scripts/weapon_build_store.gd")

signal changed
signal vitals_changed
signal notice(text: String)
## BUG-87/88/89：权威侧（含 OFFLINE）每次成功使用消耗品后发一次。
## effects 里的 healed / fed / drank 来自真实 Health / Vitals 结算，飘字与
## NetService 回执都读这一份数据；客户端 apply_authoritative_use() 不发此信号。
signal use_settled(effects: Dictionary)

var backpack: Inventory = null
var equipment: Equipment = null
var vitals: Vitals = null
## 挂上之后，护甲 / 负重 / 治疗都走属性系统，这里只负责"东西在哪一格"。
var attributes: AttributesComponent = null:
	set(a):
		attributes = a
		# 属性系统自己那份 Vitals 才是活的。接得晚的时候（player 在 _ready 里
		# 才把属性组件挂上来）_ready 已经自建了一份，这里必须换过去，否则
		# 喝完水界面上的水分 / 能量一动不动。
		if a != null and a.vitals != null:
			vitals = a.vitals
## ItemStack 实例 id -> Inventory（容器类物品自己的格子）
var containers: Dictionary = {}
## 快捷栏：存的是**背包里那几堆的引用**，不是复制品。
## 这样物品仍只有一份账，移动 / 掉落 / 被搜走都会立刻反映到快捷栏上。
var quick: Array[ItemStack] = []
## 现金（鸭科夫的 Item_Cash / 存款）。本人这份挂在通用钱包 `Wallet` 上：
## 开局 800000，且死亡只掉身上的货、不掉钱 —— 钱不在背包里，掉不走。
var money: int:
	get:
		if _wallet_id >= 0:
			return Wallet.balance_of(_wallet_id)
		return _money_local
	set(v):
		if _wallet_id >= 0:
			Wallet.set_balance(_wallet_id, maxi(v, 0))
		else:
			_money_local = maxi(v, 0)

## 没挂钱包的那一套：尸体 / 敌人 / 容器各算各的，默认 0。
var _money_local := 0
## -1 = 这份背包不走钱包。见 `link_wallet()`。
var _wallet_id := -1
## 读条中的那件东西（SYS.2 / S-09）
var _use: ItemUseState = ItemUseState.new()
## 读条开始时它在背包的哪一格（结算时会重新校验）
var _use_index := -1
## 客户端药品回执指纹 -> 结算结果。可靠 RPC 重发 / 权威 pack_rows 覆盖背包后
## 再来同一份回执时直接返回旧结果，不重复扣物、不重复回血。
var _authoritative_results: Dictionary = {}
## 权威侧每次成功结算的自增序号。经 NetService 原样回执后，客户端用它识别
## 同一份结算；不依赖本地格子下标，因为 pack_rows 覆盖可能先把物品挪位。
var _settlement_seq := 0
## 权威侧最近一次结算 / 拒绝提示。意图通道把它打包进回执，不另生成 +N 文本。
var _last_settlement: Dictionary = {}
var _last_notice := ""


## 把这份背包挂到某个人的通用钱包（net_id）。挂上之后 `money` 读写都走钱包：
## 开局自动拿到 `Wallet.START_GOLD`，死亡 / 掉落都动不到它。
## 只有本人挂 —— 敌人、尸体、容器身上的钱不该动玩家的账。
func link_wallet(net_id: int) -> void:
	_wallet_id = net_id


func _ready() -> void:
	ItemRegistry.ensure_loaded()
	if backpack == null:
		var base_capacity := ItemDefs.BASE_CAPACITY
		backpack = Inventory.new(base_capacity, _grid_columns_for(base_capacity))
	if equipment == null:
		equipment = Equipment.new()
	if vitals == null:
		vitals = Vitals.new()
	backpack.changed.connect(func() -> void:
		_sync_attributes()
		changed.emit())
	notice.connect(func(text: String) -> void: _last_notice = text)
	use_settled.connect(func(effects: Dictionary) -> void:
		_last_settlement = effects.duplicate(true))
	equipment.changed.connect(func() -> void:
		# 顺序要紧：先把装备加成推回属性表，再按新的属性表算格数。
		# 反过来的话，这一瞬间读到的 InventoryCapacity 是"加成还没加回去"的旧值，
		# 背包会被缩到 10 格，塞在 10 格之后的东西全被挤掉。
		_sync_attributes()
		_sync_capacity()
		changed.emit())
	_find_attributes()
	bind_damage_signals()
	_sync_capacity()
	_sync_attributes()


## 找同级的 AttributesComponent（并行那套属性系统的入口）。
func _find_attributes() -> void:
	if attributes != null and attributes.vitals != null:
		vitals = attributes.vitals
		return
	var p := get_parent()
	if p == null:
		return
	for c in p.get_children():
		if c is AttributesComponent:
			attributes = c as AttributesComponent
			break
	if attributes != null and attributes.vitals != null:
		vitals = attributes.vitals


## 装备耐久由伤害结算直接扣除，不经过 equip/unequip 的 changed 信号。
## 在这里补上即时属性刷新，避免碎甲后仍按旧护甲减伤。
func bind_damage_signals() -> void:
	if attributes == null or attributes.health == null:
		return
	if not attributes.health.armor_durability_changed.is_connected(_on_armor_durability_changed):
		attributes.health.armor_durability_changed.connect(_on_armor_durability_changed)


func _on_armor_durability_changed(_stack: ItemStack) -> void:
	_sync_attributes()
	changed.emit()


# ---------------------------------------------------------------- 容量 / 负重

func capacity() -> int:
	# 挂了属性系统时，背包的格数加成已经作为修饰器推进属性表了
	# （`_sync_equipment_mods`），这里再加一遍就会翻倍。
	if attributes != null and attributes.stats != null:
		return int(attributes.stats.inventory_capacity())
	return ItemDefs.BASE_CAPACITY + (equipment.capacity_bonus() if equipment != null else 0)


func max_weight() -> float:
	if attributes != null:
		return attributes.max_weight()
	return ItemDefs.BASE_MAX_WEIGHT + equipment.weight_bonus()


func total_weight() -> float:
	# 鸭科夫的 `Item.RecalculateTotalWeight()` = 自重 + 自带容器的内容 + 插槽里的东西，
	# 所以塞进容器里的药品一样算负重。
	var w := backpack.total_weight() + equipment.total_weight()
	for key in containers:
		var inv := containers[key] as Inventory
		if inv != null:
			w += inv.total_weight()
	return w


func weight_ratio() -> float:
	if attributes != null:
		return attributes.weight_ratio()
	return total_weight() / maxf(max_weight(), 0.001)


func weight_tier() -> int:
	return ItemDefs.weight_tier_of(weight_ratio())


func weight_tier_name() -> String:
	return ItemDefs.weight_tier_name(weight_tier())


## 负重对移速的影响现在由 Buff_Weight_* 直接改 WalkSpeed / RunSpeed，
## 装备自身的移速加成也走 Moveability，所以这里只剩"当前实际速度 / 基准步行速度"。
func move_multiplier() -> float:
	if attributes == null:
		return ItemDefs.weight_speed_multiplier(weight_ratio()) \
			* clampf(1.0 + equipment.move_speed_bonus(), 0.3, 1.6)
	return clampf(attributes.walk_speed() / maxf(ItemDefs.BASE_WALK_SPEED, 0.001), 0.2, 1.6)


## 换背包时同步格子数；被挤出来的东西尝试塞回去，实在塞不下就交给调用方。
func _sync_capacity() -> Array[ItemStack]:
	var want := capacity()
	var cols := _grid_columns_for(want)
	if backpack.capacity == want and backpack.columns == cols:
		return []
	var dropped: Array[ItemStack] = []
	if backpack.capacity != want:
		dropped.append_array(backpack.resize(want))
	# 列宽没变也没有物品被挤出时，保留物品的位置、旋转和锁定状态。
	if backpack.columns == cols and dropped.is_empty():
		return dropped
	backpack.columns = cols
	# 换列 / 换容量之后按新的格子几何重新摆一遍（多格物品可能放不回去）
	dropped.append_array(backpack.reflow())
	var still: Array[ItemStack] = []
	for s in dropped:
		if not backpack.add_stack(s):
			still.append(s)
	if not still.is_empty():
		notice.emit("背包变小了，有 %d 堆东西没地方放" % still.size())
	return still


## 列宽只决定布局；最后一行不足时，额外的位置不计入背包容量。
static func _grid_columns_for(budget: int) -> int:
	return clampi(budget, 1, 5) if budget <= 12 else clampi(ceili(float(budget) / 5.0), 4, 8)


## 把当前负重和装备加成推给属性系统。
func _sync_attributes() -> void:
	if attributes == null:
		return
	attributes.equipment = equipment
	attributes.set_load(total_weight())
	_sync_equipment_mods()
	_sync_armor()


## 装备的护甲 / 背包格数 / 负重 / 移速加成，以 equipment 为来源整批换。
func _sync_equipment_mods() -> void:
	if attributes == null or attributes.stats == null:
		return
	var st := attributes.stats
	st.remove_modifiers_from(AttributesComponent.EQUIP_SOURCE)
	var mods: Array[CharStatMod] = []
	for s in equipment.slots:
		var stack := equipment.slots[s] as ItemStack
		if stack == null or stack.data == null or stack.durability_ratio() <= 0.0:
			continue
		mods.append_array(stack.data.stat_modifiers(AttributesComponent.EQUIP_SOURCE))
	if not mods.is_empty():
		st.add_modifiers(mods)


## 护甲 / 头盔那一件直接挂到血量组件上（碎甲扣耐久要用）。
func _sync_armor() -> void:
	if attributes == null or attributes.health == null:
		return
	attributes.health.armor_item = equipment.get_stack(ItemDefs.EquipSlot.ARMOR)
	attributes.health.helmet_item = equipment.get_stack(ItemDefs.EquipSlot.HELMET)


func armor_value() -> float:
	return equipment.armor_value()


func total_value() -> int:
	return backpack.total_value() + equipment.total_value()


# ---------------------------------------------------------------- 拾取

## 捡东西：先塞背包，塞不下的返回数量由调用方决定（掉地上 / 拒绝拾取）。
func pickup(data: ItemData, amount := 1) -> int:
	if data == null or amount <= 0:
		return amount
	var left := backpack.add(data, amount)
	if left > 0:
		# BUG-241：提示口径与 add() 对齐。can_fit(data) 按「可并入的同类堆 +
		# data.grid_size() 空格」判定能否至少放下一件：多格物品在只剩零散
		# 1×1 空格时确实放不下，不该笼统报「背包满了」。控制流不变（add 仍
		# 执行、changed 仍发、返回值不变），1×1 物品沿用原提示逐字节不变。
		if data.grid_size() != Vector2i(1, 1) and not backpack.can_fit(data):
			notice.emit("背包放不下 %s（%d 个没装下）" % [data.display_name, left])
		else:
			notice.emit("背包满了，还剩 %d 个没装下" % left)
	changed.emit()
	return left


func pickup_stack(stack: ItemStack) -> bool:
	if stack == null or stack.is_empty():
		return false
	# 进来之前背包里有没有同类的：有就是"并堆"，两堆耐久不一样时不好说谁覆盖谁，
	# 原样留着（本体也没有拆堆合并耐久的规则）；没有就是新占一格，耐久/累计损耗
	# 必须跟着走 —— 修过的枪塞进箱子再捡回来不能"修好如初"。
	var had := backpack.count_of(stack.data)
	var left := pickup(stack.data, stack.count)
	if left > 0:
		stack.count = left
		return false
	if had <= 0 and stack.data != null and stack.data.max_durability > 0.0:
		var at := backpack.first_index_of(stack.data)
		var cell := backpack.get_stack(at)
		if cell != null and not cell.is_empty():
			cell.durability = stack.durability
			cell.durability_loss = stack.durability_loss
	return true


# ---------------------------------------------------------------- 使用

func use_cell(index: int) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	var d := s.data
	if d.is_container():
		return false
	if d.has_tag("Money"):
		return _authoritative_settle_use(index, d, true)
	if d.equip_slot >= 0:
		return equip_cell(index)
	if not NetService.simulates(get_tree()):
		return request_use(index) > 0
	if d.use_target != ItemData.UseTarget.SELF:
		notice.emit("%s 只能对倒地队友使用（靠近后按 X）" % d.display_name)
		return false
	if not d.is_usable():
		notice.emit("%s 用不了" % d.display_name)
		return false
	return _authoritative_settle_use(index, d, false)


## BUG.24R ｜ 单机、主机、专用服务器替身共用这一处真实结算入口。
## healed / fed / drank 是 Health / Vitals 的实际增量，notice 与网络回执读同一份 effects。
func _authoritative_settle_use(index: int, d: ItemData, cash: bool) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null or s.data != d:
		index = backpack.first_index_of(d)
		s = backpack.get_stack(index)
		if s == null or s.data == null:
			return false
	var healed := 0.0
	var fed := 0.0
	var drank := 0.0
	var effects: Dictionary = {}
	if cash:
		var gain := d.value * s.count
		money += gain
		effects = {
			"ok": true, "op": "use", "item_id": d.id, "cash": true,
			"heal": 0.0, "energy": 0.0, "water": 0.0, "cost": s.count,
			"healed": 0.0, "fed": 0.0, "drank": 0.0,
			"notice": "金币 +%d（共 %d）" % [gain, money],
			"hp_ratio": _current_hp_ratio(), "energy_value": 0.0,
			"water_value": 0.0, "pack_index": index,
			"pack_count": 0, "pack_count_before": 0, "settlement_id": 0,
			"money": money,
		}
		_settle_pack_count(effects, index)
		backpack.remove_at(index)
	else:
		healed = _heal(d.use_heal)
		fed = _feed(d.use_energy)
		drank = _drink(d.use_water)
		effects = _settlement_effects(index, d, healed, fed, drank)
		if not bool(effects["ok"]):
			# 满状态：把刚才的试探增量按真实数值撤回，保证客户端不能靠空 notice 白加血。
			_rollback_vitals(healed, fed, drank)
			notice.emit("现在是满的，用不上 %s" % d.display_name)
			return false
		_settle_pack_count(effects, index)
		backpack.take_from(index, int(effects["cost"]))
	notice.emit(str(effects["notice"]))
	vitals_changed.emit()
	changed.emit()
	use_settled.emit(effects)
	return true


func _current_hp_ratio() -> float:
	if attributes != null and attributes.health != null:
		return attributes.health.health_ratio()
	var h := _health_component()
	return 0.0 if h == null else h.health_ratio()


func _rollback_vitals(healed: float, fed: float, drank: float) -> void:
	if healed > 0.0:
		if attributes != null and attributes.health != null:
			attributes.health.set_health(attributes.health.current_health - healed)
		else:
			var h := _health_component()
			if h != null:
				h.set_health(h.current_health - healed)
	var v := vitals
	if attributes != null and attributes.vitals != null:
		v = attributes.vitals
	if v == null:
		return
	v.energy = clampf(v.energy - fed, 0.0, v.max_energy)
	v.water = clampf(v.water - drank, 0.0, v.max_water)


## 飘字 / 网络回执与真实结算共用的一句话。空数组 = 一点效果都没有（不扣数量）。
func _effect_parts(healed: float, fed: float, drank: float) -> Array[String]:
	var parts: Array[String] = []
	if healed > 0.0:
		parts.append("生命 +%.0f" % healed)
	if fed > 0.0:
		parts.append("能量 +%.0f" % fed)
	if drank > 0.0:
		parts.append("水分 +%.0f" % drank)
	return parts


## 权威侧结算完成后打包同一份回执：物品、血量、飘字、能量与水分都在这里对齐。
func _settlement_effects(index: int, d: ItemData, healed: float, fed: float,
		drank: float) -> Dictionary:
	var parts := _effect_parts(healed, fed, drank)
	var hp := _current_hp_ratio()
	var v := vitals
	if attributes != null and attributes.vitals != null:
		v = attributes.vitals
	var cost := maxi(d.use_cost, 1)
	return {
		"ok": not parts.is_empty(),
		"op": "use",
		"item_id": d.id,
		"heal": d.use_heal,
		"energy": d.use_energy,
		"water": d.use_water,
		"cost": cost,
		"healed": healed,
		"fed": fed,
		"drank": drank,
		"notice": "" if parts.is_empty() else "使用 %s：%s" % [d.display_name, " ".join(parts)],
		"hp_ratio": hp,
		"energy_value": 0.0 if v == null else v.energy,
		"water_value": 0.0 if v == null else v.water,
		"pack_index": index,
		"pack_count": 0,
		"pack_count_before": 0,
		"settlement_id": 0,
	}


## 权威扣物之前记录全背包扣前 / 扣后数量和结算序号。客户端用相对 cost
## 扣一次；紧随其后的 pack_rows 覆盖只对齐绝对数量，不会重复扣物。
func _settle_pack_count(effects: Dictionary, index: int) -> void:
	var s := backpack.get_stack(index)
	var d := null if s == null else s.data
	var cell_count := 0 if s == null or s.is_empty() else s.count
	var before := 0 if d == null else backpack.count_of(d)
	var cost := clampi(int(effects.get("cost", 1)), 0, cell_count)
	effects["cost"] = cost
	effects["pack_count_before"] = before
	effects["pack_count"] = maxi(before - cost, 0)
	_settlement_seq += 1
	effects["settlement_id"] = _settlement_seq


## 纯客户端背包入口：只把「物品 id + 读条类型」交给 NetService，绝不本地扣物或回血。
func request_use(index: int, peer_id: int = 0) -> int:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return 0
	var ns := NetService.of(get_tree())
	if ns == null or not ns.has_method("request_item_use"):
		return 0
	return int(ns.call("request_item_use", {
		"op": "use", "item_id": s.data.id,
		"timed": s.data.use_time > 0.0, "index": index,
	}))


## 纯客户端快捷栏入口：上报槽位和该槽位的物品 id；服务器用自己的权威背包找货。
func request_quick_use(slot: int) -> int:
	var s := quick_stack(slot)
	if s == null or s.data == null:
		return 0
	var ns := NetService.of(get_tree())
	if ns == null or not ns.has_method("request_item_use"):
		return 0
	return int(ns.call("request_item_use", {
		"op": "use", "item_id": s.data.id, "timed": s.data.use_time > 0.0,
		"quick": slot, "index": quick_index(slot),
	}))


## 纯客户端维修入口：与药品共用一条权威结算和可靠回执。
func request_repair(index: int, slot: int) -> int:
	var s := equipment.get_stack(slot) if slot >= 0 else backpack.get_stack(index)
	if s == null or s.data == null:
		return 0
	var ns := NetService.of(get_tree())
	if ns == null or not ns.has_method("request_item_use"):
		return 0
	return int(ns.call("request_item_use", {
		"op": "repair", "item_id": s.data.id, "timed": false,
		"index": index, "slot": slot,
	}))


## 旧调用点兼容：显式请求服务端替身走读条链。
func request_timed_use(index: int) -> int:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return 0
	var ns := NetService.of(get_tree())
	if ns == null or not ns.has_method("request_item_use"):
		return 0
	return int(ns.call("request_item_use", {
		"op": "use", "item_id": s.data.id, "timed": true, "index": index,
	}))


## 权威侧按物品 id 结算一条客户端意图；读条与瞬发最终都落回
## _authoritative_settle_use() / _repair_stack()，不另开账本。
func authoritative_settle(intent: Dictionary) -> Dictionary:
	var op := str(intent.get("op", "use"))
	var item_id := str(intent.get("item_id", ""))
	var d := ItemRegistry.item_by_id(item_id)
	if d == null:
		return {"ok": false, "op": op, "reason": "no_item_data", "item_id": item_id}
	if op == "repair":
		var slot := int(intent.get("slot", -1))
		var stack := equipment.get_stack(slot) if slot >= 0 \
			else backpack.get_stack(int(intent.get("index", -1)))
		if stack == null or stack.data == null or stack.data.id != item_id:
			var found := _first_index_of_id(item_id)
			stack = null if found < 0 else backpack.get_stack(found)
			slot = -1
		if stack == null:
			return {"ok": false, "op": op, "reason": "no_stack", "item_id": item_id}
		var before_money := money
		var before_durability := stack.durability
		if not _repair_stack(stack, true):
			return {"ok": false, "op": op, "reason": "repair_rejected",
				"item_id": item_id, "notice": _last_notice}
		var effects := {
			"ok": true, "op": "repair", "item_id": item_id,
			"notice": _last_notice, "money": money,
			"durability": stack.durability,
			"durability_before": before_durability,
			"durability_loss": stack.durability_loss,
			"money_before": before_money, "cost": 0,
			"pack_count": backpack.count_of(d),
			"pack_count_before": backpack.count_of(d),
			"pack_index": int(intent.get("index", -1)), "slot": slot,
			"healed": 0.0, "fed": 0.0, "drank": 0.0,
			"hp_ratio": _current_hp_ratio(),
		}
		_settlement_seq += 1
		effects["settlement_id"] = _settlement_seq
		notice.emit(str(effects["notice"]))
		vitals_changed.emit()
		changed.emit()
		use_settled.emit(effects)
		return effects
	var index := int(intent.get("index", -1))
	if index < 0 or backpack.get_stack(index) == null \
			or backpack.get_stack(index).data == null \
			or backpack.get_stack(index).data.id != item_id:
		index = _first_index_of_id(item_id)
	if index < 0:
		return {"ok": false, "op": op, "reason": "no_stack", "item_id": item_id}
	if d.is_container():
		return {"ok": false, "op": op, "reason": "not_usable", "item_id": item_id}
	if not d.has_tag("Money") and (d.equip_slot >= 0 \
			or d.use_target != ItemData.UseTarget.SELF or not d.is_usable()):
		return {"ok": false, "op": op, "reason": "not_usable", "item_id": item_id}
	if not _authoritative_settle_use(index, d, d.has_tag("Money")):
		return {"ok": false, "op": op, "reason": "no_effect", "item_id": item_id,
			"notice": _last_notice}
	return use_settled_last()


func use_settled_last() -> Dictionary:
	return _last_settlement.duplicate(true)


## 客户端收到权威回执：按 effects 里的真实数值落地一份镜像，不 notice、
## 不 use_settled、不再次向服务器提交。NetService 随后用 pack_rows 覆盖背包；
## 回执指纹让重复调用返回 ok=true 且 cost=0，避免多扣一次。
func apply_authoritative_use(index: int, effects: Dictionary) -> Dictionary:
	var empty := {
		"ok": false, "healed": 0.0, "fed": 0.0, "drank": 0.0,
		"cost": 0, "notice": str(effects.get("notice", "")),
	}
	if effects.is_empty():
		return empty
	var op := str(effects.get("op", "use"))
	if op == "repair":
		return _apply_authoritative_repair(effects)
	var item_id := str(effects.get("item_id", ""))
	if item_id == "":
		return empty
	var d := ItemRegistry.item_by_id(item_id)
	if d == null:
		return empty
	var at := index
	if at < 0 or backpack.get_stack(at) == null or backpack.get_stack(at).data == null \
			or backpack.get_stack(at).data.id != item_id:
		at = _first_index_of_id(item_id)
	if at < 0:
		# 权威背包镜像可能先到；此时只补生命 / 能量 / 水分，物品不再动。
		at = -1
	var requested_cost := maxi(int(effects.get("cost", maxi(d.use_cost, 1))), 0)
	var cost := requested_cost
	var stack_at := null if at < 0 else backpack.get_stack(at)
	var wanted_count := int(effects.get("pack_count", -1))
	var pre_count := int(effects.get("pack_count_before", wanted_count))
	if wanted_count >= 0:
		# pack_count 是权威结算后的全背包数量。本地镜像已经覆盖到这个数量时
		# 不再扣；没覆盖时最多扣到该数量，避免 RPC 与 pack_rows 竞态双扣。
		var local_total := backpack.count_of(d)
		cost = mini(requested_cost, maxi(local_total - wanted_count, 0)) \
			if pre_count > wanted_count else 0
	elif stack_at != null and stack_at.count < cost:
		cost = 0  # 权威背包镜像先到，只补生命 / 能量 / 水分。
	# 权威结算序号 / 请求编号与整份回执构成指纹；不能带本地格子下标或时钟，
	# 否则可靠通道重发会换一个指纹，幂等就失效了。
	var receipt_id := str(effects.get("settlement_id",
		effects.get("req", effects.get("net_id", ""))))
	var fingerprint := "%s|%s|%d|%s" % [
		item_id, receipt_id, int(effects.get("pack_index", -1)),
		JSON.stringify(effects),
	]
	if _authoritative_results.has(fingerprint):
		var replay := (_authoritative_results[fingerprint] as Dictionary).duplicate(true)
		replay["cost"] = 0
		replay["duplicate"] = true
		return replay
	var cash := bool(effects.get("cash", false))
	if cash and _wallet_id >= 0:
		Wallet.set_balance(_wallet_id,
			int(effects.get("money", Wallet.balance_of(_wallet_id))))
	if cash and cost > 0 and at >= 0:
		backpack.remove_at(at)
		cost = maxi(cost, 1)

	var hp_ratio := float(effects.get("hp_ratio", -1.0))
	var hp_before := 0.0
	var hp_max := 0.0
	if attributes != null and attributes.health != null:
		hp_before = attributes.health.current_health
		hp_max = attributes.health.max_health()
	else:
		var h := _health_component()
		if h != null:
			hp_before = h.current_health
			hp_max = h.max_health()
	var target_hp := hp_before + maxf(float(effects.get("healed", 0.0)), 0.0)
	if hp_ratio >= 0.0 and hp_max > 0.0:
		target_hp = hp_ratio * hp_max
	var healed := 0.0
	if attributes != null and attributes.health != null:
		attributes.health.set_health(target_hp)
		healed = attributes.health.current_health - hp_before
	else:
		var h2 := _health_component()
		if h2 != null:
			h2.set_health(target_hp)
			healed = h2.current_health - hp_before

	var v := vitals
	if attributes != null and attributes.vitals != null:
		v = attributes.vitals
	var fed := 0.0
	var drank := 0.0
	if v != null:
		var energy_value := float(effects.get("energy_value", v.energy + maxf(float(effects.get("fed", 0.0)), 0.0)))
		var water_value := float(effects.get("water_value", v.water + maxf(float(effects.get("drank", 0.0)), 0.0)))
		var energy_before := v.energy
		var water_before := v.water
		v.energy = clampf(energy_value, 0.0, v.max_energy)
		v.water = clampf(water_value, 0.0, v.max_water)
		fed = v.energy - energy_before
		drank = v.water - water_before

	if not cash and cost > 0 and at >= 0:
		var stack := backpack.get_stack(at)
		if stack != null and not stack.is_empty() and stack.data != null \
				and stack.data.id == item_id:
			var before_count := stack.count
			backpack.take_from(at, cost)
			var after := backpack.get_stack(at)
			cost = before_count - (0 if after == null or after.is_empty() else after.count)
		else:
			cost = 0
	elif not cash:
		cost = 0
	var result := {
		"ok": true,
		"healed": healed,
		"fed": fed,
		"drank": drank,
		"cost": cost,
		"notice": str(effects.get("notice", "")),
		"duplicate": false,
	}
	_authoritative_results[fingerprint] = result.duplicate(true)
	if _authoritative_results.size() > 64:
		_authoritative_results.erase(_authoritative_results.keys()[0])
	changed.emit()
	return result


func _apply_authoritative_repair(effects: Dictionary) -> Dictionary:
	var item_id := str(effects.get("item_id", ""))
	var fingerprint := "repair|%s|%d|%s" % [item_id,
		int(effects.get("settlement_id", 0)), JSON.stringify(effects)]
	if _authoritative_results.has(fingerprint):
		var replay := (_authoritative_results[fingerprint] as Dictionary).duplicate(true)
		replay["duplicate"] = true
		return replay
	var slot := int(effects.get("slot", -1))
	var stack := equipment.get_stack(slot) if slot >= 0 \
		else backpack.get_stack(int(effects.get("pack_index", -1)))
	if stack == null or stack.data == null or stack.data.id != item_id:
		var idx := _first_index_of_id(item_id)
		stack = null if idx < 0 else backpack.get_stack(idx)
	var result := {"ok": stack != null, "op": "repair", "cost": 0,
		"healed": 0.0, "fed": 0.0, "drank": 0.0,
		"notice": str(effects.get("notice", "")), "duplicate": false}
	if stack != null:
		stack.durability = float(effects.get("durability", stack.durability))
		stack.durability_loss = float(effects.get("durability_loss", stack.durability_loss))
		if _wallet_id >= 0:
			Wallet.set_balance(_wallet_id,
				int(effects.get("money", Wallet.balance_of(_wallet_id))))
		changed.emit()
	_authoritative_results[fingerprint] = result.duplicate(true)
	return result


func _first_index_of_id(item_id: String) -> int:
	for i in backpack.cells.size():
		var s := backpack.get_stack(i)
		if s != null and not s.is_empty() and s.data != null and s.data.id == item_id:
			return i
	return -1


# ---------------------------------------------------------------- 使用读条（S-09）

## 按下使用：有读条时间的先站定读条（绷带 2.5s、食物 1.0s），
## `use_time <= 0` 的（瞬发）直接走原来的 use_cell。
## 出处：原作 `Core.cs:5055-5075` 的 ActionTimer > UseTime 才 OnFinish，
## 中途开火 / 换弹 / 翻滚 / 挨打 / 起搜刮会断，断了不算用过、不扣数量。
func begin_use(index: int) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	var d := s.data
	if d.is_container():
		notice.emit("%s 得先打开" % d.display_name)
		return false
	if d.has_tag("Money"):
		return use_cell(index)
	if d.equip_slot >= 0:
		return equip_cell(index)
	if d.use_target != ItemData.UseTarget.SELF:
		notice.emit("%s 只能对倒地队友使用（靠近后按 X）" % d.display_name)
		return false
	if not d.is_usable():
		notice.emit("%s 用不了" % d.display_name)
		return false
	if d.use_time <= 0.0:
		return use_cell(index)
	if _use.active:
		notice.emit("手上还有东西没用完")
		return false
	_use.begin(d, s)
	_use_index = index
	changed.emit()
	return true


## 联机意图只让权威侧起读条；纯客户端的进度条另由回执链对时。
func begin_use_authoritative(index: int) -> bool:
	return begin_use(index)


## 由玩家每帧驱动（和 SearchState.tick 一个套路）。返回 true = 这一帧刚读完、已结算。
func tick_use(delta: float) -> bool:
	if _use == null or not _use.active:
		return false
	if not _use.tick(delta):
		return false
	return _finish_use()


func _finish_use() -> bool:
	var d := _use.data
	var stack := _use.stack
	var index := _use_index
	_use_index = -1
	_use.cancel()
	if d == null:
		return false
	# 读条这几秒里格子可能被整过（整理 / 丢弃 / 挪位），所以要么还是同一堆，
	# 要么按物品重新找一格，找不到就是东西没了。
	if index < 0 or backpack.get_stack(index) != stack:
		index = backpack.first_index_of(d)
	if index < 0:
		notice.emit("%s 不在包里了" % d.display_name)
		return false
	if backpack.get_stack(index) == null or backpack.get_stack(index).data != d:
		notice.emit("%s 不在包里了" % d.display_name)
		return false
	return _authoritative_settle_use(index, d, false)


## 主动收手：进度归零，不算用过、不扣数量。
func cancel_use() -> void:
	if _use == null or not _use.active:
		return
	var label := _use.label
	_use.cancel()
	_use_index = -1
	notice.emit("中断使用 %s" % label)
	changed.emit()


func is_using() -> bool:
	return _use != null and _use.active


func use_progress() -> float:
	return 0.0 if _use == null else _use.progress()


func use_remaining() -> float:
	return 0.0 if _use == null else _use.remaining()


## 进度条上那句话（"使用 绷带 1.2s"）。
func use_hint() -> String:
	return "" if _use == null else _use.hint()


# ---------------------------------------------------------------- 维修（S-09）

## 能不能修：有耐久上限 + 带 Repairable 标签 + 还没到"当前上限"。
## 出处：原作 `Item.CanRepair` 看 Tag "Repairable"（IL 109220-109560 那段）；
## 可修条件等价于 `Durability < MaxDurabilityWithLoss`。
func can_repair(stack: ItemStack) -> bool:
	if stack == null or stack.data == null:
		return false
	var d := stack.data
	if d.max_durability <= 0.0 or not d.has_tag(ItemDefs.TAG_REPAIRABLE):
		return false
	return stack.durability < stack.durability_cap() - 0.0001


## 维修报价 {amount, loss, gain, price}：UI 先拿它显示"修好要多少钱"再决定修不修。
## 公式（IL 109220-109560）：
##   amount = 上限*(1-累计损耗) - 当前耐久      要补的耐久
##   loss   = amount * 0.14 * 系数              修一次永久掉的最大耐久
##   gain   = amount - loss                     实际修回来的
##   price  = ceil(Value * gain / 上限 * 0.5)
func repair_quote(stack: ItemStack) -> Dictionary:
	if not can_repair(stack):
		return {}
	var d := stack.data
	var max_d := maxf(d.max_durability, 0.001)
	var amount := stack.durability_cap() - stack.durability
	var loss := amount * ItemDefs.REPAIR_LOSS_RATIO * _repair_loss_factor(d)
	var gain := maxf(amount - loss, 0.0)
	var price := int(ceil(float(d.value) * gain / max_d * ItemDefs.REPAIR_PRICE_RATE))
	return {"amount": amount, "loss": loss, "gain": gain, "price": price}


## 武器和装备各有各的损耗系数，原作两个都是 1（IL 8708 / 8718）。
func _repair_loss_factor(d: ItemData) -> float:
	if d.category == ItemDefs.Category.WEAPON:
		return ItemDefs.WEAPON_REPAIR_LOSS_FACTOR
	return ItemDefs.EQUIPMENT_REPAIR_LOSS_FACTOR


func repair_cell(index: int) -> bool:
	return _repair_stack(backpack.get_stack(index), false)


func repair_equipment(slot: int) -> bool:
	return _repair_stack(equipment.get_stack(slot), false)


func _repair_stack(stack: ItemStack, defer_notice: bool) -> bool:
	_last_notice = ""
	if stack == null or stack.data == null:
		return false
	var d := stack.data
	if not can_repair(stack):
		_last_notice = "%s 修不了" % d.display_name
		if not defer_notice:
			notice.emit(_last_notice)
		return false
	var q := repair_quote(stack)
	# §7 S5：维修费是金币 sink —— 锈得越狠越贵，工程熟练压价。
	# 走 `EconomyService.repair_price` 而不是直接吃 `repair_quote` 的原价，
	# 于是"锈蚀抬高费率 / 工程域降低费率"在维修这一个点上同时生效。
	var price := EconomyService.repair_price(int(q.get("price", 0)),
		rust_ratio(), eng_level())
	var gain := float(q.get("gain", 0.0))
	var loss := float(q.get("loss", 0.0))
	if money < price:
		_last_notice = "钱不够，修 %s 要 %d" % [d.display_name, price]
		if not defer_notice:
			notice.emit(_last_notice)
		return false
	money -= price
	stack.durability = stack.durability_cap() - loss
	stack.durability_loss = clampf(
		stack.durability_loss + loss / maxf(d.max_durability, 0.001), 0.0, 1.0)
	_last_notice = "修好 %s：耐久 %.0f/%.0f，花了 %d" % [
		d.display_name, stack.durability, stack.durability_cap(), price]
	if not defer_notice:
		notice.emit(_last_notice)
	changed.emit()
	return true


## 修这一件时身上的锈蚀比例（0 = 没锈）。没有属性组件时就是 0。
func rust_ratio() -> float:
	return 0.0 if attributes == null else attributes.rust_ratio()


## 工程熟练等级（喂给维修折扣）。四个能力域的等级系统还没落地（S9），
## 这里先给出接口与 0 级，免得到时候要在维修这一处再动一次。
func eng_level() -> int:
	return 0


# ---------------------------------------------------------------- 分解（S-09）

## 原作 `DecomposeDatabase.CanDecompose`（IL 40776）：没有有效公式就返回 false。
## 解包里没导出公式表，所以 `ItemData.decompose` 为空 = 不可分解；真值补进来后
## 只要填表，这里的判定和 decompose_cell 不用改。
func can_decompose(stack: ItemStack) -> bool:
	return stack != null and stack.data != null and not stack.data.decompose.is_empty()


## 拆一件，产出塞进背包。返回拆没拆成。
## 注意：产出塞不下时只提示，不回滚（原作没有"分解预览"，这是本项目的取舍）。
func decompose_cell(index: int) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	var d := s.data
	if not can_decompose(s):
		notice.emit("%s 拆不出东西" % d.display_name)
		return false
	backpack.take_from(index, maxi(d.use_cost, 1))
	var parts: Array[String] = []
	var lost := 0
	for key in d.decompose:
		var out := ItemRegistry.item_by_id(String(key))
		var n := int(d.decompose[key])
		if out == null or n <= 0:
			continue
		var rest := backpack.add(out, n)
		if rest > 0:
			lost += rest
			if rest < n:
				parts.append("%s x%d" % [out.display_name, n - rest])
		else:
			parts.append("%s x%d" % [out.display_name, n])
	var msg := "分解 %s：%s" % [d.display_name,
		"、".join(parts) if not parts.is_empty() else "什么都没出"]
	if lost > 0:
		msg += "（背包放不下 %d 个）" % lost
	notice.emit(msg)
	changed.emit()
	return true


# ---------------------------------------------------------------- 标记 / 存放（S-07）

## N 键：把这件加入 / 移出"想要的清单"（原作 `ItemWishlist`，IL 42657）。
func mark_cell(index: int) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	var on := ItemWishlist.toggle(s.data.id)
	notice.emit("%s %s想买清单" % [s.data.display_name, "加入" if on else "移出"])
	changed.emit()
	return on


func is_marked(index: int) -> bool:
	var s := backpack.get_stack(index)
	return false if s == null or s.data == null else ItemWishlist.is_marked_data(s.data)


## 一键存放：把背包里没上锁的格子搬进 target（当前打开的容器 / 箱子）。
## 锁格不动（原作 lockedIndexes 只拦整理，IL 2251，这里同样尊重它）；
## 容器只收指定类别时搬不进去的原样留着。返回搬走了几堆。
func store_all(target: Inventory) -> int:
	if target == null:
		notice.emit("附近没有储物柜 / 自提柜")
		return 0
	var moved := 0
	var blocked := 0
	for i in backpack.capacity:
		if backpack.is_locked(i):
			continue
		var s := backpack.get_stack(i)
		if s == null or s.is_empty():
			continue
		# add_stack 会先把能并的并进已有堆，剩下多少还留在 s.count 里
		if target.add_stack(s):
			backpack.remove_at(i)
			moved += 1
		elif s.is_empty():
			backpack.remove_at(i)
			moved += 1
		else:
			blocked += 1
	if moved == 0:
		notice.emit("这个箱子收不下背包里的东西")
	else:
		notice.emit("存入 %d 堆%s" % [
			moved, "，%d 堆放不下" % blocked if blocked > 0 else ""])
	changed.emit()
	return moved


# ---------------------------------------------------------------- 快捷栏（S-08）

## 把背包第 index 格换到快捷栏第 slot 格（快捷栏就是背包前 QUICK_SLOTS 格）。
## 武器不给放进快捷栏：原作 `ItemShortcut.Set` 排除 Tag Weapon（IL 63980），
## 枪要用 1/2/3 直接切。
func assign_quick(slot: int, index: int) -> bool:
	if slot < 0 or slot >= ItemDefs.QUICK_SLOTS or index < 0 or index >= backpack.capacity:
		return false
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	if s.data.has_tag("Weapon"):
		notice.emit("%s 不能放进快捷栏，用 1/2/3 换枪" % s.data.display_name)
		return false
	_ensure_quick()
	quick[slot] = s
	notice.emit("%s 放到快捷栏 %d" % [s.data.display_name, slot + 1])
	changed.emit()
	return true


func _ensure_quick() -> void:
	if quick.size() == ItemDefs.QUICK_SLOTS:
		return
	var old := quick.duplicate()
	quick.resize(ItemDefs.QUICK_SLOTS)
	for i in quick.size():
		quick[i] = old[i] if i < old.size() else null


func _heal(amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	if attributes != null:
		return attributes.heal(amount)
	# 血量不在 Vitals 里（那边只有能量 / 水分），没挂属性系统时退一步找同级的
	# HealthComponent；连它都没有就回不了血。
	var hp := _health_component()
	return 0.0 if hp == null else hp.add_health(amount)


## 同级（同一个角色节点下）的 HealthComponent，没有就返回 null。
func _health_component() -> HealthComponent:
	var p := get_parent()
	if p == null:
		return null
	for c in p.get_children():
		if c is HealthComponent:
			return c as HealthComponent
	return null


func _feed(amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	if attributes != null:
		return attributes.feed(amount)
	return vitals.feed(amount)


func _drink(amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	if attributes != null:
		return attributes.drink(amount)
	return vitals.drink(amount)


## 快捷栏第 i 格对应的背包格号；那一堆已经不在背包里就返回 -1（并顺手清掉绑定）。
func quick_index(i: int) -> int:
	_ensure_quick()
	if i < 0 or i >= quick.size():
		return -1
	var s := quick[i]
	if s == null or s.is_empty():
		return -1
	for idx in backpack.cells.size():
		if backpack.cells[idx] == s:
			return idx
	quick[i] = null
	return -1


## 快捷栏第 i 格。
## 三分支照原作 `ItemShortcutButton`（IL 107330 / 13402）：
## 手持类（武器 / 投掷物）= 换到手上；可用的 = 用（有读条就站着读）；其余原样。
func use_quick(i: int) -> bool:
	if i < 0 or i >= ItemDefs.QUICK_SLOTS:
		return false
	if not NetService.simulates(get_tree()):
		return request_quick_use(i) > 0
	var idx := quick_index(i)
	if idx < 0:
		return false
	var s := backpack.get_stack(idx)
	if s == null or s.data == null:
		return false
	if s.data.equip_slot >= 0:
		return equip_cell(idx)
	return begin_use(idx)


func quick_stack(i: int) -> ItemStack:
	if i < 0 or i >= ItemDefs.QUICK_SLOTS:
		return null
	var idx := quick_index(i)
	return null if idx < 0 else backpack.get_stack(idx)


# ---------------------------------------------------------------- 装备

func equip_cell(index: int, slot := -1, starting_kit := false) -> bool:
	var s := backpack.get_stack(index)
	if s == null or s.data == null:
		return false
	var d := s.data
	var target := slot if slot >= 0 else _pick_equip_slot(d)
	if target < 0 or not equipment.accepts(target, d):
		notice.emit("%s 装不到这个位置" % d.display_name)
		return false
	var old := equipment.get_stack(target)
	if d.weapon != null and not starting_kit and not NetService.simulates(get_tree()):
		if s.weapon_build_id.is_empty():
			return false
		var response := submit_gunsmith(WeaponBuildStoreScript.from_stack(s), {
			"op": "equip", "source": index, "slot": target,
			"replaces": old.weapon_build_id if old != null else ""})
		notice.emit(str(response.message))
		return bool(response.ok)
	backpack.remove_at(index)
	# 注意：`Equipment.equip()` 返回的就是"被换下来那一堆"（不是什么剩余），
	# 和上面的 `old` 是同一个对象。以前把它当 leftover 又塞了一次背包，
	# 换装会凭空多出一件 —— 这里只认一份。
	equipment.equip(target, s)
	if old != null and not old.is_empty():
		# 换下来的先塞回背包，塞不下就别换了
		if backpack.add_stack(old) or backpack.place_at(index, old):
			pass
		else:
			equipment.equip(target, old)
			backpack.place_at(index, s)
			notice.emit("背包没地方放换下来的 %s" % old.data.display_name)
			changed.emit()
			return false
	notice.emit("装备 %s 到%s" % [d.display_name, ItemDefs.slot_name(target)])
	changed.emit()
	return true


## 把**不在背包里**的一堆直接穿到身上（尸体换装 / 捡起来直接穿，S-12）。
## 返回被换下来的那一堆；没穿上去（位置不对 / 本来就是空的）返回 null。
## 换下来那堆怎么处置由调用方决定 —— 尸体换装要先塞背包，塞不下才掉地上。
## 所以这里**不**把它塞回背包：调用方（`Corpse.search_equip`）自己安排，
## 两边都塞就变成复制装备了。
func equip_stack(stack: ItemStack, slot := -1) -> ItemStack:
	if stack == null or stack.data == null or stack.is_empty():
		return null
	var d := stack.data
	var target := slot if slot >= 0 else _pick_equip_slot(d)
	if target < 0 or not equipment.accepts(target, d):
		notice.emit("%s 装不到这个位置" % d.display_name)
		return null
	var replaced := equipment.equip(target, stack)
	notice.emit("装备 %s 到%s" % [d.display_name, ItemDefs.slot_name(target)])
	changed.emit()
	if replaced == null or replaced.is_empty():
		return null
	return replaced


func _pick_equip_slot(d: ItemData) -> int:
	if d.weapon != null and equipment.accepts(ItemDefs.EquipSlot.PISTOL, d):
		return ItemDefs.EquipSlot.PISTOL
	if d.equip_slot >= 0 and equipment.is_empty(d.equip_slot) \
			and equipment.accepts(d.equip_slot, d):
		return d.equip_slot
	# 武器三个槽是通用的，找第一个空位
	if d.category == ItemDefs.Category.WEAPON:
		for s in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
				ItemDefs.EquipSlot.MELEE]:
			if equipment.is_empty(s) and equipment.accepts(s, d):
				return s
	if d.equip_slot >= 0:
		return d.equip_slot
	return -1


func unequip(slot: int) -> bool:
	var old := equipment.get_stack(slot)
	if old == null:
		return false
	if old.data.weapon != null and not NetService.simulates(get_tree()):
		if old.weapon_build_id.is_empty():
			return false
		var result := submit_gunsmith(WeaponBuildStoreScript.from_stack(old), {"op": "unequip", "slot": slot})
		notice.emit(str(result.message))
		return bool(result.ok)
	if not backpack.can_fit(old.data):
		notice.emit("背包没地方放 %s" % old.data.display_name)
		return false
	equipment.unequip(slot)
	backpack.add_stack(old)
	changed.emit()
	return true


## EFT 式改装：只把背包里实际拥有的配件装上去。
func attachment_count(att: AttachmentData) -> int:
	if att == null:
		return 0
	var n := 0
	for i in backpack.cells.size():
		var s := backpack.get_stack(i)
		if s == null or s.data == null or s.data.attachment == null:
			continue
		if s.data.attachment.resource_path == att.resource_path:
			n += s.count
	return n


## 从背包消耗一件指定配件；找不到或数量不足返回 false。
func consume_attachment(att: AttachmentData) -> bool:
	if att == null or attachment_count(att) <= 0:
		return false
	for i in backpack.cells.size():
		var s := backpack.get_stack(i)
		if s == null or s.data == null or s.data.attachment == null:
			continue
		if s.data.attachment.resource_path != att.resource_path:
			continue
		backpack.take_from(i, 1)
		return true
	return false


## 卸下配件时返还背包；背包放不下时返回 false，调用方应取消卸下。
func return_attachment(att: AttachmentData) -> bool:
	if att == null:
		return false
	var d := ItemRegistry.item_for_attachment(att)
	if d == null:
		return false
	return backpack.add(d, 1) == 0


func weapon_node() -> Weapon:
	return _weapon_node()


## 只发意图：客户端不碰枪或库存。权威端只在请求者自己的背包 / 装备里找实例。
func submit_gunsmith(b: GunBuild, command: Dictionary) -> Dictionary:
	if b == null:
		return {"ok": false, "message": "没有目标枪"}
	var cmd := command.duplicate(true)
	cmd["before"] = WeaponBuildStoreScript.serialize_parts(b)
	cmd["previous_ammo"] = b.ammo.id if b.ammo != null else ""
	if not NetService.simulates(get_tree()):
		var net := NetService.of(get_tree())
		if net != null and net.request_gunsmith(b.build_id, cmd):
			return {"ok": true, "pending": true, "message": "等待服务器确认"}
		return {"ok": false, "message": "服务器未连接"}
	var stack := Gunstxn.find_stack(self, b.build_id)
	# 无 Player 的独立设计/测试台可以编辑临时构建，不创建或复制武器物品。
	var isolated := b if not get_parent() is Player else null
	var result := Gunstxn.run(self, stack, cmd, isolated)
	return result


func authority_gunsmith(build_id: String, cmd: Dictionary) -> Dictionary:
	if not NetService.simulates(get_tree()):
		return {"ok": false, "message": "仅由服务器结算"}
	var stack := Gunstxn.find_stack(self, build_id)
	if stack == null:
		return Gunstxn.fail("这把枪已经不在当前库存")
	var op := str(cmd.get("op", ""))
	if op == "equip" or op == "unequip":
		var slot := int(cmd.get("slot", -1))
		if not slot in equipment.weapon_slots():
			return Gunstxn.fail("武器槽位不正确")
		var old := equipment.get_stack(slot)
		if op == "equip":
			var index := int(cmd.get("source", -1))
			if backpack.get_stack(index) != stack or (old.weapon_build_id if old != null else "") != str(cmd.get("replaces", "")):
				return Gunstxn.fail("武器位置已变化")
			if not equip_cell(index, slot):
				return Gunstxn.fail("换装失败，背包或装备位置不匹配")
		elif old != stack or not unequip(slot):
			return Gunstxn.fail("卸下失败，背包或装备位置已变化")
		return {"ok": true, "message": "装备已更新"}
	return Gunstxn.run(self, stack, cmd)


func attach_to_weapon(index: int, slot: int, weapon_cell: int = -1) -> bool:
	var source := backpack.get_stack(index)
	var target: ItemStack
	if weapon_cell >= 0:
		target = backpack.get_stack(weapon_cell)
	else:
		target = equipment.get_stack(-weapon_cell - 2 if weapon_cell <= -2 else slot)
	if source == null or source.data == null or source.data.attachment == null:
		notice.emit("只能把配件装到武器上")
		return false
	if target == null or target.data == null or target.data.weapon == null:
		notice.emit("这里不是可改装的武器")
		return false
	if target.weapon_build_id.is_empty() and not NetService.simulates(get_tree()):
		notice.emit("等待服务器同步武器")
		return false
	var result := submit_gunsmith(WeaponBuildStoreScript.from_stack(target), {
		"op": "drag", "source": index, "part": source.data.attachment.id})
	notice.emit(str(result.message))
	return bool(result.ok)


# ---------------------------------------------------------------- 移动 / 丢弃

func move_cell(from: int, to: int) -> bool:
	return backpack.move(from, to)


## 把一格拆成两堆（背包或容器都行），返回新格子下标（-1 = 拆不动）。
## 锁格 / 解锁直接调 Inventory.toggle_lock()，UI 知道自己在操作哪个容器。
func split_stack(inv: Inventory, index: int, amount := 0) -> int:
	if inv == null:
		return -1
	var s := inv.get_stack(index)
	if s == null or s.is_empty() or s.data == null:
		return -1
	var want := amount if amount > 0 else s.count / 2
	var at := inv.split_to_empty(index, want)
	if at < 0:
		notice.emit("没地方拆 %s" % s.data.display_name)
	else:
		notice.emit("拆出 %d 个 %s" % [inv.get_stack(at).count, s.data.display_name])
	changed.emit()
	return at


func drop_cell(index: int) -> ItemStack:
	var s := backpack.get_stack(index)
	if s == null or s.is_empty():
		return null
	if s.data != null and s.data.sticky:
		notice.emit("%s 是受保护物品，丢不掉" % s.data.display_name)
		return null
	backpack.remove_at(index)
	changed.emit()
	return s


func drop_equipment(slot: int) -> ItemStack:
	var s := equipment.get_stack(slot)
	if s == null or s.is_empty():
		return null
	if s.data != null and s.data.sticky:
		notice.emit("%s 是受保护物品，丢不掉" % s.data.display_name)
		return null
	equipment.unequip(slot)
	changed.emit()
	return s


func sort(mode: int) -> void:
	backpack.auto_stack()
	backpack.sort(mode)
	changed.emit()


# ---------------------------------------------------------------- 弹药

func ammo_item_for(ammo: AmmoData) -> ItemData:
	return ItemRegistry.item_for_ammo(ammo)


func ammo_count(ammo: AmmoData) -> int:
	var item := ammo_item_for(ammo)
	return 0 if item == null else backpack.count_of(item)


func consume_ammo(ammo: AmmoData, amount: int) -> int:
	var item := ammo_item_for(ammo)
	return 0 if item == null else backpack.consume(item, amount)


# ---------------------------------------------------------------- 容器

## 容器类物品自己的格子（第一次打开时才建，之后一直留着）。
func container_for(stack: ItemStack) -> Inventory:
	if stack == null or stack.data == null or not stack.data.is_container():
		return null
	var key := stack.get_instance_id()
	if containers.has(key):
		return containers[key] as Inventory
	# 容器里的格子默认不锁（快捷栏只有玩家背包有）
	var inv := Inventory.new(stack.data.container_capacity, stack.data.container_columns)
	inv.display_name = stack.data.display_name
	inv.only_categories = stack.data.container_categories
	inv.changed.connect(func() -> void: changed.emit())
	containers[key] = inv
	return inv


# ---------------------------------------------------------------- 内部

func _weapon_node() -> Weapon:
	var p := get_parent()
	if p == null or not (p is Player):
		return null
	return (p as Player).get_weapon()
