extends Node3D
## Reuses the offline player's controls while keeping the asset inspection cameras separate.

const PlayerScript := preload("res://games/duckov/scripts/player.gd")
const FollowCamera := preload("res://games/duckov/scripts/top_down_camera.gd")
const Feel := preload("res://games/duckov/scripts/feel_tuning.gd")
const Settings := preload("res://games/duckov/scripts/settings.gd")
const InputFrame := preload("res://games/duckov/scripts/net/player_net_input.gd")
const NetRules := preload("res://games/duckov/scripts/net/net_defs.gd")
const Ui := preload("res://games/duckov/scripts/ui_guard.gd")
const Replay := preload("res://games/duckov/scripts/replay_lock.gd")
const ReviewSkin := preload("res://games/duckov/scripts/ui/duckov_skin.gd")
const StartingKit := preload("res://games/duckov/scripts/starting_kit.gd")
const ShopInterior := preload("res://games/duckov/scripts/level/shop01_interior.gd")
const BatchInterior := preload("res://games/duckov/scripts/level/batch_interior_preview.gd")
const StoreyView := preload("res://games/duckov/scripts/level/preview_storey_view.gd")
const MultiStorey := preload("res://games/duckov/scripts/level/preview_multilevel_building.gd")
const RearEntrance := preload("res://games/duckov/scripts/level/preview_rear_entrance.gd")
const DoorFrames := preload("res://games/duckov/scripts/level/preview_door_frames.gd")
const MotelLayout := preload("res://games/duckov/scripts/level/preview_motel_layout.gd")
const CollisionOverlay := preload("res://games/duckov/scripts/level/preview_collision_overlay.gd")
const RoomSearch := preload("res://games/duckov/scripts/level/preview_room_search.gd")
const ShopSearch := preload("res://games/duckov/scripts/level/shop_fixture_layout.gd")
const GalleryFraming := preload("res://games/duckov/scripts/level/preview_gallery_framing.gd")
const HUD_SCENE := preload("res://games/duckov/scenes/hud.tscn")
const VITALS_SCENE := preload("res://games/duckov/scenes/vitals_hud.tscn")
const INVENTORY_SCENE := preload("res://games/duckov/scenes/inventory.tscn")
const GUNSMITH_SCENE := preload("res://games/duckov/scenes/gunsmith.tscn")

enum View { PLAY, ORBIT, TOP }

const TOP_SIZE := 15.0
const SPAWN := Vector3(-1.95, 0.05, 5.6)
# This gallery contains the approved ground-floor builds; upstairs facades have no playable landing.
const FLOOR_SCOPE := "建筑仅开放首层，没有上楼入口"

@export var campus_daylight: Environment
@onready var _player: PlayerScript = $"../Player"
@onready var _play_camera: FollowCamera = $PlayCamera
@onready var _inspect_camera: Camera3D = $Camera
@onready var _buildings: Node3D = $"../Buildings"
@onready var _ground_surface: MeshInstance3D = $"../Ground/Surface"
@onready var _campus_ground_surface: MeshInstance3D = $"../CampusGround/Surface"
@onready var _review_panel: PanelContainer = $"../ReviewUI/Panel"
@onready var _picker: OptionButton = $"../ReviewUI/Panel/Content/Asset"
@onready var _play_button: Button = $"../ReviewUI/Panel/Content/Modes/Play"
@onready var _orbit_button: Button = $"../ReviewUI/Panel/Content/Modes/Orbit"
@onready var _top_button: Button = $"../ReviewUI/Panel/Content/Modes/Top"
@onready var _hint: Label = $"../ReviewUI/Panel/Content/Hint"
@onready var _normal_play_environment: Environment = _play_camera.environment
@onready var _normal_inspect_environment: Environment = _inspect_camera.environment

var _input_frame := InputFrame.new()
var _targets: Array[Node3D] = []
var _play_ui: Array[CanvasLayer] = []
var _view: View = View.PLAY
var _batch := BatchInterior.new()
var _storey := StoreyView.new()
var _multilevel: Array[MultiStorey] = []
var _exterior_targets: Array[Node3D] = []
var _library: Node3D
var _library_zone := ""
var _occupied_multilevel: MultiStorey
var _view_exclusions: Array[RID] = []
var _shop: ShopInterior
var _last_inspection: View = View.ORBIT
var _orbit_yaw := 10.0
var _orbit_pitch := 52.0
var _distance := TOP_SIZE
var _top_size := TOP_SIZE
var _wide_zoom := 1.0
var _collision_button := CheckButton.new()
var _collision_overlay: CollisionOverlay
var _occupied_target: Node3D
var _room_search := RoomSearch.new()
var _round_label := Label.new()
var _next_loot_round := Button.new()
var _loot_controls := HBoxContainer.new()
var _loot_round := 1


func _enter_tree() -> void:
	Feel.boot()
	# Local input must be sampled before Player consumes it at priority -1000.
	process_physics_priority = -1010
	# Test occlusion against the follow camera's pose for this rendered frame.
	process_priority = 1


func _ready() -> void:
	_configure_review_window()
	ReviewSkin.install_cursor()
	var settings := Settings.new()
	settings.apply_saved_window_mode = false
	add_child(settings)
	_player.add_to_group(NetRules.GROUP_LOCAL)
	_player.add_to_group(NetRules.GROUP_AVATAR)
	_player.net_id = 1
	_player.keep_equipment_on_death = true
	_player.set_net_input(_input_frame)
	# Same framing as the approved B plate. Keep the main scene's optics untouched.
	_play_camera.pitch_degrees=-35.
	_play_camera.yaw_degrees=45.
	_play_camera.orthographic=true
	_play_camera.ortho_size=2.*19.*tan(deg_to_rad(35.)*.5)
	_play_camera.avoid_clipping=false
	_play_camera.set_distance(28.)
	_play_camera.target = _player
	_player.set_view_yaw(_play_camera.yaw_rad())
	_storey.setup(_player,get_parent().get_node_or_null("ScaleReference"))
	_place_player(SPAWN)
	_setup_play_ui()
	_player.zone_hint_provider = _review_zone_hint
	_play_camera.cutaway_exclusions = _view_exclusions
	_player.get_node("Silhouette").cutaway_exclusions = _view_exclusions
	_picker.add_item("全景 · 全部建筑")
	for child in _buildings.get_children():
		if child is Node3D:
			_targets.append(child)
			_picker.add_item(str(child.get_meta("preview_label", child.name)))
			if child.get_meta(&"preview_playable_library", false) or child.get_meta(&"preview_exterior_only", false):
				if child.get_meta(&"preview_playable_library",false):
					_library = child
				if child.has_method(&"update_exterior_review"):
					_exterior_targets.append(child)
				continue
			if child is MultiStorey:
				_multilevel.append(child)
				child.bind_subject(_player)
				_storey.visibility_filters.append(child.can_observe)
				_batch.install_doors(child)
			else:
				if child.name==&"MOTEL01":MotelLayout.install(child)
				DoorFrames.install(child)
				_batch.install_doors(child)
				RearEntrance.install(child,_play_camera)
				_storey.register(child)
			if child is ShopInterior:
				_shop = child
	_picker.select(_targets.find(_shop) + 1 if _shop != null else 0)
	var requested := _startup_asset()
	if requested != null:
		_picker.select(_targets.find(requested) + 1)
		_place_at_target(requested, requested==_library and "--preview-play" in OS.get_cmdline_user_args())
	elif _library != null:
		_picker.select(_targets.find(_library)+1)
		_place_at_target(_library,true)
	elif _shop != null:
		_place_player(_shop.entry_spawn())
	_picker.item_selected.connect(_select_target)
	_play_button.pressed.connect(_set_view.bind(View.PLAY))
	_orbit_button.pressed.connect(_set_view.bind(View.ORBIT))
	_top_button.pressed.connect(_set_view.bind(View.TOP))
	_collision_button.text = "碰撞体  Ctrl+P"
	_collision_button.tooltip_text = "青色：实体　橙色：角色　紫色：命中或触发区域"
	_collision_button.focus_mode = Control.FOCUS_NONE
	_hint.get_parent().add_child(_collision_button)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_collision_button.toggled.connect(_show_collisions)
	_setup_loot_round()
	get_viewport().size_changed.connect(_refit_overview)
	_review_panel.resized.connect(_refit_overview)
	var start_play := requested == null or (requested == _library and "--preview-play" in OS.get_cmdline_user_args())
	_set_view(View.PLAY if start_play else View.ORBIT)


func _startup_asset() -> Node3D:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--preview-asset="):
			var id := arg.trim_prefix("--preview-asset=")
			for candidate in _targets:
				if String(candidate.name) == id:
					return candidate
			push_warning("AssetsPreview: unknown asset '%s'; using default." % id)
	return null


func _setup_loot_round() -> void:
	var row := _loot_controls
	row.add_theme_constant_override("separation", 10)
	_hint.get_parent().add_child(row)
	_round_label.text = "搜刮 · 第 1 局"
	_round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_round_label)
	_next_loot_round.text = "刷新下一局物资"
	_next_loot_round.custom_minimum_size.y = 32.0
	_next_loot_round.tooltip_text = "重新布置各建筑的可搜物资，保留角色和背包"
	_next_loot_round.focus_mode = Control.FOCUS_NONE
	_next_loot_round.disabled = true
	row.add_child(_next_loot_round)
	_next_loot_round.pressed.connect(_advance_loot_round)
	_install_room_search.call_deferred()


func _install_room_search() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var sites: Array[Node] = []
	for site in _targets:
		if site != _library and not site.get_meta(&"preview_exterior_only", false):
			sites.append(site)
	_room_search.install_sites(sites, _player, RoomSearch.FIRST_SEED)
	_next_loot_round.disabled = false


func _advance_loot_round() -> void:
	if _next_loot_round.disabled:
		return
	_player.finish_store_search()
	_loot_round += 1
	var seed_value := RoomSearch.FIRST_SEED + _loot_round - 1
	_room_search.restock(seed_value)
	if is_instance_valid(_library):
		var controls := _library.get_node_or_null("Interactions")
		if controls != null: controls.call(&"restock",seed_value)
	for site in _multilevel:
		site.restock()
	if is_instance_valid(_shop):
		ShopSearch.restock_preview(_shop, _shop.store_id, seed_value)
	_round_label.text = "搜刮 · 第 %d 局" % _loot_round


func _configure_review_window() -> void:
	var window := get_window()
	window.title = "Warducks · AssetsPreview 建筑验收"
	window.mode = Window.MODE_WINDOWED
	window.set_flag(Window.FLAG_BORDERLESS, false)
	window.set_flag(Window.FLAG_RESIZE_DISABLED, false)


func _review_zone_hint() -> String:
	if not _library_zone.is_empty():
		return _library_zone
	if is_instance_valid(_occupied_multilevel):
		return _occupied_multilevel.zone_label
	return _storey.zone_label if not _storey.zone_label.is_empty() else "建筑验收场  /  室外"


func _setup_play_ui() -> void:
	var inv := _player.get_inventory()
	var weapon := _player.get_weapon()
	StartingKit.ensure(inv, "AssetsPreview")
	weapon.setup_from_equipment(inv.equipment)
	var hud := _add_play_ui(HUD_SCENE).get_node("Panel")
	hud.setup(_player, weapon, _play_camera)
	_player.set_hud(hud)
	_add_play_ui(VITALS_SCENE).get_node("Panel").setup(_player.get_attributes())
	_add_play_ui(INVENTORY_SCENE).get_node("Panel").setup(inv)
	_add_play_ui(GUNSMITH_SCENE).get_node("Panel").setup(weapon, inv)
	weapon.fired.connect(func(stats) -> void: _play_camera.add_shake(stats.camera_shake))


func _add_play_ui(scene: PackedScene) -> CanvasLayer:
	var layer := scene.instantiate() as CanvasLayer
	add_child(layer)
	_play_ui.append(layer)
	return layer


func _physics_process(_delta: float) -> void:
	if _view != View.PLAY:
		return
	if is_instance_valid(_library) and _library.call(&"directory_is_open"):
		_input_frame.apply(Vector2.ZERO,_player.get_aim_point(),0)
		return
	_input_frame.poll(_player.get_aim_point(), Ui.mouse_over_ui(get_viewport()),
		false, _player.is_downed() or _player.is_dead())


func _process(delta: float) -> void:
	if _view != View.PLAY:
		return
	_update_campus_light()
	_refresh_batch_view(true, delta)
	var other_site := _occupied_multilevel as Node3D if _occupied_multilevel != null else _storey.occupied
	_sync_walked_target(_library if not _library_zone.is_empty() else other_site)
	if not _library_zone.is_empty():
		_set_hint(_library_zone + "  ·  E 交互  ·  F8 导览")
	elif _occupied_multilevel != null:
		_set_hint(_occupied_multilevel.zone_label + "  ·  F7 查看外观")
	elif _shop != null and _storey.occupied==_shop:
		_set_hint("E 搜索：后墙食品架 / 饮料冷柜 / 柜后钱箱")
	elif _storey.occupied != null and _room_search.has_building(_storey.occupied.name):
		_set_hint(_storey.zone_label + "  ·  对准家具按 E 翻找")
	elif not _storey.zone_label.is_empty():
		_set_hint(_storey.zone_label + "  ·  F7 查看外观")
	elif _shop != null and _target() == _shop:
		_set_hint("便利店样板 · 靠近双扇门按交互键 · F7 查看外观")
	elif _target() != null and _target() == _library:
		_set_hint("南廊三组入口 · E 进门  ·  F8 楼层导览")
	else:
		_set_hint("选建筑可传送 · F7 切换查看模式")
	if Ui.mouse_taken() or Replay.active or (is_instance_valid(_library) and _library.call(&"directory_is_open")):
		return
	var mouse := get_viewport().get_mouse_position()
	var origin := _play_camera.project_ray_origin(mouse)
	var direction := _play_camera.project_ray_normal(mouse)
	var aim := origin
	if absf(direction.y) > 0.0001:
		var distance := (_player.global_position.y + Feel.AIM_PLANE_OFFSET - origin.y) / direction.y
		if distance > 0.0:
			aim = origin + direction * distance
	_player.set_aim_point(aim)
	_play_camera.set_aim_point(aim)


func _target() -> Node3D:
	var index := _picker.selected - 1
	if index >= 0 and index < _targets.size():
		return _targets[index]
	return null


func _sync_walked_target(occupied: Node3D) -> void:
	if occupied == _occupied_target:
		return
	_occupied_target = occupied
	if occupied == null:
		return
	# A player can walk to another exhibit. Reflect entry once, leaving a manual
	# overview selection alone. select() never emits item_selected or teleports.
	var index := _targets.find(occupied)
	if index >= 0:
		_picker.select(index + 1)


func _set_hint(action: String) -> void:
	var target := _target()
	var exterior := target != null and bool(target.get_meta(&"preview_exterior_only", false))
	var library := target != null and target==_library
	var show_scope := (target != null and (_view == View.PLAY or target == _shop or target.has_meta(&"batch_interior_zones"))) or exterior or library
	var scope := "双层样板 · 沿木色楼梯上下楼" if target is MultiStorey else FLOOR_SCOPE
	if library:
		scope = "启卷图书与学习中心 · 六层可进入  ·  F7 切换视角"
	elif exterior:
		scope = "仅供外观验收"
	var display := scope + "\n" + action if show_scope else action
	if _hint.text != display:
		_hint.text = display


func _target_size(target: Node3D) -> Vector3:
	return target.get_meta("preview_size", Vector3(6.06, 2.6, 2.44))


func _select_target(_index: int) -> void:
	var target := _target()
	# F7 enters the exhibit currently being inspected, even after switching
	# directly between a small shop and the campus in orbit or plan view.
	if _view != View.PLAY:
		if target != null:
			_place_at_target(target,false)
		_set_view(_view)
		return
	if target != null:
		_place_at_target(target)


func _place_at_target(target: Node3D, walk_in:=true) -> void:
	if walk_in and target.has_method(&"review_play_spawn"):
		_place_player(target.call(&"review_play_spawn"),Vector3.BACK)
	elif walk_in and target.has_meta(&"preview_play_spawn"):
		_place_player(target.to_global(target.get_meta(&"preview_play_spawn")))
	elif target.has_meta(&"preview_spawn"):
		_place_player(target.to_global(target.get_meta(&"preview_spawn")))
	elif target.has_meta(&"batch_entry_spawn"):
		_place_player(target.to_global(target.get_meta(&"batch_entry_spawn")))
	elif target.name == &"CC01":
		_place_player(SPAWN)
	elif target == _shop:
		_place_player(_shop.entry_spawn())
	else:
		_place_player(target.position + Vector3(0, 0.05, _target_size(target).z * 0.5 + 3.0))


func _place_player(at: Vector3, facing:=Vector3.FORWARD) -> void:
	_player.finish_store_search()
	for site in _multilevel:
		site.layout.forget(_player)
	_player.position = at
	_player.reset_physics_interpolation()
	_player.velocity = Vector3.ZERO
	_player.set_spawn(at)
	var aim := at + Vector3.UP*Feel.AIM_PLANE_OFFSET + facing*4.
	_player.set_aim_point(aim)
	_play_camera.set_aim_point(aim)
	_play_camera.snap_follow(at)

	_refresh_batch_view(_view == View.PLAY, 0.0, true)


func _refresh_batch_view(playing: bool, delta: float, snap := false) -> void:
	_view_exclusions.clear()
	_occupied_multilevel = null
	for site in _exterior_targets:
		site.call(&"update_exterior_review", _player, _play_camera, playing)
	if playing and is_instance_valid(_library) and _library.has_method(&"library_sight_exclusions"):
		_view_exclusions.append_array(_library.call(&"library_sight_exclusions", _player, _play_camera))
	_library_zone = ""
	if playing and is_instance_valid(_library) and _library.has_method(&"review_room_label"):
		_library_zone = str(_library.call(&"review_room_label",_player))
	for site in _multilevel:
		site.update_storey_view(_play_camera, playing, delta, snap)
		_view_exclusions.append_array(site.exclusions)
		if not site.zone_label.is_empty():
			_occupied_multilevel = site
	_storey.update(_player.global_position,_play_camera,playing,delta,snap)
	_view_exclusions.append_array(_storey.exclusions)
	if _shop!=null:
		_shop.is_inside=playing and _storey.occupied==_shop


func _shortcut_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed \
			and not (event.shift_pressed or event.alt_pressed or event.meta_pressed) \
			and (event.keycode == KEY_P or event.physical_keycode == KEY_P):
		_collision_button.button_pressed = not _collision_button.button_pressed
		get_viewport().set_input_as_handled()


func _show_collisions(show_wires: bool) -> void:
	if show_wires:
		_collision_overlay = CollisionOverlay.new()
		_collision_overlay.name = "CollisionOverlay"
		add_child(_collision_overlay)
		_collision_overlay.watch(get_parent())
	elif _collision_overlay != null:
		_collision_overlay.hide()
		_collision_overlay.queue_free()
		_collision_overlay = null


func _unhandled_input(event: InputEvent) -> void:
	if Ui.mouse_taken():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F7:
		_set_view(_last_inspection if _view == View.PLAY else View.PLAY)
		get_viewport().set_input_as_handled()
		return
	if _view == View.PLAY:
		return
	if event is InputEventMouseButton and event.pressed:
		var factor := 1.0
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			factor = 0.88
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			factor = 1.0 / 0.88
		if not is_equal_approx(factor, 1.0):
			if _wide_target(_target()):
				_wide_zoom = clampf(_wide_zoom * factor, 0.20, 3.0)
			else:
				_top_size = clampf(_top_size * factor, 5.0, 240.0)
				_distance = clampf(_distance * factor, 6.0, 240.0)
			_update_inspection()
	elif event is InputEventMouseMotion and _view == View.ORBIT \
			and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_orbit_yaw = fposmod(_orbit_yaw - event.relative.x * 0.34, 360.0)
		_orbit_pitch = clampf(_orbit_pitch + event.relative.y * 0.30, 15.0, 86.0)
		_update_inspection()


func _set_view(view: View) -> void:
	_view = view
	var playing := view == View.PLAY
	_refresh_batch_view(playing, 0.0, true)
	if not playing:
		_player.finish_store_search()
	_update_campus_light()
	var selected := _target()
	_loot_controls.visible = playing or selected == null or not _wide_target(selected)
	_play_button.set_pressed_no_signal(playing)
	_orbit_button.set_pressed_no_signal(view == View.ORBIT)
	_top_button.set_pressed_no_signal(view == View.TOP)
	_input_frame.apply(Vector2.ZERO, _player.get_aim_point(), 0)
	_player.set_manual_lock(not playing)
	for layer in _play_ui:
		layer.visible = playing
		layer.process_mode = Node.PROCESS_MODE_INHERIT if playing else Node.PROCESS_MODE_DISABLED
	if playing:
		_play_camera.make_current()
		_occupied_target = null
		_set_hint("选建筑可传送 · F7 切换查看模式")
		return
	_last_inspection = view
	var target := _target()
	_wide_zoom = 1.0
	_orbit_yaw = 10.0 if target == null else _play_camera.yaw_degrees
	_orbit_pitch = 52.0 if target == null else -_play_camera.pitch_degrees
	if target != null and _wide_target(target):
		_orbit_yaw = 27.0
		_orbit_pitch = 25.0
	elif target != null:
		_top_size = maxf(TOP_SIZE, _target_size(target).z * 1.60)
		_distance = maxf(Feel.CAM_DISTANCE, _target_size(target).length() * 1.70)
	_set_hint("滚轮缩放 · F7 回到角色" if view == View.TOP else "左键环看 · 滚轮缩放 · F7 回到角色")
	_update_inspection()
	_inspect_camera.make_current()


func _update_campus_light() -> void:
	# Never mutate the gallery's WorldEnvironment. In play mode the feet,
	# not whichever item remains in the picker, determine the campus lighting.
	var campus_play := false
	var campus_inspect := false
	if _view == View.PLAY:
		var feet := _campus_ground_surface.to_local(_player.global_position)
		var half := (_campus_ground_surface.mesh as PlaneMesh).size * 0.5
		campus_play = absf(feet.x) <= half.x and absf(feet.z) <= half.y
	else:
		var focus := _target()
		campus_inspect = focus != null and focus.name == &"UNI01_LIBRARY"
	var play_env := campus_daylight if campus_play else _normal_play_environment
	var inspect_env := campus_daylight if campus_inspect else _normal_inspect_environment
	if _play_camera.environment != play_env:
		_play_camera.environment = play_env
	if _inspect_camera.environment != inspect_env:
		_inspect_camera.environment = inspect_env


func _refit_overview() -> void:
	if _view != View.PLAY and _wide_target(_target()):
		_update_inspection()


func _wide_target(focus: Node3D) -> bool:
	return focus == null or focus == _library or bool(focus.get_meta(&"preview_exterior_only", false))


func _frame_wide_target(focus: Node3D, direction: Vector3, up: Vector3) -> void:
	var points := PackedVector3Array()
	if focus == null:
		for surface: MeshInstance3D in [_ground_surface, _campus_ground_surface]:
			var ground := (surface.mesh as PlaneMesh).size
			GalleryFraming.append_box(points, surface.global_position, Vector3(ground.x, 0.0, ground.y))
		for building in _targets:
			GalleryFraming.append_box(points, building.global_position, _target_size(building))
	else:
		GalleryFraming.append_box(points, focus.global_position, _target_size(focus))
	var axes := Basis.looking_at(-direction, up)
	var frame := GalleryFraming.fit(points, axes, get_viewport().get_visible_rect().size, _review_panel.get_global_rect(), _wide_zoom)
	var center: Vector3 = frame.center
	var distance: float = frame.distance
	_inspect_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_inspect_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_inspect_camera.size = frame.height
	_inspect_camera.far = maxf(300.0, distance * 2.1)
	_inspect_camera.look_at_from_position(center + direction * distance, center, up)


func _update_inspection() -> void:
	var focus := _target()
	var center := focus.position if focus != null else Vector3.ZERO
	_inspect_camera.h_offset = 0.0
	_inspect_camera.v_offset = 0.0
	if _view == View.TOP:
		if _wide_target(focus):
			_frame_wide_target(focus, Vector3.UP, Vector3.FORWARD)
			return
		_inspect_camera.far = 300.0
		_inspect_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		_inspect_camera.size = _top_size
		_inspect_camera.look_at_from_position(center + Vector3(0, 100, 0), center, Vector3.FORWARD)
		return
	var elevation := deg_to_rad(_orbit_pitch)
	var yaw := deg_to_rad(_orbit_yaw)
	var offset := Vector3(sin(yaw) * cos(elevation), sin(elevation), cos(yaw) * cos(elevation))
	if _wide_target(focus):
		_frame_wide_target(focus, offset, Vector3.UP)
	else:
		_inspect_camera.far = 300.0
		_inspect_camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		_inspect_camera.fov = _play_camera.fov_degrees
		var look_at_target := center + Vector3.UP * _target_size(focus).y * 0.43
		_inspect_camera.look_at_from_position(look_at_target + offset * _distance, look_at_target)
