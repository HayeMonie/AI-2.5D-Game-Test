class_name LootContainer
extends Node3D
## 世界里能翻的实体容器：弹药箱、杂物箱、柜子、战术箱……（S6 · 参考 duckov LootBox）
##
## 外观与容量都来自现成的容器类 `ItemData`（`container_s / container_m /
## container_l / container_paper_box` 那几个），格子数就是它的
## `container_capacity`，所以"小箱子装得少"这件事不用另外配表。
##
## 搜索行为不在自己身上：它只实现 `SearchState` 要求的宿主协议，
## 计时、揭示、打断、拿取全在 SearchState 里，和尸体共用一套。

const GROUP := "loot_containers"
## 摸一个箱子要多久（秒）：比尸体快，箱子里本来就没什么个人隐私
const TIME := SearchState.TIME_CONTAINER
## 翻找时箱子抖多快（弧度/秒）。纯表现，不改数值。
const RUMMAGE_FREQ := 26.0
## 翻找时最大位移（米）与最大倾角（弧度）
const RUMMAGE_SHIFT := 0.022
const RUMMAGE_TILT := 0.075

var data: ItemData = null
var contents: Inventory = null
var search: SearchState = null
## 造型部件（`_build_mesh` 里建好）：翻找动画只动它们，不动根节点，
## 免得搜索距离判定跟着抖。
var _parts: Array[MeshInstance3D] = []
var _part_base: Array[Transform3D] = []
var _rummage_t := 0.0
var _rummaging := false

func building_focus_roots()->Array:
	return _parts


## 在 `pos` 放一个箱子，塞进 `entries` 那些东西。
static func spawn(pos: Vector3, box: ItemData, entries: Array[ItemStack]) -> LootContainer:
	if box == null or not box.is_container():
		return null
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var lc := LootContainer.new()
	var root := tree.root
	var scene := root.get_child(root.get_child_count() - 1) if root.get_child_count() > 0 else root
	scene.add_child(lc)
	lc.global_position = pos
	lc.setup(box, entries)
	return lc


## 摇一份内容（件数走 `data/loot/loot.tres` 的分布，S-11）。
## 容器类与钥匙不往里塞（钥匙另有去处，容器套容器没有意义），
## 只收指定类别的箱子（钥匙包）也不会被塞进别的东西 ——
## 否则"摇出来"和"拖进去"两套规则会打架。
## 世界里的箱子**一定有东西**：`active_chance` 那一关本来会让一部分箱子颗粒无收，
## 而空箱子长得跟能翻的一模一样 —— 玩家按 E 什么都没有只会以为坏了（改 `can_search`
## 让空箱子不给提示也不行：那还是"看起来能搜、其实搜不了"）。要空就别摆出来。
static func roll_contents(box: ItemData, want := 0) -> Array[ItemStack]:
	return _roll_filled(box, want)


## 带分区倍率地摇一份（main 撒点时件数 / 品质走本层档位）。
static func roll_contents_zoned(box: ItemData, item_mult: float,
		quality_mult: float) -> Array[ItemStack]:
	return _roll_filled(box, 0, item_mult, quality_mult)


## 摇空了重摇，再空就硬塞一件（`want > 0` 按调用方指定的件数摇，不重摇）。
static func _roll_filled(box: ItemData, want := 0, item_mult := -1.0,
		quality_mult := -1.0) -> Array[ItemStack]:
	var out := LootService.roll_contents(box, want, item_mult, quality_mult)
	if not out.is_empty() or want > 0:
		return out
	for _retry in 3:
		out = LootService.roll_contents(box, 0, item_mult, quality_mult)
		if not out.is_empty():
			return out
	return LootService.roll_contents(box, 1, 1.0, 1.0)


func setup(box: ItemData, entries: Array[ItemStack]) -> void:
	data = box
	contents = Inventory.new(box.container_capacity, box.container_columns)
	# 只收指定类别（原作 `container.json` 的 `require_tags`，钥匙包 = 只收钥匙）
	contents.only_categories = box.container_categories
	if entries != null:
		for s in entries:
			if s == null or s.is_empty():
				continue
			if not contents.add_stack(s):
				break
	add_to_group(GROUP)
	_build_mesh()
	search = SearchState.new()
	search.name = "SearchState"
	add_child(search)
	search.setup(self, box.display_name, TIME, contents.columns, contents.capacity)
	rotation.y = randf() * TAU
	set_process(true)


## 有人在翻这个箱子：抖两下，越摸到后面越轻（EFT 那味儿）。
## 只动造型部件，根节点不动 —— 搜索距离用的是根节点坐标。
func _process(delta: float) -> void:
	var on := search != null and search.active and not search.is_done()
	if on:
		_rummage_t += delta
		var k := 1.0 - 0.4 * clampf(search.progress, 0.0, 1.0)
		var t := _rummage_t * RUMMAGE_FREQ
		for i in _parts.size():
			var mi := _parts[i] as MeshInstance3D
			if not is_instance_valid(mi):
				continue
			var base := _part_base[i] as Transform3D
			var b := base.origin
			b.x += sin(t) * RUMMAGE_SHIFT * k
			b.z += sin(t * 0.73 + 1.1) * RUMMAGE_SHIFT * 0.6 * k
			var xf := Transform3D(base.basis, b)
			mi.transform = xf.rotated_local(Vector3.FORWARD, sin(t * 0.9) * RUMMAGE_TILT * k)
	elif _rummaging:
		for i in _parts.size():
			var mi2 := _parts[i] as MeshInstance3D
			if is_instance_valid(mi2):
				mi2.transform = _part_base[i] as Transform3D
		_rummage_t = 0.0
	_rummaging = on


# ---------------------------------------------------------------- SearchState 宿主协议

func can_search() -> bool:
	return contents != null


func search_grid_inventory() -> Inventory:
	return contents


## 内容按格子顺序摊平：第 i 条 = 第 i 个非空格。
func search_entries() -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	if contents == null:
		return out
	for i in contents.cells.size():
		var s := contents.get_stack(i)
		if s != null and not s.is_empty():
			out.append(s)
	return out


func search_take(index: int, comp: InventoryComponent) -> bool:
	var cell := _cell_of_entry(index)
	if cell < 0 or comp == null:
		return false
	var s := contents.get_stack(cell)
	if s == null or s.is_empty() or s.data == null:
		return false
	# 交出去的是一份新的堆：容器里那一格要保持原样，直到真的拿走
	var moved := ItemStack.new(s.data, s.count)
	moved.durability = s.durability
	# 累计维修损耗也要跟着走：修过的东西再塞回箱子里不能"修好如初"
	moved.durability_loss = s.durability_loss
	if not comp.pickup_stack(moved):
		return false
	contents.remove_at(cell)
	search_item_taken()
	return true


func search_item_taken() -> void:
	TutorialBus.fire("search", {"box": data.id if data != null else ""})


## 空箱保留格网；只有宿主失效才关闭面板。
func search_invalidated() -> bool:
	return not is_instance_valid(self) or contents == null


func _cell_of_entry(index: int) -> int:
	if contents == null or index < 0:
		return -1
	var seen := 0
	for i in contents.cells.size():
		var s := contents.get_stack(i)
		if s == null or s.is_empty():
			continue
		if seen == index:
			return i
		seen += 1
	return -1


# ---------------------------------------------------------------- 造型

## 抄 `WorldItem._build_mesh` 的箱子那一路，只是大一圈（地上的箱子比一坨战利品显眼）。
func _build_mesh() -> void:
	if data == null:
		return
	_parts.clear()
	_part_base.clear()
	var d := data
	var box := BoxMesh.new()
	var s := 0.34 * d.drop_scale * 1.6
	box.size = Vector3(s * 1.3, s * 1.4, s * 1.0)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = d.category_color()
	mat.metallic = 0.15
	mat.roughness = 0.7
	mat.emission_enabled = true
	mat.emission = d.quality_color()
	mat.emission_energy = 0.25
	mi.material_override = mat
	mi.position.y = 0.32
	add_child(mi)
	_parts.append(mi)
	_part_base.append(mi.transform)
	if d.quality >= ItemDefs.Quality.RARE:
		var halo := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.42
		sphere.height = 0.84
		sphere.radial_segments = 8
		sphere.rings = 4
		halo.mesh = sphere
		var hm := StandardMaterial3D.new()
		hm.albedo_color = d.quality_color()
		hm.emission_enabled = true
		hm.emission = d.quality_color()
		hm.emission_energy = 1.2
		hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		hm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		hm.cull_mode = BaseMaterial3D.CULL_DISABLED
		halo.material_override = hm
		halo.position.y = 0.32
		add_child(halo)
		_parts.append(halo)
		_part_base.append(halo.transform)
