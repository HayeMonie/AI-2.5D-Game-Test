class_name Inventory
extends Resource
## 一个网格容器：容量 = 可用格数，每件物品按 `ItemData.grid_size()` 占 W×H 格。
##
## 内部仍然是"锚点 + 扁平数组"：`cells[i]` 存的是**锚点在 i** 的那一堆，
## 被它覆盖的其他格在数组里是 null。联机快照按格号发
## `[id, count, dur, gen, rotated, locked]`；后两项可缺省，旧包按未旋转 /
## 未锁定落地，1×1 物品的行为与旧版逐字节一致。
## 占格与旋转只影响"能不能放在某个锚点"，不影响数组形态。
##
## 背包、容器（箱子 / 注射器收纳包）、地上箱子都复用这一个类型。

# 注：Resource 自带 changed 信号，这里不能重复声明（重复会让整个脚本编译失败）

# 注：@export / _init 的默认值必须是常量表达式，所以这里用编译期兜底常量。
# 真正生效的数值走 `ItemDefs` 的表（`InventoryComponent` 建背包时读表）。
@export var capacity := ItemDefs.BASE_CAPACITY_DEFAULT
@export var columns := ItemDefs.GRID_COLUMNS_DEFAULT
## 容器只收这些类别；空 = 什么都收
@export var only_categories: Array[int] = []
@export var display_name := ""
@export var cells: Array[ItemStack] = []
## 转置的锚点格号（`idx -> true`）。只有非正方形物品用得到。
@export var rotated: Dictionary = {}
## 锁住的格子：**只有"整理"不会动它**（鸭科夫 `Inventory.lockedIndexes`）。
## 本体里 lockedIndexes 只在 `Inventory.Sort()` 里被读（第 211 行），拾取走的
## `ItemUtilities.AddAndMerge()` -> `GetFirstEmptyPosition()` 完全不看锁，
## 玩家手动拖放也不受锁影响。所以这里的锁 = "锁排序"：锁上快捷栏那几格，
## 按整理按钮时它们不会被冲散。默认一格都不锁（和本体存档初值一致）。
@export var locked: Array[int] = []


## 传负数（或不传）= 取 `core.tres` 里的当前值；显式传值则照传的来。
func _init(capacity_value := -1, column_value := -1) -> void:
	if capacity_value < 0:
		capacity_value = ItemDefs.BASE_CAPACITY
	if column_value < 0:
		column_value = ItemDefs.GRID_COLUMNS
	capacity = maxi(capacity_value, 1)
	columns = maxi(column_value, 1)
	cells.clear()
	cells.resize(capacity)
	rotated.clear()
	locked.clear()


# ---------------------------------------------------------------- 容量

func used_count() -> int:
	## 堆数（锚点数）。要算"占了多少格"用 used_area()。
	var n := 0
	for c in cells:
		if c != null and not (c as ItemStack).is_empty():
			n += 1
	return n


## 已被占用的格子数（多格物品按面积算）。
func used_area() -> int:
	var n := 0
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s == null or s.is_empty():
			continue
		n += _area_at(i)
	return n


func free_count() -> int:
	return maxi(capacity - used_area(), 0)


func is_full() -> bool:
	return find_spot_size(Vector2i(1, 1)) == Vector2i(-1, -1)


## BUG-241：与 add() 同口径的只读查询 —— 判断「至少能放下一件 data」。
## add() 先并进可合并的同类堆，再按 data.grid_size() 找空格；这里照搬这两步
## 的判定但不写账本。is_full() 保持只对 1×1 的旧语义逐字节不变，add() 的
## 并堆顺序也不动；多格物品在只剩零散 1×1 空格时会正确返回 false，避免
## 「背包还有空位却放不下、又误报背包已满」的口径错配。
func can_fit(data: ItemData) -> bool:
	if data == null or not accepts_data(data):
		return false
	# ① 可并入的同类堆（与 add() 的并堆循环同条件）
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s == null or s.is_empty() or s.data == null:
			continue
		if s.data.resource_path != data.resource_path:
			continue
		if not s.is_full():
			return true
	# ② 指定 grid_size 的空格（与 add() 的 find_spot_for 同口径，含旋转）
	var spot := find_spot_for(data.grid_size())
	return int(spot.get("x", -1)) >= 0


## 改容量（换背包时），返回被挤出来的堆。
func resize(new_capacity: int) -> Array[ItemStack]:
	new_capacity = maxi(new_capacity, 1)
	var dropped: Array[ItemStack] = []
	if new_capacity < cells.size():
		for i in range(new_capacity, cells.size()):
			var s := cells[i] as ItemStack
			if s != null and not s.is_empty():
				dropped.append(s)
			rotated.erase(i)
	cells = cells.slice(0, new_capacity)
	cells.resize(new_capacity)
	capacity = new_capacity
	var kept: Array[int] = []
	for i in locked:
		if int(i) < new_capacity:
			kept.append(int(i))
	locked = kept
	# 缩容后可能有物品的占格被截断：把放不下的也挤出来
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s == null or s.is_empty():
			continue
		if not _footprint_fits(i):
			cells[i] = null
			rotated.erase(i)
			dropped.append(s)
	changed.emit()
	return dropped


func rows() -> int:
	return ceili(float(capacity) / float(maxi(columns, 1)))


## 列数变化 / 容量变化后把东西重新摆一遍：放得下的留下，放不下的交还给调用方。
## 这是多格模型里唯一"会挪动物品位置"的内部动作，只由容量同步调用。
func reflow() -> Array[ItemStack]:
	var stacks: Array[ItemStack] = []
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s != null and not s.is_empty():
			stacks.append(s)
	cells.clear()
	cells.resize(capacity)
	rotated.clear()
	var dropped: Array[ItemStack] = []
	for s in stacks:
		if s.data == null:
			dropped.append(s)
			continue
		var fit := find_spot_for(s.data.grid_size())
		if int(fit.get("x", -1)) < 0:
			dropped.append(s)
			continue
		var idx := _cell_index(Vector2i(int(fit["x"]), int(fit["y"])))
		cells[idx] = s
		set_rotated(idx, bool(fit.get("rotated", false)))
	changed.emit()
	return dropped


# ---------------------------------------------------------------- 锁定

func is_locked(index: int) -> bool:
	return (locked as Array).has(index)


func set_locked(index: int, on: bool) -> void:
	if not _valid(index):
		return
	var has := is_locked(index)
	if on and not has:
		locked.append(index)
		locked.sort()
		changed.emit()
	elif not on and has:
		(locked as Array).erase(index)
		changed.emit()


func toggle_lock(index: int) -> bool:
	set_locked(index, not is_locked(index))
	return is_locked(index)


# ---------------------------------------------------------------- 放东西

func accepts(stack: ItemStack) -> bool:
	return false if stack == null else accepts_data(stack.data)


## 容器只收这些类别；空 = 什么都收（和 `accepts()` 同一条规则，add() 也要走它，
## 否则"拖进去被拦、自动塞进去却放行"会自相矛盾）。
func accepts_data(data: ItemData) -> bool:
	if data == null:
		return false
	if only_categories.is_empty():
		return true
	return (only_categories as Array).has(data.category)


## 塞进去尽量多的数量，返回塞不下的部分。
## 顺序照搬 `ItemUtilities.AddAndMerge()`：先并进已有的同类堆，再占第一个空格，
## 全程不看锁（锁只管整理）。
func add(data: ItemData, amount := 1) -> int:
	if data == null or amount <= 0 or not accepts_data(data):
		return amount
	var left := amount
	# 先并到已有的同类堆里
	for i in cells.size():
		if left <= 0:
			break
		var s := cells[i] as ItemStack
		if s == null or s.is_empty() or s.data == null:
			continue
		if s.data.resource_path != data.resource_path:
			continue
		left = s.merge_amount(left)
	# 再按首适配找位置（鸭科夫 GetFirstEmptyPosition(0) 就是从头扫）
	var size := data.grid_size()
	while left > 0:
		var fit := find_spot_for(size)
		if int(fit.get("x", -1)) < 0:
			break
		var room := mini(left, data.max_stack)
		var idx := _cell_index(Vector2i(int(fit["x"]), int(fit["y"])))
		cells[idx] = ItemStack.new(data, room)
		set_rotated(idx, bool(fit.get("rotated", false)))
		left -= room
	if left != amount:
		changed.emit()
	return left


## 直接把一整堆放进去（拾取 / 移动用），返回有没有成功。
func add_stack(stack: ItemStack) -> bool:
	if stack == null or stack.is_empty() or not accepts(stack):
		return false
	# 不能用 add(data) 重造一件武器：它会丢失实例 ID、配件、耐久与弹种。
	if stack.data.weapon != null:
		var fit := find_spot_for(stack.data.grid_size())
		if int(fit.get("x", -1)) < 0:
			return false
		var index := _cell_index(Vector2i(int(fit.x), int(fit.y)))
		cells[index] = stack
		set_rotated(index, bool(fit.rotated))
		changed.emit()
		return true
	var left := add(stack.data, stack.count)
	if left > 0:
		stack.count = left
		return false
	changed.emit()
	return true


## 放到指定格子（锚点必须是空的且整块放得下）；返回是否成功。
func place_at(index: int, stack: ItemStack) -> bool:
	if not _valid(index) or stack == null or stack.is_empty():
		return false
	if not accepts(stack):
		return false
	if not _footprint_free(index, stack.data.grid_size()):
		return false
	cells[index] = stack
	changed.emit()
	return true


func is_empty_cell(index: int) -> bool:
	if not _valid(index):
		return true
	# 被别的多格物品盖住的格子也不算空
	if _covered_anchor(index) >= 0:
		return false
	var s := cells[index] as ItemStack
	return s == null or s.is_empty()


func get_stack(index: int) -> ItemStack:
	if not _valid(index):
		return null
	return cells[index] as ItemStack


## 这一格归属哪一堆：锚点返回自己，被多格物品盖住的返回那个锚点，空格返回 -1。
## 拖拽 / 右键 / 悬停都先过它，否则点到"枪身中间"会拿到空。
func anchor_of(index: int) -> int:
	if not _valid(index):
		return -1
	var s := cells[index] as ItemStack
	if s != null and not s.is_empty():
		return index
	return _covered_anchor(index)


func remove_at(index: int) -> ItemStack:
	if not _valid(index):
		return null
	var s := cells[index] as ItemStack
	cells[index] = null
	rotated.erase(index)
	changed.emit()
	return s


## 从某格拿走 n 个（不改变物品类型），返回拿出来的那堆。
func take_from(index: int, amount: int) -> ItemStack:
	var s := self.get_stack(index)
	if s == null or s.is_empty():
		return null
	var out := s.split(amount)
	s.take_amount(out.count)
	if s.is_empty():
		cells[index] = null
		rotated.erase(index)
	changed.emit()
	return out


# ---------------------------------------------------------------- 移动

## 拖放：能合并就合并，否则交换。
## 和本体一样：手动搬东西不受锁影响，锁只拦"整理"。
func move(from: int, to: int) -> bool:
	if from == to or not _valid(from) or not _valid(to):
		return false
	var a := self.get_stack(from)
	var b := self.get_stack(to)
	if a == null or a.is_empty():
		return false
	var rotated_from := is_rotated(from)
	if b == null or b.is_empty():
		if not accepts(a) or not _footprint_free(to, footprint_size(from), [from]):
			return false
		cells[to] = a
		cells[from] = null
		set_rotated(from, false)
		set_rotated(to, rotated_from)
		changed.emit()
		return true
	if b.data != null and a.data != null \
			and (b.data == a.data or (a.data.id != "" and a.data.id == b.data.id)) \
			and not b.is_full():
		var left := b.merge_amount(a.count)
		if left == 0:
			cells[from] = null
			rotated.erase(from)
		else:
			a.count = left
		changed.emit()
		return true
	# 类型不同就整块交换：两边都要在自己的新锚点上放得下
	var a_size := footprint_size(from)
	var b_size := footprint_size(to)
	if not accepts(a) or not accepts(b) \
			or _cell_area(from, b_size).intersects(_cell_area(to, a_size)) \
			or not _footprint_free(to, a_size, [from, to]) \
			or not _footprint_free(from, b_size, [from, to]):
		return false
	var rotated_to := is_rotated(to)
	cells[from] = b
	cells[to] = a
	set_rotated(from, rotated_to)
	set_rotated(to, rotated_from)
	changed.emit()
	return true


func _cell_area(index: int, size: Vector2i) -> Rect2i:
	return Rect2i(_spot_of(index), size)


## 跨库存拖放：落到指定空格或合并同类堆。两边校验完才写账本。
func transfer_to(from: int, target: Inventory, to: int) -> bool:
	if target == null or target == self or not _valid(from) or not target._valid(to):
		return false
	var stack := self.get_stack(from)
	if stack == null or stack.is_empty() or not target.accepts(stack):
		return false
	var other := target.get_stack(to)
	if other != null and not other.is_empty():
		if not _can_merge_loot(stack, other) or other.is_full():
			return false
		stack.count = other.merge_amount(stack.count)
	else:
		if not target._footprint_free(to, footprint_size(from)):
			return false
		target.cells[to] = stack
		target.set_rotated(to, is_rotated(from))
	if target.get_stack(to) == stack or stack.is_empty():
		cells[from] = null
		set_rotated(from, false)
	target.changed.emit()
	changed.emit()
	return true


## 点击取物仍自动找位置，整堆放不下时两边保持原样。
func take_to(from: int, target: Inventory) -> bool:
	if target == null or target == self:
		return false
	var stack := self.get_stack(from)
	if stack == null or stack.is_empty() or not target.accepts(stack):
		return false
	var left := stack.count
	var merges: Dictionary = {}
	for raw in target.cells:
		var other := raw as ItemStack
		if other == null or other.is_empty() or not _can_merge_loot(stack, other):
			continue
		var amount := mini(left, other.room())
		if amount > 0:
			merges[other] = amount
			left -= amount
			if left == 0:
				break
	var fit := target.find_spot_for(stack.data.grid_size()) if left > 0 else {}
	if left > 0 and int(fit.get("x", -1)) < 0:
		return false
	for other in merges:
		other.count += int(merges[other])
	if left > 0:
		var to := target._cell_index(Vector2i(int(fit.x), int(fit.y)))
		stack.count = left
		target.cells[to] = stack
		target.set_rotated(to, bool(fit.rotated))
	cells[from] = null
	set_rotated(from, false)
	target.changed.emit()
	changed.emit()
	return true


static func _can_merge_loot(a: ItemStack, b: ItemStack) -> bool:
	return a.data.weapon == null and not a.data.is_container() \
		and (a.data == b.data or (a.data.id != "" and a.data.id == b.data.id)) \
		and a.generation == b.generation and a.durability == b.durability \
		and a.durability_loss == b.durability_loss


## 联机拖放按玩家点到的库存状态校验，迟到的操作不能挪走后来进入这一格的物品。
func move_stamp(index: int) -> Array:
	var anchor := anchor_of(index)
	return stack_move_stamp(anchor, self.get_stack(anchor), is_rotated(anchor))


static func stack_move_stamp(anchor: int, stack: ItemStack, turned: bool) -> Array:
	if stack == null or stack.data == null:
		return [anchor]
	return [anchor, stack.data.id, stack.count, stack.weapon_build_id,
		stack.generation, turned, stack.durability, stack.durability_loss]


func swap(a: int, b: int) -> bool:
	if not _valid(a) or not _valid(b) or a == b:
		return false
	var sa := cells[a] as ItemStack
	var sb := cells[b] as ItemStack
	if sa != null and not accepts(sa):
		return false
	if sb != null and not accepts(sb):
		return false
	if sa != null and not _footprint_free(b, sa.data.grid_size(), [a, b]):
		return false
	if sb != null and not _footprint_free(a, sb.data.grid_size(), [a, b]):
		return false
	cells[a] = sb
	cells[b] = sa
	changed.emit()
	return true


## 把散落的同类堆并到一起（鸭科夫的"整理"就是这一步 + 排序）。
func auto_stack() -> int:
	var merged := 0
	for i in cells.size():
		if is_locked(i):
			continue
		var a := cells[i] as ItemStack
		if a == null or a.is_empty() or a.is_full():
			continue
		for j in range(i + 1, cells.size()):
			if is_locked(j):
				continue
			var b := cells[j] as ItemStack
			if b == null or b.is_empty() or b.data == null:
				continue
			if b.data.resource_path != a.data.resource_path:
				continue
			var before := b.count
			var left := a.merge_amount(b.count)
			# 并进去多少就记多少：整堆并完时也要算，否则返回值永远是 0
			merged += before - left
			if left == 0:
				cells[j] = null
				rotated.erase(j)
			else:
				b.count = left
	if merged > 0:
		changed.emit()
	return merged


# ---------------------------------------------------------------- 拆分

## 从某格拆出 n 个放到空格里，返回新格子下标；拆不动返回 -1。
func split_to_empty(index: int, amount: int) -> int:
	if not _valid(index) or amount <= 0:
		return -1
	var s := self.get_stack(index)
	if s == null or s.is_empty() or s.count <= amount:
		return -1
	var spot := find_spot_size(s.data.grid_size())
	if spot.x < 0:
		return -1
	var out := s.split(amount)
	s.take_amount(out.count)
	var target := _cell_index(spot)
	cells[target] = out
	changed.emit()
	return target


## 对半拆（鸭科夫里右键拆分就是把一堆分成两堆）。
func split_half(index: int) -> int:
	var s := self.get_stack(index)
	if s == null or s.count < 2:
		return -1
	return split_to_empty(index, s.count / 2)


# ---------------------------------------------------------------- 排序

## 排序：锁住的格子原地不动，只整理没锁的格子。
func sort(mode: int) -> void:
	var snapshot := cells.duplicate()
	var rot_snapshot := rotated.duplicate()
	var items: Array[ItemStack] = []
	var kept: Array[int] = []
	for i in cells.size():
		if is_locked(i):
			continue
		var s := cells[i] as ItemStack
		if s != null and not s.is_empty():
			items.append(s)
		cells[i] = null
		rotated.erase(i)
	items.sort_custom(func(x: ItemStack, y: ItemStack) -> bool:
		return _sort_less(x, y, mode))
	# 逐件重新装箱；有任何一件装不下就整次回滚，避免"整理把东西弄丢"
	for s in items:
		var spot := find_spot_size(s.data.grid_size())
		if spot.x < 0:
			cells = snapshot
			rotated = rot_snapshot
			changed.emit()
			return
		kept.append(_cell_index(spot))
		cells[_cell_index(spot)] = s
	changed.emit()


func _sort_less(x: ItemStack, y: ItemStack, mode: int) -> bool:
	if x.data == null or y.data == null:
		return false
	match mode:
		ItemDefs.SortMode.CATEGORY:
			var ox := ItemDefs.CATEGORY_ORDER.get(x.data.category, 99) as int
			var oy := ItemDefs.CATEGORY_ORDER.get(y.data.category, 99) as int
			if ox != oy:
				return ox < oy
			return x.data.display_name < y.data.display_name
		ItemDefs.SortMode.QUALITY:
			if x.data.quality != y.data.quality:
				return x.data.quality > y.data.quality
			return x.data.value > y.data.value
		ItemDefs.SortMode.VALUE:
			return x.value() > y.value()
		ItemDefs.SortMode.WEIGHT:
			return x.weight() < y.weight()
		_:
			return x.data.display_name < y.data.display_name


# ---------------------------------------------------------------- 统计

func total_weight() -> float:
	var w := 0.0
	for c in cells:
		var s := c as ItemStack
		if s != null and not s.is_empty():
			w += s.weight()
	return w


func total_value() -> int:
	var v := 0
	for c in cells:
		var s := c as ItemStack
		if s != null and not s.is_empty():
			v += s.value()
	return v


func count_of(data: ItemData) -> int:
	if data == null:
		return 0
	var n := 0
	for c in cells:
		var s := c as ItemStack
		if s != null and not s.is_empty() and s.data != null \
				and s.data.resource_path == data.resource_path:
			n += s.count
	return n


func count_of_id(item_id: String) -> int:
	var n := 0
	for c in cells:
		var s := c as ItemStack
		if s != null and not s.is_empty() and s.data != null and s.data.id == item_id:
			n += s.count
	return n


func first_index_of(data: ItemData) -> int:
	if data == null:
		return -1
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s != null and not s.is_empty() and s.data != null \
				and s.data.resource_path == data.resource_path:
			return i
	return -1


## 吃掉 n 个指定物品（换弹 / 消耗用），返回实际吃掉的数量。
func consume(data: ItemData, amount: int) -> int:
	if data == null or amount <= 0:
		return 0
	var left := amount
	for i in cells.size():
		if left <= 0:
			break
		var s := cells[i] as ItemStack
		if s == null or s.is_empty() or s.data == null:
			continue
		if s.data.resource_path != data.resource_path:
			continue
		var got := s.take_amount(left)
		left -= got
		if s.is_empty():
			cells[i] = null
	if left != amount:
		changed.emit()
	return amount - left


## 把所有格子清出来（死亡掉落 / 转移到别的容器时用）。
func take_all() -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	for i in cells.size():
		var s := cells[i] as ItemStack
		if s != null and not s.is_empty():
			out.append(s)
		cells[i] = null
	changed.emit()
	return out


# ---------------------------------------------------------------- 内部

func _valid(index: int) -> bool:
	return index >= 0 and index < cells.size()


func _cell_index(spot: Vector2i) -> int:
	return spot.y * columns + spot.x


func _spot_of(index: int) -> Vector2i:
	return Vector2i(index % columns, int(index / columns))


func is_rotated(index: int) -> bool:
	return rotated.has(index)


func set_rotated(index: int, on: bool) -> void:
	if on:
		rotated[index] = true
	else:
		rotated.erase(index)


## 这一格上的物品实际占几列几行（转置过就换宽高）。
func _size_at(index: int) -> Vector2i:
	var s := cells[index] as ItemStack
	if s == null or s.data == null:
		return Vector2i(1, 1)
	var sz := s.data.grid_size()
	return Vector2i(sz.y, sz.x) if is_rotated(index) else sz


func _area_at(index: int) -> int:
	var sz := _size_at(index)
	return sz.x * sz.y


## 这一堆实际占的列×行（已含旋转）。给界面画跨格边框用。
func footprint_size(index: int) -> Vector2i:
	return _size_at(index)


## 这个锚点上的物品，占格是否完整落在网格内。
func _footprint_fits(index: int) -> bool:
	return _fits_rect(index, _size_at(index))


func _fits_rect(index: int, size: Vector2i) -> bool:
	if not _valid(index):
		return false
	var p := _spot_of(index)
	var end := p + size - Vector2i.ONE
	return end.x < columns and end.y < rows() and _valid(_cell_index(end))


## 这块区域是否完全空着。`ignore` 里的锚点当作不存在（移动 / 交换时用）。
func _footprint_free(index: int, size: Vector2i, ignore: Array = []) -> bool:
	if not _fits_rect(index, size):
		return false
	var p := _spot_of(index)
	for dy in size.y:
		for dx in size.x:
			var ci := _cell_index(Vector2i(p.x + dx, p.y + dy))
			if not _valid(ci):
				return false
			var own := cells[ci] as ItemStack
			if own != null and not own.is_empty() and not ignore.has(ci):
				return false
			var owner := _covered_anchor(ci)
			if owner >= 0 and not ignore.has(owner) and not ignore.has(ci):
				return false
	return true


## 这一格被哪一个多格物品盖住（锚点格号）；没有返回 -1。
## 自己就是锚点的格子返回 -1（不算被盖）。
func _covered_anchor(index: int) -> int:
	for i in cells.size():
		if i == index:
			continue
		var s := cells[i] as ItemStack
		if s == null or s.is_empty():
			continue
		for ci in _footprint_cells(i):
			if ci == index:
				return i
	return -1


## 锚点 i 覆盖的所有格号（含锚点自己）。越界的不会返回。
func _footprint_cells(index: int) -> Array[int]:
	var out: Array[int] = []
	if not _valid(index):
		return out
	var size := _size_at(index)
	var p := _spot_of(index)
	for dy in size.y:
		for dx in size.x:
			var ci := _cell_index(Vector2i(p.x + dx, p.y + dy))
			if _valid(ci):
				out.append(ci)
	return out


## 行优先首适配：先试原朝向，再试旋转 90°。返回锚点格号，找不到返回 (-1,-1)。
## `out_rotated` 通过 `find_spot_for()` 拿。
func find_spot_size(size: Vector2i) -> Vector2i:
	var r := find_spot_for(size)
	return Vector2i(int(r.get("x", -1)), int(r.get("y", -1)))


func find_spot_for(size: Vector2i, allow_rotate := true) -> Dictionary:
	var tries: Array[Vector2i] = [size]
	if allow_rotate and size.x != size.y:
		tries.append(Vector2i(size.y, size.x))
	for t in tries:
		for y in rows():
			for x in columns:
				var idx := _cell_index(Vector2i(x, y))
				if idx >= cells.size():
					continue
				if _footprint_free(idx, t):
					return {"x": x, "y": y, "rotated": t != size, "size": t}
	return {"x": -1, "y": -1, "rotated": false, "size": size}


## 空格子的填充顺序：从头扫（鸭科夫 `GetFirstEmptyPosition()` 的语义）。
func _empty_cell_order() -> Array[int]:
	var out: Array[int] = []
	for i in cells.size():
		if is_empty_cell(i):
			out.append(i)
	return out
