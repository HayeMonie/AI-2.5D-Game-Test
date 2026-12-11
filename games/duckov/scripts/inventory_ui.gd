extends Control
class_name InventoryPanel
const MedicalInputLock := preload("res://games/duckov/scripts/medical/player_medical_lock.gd")
const AmmoPresentationX := preload("res://games/duckov/scripts/ammo_presentation.gd")
const GridRenderer := preload("res://games/duckov/scripts/ui/inventory_grid_renderer.gd")
const InventorySkin := preload("res://games/duckov/scripts/ui/inventory_skin.gd")
const ItemTip := preload("res://games/duckov/scripts/ui/tooltip.gd")
const HudArt := preload("res://games/duckov/scripts/ui/raid_hud_art.gd")
const HudPaint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const HudLayout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const CharacterPreview := preload("res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn")
## 2026-11-17：核心是普通背包物品，但丢弃必须走权威链（C4），不能像普通
## 战利品那样客户端本地删格 + 本地 spawn。沿用 T 键那条已验证的意图 RPC。
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")
const RustCoreX := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
## 物品栏 / 搜刮 —— 塔科夫那一套：搜刮和开背包是**同一个界面**，三列固定。
##
##   左 ＝ 背包状态（负重 / 容量 / 总价值 / 金币 + 装备槽）
##   中 ＝ 玩家背包
##   右 ＝ 容器（从背包里打开的箱子）或搜刮目标（尸体 / 残骸 / 箱子）
##
## 按 E 摸尸体、右键开容器，换的都是右列，不再另起一层浮层。
## 物品的操作走两处：右键菜单（物品信息 / 使用 / 锁定 / ……）和双击（物品信息弹窗）。
## 面板里没有硬编码物品，全部来自 ItemRegistry / InventoryComponent。
##
## 体征（生命 / 耐力 / 水分 / 能量 / 护甲）不再在这里显示：面板一开，
## 左下那条常驻体征条就成了"第二份"，负重甚至会同时出现三处。按 §7 的规矩，
## 体征主显示只有一处，异常时才用标题右边的角标提示。

## 面板开着的时候不让开火（和改枪台一个规矩）。
static var is_open := false
## UI 性能读数（U-18）：整面板重建次数，截图工具会读
static var refresh_count := 0
## 场上唯一的面板实例：player 按 E 摸到东西时靠它把搜索视图拉起来。
static var current: InventoryPanel = null

## 键位提示不再自己写死一行：注册进 HintBroker，由 &"inventory" 上下文出文本。
## 长帮助走 TUTORIAL 档，默认收起（H 键展开），免得右列那四行把版面压满。

# ---------------------------------------------------------------- 右键菜单项
const M_INFO := 1
const M_USE := 2
const M_UNEQUIP := 3
const M_OPEN := 4
const M_TAKE := 5
const M_TAKE_ALL := 6
const M_STORE := 7
const M_RETRIEVE := 8
const M_SPLIT := 9
const M_DISCARD := 10
const M_LOCK := 11
const M_MARK := 12
const M_REPAIR := 13
const M_DECOMPOSE := 14
## EFT 式右键改装；GunsmithPanel 自己消费背包里的兼容配件。
const M_MODIFY := 400
## 装到某个槽位：M_EQUIP + 槽位号
const M_EQUIP := 100
## 装到某把枪上：M_ATTACH + 槽位号
const M_ATTACH := 200
## 放进快捷栏：M_QUICK + 序号
const M_QUICK := 300

## 鼠标落在哪一列：中列背包 / 右列容器或搜刮目标 / 左列装备槽
const SIDE_PACK := "pack"
const SIDE_RIGHT := "right"
const SIDE_SLOT := "slot"
const SIDE_RIG := "rig"
const SEARCH_DRAG_THRESHOLD := 5.0

var _comp: InventoryComponent = null
var _title: Label = null
## 标题右边的异常角标：体征只在出事时露一头（§7.3）。
var _alert: Label = null
## 角标点了之后展开的那一行明细。默认收起，只有玩家想看时才占版面。
var _alert_detail: Label = null
var _sort_btn: Button = null
var _store_btn: Button = null
var _back_btn: Button = null
var _notice: Label = null
var _hover_lab: Label = null
var _notice_band: Control = null
var _hover_band: Control = null

# 左列：角色信息
var _stat_box: VBoxContainer = null
var _slot_box: Panel = null
var _mid_panel: Panel = null
var _right_panel: Panel = null
var _total_value: Label = null
var _money: Label = null
var _inventory_scroll: ScrollContainer = null
var _controls_hint: Control = null
var _hint_close_key := ""
var _hint_search_active := false
var _hint_search_transfer := false
var _quick_hint: Label = null
var _font_roles: Array[Label] = []
var _last_panel_size := Vector2.ZERO
var _rig_fold := false
var _pack_fold := false

# 中列：玩家背包
var _pack_title: Button = null
var _grid: GridContainer = null

# 右列：容器 / 搜刮目标
var _right_title: Label = null
var _right_sub: Label = null
var _search_bar: ProgressBar = null
var _right_grid: GridContainer = null
## 弹挂内容网格（装备区下方那块）
var _rig_title: Button = null
var _rig_grid: GridContainer = null
var _rig_buttons: Array[Button] = []
## 快捷栏 4 格（独立容器，不再占背包格）
var _quick_buttons: Array[Button] = []
## 右栏的滚动容器（留白时也要一起藏，否则会留一块空面板）
var _right_scroll: ScrollContainer = null
## 拟人模型的预览视口
var _model_vp: SubViewport = null
var _model_root: Node3D = null
var _model_cam: Camera3D = null
var _model_fitted := false
var _right_hint: Label = null
var _search_take_all: Button = null

var _cell_buttons: Array[Button] = []
var _right_buttons: Array[Button] = []
var _slot_buttons: Dictionary = {}
var _sel_cell := -1
var _sel_right := -1
var _sel_slot := -1
var _selection_side := SIDE_PACK
## 鼠标悬停在哪个格子 / 装备槽上：L / N / 4~7 都作用在它身上，
## 没悬停就退回选中的那一格（原作也是"悬停优先"）。
var _hover_cell := -1
var _hover_slot := -1
var _sort_mode: int = ItemDefs.SortMode.CATEGORY
var _container_stack: ItemStack = null

var _drag_side := ""
var _drag_index := -1
var _drag_stack: ItemStack = null
var _drag_stamp: Array = []
var _drag_grab := Vector2.ZERO
var _drag_size := Vector2i.ONE
var _drag_turned := false
var _drag_press := Vector2.ZERO
var _drag_moved := false
var _mouse := Vector2.ZERO

# ---------------------------------------------------------------- 搜索
## 正在摸的目标（尸体 / 残骸 / 箱子）。非 null = 右列是搜刮目标。
var _search: SearchState = null
## 格子只在"内容变了"时重建，免得每帧刷一堆按钮
var _search_sig := ""
## 进搜索之前背包面板是不是开着：收手后决定是"回到背包"还是"整个收起"
var _pack_open_before_search := false
## 背包本体的两层（build_ui 里那块全屏底色 + 主 VBox）
var _pack_root: Control = null
## BUG.32｜后绘制的共享格子层；菜单 / 信息层随后添加，仍盖在它上面。
var _grid_renderer: InventoryGridRenderer = null
## BUG.39｜装备卡的后绘图标交由共享层；tooltip 每槽只接一次，
## 否则权威背包每次刷新都会往同一个 Button 上叠一串回调。
var _gear_icons_bound := false

# ---------------------------------------------------------------- 右键菜单 / 物品信息
var _menu_layer: Control = null
var _menu_panel: PanelContainer = null
var _menu_scroll: ScrollContainer = null
var _menu_origin := Vector2.ZERO
var _menu_box: VBoxContainer = null
var _menu_side := ""
var _menu_fixture: StoreFixture
var _menu_search: SearchState
var _menu_search_cell := -1
var _menu_token := 0
var _menu_key := -1
var _menu_index := -1
var _menu_slot := -1
var _menu_stack: ItemStack = null
## BUG-243：右键「装到某把枪」菜单项 -> 目标枪实例定位。按实际可见的枪生成，
## 不再按槽位常量循环：cell 是 weapon_cell 编码（>=0 背包格，<=-2 装备槽），
## slot 是装备槽或 -1，build_id 用于区分同型号多把枪。
var _menu_attach_targets: Array[Dictionary] = []
## BUG-242：装配事务期间标记「只做局部刷新」，供 _on_comp_changed() 分发；
## 权威 pack 快照回来前不整本重建格子，避免源格配件「闪回」的观感。
## active 覆盖整个同步事务窗口：backpack.remove_at() 会经 Inventory.changed
## 转发一次 component.changed，函数末尾还会再 emit 一次，两次都必须局部刷新。
var _attach_refresh_from := -1
var _attach_refresh_cell := -1
var _attach_refresh_active := false
var _info_layer: Control = null
var _info_panel: PanelContainer = null
var _info_box: VBoxContainer = null
var _info_scroll: ScrollContainer = null
## 信息窗 / 菜单是"这一帧刚开"的，同一个鼠标事件随后还会走到 GUI 层，
## 不做这个保护就会被自己立刻关掉（双击开信息窗就是这么没的）。
var _info_open_frame := -1
var _menu_open_frame := -1


func setup(component: InventoryComponent) -> void:
	_comp = component
	current = self
	add_to_group(MedicalInputLock.PANEL_GROUP)
	_register_hints()
	build_ui()
	visible = false
	if _comp != null:
		_comp.changed.connect(_on_comp_changed)
		_comp.notice.connect(func(text: String) -> void:
			if _notice != null:
				_notice.text = text)


## BUG.39｜联机重连会换一个新的本地替身 / InventoryComponent；
## 面板不重建，只把数据源换过去并立即刷新，Tab 读到的仍是权威背包。
func retarget(component: InventoryComponent) -> void:
	if component == _comp:
		return
	_cancel_drag()
	if _comp != null and is_instance_valid(_comp) and _comp.changed.is_connected(_on_comp_changed):
		_comp.changed.disconnect(_on_comp_changed)
	_comp = component
	current = self
	if _comp != null:
		if not _comp.changed.is_connected(_on_comp_changed):
			_comp.changed.connect(_on_comp_changed)
		_comp.notice.connect(func(text: String) -> void:
			if _notice != null:
				_notice.text = text)
	if visible:
		_refresh()


## 背包这一组键位（S4 的 inventory 上下文）。长帮助单独走 TUTORIAL 档。
func _register_hints() -> void:
	HintBroker.register(&"inventory", HintBroker.Prio.CONTEXT, &"inventory", [
		"左键拖动 搬运", "右键 菜单", "双击 详情", "%s 关闭" % _close_key_name()])
	HintBroker.register(&"store_search", HintBroker.Prio.CONTEXT, &"store_search", [
		"左键点右侧物品 取走", "右键 菜单", "%s / Esc 关闭" % _close_key_name()])
	HintBroker.register(&"inventory", HintBroker.Prio.TUTORIAL, &"inventory", [
		"悬停格子按 4~7 放进快捷栏（枪不行）", "L 锁格", "N 标记想要的",
		"Esc 逐层退出（菜单 → 搜刮 → 容器 → 关面板）",
		"右边放容器和战利品：右键背包里的箱子选「打开容器」，"
			+ "或者走到尸体 / 箱子边上按 E 开搜，两边可以直接拖着搬东西"])


## 关闭键的显示名：跟随设置里的改键，不再写死 "Tab"。
## 设置把 `inventory` 改到别的键以后，这里自动变成新键名。
static func _close_key_name() -> String:
	if not InputMap.has_action(&"inventory"):
		return "Tab"
	for ev in InputMap.action_get_events(&"inventory"):
		var k := ev as InputEventKey
		if k != null:
			var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
			if code != 0:
				return OS.get_keycode_string(code)
	return "Tab"


func _exit_tree() -> void:
	if current == self:
		current = null
		is_open = false
		InventorySkin.release()


# ---------------------------------------------------------------- 搭界面

func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	DuckovSkin.apply(self)
	# 前层若已有抓屏，这里重新抓一份实际游戏画面。
	var capture := BackBufferCopy.new()
	capture.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	add_child(capture)
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.03, 0.04, 0.03, 0.70)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := preload("res://games/duckov/scripts/ui/panel_frost.gdshader")
	if shader != null:
		var frost := ShaderMaterial.new()
		frost.shader = shader
		frost.set_shader_parameter(&"shade_strength", 0.63)
		frost.set_shader_parameter(&"blur_level", 3.45)
		backdrop.material = frost
	InventorySkin.place(self, backdrop, Rect2(0, 0, 1, 1))

	_pack_root = Control.new()
	_pack_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	InventorySkin.place(self, _pack_root, Rect2(0, 0, 1, 1))
	_build_equipment_column()
	_build_inventory_column()
	_build_search_column()
	_grid_renderer = GridRenderer.attach(self)
	_grid_renderer.apply_panel_skin(InventorySkin.art("slot_empty"), InventorySkin.quality_textures(),
		InventorySkin.GREEN, true, GridRenderer.CONTIGUOUS_GRID_LINE, 0.10)
	_build_menu_layer()
	_build_info_layer()
	resized.connect(_resize_layout.call_deferred)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_cancel_drag())
	_resize_layout.call_deferred()


func _build_equipment_column() -> void:
	_slot_box = InventorySkin.panel()
	InventorySkin.place(_pack_root, _slot_box, Rect2(0.018, 0.035, 0.349, 0.856))
	_title = _title_strip(_slot_box, Rect2(0.029, 0.026, 0.942, 0.044), "物品栏")
	InventorySkin.place(_slot_box, _build_model_view(), Rect2(0.246, 0.127, 0.509, 0.546))
	var left_slots := [ItemDefs.EquipSlot.FACEMASK, ItemDefs.EquipSlot.EYES,
		ItemDefs.EquipSlot.HEADSET, ItemDefs.EquipSlot.WARBELT]
	var right_slots := [ItemDefs.EquipSlot.HELMET, ItemDefs.EquipSlot.ARMOR,
		ItemDefs.EquipSlot.BACKPACK, ItemDefs.EquipSlot.MELEE]
	for row in 4:
		var y := 0.085 + 0.171 * row
		InventorySkin.place(_slot_box, _gear_card(left_slots[row]), Rect2(0.029, y, 0.203, 0.150))
		InventorySkin.place(_slot_box, _gear_card(right_slots[row]), Rect2(0.768, y, 0.203, 0.150))
	InventorySkin.place(_slot_box, _gear_card(ItemDefs.EquipSlot.RIG), Rect2(0.357, 0.656, 0.286, 0.092))
	InventorySkin.place(_slot_box, _gear_card(ItemDefs.EquipSlot.PRIMARY), Rect2(0.029, 0.769, 0.339, 0.145))
	InventorySkin.place(_slot_box, _gear_card(ItemDefs.EquipSlot.SECONDARY), Rect2(0.394, 0.769, 0.339, 0.145))
	InventorySkin.place(_slot_box, _gear_card(ItemDefs.EquipSlot.PISTOL), Rect2(0.768, 0.769, 0.203, 0.145))

	var hover_rect := Rect2(0.029, 0.931, 0.942, 0.024)
	var notice_rect := Rect2(0.029, 0.960, 0.942, 0.024)
	_hover_band = InventorySkin.tile(_slot_box, "notice", hover_rect, true)
	_notice_band = InventorySkin.tile(_slot_box, "notice", notice_rect, true)
	_hover_band.hide()
	_notice_band.hide()
	_hover_lab = _styled_label("", 15)
	InventorySkin.place(_slot_box, _hover_lab, hover_rect, Vector4(9, 0, -8, 0))
	_notice = _styled_label("", 15, InventorySkin.GREEN)
	InventorySkin.place(_slot_box, _notice, notice_rect, Vector4(9, 0, -8, 0))

	_stat_box = VBoxContainer.new()
	_stat_box.add_theme_constant_override("separation", 4)
	_stat_box.alignment = BoxContainer.ALIGNMENT_CENTER
	InventorySkin.place(_pack_root, _stat_box, Rect2(0.023, 0.913, 0.224, 0.054))
	_alert = _styled_label("", 15, Color(1.0, 0.57, 0.4))
	_alert.visible = false
	_alert.mouse_filter = Control.MOUSE_FILTER_STOP
	_alert.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_alert_detail.visible = not _alert_detail.visible
			get_viewport().set_input_as_handled())
	InventorySkin.place(_pack_root, _alert, Rect2(0.257, 0.917, 0.11, 0.027))
	_alert_detail = _styled_label("", 14, Color(1.0, 0.72, 0.60))
	_alert_detail.visible = false
	InventorySkin.place(_pack_root, _alert_detail, Rect2(0.257, 0.946, 0.109, 0.034))


func _build_inventory_column() -> void:
	_mid_panel = InventorySkin.panel()
	InventorySkin.place(_pack_root, _mid_panel, Rect2(0.378, 0.035, 0.359, 0.715))
	_total_value = _value_box(Rect2(0.025, 0.031, 0.46, 0.054), "总价值")
	_money = _value_box(Rect2(0.505, 0.031, 0.461, 0.054), "金币")
	_inventory_scroll = _new_scroll()
	InventorySkin.place(_mid_panel, _inventory_scroll, Rect2(0.025, 0.102, 0.966, 0.879))
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	_inventory_scroll.add_child(list)

	_rig_title = _section_button("弹挂")
	list.add_child(_rig_title)
	_rig_grid = _new_grid()
	list.add_child(_rig_grid)
	_rig_title.pressed.connect(func() -> void:
		_rig_fold = not _rig_fold
		_rig_grid.visible = not _rig_fold and not _rig_buttons.is_empty()
		_section_arrow(_rig_title, _rig_fold))
	_pack_title = _section_button("背包")
	list.add_child(_pack_title)
	_grid = _new_grid()
	list.add_child(_grid)
	_pack_title.pressed.connect(func() -> void:
		_pack_fold = not _pack_fold
		_grid.visible = not _pack_fold
		_section_arrow(_pack_title, _pack_fold))
	InventorySkin.place(_pack_root, _build_quick_bar(), Rect2(0.378, 0.761, 0.359, 0.161))


func _build_search_column() -> void:
	_right_panel = InventorySkin.panel()
	InventorySkin.place(_pack_root, _right_panel, Rect2(0.747, 0.035, 0.236, 0.475))
	_right_title = _title_strip(_right_panel, Rect2(0.044, 0.051, 0.912, 0.077), "容器 / 搜刮")
	_right_sub = _styled_label("", 14, InventorySkin.MUTED)
	InventorySkin.place(_right_panel, _right_sub, Rect2(0.053, 0.129, 0.891, 0.057))
	_search_bar = ProgressBar.new()
	_search_bar.min_value = 0.0
	_search_bar.max_value = 1.0
	_search_bar.show_percentage = false
	_style_progress(_search_bar, InventorySkin.GREEN)
	InventorySkin.place(_right_panel, _search_bar, Rect2(0.053, 0.189, 0.891, 0.008))
	_right_scroll = _new_scroll()
	InventorySkin.place(_right_panel, _right_scroll, Rect2(0.075, 0.217, 0.896, 0.607))
	_right_grid = _new_grid()
	_right_scroll.add_child(_right_grid)
	_search_take_all = _panel_button("全部拿走", func() -> void:
		if _search != null:
			_take_all_search()
		else:
			_unload_container())
	InventorySkin.place(_right_panel, _search_take_all, Rect2(0.26, 0.866, 0.48, 0.080))

	_sort_btn = _panel_button("一键整理", func() -> void:
		_sort_mode = (_sort_mode + 1) % ItemDefs.SORT_NAMES.size()
		if _comp != null:
			_comp.sort(_sort_mode))
	InventorySkin.place(_pack_root, _sort_btn, Rect2(0.747, 0.798, 0.104, 0.040))
	_store_btn = _panel_button("全部存入", _store_all)
	InventorySkin.place(_pack_root, _store_btn, Rect2(0.747, 0.844, 0.104, 0.040))
	_back_btn = _panel_button("← 返回背包", func() -> void:
		_container_stack = null
		_refresh())
	_back_btn.visible = false
	InventorySkin.place(_pack_root, _back_btn, Rect2(0.747, 0.890, 0.104, 0.040))

	_right_hint = _styled_label("", 14, InventorySkin.MUTED)
	_right_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	InventorySkin.place(_pack_root, _right_hint, Rect2(0.752, 0.54, 0.229, 0.238))
	_controls_hint = Control.new()
	_controls_hint.name = "UiHintBand"
	_controls_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	InventorySkin.place(_pack_root, _controls_hint, Rect2(0.855, 0.758, 0.128, 0.157))
	_controls_hint.draw.connect(_draw_control_hints)
	_controls_hint.resized.connect(_controls_hint.queue_redraw)


func _draw_control_hints() -> void:
	var move_hint := "背包与容器间拖动" if _hint_search_transfer else "拖动背包物品"
	var captions := [move_hint, "点击取走战利品", "菜单", "关闭"] if _hint_search_active \
		else ["按住拖动", "双击详情", "菜单", "关闭"]
	var keys := ["左键", "左键", "右键", _hint_close_key]
	var scale_ui := HudLayout.scale_for(size)
	var px := HudPaint.font_px(scale_ui, 15.0)
	var row_h := minf(_controls_hint.size.y / captions.size(), maxf(34.0 * scale_ui, 25.0))
	var unit := roundf(minf(row_h - 4.0, maxf(26.0 * scale_ui, 19.0)))
	if unit <= 0.0:
		return
	var y := (_controls_hint.size.y - row_h * captions.size()) * 0.5
	var label_gap := maxf(9.0 * scale_ui, 6.0)
	for i in captions.size():
		var key_box := HudPaint.hint_keycap(_controls_hint,
			Vector2(_controls_hint.size.x, y + row_h * 0.5), keys[i], unit, px - 1)
		HudPaint.label(_controls_hint, Rect2(0.0, y, key_box.position.x - label_gap, row_h),
			captions[i], px, HORIZONTAL_ALIGNMENT_RIGHT)
		y += row_h


func _value_box(rect: Rect2, text: String) -> Label:
	var box := InventorySkin.tile(_mid_panel, "value_box", rect, true)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 3)
	InventorySkin.place(box, line, Rect2(0, 0, 1, 1), Vector4(12, 0, -6, 0))
	if text == "金币":
		var icon := TextureRect.new()
		icon.texture = InventorySkin.art("coin")
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = Vector2(14, 14)
		line.add_child(icon)
	var prefix := _styled_label(text + "：", 19)
	prefix.clip_text = false
	prefix.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	line.add_child(prefix)
	var value := _styled_label("0", 23, InventorySkin.GREEN)
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(value)
	return value


func _title_strip(parent: Control, rect: Rect2, text: String) -> Label:
	var strip := InventorySkin.tile(parent, "title", rect, true)
	var label := _styled_label(text, 24, InventorySkin.GREEN)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	InventorySkin.place(strip, label, Rect2(0, 0, 1, 1), Vector4(8, 0, -8, 0))
	return label


func _section_button(text: String) -> Button:
	var b := _button(text)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	var style := InventorySkin.style("section", Vector4(9, 4, 22, 4))
	style.set_content_margin(SIDE_LEFT, 12.0)
	style.set_content_margin(Side.SIDE_RIGHT, 28.0)
	b.add_theme_stylebox_override("normal", style)
	b.add_theme_stylebox_override("hover", style)
	b.add_theme_stylebox_override("pressed", style)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var arrow := TextureRect.new()
	arrow.name = "SectionArrow"
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.texture = InventorySkin.art("arrow_up")
	arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	InventorySkin.place(b, arrow, Rect2(1, 0, 0, 1), Vector4(-24, 3, -6, -3))
	return b


func _section_arrow(b: Button, folded: bool) -> void:
	var arrow := b.get_node_or_null("SectionArrow") as TextureRect
	if arrow != null:
		arrow.texture = InventorySkin.art("arrow_down" if folded else "arrow_up")


func _new_scroll() -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var slider := StyleBoxFlat.new()
	slider.bg_color = Color(0.72, 0.76, 0.73, 0.76)
	slider.set_corner_radius_all(2)
	slider.set_content_margin(SIDE_LEFT, 2.0)
	slider.set_content_margin(Side.SIDE_RIGHT, 2.0)
	var scrollbar := scroll.get_v_scroll_bar()
	for key in ["grabber", "grabber_highlight", "grabber_pressed"]:
		scrollbar.add_theme_stylebox_override(key, slider)
	scrollbar.add_theme_stylebox_override("scroll", StyleBoxEmpty.new())
	return scroll


func _panel_button(text: String, cb: Callable) -> Button:
	var b := _button(text, cb)
	b.clip_text = true
	b.add_theme_constant_override("outline_size", 0)
	InventorySkin.action(b)
	return b


func _styled_label(value: String, px: int, tint := InventorySkin.PAPER) -> Label:
	var l := InventorySkin.label(value, px, tint)
	l.set_meta(&"layout_font", px)
	_font_roles.append(l)
	return l


func _resize_layout() -> void:
	if _pack_root == null or size.x < 200.0 or size.y < 140.0:
		return
	_last_panel_size = size
	_model_fitted = false
	var ratio := minf(size.x / 1920.0, size.y / 1080.0)
	for label in _font_roles:
		if is_instance_valid(label):
			var px := int(label.get_meta(&"layout_font", 15))
			label.add_theme_font_size_override("font_size", maxi(roundi(px * ratio), 11 if px < 19 else 13))
	for b in [_sort_btn, _store_btn, _back_btn, _search_take_all]:
		b.add_theme_font_size_override("font_size", maxi(roundi(22.0 * ratio), 12))
	for b in [_pack_title, _rig_title]:
		b.add_theme_font_size_override("font_size", maxi(roundi(16.0 * ratio), 11))
		b.custom_minimum_size.y = maxf(roundf(29.0 * ratio), 19.0)
	for b in _quick_buttons:
		b.custom_minimum_size.y = maxf(roundf(100.0 * ratio), 44.0)
	if visible and _comp != null:
		_refresh()


func _new_grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = ItemDefs.GRID_COLUMNS
	GridRenderer.configure_grid(g, 0)
	return g


## 真实列数决定可摆放的位置；切图中的示例列数不会改动物品占格。
func _cell_px(grid: GridContainer = null) -> float:
	var target := _grid if grid == null else grid
	var right := target == _right_grid
	var columns := maxi(target.columns, 1) if target != null else 5
	var width := size.x * (0.236 * 0.896 if right else 0.359 * 0.966)
	var reference := (87.0 if right else 93.0) * clampf(minf(size.x / 1920.0, size.y / 1080.0), 0.40, 1.25)
	var gap := float(target.get_theme_constant("h_separation")) if target != null else GridRenderer.GRID_GAP
	if right and _search != null:
		var rows := _search.grid_rows()
		var height := size.y * 0.475 * 0.607
		var vgap := float(target.get_theme_constant("v_separation"))
		# Keep ordinary boxes fully visible. Large corpses scroll at a legible size.
		reference = minf(reference, maxf(25.0, floorf((height - 3.0 - (rows - 1) * vgap) / rows)))
	return maxf(16.0, minf(reference, floorf((width - 9.0 - (columns - 1) * gap) / columns)))


# ---------------------------------------------------------------- 拟人模型

## 只实例化 player.tscn 当前使用的角色资源，不拉起游戏逻辑或碰撞体。
func _build_model_view() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var vc := SubViewportContainer.new()
	vc.stretch = true
	vc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vc)

	_model_vp = SubViewport.new()
	_model_vp.own_world_3d = true
	_model_vp.transparent_bg = true
	_model_vp.msaa_3d = Viewport.MSAA_2X
	_model_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	vc.add_child(_model_vp)

	var world := Node3D.new()
	_model_vp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.background_color = Color(0.055, 0.065, 0.08, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.68, 0.76)
	env.ambient_light_energy = 1.05
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-34.0, 42.0, 0.0)
	key.light_energy = 2.1
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-10.0, -140.0, 0.0)
	fill.light_energy = 0.8
	fill.light_color = Color(0.68, 0.78, 1.0)
	world.add_child(fill)

	_model_root = Node3D.new()
	world.add_child(_model_root)
	var figure := CharacterPreview.instantiate()
	_model_root.add_child(figure)
	var animation := figure.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if animation != null and animation.has_animation(&"AS_Player_Female_Idle_None"):
		animation.autoplay = &"AS_Player_Female_Idle_None"

	var cam := Camera3D.new()
	cam.fov = 34.0
	world.add_child(cam)
	_model_cam = cam
	# 构建期节点还没进树，等布局完成再读取实际模型包围盒。
	return panel


## 首帧按真实包围盒摆机位：任意缩放 / 原点的 FBX 都能正好放进视口。
func _fit_model_camera() -> void:
	if _model_cam == null or _model_root == null:
		return
	_copy_player_materials()
	var box := _model_aabb(_model_root)
	var center := box.position + box.size * 0.5
	# 包围盒的宽度含绑定姿势伸开的双臂；立姿以身高决定镜头大小。
	var dist := maxf(box.size.y * 0.5, 0.3) / tan(deg_to_rad(_model_cam.fov * 0.5)) * 1.33
	_model_cam.near = maxf(dist * 0.02, 0.001)
	_model_cam.far = dist * 4.0
	_model_cam.position = center + Vector3(0.16, 0.05, 1.0).normalized() * dist
	_model_cam.look_at(center, Vector3.UP)


func _copy_player_materials() -> void:
	var actor := _comp.get_parent() if _comp != null else null
	if actor == null:
		return
	var tree_model := actor.get_node_or_null("ModelPivot/Duck")
	if tree_model == null:
		return
	for preview_node in _model_root.find_children("*", "MeshInstance3D", true, false):
		var preview := preview_node as MeshInstance3D
		var source := tree_model.find_child(preview.name, true, false) as MeshInstance3D
		if source == null or preview.mesh == null or source.mesh == null or source.mesh != preview.mesh:
			continue
		for surface in preview.mesh.get_surface_count():
			var mat := source.get_surface_override_material(surface)
			if mat != null:
				preview.set_surface_override_material(surface, mat)


func _model_aabb(root: Node) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var mi := n as MeshInstance3D
		# 跳过 FakeAO 那种铺在地上的假阴影片：它比角色大十几倍，
		# 算进去会把镜头拉到很远，角色缩成一个小点。
		var skip := String(n.name).contains("FakeAO") \
			or String(n.name).to_lower().contains("shadow")
		if mi != null and mi.mesh != null and not skip:
			var b: AABB = mi.global_transform * mi.get_aabb()
			out = b if first else out.merge(b)
			first = false
		for c in n.get_children():
			stack.append(c)
	return out if not first else AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.8, 1.0))


# ---------------------------------------------------------------- 装备卡 / 快捷栏

## Button 保留拖放和菜单；名称与状态分别锚定，把中间让给图标。
func _gear_card(slot: int) -> Button:
	var b := Button.new()
	b.clip_text = true
	b.clip_contents = true
	b.focus_mode = Control.FOCUS_NONE
	var tint := TextureRect.new()
	tint.name = "Quality"
	tint.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tint.self_modulate = Color(1, 1, 1, 0.85)
	InventorySkin.place(b, tint, Rect2(0, 0, 1, 1), Vector4(2, 2, -2, -2))
	var name_label := _styled_label(ItemDefs.slot_name(slot), 15)
	name_label.name = "SlotName"
	InventorySkin.place(b, name_label, Rect2(0, 0.012, 1.0, 0.165), Vector4(5, 0, -5, 0))
	var value := _styled_label("", 15)
	value.name = "ItemName"
	InventorySkin.place(b, value, Rect2(0, 0.177, 1.0, 0.165), Vector4(5, 0, -5, 0))
	var empty := _styled_label("—", 24, InventorySkin.MUTED)
	empty.name = "Empty"
	empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	InventorySkin.place(b, empty, Rect2(0, 0.40, 1, 0.22))
	var status := _styled_label("", 15, InventorySkin.MUTED)
	status.name = "ItemStatus"
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status.grow_vertical = Control.GROW_DIRECTION_BEGIN
	InventorySkin.place(b, status, Rect2(0, 1, 1, 0), Vector4(8, -7, -8, -7))
	var action_names := {ItemDefs.EquipSlot.PRIMARY: &"weapon_1",
		ItemDefs.EquipSlot.SECONDARY: &"weapon_2", ItemDefs.EquipSlot.MELEE: &"weapon_3"}
	if action_names.has(slot):
		var key := _styled_label("[%s]" % HudPaint.key_text(action_names[slot]), 13, InventorySkin.MUTED)
		key.name = "SlotKey"
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		InventorySkin.place(b, key, Rect2(0.65, 0.012, 0.35, 0.165), Vector4(0, 0, -5, 0))
	_slot_buttons[slot] = b
	return b


func _build_quick_bar() -> Control:
	var wrap := Control.new()
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var strip := InventorySkin.tile(wrap, "quick_header", Rect2(0, 0, 1, 0.245), true)
	var title := _styled_label("快捷栏", 24, InventorySkin.GREEN)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	InventorySkin.place(strip, title, Rect2(0, 0, 1, 1))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	InventorySkin.place(wrap, row, Rect2(0, 0.266, 1, 0.60))
	_quick_buttons.clear()
	for i in ItemDefs.QUICK_SLOTS:
		var b := Button.new()
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.clip_contents = true
		b.focus_mode = Control.FOCUS_NONE
		row.add_child(b)
		b.mouse_entered.connect(_show_quick_tip.bind(i, b))
		b.mouse_exited.connect(_hide_tip)
		var index := _styled_label(str(i + 1), 14)
		index.name = "QuickIndex"
		index.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		InventorySkin.place(b, index, Rect2(0, 0.032, 1.0, 0.174), Vector4(5, 1, -7, 0))
		var contents := VBoxContainer.new()
		contents.name = "Contents"
		contents.mouse_filter = Control.MOUSE_FILTER_IGNORE
		contents.add_theme_constant_override("separation", 2)
		InventorySkin.place(b, contents, Rect2(0, 0, 1, 1), Vector4(7, 7, -7, -7))
		var icon := TextureRect.new()
		icon.name = "QuickIcon"
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.size_flags_vertical = Control.SIZE_EXPAND_FILL
		contents.add_child(icon)
		var label := _styled_label("", 14)
		label.name = "QuickName"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		contents.add_child(label)
		_quick_buttons.append(b)
	_quick_hint = _styled_label("", 15, InventorySkin.MUTED)
	_quick_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	InventorySkin.place(wrap, _quick_hint, Rect2(0, 0.891, 1, 0.109))
	return wrap


func _hide_button_text(b: Button) -> void:
	for ink in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color",
			"font_disabled_color", "font_outline_color"]:
		b.add_theme_color_override(ink, Color.TRANSPARENT)


func _head_label(text: String) -> Label:
	var l := _label(text, 19)
	l.modulate = InventorySkin.GREEN
	return l


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


## `cb` 允许为 null：格子 / 装备槽这类按钮靠 _input 里的拖拽逻辑处理，
## 不需要 pressed 回调。类型写成 Variant 才能接 null（GDScript 不允许把
## null 传给 Callable 形参）。
func _button(text: String, cb: Variant = null) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 16)
	if cb is Callable and (cb as Callable).is_valid():
		b.pressed.connect(cb as Callable)
	return b


## 右键菜单：做成本面板里的一层，不开系统级 Popup —— 这样它在离屏截图里
## 也画得出来，headless 里也能直接点。
func _build_menu_layer() -> void:
	_menu_layer = Control.new()
	_menu_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_layer.visible = false
	add_child(_menu_layer)
	_menu_panel = PanelContainer.new()
	_menu_layer.add_child(_menu_panel)
	var menu_style := StyleBoxFlat.new()
	menu_style.bg_color = Color("#252525")
	menu_style.border_color = Color("#797979")
	menu_style.set_border_width_all(1)
	menu_style.set_content_margin_all(6)
	menu_style.shadow_size = 3
	menu_style.shadow_offset = Vector2(2, 2)
	_menu_panel.add_theme_stylebox_override("panel", menu_style)
	_menu_scroll = _new_scroll()
	_menu_scroll.follow_focus = true
	_menu_panel.add_child(_menu_scroll)
	_menu_box = VBoxContainer.new()
	_menu_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_box.add_theme_constant_override("separation", 3)
	_menu_scroll.add_child(_menu_box)
	_menu_layer.resized.connect(_fit_menu)
	# 点菜单外面就收起来（菜单里的按钮自己吃掉点击，不会漏到这里）
	_menu_layer.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and _is_click(event as InputEventMouseButton) \
				and Engine.get_process_frames() != _menu_open_frame:
			_close_menu())


## 物品信息弹窗：同样是一层 Control，居中，Esc / 点外面关。
func _build_info_layer() -> void:
	_info_layer = Control.new()
	_info_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_info_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	_info_layer.visible = false
	add_child(_info_layer)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info_layer.add_child(dim)
	_info_panel = PanelContainer.new()
	_info_panel.set_anchors_preset(Control.PRESET_CENTER)
	_info_panel.offset_left = -230.0
	_info_panel.offset_right = 230.0
	_info_panel.offset_top = -250.0
	_info_panel.offset_bottom = 250.0
	_info_layer.add_child(_info_panel)
	var details_style := InventorySkin.style("details", Vector4(7, 7, 7, 7))
	for side in [SIDE_LEFT, SIDE_TOP, Side.SIDE_RIGHT, SIDE_BOTTOM]:
		details_style.set_content_margin(side, 12.0)
	_info_panel.add_theme_stylebox_override("panel", details_style)
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 6)
	_info_panel.add_child(wrap)
	var title := _head_label("物品信息")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	wrap.add_child(scroll)
	_info_scroll = scroll
	_info_box = VBoxContainer.new()
	_info_box.add_theme_constant_override("separation", 4)
	_info_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_info_box)
	var close := _panel_button("关闭（Esc）", func() -> void:
		_close_info())
	wrap.add_child(close)
	_info_layer.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and _is_click(event as InputEventMouseButton) \
				and Engine.get_process_frames() != _info_open_frame:
			_close_info())


# ---------------------------------------------------------------- 开关

func _unhandled_input(event: InputEvent) -> void:
	if MedicalInputLock.is_locked():
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		if _info_layer != null and _info_layer.visible:
			_close_info()
		elif _menu_layer != null and _menu_layer.visible:
			_close_menu()
		elif _search != null:
			close_search()
		elif _container_stack != null:
			_container_stack = null
			_refresh()
		else:
			_toggle()
		get_viewport().set_input_as_handled()
		return
	# 走 InputMap 的 `inventory` 动作：设置里改绑之后 Tab 依然有效。
	# KEY_I 作为固定备用键保留（不少玩家习惯按 I 开包）。
	if event.is_action_pressed(&"inventory") or k.keycode == KEY_I:
		if _info_layer != null and _info_layer.visible:
			_close_info()
		elif _menu_layer != null and _menu_layer.visible:
			_close_menu()
		elif _search != null:
			close_search()
		else:
			_toggle()
		get_viewport().set_input_as_handled()
		return
	# 面板开着时 4~7 / L / N 归背包用：4~7 把悬停那格放进快捷栏
	# （原作 ItemShortcut.Set），L 锁格，N 标记。关着的时候 4~7 是"用快捷栏"，
	# 由 player 那边的 use_quick 处理。
	# 面板开着时 H 才归背包用；关着的时候放行给 HUD 的徒步长帮助
	if k.keycode == KEY_H and visible:
		# 长帮助（TUTORIAL 档）默认收起：右列那四行常年铺着会把版面压满，
		# 需要的时候按一下 H 再展开。
		HintBroker.toggle_tutorial()
		_sync_hint_band()
		get_viewport().set_input_as_handled()
		return
	if not visible or _comp == null or _search != null:
		return
	if _info_layer != null and _info_layer.visible:
		return
	if event.is_action_pressed("lock_slot"):
		_hotkey_lock()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mark_item"):
		_hotkey_mark()
		get_viewport().set_input_as_handled()
		return
	for i in ItemDefs.QUICK_SLOTS:
		if event.is_action_pressed("quick_%d" % (i + 1)):
			_hotkey_quick(i)
			get_viewport().set_input_as_handled()
			return


func _toggle() -> void:
	if _comp == null:
		return
	is_open = not visible
	visible = is_open
	if visible:
		_container_stack = null
		_refresh()


## 倒地时由 `PlayerMedicalLock` 调：搜刮、右键菜单、信息窗和整块背包一起收。
func close_for_medical() -> void:
	if _search != null:
		close_search()
	_close_menu()
	if _info_layer != null:
		_info_layer.visible = false
	visible = false
	is_open = false


# ---------------------------------------------------------------- 输入

func _input(event: InputEvent) -> void:
	if not visible or _comp == null:
		return
	# 菜单 / 信息窗开着的时候，鼠标优先给它们
	if (_menu_layer != null and _menu_layer.visible) \
			or (_info_layer != null and _info_layer.visible):
		_layer_click(event)
		return
	if event is InputEventMouseMotion:
		_mouse = (event as InputEventMouseMotion).position
		if _drag_index >= 0 and _mouse.distance_to(_drag_press) >= SEARCH_DRAG_THRESHOLD:
			_drag_moved = true
		_hover_cell = _cell_at(_mouse)
		_hover_slot = _slot_at(_mouse)
		queue_redraw()
		_update_hover_label()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		_mouse = mb.position
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit := _hit(_mouse)
				var search_slot := _search != null and _search.grid_transfer_enabled \
					and str(hit.get("side", "")) == SIDE_RIGHT
				if search_slot:
					# 同一个手势处理按键和松手，防止拖放触发按钮的点击取物。
					_start_drag(hit)
					get_viewport().set_input_as_handled()
				elif mb.double_click:
					_cancel_drag()
					_open_info_at(mb.position)
				else:
					_start_drag(hit)
			elif _drag_index >= 0:
				_end_drag()
				get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_cancel_drag()
			_open_menu_at(mb.position)

## 菜单 / 信息窗开着时，点在它们自己外面（含窗口外）就收起来 —— 塔科夫就是这么收的。
func _layer_click(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not _is_click(mb):
		return
	var f := Engine.get_process_frames()
	if _menu_layer.visible and f != _menu_open_frame \
			and not _menu_panel.get_global_rect().has_point(mb.position):
		_close_menu()
		get_viewport().set_input_as_handled()
	elif _info_layer.visible and f != _info_open_frame \
			and not _info_panel.get_global_rect().has_point(mb.position):
		_close_info()
		get_viewport().set_input_as_handled()

## 滚轮在 Godot 里也算 InputEventMouseButton，而且 pressed 恒为 true。
## 拿它当"点了一下"就会一滚就把信息窗关掉，所以这里只认真正的鼠标键。
func _is_click(mb: InputEventMouseButton) -> bool:
	if mb == null or not mb.pressed:
		return false
	return mb.button_index == MOUSE_BUTTON_LEFT \
		or mb.button_index == MOUSE_BUTTON_RIGHT \
		or mb.button_index == MOUSE_BUTTON_MIDDLE


## 当前显示的是哪个容器（背包 or 右列打开的容器）—— 保留给旧调用点。
func _active() -> Inventory:
	var right := _right_inv()
	return _comp.backpack if right == null else right


## 右列现在是哪个容器（没有就是 null；搜刮中不算容器）。
func _right_inv() -> Inventory:
	if _comp == null or _search != null:
		return null
	if _container_stack != null and not _container_stack.is_empty():
		return _comp.container_for(_container_stack)
	return null


func _inv_of(side: String) -> Inventory:
	if _comp == null:
		return null
	if side == SIDE_RIGHT:
		return _right_inv()
	if side == SIDE_RIG:
		return _rig_inv()
	return _comp.backpack


## 弹挂自己的格子（穿的是容器类弹挂时才有）。
func _rig_inv() -> Inventory:
	if _comp == null:
		return null
	var rig := _comp.equipment.get_stack(ItemDefs.EquipSlot.RIG)
	if rig == null or rig.data == null or not rig.data.is_container():
		return null
	return _comp.container_for(rig)


## 鼠标落在哪一格：返回 {side, index, slot}，没落在任何控件上就是空字典。
func _hit(global_pos: Vector2) -> Dictionary:
	for i in _cell_buttons.size():
		var b := _cell_buttons[i]
		if _cell_hit(b, _inventory_scroll, global_pos):
			return {"side": SIDE_PACK, "index": _anchor_in(_comp.backpack, i), "cell": i}
	for i in _right_buttons.size():
		var rb := _right_buttons[i]
		if _cell_hit(rb, _right_scroll, global_pos):
			var index := _search.entry_at_cell(i) if _search != null else _anchor_in(_right_inv(), i)
			return {"side": SIDE_RIGHT, "index": index, "cell": i}
	for i in _rig_buttons.size():
		var gb := _rig_buttons[i]
		if _cell_hit(gb, _inventory_scroll, global_pos):
			return {"side": SIDE_RIG, "index": _anchor_in(_rig_inv(), i), "cell": i}
	for s in _slot_buttons:
		var sb := _slot_buttons[s] as Button
		if sb != null and sb.get_global_rect().has_point(global_pos):
			return {"side": SIDE_SLOT, "index": -1, "slot": int(s)}
	return {}


func _cell_at(global_pos: Vector2) -> int:
	for i in _cell_buttons.size():
		var b := _cell_buttons[i]
		if _cell_hit(b, _inventory_scroll, global_pos):
			return _anchor_in(_comp.backpack, i)
	return -1


## 后绘层和真实鼠标命中沿用同一滚动容器边界，裁掉的格子没有交互。
func _cell_hit(b: Button, scroll: ScrollContainer, cursor: Vector2) -> bool:
	if not is_instance_valid(b) or not b.is_visible_in_tree() or scroll == null:
		return false
	if not scroll.get_global_rect().has_point(cursor):
		return false
	var vbar := scroll.get_v_scroll_bar()
	if vbar.visible and vbar.get_global_rect().has_point(cursor):
		return false
	return b.get_global_rect().has_point(cursor)


## 点命中的格号换成它的锚点格号；拿不到背包时原样返回。
func _anchor_in(inv: Inventory, index: int) -> int:
	if inv == null:
		return index
	var a := inv.anchor_of(index)
	return index if a < 0 else a


func _slot_at(global_pos: Vector2) -> int:
	for s in _slot_buttons:
		var b := _slot_buttons[s] as Button
		if b != null and b.get_global_rect().has_point(global_pos):
			return int(s)
	return -1


func _cancel_drag() -> void:
	_drag_side = ""
	_drag_index = -1
	_drag_stack = null
	_drag_stamp.clear()
	_drag_grab = Vector2.ZERO
	_drag_moved = false
	queue_redraw()


func _start_drag(hit: Dictionary) -> void:
	var side := str(hit.get("side", ""))
	if side == SIDE_SLOT:
		_sel_slot = int(hit.get("slot", -1))
		_sel_cell = -1
		_sel_right = -1
		_refresh()
		return
	if side == "":
		return
	var search_slot := _search != null and side == SIDE_RIGHT and _search.grid_transfer_enabled
	if _search != null and side != SIDE_PACK and not search_slot:
		return
	var index := int(hit.get("index", -1))
	var inv := _inv_of(side)
	if index < 0 or (search_slot and not _search.is_revealed(index)) or (not search_slot and inv == null):
		return
	var stack := _search.slot_stack(index) if search_slot else inv.get_stack(index)
	var anchor := _search.entry_cell(index) if search_slot else index
	_selection_side = side
	if side == SIDE_PACK:
		_sel_cell = index
		_sel_right = -1
	else:
		_sel_right = anchor
		_sel_cell = -1
	_sel_slot = -1
	if stack != null and not stack.is_empty():
		_drag_side = side
		_drag_index = anchor
		_drag_stack = stack
		_drag_stamp = _search.cell_move_stamp(anchor) if search_slot else inv.move_stamp(anchor)
		_drag_size = _search.entry_size(index) if search_slot else inv.footprint_size(anchor)
		_drag_turned = _search.entry_turned(index) if search_slot else inv.is_rotated(anchor)
		_drag_press = _mouse
		_drag_moved = false
		var cell := int(hit.get("cell", index))
		var buttons := _cell_buttons if side == SIDE_PACK else _rig_buttons if side == SIDE_RIG else _right_buttons
		var rect := buttons[cell].get_global_rect()
		var inside := ((_mouse - rect.position) / rect.size).clamp(Vector2.ZERO, Vector2(0.99, 0.99))
		var columns := _search.grid_columns if search_slot else inv.columns
		_drag_grab = Vector2(_grid_coordinate(cell, columns) - _grid_coordinate(anchor, columns)) + inside
	# 按下时只更新选中态，避免重建格子后同一帧的松手命中尚未排版的按钮。
	_hide_tip()
	_fill_slots()
	_grid_renderer.select_cell("pack", _sel_cell)
	_grid_renderer.select_cell("rig", _sel_right if side == SIDE_RIG else -1)
	_grid_renderer.select_cell("right", _sel_right if side == SIDE_RIGHT else -1)
	_grid_renderer.select_cell("search", _sel_right if search_slot else -1)
	_update_hover_label()
	queue_redraw()


func _end_drag() -> void:
	if _drag_index < 0:
		return
	var from_side := _drag_side
	var from := _drag_index
	var source := _inv_of(from_side)
	var source_stamp := _drag_stamp.duplicate()
	var grab := Vector2i(_drag_grab.floor())
	var moved := _drag_moved or _mouse.distance_to(_drag_press) >= SEARCH_DRAG_THRESHOLD
	_cancel_drag()
	var hit := _hit(_mouse)
	var side := str(hit.get("side", ""))
	if _search != null and (from_side == SIDE_RIGHT or (from_side == SIDE_PACK and side == SIDE_RIGHT)):
		_end_search_drop(from_side, from, source_stamp, grab, hit, moved)
		return
	if source == null or source.move_stamp(from) != source_stamp:
		return
	if _search != null and (from_side != SIDE_PACK or side != SIDE_PACK):
		return
	if side == SIDE_SLOT:
		# BUG-242：_try_equip 走装配事务时由 changed 驱动局部刷新，这里别再
		# 整本 _refresh() 覆盖它；非装配（普通 equip）仍按原行为整本刷新。
		var attached := _try_equip(from_side, from, int(hit.get("slot", -1)))
		queue_redraw()
		if not attached:
			_refresh()
		return
	if side == "":
		return
	var to := int(hit.get("index", -1))
	var dest := _inv_of(side)
	if to < 0:
		queue_redraw()
		_refresh()
		return
	# 其他物品仍按锚点交换或装配；空格和自身占格按鼠标实际落点计算。
	if dest != null:
		var cell := int(hit.get("cell", to))
		var owner := dest.anchor_of(cell)
		if owner < 0 or (dest == source and owner == from):
			var point := _grid_coordinate(cell, dest.columns) - grab
			if point.x < 0 or point.y < 0:
				_notice.text = "放不下：物品超出格子范围"
				return
			to = point.y * dest.columns + point.x
			if to >= dest.cells.size():
				_notice.text = "放不下：物品超出格子范围"
				return
	if side == from_side:
		var inv := _inv_of(side)
		if inv != null and from != to:
			# BUG.64：背包内「配件 → 武器格」不能当普通交换 / 堆叠处理，
			# 统一接入唯一装配事务 attach_to_weapon()（校验 / 拒绝 / 消耗都收敛在那里）。
			var src_stack := inv.get_stack(from)
			var dst_stack := inv.get_stack(to)
			if side == SIDE_PACK and src_stack != null and src_stack.data != null \
					and src_stack.data.attachment != null \
					and dst_stack != null and dst_stack.data != null \
					and dst_stack.data.weapon != null:
				# BUG-243：拖到背包里这把枪上就只装到「这把枪」——按目标格
				# 实例（weapon_cell = to）定位，不再按 resource_path 猜装备槽，
				# 同型号其它枪保持原状。_equipped_slot_of() 现在按 build_id
				# 精确匹配，仅当确属同一把枪实例时才改走装备栏定位（与当前
				# 生效枪节点同源）；否则一律用背包格 to。
				var cell := to
				var same_slot := _equipped_slot_of(dst_stack.data,
					dst_stack.weapon_build_id)
				if same_slot >= 0:
					cell = -2 - same_slot
				# BUG-242：整个装配事务窗口内只局部刷新（含 remove_at 转发的
				# 那次 changed），attach_to_weapon() 返回后统一清窗口。
				_begin_attach_refresh(from, cell)
				_comp.attach_to_weapon(from, -1, cell)
				_end_attach_refresh()
				queue_redraw()
				return
			var reordered := _move_in_pack(from, to, source_stamp) if side == SIDE_PACK else inv.move(from, to)
			if not reordered:
				_notice.text = "放不下：目标位置没有足够空间"
			elif side == SIDE_PACK:
				_sel_cell = to
			else:
				_sel_right = to
	else:
		_move_between(from_side, from, side, to)
	queue_redraw()
	_refresh()


func _end_search_drop(from_side: String, from: int, stamp: Array, grab: Vector2i,
		hit: Dictionary, moved: bool) -> void:
	if not _search.grid_transfer_enabled or not is_instance_valid(_search.host):
		return
	var into_search := from_side == SIDE_PACK
	var side := str(hit.get("side", ""))
	var index := int(hit.get("index", -1))
	var pack := _comp.backpack
	var current := pack.move_stamp(from) if into_search else _search.cell_move_stamp(from)
	if current != stamp:
		_notice.text = "物品已变化，请重新拖动"
		return
	if not into_search and side == SIDE_RIGHT and not moved and _search.entry_cell(index) == from:
		_take_search_cell(from)
		return
	if (into_search and side != SIDE_RIGHT) or (not into_search and side != SIDE_PACK):
		return
	if into_search and index >= 0 and not _search.is_revealed(index):
		_notice.text = "这格还没搜出来"
		return
	var cell := int(hit["cell"])
	var to := _search.entry_cell(index) if into_search else pack.anchor_of(cell)
	if to < 0:
		var columns := _search.grid_columns if into_search else pack.columns
		var capacity := _search.grid_capacity if into_search else pack.cells.size()
		var point := _grid_coordinate(cell, columns) - grab
		to = point.y * columns + point.x
		if point.x < 0 or point.y < 0 or to >= capacity:
			_notice.text = "放不下：物品超出格子范围"
			return
	var dest_stamp := _search.cell_move_stamp(to) if into_search else pack.move_stamp(to)
	var ns := NetService.of(get_tree())
	var fixture := _search.host as StoreFixture
	if ns != null and not NetService.simulates(get_tree()):
		_notice.text = ""
		if fixture != null:
			ns.request_shop("fixture_transfer", [fixture.fixture_id, fixture.session, into_search, from, to, stamp, dest_stamp])
		else:
			ns.request_shop("search_transfer", [_search.host.global_position, _search.view_session,
				into_search, from, to, stamp, dest_stamp])
	else:
		_notice.text = fixture.transfer_items(_comp.get_parent() as Node3D, fixture.session,
			into_search, from, to, stamp, dest_stamp) if fixture != null \
			else _search.transfer(_comp, into_search, from, to, stamp, dest_stamp)
		_refresh_search()


static func _grid_coordinate(cell: int, columns: int) -> Vector2i:
	return Vector2i(cell % columns, floori(float(cell) / float(columns)))


func _move_in_pack(from: int, to: int, source_stamp: Array) -> bool:
	var ns := NetService.of(get_tree())
	if ns != null and not NetService.simulates(get_tree()):
		return ns.request_shop("pack_move", [from, to, source_stamp, _comp.backpack.move_stamp(to)]) != null
	return _comp.move_cell(from, to)


## BUG.64 / BUG-243：把「背包内某把武器」映射到它当前所在的装备槽；未装备返回 -1。
## 只认「当前装备里就是这把武器实例」的情形：除 resource_path 外还要求
## weapon_build_id 相等，不再只比型号，避免同型号的另一把枪被当成同一把。
func _equipped_slot_of(d: ItemData, build_id := "") -> int:
	if d == null or d.weapon == null or _comp == null or _comp.equipment == null:
		return -1
	for raw in _comp.equipment.weapon_slots():
		var slot := int(raw)
		var es := _comp.equipment.get_stack(slot)
		if es != null and es.data != null and es.data.weapon != null \
				and es.data.weapon.resource_path == d.weapon.resource_path \
				and es.weapon_build_id == build_id:
			return slot
	return -1


## 跨容器搬：背包 ↔ 容器。能并则并，格子被占就对调，塞不下就原样退回。
func _move_between(from_side: String, from: int, to_side: String, to: int) -> bool:
	var src := _inv_of(from_side)
	var dst := _inv_of(to_side)
	# 只有同一列里的"原地放下"才算没动；跨列时两边的格子编号是各数各的，
	# 背包第 0 格和容器第 0 格不是一格。
	if src == null or dst == null or (from == to and from_side == to_side):
		return false
	var a := src.get_stack(from)
	if a == null or a.is_empty():
		return false
	var b := dst.get_stack(to)
	if b == null or b.is_empty():
		if not dst.accepts(a):
			_comp.notice.emit("%s 放不进这里" % a.data.display_name)
			return false
		src.remove_at(from)
		if not dst.place_at(to, a):
			src.place_at(from, a)
			return false
		return true
	if a.data != null and b.data != null and a.data.resource_path == b.data.resource_path \
			and b.count < b.data.max_stack:
		var left := b.merge_amount(a.count)
		var took := a.count - left
		a.take_amount(took)
		if a.is_empty():
			src.remove_at(from)
		return true
	if not dst.accepts(a) or not src.accepts(b):
		_comp.notice.emit("这两格换不过来")
		return false
	var sa := src.remove_at(from)
	var sb := dst.remove_at(to)
	if not dst.place_at(to, sa):
		dst.place_at(to, sb)
		src.place_at(from, sa)
		return false
	if not src.place_at(from, sb):
		src.add_stack(sb)
	return true


## 把某一格的东西装到装备槽 / 枪上。容器里的先拿出来再装（原作同理）。
## 返回 true 表示本次是「配件装配」意图，调用方不要整本 _refresh()
## （BUG-242：装配由 changed 驱动局部刷新，不重建全部格子）。
func _try_equip(side: String, index: int, slot: int) -> bool:
	if slot < 0:
		return false
	var inv := _inv_of(side)
	if inv == null:
		return false
	var stack := inv.get_stack(index)
	if stack == null or stack.data == null:
		return false
	if inv != _comp.backpack:
		if _comp.backpack.is_full():
			_comp.notice.emit("背包没地方了")
			return false
		var moved := inv.remove_at(index)
		if not _comp.backpack.add_stack(moved):
			inv.place_at(index, moved)
			return false
		index = _comp.backpack.first_index_of(moved.data)
		side = SIDE_PACK
	var d := stack.data
	if d.attachment != null:
		if slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
				ItemDefs.EquipSlot.MELEE]:
			# BUG-243：按目标枪实例（装备槽）定位。weapon_cell = -2 - slot 是
			# 装备槽编码，component 会从 equipment 取那把枪的 ItemStack，不再
			# 落到 slot → build_index_for_slot() 的固定 0/1/2 映射。
			var cell := -2 - slot
			_begin_attach_refresh(index, cell)
			_comp.attach_to_weapon(index, slot, cell)
			_end_attach_refresh()
			return true
		_comp.notice.emit("把 %s 拖到主武器 / 副武器 / 近战 槽位上安装" % d.display_name)
		return true
	if not _comp.equipment.accepts(slot, d):
		_comp.notice.emit("%s 装不到%s" % [d.display_name, ItemDefs.slot_name(slot)])
		return false
	_comp.equip_cell(index, slot)
	return false


# ---------------------------------------------------------------- 刷新

func _refresh() -> void:
	refresh_count += 1
	# 格子在重建时全部换新，旧格子上的悬停 tooltip 一起收掉
	ItemTip.hide_tip(get_tree())
	if _comp == null or _grid == null:
		return
	_fill_header()
	_fill_stats()
	_fill_slots()
	_fill_rig()
	_fill_quick()
	_fill_grid()
	_fill_right()
	_update_hover_label()
	_sync_hint_band()
	_sync_grid_renderer()
	queue_redraw()


## BUG-242：装配事务由 changed 驱动局部刷新；其余 changed 仍走整本 _refresh()。
## 权威 pack 快照回来前不换掉全部格子 Button，避免源格配件「闪回」的观感。
## 事务窗口内的每一次 changed（remove_at 转发 + 末尾 emit）都只局部刷新；
## active 由装配入口在 attach_to_weapon() 返回后统一清除。
func _on_comp_changed() -> void:
	if _attach_refresh_active:
		_refresh_attach_cells(_attach_refresh_from, _attach_refresh_cell)
		return
	_refresh()


func _begin_attach_refresh(from: int, cell: int) -> void:
	_attach_refresh_active = true
	_attach_refresh_from = from
	_attach_refresh_cell = cell


func _end_attach_refresh() -> void:
	_attach_refresh_active = false
	_attach_refresh_from = -1
	_attach_refresh_cell = -1


## BUG-242：只重画「源配件格」与「目标枪所在格 / 装备卡」，不整本重建格子。
## 相比 _refresh() 跳过 _fill_grid / _fill_rig / _fill_right 这些会重建全部
## Button 的步骤；重量统计与装备卡文字随配件变化仍就地刷新。
func _refresh_attach_cells(from: int, weapon_cell: int) -> void:
	if _comp == null or _grid == null:
		return
	refresh_count += 1
	ItemTip.hide_tip(get_tree())
	_fill_header()
	_fill_stats()
	_fill_slots()
	_fill_quick()
	_update_hover_label()
	_sync_hint_band()
	_sync_grid_renderer()
	_refresh_pack_cell(from)
	if weapon_cell >= 0:
		_refresh_pack_cell(weapon_cell)
	queue_redraw()


## BUG-242：就地重画单个背包格 —— 清掉旧图标子节点、按当前栈重设文字 /
## 样式 / 图标，不重建 Button（tooltip 连接随之保留），也不动其它格。
func _refresh_pack_cell(index: int) -> void:
	if _comp == null or _comp.backpack == null or index < 0 or index >= _cell_buttons.size():
		return
	var inv := _comp.backpack
	_cell_buttons[index].text = _cell_text(inv.get_stack(index), index, inv)


## BUG-243：同型号多把枪用 build_id 尾段做可见区分（菜单条目「带 build_id」）。
func _build_tag(build_id: String) -> String:
	if build_id == "":
		return ""
	return " #%s" % build_id.substr(maxi(build_id.length() - 6, 0))


## 搜刮视图保留宿主的格网与占格；未揭示的锚点和空格都用同一绘制层。
func _sync_grid_renderer() -> void:
	if _grid_renderer == null or not is_instance_valid(_grid_renderer):
		return
	_grid_renderer.clear_groups()
	_grid_renderer.bind_inventory("pack", _grid, _cell_buttons, _comp.backpack)
	_grid_renderer.clip_group("pack", _inventory_scroll)
	_grid_renderer.select_cell("pack", _sel_cell)
	# BUG.39｜装备卡与背包格共用 `_draw_item()`：武器 / 护具槽不再各画一份
	# 图标逻辑，装备区的可见内容也就能和权威装备栈逐槽对拍。
	var gear_buttons: Array = []
	var gear_states: Array[Dictionary] = []
	for key in _slot_buttons:
		var slot := int(key)
		var b := _slot_buttons[key] as Button
		if b == null:
			continue
		var state: Dictionary = {}
		var stack := _comp.equipment.get_stack(slot)
		if stack != null and not stack.is_empty() and stack.data != null:
			state["icon"] = _item_tex(stack.data)
			state["label"] = stack.data.icon_text
			state["count"] = "%d" % stack.count if stack.count > 1 else ""
		gear_buttons.append(b)
		gear_states.append(state)
	if not gear_buttons.is_empty():
		_grid_renderer.bind_gear_cards("gear", gear_buttons, gear_states)
	var rig := _rig_inv()
	if rig != null:
		_grid_renderer.bind_inventory("rig", _rig_grid, _rig_buttons, rig)
		_grid_renderer.clip_group("rig", _inventory_scroll)
		_grid_renderer.select_cell("rig", _sel_right if _selection_side == SIDE_RIG else -1)
	var right := _right_inv()
	if right != null:
		_grid_renderer.bind_inventory("right", _right_grid, _right_buttons, right)
		_grid_renderer.clip_group("right", _right_scroll)
		_grid_renderer.select_cell("right", _sel_right if _selection_side == SIDE_RIGHT else -1)
	elif _search != null:
		var slots: Array[Dictionary] = []
		slots.resize(_right_buttons.size())
		for cell in slots.size():
			slots[cell] = {}
		for i in _search.slot_count():
			var cell := _search.entry_cell(i)
			if cell < 0 or cell >= slots.size():
				continue
			var slot := {"footprint": _search.entry_size(i), "rotated": _search.entry_turned(i)}
			if _search.is_revealed(i):
				var st := _search.slot_stack(i)
				if st != null and not st.is_empty() and st.data != null:
					slot["icon"] = _item_tex(st.data)
					slot["label"] = st.data.icon_text
					slot["quality"] = st.data.quality
					if st.count > 1:
						slot["count"] = "%d" % st.count
			else:
				slot["pending"] = true
			slots[cell] = slot
		_grid_renderer.bind_slots("search", _right_grid, _right_buttons,
			slots, _right_grid.columns)
		_grid_renderer.clip_group("search", _right_scroll)
		_grid_renderer.select_cell("search", _sel_right if _selection_side == SIDE_RIGHT else -1)


func _fill_header() -> void:
	_back_btn.visible = _container_stack != null and _search == null
	_sort_btn.tooltip_text = "当前排序：%s" % ItemDefs.sort_name(_sort_mode)
	_store_btn.disabled = _right_inv() == null
	_update_alert()
	_pack_title.text = "背包 %d / %d" % [
		_comp.backpack.used_count(), _comp.backpack.cells.size()]
	_grid.columns = maxi(_comp.backpack.columns, 1)
	var ri := _right_inv()
	_right_grid.columns = maxi(ri.columns, 1) if ri != null else (_search.grid_columns if _search != null else 4)


func _fill_stats() -> void:
	if _stat_box == null or _comp == null:
		return
	_clear(_stat_box)
	_stat_row("负重", _comp.weight_ratio(),
		"%.1f / %.0f" % [_comp.total_weight(), _comp.max_weight()],
		ItemDefs.weight_tier_color(_comp.weight_tier()), &"weight_normal")
	var used := _comp.backpack.used_count()
	var cells := _comp.backpack.cells.size()
	var capacity := float(used) / maxf(float(cells), 1.0)
	var tint := Color(0.95, 0.34, 0.24) if capacity >= 0.9 else InventorySkin.AMBER if capacity >= 0.72 else InventorySkin.PAPER
	_stat_row("容量", capacity, "%d / %d" % [used, cells], tint, &"pack_normal")
	_total_value.text = str(_comp.total_value())
	_money.text = str(_comp.money)


## 异常角标（§7.3）：体征在背包里默认一个数都不显示，只有低血 / 脱水 / 饥饿 /
## 超重这几件会打断整理的事才露一头。角标是一句短提示，点一下展开明细行。
func _update_alert() -> void:
	if _alert == null or _comp == null:
		return
	var a := _comp.attributes
	var msgs := PackedStringArray()
	if a == null:
		_alert.visible = false
		_alert.text = ""
		return
	if a.health_ratio() < 0.3:
		msgs.append("低血 %d%%" % int(round(a.health_ratio() * 100.0)))
	if a.vitals != null:
		if a.vitals.water_ratio() < 0.2:
			msgs.append("脱水 %d%%" % int(round(a.vitals.water_ratio() * 100.0)))
		if a.vitals.energy_ratio() < 0.2:
			msgs.append("饥饿 %d%%" % int(round(a.vitals.energy_ratio() * 100.0)))
	var wr := _comp.weight_ratio()
	if wr > 1.0:
		msgs.append("超重 %d%%" % int(round(wr * 100.0)))
	if msgs.is_empty():
		_alert.visible = false
		_alert.text = ""
		if _alert_detail != null:
			_alert_detail.visible = false
		return
	_alert.visible = true
	_alert.text = "⚠ 状态异常 %d 项（点开看）" % msgs.size()
	if _alert_detail != null:
		_alert_detail.text = " · ".join(msgs)
		_alert_detail.tooltip_text = _alert_detail.text
		_alert.tooltip_text = _alert_detail.text


## 四行操作提示与实际键位同步，帮助展开状态仍交给 HintBroker。
func _sync_hint_band() -> void:
	if _controls_hint == null:
		return
	if not visible:
		HintBroker.clear_note(&"inventory.band")
		return
	var key := _close_key_name()
	var searching := _search != null
	var transferable := searching and _search.grid_transfer_enabled
	if _hint_close_key != key or _hint_search_active != searching or _hint_search_transfer != transferable:
		_hint_search_active = searching
		_hint_search_transfer = transferable
		_hint_close_key = key
		_controls_hint.queue_redraw()
	HintBroker.note(&"inventory.band", _controls_hint.get_global_rect())
	if _right_hint != null:
		_right_hint.text = HintBroker.tutorial_text(&"inventory")


func _style_progress(bar: ProgressBar, col: Color) -> void:
	var base := StyleBoxFlat.new()
	base.bg_color = Color(0.63, 0.64, 0.60, 0.18)
	bar.add_theme_stylebox_override("background", base)
	var fill := StyleBoxFlat.new()
	fill.bg_color = col
	bar.add_theme_stylebox_override("fill", fill)


func _stat_row(name_text: String, ratio: float, value_text: String, col: Color,
		icon_key: StringName) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	var px := maxi(11, roundi(15.0 * minf(size.x / 1920.0, size.y / 1080.0)))
	var icon := TextureRect.new()
	icon.texture = HudArt.texture(icon_key)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(px, px)
	row.add_child(icon)
	var n := InventorySkin.label(name_text, px)
	n.clip_text = false
	n.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	row.add_child(n)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = clampf(ratio, 0.0, 1.0)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0.0, maxf(px * 0.5, 4.0))
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_progress(bar, col)
	row.add_child(bar)
	var v := InventorySkin.label(value_text, px, col)
	v.clip_text = false
	v.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(v)
	_stat_box.add_child(row)


func _fill_slots() -> void:
	if _slot_buttons.is_empty():
		return
	var first_bind := not _gear_icons_bound
	var qualities := InventorySkin.quality_textures()
	for s in _slot_buttons:
		var slot := int(s)
		var b := _slot_buttons[slot] as Button
		var stack := _comp.equipment.get_stack(slot)
		var filled := stack != null and not stack.is_empty() and stack.data != null
		var locked := _comp.equipment.slot_locked(slot)
		var selected := _sel_slot == slot
		var normal := "gear_selected" if selected else "gear_full" if filled else "gear_empty"
		InventorySkin.button(b, PackedStringArray([normal, "gear_selected", "gear_selected", normal]),
			Vector4(8, 8, 8, 8))
		_hide_button_text(b)
		var name_label := b.get_node("SlotName") as Label
		name_label.modulate = InventorySkin.GREEN if selected else Color.WHITE
		var value := b.get_node("ItemName") as Label
		value.text = stack.data.display_name if filled else _comp.equipment.slot_lock_reason(slot) if locked else ""
		var empty := b.get_node("Empty") as Label
		empty.visible = not filled
		var info := b.get_node("ItemStatus") as Label
		info.text = ""
		if filled:
			if stack.data.weapon != null:
				info.text = _slot_ammunition(slot)
			if info.text.is_empty() and stack.data.max_durability > 0.0:
				info.text = "%.0f/%.0f" % [stack.durability, stack.data.max_durability]
			elif info.text.is_empty() and stack.count > 1:
				info.text = "×%d" % stack.count
		b.text = "%s\n%s" % [ItemDefs.slot_name(slot), value.text if filled or locked else "—"]
		var tint := b.get_node("Quality") as TextureRect
		tint.texture = qualities[clampi(stack.data.quality, 0, qualities.size() - 1)] if filled else null
		if first_bind:
			b.mouse_entered.connect(_show_slot_tip.bind(slot, b))
			b.mouse_exited.connect(_hide_tip)
	_gear_icons_bound = true


## 只有同步状态能读到弹量时才显示；近战、无状态的装备沿用实际耐久。
func _slot_ammunition(slot: int) -> String:
	var actor := _comp.get_parent()
	if actor == null or not actor.has_method(&"get_weapon"):
		return ""
	var weapon := actor.call(&"get_weapon") as Node
	if weapon == null:
		return ""
	if int(weapon.call(&"current_slot")) == slot and bool(weapon.call(&"uses_ammo")):
		return "%d/%d" % [weapon.call(&"get_ammo"), weapon.call(&"get_magazine_size")]
	var index := int(weapon.call(&"build_index_for_slot", slot))
	var builds: Array = weapon.call(&"get_builds")
	if index >= 0 and index < builds.size():
		var build = builds[index]
		if build != null and build.magazine >= 0:
			var stats = build.resolve()
			if stats != null and stats.capacity > 0:
				return "%d/%d" % [build.magazine, stats.capacity]
	return ""


## 弹挂和背包仍由容器列数和实占格控制，折叠只影响显示。
func _fill_rig() -> void:
	_clear(_rig_grid)
	_rig_buttons.clear()
	var inv := _rig_inv()
	var rig := _comp.equipment.get_stack(ItemDefs.EquipSlot.RIG)
	_rig_title.text = "弹挂 · 未装备" if rig == null or rig.data == null else rig.data.display_name
	if inv != null:
		_rig_title.text = "弹挂 %d / %d · %s" % [
			inv.used_count(), inv.cells.size(), rig.data.display_name]
		_rig_grid.columns = maxi(inv.columns, 1)
		_fill_inventory_cells(inv, _rig_grid, _rig_buttons)
	_rig_grid.visible = inv != null and not _rig_fold


func _fill_quick() -> void:
	for i in _quick_buttons.size():
		var b := _quick_buttons[i]
		var item := _comp.quick_stack(i)
		var filled := item != null and item.data != null
		var resting := "quick_full" if filled else "quick_empty"
		InventorySkin.button(b, PackedStringArray([resting, "quick_selected", "quick_selected", resting]),
			Vector4(7, 7, 7, 7))
		_hide_button_text(b)
		var name_label := b.get_node("Contents/QuickName") as Label
		name_label.text = item.data.display_name if filled else "—"
		(b.get_node("Contents/QuickIcon") as TextureRect).texture = _item_tex(item.data) if filled else null
		var key := HudPaint.key_text(StringName("quick_%d" % (i + 1)), str(i + 4))
		b.tooltip_text = "" if filled else "快捷栏 %d（%s 使用）" % [i + 1, key]
	var keys := PackedStringArray()
	for i in ItemDefs.QUICK_SLOTS:
		keys.append(HudPaint.key_text(StringName("quick_%d" % (i + 1)), str(i + 4)))
	_quick_hint.text = "选中物品右键放入快捷栏，或悬停后按 %s 绑定" % "/".join(keys)


func _fill_grid() -> void:
	_cell_buttons.clear()
	_clear(_grid)
	_fill_inventory_cells(_comp.backpack, _grid, _cell_buttons)
	_grid.visible = not _pack_fold


func _fill_inventory_cells(inv: Inventory, grid: GridContainer, buttons: Array[Button]) -> void:
	var cell_px := _cell_px(grid)
	for i in inv.cells.size():
		var b := _grid_button(_cell_text(inv.get_stack(i), i, inv), cell_px)
		b.mouse_entered.connect(_show_cell_tip.bind(inv, i, b))
		b.mouse_exited.connect(_hide_tip)
		grid.add_child(b)
		buttons.append(b)


func _grid_button(text: String, cell_px: float, cb: Variant = null) -> Button:
	var b := _button(text, cb)
	b.self_modulate = Color.TRANSPARENT
	# 文本供现有交互读取，可见内容来自后绘层；中文字数不能撑高单元格。
	b.add_theme_font_size_override("font_size", 1)
	var blank := StyleBoxEmpty.new()
	for key in ["normal", "hover", "pressed", "disabled", "focus"]:
		b.add_theme_stylebox_override(key, blank)
	b.custom_minimum_size = Vector2(cell_px, cell_px)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	b.focus_mode = Control.FOCUS_NONE
	b.clip_text = true
	return b


## U-05：背包格 tooltip（悬停时重新取一遍，显示的是当下这一格的内容）
func _show_cell_tip(inv: Inventory, cell: int, source: Control) -> void:
	_show_stack_tip(inv.get_stack(_anchor_in(inv, cell)), source)


func _show_stack_tip(s: ItemStack, source: Control, extra: Array[String] = []) -> void:
	if s == null or s.data == null or _drag_stack != null or _menu_layer.visible or _info_layer.visible:
		return
	ItemTip.show_item(get_tree(), s.data, extra, source)


func _show_quick_tip(index: int, source: Control) -> void:
	if _comp != null:
		var key := HudPaint.key_text(StringName("quick_%d" % (index + 1)), str(index + 4))
		_show_stack_tip(_comp.quick_stack(index), source, ["快捷栏 %d · 按 %s 使用" % [index + 1, key]])


## 装备槽 tooltip：每次悬停都从当前装备栈取，权威快照换过实例也能跟上。
func _show_slot_tip(slot: int, source: Control) -> void:
	if _comp == null or _comp.equipment == null:
		return
	_show_stack_tip(_comp.equipment.get_stack(slot), source)


func _hide_tip() -> void:
	ItemTip.hide_tip(get_tree())


func _cell_text(stack: ItemStack, index: int, inv: Inventory) -> String:
	if stack == null or stack.is_empty() or stack.data == null:
		return ""
	var d := stack.data
	var head := AmmoPresentationX.glyph(d) if AmmoPresentationX.is_ammo(d) \
		else (d.icon_text if d.icon_text != "" else d.display_name.substr(0, mini(2, d.display_name.length())))
	var tail := ""
	if stack.count > 1:
		tail = "\n%d" % stack.count
	if inv != null and inv.is_locked(index):
		tail += "\n[锁·整理保护]"
	if ItemWishlist.is_marked_data(d):
		tail += "\n★"
	return head + tail


## 物品图标：按 id 精确取，取不到退到该类别的代表图，都没有就 null。
func _item_tex(d: ItemData) -> Texture2D:
	if AmmoPresentationX.is_ammo(d):
		return AmmoPresentationX.icon(d)
	return null if d == null else IconLib.for_item(d.id, d.category)


## 详情栏顶上的大图；没图返回 null，调用方自己决定加不加。
func _icon_node(d: ItemData, px: float) -> Control:
	var tex := _item_tex(d)
	if tex == null:
		return null
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(px, px)
	tr.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return tr


# ---------------------------------------------------------------- 右列

func _fill_right() -> void:
	if _right_grid == null:
		return
	if _search != null:
		_fill_right_search()
	elif _right_inv() != null:
		_fill_right_container()
	else:
		_fill_right_idle()


func _fill_right_search() -> void:
	_set_right_visible(true)
	_right_title.text = "搜刮：%s" % _search.label
	_right_grid.columns = _search.grid_columns
	_search_bar.visible = not _search.is_done()
	_search_bar.value = _search.progress
	_right_sub.text = "%d × %d 格 · %s" % [_search.grid_columns, _search.grid_rows(), _search_sub_line()]
	_clear(_right_grid)
	_right_buttons.clear()
	var cell_px := _cell_px(_right_grid)
	for cell in _search.grid_capacity:
		var b := _search_slot_button(cell, cell_px)
		_right_grid.add_child(b)
		_right_buttons.append(b)
	var n := _revealed_loot_count()
	_search_take_all.text = "全部拿走（%d）" % n
	_search_take_all.disabled = n == 0


func _revealed_loot_count() -> int:
	var n := 0
	if _search != null:
		for i in _search.slot_count():
			var stack := _search.slot_stack(i)
			if _search.is_revealed(i) and stack != null and not stack.is_empty():
				n += 1
	return n


func _fill_right_container() -> void:
	_set_right_visible(true)
	var inv := _right_inv()
	var d := _container_stack.data
	_right_title.text = "容器：%s（%d / %d）" % [
		d.display_name, inv.used_count(), inv.cells.size()]
	_search_bar.visible = false
	var cats: Array[String] = []
	for c in inv.only_categories:
		cats.append(ItemDefs.category_name(int(c)))
	_right_sub.text = "仅接收：%s" % "、".join(cats) if not cats.is_empty() else ""
	_clear(_right_grid)
	_right_buttons.clear()
	_fill_inventory_cells(inv, _right_grid, _right_buttons)
	_search_take_all.disabled = inv.used_count() == 0
	_search_take_all.text = "全部取出（%d）" % inv.used_count()


func _fill_right_idle() -> void:
	_set_right_visible(false)
	_clear(_right_grid)
	_right_buttons.clear()


func _set_right_visible(on: bool) -> void:
	_right_panel.visible = on


## 尸体被啃食者拆着的时候显示剩余的抢救窗口。
func _search_sub_line() -> String:
	var c := _search.host as Corpse if _search != null else null
	if c != null and c.dismantle_progress > 0.0:
		return "啃食者正在拆解 %d%%" % int(c.dismantle_progress * 100.0)
	if _search != null and _search.is_done():
		return "已搜空" if _search.slot_count() == 0 else "搜索完成"
	return "正在搜索…"


func _search_slot_button(cell: int, cell_px: float) -> Button:
	var i := _search.entry_at_cell(cell)
	var st := _search.slot_stack(i)
	if not _search.is_revealed(i) or st == null or st.is_empty() or st.data == null:
		var b := _grid_button("", cell_px)
		b.disabled = true
		return b
	var f := _search.host as StoreFixture
	var key := f.slot_key(i) if f else -1
	var token := f.session if f else 0
	var b := _grid_button(st.data.display_name, cell_px)
	if not _search.grid_transfer_enabled:
		b.pressed.connect(func() -> void:
			if f != null:
				if _search != null and _search.host == f and f.session == token: _take_store([key])
			else: _take_search_cell(cell))
	b.mouse_entered.connect(func() -> void:
		if _search != null:
			var entry := _search.entry_at_cell(cell)
			if _search.is_revealed(entry):
				_show_stack_tip(_search.slot_stack(entry), b))
	b.mouse_exited.connect(_hide_tip)
	return b


const StoreFixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")

func _take_store(keys: Array) -> void:
	if _search == null or not _search.host is StoreFixture: return
	var f := _search.host as StoreFixture
	var ns := NetService.of(get_tree())
	if ns != null and not NetService.simulates(get_tree()):
		ns.request_shop("fixture_take",[f.fixture_id,f.session,keys])
	else:
		var count := f.take_keys(_comp.get_parent(),f.session,keys)
		_notice.text = "已取走 %d 堆" % count if count > 0 else "未取到：背包放不下或物品尚未揭示"
	_search_sig = ""
	_refresh_search()

func _take_search(i: int) -> void:
	if _search != null:
		_take_search_cell(_search.entry_cell(i))


func _take_search_cell(cell: int) -> void:
	if _search == null or not is_instance_valid(_search.host) or _comp == null:
		return
	var i := _search.entry_at_cell(cell)
	if not _search.is_revealed(i):
		return
	var ns := NetService.of(get_tree())
	if _search.host is StoreFixture:
		_take_store([(_search.host as StoreFixture).slot_key(i)])
		return
	if ns != null and not NetService.simulates(get_tree()):
		var cells: Array[int] = [_search.entry_cell(i)]
		ns.request_search_cells(_search.host.global_position, cells, _search.view_session)
		return
	if not _search.take(i, _comp):
		_notice.text = "拿不动：背包没地方了"
		return
	_notice.text = ""
	_search_sig = ""
	_refresh_search()


func _take_all_search() -> void:
	if _search == null or not is_instance_valid(_search.host) or _comp == null:
		return
	if _search.host is StoreFixture:
		var keys := []
		for i in _search.slot_count():
			if _search.is_revealed(i): keys.append((_search.host as StoreFixture).slot_key(i))
		if not keys.is_empty(): _take_store(keys)
		return
	var ns := NetService.of(get_tree())
	if ns != null and not NetService.simulates(get_tree()):
		var cells: Array[int] = []
		for i in _search.slot_count():
			if _search.is_revealed(i):
				cells.append(_search.entry_cell(i))
		if not cells.is_empty():
			ns.request_search_cells(_search.host.global_position, cells, _search.view_session)
		return
	var got := _search.take_all(_comp)
	_notice.text = "拿走 %d 件" % got if got > 0 else "背包没地方了"
	_search_sig = ""
	_refresh_search()


## BUG.59：权威侧拒绝这次拿取（替身已收手 / 格子被别人先拿 / 背包满）。
## 预表现会被下一份权威背包快照纠正，这里只补一条能行动的原因。
func on_search_take_rejected(reason: String) -> void:
	var why := "服务器已结束这次搜刮，请重新按 E 打开" if reason == "no_search" \
		else "服务器没受理：背包没地方了或这格已被拿走"
	_notice.text = why
	_search_sig = ""
	_refresh_search()


## 右列是容器时：把里面的东西一股脑倒回背包。
func _unload_container() -> void:
	var inv := _right_inv()
	if inv == null:
		return
	var got := 0
	for i in inv.cells.size():
		var st := inv.get_stack(i)
		if st == null or st.is_empty():
			continue
		if _comp.backpack.add_stack(st):
			inv.remove_at(i)
			got += 1
		else:
			_comp.notice.emit("背包没地方了")
			break
	if got > 0:
		_notice.text = "取出 %d 件" % got
	_refresh()


# ---------------------------------------------------------------- 搜索

## 按 E 摸到东西了：右列换成搜刮目标，左中两列不动。
func open_search(s: SearchState) -> void:
	if s == null:
		return
	_cancel_drag()
	_sel_right = -1
	_pack_open_before_search = visible
	_search = s
	_container_stack = null
	visible = true
	is_open = true
	_notice.text = ""
	_search_sig = ""
	_refresh()
	_refresh_search()


## 收手：搜刮目标这一列清空；进搜索之前背包开着就退回背包，否则整个收起。
func close_search() -> void:
	if _search == null:
		return
	_cancel_drag()
	_sel_right = -1
	var s := _search
	_search = null
	_search_sig = ""
	if _pack_open_before_search:
		is_open = true
		visible = true
		_refresh()
	else:
		is_open = false
		visible = false
	if is_instance_valid(s):
		s.notify_closed()


## 搜索中的每帧：进度条、显形到哪一格、目标还在不在（被啃光 / 被拆掉就收摊）。
func _process(_delta: float) -> void:
	_sync_hint_band()
	if visible and _notice_band != null:
		_notice_band.visible = not _notice.text.is_empty()
	# 面板尺寸落定 / 分辨率变化后按新宽度重排一次格子：custom_minimum_size 是
	# 构建时算的，不重排就会停在偏大的值上，网格比面板宽、最右一列被裁掉。
	if visible and _comp != null and size.distance_squared_to(_last_panel_size) > 4.0:
		_resize_layout()
	# 模型视口的机位只在首帧量一次：这时节点已在树里，包围盒才带缩放。
	if not _model_fitted and _model_vp != null and visible and _model_vp.size.x > 10:
		_model_fitted = true
		_fit_model_camera()
	if _search == null:
		return
	if not is_instance_valid(_search) or _search.target_invalidated():
		close_search()
		return
	if _search_bar != null:
		_search_bar.value = _search.progress
	_refresh_search()


## 右列只在"内容变了"时重建：摸到第几格、拿走了几件、箱子被啃掉了一格……
func _refresh_search() -> void:
	if _search == null or _right_grid == null:
		return
	var pack := _comp.backpack if _comp != null else null
	var sig := "%s|%d|%d|%s|%d|%d|%d" % [_search.label, _search.slot_count(),
		_search.revealed_count(), "done" if _search.is_done() else "busy",
		pack.used_count() if pack != null else -1,
		pack.cells.size() if pack != null else -1, _search.view_revision]
	if sig == _search_sig:
		return
	_search_sig = sig
	_fill_right()
	# Reveals rebuild the buttons. Rebind the overlay before those old Controls are freed.
	_sync_grid_renderer()
	_update_hover_label()


# ---------------------------------------------------------------- 右键菜单

func _open_menu_at(pos: Vector2) -> void:
	if _menu_layer == null:
		return
	_close_info()
	_hide_tip()
	var hit := _hit(pos)
	_menu_fixture = null
	_menu_search = null
	_menu_side = str(hit.get("side", ""))
	_menu_index = int(hit.get("index", -1))
	_menu_slot = int(hit.get("slot", -1))
	_menu_stack = null
	if _menu_side == SIDE_SLOT:
		_menu_stack = _comp.equipment.get_stack(_menu_slot)
	elif _menu_side == SIDE_RIGHT and _search != null:
		# 搜刮列不是 Inventory，东西在 SearchState 的格子里；没翻出来的格不给菜单。
		if _menu_index >= 0 and _menu_index < _search.slot_count() \
				and _search.is_revealed(_menu_index):
			_menu_stack = _search.slot_stack(_menu_index)
			_menu_search = _search
			_menu_search_cell = _search.entry_cell(_menu_index)
			_menu_token = _search.view_session
			_menu_fixture = _search.host as StoreFixture
			if _menu_fixture:
				_menu_token = _menu_fixture.session
				_menu_key = _menu_fixture.slot_key(_menu_index)
	elif _menu_side != "":
		var inv := _inv_of(_menu_side)
		if inv != null and _menu_index >= 0:
			_menu_stack = inv.get_stack(_menu_index)
	if _menu_stack != null and _menu_stack.is_empty():
		_menu_stack = null
	_build_menu()
	if _menu_box.get_child_count() == 0:
		_close_menu()
		return
	_menu_origin = _menu_layer.get_global_transform().affine_inverse() * pos
	_menu_layer.visible = true
	_menu_scroll.scroll_vertical = 0
	_fit_menu()
	(_menu_box.get_child(0) as Button).grab_focus()
	_menu_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_open_frame = Engine.get_process_frames()


func _fit_menu() -> void:
	if not _menu_layer.visible or _menu_box.get_child_count() == 0:
		return
	var area := Rect2(Vector2.ZERO, _menu_layer.size).grow(-6)
	var width := minf(maxf(area.size.x, 1), clampf(area.size.x * 0.22, 250, 302))
	var height := minf(_menu_box.get_combined_minimum_size().y, maxf(1, area.size.y - 12))
	_menu_scroll.custom_minimum_size.y = height
	_menu_panel.custom_minimum_size.x = width
	_menu_panel.size = Vector2(width, height + 12)
	_menu_panel.position = _menu_origin.clamp(area.position,
		(area.end - _menu_panel.size).max(area.position)).round()


func _close_menu() -> void:
	if _menu_layer == null:
		return
	_menu_layer.visible = false
	_menu_fixture = null
	_menu_search = null
	_menu_search_cell = -1
	_menu_side = ""
	_menu_index = -1
	_menu_slot = -1
	_menu_stack = null


## 菜单项随"点的是什么、点在哪一列"变化 —— 塔科夫那一套：
## 物品信息 / 使用 / 装备 / 卸下 / 打开容器 / 拆分 / 锁定 / 标记 / 丢弃 / ……
func _build_menu() -> void:
	_clear(_menu_box)
	var st := _menu_stack
	var side := _menu_side
	var right := _right_inv()
	if st != null and st.data != null:
		var d := st.data
		_add_menu_item("物品信息", M_INFO)
		if d.weapon != null:
			_add_menu_item("改装", M_MODIFY)
		if side == SIDE_RIGHT and _search != null:
			_add_menu_item("取走", M_TAKE)
			_add_menu_item("全部拿走（%d）" % _revealed_loot_count(), M_TAKE_ALL)
		if side == SIDE_PACK and d.is_usable():
			_add_menu_item("使用", M_USE)
		if side == SIDE_PACK and d.equip_slot >= 0:
			for s in ItemDefs.SLOT_NAMES:
				var slot := int(s)
				if _comp.equipment.accepts(slot, d):
					_add_menu_item("装到%s" % ItemDefs.slot_name(slot), M_EQUIP + slot)
		if side == SIDE_PACK and d.attachment != null:
			# BUG-243：按「实际可见的枪实例」生成条目，不再按
			# [PRIMARY, SECONDARY, MELEE] 槽位常量循环；每把枪带自己的
			# weapon_build_id，同名多把枪可分别选择、分别装配。
			_menu_attach_targets.clear()
			# ① 装备栏里实际有枪的槽
			if _comp.equipment != null:
				for raw in _comp.equipment.weapon_slots():
					var es := int(raw)
					var gs := _comp.equipment.get_stack(es)
					if gs == null or gs.data == null or gs.data.weapon == null:
						continue
					_add_menu_item("装到%s · %s%s" % [ItemDefs.slot_name(es),
						gs.data.weapon.display_name, _build_tag(gs.weapon_build_id)],
						M_ATTACH + _menu_attach_targets.size())
					_menu_attach_targets.append({
						"cell": -2 - es, "slot": es,
						"build_id": gs.weapon_build_id})
			# ② 背包里实际有枪的格（含备用枪），跳过配件自己这一格
			for i in _comp.backpack.cells.size():
				if i == _menu_index:
					continue
				var bs := _comp.backpack.get_stack(i)
				if bs == null or bs.data == null or bs.data.weapon == null:
					continue
				_add_menu_item("装到背包第%d格 · %s%s" % [i + 1,
					bs.data.weapon.display_name, _build_tag(bs.weapon_build_id)],
					M_ATTACH + _menu_attach_targets.size())
				_menu_attach_targets.append({
					"cell": i, "slot": -1, "build_id": bs.weapon_build_id})
		if _menu_slot >= 0:
			_add_menu_item("卸下", M_UNEQUIP)
		if d.is_container() and side != SIDE_RIGHT:
			_add_menu_item("打开容器", M_OPEN)
		if side == SIDE_PACK and right != null:
			_add_menu_item("存入%s" % _container_stack.data.display_name, M_STORE)
		if side == SIDE_RIGHT and right != null:
			_add_menu_item("取出到背包", M_RETRIEVE)
		if st.count > 1 and side == SIDE_PACK:
			_add_menu_item("拆分（对半）", M_SPLIT)
		if _comp.can_repair(st):
			var quote := _comp.repair_quote(st)
			_add_menu_item("维修（%d）" % int(quote.get("price", 0)), M_REPAIR)
		if side == SIDE_PACK and _comp.can_decompose(st):
			_add_menu_item("分解", M_DECOMPOSE)
	if side == SIDE_PACK:
		if _menu_index >= 0:
			var locked := _comp.backpack.is_locked(_menu_index)
			_add_menu_item("解锁此格" if locked else "锁定此格", M_LOCK)
			_add_menu_item("标记 / 取消标记（N）", M_MARK)
		if st != null and st.data != null and not st.data.sticky and _menu_index >= 0:
			_add_menu_item("丢弃", M_DISCARD)
		if st != null and st.data != null and _menu_index >= 0:
			for i in ItemDefs.QUICK_SLOTS:
				_add_menu_item("放进快捷栏 %d" % (i + 1), M_QUICK + i)


func _add_menu_item(text: String, id: int) -> void:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	InventorySkin.menu_option(b)
	b.add_theme_font_size_override("font_size", 15)
	b.custom_minimum_size = Vector2(0.0, 32.0)
	b.mouse_entered.connect(b.grab_focus)
	b.pressed.connect(func() -> void:
		_on_menu_id(id))
	_menu_box.add_child(b)


func _on_menu_id(id: int) -> void:
	var side := _menu_side
	var index := _menu_index
	var slot := _menu_slot
	var st := _menu_stack
	var f := _menu_fixture
	var search := _menu_search
	var search_cell := _menu_search_cell
	var token := _menu_token
	var key := _menu_key
	_close_menu()
	if id in [M_TAKE, M_TAKE_ALL] and f != null:
		if _search != null and _search.host == f and f.session == token:
			if id == M_TAKE: _take_store([key])
			else: _take_all_search()
		return
	if id in [M_TAKE, M_TAKE_ALL] and search != null:
		if _search == search and search.view_session == token:
			if id == M_TAKE: _take_search_cell(search_cell)
			else: _take_all_search()
		return
	if id == M_MODIFY:
		if st != null and st.data != null and st.data.weapon != null \
				and GunsmithPanel.open_for(st.data.weapon, _comp, st):
			_toggle()
		return
	if id >= M_QUICK:
		_comp.assign_quick(id - M_QUICK, index)
		_refresh()
		return
	if id >= M_ATTACH:
		# BUG-243：菜单项按实际可见枪实例生成，_menu_attach_targets 存的是那把
		# 枪的 weapon_cell 编码；不再把 id - M_ATTACH 当槽位常量。
		var ti := id - M_ATTACH
		if ti >= 0 and ti < _menu_attach_targets.size():
			var target := _menu_attach_targets[ti]
			var cell := int(target.get("cell", -1))
			var tslot := int(target.get("slot", -1))
			# _menu_slot 真正参与定位：右键若点在装备槽的枪上，用它补目标槽口径。
			if slot >= 0 and tslot < 0:
				tslot = slot
			_begin_attach_refresh(index, cell)
			_comp.attach_to_weapon(index, tslot, cell)
			_end_attach_refresh()
		# BUG-242：不整本 _refresh()，装配由 changed 驱动局部刷新。
		return
	if id >= M_EQUIP:
		_comp.equip_cell(index, id - M_EQUIP)
		_refresh()
		return
	match id:
		M_INFO:
			_open_info(st)
		M_USE:
			# BUG.24：纯客户端不本地扣物 / 不本地回血；服务器权威结算后，
			# 同一份 effects 同时落地物品、真实血量和飘字。
			if NetService.of(get_tree()) != null \
					and not NetService.simulates(get_tree()) \
					and _comp.has_method("request_use"):
				_comp.call("request_use", index)
			else:
				if st != null and st.data != null and st.data.use_time > 0.0:
					_comp.begin_use(index)
				else:
					_comp.use_cell(index)
			_refresh()
		M_UNEQUIP:
			_comp.unequip(slot)
			_sel_slot = -1
			_refresh()
		M_OPEN:
			if st != null and st.data != null and st.data.is_container():
				_container_stack = st
				_sel_right = -1
			_refresh()
		M_TAKE:
			_take_search(index)
		M_TAKE_ALL:
			_take_all_search()
		M_STORE:
			_move_between(SIDE_PACK, index, SIDE_RIGHT, _first_free_right())
			_refresh()
		M_RETRIEVE:
			_move_between(SIDE_RIGHT, index, SIDE_PACK, _first_free_pack())
			_refresh()
		M_SPLIT:
			var at := _comp.split_stack(_comp.backpack, index, 0)
			if at >= 0:
				_sel_cell = at
			_refresh()
		M_DISCARD:
			_drop_pack(index)
		M_LOCK:
			var on := _comp.backpack.toggle_lock(index)
			_comp.notice.emit("第 %d 格已%s" % [index + 1, "锁定" if on else "解锁"])
			_refresh()
		M_MARK:
			_comp.mark_cell(index)
			_refresh()
		M_REPAIR:
			if NetService.of(get_tree()) != null \
					and not NetService.simulates(get_tree()) \
					and _comp.has_method("request_repair"):
				_comp.call("request_repair", index, slot)
			elif slot >= 0:
				_comp.repair_equipment(slot)
			else:
				_comp.repair_cell(index)
			_refresh()
		M_DECOMPOSE:
			_comp.decompose_cell(index)
			_sel_cell = -1
			_refresh()
		_:
			pass


func _first_free_right() -> int:
	var inv := _right_inv()
	if inv == null:
		return -1
	for i in inv.cells.size():
		if inv.is_empty_cell(i):
			return i
	return -1


func _first_free_pack() -> int:
	for i in _comp.backpack.cells.size():
		if _comp.backpack.is_empty_cell(i):
			return i
	return -1


func _drop_pack(index: int) -> void:
	var st := _comp.backpack.get_stack(index)
	if st != null and not st.is_empty() and st.data != null \
			and st.data.id == CoreLocatorX.CORE_ID:
		# 核心：纯客户端只上报丢弃意图，绝不本地删格 / 本地生成落地物。
		# 权威侧由 CoreLocator 原子完成「背包删一格 → 落地 WorldItem → 广播」，
		# 全场始终恰好 1 份；客户端镜像等事件回写。
		var core := RustCoreX.first()
		if core != null:
			core.call("request_drop", _comp.get_parent())
		_sel_cell = -1
		_refresh()
		return
	var dropped := _comp.drop_cell(index)
	if dropped != null:
		var p := _comp.get_parent() as Node3D
		var at := p.global_position + Vector3(randf_range(-1.2, 1.2), 0.4, randf_range(-1.2, 1.2)) if p != null else Vector3.ZERO
		WorldItem.spawn(dropped, at)
	_sel_cell = -1
	_refresh()


# ---------------------------------------------------------------- 物品信息弹窗

func _open_info_at(pos: Vector2) -> void:
	var hit := _hit(pos)
	var side := str(hit.get("side", ""))
	if side == SIDE_SLOT:
		_open_info(_comp.equipment.get_stack(int(hit.get("slot", -1))))
		return
	if side == "" or (side == SIDE_RIGHT and _search != null):
		return
	var inv := _inv_of(side)
	if inv == null:
		return
	_open_info(inv.get_stack(int(hit.get("index", -1))))


func _open_info(stack: ItemStack) -> void:
	if stack == null or stack.data == null or stack.is_empty() or _info_box == null:
		return
	_close_menu()
	_hide_tip()
	_clear(_info_box)
	_fill_info(_info_box, stack)
	_info_layer.visible = true
	_info_open_frame = Engine.get_process_frames()


func _close_info() -> void:
	if _info_layer != null:
		_info_layer.visible = false


## 信息窗的内容：图标 + 名字 + 类别品质 + 数量重量价值 + 耐久 + 属性行。
func _fill_info(box: VBoxContainer, stack: ItemStack) -> void:
	var d := stack.data
	var icon := _icon_node(d, 96.0)
	if icon != null:
		box.add_child(icon)
	var name_label := _label(d.display_label(), 21)
	name_label.modulate = d.quality_color()
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(name_label)
	var tag := _label("[%s] %s" % [d.category_name(), d.quality_name()], 15)
	tag.modulate = Color(0.78, 0.82, 0.88)
	box.add_child(tag)
	var line := "数量 %d · 重 %.2f kg · 单价 %d · 共 %d" % [
		stack.count, d.weight_of(stack.count), d.value, d.value_of(stack.count)]
	box.add_child(_label(line, 15))
	if d.max_durability > 0.0:
		var dur := _label("耐久 %.0f / %.0f" % [stack.durability, d.max_durability], 15)
		if stack.durability_loss > 0.0001:
			dur.text = "耐久 %.0f / %.0f（修满上限 %.0f）" % [
				stack.durability, d.max_durability, stack.durability_cap()]
		dur.modulate = Color(0.55, 0.92, 0.55) if stack.durability_ratio() > 0.5 \
			else Color(0.98, 0.62, 0.30)
		box.add_child(dur)
	if d.equip_slot >= 0:
		box.add_child(_label("可装到：%s" % ItemDefs.slot_name(d.equip_slot), 15))
	if d.is_container():
		var cats: Array[String] = []
		for c in d.container_categories:
			cats.append(ItemDefs.category_name(int(c)))
		box.add_child(_label("容器容量 %d 格%s" % [
			d.container_capacity,
			"" if cats.is_empty() else "，只收 " + "、".join(cats)], 15))
	box.add_child(_label("————", 14))
	for l in d.summary_lines():
		var lab := _label(l, 15)
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(lab)
	if box.get_child_count() > 0:
		(box.get_child(0) as Control).queue_redraw()


# ---------------------------------------------------------------- 快捷键（S-07 / S-08）

## L / N / 4~7 作用在"鼠标悬停那一格"上，没悬停就用选中的那一格；
## 右列（容器 / 搜刮）不算（快捷栏只认玩家背包前 4 格）。
func _focus_cell() -> int:
	if _comp == null:
		return -1
	# 滚轮可能在鼠标不动时换掉它底下的格子，按键发生时重新命中。
	if _grid != null and not _grid.visible:
		return -1
	var cell := _cell_at(_mouse)
	if cell >= 0:
		return cell
	return _sel_cell


## L：锁 / 解锁这一格。锁只拦整理，不拦手动搬动（原作 lockedIndexes）。
func _hotkey_lock() -> void:
	var i := _focus_cell()
	if i < 0:
		return
	var on := _comp.backpack.toggle_lock(i)
	_comp.notice.emit("第 %d 格已%s" % [i + 1, "锁定" if on else "解锁"])
	_refresh()


## N：加入 / 移出"想要的"清单（原作 ItemWishlist）。
func _hotkey_mark() -> void:
	var i := _focus_cell()
	if i < 0:
		return
	_comp.mark_cell(i)
	_refresh()


## 4~7：把这一格换到对应快捷栏位（武器不给放）。
func _hotkey_quick(slot: int) -> void:
	var i := _focus_cell()
	if i < 0:
		return
	if _comp.assign_quick(slot, i):
		_refresh()


## 一键存放（S-07）：目标就是右列打开的容器。
func _store_all() -> void:
	if _comp == null:
		return
	if _comp.store_all(_right_inv()) > 0:
		_sel_cell = -1
	_refresh()


## 底部那一行：鼠标指着的东西叫什么、多重、值多少。
func _update_hover_label() -> void:
	if _hover_lab == null:
		return
	_hover_lab.text = _hover_info_line()
	_hover_band.visible = not _hover_lab.text.is_empty()


func _hover_info_line() -> String:
	var hit := _hit(_mouse)
	var side := str(hit.get("side", ""))
	var st: ItemStack = null
	if side == SIDE_SLOT:
		st = _comp.equipment.get_stack(int(hit.get("slot", -1)))
	elif side == SIDE_RIGHT and _search != null:
		var index := int(hit.get("index", -1))
		if _search.is_revealed(index):
			st = _search.slot_stack(index)
	elif side.is_empty():
		if _sel_slot >= 0:
			st = _comp.equipment.get_stack(_sel_slot)
		elif _sel_cell >= 0:
			st = _comp.backpack.get_stack(_sel_cell)
		elif _sel_right >= 0:
			var selected := _inv_of(_selection_side)
			if selected != null:
				st = selected.get_stack(_sel_right)
	else:
		var inv := _inv_of(side)
		if inv != null:
			st = inv.get_stack(int(hit.get("index", -1)))
	if st == null or st.data == null or st.is_empty():
		return ""
	var d := st.data
	var out := "%s" % d.display_label()
	if st.count > 1:
		out += " ×%d" % st.count
	out += " · %.2f kg · %d" % [d.weight_of(st.count), d.value_of(st.count)]
	if d.max_durability > 0.0:
		out += " · 耐久 %.0f / %.0f" % [st.durability, d.max_durability]
	return out


## 拖动时跟着鼠标的那块图标。
func _draw() -> void:
	if _grid_renderer == null or not is_instance_valid(_grid_renderer):
		return
	if _drag_stack == null or _drag_stack.data == null or not visible \
			or (_search != null and _drag_side == SIDE_RIGHT and not _drag_moved):
		_grid_renderer.clear_drag_ghost()
		return
	var d := _drag_stack.data
	# 幽灵与所在容器真实单元格、旋转后的占格一致。
	var fs := _drag_size
	var source_grid := _right_grid if _drag_side == SIDE_RIGHT else _rig_grid if _drag_side == SIDE_RIG else _grid
	var px := _cell_px(source_grid)
	var gap := Vector2(source_grid.get_theme_constant("h_separation"),
		source_grid.get_theme_constant("v_separation"))
	var ghost := Vector2(fs) * px + gap * Vector2(fs - Vector2i.ONE)
	var r := Rect2(_mouse - (_drag_grab * px + _drag_grab.floor() * gap), ghost)
	var label := d.icon_text if d.icon_text != "" \
		else d.display_name.substr(0, mini(2, d.display_name.length()))
	# 后绘制层盖住根 Control：拖动幽灵也交给它，否则会被格子底色吞掉。
	_grid_renderer.set_drag_ghost(_item_tex(d), r, label, _drag_turned)


## 清空一个容器里的控件（连同这一帧已经排队的删除一起，免得数错孩子）。
func _clear(box: Node) -> void:
	if box == null:
		return
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
