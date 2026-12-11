class_name RustWreck
extends Node3D
## 残骸类目标：啃食者的食物（文档 §4.3 目标类型表）。
##
## 一堆扭曲的废铁 / 一具裹着装备的残骸：既是啃食者的食物，也是玩家能蹲下来翻的
## 容器（S6）。摸取规则不在自己身上 —— 它只实现 `SearchState` 要求的宿主协议，
## 计时 / 揭示 / 打断与尸体、世界箱子共用同一套（见 `SearchState`）。
## 子类（`Corpse`）拿快照顶掉这份内容，规则不变。

enum Kind { WRECK, CORPSE, DROP }

## 残骸里最多塞几件（格数 / 列数）。一堆废铁塞不下整个背包
const WRECK_SLOTS := 6
const WRECK_COLUMNS := 3
## 摇内容的件数倍率：比地上刷新点再寒酸一点，废铁不是补给点
const WRECK_ROLL_MULT := 0.8
## 什么都没摇到时的兜底：至少让"蹲下来摸"这件事有回报
const WRECK_FALLBACK := "mat_scrap"

@export var kind: int = Kind.WRECK
@export var label := "残骸"

## 已被啃食者掏空（§4.4 状态 3 之后）
var taken := false
var _body: Node3D = null
## 残骸里的东西。**懒摇**：开局那一刻物品表可能还没装完，等第一次要摸再摇，
## 1~3 堆废铁也不值得在加载期扫一遍上千条物品表。
var contents: Inventory = null
## 搜索状态机（S6）：玩家按 E 摸残骸时由它计时、逐格显形
var search: SearchState = null


func _ready() -> void:
	add_to_group("wreck")
	add_to_group("map_marker")
	_build_mesh()
	# 子类（`Corpse`）先跑 `_ready` 建好了就沿用，别挂两个状态机进同一个组
	if search == null:
		search = SearchState.new()
		search.name = "SearchState"
		add_child(search)
	search.setup(self, label if label != "" else kind_name(), search_time())


## 摸一堆残骸 1.8 s（比尸体快：废铁没什么个人隐私）。`Corpse` 会按来源顶掉它。
func search_time() -> float:
	return SearchState.TIME_WRECK


## 被啃食者拆完（§4.4 状态 3）：东西随残骸一起塌掉，正在摸的人被踢开。
func consume() -> void:
	if taken:
		return
	taken = true
	CombatFX.feathers(global_position + Vector3(0.0, 0.6, 0.0), Vector3.UP,
		Color(0.45, 0.28, 0.14), 10)
	if _body != null:
		_body.scale = Vector3(1.0, 0.35, 1.0)
	_clear_contents()
	if search != null:
		search.abort()


## 拆解耗时（原 RustWreck 的实现，保留给啃食者那一条线用）
func dismantle_time() -> float:
	# 读 `corpse` 组（S5）："抢回装备的窗口"要有自己的旋钮，改它不牵动啃食者。
	# 兜底回 `gnawer` 组，万一有人把 corpse 组的字段删了也还能跑。
	var t: float = RustDefs.num("corpse", "dismantle_wreck",
		RustDefs.num("gnawer", "dismantle_wreck", 30.0))
	if kind == Kind.CORPSE:
		t = RustDefs.num("corpse", "dismantle_corpse",
			RustDefs.num("gnawer", "dismantle_corpse", 45.0))
	return t


func kind_name() -> String:
	match kind:
		Kind.CORPSE:
			return "尸体"
		Kind.DROP:
			return "掉落物"
		_:
			return "残骸"


# ---------------------------------------------------------------- 搜索（S6 · SearchState 宿主协议）

## 残骸也是容器 —— 走过去按 E 一格一格摸，和尸体 / 世界箱子同一套流程。
func can_search() -> bool:
	return not taken and wreck_contents().used_count() > 0


## 能被摸到的东西：按格子顺序摊平，第 i 条 = 第 i 个非空格。
func search_entries() -> Array[ItemStack]:
	var inv := wreck_contents()
	var out: Array[ItemStack] = []
	for i in inv.cells.size():
		var s := inv.get_stack(i)
		if s != null and not s.is_empty():
			out.append(s)
	return out


## 拿走第 index 件（index 对的是 `search_entries()` 出来的顺序）。
func search_take(index: int, comp: InventoryComponent) -> bool:
	var inv := wreck_contents()
	var cell := -1
	var seen := 0
	for i in inv.cells.size():
		var s := inv.get_stack(i)
		if s == null or s.is_empty():
			continue
		if seen == index:
			cell = i
			break
		seen += 1
	if cell < 0 or comp == null:
		return false
	var st := inv.get_stack(cell)
	if st == null or st.is_empty() or st.data == null:
		return false
	# 交出去的是一份新的堆：残骸里那一格要保持原样，直到真的拿走
	var moved := ItemStack.new(st.data, st.count)
	moved.durability = st.durability
	moved.durability_loss = st.durability_loss
	if not comp.pickup_stack(moved):
		return false
	inv.remove_at(cell)
	return true


## 掏空了 / 被啃光了：面板自己关掉。
func search_invalidated() -> bool:
	if not is_instance_valid(self):
		return true
	return taken or wreck_contents().used_count() == 0


## 懒摇一份内容：第一次有人要摸才摇，之后一直复用这堆东西。
func wreck_contents() -> Inventory:
	if contents == null:
		contents = Inventory.new(WRECK_SLOTS, WRECK_COLUMNS)
		var rolls := LootService.roll_pile(WRECK_ROLL_MULT)
		# 摇空了兜一件废铁：一堆"按 E 也摸不出东西"的废铁比没有它还糟
		if rolls.is_empty():
			var scrap := ItemRegistry.item_by_id(WRECK_FALLBACK)
			if scrap != null:
				rolls = [ItemStack.new(scrap, 1)]
		for one in rolls:
			var s := one as ItemStack
			if s == null or s.is_empty():
				continue
			if not contents.add_stack(s):
				break
	return contents


func _clear_contents() -> void:
	if contents == null:
		return
	for i in contents.cells.size():
		if contents.get_stack(i) != null:
			contents.remove_at(i)


func _build_mesh() -> void:
	_body = Node3D.new()
	add_child(_body)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.38, 0.33, 0.29)
	mat.roughness = 0.9
	mat.metallic = 0.3
	var pieces := [
		[Vector3(1.5, 0.35, 1.1), Vector3(0.0, 0.18, 0.0)],
		[Vector3(0.9, 0.55, 0.8), Vector3(0.25, 0.45, 0.15)],
		[Vector3(0.35, 0.9, 0.35), Vector3(-0.45, 0.45, -0.3)],
		[Vector3(1.2, 0.2, 0.25), Vector3(0.1, 0.75, -0.5)],
	]
	for p in pieces:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = p[0] as Vector3
		mi.mesh = box
		mi.material_override = mat
		mi.position = p[1] as Vector3
		mi.rotation.y = randf() * TAU
		_body.add_child(mi)
	# 没被吃掉的装备露在外面：视觉上告诉玩家"这里还有东西可以抢回来"
	var gun := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(0.12, 0.12, 0.75)
	gun.mesh = gb
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.24, 0.24, 0.26)
	gm.metallic = 0.7
	gun.material_override = gm
	gun.position = Vector3(0.35, 0.35, 0.35)
	gun.rotation.y = 0.6
	_body.add_child(gun)
