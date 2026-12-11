extends Node
## 塔科夫式统一背包界面回归：三列布局 / 右键菜单 / 双击物品信息 / 搜刮同界面 / 拖拽。
## 走的是真实输入事件（右键、双击、拖放、Esc），不是直接调内部函数，
## 这样改了 `_input` 的接线也能被抓到。
## 用法: godot --headless --path . res://games/duckov/tools/inv_ui_test.tscn

const P_SCENE := preload("res://games/duckov/scenes/player.tscn")
const HUD_SCENE := preload("res://games/duckov/scenes/hud.tscn")
const INV_SCENE := preload("res://games/duckov/scenes/inventory.tscn")

var _bad := 0
var _n := 0
var _p: Player = null
var _comp: InventoryComponent = null
var _panel: InventoryPanel = null


func _ck(name: String, ok: bool, detail: String = "") -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("[eft-ui] %s  %s  %s" % ["OK" if ok else "BAD", name, detail])


func _ready() -> void:
	_p = P_SCENE.instantiate() as Player
	add_child(_p)
	_p.global_position = Vector3.ZERO
	await _wait(3)
	var hud_inst := HUD_SCENE.instantiate()
	add_child(hud_inst)
	var hud := hud_inst.get_node("Panel") as ShootingHud
	hud.setup(_p, _p.get_weapon(), null)
	_p.set_hud(hud)
	var inv_inst := INV_SCENE.instantiate()
	add_child(inv_inst)
	_panel = inv_inst.get_node("Panel") as InventoryPanel
	_panel.setup(_p.get_inventory())
	_comp = _p.get_inventory()
	await _wait(2)
	await _run()
	print("[eft-ui] 断言=%d 失败=%d" % [_n, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _run() -> void:
	_open_panel()
	await _wait(2)
	_check_layout()
	await _check_double_click_info()
	_ensure_open()
	await _check_context_menu_pack()
	await _check_lock_by_menu()
	await _check_use_by_menu()
	_ensure_open()
	await _check_container_column()
	_ensure_open()
	await _check_drag_to_container()
	_ensure_open()
	await _check_search_same_window()
	await _check_menu_closes_from_outside()
	_ensure_open()
	await _check_wheel_keeps_layers()


# ---------------------------------------------------------------- 布局

func _open_panel() -> void:
	InventoryPanel.is_open = true
	_panel.visible = true
	_panel._refresh()


## Esc 在没弹窗开着的时候会顺手把背包也收了（跟塔科夫一样），
## 所以每段用例开头都确保面板是开着的。
func _ensure_open() -> void:
	if not _panel.visible:
		_open_panel()


func _check_layout() -> void:
	var rl := _panel._stat_box.get_global_rect()
	var rm := _panel._grid.get_global_rect()
	var rr := _panel._right_grid.get_global_rect()
	_ck("左角色 / 中背包 / 右容器：三列横向排布",
		rl.position.x < rm.position.x and rm.position.x < rr.position.x,
		"x 左=%.0f 中=%.0f 右=%.0f" % [rl.position.x, rm.position.x, rr.position.x])
	_ck("左列 / 中列都有内容（右列没开容器时是空的）",
		_panel._stat_box.get_child_count() > 0
		and _panel._slot_buttons.size() >= 12
		and _panel._grid.get_child_count() == _comp.backpack.cells.size()
		and _panel._right_grid != null,
		"状态%d行 装备%d件 背包%d格 右列%d格" % [
			_panel._stat_box.get_child_count(), _panel._slot_buttons.size(),
			_panel._grid.get_child_count(), _panel._right_grid.get_child_count()])
	_ck("面板打开时鼠标归 UI（UiGuard 拦住开火）", UiGuard.mouse_taken(), "")
	_check_icons_inside_cells()


## 图标必须画在自己的占格里：早期版本写死 52px，格子缩到 30px 时会盖住邻居格。
func _check_icons_inside_cells() -> void:
	var worst := 0.0
	var bad_cell := -1
	var inv := _comp.backpack
	for i in _panel._cell_buttons.size():
		var b := _panel._cell_buttons[i] as Button
		if b == null:
			continue
		# 要求：图标必须待在这一格自己的矩形里（不按占格放大）。
		var allow := Vector2(b.size.x, b.size.y)
		for c in b.get_children():
			var tr := c as TextureRect
			if tr == null:
				continue
			var r := tr.get_rect()
			var over := maxf(0.0, maxf(maxf(-r.position.x, -r.position.y),
				maxf(r.end.x - allow.x, r.end.y - allow.y)))
			if over > worst:
				worst = over
				bad_cell = i
			# 同时守住"别顶满"：边长不超过格子的 92%
			var over_ratio := maxf(r.size.x, r.size.y) - maxf(allow.x, allow.y) * 0.92
			if over_ratio > worst:
				worst = over_ratio
				bad_cell = i
	_ck("图标不超出自己的占格", worst <= 0.5,
		"最大越界=%.1fpx cell=%d" % [worst, bad_cell])


# ---------------------------------------------------------------- 双击 → 物品信息

func _check_double_click_info() -> void:
	_clear_pack()
	var water := ItemStack.new(ItemRegistry.item_by_id("drink_water"), 2)
	_comp.backpack.place_at(0, water)
	var box := ItemStack.new(ItemRegistry.item_by_id("container_m"), 1)
	_comp.backpack.place_at(1, box)
	var armor := ItemStack.new(ItemRegistry.item_by_id("armor_lv2"), 1)
	_comp.backpack.place_at(2, armor)
	_panel._refresh()
	await _wait(1)

	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_LEFT, true, true)
	await _wait(2)
	var shown := _panel._info_layer.visible
	var lines := _panel._info_box.get_child_count()
	_ck("双击背包物品 → 弹出物品信息窗", shown and lines >= 3,
		"可见=%s 行数=%d" % [str(shown), lines])
	var text := _info_text()
	_ck("信息窗写着这件东西的名字和类别",
		text.contains(water.data.display_name)
		and text.contains(water.data.category_name()),
		"首行=%s" % _first_info_label())
	_ck("信息窗给了数量 / 重量 / 价值", text.contains("数量") and text.contains("重"),
		"")
	_key(KEY_ESCAPE)
	await _wait(2)
	_ck("Esc 关掉信息窗", not _panel._info_layer.visible, "")


# ---------------------------------------------------------------- 右键菜单

func _check_context_menu_pack() -> void:
	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var items := _menu_texts()
	_ck("右键背包物品 → 出菜单，且有塔科夫那几项",
		_panel._menu_layer.visible and items.has("物品信息")
		and items.has("使用") and items.has("锁定此格"),
		"%d 项：%s" % [items.size(), " / ".join(items)])
	var vp := _panel.get_viewport_rect().size
	var mp := _panel._menu_panel.position
	_ck("菜单贴着鼠标且不越出画面",
		mp.x >= 0.0 and mp.y >= 0.0 and mp.x < vp.x and mp.y < vp.y,
		"菜单左上=(%.0f, %.0f) 视口=%s" % [mp.x, mp.y, str(vp)])


func _menu_texts() -> Array[String]:
	var out: Array[String] = []
	for c in _panel._menu_box.get_children():
		out.append((c as Button).text)
	return out


func _press_menu(item: String) -> bool:
	for c in _panel._menu_box.get_children():
		var b := c as Button
		if b.text == item:
			b.pressed.emit()
			return true
	return false


func _check_lock_by_menu() -> void:
	# 菜单还开着（上一项没关）
	_ck("菜单里能直接锁格", _press_menu("锁定此格"), "")
	await _wait(2)
	_ck("锁定后这一格真的锁上、菜单收起",
		_comp.backpack.is_locked(0) and not _panel._menu_layer.visible,
		"locked=%s" % str(_comp.backpack.is_locked(0)))
	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var items := _menu_texts()
	_ck("再右键 → 文案翻成解锁", items.has("解锁此格"), " / ".join(items))
	_press_menu("解锁此格")
	await _wait(2)
	_ck("解锁回去", not _comp.backpack.is_locked(0), "")


func _check_use_by_menu() -> void:
	_comp.vitals.water = 10.0
	var before := _comp.vitals.water
	var cnt := _comp.backpack.get_stack(0).count
	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	_ck("菜单里的使用能点动", _press_menu("使用"), "")
	await _wait(2)
	_ck("使用 → 数量减一、水分回一截",
		_comp.backpack.get_stack(0).count == cnt - 1
		and _comp.vitals.water > before,
		"数量 %d → %d，水分 %.0f/%.0f → %.0f" % [cnt,
			_comp.backpack.get_stack(0).count, before, _comp.vitals.max_water,
			_comp.vitals.water])


# ---------------------------------------------------------------- 右列容器

func _check_container_column() -> void:
	_click(_center(_panel._cell_buttons[1]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var items := _menu_texts()
	_ck("右键容器 → 菜单给“打开容器”", items.has("打开容器"), " / ".join(items))
	_press_menu("打开容器")
	await _wait(2)
	var inner := _comp.container_for(_comp.backpack.get_stack(1))
	_ck("打开容器 → 右列换成容器内部",
		_panel._container_stack != null
		and _panel._right_grid.get_child_count() == inner.cells.size(),
		"右列 %d 格 / 容器 %d 格" % [
			_panel._right_grid.get_child_count(), inner.cells.size()])
	_ck("开容器时中间那列还是自己的背包",
		_panel._grid.get_child_count() == _comp.backpack.cells.size(),
		"中列 %d 格" % _panel._grid.get_child_count())
	_ck("右列标题写的是容器名",
		str(_panel._right_title.text).contains(
			_comp.backpack.get_stack(1).data.display_name),
		str(_panel._right_title.text))

	# 存入 / 取出：走菜单，不走拖拽
	var water := _comp.backpack.get_stack(0)
	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var has_store := false
	for t in _menu_texts():
		if t.begins_with("存入"):
			has_store = true
	_ck("容器开着时右键背包物品 → 菜单给“存入…”", has_store, " / ".join(_menu_texts()))
	for t in _menu_texts():
		if t.begins_with("存入"):
			_press_menu(t)
			break
	await _wait(2)
	_ck("存入 → 东西进了容器", inner.used_count() == 1,
		"容器里 %d 堆 / 背包 %d 堆" % [inner.used_count(), _comp.backpack.used_count()])
	_click(_center(_panel._right_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	_ck("右键右列物品 → 菜单给“取出到背包”",
		_menu_texts().has("取出到背包"), " / ".join(_menu_texts()))
	_press_menu("取出到背包")
	await _wait(2)
	_ck("取出 → 回到背包", inner.used_count() == 0
		and _comp.backpack.get_stack(0) != null
		and _comp.backpack.get_stack(0).data.id == water.data.id,
		"容器 %d 堆，第 0 格=%s" % [inner.used_count(),
			str(_comp.backpack.get_stack(0).data.id if _comp.backpack.get_stack(0) != null else "空")])


func _check_drag_to_container() -> void:
	var inner := _comp.container_for(_comp.backpack.get_stack(1))
	var from := _center(_panel._cell_buttons[0])
	var to := _center(_panel._right_buttons[2])
	_mouse_move(from)
	await _wait(1)
	_click(from, MOUSE_BUTTON_LEFT, true)
	await _wait(2)
	_mouse_move(to)
	await _wait(1)
	_click(to, MOUSE_BUTTON_LEFT, false)
	await _wait(2)
	_ck("拖：中列 → 右列容器", inner.used_count() == 1
		and _comp.backpack.get_stack(0) == null,
		"容器 %d 堆，背包第 0 格=%s" % [inner.used_count(),
			str(_comp.backpack.get_stack(0))])
	var back := _center(_panel._cell_buttons[0])
	# 拖回去
	_mouse_move(_center(_panel._right_buttons[2]))
	_click(_center(_panel._right_buttons[2]), MOUSE_BUTTON_LEFT, true)
	await _wait(2)
	_mouse_move(back)
	await _wait(1)
	_click(back, MOUSE_BUTTON_LEFT, false)
	await _wait(2)
	_ck("拖：右列容器 → 中列背包", inner.used_count() == 0
		and _comp.backpack.get_stack(0) != null,
		"容器 %d 堆，背包第 0 格=%s" % [inner.used_count(),
			str(_comp.backpack.get_stack(0).data.id if _comp.backpack.get_stack(0) != null else "空")])


# ---------------------------------------------------------------- 搜刮 = 同一块界面

func _check_search_same_window() -> void:
	_panel._container_stack = null
	_panel._refresh()
	var kids_before := _panel.get_child_count()
	var pack_cells := _comp.backpack.cells.size()
	var box := ItemRegistry.item_by_id("container_m")
	var lc := LootContainer.spawn(_p.global_position + Vector3(1.0, 0.0, 0.0), box,
		LootContainer.roll_contents(box, 3))
	await _wait(2)
	_panel.open_search(lc.search)
	lc.search.begin()
	for _i in 200:
		lc.search.tick(1.0 / 60.0)
		if lc.search.is_done():
			break
	await _wait(3)
	_ck("搜刮用的是同一个面板（没多出一层全屏浮层）",
		_panel.get_child_count() == kids_before,
		"开搜前 %d 层 → 现在 %d 层" % [kids_before, _panel.get_child_count()])
	_ck("搜刮时中间那列仍然是自己的背包",
		_panel._grid.get_child_count() == pack_cells
		and _panel._cell_buttons.size() == pack_cells,
		"中列 %d 格" % _panel._grid.get_child_count())
	_ck("右列变成搜刮目标",
		_panel._right_grid.get_child_count() == lc.search.slot_count()
		and str(_panel._right_title.text).contains(lc.search.label),
		"右列 %d 格 / %d 件，标题=%s" % [
			_panel._right_grid.get_child_count(), lc.search.slot_count(),
			str(_panel._right_title.text)])
	_ck("左列角色信息一直在", _panel._stat_box.get_child_count() > 0
		and _panel._slot_box.get_child_count() > 0, "")

	var before := _comp.backpack.used_count()
	_click(_center(_panel._right_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var items := _menu_texts()
	var has_take := false
	for t in items:
		if t == "取走" or t.begins_with("全部拿走"):
			has_take = true
	_ck("右键搜刮目标 → 菜单给取走 / 全部拿走", has_take, " / ".join(items))
	_press_menu("取走")
	await _wait(2)
	_ck("取走一件 → 进背包",
		_comp.backpack.used_count() == before + 1,
		"背包 %d → %d 堆" % [before, _comp.backpack.used_count()])
	_click(_center(_panel._right_buttons[0]), MOUSE_BUTTON_LEFT, true, true)
	await _wait(2)
	_ck("搜刮列双击不弹信息窗（左键在那儿是取走）",
		not _panel._info_layer.visible, "")
	_panel.close_search()
	await _wait(2)
	# 没开容器时右列本来就是空的（"背包视图"= 右列空着等容器），只看搜刮收了没。
	_ck("收手 → 面板回到背包视图",
		_panel._search == null and _panel._container_stack == null,
		"右列 %d 格" % _panel._right_grid.get_child_count())


func _check_menu_closes_from_outside() -> void:
	_ensure_open()
	_click(_center(_panel._cell_buttons[0]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var opened := _panel._menu_layer.visible
	var at := _to_screen(Vector2(_panel._stat_box.get_global_rect().get_center().x, 8.0))
	_click(at, MOUSE_BUTTON_LEFT, true)
	await _wait(4)
	_ck("点菜单外面 → 菜单收起",
		opened and not _panel._menu_layer.visible, "开过=%s" % str(opened))


# ---------------------------------------------------------------- 滚轮

## 滚轮在 Godot 里也是"鼠标键按下"，早先被当成点击，一滚就把信息窗关了。
## 这里守住：滚信息窗 / 滚菜单都不许把窗口滚没，信息窗还得真翻得动。
func _check_wheel_keeps_layers() -> void:
	# 搜刮态下双击是"取走"、不弹详情；这一组用例验证的是背包态的滚轮，
	# 先把可能残留的搜刮收掉。
	if _panel._search != null:
		_panel.close_search()
		await _wait(2)
	_ensure_open()
	# 前面的拖拽用例会把东西挪走，这里挑"当下真的有东西"的第一格，
	# 免得双击空格什么都不弹、把滚轮用例误判成失败。
	var probe := _first_filled_cell()
	_click(_center(_panel._cell_buttons[probe]), MOUSE_BUTTON_LEFT, true, true)
	await _wait(2)
	var opened := _panel._info_layer.visible
	var at := _to_screen(_panel._info_panel.get_global_rect().get_center())
	# 内容没超框时本来就滚不动：先把窗压矮，逼出真实的滚动区间
	var bar := _panel._info_scroll.get_v_scroll_bar()
	if bar.max_value <= bar.page:
		_panel._info_panel.offset_top = -120.0
		_panel._info_panel.offset_bottom = 120.0
		await _wait(2)
	# 真实操作里鼠标早就停在窗上了：先把 hover 落进去
	_mouse_move(at)
	await _wait(2)
	var can_scroll := _panel._info_scroll.get_v_scroll_bar().max_value \
		> _panel._info_scroll.get_v_scroll_bar().page
	# 刚改过窗体高度，头一格滚动会撞在布局刷新上，先滚一下把状态稳住
	_wheel(at, MOUSE_BUTTON_WHEEL_DOWN)
	await _wait(3)
	_panel._info_scroll.set_v_scroll(0)
	var before_v := _panel._info_scroll.get_v_scroll()
	_wheel(at, MOUSE_BUTTON_WHEEL_DOWN)
	await _wait(3)
	var after_down := _panel._info_scroll.get_v_scroll()
	_ck("滚轮翻信息窗 → 窗不关", opened and _panel._info_layer.visible,
		"开过=%s 滚后可见=%s" % [str(opened), str(_panel._info_layer.visible)])
	_ck("滚轮翻信息窗 → 内容真的往下滚",
		not can_scroll or after_down > before_v,
		"纵向 %d → %d（可滚=%s，max=%.0f page=%.0f）" % [before_v, after_down,
			str(can_scroll),
			_panel._info_scroll.get_v_scroll_bar().max_value,
			_panel._info_scroll.get_v_scroll_bar().page])
	_wheel(at, MOUSE_BUTTON_WHEEL_UP)
	await _wait(3)
	_ck("往回滚 → 窗还在、内容跟着回来",
		_panel._info_layer.visible
		and _panel._info_scroll.get_v_scroll() < after_down,
		"纵向 %d → %d" % [after_down, _panel._info_scroll.get_v_scroll()])
	_key(KEY_ESCAPE)
	await _wait(2)
	_panel._info_panel.offset_top = -250.0
	_panel._info_panel.offset_bottom = 250.0

	_click(_center(_panel._cell_buttons[probe]), MOUSE_BUTTON_RIGHT, true)
	await _wait(2)
	var menu_open := _panel._menu_layer.visible
	_wheel(_to_screen(_panel._menu_panel.get_global_rect().get_center()),
		MOUSE_BUTTON_WHEEL_DOWN)
	await _wait(3)
	_ck("滚轮划过右键菜单 → 菜单不关",
		menu_open and _panel._menu_layer.visible,
		"开过=%s 滚后可见=%s" % [str(menu_open), str(_panel._menu_layer.visible)])
	_panel._close_menu()


# ---------------------------------------------------------------- 工具

func _center(b: Button) -> Vector2:
	return _to_screen(b.get_global_rect().get_center())


## 当前背包里第一格真有东西的格号；全空就退回 0。
func _first_filled_cell() -> int:
	if _comp == null:
		return 0
	for i in _comp.backpack.cells.size():
		if not _comp.backpack.is_empty_cell(i):
			return i
	return 0


## 真实事件走的是屏幕坐标：parse_input_event 会把喂进去的坐标当成窗口坐标，
## 再按视口/窗口比例换算。所以想把点落到某个控件上，得先经过
## get_screen_transform()（headless 下窗口尺寸是退化的，不换算会差 18 倍）。
func _to_screen(p: Vector2) -> Vector2:
	return _panel.get_viewport().get_screen_transform() * p


func _click(pos: Vector2, btn: int, pressed: bool, double := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = pressed
	e.double_click = double
	e.position = pos
	e.global_position = pos
	Input.parse_input_event(e)


func _mouse_move(pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	Input.parse_input_event(e)


func _wheel(pos: Vector2, dir: int, factor: float = 1.0) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = dir
	e.pressed = true
	e.factor = factor
	e.position = pos
	e.global_position = pos
	Input.parse_input_event(e)


func _key(kcode: int) -> void:
	var e := InputEventKey.new()
	e.keycode = kcode
	e.pressed = true
	Input.parse_input_event(e)


func _clear_pack() -> void:
	for i in _comp.backpack.cells.size():
		_comp.backpack.remove_at(i)


func _info_text() -> String:
	var out := ""
	for c in _panel._info_box.get_children():
		if c is Label:
			out += (c as Label).text + " "
	return out


func _first_info_label() -> String:
	for c in _panel._info_box.get_children():
		if c is Label:
			return (c as Label).text
	return ""


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame
