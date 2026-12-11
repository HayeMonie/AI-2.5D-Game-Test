class_name Corpse
extends RustWreck
## 尸体 / 残骸：装备转手的中间站（移植说明 S5 · 上游 §5-① / §4.4 / §12.2）。
##
## 三件事：
##   1) 死亡时把背包与装备槽记成一份**快照**（`items`，不是 ItemStack 的副本 ——
##      同一件东西同时被尸体和玩家持有会引发所有权问题，所以只记可重建的字段）；
##   2) 被啃食者拆完 = `consume()` → 快照清空 = **装备转手，抢不回来了**（状态 3）；
##   3) 拆完之前队友靠近能 `loot()` 搜回来（状态 2 → 状态 1）。
##
## 继承 `RustWreck`：它已经进好 `wreck` / `map_marker` 两个组，有 `taken` 与
## `consume()`，啃食者今天就吃它 —— 尸体落地不需要改一行 AI 代码。
## 拆解耗时（尸体 45 s / 残骸 30 s）是"队友抢回装备"的窗口，读 `corpse` 数值组。
##
## S6：尸体也是一种容器 —— 走过去按 E 一格一格摸（见 `SearchState`）。
## 计时 / 揭示 / 打断都在 SearchState 里，尸体只回答"里面有什么、拿走一件"。

enum Source { PLAYER, RUST_UNIT, VEHICLE }

## 拖行时尸体离玩家多远（米）。原作没有 IL 证据，这是兜底手感值。
const DRAG_DIST := 1.5
## 拖行跟手的快慢（1/秒）
const DRAG_LERP := 7.0

## 谁倒下的：决定造型（躺平的人形 / 一堆废铁）与拆解耗时
var source: int = Source.PLAYER
## 死者是谁（net_id）。赎回池按人记账（§8）；0 = 本机 / 单机那一位。
var net_id := 0
## 死前身上的东西：`{item_id, count, durability, generation, serial}`
var items: Array[Dictionary] = []
## 拆解进度 0..1，给头顶那条进度读数和自检读
var dismantle_progress := 0.0
## 搜索状态机（S6，声明在基类 `RustWreck` 上）：玩家按 E 摸尸体时由它计时、逐格显形
## 搜索格的序号 → `items` 的序号。快照里可能有读不出来的 id，
## 摊平成"格"之后下标会错位，所以留一张表拿回真正的条目。
var _search_index: Array[int] = []
var _loot_grid_keys: Array[int] = []
var _grid_key_seq := 0
## 正被谁拖着走（S-12）。原作没有拖行的 IL 证据，这里做兜底：
## 按住键尸体跟在玩家屁股后面，松手就放下。
var dragged := false
var drag_by: Node3D = null

var _ttl := 0.0
var _bar: RustHealthBar = null

## 转手出去的东西（代数 +1 = §4.4 状态 4）。产线系统未落地，先堆在这个静态表里，
## 美术（"认出自己的枪"）与 S7 战地分以后来取。
static var recycled: Array[Dictionary] = []
static var _serial_seq := 0


func _ready() -> void:
	super._ready()
	_ttl = RustDefs.num("corpse", "drop_corpse_ttl", 600.0)
	_bar = RustHealthBar.new()
	# 常亮会糊屏：只在"正在被拆"时亮，2.5 s 没更新就淡出（RustHealthBar 自己的规则）
	_bar.setup(1.1, false)
	_bar.position = Vector3(0.0, 1.15, 0.0)
	add_child(_bar)
	# 基类已经在 `_ready` 里挂好状态机了（`search` 非 null 就沿用，不重挂第二个）
	if search == null:
		search = SearchState.new()
		search.name = "SearchState"
		add_child(search)
	search.setup(self, label if label != "" else kind_name(), search_time(), 6, 36)
	set_process(true)


## 拆解耗时：尸体 45 s / 残骸 30 s（§12.2 的单点数值）。读 `corpse` 组，
## 编辑器里改完"应用到数据"立刻生效。
func dismantle_time() -> float:
	var t := RustDefs.num("corpse", "dismantle_wreck",
		RustDefs.num("gnawer", "dismantle_wreck", 30.0))
	if kind == Kind.CORPSE:
		t = RustDefs.num("corpse", "dismantle_corpse",
			RustDefs.num("gnawer", "dismantle_corpse", 45.0))
	return t


## 啃食者拆解完成：装备转手（§4.4 状态 3）。快照清空 = 抢不回来了。
func consume() -> void:
	if taken:
		return
	super.consume()
	dismantle_progress = 1.0
	_refresh_bar()
	# §8：被锈潮吃掉的装备进赎回池 —— 24h 内（或那支单位被击杀前）还能花钱赎回来。
	# 这是"抢不回来"和"还有一次机会"之间那条缝，新手劝退在这里被接住。
	if source == Source.PLAYER and not items.is_empty():
		var econ := EconomyService.of(get_tree())
		if econ != null:
			econ.register_loss(net_id, items)
	_clear_items()
	# 正在摸的人要被踢开：东西已经转手了
	if search != null:
		search.abort()


## 玩家搜尸：把还没被拆走的东西拿回来，取完置空。
func loot() -> Array[Dictionary]:
	if taken or items.is_empty():
		return []
	var got := items.duplicate(true)
	_clear_items()
	dismantle_progress = 0.0
	_refresh_bar()
	return got


func is_lootable() -> bool:
	return not taken and not items.is_empty()


# ---------------------------------------------------------------- 搜索（S6 · SearchState 宿主协议）

## 摸一具尸体 2.5 s / 一堆残骸 1.8 s。
func search_time() -> float:
	return SearchState.TIME_CORPSE if kind == Kind.CORPSE else SearchState.TIME_WRECK


func can_search() -> bool:
	return not taken


func search_grid_inventory() -> Inventory:
	return null


func search_grid_keys() -> Array[int]:
	var keys: Array[int] = []
	for i in _search_index:
		keys.append(_loot_grid_keys[i])
	return keys


## 能被摸到的东西：被啃食者拆掉的那部分（按进度从后往前没）不在里面。
func search_entries() -> Array[ItemStack]:
	_search_index.clear()
	while _loot_grid_keys.size() < items.size():
		_loot_grid_keys.append(_grid_key_seq)
		_grid_key_seq += 1
	var out: Array[ItemStack] = []
	var keep := _keep_count()
	for i in keep:
		var st := _stack_of(items[i])
		if st == null:
			continue
		_search_index.append(i)
		out.append(st)
	return out


## 拿走第 index 件（index 对的是 `search_entries` 出来的顺序）。
func search_take(index: int, comp: InventoryComponent) -> bool:
	if taken or comp == null or index < 0 or index >= _search_index.size():
		return false
	var real := _search_index[index]
	if real < 0 or real >= items.size():
		return false
	var st := _stack_of(items[real])
	if st == null or not comp.pickup_stack(st):
		return false
	items.remove_at(real)
	_loot_grid_keys.remove_at(real)
	_search_index.remove_at(index)
	# 后面的条目整体前移一格，映射表跟着挪
	for i in _search_index.size():
		if _search_index[i] > real:
			_search_index[i] -= 1
	if items.is_empty():
		_clear_items()
	return true


## 啃完了 / 自己没了 → 面板与玩家收摊。
func search_invalidated() -> bool:
	return not is_instance_valid(self) or taken


# ---------------------------------------------------------------- 换装（S-12）

## 能不能直接把尸体上这件穿到自己身上（不进背包那一趟）。
func can_equip_entry(index: int) -> bool:
	return _equip_slot_for(index) >= 0


## 第 index 件该装到哪个槽；装不了返回 -1。
func _equip_slot_for(index: int) -> int:
	if taken or index < 0 or index >= _search_index.size():
		return -1
	var real := _search_index[index]
	if real < 0 or real >= items.size():
		return -1
	var st := _stack_of(items[real])
	if st == null or st.data == null:
		return -1
	var d := st.data
	if d.equip_slot >= 0:
		return d.equip_slot
	if d.category == ItemDefs.Category.WEAPON:
		return ItemDefs.EquipSlot.PRIMARY
	return -1


## 直接把第 index 件穿到身上：换下来的先塞背包，塞不下就掉在尸体边上。
## 只换"能穿的"（枪 / 背包 / 胸挂…），护甲头盔也走同一条路 —— 战场上扒件甲
## 比捡回包里再穿快得多，这是 EFT 那一套最核心的手感。
## 出处：原作尸体面板的装备按钮（`ItemShortcutButton` 同族，IL 107330 的
## ChangeHoldItem / Equip 分支），本项目把"换下来那件怎么办"补成兜底规则。
func search_equip(index: int, comp: InventoryComponent) -> bool:
	if taken or comp == null or index < 0 or index >= _search_index.size():
		return false
	var slot := _equip_slot_for(index)
	if slot < 0:
		return false
	var real := _search_index[index]
	var st := _stack_of(items[real])
	if st == null:
		return false
	# 槽被占着就是交换：先在纸面上算一遍，装备不下（背包放不下换下来的）
	# 就别动手，免得东西凭空消失。
	var old := comp.equipment.get_stack(slot)
	comp.equip_stack(st, slot)
	if comp.equipment.get_stack(slot) != st:
		return false
	items.remove_at(real)
	_loot_grid_keys.remove_at(real)
	_search_index.remove_at(index)
	if search != null and search.active:
		search.remove_entry(index)
	for i in _search_index.size():
		if _search_index[i] > real:
			_search_index[i] -= 1
	if old != null and not old.is_empty():
		if comp.backpack == null or not comp.backpack.add_stack(old):
			_drop_beside(old)
	if items.is_empty():
		_clear_items()
	_sync_search()
	return true


## 背包塞不下换下来的那件：掉在尸体脚边，玩家回头还能捡。
func _drop_beside(stack: ItemStack) -> void:
	if stack == null or stack.is_empty():
		return
	var pos := global_position + Vector3(randf_range(-0.6, 0.6), 0.15, randf_range(-0.6, 0.6))
	WorldItem.spawn(stack, pos)


# ---------------------------------------------------------------- 拖行（S-12）

func is_draggable() -> bool:
	return not taken and kind == Kind.CORPSE and not items.is_empty()


## 按住键 = 拖；松手 = 放下。拖着的时候不能同时搜（面板会把玩家定住）。
func set_dragged(on: bool, by: Node3D = null) -> void:
	if on == dragged and (not on or by == drag_by):
		return
	dragged = on and is_draggable()
	drag_by = by if dragged else null
	if dragged and search != null and search.active:
		search.abort()


## 还能抢回多少条：进度 0.5 = 后半截已经被啃走了。
func _keep_count() -> int:
	var n := items.size()
	return clampi(int(ceil(float(n) * (1.0 - clampf(dismantle_progress, 0.0, 1.0)))), 0, n)


func _stack_of(entry: Dictionary) -> ItemStack:
	var one := Corpse.stacks_of([entry])
	return one[0] if not one.is_empty() else null


## 拆解推进时同步一次搜索格：丢掉的只从"还没摸到"的尾部开始丢。
func _sync_search() -> void:
	if search == null:
		return
	var keep := _keep_count()
	var n := 0
	for real in _search_index:
		if real < keep:
			n += 1
	search.trim_to(n)


## 由啃食者每帧回写（`gnawer._st_dismantle`）：UI 与自检读它。
func set_dismantle_progress(v: float) -> void:
	if taken:
		return
	dismantle_progress = clampf(v, 0.0, 1.0)
	_refresh_bar()
	_sync_search()


## 进度条按"还能抢回多少"画：满 = 一件没丢，空 = 全被拆走。
func _refresh_bar() -> void:
	if _bar == null:
		return
	_bar.set_ratio(1.0 - dismantle_progress)


## 东西离开尸体（被拆 or 被搜）：空壳只再留 20 s，别在地上无限堆。
func _clear_items() -> void:
	items.clear()
	_loot_grid_keys.clear()
	_ttl = minf(_ttl, 20.0)


func _process(delta: float) -> void:
	_drag_tick(delta)
	if _ttl <= 0.0:
		return
	_ttl -= delta
	if _ttl <= 0.0:
		queue_free()


## 跟在拖它的人屁股后面（+Z 是 Godot 的"背后"）。
func _drag_tick(delta: float) -> void:
	if not dragged:
		return
	if drag_by == null or not is_instance_valid(drag_by) or not is_draggable():
		set_dragged(false)
		return
	var want := drag_by.global_position + (drag_by.global_transform.basis.z * DRAG_DIST)
	want.y = global_position.y
	global_position = global_position.lerp(want, clampf(delta * DRAG_LERP, 0.0, 1.0))


## 造型：躺平的人形 + 甩在旁边的背包（美术阶段换模型）。
## 残骸源（锈潮单位 / 载具）沿用 `RustWreck` 那堆废铁。
func _build_mesh() -> void:
	if source != Source.PLAYER:
		super._build_mesh()
		return
	_body = Node3D.new()
	add_child(_body)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.36, 0.31)
	mat.roughness = 0.85
	# 躯干（躺平）/ 头 / 两条腿 / 甩在一边的背包
	var pieces := [
		[Vector3(0.55, 0.30, 1.30), Vector3(0.0, 0.15, 0.0)],
		[Vector3(0.30, 0.28, 0.30), Vector3(0.0, 0.18, 0.85)],
		[Vector3(0.22, 0.22, 0.85), Vector3(-0.18, 0.11, -0.95)],
		[Vector3(0.22, 0.22, 0.85), Vector3(0.18, 0.11, -0.95)],
		[Vector3(0.45, 0.40, 0.30), Vector3(0.55, 0.20, 0.15)],
	]
	for p in pieces:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = p[0] as Vector3
		mi.mesh = box
		mi.material_override = mat
		mi.position = p[1] as Vector3
		_body.add_child(mi)
	_body.rotation.y = randf() * TAU


# ---------------------------------------------------------------- 静态：快照 / 生成

## 枪械序号：尸体快照里给每件枪编一个，转手之后新单位带着它（§3.5 数据层）。
## 表现层的"认出自己的枪"留给美术。
static func next_serial() -> int:
	_serial_seq += 1
	return _serial_seq


## 把身上的东西记成快照：背包格 + 装备槽，一格一条。
## 绑定物品（`bound` / `sticky`）也记进去 —— 它们属于"死者也带不走"的那部分，
## 由调用方决定清不清（`player._strip_carried` 会跳过它们）。
static func snapshot(inv: InventoryComponent) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if inv == null:
		return out
	if inv.backpack != null:
		for i in inv.backpack.cells.size():
			out.append_array(snapshot_stack(inv.backpack.get_stack(i)))
	if inv.equipment != null:
		for key in inv.equipment.slots:
			out.append_array(snapshot_stack(inv.equipment.get_stack(int(key))))
	return out


## 一格 → 一条快照。空格返回空数组。
static func snapshot_stack(s: ItemStack) -> Array[Dictionary]:
	if s == null or s.is_empty() or s.data == null:
		return []
	var d := s.data
	var is_gun := d.weapon != null or d.category == ItemDefs.Category.WEAPON
	return [{
		"item_id": d.id,
		"count": s.count,
		"durability": s.durability,
		"generation": s.generation,
		"serial": next_serial() if is_gun else 0,
	}]


## 快照 → ItemStack（搜回时用）。
static func stacks_of(list: Array[Dictionary]) -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	for e in list:
		var d := e as Dictionary
		var data := ItemRegistry.item_by_id(str(d.get("item_id", "")))
		if data == null:
			continue
		var s := ItemStack.new(data, int(d.get("count", 1)))
		s.durability = float(d.get("durability", 0.0))
		out.append(s)
	return out


## 在 `pos` 落一具尸体 / 一堆残骸，挂到当前场景上。
static func spawn(pos: Vector3, src: int, list: Array[Dictionary], owner_id := 0) -> Corpse:
	var c := Corpse.new()
	c.source = src
	c.net_id = owner_id
	c.kind = Kind.CORPSE if src == Source.PLAYER else Kind.WRECK
	c.label = "尸体" if src == Source.PLAYER else "锈潮残骸"
	c.items = list.duplicate(true) if list != null else []
	var root := (Engine.get_main_loop() as SceneTree).root if Engine.get_main_loop() != null else null
	if root == null:
		return c
	var scene := root.get_child(root.get_child_count() - 1) if root.get_child_count() > 0 else root
	scene.add_child(c)
	c.global_position = pos
	return c


## 啃食者卸载：装备装到新单位上，代数 +1（§4.4 状态 4）。
## 产线没落地，这里只把快照转存到 `recycled`，供后面的系统来取。
static func recycle(list: Array[Dictionary]) -> void:
	for e in list:
		var d := (e as Dictionary).duplicate()
		d["generation"] = int(d.get("generation", 0)) + 1
		recycled.append(d)
	# 只留最近的一批：这表是给表现层 / 战地分查的，不需要无限长
	if recycled.size() > 64:
		recycled = recycled.slice(recycled.size() - 64)
