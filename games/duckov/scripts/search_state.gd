class_name SearchState
extends Node3D
const GridLayout := preload("res://games/duckov/scripts/search_grid_layout.gd")
const RegistryX := preload("res://games/duckov/scripts/item_registry.gd")
const StackX := preload("res://games/duckov/scripts/item_stack.gd")
const InventoryX := preload("res://games/duckov/scripts/inventory.gd")
const VehicleItemsX := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
## 一个可搜目标（尸体 / 残骸 / 箱子）的搜索状态机（S6）。
##
## EFT 那一套：按 E 不是"啪"地摊开所有东西，而是蹲下来一格一格摸 ——
## 没摸到的格子是一个灰色的 "?"，摸过才显形；摸完 = `searched`，
## 之后同一目标再按 E 直接开，不用重摸。搜索中被打断则归零，白摸。
##
## 它挂在宿主身上（`Corpse` / `LootContainer`），所以 `global_position`
## 天然就是宿主的位置，不需要额外记坐标 —— 这也是它继承 `Node3D` 而不是
## `Node` 的原因：`nearest()` 要拿它的世界坐标算距离。
##
## 宿主只要实现下面这几个方法，其余（计时 / 揭示 / 打断 / 拿取）全在这里，
## 于是尸体、残骸、箱子共用同一套规则：
##   can_search()                -> bool               还能不能搜
##   search_entries()            -> Array[ItemStack]   进入搜索时的内容
##   search_take(index, comp)    -> bool               把第 index 件给玩家
##   search_invalidated()        -> bool               搜到一半失效（被啃光 / 已释放）

const GROUP := "search_states"

# ---------------------------------------------------------------- 数值
## 走近多远才提示"按 E 搜索"（米）。比捡地物的 2.4 稍大一点，
## 因为搜索要站定，判定松一些手感更好。
const RANGE := 2.6
## 基础耗时（秒）：尸体摸得最久，箱子最快。
const TIME_CORPSE := 2.5
const TIME_WRECK := 1.8
const TIME_CONTAINER := 1.5
## 每多一件东西多摸多久：一具塞满的尸体自然比空箱子慢，EFT 就是这个味。
const PER_SLOT := 0.12
const MIN_TIME := 0.4

## 面板关了 / 目标没了：玩家据此解锁收手。
signal closed
signal view_changed

var host: Node3D = null
var label := "容器"
var base_time := TIME_CONTAINER
## 进入搜索时的内容快照（不是宿主数据的副本，只是一条条可以交给背包的堆）
var slots: Array[ItemStack] = []
var revealed: Array[bool] = []
var progress := 0.0
## 已经搜过：下次打开直接全显形
var searched := false
## 玩家正蹲在这儿摸
var active := false
var grid_columns := 4
var grid_capacity := 12
var _layout := GridLayout.new()
var _grid_entries: Array = [] # entry index -> [flat anchor, footprint, rotated]
var _grid_hits: Dictionary = {} # any occupied cell -> entry index
var view_session := 0
var view_revision := 0
var mirrors_authority := false
var grid_transfer_enabled := false


func setup(host_node: Node3D, label_text: String, time: float, columns := 4, capacity := 12) -> void:
	host = host_node
	label = label_text if label_text != "" else "容器"
	base_time = maxf(time, 0.0)
	reset_grid(columns, capacity)
	add_to_group(GROUP)


func reset_grid(columns: int, capacity: int) -> void:
	grid_columns = maxi(columns, 1)
	grid_capacity = maxi(capacity, 1)
	_layout.reset(grid_columns, grid_rows())
	_grid_entries.clear()
	_grid_hits.clear()


func grid_rows() -> int:
	return ceili(float(grid_capacity) / grid_columns)


func entry_at_cell(cell: int) -> int:
	return int(_grid_hits.get(cell, -1))


func entry_cell(index: int) -> int:
	return int(_grid_entries[index][0]) if index >= 0 and index < _grid_entries.size() else -1


func entry_size(index: int) -> Vector2i:
	return _grid_entries[index][1] if index >= 0 and index < _grid_entries.size() else Vector2i.ONE


func entry_turned(index: int) -> bool:
	return bool(_grid_entries[index][2]) if index >= 0 and index < _grid_entries.size() else false


func grid_snapshot() -> Array:
	return [grid_columns, grid_capacity, _grid_entries.duplicate(true)]


func apply_grid_snapshot(data: Array) -> void:
	grid_columns = maxi(int(data[0]), 1)
	grid_capacity = maxi(int(data[1]), 1)
	_grid_entries = data[2].duplicate(true)
	_index_grid()


## 原版残骸只暴露自己的库存和拆解状态；由搜索层负责呈现空格和拖放。
func _uses_wreck_contents() -> bool:
	return host.has_method("wreck_contents") and not host.has_method("search_grid_inventory")


func can_open() -> bool:
	if not is_instance_valid(host):
		return false
	if _uses_wreck_contents():
		return not bool(host.get("taken"))
	return not host.has_method("can_search") or bool(host.call("can_search"))


func target_invalidated() -> bool:
	if not is_instance_valid(host):
		return true
	if _uses_wreck_contents():
		return bool(host.get("taken"))
	return host.has_method("search_invalidated") and bool(host.call("search_invalidated"))


func _grid_inventory() -> Inventory:
	if not is_instance_valid(host):
		return null
	if host.has_method("search_grid_inventory"):
		return host.call("search_grid_inventory")
	if _uses_wreck_contents():
		return host.get("contents") as Inventory
	return null


func _build_grid() -> void:
	_grid_entries.clear()
	var inventory := _grid_inventory()
	if inventory != null:
		slots.clear()
		grid_columns = inventory.columns
		grid_capacity = inventory.cells.size()
		for cell in inventory.cells.size():
			var stack := inventory.get_stack(cell)
			if stack != null and not stack.is_empty():
				slots.append(stack)
				_grid_entries.append([cell, inventory.footprint_size(cell), inventory.is_rotated(cell)])
	else:
		var keys: Array = host.call("search_grid_keys") if host.has_method("search_grid_keys") else []
		# Place everything first, in case a large late entry needs to widen the grid.
		for i in slots.size():
			_layout.place(int(keys[i]) if i < keys.size() else i, slots[i].data.grid_size())
		for i in slots.size():
			_grid_entries.append(_layout.placements[int(keys[i]) if i < keys.size() else i])
		grid_columns = _layout.columns
		grid_capacity = _layout.columns * _layout.rows
	_index_grid()


func _index_grid() -> void:
	_grid_hits.clear()
	for i in _grid_entries.size():
		var cell := entry_cell(i)
		var fp := entry_size(i)
		for y in fp.y:
			for x in fp.x:
				_grid_hits[cell + y * grid_columns + x] = i


## Only revealed stacks leave the simulation. Pending entries carry geometry,
## enough to show the search progress without sending hidden item IDs.
func view_snapshot() -> Array:
	var items: Array = []
	for i in slots.size():
		var stack := slots[i]
		items.append([stack.data.id, stack.count, stack.durability, stack.durability_loss,
			stack.weapon_build_id, stack.generation, stack.weapon_part_ids,
			stack.weapon_parts_weight, stack.weapon_ammo_id]
			if is_revealed(i) and stack != null and stack.data != null else [])
	return [view_session, grid_snapshot(), items, revealed.duplicate(), progress, searched, grid_transfer_enabled]


func apply_view_snapshot(data: Array) -> void:
	mirrors_authority = true
	active = true
	view_session = int(data[0])
	slots.clear()
	for row: Array in data[2]:
		var item = RegistryX.item_by_id(row[0]) if not row.is_empty() else null
		if item == null and not row.is_empty():
			item = VehicleItemsX.by_id(row[0])
		var stack: ItemStack = null
		if item != null:
			stack = StackX.new(item, int(row[1]))
			stack.durability = float(row[2])
			stack.durability_loss = float(row[3])
			if row.size() >= 9:
				stack.weapon_build_id = str(row[4])
				stack.generation = int(row[5])
				stack.weapon_part_ids = row[6].duplicate(true)
				stack.weapon_parts_weight = float(row[7])
				stack.weapon_ammo_id = str(row[8])
		slots.append(stack)
	revealed.assign(data[3])
	progress = float(data[4])
	searched = bool(data[5])
	grid_transfer_enabled = data.size() > 6 and bool(data[6])
	apply_grid_snapshot(data[1])
	view_revision += 1


func _exit_tree() -> void:
	# 宿主被拆了 / 场景换了：别把玩家锁在地上
	if active:
		active = false
		closed.emit()


## 玩家按下 E：进搜索。搜过的直接全显形。
func begin() -> bool:
	if active or not can_open():
		return false
	mirrors_authority = false
	view_session += 1
	slots = host.search_entries() if host.has_method("search_entries") else []
	grid_transfer_enabled = _grid_inventory() != null
	_build_grid()
	revealed.clear()
	revealed.resize(slots.size())
	for i in revealed.size():
		revealed[i] = false
	if searched:
		for i in revealed.size():
			revealed[i] = true
		progress = 1.0
	else:
		progress = 0.0
	active = true
	return true


func total_time() -> float:
	return maxf(base_time + PER_SLOT * float(slots.size()), MIN_TIME)


## 由玩家每帧驱动（不自己 _process：定身、打断、UI 都归玩家那一处管）。
func tick(delta: float) -> void:
	if not active or searched:
		return
	if mirrors_authority:
		progress = minf(0.99, progress + delta / total_time())
		return
	var before := revealed_count()
	progress = minf(progress + delta / total_time(), 1.0)
	_apply_reveal()
	if progress >= 1.0:
		searched = true
	if searched or revealed_count() != before:
		_publish_view()


func _apply_reveal() -> void:
	var remaining := int(floor(progress * float(slots.size()) + 0.0001)) - revealed_count()
	for i in slots.size():
		if remaining <= 0:
			break
		if not revealed[i]:
			revealed[i] = true
			remaining -= 1


func _publish_view() -> void:
	view_revision += 1
	view_changed.emit()


## 主动收手（走开 / 开枪 / 关面板）：没摸完就一切归零，下次重头摸。
func cancel() -> void:
	active = false
	if searched:
		return
	progress = 0.0
	slots.clear()
	revealed.clear()
	_grid_entries.clear()
	_grid_hits.clear()


## 宿主没了或已被啃光：强制结束，通知面板与玩家收摊。
func abort() -> void:
	searched = false
	progress = 0.0
	slots.clear()
	revealed.clear()
	_grid_entries.clear()
	_grid_hits.clear()
	if active:
		active = false
		closed.emit()


## 面板被关：玩家解锁。已摸完的揭示状态留着。
func notify_closed() -> void:
	if not active:
		return
	cancel()
	closed.emit()


func is_done() -> bool:
	return searched


func slot_count() -> int:
	return slots.size()


func revealed_count() -> int:
	var n := 0
	for r in revealed:
		if bool(r):
			n += 1
	return n


func is_revealed(i: int) -> bool:
	return i >= 0 and i < revealed.size() and bool(revealed[i])


func slot_stack(i: int) -> ItemStack:
	return slots[i] if i >= 0 and i < slots.size() else null


## 未揭示格只暴露已有的占格信息，不用其中的物品数据生成校验戳。
func cell_move_stamp(cell: int) -> Array:
	var i := entry_at_cell(cell)
	return InventoryX.stack_move_stamp(entry_cell(i), slot_stack(i) if is_revealed(i) else null, entry_turned(i))


## 返回拒绝原因，空串表示两边已完成移动。搜刮镜像永远不能改库存。
func transfer(comp: InventoryComponent, into_search: bool, from: int, to: int,
		source_stamp: Array, dest_stamp: Array) -> String:
	if mirrors_authority or not active or target_invalidated():
		return "搜索已结束，请重新打开容器"
	var inventory := _grid_inventory()
	var pack := comp.backpack if comp != null else null
	if not grid_transfer_enabled or inventory == null or pack == null:
		return "这个搜刮目标不支持拖放"
	var source := pack if into_search else inventory
	var dest := inventory if into_search else pack
	if from < 0 or from >= source.cells.size() or to < 0 or to >= dest.cells.size():
		return "放不下：物品超出格子范围"
	var search_cell := to if into_search else from
	var entry := entry_at_cell(search_cell)
	if entry >= 0 and not is_revealed(entry):
		return "这格还没搜出来"
	if source.anchor_of(from) != from or source.move_stamp(from) != source_stamp \
			or dest.move_stamp(to) != dest_stamp \
			or cell_move_stamp(search_cell) != (dest_stamp if into_search else source_stamp):
		return "物品已变化，请重新拖动"
	var stack := source.get_stack(from)
	# 随身容器的内层库存按玩家持有的物品实例保存，不支持转存到世界容器。
	if into_search and stack.data.is_container():
		return "随身容器不能放进这里"
	if not source.transfer_to(from, dest, to):
		return "放不下：位置被占用、空间不足或容器不收此物品"
	var visible_stacks: Dictionary = {}
	for i in slots.size():
		if is_revealed(i):
			visible_stacks[slots[i]] = true
	if into_search:
		visible_stacks[inventory.get_stack(to)] = true
	_build_grid()
	revealed.clear()
	for current in slots:
		revealed.append(searched or visible_stacks.has(current))
	if not into_search:
		_note_take()
	_finish_grid_change()
	return ""


func _note_take() -> void:
	if host.has_method("search_item_taken"):
		host.call("search_item_taken")


## 拿走第 i 件：宿主那边真的把东西交出去了，这一格才从容器里消失。
func take(i: int, comp: InventoryComponent) -> bool:
	if mirrors_authority or not active or host == null or not is_instance_valid(host) or not host.has_method("search_take"):
		return false
	if i < 0 or i >= slots.size() or not is_revealed(i) or comp == null or comp.backpack == null:
		return false
	var stack := slots[i]
	var inventory := _grid_inventory() if grid_transfer_enabled else null
	if inventory != null:
		var cell := entry_cell(i)
		if inventory.get_stack(cell) != stack or not inventory.take_to(cell, comp.backpack):
			return false
		_note_take()
		remove_entry(i)
		return true
	if stack == null or stack.data == null or stack.is_empty() or not _fits_stack(comp.backpack, stack):
		return false
	if not host.search_take(i, comp):
		return false
	remove_entry(i)
	return true


## The existing pickup API may accept part of a stack and return false. Test
## the same packing on a copy before touching either inventory.
func _fits_stack(pack: Inventory, stack: ItemStack) -> bool:
	if stack.count == 1:
		return pack.can_fit(stack.data)
	var probe := Inventory.new(pack.cells.size(), pack.columns)
	probe.only_categories = pack.only_categories
	probe.rotated = pack.rotated.duplicate()
	for cell in pack.cells.size():
		var current := pack.get_stack(cell)
		if current != null and not current.is_empty():
			probe.cells[cell] = StackX.new(current.data, current.count)
	return probe.add(stack.data, stack.count) == 0


func remove_entry(i: int) -> void:
	if i < 0 or i >= slots.size():
		return
	slots.remove_at(i)
	revealed.remove_at(i)
	_grid_entries.remove_at(i)
	_index_grid()
	_finish_grid_change()


func _finish_grid_change() -> void:
	if slots.is_empty():
		searched = true
		progress = 1.0
	_publish_view()


func take_cell(cell: int, comp: InventoryComponent) -> bool:
	return take(entry_at_cell(cell), comp)


## 全拿（只拿已经显形的）；拿不动的留在原地，由宿主与玩家自己报错。
func take_all(comp: InventoryComponent) -> int:
	var got := 0
	var i := 0
	while i < slots.size():
		if is_revealed(i) and take(i, comp):
			got += 1
		else:
			i += 1
	return got


## 宿主的东西变少了（啃食者拆走了一部分）：从**还没摸到**的尾部开始丢，
## 已经看到的留着 —— 玩家明明看见的那把枪不能凭空消失。
func trim_to(count: int) -> void:
	var before := slots.size()
	while slots.size() > maxi(count, 0):
		var last := slots.size() - 1
		if revealed[last]:
			break
		slots.remove_at(last)
		revealed.remove_at(last)
		_grid_entries.remove_at(last)
	if slots.size() != before:
		_index_grid()
		_publish_view()


## 离 `from` 最近、且还能搜的目标。
static func nearest(from: Vector3, max_range := RANGE) -> SearchState:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var best: SearchState = null
	var best_d := max_range
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as SearchState
		if s == null or s.host == null or not is_instance_valid(s.host):
			continue
		if s.active:
			continue
		if not s.can_open():
			continue
		var d := from.distance_to(s.global_position)
		if d <= best_d:
			best_d = d
			best = s
	return best
