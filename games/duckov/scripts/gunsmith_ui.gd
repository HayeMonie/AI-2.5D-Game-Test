extends Control
class_name GunsmithPanel
signal edit_resolved(command: Dictionary, result: Dictionary)
const MedicalInputLock := preload("res://games/duckov/scripts/medical/player_medical_lock.gd")
const FieldVisual := preload("res://games/duckov/scripts/m4_field_visual.gd")
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
const BuildStore := preload("res://games/duckov/scripts/weapon_build_store.gd")
const Gunstxn := preload("res://games/duckov/scripts/gunsmith_transaction.gd")
const PresetStore := preload("res://games/duckov/scripts/gunsmith_preset_store.gd")
const Look := preload("res://games/duckov/scripts/ui/gunsmith_skin.gd")
const HoverCard := preload("res://games/duckov/scripts/ui/item_hover_card.gd")
const ItemCatalog := preload("res://games/duckov/scripts/item_registry.gd")
const Icons := preload("res://games/duckov/scripts/ui/icon_lib.gd")
## 装配式改装界面：左侧筛配件、中央定位挂点、右侧实时比较属性。
##
## 安装只使用背包中实际拥有的配件，不开放采购。槽位仍使用当前项目的
## WeaponDefs.SlotType，数值继续走 GunBuild.resolve()。

static var is_open := false
static var current: GunsmithPanel = null

const SLOT_ORDER := [
	WeaponDefs.SlotType.MUZZLE, WeaponDefs.SlotType.MAGAZINE,
	WeaponDefs.SlotType.GRIP, WeaponDefs.SlotType.SCOPE,
	WeaponDefs.SlotType.STOCK, WeaponDefs.SlotType.TACTICAL,
	WeaponDefs.SlotType.SPECIAL, WeaponDefs.SlotType.MUZZLE_LINK,
] as Array[int]
const KEY_STATS: Array[StringName] = [
	&"damage", &"recoil_v", &"recoil_h", &"scatter_ads", &"ads_time",
	&"ergonomics", &"sound_range", &"capacity",
]
const STATE_INSTALLED := Look.GREEN
const STATE_AVAILABLE := Color(0.94, 0.72, 0.34)
const STATE_ERROR := Color(0.91, 0.43, 0.39)
const INSPECTOR_FONT := 12

var _weapon_data: WeaponData = null
var _build: GunBuild = null
var _inventory: InventoryComponent = null
var _weapon_node: Weapon = null
var _equipped_index := -1
var _slot := -1
## 模块枪当前选中的装配节点 ID；旧平铺枪为空。
var _node := ""
var _search := ""
var _preset_name := ""
var _preview_att: AttachmentData = null
var _fit_hover := false
var _preview_ammo: AmmoData = null
var _advanced_stats := false
var _xray := false
var _busy := false
var _marker_layer: Control = null
var _marker_size := Vector2.ZERO
var _force_marker_refresh := false
var _ghost: MeshInstance3D = null
var _ghost_replaces: Array[Node3D] = []
var _ghost_moves: Dictionary = {}
var _ghost_build: GunBuild
var _body_before_ghost: Mesh
var _camera_row: VBoxContainer = null
var _preset_option: OptionButton = null
var _stats_box: VBoxContainer = null
var _ammo_box: VBoxContainer = null
var _advanced_box: VBoxContainer = null
var _advanced_toggle: Button = null
var _preset_edit: LineEdit = null
var _preset_dialog: ConfirmationDialog = null
var _mount_confirmation: ConfirmationDialog
var _close_button: Button = null
var _header_actions: Array[Button] = []
var _camera_preset := 0
var _layout_root: VBoxContainer = null
var _left_panel: PanelContainer = null
var _right_panel: PanelContainer = null

var _title: Label = null
var _identity: Label = null
var _weight: Label = null
var _notice: Label = null
var _slot_option: OptionButton = null
var _search_edit: LineEdit = null
var _part_box: VBoxContainer = null
var _hint_label: Label = null
var _part_tip: HoverCard = null
var _part_anchor: Control = null

var _preview_vp: SubViewport = null
var _preview_root: Node3D = null
var _preview_model: Node3D = null
var _covered_preview_slots: Dictionary = {}
var _preview_camera: Camera3D = null
var _preview_drag := false
var _preview_yaw := deg_to_rad(90.0)
var _preview_pitch := deg_to_rad(-9.0)
var _preview_distance := 1.15
var _preview_center := Vector3.ZERO
var _preview_zoom := 1.0
var _fit_pending := false
var _fit_busy := false


func setup(weapon: Weapon, inventory: InventoryComponent = null) -> void:
	current = self
	add_to_group(MedicalInputLock.PANEL_GROUP)
	_register_hints()
	build_ui()
	visible = false
	if weapon == null:
		print("[gunsmith] setup: 本机武器尚未就绪，面板空挂载，按 B 时补绑")
		return
	_inventory = inventory if inventory != null else weapon.inventory
	# 联机替身晚到 / defer_loadout 时 get_build() 可能还是 null。信号必须先接上，
	# 否则武器构建随后建好也不会通知面板，按 B 会永远静默无反应。
	_bind_weapon(weapon)
	var b := weapon.get_build()
	# 一条启动诊断：面板是否挂上、开局构建是否就绪（联机替身晚到会是 false）。
	print("[gunsmith] setup: weapon=%s build_ready=%s inv=%s" % [
		weapon != null, b != null and b.data != null, _inventory != null])
	if b == null or b.data == null:
		print("[gunsmith] setup: 构建未就绪，等 weapon_changed 或按 B 补绑")
		return
	# 开局只装填数据不亮面板：_open_build 默认开面板，setup 里必须传 show=false，
	# 否则 is_open 从 boot 起就是 true，UiGuard 会把鼠标→瞄准链路整个冻住。
	_open_build(b.data, b, _inventory, false)


## 把面板挂到一把 Weapon 上：只连一次信号，重复 setup / retarget 不会叠回调。
func _bind_weapon(weapon: Weapon) -> void:
	if weapon == null or not is_instance_valid(weapon):
		return
	_weapon_node = weapon
	if _inventory == null:
		_inventory = weapon.inventory
	if not weapon.weapon_changed.is_connected(_on_weapon_changed):
		weapon.weapon_changed.connect(_on_weapon_changed)
	if not weapon.build_changed.is_connected(_on_build_changed):
		weapon.build_changed.connect(_on_build_changed)


func _on_weapon_changed(nb: GunBuild) -> void:
	if nb == null or nb.data == null:
		return
	_set_target_build(nb)
	_slot = -1
	_node = ""
	_rebuild_preview()
	_refresh()


func _on_build_changed(_nb: GunBuild) -> void:
	_refresh()


## 按 B 时的兜底：setup 当时没数据，或重连换了本机替身，这里重绑当前武器。
func _ensure_build() -> bool:
	if _build != null and _weapon_data != null:
		return true
	var w := _local_weapon()
	if w == null:
		return false
	_bind_weapon(w)
	var b := w.get_build()
	if b == null or b.data == null:
		return false
	if _inventory == null:
		_inventory = w.inventory
	return _open_build(b.data, b, _inventory, false)


func _local_weapon() -> Weapon:
	var tree := get_tree()
	if tree != null:
		for n in tree.get_nodes_in_group(NetDefs.GROUP_LOCAL):
			if n is Player and is_instance_valid(n):
				var w := (n as Player).get_weapon()
				if w != null:
					return w
	if _inventory != null:
		return _inventory.weapon_node()
	return null


func open_data(data: WeaponData, inventory: InventoryComponent, stack: ItemStack = null) -> bool:
	if data == null:
		return false
	var selected_build: GunBuild = _build if _build != null and _build.data == data else null
	_weapon_node = null
	_inventory = inventory
	if inventory != null:
		var wn := inventory.weapon_node()
		if wn != null:
			for i in wn.get_builds().size():
				var idx := int(i)
				var b := wn.get_builds()[idx] as GunBuild
				if b != null and b.data == data and (stack == null or b.build_id == stack.weapon_build_id):
					_weapon_node = wn
					selected_build = b
					break
	if stack != null:
		if stack.data == null or stack.data.weapon != data:
			return false
		if stack.weapon_build_id.is_empty() and not NetService.simulates(get_tree()):
			return false
		selected_build = BuildStore.from_stack(stack)
	return _open_build(data, selected_build, inventory)


## 截图探针用的只读构建访问；外部不能从这里修改面板状态。
func current_build() -> GunBuild:
	return _build


## 探针写入预设名后调用保存，避免依赖私有字段或截图脚本模拟 UI 文本输入。
func set_preset_name(name_value: String) -> void:
	_preset_name = name_value
	if _preset_edit != null:
		_preset_edit.text = name_value


static func open_for(data: WeaponData, inventory: InventoryComponent, stack: ItemStack = null) -> bool:
	if current == null or not is_instance_valid(current):
		push_warning("[gunsmith] 当前场景没有可用的改枪面板")
		return false
	return current.open_data(data, inventory, stack)


## 配装和装备槽必须一起绑定：已装备的枪走 Weapon 的刷新流程，未装备的构建才保留 -1。
func _set_target_build(build: GunBuild) -> void:
	_build = build
	_weapon_data = build.data
	_equipped_index = _weapon_node.get_builds().find(build) if is_instance_valid(_weapon_node) else -1


func _open_build(data: WeaponData, build: GunBuild, inventory: InventoryComponent,
		show := true) -> bool:
	if data == null:
		return false
	_close_mount_confirmation()
	_notify("")
	_set_target_build(build if build != null else WeaponBuildStore.build_for(data))
	if _inventory != null and _inventory != inventory and _inventory.gunsmith_result.is_connected(_on_gunsmith_result):
		_inventory.gunsmith_result.disconnect(_on_gunsmith_result)
	_inventory = inventory
	if _inventory != null and not _inventory.gunsmith_result.is_connected(_on_gunsmith_result):
		_inventory.gunsmith_result.connect(_on_gunsmith_result)
	BuildStore.save(_build)
	_slot = -1
	_node = ""
	_preview_att = null
	_preview_ammo = null
	_search = ""
	_search_edit.text = ""
	visible = show
	is_open = show
	_rebuild_preview()
	_refresh()
	return true


func close() -> void:
	visible = false
	is_open = false
	_close_mount_confirmation()
	_preset_dialog.hide()
	_part_tip.hide()
	_preview_drag = false
	_preview_att = null
	_preview_ammo = null
	_clear_ghost()


func close_for_medical() -> void:
	close()


func _register_hints() -> void:
	HintBroker.register(&"gunsmith", HintBroker.Prio.CONTEXT, &"bench", [
		"点挂点或槽位 选位置", "悬停配件 看预览", "点配件 装上",
		"拖动预览 旋转", "滚轮 缩放", "动态键位 关闭"])
	HintBroker.register(&"gunsmith", HintBroker.Prio.TUTORIAL, &"bench", [
		"只有背包里的配件可以装上", "不兼容件会显示原因",
		"卸下配件会放回背包", "预设应用失败会整体回滚"])


func _process(_delta: float) -> void:
	if visible:
		if _part_tip != null and _part_tip.visible:
			_place_part_tip()
		if _fit_pending:
			_fit_preview()
		_update_markers()
	_sync_hint_band()


func _sync_hint_band() -> void:
	if _hint_label == null:
		return
	if not visible:
		_hint_label.visible = false
		HintBroker.clear_note(&"gunsmith.band")
		return
	var s := HintBroker.text(&"bench", maxf(size.x - 56.0, 0.0))
	_hint_label.text = s
	_hint_label.visible = s != ""
	if s == "":
		HintBroker.clear_note(&"gunsmith.band")
	else:
		var g := _hint_label.get_global_rect()
		HintBroker.note(&"gunsmith.band",
			Rect2(g.position.x, g.position.y, HintBroker.measure(s), g.size.y))


func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	DuckovSkin.apply(self)
	var backdrop := Look.image(Look.BACKGROUND)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	_layout_root = VBoxContainer.new()
	_layout_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layout_root.add_theme_constant_override("separation", 10)
	add_child(_layout_root)
	_build_header()

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	_layout_root.add_child(body)

	_left_panel = PanelContainer.new()
	body.add_child(_left_panel)
	var left := _column(_left_panel, Look.PANEL_LEFT, "配件列表")
	_search_edit = LineEdit.new()
	_search_edit.name = "BagPartSearch"
	_search_edit.placeholder_text = "搜索配件"
	_search_edit.tooltip_text = "按名称或 ID 筛选当前挂点的配件"
	_search_edit.clear_button_enabled = true
	_search_edit.custom_minimum_size.y = 34.0
	Look.edit_skin(_search_edit)
	_search_edit.text_changed.connect(func(t: String) -> void:
		_search = t.strip_edges()
		_part_tip.hide()
		_fill_parts())
	left.add_child(_search_edit)
	_slot_option = OptionButton.new()
	_slot_option.name = "AssemblySlot"
	_slot_option.custom_minimum_size.y = 30.0
	Look.option_skin(_slot_option)
	_slot_option.tooltip_text = "选择装配位置，也可直接点中央武器周围的挂点"
	_slot_option.item_selected.connect(_on_slot_selected)
	left.add_child(_slot_option)
	_part_box = _scroll_area(left)

	_build_work_area(body)
	_right_panel = PanelContainer.new()
	body.add_child(_right_panel)
	var right := _column(_right_panel, Look.PANEL_RIGHT, "详细信息", 19)
	_build_inspector(right)
	_build_footer()
	_build_part_tip()
	resized.connect(_layout_bench)
	_layout_bench()


func _build_header() -> void:
	var head := HBoxContainer.new()
	head.name = "BenchHeader"
	head.add_theme_constant_override("separation", 8)
	_layout_root.add_child(head)

	var identity_box := VBoxContainer.new()
	identity_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	identity_box.add_theme_constant_override("separation", 2)
	head.add_child(identity_box)
	var primary := HBoxContainer.new()
	primary.add_theme_constant_override("separation", 10)
	identity_box.add_child(primary)
	_title = _label("改枪台", 34)
	_title.modulate = Look.GREEN
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	primary.add_child(_title)
	_weight = _label("", 16)
	_weight.modulate = Look.DIM
	_weight.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	primary.add_child(_weight)
	_identity = _label("未选择武器", 15)
	_identity.modulate = Look.DIM
	_identity.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	identity_box.add_child(_identity)

	_preset_option = OptionButton.new()
	_preset_option.name = "WeaponPresets"
	_preset_option.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_preset_option.add_item("预设")
	_preset_option.item_selected.connect(_on_preset_selected)
	Look.option_skin(_preset_option)
	head.add_child(_preset_option)
	var save_preset := _button("保存", _open_preset_dialog)
	save_preset.name = "SavePreset"
	Look.button_skin(save_preset, true)
	var apply_preset := _button("应用", func() -> void: _apply_selected_preset())
	apply_preset.name = "ApplyPreset"
	_close_button = _button("关闭", _toggle)
	_close_button.name = "CloseBench"
	_header_actions = [save_preset, apply_preset, _close_button]
	for button in _header_actions:
		button.custom_minimum_size = Vector2(84.0, 36.0)
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(button)

	_preset_dialog = ConfirmationDialog.new()
	_preset_dialog.title = "保存武器预设"
	_preset_dialog.ok_button_text = "保存"
	_preset_dialog.cancel_button_text = "取消"
	_preset_dialog.min_size = Vector2i(340, 104)
	_preset_dialog.confirmed.connect(func() -> void: _save_preset())
	add_child(_preset_dialog)
	_preset_edit = LineEdit.new()
	_preset_edit.placeholder_text = "预设名称"
	_preset_edit.custom_minimum_size = Vector2(280.0, 34.0)
	_preset_edit.text_changed.connect(func(t: String) -> void: _preset_name = t)
	Look.edit_skin(_preset_edit)
	_preset_dialog.add_child(_preset_edit)
	_preset_dialog.register_text_enter(_preset_edit)


func _open_preset_dialog() -> void:
	if _build == null:
		return
	_preset_dialog.popup_centered()
	_preset_edit.grab_focus()
	_preset_edit.select_all()


func _build_work_area(body: HBoxContainer) -> void:
	var preview_wrap := Control.new()
	preview_wrap.name = "WorkbenchCanvas"
	preview_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_wrap.clip_contents = true
	body.add_child(preview_wrap)
	var viewport_container := SubViewportContainer.new()
	viewport_container.stretch = true
	viewport_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	viewport_container.clip_contents = true
	viewport_container.mouse_filter = Control.MOUSE_FILTER_STOP
	viewport_container.gui_input.connect(_on_preview_input)
	viewport_container.resized.connect(func() -> void: call_deferred("_fit_preview"))
	preview_wrap.add_child(viewport_container)
	_build_preview(viewport_container)
	_marker_layer = Control.new()
	_marker_layer.name = "AssemblyMarkers"
	_marker_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_marker_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_wrap.add_child(_marker_layer)

	_camera_row = VBoxContainer.new()
	_camera_row.name = "CameraModes"
	_camera_row.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_camera_row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_camera_row.position.x = 4.0
	_camera_row.offset_bottom = -8.0
	_camera_row.add_theme_constant_override("separation", 2)
	_camera_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_wrap.add_child(_camera_row)
	var camera_labels := ["全枪", "侧视", "顶视", "枪口", "X-RAY"]
	for i in camera_labels.size():
		var b := _button(camera_labels[i], func() -> void: _set_camera_preset(i))
		b.custom_minimum_size = Vector2(77.0, 26.0)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.set_pressed_no_signal(i == 0)
		b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		b.add_theme_stylebox_override("pressed", Look.plate(Look.PRESET_HOVER, Vector2(4.0, 0.0), 6))
		_camera_row.add_child(b)


func _build_inspector(parent: VBoxContainer) -> void:
	var info := _scroll_area(parent)
	_add_section(info, "属性")
	_stats_box = VBoxContainer.new()
	_stats_box.add_theme_constant_override("separation", 3)
	info.add_child(_stats_box)
	_advanced_toggle = _button("高级属性", func() -> void:
		_advanced_stats = not _advanced_stats
		_fill_stats())
	_advanced_toggle.custom_minimum_size.y = 25.0
	_advanced_toggle.add_theme_font_size_override("font_size", INSPECTOR_FONT)
	for state in ["normal", "pressed", "hover"]:
		_advanced_toggle.add_theme_stylebox_override(state, Look.plate(Look.SECTION))
	info.add_child(_advanced_toggle)
	_advanced_box = VBoxContainer.new()
	info.add_child(_advanced_box)
	_add_section(info, "弹药与状态")
	_ammo_box = VBoxContainer.new()
	info.add_child(_ammo_box)


func _build_footer() -> void:
	var bottom := HBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom.add_theme_constant_override("separation", 20)
	_layout_root.add_child(bottom)
	for t in ["检视", "重置相机"]:
		var b := _button(t, _tool_action.bind(t))
		b.custom_minimum_size = Vector2(132.0, 36.0)
		bottom.add_child(b)
	_notice = _label("", 14)
	_notice.name = "AssemblyNotice"
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_notice.modulate = STATE_AVAILABLE
	_notice.custom_minimum_size.y = 21.0
	_layout_root.add_child(_notice)
	_hint_label = _label("", 14)
	_hint_label.name = "BenchHintBand"
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.modulate = Look.DIM
	_hint_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint_label.custom_minimum_size.y = 21.0
	_layout_root.add_child(_hint_label)


func _build_part_tip() -> void:
	_part_tip = HoverCard.new()
	_part_tip.name = "PartPreview"
	add_child(_part_tip)
	_part_tip.hide()


func _layout_bench() -> void:
	if _layout_root == null or _left_panel == null or _right_panel == null:
		return
	var inset_x := clampf(size.x * 0.016, 12.0, 36.0)
	var inset_y := clampf(size.y * 0.040, 15.0, 44.0)
	_layout_root.offset_left = inset_x
	_layout_root.offset_right = -inset_x
	_layout_root.offset_top = inset_y
	_layout_root.offset_bottom = -inset_y
	var side := clampf(size.x * 0.175, 170.0, 336.0)
	_left_panel.custom_minimum_size.x = side
	_right_panel.custom_minimum_size.x = maxf(222.0, side)
	var presets_w := clampf(size.x * 0.13, 126.0, 250.0)
	var action_w := clampf(size.x * 0.086, 78.0, 164.0)
	_preset_option.custom_minimum_size = Vector2(presets_w, 36.0)
	for button in _header_actions:
		button.custom_minimum_size.x = action_w
	var font_size := roundi(clampf(size.x * 0.018, 20.0, 34.0))
	_title.add_theme_font_size_override("font_size", font_size)
	var text_w := _title.get_theme_font("font").get_string_size(_title.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var title_limit := size.x - (inset_x * 2.0 + presets_w + _header_actions.size() * action_w
		+ _weight.get_minimum_size().x + 48.0)
	_title.custom_minimum_size.x = minf(ceilf(text_w) + 2.0, maxf(72.0, title_limit))
	_force_marker_refresh = true


func _column(panel: PanelContainer, texture: Texture2D, title: String, title_px := 22) -> VBoxContainer:
	panel.add_theme_stylebox_override("panel", Look.plate(texture, Vector2(11.0, 16.0)))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 5)
	panel.add_child(wrap)
	var title_plate := PanelContainer.new()
	title_plate.custom_minimum_size.y = 39.0
	title_plate.add_theme_stylebox_override("panel", Look.plate(Look.PANEL_TITLE, Vector2(8.0, 2.0), 8))
	wrap.add_child(title_plate)
	var heading := _label(title, title_px)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading.modulate = Look.GREEN
	title_plate.add_child(heading)
	return wrap


func _add_section(parent: Node, title: String) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Look.plate(Look.SECTION))
	panel.custom_minimum_size.y = 25.0
	parent.add_child(panel)
	var text := _label(title, 13)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(text)


func _scroll_area(parent: Node) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	scroll.get_v_scroll_bar().add_theme_stylebox_override("scroll",
		Look.flat(Color(0.54, 0.60, 0.66, 0.18), Color.TRANSPARENT, Vector2(1.5, 0.0)))
	scroll.get_v_scroll_bar().add_theme_stylebox_override("grabber",
		Look.flat(Color(0.68, 0.73, 0.74), Color.TRANSPARENT, Vector2(1.5, 0.0)))
	parent.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	scroll.add_child(box)
	return box


func _build_preview(container: Control) -> void:
	_preview_vp = SubViewport.new()
	_preview_vp.own_world_3d = true
	_preview_vp.transparent_bg = true
	_preview_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_preview_vp.msaa_3d = Viewport.MSAA_2X
	container.add_child(_preview_vp)

	var world := Node3D.new()
	_preview_vp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.075, 0.085, 0.105, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.65, 0.70, 0.78)
	env.ambient_light_energy = 1.0
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	world.add_child(world_env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 38.0, 0.0)
	key.light_energy = 2.0
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-14.0, -132.0, 0.0)
	fill.light_energy = 0.75
	fill.light_color = Color(0.70, 0.80, 1.0)
	world.add_child(fill)

	_preview_root = Node3D.new()
	world.add_child(_preview_root)
	_preview_model = Node3D.new()
	_preview_root.add_child(_preview_model)
	_preview_camera = Camera3D.new()
	_preview_camera.fov = 35.0
	_preview_camera.near = 0.01
	_preview_camera.far = 20.0
	_preview_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	world.add_child(_preview_camera)
	_update_preview_camera()


func _on_preview_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_preview_drag = mb.pressed
		elif mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var factor := 1.0 / 1.12 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.12
			_preview_zoom = clampf(_preview_zoom * factor, 0.55, 2.4)
			_fit_preview()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _preview_drag:
		var mm := event as InputEventMouseMotion
		_preview_yaw += mm.relative.x * 0.0085
		_preview_pitch = clampf(_preview_pitch - mm.relative.y * 0.0075, -1.15, 1.15)
		_fit_preview()
		_force_marker_refresh = true
		get_viewport().set_input_as_handled()


func _update_preview_camera() -> void:
	if _preview_camera == null:
		return
	var dir := Vector3(
		sin(_preview_yaw) * cos(_preview_pitch),
		sin(_preview_pitch),
		cos(_preview_yaw) * cos(_preview_pitch))
	_preview_camera.position = _preview_center + dir * _preview_distance
	if _preview_camera.is_inside_tree():
		_preview_camera.look_at(_preview_center, Vector3.UP)


func _ui_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.31, 0.32, 0.35)
	m.metallic = 0.50
	m.roughness = 0.46
	if _xray:
		m.albedo_color = Color(0.10, 0.28, 0.32, 0.38)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


func _set_camera_preset(index: int) -> void:
	if index == 4:
		_xray = not _xray
		_rebuild_preview()
	else:
		_camera_preset = index
		_preview_zoom = 1.0
		match index:
			0:
				_preview_yaw = deg_to_rad(90.0)
				_preview_pitch = deg_to_rad(-8.0)
			1:
				_preview_yaw = deg_to_rad(90.0)
				_preview_pitch = 0.0
			2:
				_preview_yaw = deg_to_rad(0.0)
				_preview_pitch = deg_to_rad(-72.0)
			3:
				_preview_yaw = deg_to_rad(90.0)
				_preview_pitch = deg_to_rad(-4.0)
		_fit_preview()
	for i in _camera_row.get_child_count():
		var b := _camera_row.get_child(i) as Button
		if b != null:
			b.set_pressed_no_signal(_xray if i == 4 else i == _camera_preset)


func _tool_action(label: String) -> void:
	match label:
		"检视":
			_preview_yaw += deg_to_rad(35.0)
			_fit_preview()
		"重置相机":
			_xray = false
			_set_camera_preset(0)
			_rebuild_preview()
		"卸下":
			_detach()
		"关闭":
			_toggle()


func _rebuild_preview() -> void:
	_fit_hover = false
	_covered_preview_slots.clear()
	if _preview_model == null:
		return
	_clear_ghost()
	for c in _preview_model.get_children():
		_preview_model.remove_child(c)
		c.queue_free()
	if _weapon_data == null:
		return
	if _weapon_data.workbench_visual != null and _weapon_data.workbench_visual.has_method("draw"):
		_covered_preview_slots = _weapon_data.workbench_visual.draw(_preview_model, _build, _ui_material() if _xray else null)
	elif _weapon_data.field_visual != null:
		FieldVisual.append_workbench(_preview_model, _weapon_data.field_visual, _build, _ui_material() if _xray else null)
	elif _weapon_data.weapon_mesh != null:
		var base := MeshInstance3D.new()
		base.name = "WeaponBase"
		base.mesh = Exterior.body_mesh(_weapon_data, _build)
		base.position = _weapon_data.mesh_position
		base.rotation_degrees = _weapon_data.mesh_rotation_degrees
		base.scale = Vector3.ONE * _weapon_data.mesh_scale
		base.material_override = _ui_material() if _xray or _weapon_data.field_motion_asset.is_empty() else null
		_preview_model.add_child(base)
		if _weapon_data.base_detail_mesh != null:
			var extra := MeshInstance3D.new()
			extra.name = "BaseDetail"
			extra.mesh = _weapon_data.base_detail_mesh
			var base_basis := Basis.from_euler(Vector3(
				deg_to_rad(_weapon_data.mesh_rotation_degrees.x),
				deg_to_rad(_weapon_data.mesh_rotation_degrees.y),
				deg_to_rad(_weapon_data.mesh_rotation_degrees.z))).scaled(
					Vector3.ONE * _weapon_data.mesh_scale)
			extra.transform = Transform3D(base_basis,
				_weapon_data.mesh_position) * _weapon_data.base_detail_transform
			extra.material_override = _ui_material()
			_preview_model.add_child(extra)
	else:
		var ghost := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.72, 0.08, 0.18)
		ghost.mesh = box
		ghost.material_override = _ui_material()
		_preview_model.add_child(ghost)
	if _build == null:
		return
	if _build.assembly != null:
		_rebuild_preview_modular()
		return
	for slot in _build.attachments:
		if _covered_preview_slots.has(int(slot)):continue
		var att := _build.attachments[slot] as AttachmentData
		if att == null: continue
		if MountFit.managed(_build):
			var fitted := MountFit.part_view(_build, att, _ui_material() if _xray else null)
			if fitted != null:
				_preview_model.add_child(fitted)
			continue
		var view := Exterior.part(att,_weapon_data,_weapon_data.get_socket(int(slot)),"",_ui_material() if _xray else null)
		if view != null:
			view.set_meta("preview_mount", str(slot))
			_preview_model.add_child(view)
			continue
		if not Exterior.entry(att.id).is_empty(): continue
		if _weapon_data.field_visual != null and FieldVisual.owns_attachment_mesh(int(slot), att):
			continue
		if att == null or att.mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = att.id
		mi.mesh = att.mesh
		mi.transform = att.mount_transform(_weapon_data.get_socket(int(slot)))
		mi.set_meta("preview_mount", str(slot))
		mi.material_override = _ui_material()
		_preview_model.add_child(mi)
	_fit_preview()
	_update_markers()


## 模块枪预览：机匣是最上面的 WeaponBase，其余按装配树一层层挂。
func _rebuild_preview_modular() -> void:
	var profile := _build.assembly
	if profile.validate_dependencies:
		# The field visual tags built-in shells by legacy slot; node previews use node IDs.
		for node in profile.nodes:
			if node.legacy_slot < 0:
				continue
			for child in _preview_model.get_children():
				if str(child.get_meta("preview_mount", "")) == str(node.legacy_slot):
					child.set_meta("preview_mount", node.id)
	for node in profile.ordered_nodes():
		if _covered_preview_slots.has(node.id) or _covered_preview_slots.has(int(node.legacy_slot)):continue
		var att := _build.get_node_part(node.id)
		if att == null: continue
		var view := Exterior.part(att,_weapon_data,_build.get_node_socket(node.id),node.id,_ui_material() if _xray else null)
		if view != null:
			view.set_meta("preview_mount", node.id)
			_preview_model.add_child(view)
			continue
		if not Exterior.entry(att.id).is_empty() or att.mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = att.id
		mi.mesh = att.mesh
		mi.transform = _build.get_part_transform(node.id)
		mi.set_meta("preview_mount", node.id)
		mi.material_override = self._ui_material() if _xray \
			else _part_ui_material(att)
		_preview_model.add_child(mi)
	_fit_preview()
	_update_markers()


## 台面预览比世界内稍亮一档，木质/聚合物仍能区分，但不会黑成一团。
func _part_ui_material(att: AttachmentData) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	var base := att.icon_color.lightened(0.28)
	m.albedo_color = base
	var warm := base.r > base.g + 0.05
	m.metallic = 0.12 if warm else 0.55
	m.roughness = 0.70 if warm else 0.45
	return m


func _fit_preview() -> void:
	if _preview_model == null or _preview_camera == null:
		return
	# _update_preview_camera() 是本函数的唯一下游步骤，这里加轻量防重入锁，
	# 避免相机更新再次触发取景造成相互递归。
	if _fit_busy:
		return
	_fit_busy = true
	# 3D 画布和相机可能比模型晚一帧入树；首次取景不足时下一帧重算。
	if not _preview_camera.is_inside_tree() or not _preview_model.is_inside_tree():
		_fit_pending = true
		_fit_busy = false
		return
	var viewport_w := 600.0 if _preview_vp == null else float(_preview_vp.size.x)
	var viewport_h := 460.0 if _preview_vp == null else float(_preview_vp.size.y)
	if viewport_w < 2.0 or viewport_h < 2.0:
		_fit_pending = true
		_fit_busy = false
		return
	# 相机空间：+Z 朝屏幕内，中心作为 look_at 目标。旋转顺序与相机一致，
	# 避免把枪身长轴当成侧面深度，导致相机离得太近、模型被画布裁断。
	# look_at 的相机局部 +Z 指向相机位置，X 轴旋转的符号与位置公式相反。
	var cam_basis := Basis.from_euler(Vector3(-_preview_pitch, _preview_yaw, 0.0))
	var model_global := _preview_model.global_transform
	var right := cam_basis.x.normalized()
	var up := cam_basis.y.normalized()
	var forward := cam_basis.z.normalized()
	var bounds := AABB()
	var first := true
	for c in _preview_model.get_children():
		var mi := c as MeshInstance3D
		if mi == null or not mi.visible:
			continue
		for corner in _aabb_corners(mi.get_aabb()):
			var world := model_global * mi.transform * corner
			var p := Vector3(world.dot(right), world.dot(up), world.dot(forward))
			if first:
				bounds = AABB(p, Vector3.ZERO)
				first = false
			else:
				bounds = bounds.expand(p)
	if first:
		_fit_busy = false
		return
	var half_width := bounds.size.x * 0.5
	var half_height := bounds.size.y * 0.5
	if half_width < 0.0001 or half_height < 0.0001:
		_fit_pending = true
		_fit_busy = false
		return
	var center_in_cam := bounds.get_center()
	_preview_center = right * center_in_cam.x + up * center_in_cam.y \
		+ forward * center_in_cam.z
	var fov_rad := deg_to_rad(_preview_camera.fov)
	var tan_half_fov := tan(fov_rad * 0.5)
	var aspect := maxf(viewport_w / maxf(viewport_h, 1.0), 0.5)
	# 用每个包围盒角的真实投影深度求距离；角点越靠近相机越容易出画。
	var distance := 0.0
	for corner in _aabb_corners(bounds):
		var x := absf(corner.x - center_in_cam.x)
		var y := absf(corner.y - center_in_cam.y)
		var z := corner.z - center_in_cam.z
		var horizontal := z + x / maxf(tan_half_fov * aspect, 0.001)
		var vertical := z + y / maxf(tan_half_fov, 0.001)
		distance = maxf(distance, maxf(horizontal, vertical))
	var preset_factor := 0.82 if _camera_preset == 3 else 1.0
	_preview_distance = clampf(distance * 1.12 * 1.10 * _preview_zoom * preset_factor,
		0.75, 6.0)
	_fit_pending = false
	_update_preview_camera()
	_marker_size = Vector2.ZERO
	_force_marker_refresh = true
	_fit_busy = false


## 返回所有枪身/配件网格角点在 3D 画布里的投影边界，供自动门禁检查裁切。
func preview_fit_debug() -> Dictionary:
	if _preview_vp == null or _preview_model == null or _preview_camera == null:
		return {"ok": false, "reason": "preview_not_ready"}
	var vp_size := Vector2(_preview_vp.size)
	if vp_size.x < 2.0 or vp_size.y < 2.0:
		return {"ok": false, "reason": "viewport_too_small"}
	var marker_size := Vector2(_marker_layer.size) if _marker_layer != null else Vector2.ZERO
	var container := _preview_vp.get_parent() as SubViewportContainer
	var container_size := container.size if container != null else Vector2.ZERO
	var viewport_container_rect := container.get_global_rect() if container != null \
		else Rect2()
	var marker_rect := _marker_layer.get_global_rect() if _marker_layer != null \
		else Rect2()
	var model_global := _preview_model.global_transform
	var min_x := INF
	var max_x := -INF
	var min_y := INF
	var max_y := -INF
	var corners := 0
	var behind := 0
	for c in _preview_model.get_children():
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		var mesh_xf := model_global * mi.transform
		for corner in _aabb_corners(mi.get_aabb()):
			var world_point := mesh_xf * corner
			if _preview_camera.is_position_behind(world_point):
				behind += 1
			var screen := _preview_camera.unproject_position(world_point)
			min_x = minf(min_x, screen.x)
			max_x = maxf(max_x, screen.x)
			min_y = minf(min_y, screen.y)
			max_y = maxf(max_y, screen.y)
			corners += 1
	if corners < 8:
		return {"ok": false, "reason": "no_mesh_corners", "corners": corners}
	var margin := 2.0
	var ok := behind == 0 and min_x >= -margin and min_y >= -margin \
		and max_x <= vp_size.x + margin and max_y <= vp_size.y + margin
	return {
		"ok": ok, "reason": "ok" if ok else "outside_canvas",
		"viewport": [vp_size.x, vp_size.y],
		"container": [container_size.x, container_size.y],
		"container_rect": [viewport_container_rect.position.x,
			viewport_container_rect.position.y, viewport_container_rect.size.x,
			viewport_container_rect.size.y],
		"marker": [marker_size.x, marker_size.y],
		"marker_rect": [marker_rect.position.x, marker_rect.position.y,
			marker_rect.size.x, marker_rect.size.y],
		"panel_scale": scale.x,
		"camera": [_preview_camera.global_position.x,
			_preview_camera.global_position.y, _preview_camera.global_position.z],
		"center": [_preview_center.x, _preview_center.y, _preview_center.z],
		"camera_basis": [_preview_camera.global_transform.basis.x.x,
			_preview_camera.global_transform.basis.y.y,
			_preview_camera.global_transform.basis.z.z],
		"bounds": [min_x, min_y, max_x, max_y],
		"behind": behind, "corners": corners,
		"yaw": _preview_yaw, "pitch": _preview_pitch,
		"distance": _preview_distance, "zoom": _preview_zoom,
	}


func _clear_ghost() -> void:
	if _body_before_ghost != null and _preview_model != null:
		var base := _preview_model.get_node_or_null("WeaponBase") as MeshInstance3D
		if base != null:
			base.mesh = _body_before_ghost
	_body_before_ghost = null
	for previous in _ghost_replaces:
		if is_instance_valid(previous):
			previous.show()
	_ghost_replaces.clear()
	for moved in _ghost_moves:
		if is_instance_valid(moved):
			moved.transform = _ghost_moves[moved]
	_ghost_moves.clear()
	if _ghost != null and is_instance_valid(_ghost):
		if _ghost.get_parent() != null:
			_ghost.get_parent().remove_child(_ghost)
		_ghost.queue_free()
	_ghost = null
	if _ghost_build != null:
		_ghost_build = null
		_force_marker_refresh = true
		_update_markers()
	if _notice != null and _notice.text.begins_with("预览 · "):
		_notify("")


func _show_ghost(att: AttachmentData, slot: int) -> void:
	if _preview_att == att and _ghost != null and is_instance_valid(_ghost):
		return
	_clear_ghost()
	_preview_att = att
	if att == null or _weapon_data == null or _preview_model == null:
		_fill_stats()
		return
	if MountFit.managed(_build):
		var fit_build := _build.duplicate_for_edit()
		if fit_build.attach(att):
			var previous := _build
			_build = fit_build
			_rebuild_preview()
			_build = previous
			_preview_att = att
			# The projected configuration may include a different body mesh.
			# Restore the actual build when pointer or keyboard focus leaves.
			_fit_hover = true
		_fill_stats()
		return
	var art := _weapon_data.workbench_visual
	if art != null and art.has_method("part_view"):
		var view: MeshInstance3D = art.part_view(_weapon_data,slot,att)
		if view != null and view.get_meta(&"warducks_rendered_id","") == att.id:
			var material := StandardMaterial3D.new()
			material.albedo_color = Color(.25,.90,.72,.53)
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			view.material_override = material
			for child in _preview_model.get_children():
				if child.visible and child.get_meta("preview_mount", "") == str(slot):
					child.hide()
					_ghost_replaces.append(child)
			_preview_model.add_child(view)
			_ghost = view
		elif view != null:
			view.free()
		_fill_stats()
		return
	if _candidate_exterior(att,_weapon_data.get_socket(slot),""):
		return
	var variant_id := FieldVisual.preview_variant_id(slot, att) if _weapon_data.field_visual != null else ""
	var variant_mesh := _preview_model.get_node_or_null(NodePath(variant_id)) as MeshInstance3D if variant_id != "" else null
	if variant_mesh == null and att.mesh == null:
		_fill_stats()
		return
	_ghost = MeshInstance3D.new()
	_ghost.name = "GunsmithGhost"
	_ghost.mesh = variant_mesh.mesh if variant_mesh != null else att.mesh
	_ghost.transform = variant_mesh.transform if variant_mesh != null else att.mount_transform(_weapon_data.get_socket(slot))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.90, 0.72, 0.42)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost.material_override = mat
	_preview_model.add_child(_ghost)
	_fill_stats()


func _clear_preview(_att: AttachmentData = null) -> void:
	_part_tip.hide()
	if _fit_hover:
		_rebuild_preview()
	if _preview_att == null and _ghost == null:
		return
	_clear_ghost()
	_preview_att = null
	_fill_stats()


func _update_markers() -> void:
	if not visible or _marker_layer == null or _preview_camera == null or _weapon_data == null \
			or _preview_model == null or not _preview_camera.is_inside_tree():
		return
	var vp_size := _marker_layer.size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return
	if not _force_marker_refresh and vp_size.is_equal_approx(_marker_size):
		return
	_marker_size = vp_size
	_force_marker_refresh = false
	_clear(_marker_layer)
	var occupied: Array[Rect2] = []
	if _is_modular():
		_markers_modular(vp_size, occupied)
		return
	for slot in _weapon_data.get_slots():
		var normal := Vector2(0.48, 0.17)
		match slot:
			WeaponDefs.SlotType.MUZZLE:
				normal = Vector2(0.09, 0.23)
			WeaponDefs.SlotType.MUZZLE_LINK:
				normal = Vector2(0.13, 0.71)
			WeaponDefs.SlotType.GRIP:
				normal = Vector2(0.28, 0.74)
			WeaponDefs.SlotType.MAGAZINE:
				normal = Vector2(0.49, 0.83)
			WeaponDefs.SlotType.SCOPE:
				normal = Vector2(0.55, 0.14)
			WeaponDefs.SlotType.STOCK:
				normal = Vector2(0.91, 0.78)
			WeaponDefs.SlotType.TACTICAL:
				normal = Vector2(0.27, 0.12)
			WeaponDefs.SlotType.SPECIAL:
				normal = Vector2(0.74, 0.20)
		var anchor := Exterior.marker_point(_weapon_data.field_visual, slot, _weapon_data.get_socket(slot).origin)
		if _weapon_data.workbench_visual != null and _weapon_data.workbench_visual.has_method("marker_for_slot") \
				and (slot in [WeaponDefs.SlotType.MUZZLE, WeaponDefs.SlotType.MUZZLE_LINK] or _weapon_data.workbench_visual.has_method("part_view")):
			anchor = _weapon_data.workbench_visual.marker_for_slot(slot,anchor)
		_add_marker("SlotMarker%d" % slot, _flat_slot_label(slot),
			_build.get_attachment(slot), _slot == slot,
			anchor, normal, vp_size, occupied,
			_choose_slot.bind(slot, ""))


## 机匣和转接接口仍可在配件栏选择；画布只标常用挂点。
const MARKER_ANCHORS := {
	"muzzle": Vector2(0.08, 0.23), "barrel": Vector2(0.29, 0.14),
	"optic": Vector2(0.65, 0.11), "handguard": Vector2(0.28, 0.73),
	"magazine": Vector2(0.49, 0.84), "grip": Vector2(0.68, 0.81),
	"stock": Vector2(0.92, 0.75),
	"foregrip": Vector2(0.32, 0.86), "tactical": Vector2(0.49, 0.17),
	"rail_bottom": Vector2(0.15, 0.65), "rail_side": Vector2(0.45, 0.10),
}


func _markers_modular(vp_size: Vector2, occupied: Array[Rect2]) -> void:
	var shown := _ghost_build if _ghost_build != null else _build
	for id: String in MARKER_ANCHORS:
		var node := _build.assembly.node(id)
		if node == null:
			continue
		var socket := shown.get_node_socket(node.id)
		var part := shown.get_node_part(node.id)
		var anchor := socket.origin
		if part != null and part.mesh != null and (not shown.assembly.validate_dependencies \
				or id in ["barrel", "handguard"]):
			anchor = socket * part.mesh.get_aabb().get_center()
		if id == "magazine" and shown.assembly.validate_dependencies:
			anchor = Exterior.marker_point(_weapon_data.field_visual, WeaponDefs.SlotType.MAGAZINE, anchor)
		var label := node.display_name
		if shown.assembly.validate_dependencies and not shown.node_ready(id):
			label += " · 锁定"
		_add_marker("NodeMarker_%s" % id, label, part, _node == id,
			anchor, MARKER_ANCHORS[id], vp_size, occupied,
			_choose_slot.bind(node.legacy_slot, node.id))


func _add_marker(node_name: String, label: String, part: AttachmentData, selected: bool,
		point: Vector3, lane: Vector2, vp_size: Vector2, occupied: Array[Rect2],
		on_pressed: Callable) -> void:
	var world := _preview_model.to_global(point)
	var screen := _preview_camera.unproject_position(world)
	if _preview_camera.is_position_behind(world) \
			or not Rect2(Vector2.ZERO, vp_size).grow(12.0).has_point(screen):
		return
	var edge := clampf(minf(vp_size.x * 0.084, vp_size.y * 0.14), 44.0, 98.0)
	var height := edge + 21.0
	var ideal_x := vp_size.x * lane.x - edge * 0.5
	var top := clampf(vp_size.y * lane.y - height * 0.5, 4.0, vp_size.y - height - 5.0)
	var limit := maxf(vp_size.x - edge - 5.0, 5.0)
	var spot := Rect2(Vector2(clampf(ideal_x, 5.0, limit), top), Vector2(edge, height))
	for step in range(1, 10):
		if not occupied.any(func(box: Rect2) -> bool: return box.grow(4.0).intersects(spot)):
			break
		var sign_x := 1.0 if step % 2 == 1 else -1.0
		spot.position.x = clampf(ideal_x + sign_x * ceilf(step * 0.5) * (edge + 6.0), 5.0, limit)
	if occupied.any(func(box: Rect2) -> bool: return box.grow(4.0).intersects(spot)):
		return
	occupied.append(spot)
	var marker := Button.new()
	marker.name = node_name
	marker.accessibility_name = label
	marker.tooltip_text = "%s · 空" % label if part == null else ""
	marker.position = spot.position + Vector2(0.0, 21.0)
	marker.size = Vector2(edge, edge)
	marker.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var item := ItemCatalog.item_for_attachment(part)
	if part != null:
		marker.mouse_entered.connect(_show_part_detail.bind(marker, part, item, "已装配"))
		marker.mouse_exited.connect(_part_tip.hide)
		marker.focus_entered.connect(_show_part_detail.bind(marker, part, item, "已装配"))
		marker.focus_exited.connect(_part_tip.hide)
	var quality := int(item.quality) if item != null else 0
	var normal := Look.plate(Look.slot_texture(quality, selected), Vector2.ZERO, 6)
	var highlight := Look.plate(Look.slot_texture(quality, true), Vector2.ZERO, 6)
	for mode in ["hover", "pressed", "focus"]:
		marker.add_theme_stylebox_override(mode, highlight)
	marker.add_theme_stylebox_override("normal", normal)
	marker.pressed.connect(on_pressed)
	marker.mouse_filter = Control.MOUSE_FILTER_STOP

	var card := Rect2(marker.position, marker.size)
	var line := Line2D.new()
	line.name = node_name + "Leader"
	line.width = 1.4
	line.antialiased = true
	line.default_color = Look.GREEN.darkened(0.25) if selected else Color(0.66, 0.72, 0.76, 0.68)
	line.add_point(screen)
	line.add_point(Vector2(clampf(screen.x, card.position.x + 6.0, card.end.x - 6.0),
		card.end.y if screen.y >= card.get_center().y else card.position.y))
	_marker_layer.add_child(line)
	_marker_layer.move_child(line, 0)
	_marker_layer.add_child(marker)

	var caption := _label(label, 13 if edge < 64.0 else 16)
	caption.position = spot.position
	caption.size = Vector2(edge, 21.0)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.modulate = Look.GREEN if selected else Look.TEXT
	_marker_layer.add_child(caption)
	_add_part_icon(marker, part, item, maxf(edge * 0.14, 5.0))


func _aabb_corners(aabb: AABB) -> Array[Vector3]:
	return [
		aabb.position,
		aabb.position + Vector3(aabb.size.x, 0.0, 0.0),
		aabb.position + Vector3(0.0, aabb.size.y, 0.0),
		aabb.position + Vector3(0.0, 0.0, aabb.size.z),
		aabb.position + Vector3(aabb.size.x, aabb.size.y, 0.0),
		aabb.position + Vector3(aabb.size.x, 0.0, aabb.size.z),
		aabb.position + Vector3(0.0, aabb.size.y, aabb.size.z),
		aabb.end,
	] as Array[Vector3]


func _refresh() -> void:
	if _busy or _build == null or _weapon_data == null:
		return
	_part_tip.hide()
	var caliber := _weapon_data.caliber_name() if _weapon_data.caliber != null else ""
	_title.text = "%s %s" % [_weapon_data.display_name, caliber]
	var item := ItemCatalog.item_for_weapon(_weapon_data)
	_weight.text = "%.3f kg" % (item.weight + _build.parts_weight()) if item != null else ""
	var platform := "  ›  %s" % _weapon_data.platform_name() if _is_modular() else ""
	_identity.text = "武器  ›  %s%s   ·   已装 %d 件" % [
		_weapon_data.type_name(), platform, _build.part_count()]
	_close_button.text = "关闭 [%s]" % _action_text("gunsmith")
	_layout_bench()
	_fill_slots()
	_fill_parts()
	_fill_stats()
	_fill_ammo()
	_fill_presets()
	_force_marker_refresh = true
	_update_markers()


func _action_text(action: String) -> String:
	if not InputMap.has_action(action):
		return "未绑定"
	for ev in InputMap.action_get_events(action):
		var k := ev as InputEventKey
		if k != null:
			var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
			return OS.get_keycode_string(code)
	return "未绑定"


func _fill_slots() -> void:
	_slot_option.clear()
	_slot_option.disabled = false
	var selected := 0
	if _is_modular():
		for node in _build.assembly.ordered_nodes():
			var part := _build.get_node_part(node.id)
			var status := part.display_name if part != null else "空"
			if _build.assembly.validate_dependencies and not _build.node_ready(node.id):
				status = "需前置部件"
			var text := "%s%s · %s" % ["  ".repeat(_node_depth(node)), node.display_name,
				status]
			var index := _slot_option.item_count
			_slot_option.add_item(text)
			_slot_option.set_item_metadata(index, [node.legacy_slot, node.id])
			if node.id == _node:
				selected = index
	else:
		var slots := _weapon_data.get_slots()
		for category in SLOT_ORDER:
			if category not in slots:
				continue
			var part := _build.get_attachment(category)
			var index := _slot_option.item_count
			_slot_option.add_item("%s · %s" % [_flat_slot_label(category),
				part.display_name if part != null else "空"])
			_slot_option.set_item_metadata(index, [category, ""])
			if category == _slot:
				selected = index
	if _slot_option.item_count == 0:
		_slot_option.add_item("无可用挂点")
		_slot_option.disabled = true
		return
	_slot_option.select(selected)
	var target: Array = _slot_option.get_item_metadata(selected)
	_slot = int(target[0])
	_node = str(target[1])


func _on_slot_selected(index: int) -> void:
	var target: Array = _slot_option.get_item_metadata(index)
	_choose_slot(int(target[0]), str(target[1]))


func _choose_slot(slot: int, node: String) -> void:
	_slot = slot
	_node = node
	_part_tip.hide()
	_clear_ghost()
	_preview_att = null
	_preview_ammo = null
	_refresh()


func _is_modular() -> bool:
	return _build != null and _build.assembly != null


func _flat_slot_label(slot: int) -> String:
	if slot == WeaponDefs.SlotType.GRIP and Exterior.art_mounts(_weapon_data.field_visual).has(slot):
		return "前握把"
	return WeaponDefs.slot_name(slot)


func _node_depth(node: AssemblyNode) -> int:
	var depth := 0
	var cur := node
	while cur != null and cur.parent_id != "":
		depth += 1
		cur = _build.assembly.node(cur.parent_id)
	return depth


func _interface_text(list: Array[String]) -> String:
	var out: Array[String] = []
	for i in list:
		out.append(str(i))
	return " / ".join(out)


func _current_node() -> AssemblyNode:
	if not _is_modular() or _node == "":
		return null
	return _build.assembly.node(_node)


func _fill_parts() -> void:
	_clear(_part_box)
	if _build == null:
		return
	if _is_modular():
		_fill_node_parts()
		return
	if _slot < 0:
		_add_part_note("这把武器没有可改装的槽位", Look.DIM)
		return
	var slot := _slot
	var current := _build.get_attachment(slot)
	_add_remove_row(current, _detach.bind(slot))
	var blocked: Array[Dictionary] = []
	var candidates: Array[AttachmentData] = []
	var chains: Array[AttachmentData] = []
	for a in WeaponRegistry.all_attachments():
		if a == null or int(a.slot) != slot or not _matches_part(a):
			continue
		var fit := _build.flat_attachment_fit(a)
		if bool(fit.get("ok", false)):
			candidates.append(a)
		elif fit.get("state") == "prerequisite" and not _plan_fit_chain(a).is_empty():
			chains.append(a)
		else:
			blocked.append({"att": a, "text": str(fit.get("text", "不兼容"))})
	_sort_parts(candidates, current)
	for a in candidates:
		_add_part_row(a, current, _attach.bind(a), _show_ghost.bind(a, slot))
	for a in chains:
		var button := _button("连装 %s（包含前置件）" % a.display_name, _apply_fit_chain.bind(a))
		button.tooltip_text = str(_build.flat_attachment_fit(a).text)
		_part_box.add_child(button)
	_show_blocked(blocked)
	if candidates.is_empty() and blocked.is_empty() and chains.is_empty():
		_add_part_note("没有符合条件的配件", Look.DIM)


func _plan_fit_chain(part: AttachmentData) -> Dictionary:
	if _owned_parts(part) < 1:
		return {}
	var trial := _build.duplicate_for_edit()
	var fit := trial.flat_attachment_fit(part)
	for requirement in fit.get("missing", []):
		var support := WeaponRegistry.attachment_by_id(requirement.id)
		if support == null or _owned_parts(support) < 1 or not trial.attach(support):
			return {}
	if not trial.attach(part) or not MountFit.changed_dependency_failure(_build,trial).is_empty():
		return {}
	var ids: Array[String] = []
	for item in trial.mounted_list():
		ids.append(item.id)
	return {"op": "preset", "attachment_ids": ids}


func _apply_fit_chain(part: AttachmentData) -> void:
	var command := _plan_fit_chain(part)
	if not command.is_empty():
		_submit_edit(command)


func _fill_node_parts() -> void:
	var node := _current_node()
	if node == null:
		_add_part_note("选择一个装配节点", Look.DIM)
		return
	var avail := _build.available_interfaces(node.id)
	if not avail.is_empty():
		_add_part_note("接口 · %s" % _interface_text(avail), Look.DIM)
	var current := _build.get_node_part(node.id)
	if not (_build.assembly.validate_dependencies and node.required):
		_add_remove_row(current, _detach_node)
	var candidates: Array[AttachmentData] = []
	var blocked: Array[Dictionary] = []
	for a in WeaponRegistry.all_attachments():
		if a == null or not _matches_part(a):
			continue
		var trial_legacy := _build.assembly.validate_dependencies and a.node_id.is_empty() \
			and a.part_kind < 0 and node.legacy_slot >= 0 and int(a.slot) == node.legacy_slot
		if a.part_kind != node.part_kind and not trial_legacy:
			continue
		if a.node_id != "" and a.node_id != node.id \
				and (_build.assembly.validate_dependencies or a.part_kind != AssemblyDefs.PartKind.TACTICAL):
			continue
		var fit := _build.can_install_node(node.id, a)
		if _build.assembly.validate_dependencies and fit.ok:
			fit = _build.plan_node_edit(node.id, a)
		if bool(fit.get("ok", false)):
			candidates.append(a)
		else:
			if _build.assembly.validate_dependencies and not a.platform_ids.is_empty() and _weapon_data.platform_id not in a.platform_ids:
				continue
			blocked.append({"att": a, "text": str(fit.get("text", "不兼容"))})
	if not _build.node_ready(node.id) and not node.dependency_hint_id.is_empty() and not node.empty_hint.is_empty():
		_add_part_note(node.empty_hint, Look.DIM)
		var dependency := _build.assembly.node(node.dependency_hint_id)
		var provider := _build.assembly.node(node.socket_provider_id)
		if provider != null and _build.node_ready(provider.id):
			dependency = provider
		if dependency != null:
			_part_box.add_child(_button("查看" + dependency.display_name, _choose_slot.bind(dependency.legacy_slot, dependency.id)))
	_sort_parts(candidates, current)
	for a in candidates:
		_add_part_row(a, current, _attach_node.bind(a), _show_node_ghost.bind(a, node))
	_show_blocked(blocked)
	if candidates.is_empty() and blocked.is_empty():
		_add_part_note("没有符合条件的配件", Look.DIM)


func _matches_part(a: AttachmentData) -> bool:
	var query := _search.to_lower()
	return query.is_empty() or query in a.display_name.to_lower() or query in a.id.to_lower()


func _sort_parts(parts: Array[AttachmentData], current: AttachmentData) -> void:
	var priorities: Dictionary = {}
	for a in parts:
		priorities[a] = 2 if _same_part(a, current) else int(_owned_parts(a) > 0)
	parts.sort_custom(func(a: AttachmentData, b: AttachmentData) -> bool:
		if priorities[a] != priorities[b]:
			return int(priorities[a]) > int(priorities[b])
		return a.display_name < b.display_name)


func _same_part(a: AttachmentData, b: AttachmentData) -> bool:
	return a != null and b != null and (a == b or (a.resource_path != ""
		and a.resource_path == b.resource_path))


func _owned_parts(part: AttachmentData) -> int:
	return _inventory.attachment_count(part) if _inventory != null else 0


func _add_remove_row(current: AttachmentData, action: Callable) -> void:
	if current == null:
		return
	var button := _button("卸下当前配件", action)
	button.custom_minimum_size.y = 29.0
	button.disabled = not _can_return(current)
	button.tooltip_text = "当前配件无法放回背包" if button.disabled else current.display_name
	_part_box.add_child(button)


func _add_part_note(message: String, color: Color) -> void:
	var text := _label(message, 13)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.modulate = color
	_part_box.add_child(text)


func _show_blocked(blocked: Array[Dictionary]) -> void:
	if blocked.is_empty():
		return
	_add_section(_part_box, "不兼容 · %d" % blocked.size())
	for row in blocked:
		var a := row["att"] as AttachmentData
		_add_part_row(a, null, Callable(), Callable(), str(row["text"]))


func _add_part_row(att: AttachmentData, current: AttachmentData, action: Callable,
		preview: Callable, reason := "") -> void:
	var count := _owned_parts(att)
	var installed := _same_part(att, current)
	var failure := reason
	var status := "已装配" if installed else ("背包 ×%d" % count if count > 0 else "未拥有")
	if not failure.is_empty():
		status = failure
	var row := _button(att.display_name, action)
	var narrow := _left_panel.custom_minimum_size.x < 230.0
	row.name = "Candidate_%s" % att.id.validate_node_name()
	row.accessibility_description = status
	# 按钮的可读名称给键盘导航和辅助技术，实际文字由两行内容与图标排版。
	for color_name in ["font_color", "font_hover_color", "font_focus_color",
			"font_pressed_color", "font_disabled_color", "font_outline_color"]:
		row.add_theme_color_override(color_name, Color.TRANSPARENT)
	row.custom_minimum_size.y = 75.0 if narrow else 65.0
	row.disabled = installed or count <= 0 or not failure.is_empty()
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not row.disabled else CURSOR_ARROW
	var base := Look.plate(Look.PART_ROW, Vector2.ZERO, 11)
	var hover := Look.plate(Look.PART_HOVER, Vector2.ZERO, 11)
	for mode in ["normal", "disabled"]:
		row.add_theme_stylebox_override(mode, base)
	for mode in ["hover", "pressed", "focus"]:
		row.add_theme_stylebox_override(mode, hover)
	_part_box.add_child(row)

	var cells := HBoxContainer.new()
	cells.mouse_filter = MOUSE_FILTER_IGNORE
	row.add_child(cells)
	cells.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cells.offset_left = 10.0
	cells.offset_top = 5.0
	cells.offset_right = -9.0
	cells.offset_bottom = -5.0
	cells.add_theme_constant_override("separation", 8)
	var item := ItemCatalog.item_for_attachment(att)
	var quality := int(item.quality) if item != null else 0
	var icon := Look.image(Look.slot_texture(quality, false))
	icon.custom_minimum_size = Vector2.ONE * (40.0 if narrow else 51.0)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cells.add_child(icon)
	_add_part_icon(icon, att, item, 7.0)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.mouse_filter = MOUSE_FILTER_IGNORE
	words.add_theme_constant_override("separation", 1)
	cells.add_child(words)
	var title := _label(att.display_name, 14 if narrow else 16)
	title.modulate = Look.GREEN if installed else Look.TEXT
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.add_child(title)
	cells.resized.connect(func() -> void:
		var compact := cells.size.x < 210.0
		row.custom_minimum_size.y = 75.0 if compact else 65.0
		icon.custom_minimum_size = Vector2.ONE * (40.0 if compact else 51.0)
		title.add_theme_font_size_override("font_size", 14 if compact else 16))
	var subtitle := _label("%s  ·  %d" % [status, _part_value(att, item)], 12)
	subtitle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	subtitle.modulate = STATE_ERROR if not failure.is_empty() else Look.DIM
	words.add_child(subtitle)
	var tick: TextureRect = null
	if installed:
		tick = Look.image(Look.INSTALLED)
		tick.custom_minimum_size = Vector2(10.0, 10.0)
		tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cells.add_child(tick)
	row.mouse_entered.connect(func() -> void:
		row.add_theme_stylebox_override("normal", hover)
		row.add_theme_stylebox_override("disabled", hover)
		title.modulate = Look.GREEN
		if tick != null:
			tick.texture = Look.INSTALLED_HOVER
		if preview.is_valid():
			preview.call()
		_show_part_detail(row, att, item, status))
	row.mouse_exited.connect(func() -> void:
		row.add_theme_stylebox_override("normal", base)
		row.add_theme_stylebox_override("disabled", base)
		title.modulate = Look.GREEN if installed else Look.TEXT
		if tick != null:
			tick.texture = Look.INSTALLED
		_clear_preview())
	row.focus_entered.connect(func() -> void:
		if preview.is_valid():
			preview.call()
		_show_part_detail(row, att, item, status))
	row.focus_exited.connect(_clear_preview)


func _add_part_icon(parent: Control, att: AttachmentData, item: ItemData, inset: float) -> void:
	if att == null:
		return
	var tex: Texture2D = Icons.icon_for(item.id) if item != null else null
	if tex == null:
		var fallback := _label(att.kind_name(), 11)
		fallback.modulate = att.icon_color
		fallback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		fallback.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		fallback.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		parent.add_child(fallback)
		fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		return
	var icon := Look.image(tex)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	parent.add_child(icon)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.offset_left = inset
	icon.offset_top = inset
	icon.offset_right = -inset
	icon.offset_bottom = -inset


func _part_value(att: AttachmentData, item: ItemData) -> int:
	return item.value if item != null else att.base_value


func _show_part_detail(row: Control, att: AttachmentData, item: ItemData, status: String) -> void:
	_part_tip.present_part(att, item, status)
	_part_anchor = row
	_part_tip.show()
	_place_part_tip()


func _place_part_tip() -> void:
	if not is_instance_valid(_part_anchor) or not _part_anchor.is_visible_in_tree():
		_part_tip.hide()
		return
	var anchor := get_global_transform().affine_inverse() * _part_anchor.get_global_rect()
	_part_tip.place_near(anchor, Rect2(Vector2.ZERO, size), false)


func _submit_edit(cmd: Dictionary) -> bool:
	if _busy or _build == null or _inventory == null:
		return false
	_busy = true
	var result := _inventory.submit_gunsmith(_build, cmd)
	_busy = false
	_notify(str(result.message))
	if not bool(result.get("pending", false)):
		_on_gunsmith_result(_build.build_id, bool(result.ok), str(result.message))
		edit_resolved.emit(cmd.duplicate(true), result.duplicate(true))
	return bool(result.ok)


func _on_gunsmith_result(id: String, ok: bool, message: String) -> void:
	if _build == null or _build.build_id != id:
		return
	if ok:
		var target := Gunstxn.find_stack(_inventory, id)
		if target != null:
			_set_target_build(BuildStore.from_stack(target))
		_preview_att = null
		_preview_ammo = null
		_clear_ghost()
		_rebuild_preview()
	_refresh()
	_notify(message)


func _attach(att: AttachmentData) -> bool:
	return att != null and _submit_edit({"op": "mount", "part": att.id})


func _detach(slot_value: int = -1) -> bool:
	return _submit_edit({"op": "remove", "slot": slot_value if slot_value >= 0 else _slot})


func _can_return(att: AttachmentData) -> bool:
	return _inventory != null and att != null and _inventory.backpack.can_fit(ItemCatalog.item_for_attachment(att))


func _attach_node(att: AttachmentData) -> bool:
	var node := _current_node()
	if att != null and node != null and _build.assembly.validate_dependencies:
		return _submit_node_edit(node.id, att)
	return att != null and node != null and _submit_edit({"op": "mount", "part": att.id, "node": node.id})


func _detach_node() -> bool:
	var node := _current_node()
	if node != null and _build.assembly.validate_dependencies:
		return _submit_node_edit(node.id)
	return node != null and _submit_edit({"op": "remove", "node": node.id})


func _submit_node_edit(id: String, part: AttachmentData = null) -> bool:
	var edit := _build.plan_node_edit(id, part)
	if not edit.ok:
		_notify(edit.text)
		return false
	var cmd := {"op": "remove", "node": id} if part == null else {"op": "mount", "node": id, "part": part.id}
	if edit.lost.is_empty():
		return _submit_edit(cmd)
	_close_mount_confirmation()
	_mount_confirmation = ConfirmationDialog.new()
	add_child(_mount_confirmation)
	_mount_confirmation.title = "确认更换"
	_mount_confirmation.dialog_text = "以下部件将退出当前配装并退回背包：\n" + "\n".join(edit.returned)
	_mount_confirmation.ok_button_text = "确认改装"
	_mount_confirmation.cancel_button_text = "取消"
	var expected_id := _build.build_id
	var before := BuildStore.serialize_parts(_build)
	var dialog := _mount_confirmation
	dialog.confirmed.connect(func() -> void:
		if _build != null and _build.build_id == expected_id and BuildStore.serialize_parts(_build) == before:
			cmd["allow_cascade"] = true
			_submit_edit(cmd)
		else:
			_notify("配装已变化，请重新选择")
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()
	return false


func _close_mount_confirmation() -> void:
	if is_instance_valid(_mount_confirmation):
		_mount_confirmation.hide()
		_mount_confirmation.queue_free()
	_mount_confirmation = null


func _show_node_ghost(att: AttachmentData, node: AssemblyNode) -> void:
	if _preview_att == att and _ghost != null and is_instance_valid(_ghost):
		return
	_clear_ghost()
	_preview_att = att
	if att != null and _build.assembly.validate_dependencies:
		var edit := _build.plan_node_edit(node.id, att)
		if edit.ok:
			var draft: GunBuild = edit.build
			var changes: Array[String] = []
			for entry in draft.assembly.ordered_nodes():
				if entry.dependency_hint_id.is_empty():
					continue
				var had := _build.node_ready(entry.id)
				var has := draft.node_ready(entry.id)
				if had != has:
					changes.append(("开放：" if has else "锁定：") + entry.display_name)
			if not edit.lost.is_empty():
				changes.append("会退回：" + "、".join(edit.returned))
			if not changes.is_empty():
				_notify("预览 · " + "；".join(changes))
			_show_node_changes(draft, node.id, edit.lost)
	if att != null and _preview_model != null and _candidate_exterior(att,_build.get_node_socket(node.id),node.id):
		return
	if att == null or att.mesh == null or _preview_model == null:
		_fill_stats()
		return
	_ghost = MeshInstance3D.new()
	_ghost.name = "GunsmithGhost"
	_ghost.mesh = att.mesh
	_ghost.transform = att.mount_transform(_build.get_node_socket(node.id))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.90, 0.72, 0.42)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost.material_override = mat
	_preview_model.add_child(_ghost)
	_fill_stats()


func _show_node_changes(draft: GunBuild, candidate: String, lost: Array) -> void:
	if _preview_model == null:
		return
	_ghost_build = draft
	for child in _preview_model.get_children():
		if not child is Node3D or not child.visible:
			continue
		var id := str(child.get_meta("preview_mount", ""))
		if id.is_empty() or id == candidate:
			continue
		if id in lost:
			_ghost_replaces.append(child)
			child.hide()
			continue
		var before := _build.get_node_socket(id)
		var after := draft.get_node_socket(id)
		if not after.is_equal_approx(before):
			_ghost_moves[child] = child.transform
			child.transform = after * before.affine_inverse() * child.transform
	_force_marker_refresh = true
	_update_markers()


func _candidate_exterior(att: AttachmentData, socket: Transform3D, node_id: String) -> bool:
	if _weapon_data.workbench_visual != null and _weapon_data.workbench_visual.has_method("candidate"):
		var row: Dictionary = _weapon_data.workbench_visual.candidate(att.id)
		var guards: bool = _weapon_data.workbench_visual.has_method("is_handguard") and _weapon_data.workbench_visual.is_handguard(att)
		if guards:
			row = _weapon_data.workbench_visual.handguard_row(att)
		if not row.is_empty():
			_ghost = MeshInstance3D.new()
			_ghost.name = "GunsmithGhost"
			_ghost.mesh = row.mesh
			_ghost.transform = row.pose
			_ghost.material_override = _ui_material() if _xray else null
			var key := str(att.slot) if node_id.is_empty() else node_id
			if guards:
				key = "handguard"
			for child in _preview_model.get_children():
				if child is Node3D and child.visible and str(child.get_meta("preview_mount", "")) == key:
					_ghost_replaces.append(child)
					child.hide()
			_preview_model.add_child(_ghost)
			_fill_stats()
			return true
	if Exterior.entry(att.id).is_empty() and not att.has_meta(&"visual_local_mesh"): return false
	var tint := StandardMaterial3D.new()
	tint.albedo_color = Color(0.25,0.90,0.72,0.42)
	tint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost = Exterior.part(att,_weapon_data,socket,node_id,tint)
	if _ghost != null:
		var base := _preview_model.get_node_or_null("WeaponBase") as MeshInstance3D
		if base != null:
			var replacement := Exterior.body_mesh(_weapon_data, _build, att)
			if replacement != base.mesh:
				_body_before_ghost = base.mesh
				base.mesh = replacement
		# Keep the candidate silhouette readable; restore only parts that were visible before hovering.
		var mount := str(att.slot) if node_id.is_empty() else node_id
		for child in _preview_model.get_children():
			if child is Node3D and child.visible and str(child.get_meta("preview_mount", "")) == mount:
				_ghost_replaces.append(child)
				child.hide()
		_ghost.name = "GunsmithGhost"
		_preview_model.add_child(_ghost)
	_fill_stats()
	return true


func _fill_stats() -> void:
	_clear(_stats_box)
	_clear(_advanced_box)
	if _build == null:
		return
	var now := _build.resolve()
	var future := _preview_stats(now)
	var base := _build.resolve_without_attachments()
	var stack := _shown_weapon_stack()
	if stack != null and stack.data != null and stack.data.max_durability > 0.0:
		_stat_value_row(_stats_box, "耐久",
			"%.0f / %.0f" % [stack.durability, stack.durability_cap()])
		_stat_bar(_stats_box, clampf(stack.durability / maxf(stack.durability_cap(), 0.001),
			0.0, 1.0), 0.0, Color.TRANSPARENT)
	for id in KEY_STATS:
		_add_stat_row(_stats_box, id, now, future, base)
	var fire_modes: PackedStringArray = []
	var modes := _weapon_data.get_fire_modes().duplicate()
	for slot in _build.attachments:
		var a := _build.attachments[slot] as AttachmentData
		if a != null and a.grants_fire_mode >= 0 and a.grants_fire_mode not in modes:
			modes.append(a.grants_fire_mode)
	for mode: int in modes:
		fire_modes.append(WeaponDefs.fire_mode_name(mode))
	if not fire_modes.is_empty():
		_stat_value_plate(_stats_box, "开火模式", "、".join(fire_modes))
	_stat_value_plate(_stats_box, "有效射程", WeaponStats.format(&"bullet_distance", now.bullet_distance))
	_stat_value_plate(_stats_box, "口径", _weapon_data.caliber_name() if _weapon_data.caliber != null else "—")
	_stat_value_plate(_stats_box, "轻故障率", "%.1f%%" % (now.jam_chance * 100.0))
	_stat_value_plate(_stats_box, "射速", WeaponStats.format(&"rpm", now.rpm))
	var quick: Array[StringName] = [&"pellets", &"burst_count", &"crit_rate"]
	_advanced_toggle.text = "高级属性  −" if _advanced_stats else "高级属性  +"
	for id in quick:
		_add_stat_row(_advanced_box, id, now, future, base)
	if not _advanced_stats:
		return
	var last_group := ""
	for field in WeaponStats.FIELDS:
		var id := field["id"] as StringName
		if id in quick or id in KEY_STATS or id in [&"rpm",
				&"durability", &"max_durability", &"bullet_distance"]:
			continue
		var group := str(field.get("group", ""))
		if group != last_group:
			_add_section(_advanced_box, group)
			last_group = group
		_add_stat_row(_advanced_box, id, now, future, base)


func _shown_weapon_stack() -> ItemStack:
	if is_instance_valid(_weapon_node) and _weapon_node.get_build() == _build:
		return _weapon_node.current_stack()
	if _inventory == null or _inventory.equipment == null or _equipped_index < 0:
		return null
	var slots := _inventory.equipment.weapon_slots()
	return _inventory.equipment.get_stack(int(slots[_equipped_index])) if _equipped_index < slots.size() else null


func _preview_stats(now: WeaponStats = null) -> WeaponStats:
	if _build == null:
		return null
	if _preview_att != null:
		if _is_modular() and _build.assembly.validate_dependencies:
			var edit := _build.plan_node_edit(_node, _preview_att)
			if edit.ok:
				return edit.build.resolve()
		return _build.resolve_with(_preview_att)
	if _preview_ammo != null:
		return _build.resolve_with_ammo(_preview_ammo)
	return now if now != null else _build.resolve()


func _stat_value_row(parent: Node, name_value: String, number: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.tooltip_text = "%s：%s" % [name_value, number]
	parent.add_child(row)
	var caption := _label(name_value, INSPECTOR_FONT)
	row.add_child(caption)
	var measure := _inspector_line(number)
	measure.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	measure.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(measure)
	return row


func _inspector_line(value: String) -> Label:
	var line := _label(value, INSPECTOR_FONT)
	line.max_lines_visible = 1
	line.clip_text = true
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return line


func _stat_value_plate(parent: Node, name_value: String, number: String) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.y = 24.0
	panel.add_theme_stylebox_override("panel", Look.flat(Color(0.08, 0.11, 0.14, 0.88),
		Color.TRANSPARENT, Vector2(6.0, 2.0)))
	parent.add_child(panel)
	_stat_value_row(panel, name_value, number)


func _add_stat_row(parent: Node, id: StringName, now: WeaponStats, future: WeaponStats,
		base: WeaponStats) -> void:
	var field := _field_meta(id)
	if field.is_empty():
		return
	var current := now.value_of(id)
	var candidate := future.value_of(id)
	var reference := base.value_of(id)
	var delta := candidate - current
	var title := str(field.get("name", id))
	var row := _stat_value_row(parent, title, WeaponStats.format(id, current))
	var color := Color.TRANSPARENT
	if absf(delta) >= 0.0001:
		color = STATE_INSTALLED if delta * int(field.get("better", 1)) > 0.0 else STATE_ERROR
		var change := _label("%s%s" % ["+" if delta > 0.0 else "−",
			WeaponStats.format(id, absf(delta))], 11)
		change.modulate = color
		row.add_child(change)
		row.tooltip_text = "%s：%s → %s" % [title, WeaponStats.format(id, current),
			WeaponStats.format(id, candidate)]
	var a := _relative_stat(current, reference)
	var b := _relative_stat(candidate, reference)
	_stat_bar(parent, a, b, color)


func _relative_stat(value: float, reference: float) -> float:
	if absf(reference) < 0.0001:
		return 0.0 if absf(value) < 0.0001 else 1.0
	return clampf(0.5 * value / reference, 0.0, 1.0)


func _stat_bar(parent: Node, current: float, preview: float, tint: Color) -> void:
	var line := Control.new()
	line.custom_minimum_size.y = 3.0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(line)
	_bar_segment(line, 0.0, 1.0, Color(0.25, 0.30, 0.36, 0.85))
	_bar_segment(line, 0.0, current, Color(0.67, 0.73, 0.78, 0.94))
	if tint.a > 0.0 and not is_equal_approx(current, preview):
		_bar_segment(line, minf(current, preview), maxf(current, preview), tint)


func _bar_segment(line: Control, from: float, to: float, tint: Color) -> void:
	var fill := ColorRect.new()
	fill.color = tint
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(fill)
	fill.anchor_left = from
	fill.anchor_right = to
	fill.anchor_bottom = 1.0
	fill.offset_top = 1.0


func _field_meta(id: StringName) -> Dictionary:
	for f in WeaponStats.FIELDS:
		if (f["id"] as StringName) == id:
			return f
	return {}


func _fill_ammo() -> void:
	_clear(_ammo_box)
	if _build == null:
		return
	var name_value := _build.ammo.full_name() if _build.ammo != null else "无"
	_stat_value_row(_ammo_box, "当前弹种", name_value)
	if is_instance_valid(_weapon_node) and _weapon_node.get_build() == _build \
			and _weapon_node.uses_ammo():
		_stat_value_row(_ammo_box, "弹匣", "%d / %d" % [
			_weapon_node.get_ammo(), _weapon_node.get_magazine_size()])
	for a in WeaponRegistry.ammo_for_weapon(_weapon_data):
		if a == null:
			continue
		var b := _button(a.full_name(), func() -> void: _apply_ammo(a))
		b.custom_minimum_size.y = 25.0
		b.add_theme_font_size_override("font_size", INSPECTOR_FONT)
		b.clip_text = true
		b.tooltip_text = b.text
		b.mouse_entered.connect(func() -> void:
			_preview_ammo = a
			_fill_stats())
		b.mouse_exited.connect(func() -> void:
			_preview_ammo = null
			_fill_stats())
		if _build.ammo != null and a.resource_path == _build.ammo.resource_path:
			Look.button_skin(b, true)
			b.disabled = true
		_ammo_box.add_child(b)
	if not _weapon_data.description.is_empty():
		var description := _inspector_line(_weapon_data.description)
		description.modulate = Look.DIM
		description.mouse_filter = Control.MOUSE_FILTER_PASS
		description.tooltip_text = _weapon_data.description
		_ammo_box.add_child(description)


func _apply_ammo(a: AmmoData) -> bool:
	return a != null and _submit_edit({"op": "ammo", "ammo_id": a.id})


func _fill_presets() -> void:
	if _preset_option == null:
		return
	var keep := _preset_option.selected
	_preset_option.clear()
	_preset_option.add_item("预设")
	for p in PresetStore.list_for(_weapon_data):
		_preset_option.add_item(str(p.get("name", "未命名")))
	if keep >= 0 and keep < _preset_option.item_count:
		_preset_option.select(keep)


func _on_preset_selected(index: int) -> void:
	if index > 0:
		_preset_name = _preset_option.get_item_text(index)
		if _preset_edit != null:
			_preset_edit.text = _preset_name


func _save_preset() -> bool:
	var name_value := _preset_name.strip_edges()
	if name_value == "" and _preset_edit != null:
		name_value = _preset_edit.text.strip_edges()
	if name_value == "":
		name_value = "新预设"
	var ok: bool = PresetStore.save_preset(_weapon_data, _build, name_value)
	_notify("预设已保存：%s" % name_value if ok else "预设保存失败")
	_fill_presets()
	return ok


func _apply_selected_preset() -> bool:
	var name_value := _preset_name.strip_edges()
	if _preset_option != null and _preset_option.selected > 0:
		name_value = _preset_option.get_item_text(_preset_option.selected)
	var p: Dictionary = PresetStore.get_preset(_weapon_data, name_value)
	if p.is_empty():
		_notify("请选择或输入预设名称")
		return false
	return _apply_preset(p)


func _apply_preset(p: Dictionary) -> bool:
	return _submit_edit({"op": "preset", "attachment_ids": p.get("attachment_ids", []),
		"node_parts": p.get("node_parts", {}), "ammo_id": p.get("ammo_id", "")})


func _notify(text_value: String) -> void:
	if _notice != null:
		_notice.text = text_value


func _unhandled_input(event: InputEvent) -> void:
	if MedicalInputLock.is_locked():
		return
	var key_event := event as InputEventKey
	if key_event != null and key_event.pressed and not key_event.echo:
		if _matches_key_action(key_event, "gunsmith"):
			_toggle()
			get_viewport().set_input_as_handled()
			return
		if visible and _matches_key_action(key_event, "ui_cancel"):
			_toggle()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey:
		var k := event as InputEventKey
		if visible and k.pressed and not k.echo and k.keycode == KEY_H:
			HintBroker.toggle_tutorial()
			_sync_hint_band()
			get_viewport().set_input_as_handled()
			return
	if visible and InputMap.has_action("ui_help") and event.is_action_pressed("ui_help", true):
		HintBroker.toggle_tutorial()
		_sync_hint_band()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("gunsmith", true):
		_toggle()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed("ui_cancel", true):
		_toggle()
		get_viewport().set_input_as_handled()


func _matches_key_action(k: InputEventKey, action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev in InputMap.action_get_events(action):
		var bound := ev as InputEventKey
		if bound == null:
			continue
		if _same_key_code(k, bound):
			return true
	return false


func _same_key_code(a: InputEventKey, b: InputEventKey) -> bool:
	return (a.keycode != 0 and (a.keycode == b.keycode or a.keycode == b.physical_keycode)) \
		or (a.physical_keycode != 0 \
			and (a.physical_keycode == b.keycode or a.physical_keycode == b.physical_keycode))


func _toggle() -> void:
	if visible:
		print("[gunsmith] toggle: close")
		close()
		return
	if not _ensure_build():
		print("[gunsmith] 无法打开：本机没有可用的武器构建")
		return
	# 打开时打印实际生效的键位：持久化配置把 B 改掉时，能一眼看出该按哪个键。
	print("[gunsmith] toggle: open key=%s build=%s data=%s" % [
		_action_text("gunsmith"), _build != null, _weapon_data != null])
	visible = true
	is_open = true
	_rebuild_preview()
	_refresh()


func _label(text_value: String, font_size: int) -> Label:
	var l := Label.new()
	l.text = text_value
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_color", Look.TEXT)
	l.add_theme_font_size_override("font_size", font_size)
	return l


func _button(text_value: String, callback: Callable) -> Button:
	var b := Button.new()
	b.text = text_value
	b.add_theme_font_size_override("font_size", 15)
	Look.button_skin(b)
	if callback.is_valid():
		b.pressed.connect(callback)
	return b


func _clear(box: Node) -> void:
	if box == null:
		return
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _exit_tree() -> void:
	if current == self:
		current = null
	is_open = false
