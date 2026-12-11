extends Node3D
## Runtime entrance for the V4 C0 sample. The standalone launcher mounts the
## existing Forkland terrain and does not boot or replace the multiplayer world.
const LAYOUT := "res://games/duckov/data/levels/forkland_old_street_mvp.json"
const TERRAIN_MAP := "res://forkland_character/map.tscn"
const PlayerScene := preload("res://games/duckov/scenes/player.tscn")
const PlayerScript := preload("res://games/duckov/scripts/player.gd")
const FloorPlayer := preload("res://games/duckov/scripts/level/preview_floor_traversal.gd")
const CameraScript := preload("res://games/duckov/scripts/top_down_camera.gd")
const Feel := preload("res://games/duckov/scripts/feel_tuning.gd")
const Factions := preload("res://games/duckov/scripts/raid/faction_defs.gd")
const InputFrame := preload("res://games/duckov/scripts/net/player_net_input.gd")
const NetRules := preload("res://games/duckov/scripts/net/net_defs.gd")
const Ui := preload("res://games/duckov/scripts/ui_guard.gd")
const ReviewSkin := preload("res://games/duckov/scripts/ui/duckov_skin.gd")
const StartingKit := preload("res://games/duckov/scripts/starting_kit.gd")
const Ground := preload("res://games/duckov/scripts/level/forkland_mvp_ground.gd")
const Storey := preload("res://games/duckov/scripts/level/preview_storey_view.gd")
const Doors := preload("res://games/duckov/scripts/level/batch_interior_preview.gd")
const DoorFrames := preload("res://games/duckov/scripts/level/preview_door_frames.gd")
const Rear := preload("res://games/duckov/scripts/level/preview_rear_entrance.gd")
const Shop := preload("res://games/duckov/scripts/level/shop01_interior.gd")
const RoomSearch := preload("res://games/duckov/scripts/level/preview_room_search.gd")
const StoreStock := preload("res://games/duckov/scripts/level/shop_fixture_layout.gd")
const Crate := preload("res://games/duckov/scripts/loot_container.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const HudScene := preload("res://games/duckov/scenes/hud.tscn")
const VitalsScene := preload("res://games/duckov/scenes/vitals_hud.tscn")
const InventoryScene := preload("res://games/duckov/scenes/inventory.tscn")
const MapScene := preload("res://games/duckov/scenes/map_ui.tscn")
const ForklandMap := preload("res://games/duckov/scripts/level/forkland_mvp_map.gd")

# Same PackedScenes as AssetsPreview; leave the source scene name on the child
# for its prototype-specific door, room and window metadata.
const MODELS := {
	"SHOP01": preload("res://games/duckov/scenes/shop01_playable.tscn"),
	"HOUSE01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/HOUSE01.tscn"),
	"CLINIC01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/CLINIC01.tscn"),
	"MARKET01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/MARKET01.tscn"),
	"KIOSK01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/KIOSK01.tscn"),
	"WARE02": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/WARE02.tscn"),
	"POWER01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/POWER01.tscn"),
	"GARAGE01": preload("res://games/duckov/art/level/assets_preview/interiors_b02/buildings/GARAGE01.tscn")
}

var terrain_scene: PackedScene
var land: Node3D
var player: PlayerScript
var follow: CameraScript
var ground := Ground.new()
var storey := Storey.new()
var sites := {}
var specs: Array
var outdoor_count := 0
var map_hud: ForklandMap
var spawn: Vector3
var input_frame := InputFrame.new()
var running := false
var driving_test := false
var _rooms := RoomSearch.new()
var _stores: Array[Shop] = []
var _door_installer := Doors.new()
var _exclusions: Array[RID] = []
var _readout: Label
var _timer := 0.0
var _last_ground := Vector3.ZERO
var _manages_mouse := false
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE

func _enter_tree() -> void:
	Feel.boot()
	# Feed the real player controller before its physics tick.
	process_physics_priority = -1010
	process_priority = 1

func _ready() -> void:
	_start.call_deferred()

func _exit_tree() -> void:
	if _manages_mouse:
		Input.mouse_mode = _previous_mouse_mode

func _start() -> void:
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string(LAYOUT))
	if not layout is Dictionary or layout.get("schema") != 1 or layout.sites.size() != 19:
		_fail("invalid C0 placement data")
		return
	var pack := ProjectSettings.globalize_path("res://").path_join("../WarducksTerrainLab/Forkland_2048_CharacterRun/forkland_ground.pck").simplify_path()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--terrain-pack="):
			pack = arg.trim_prefix("--terrain-pack=")
	if not FileAccess.file_exists(pack) or not ProjectSettings.load_resource_pack(pack, false):
		_fail("cannot mount the Forkland terrain pack: " + pack)
		return
	terrain_scene = ResourceLoader.load(TERRAIN_MAP, "PackedScene") as PackedScene
	if terrain_scene == null:
		_fail("missing terrain scene " + TERRAIN_MAP)
		return
	get_window().title = "Warducks · 岔口集旧街 MVP"
	specs = layout.sites
	land = terrain_scene.instantiate()
	land.name = "ForklandTerrain"
	add_child(land)
	land.set_physics_process(false)
	land.set_process_unhandled_key_input(false)
	var terrain_pawn: Node3D = land.get("pawn")
	terrain_pawn.free()
	var terrain_camera: Camera3D = land.get("cam")
	terrain_camera.current = false
	var lab_readout: Label = land.get("label")
	lab_readout.hide()
	if not ground.setup(land, specs, layout.streets):
		_fail("cannot assemble terrain and street surfaces")
		return

	player = PlayerScene.instantiate() as PlayerScript
	player.set_script(FloorPlayer)
	player.name = "Player"
	player.stock_vehicle_supplies = false
	player.keep_equipment_on_death = true
	player.collision_mask = 1
	player.net_id = 1
	player.add_to_group(NetRules.GROUP_LOCAL)
	player.add_to_group(NetRules.GROUP_AVATAR)
	player.add_to_group(&"player")
	player.set_net_input(input_frame)
	spawn = ground.at(Ground.xz(layout.spawn), 0.07)
	player.position = spawn
	add_child(player)
	Factions.assign(player, Factions.ALLY)
	land.set("pawn", player)

	follow = CameraScript.new()
	follow.name = "GameplayCamera"
	follow.target = player
	follow.pitch_degrees = -35.0
	follow.yaw_degrees = 45.0
	follow.orthographic = true
	follow.ortho_size = 12.0
	follow.avoid_clipping = false
	follow.set_distance(28.0)
	add_child(follow)
	follow.make_current()
	player.set_view_yaw(follow.yaw_rad())
	follow.cutaway_exclusions = _exclusions
	player.get_node("Silhouette").cutaway_exclusions = _exclusions
	storey.setup(player, null)
	player.zone_hint_provider = _zone_hint

	var buildings := Node3D.new()
	buildings.name = "Buildings"
	add_child(buildings)
	var interior_fixtures: Array[Node] = []
	for row: Dictionary in specs:
		var id: String = row.id
		if sites.has(id) or not MODELS.has(row.ar):
			_fail("duplicate building id or missing scene: " + id)
			return
		var model := _place(buildings, row)
		sites[id] = model
		if row.mode in ["入室", "深搜"] and row.ar not in ["SHOP01", "WARE02"]:
			interior_fixtures.append(model)
		_add_crates(model, row)
	if not _setup_ui(layout.streets):
		_fail("cannot load the Forkland map layers")
		return
	_place_player(spawn)
	running = true

	# Fixture placement checks real PhysicsServer collision, after the solids
	# and each shop's deferred fixture installation have both settled.
	for i in 4:
		await get_tree().physics_frame
	_rooms.install_sites(interior_fixtures, player, RoomSearch.FIRST_SEED)
	for shop in _stores:
		StoreStock.restock_preview(shop, shop.store_id, RoomSearch.FIRST_SEED)
	var furniture := get_tree().get_nodes_in_group(Fixture.GROUP).size()
	print("FORKLAND_MVP_READY buildings=%d tiles=64 graded_samples=%d rebuilt_tiles=%d furniture=%d outdoor_crates=%d" % [
		sites.size(), ground.changed, ground.rebuilt_tiles, furniture, outdoor_count
	])
	if "--mvp-check" in OS.get_cmdline_user_args():
		var probe := load(pack.get_base_dir().path_join("check_old_street_mvp.gd")) as Script
		if probe == null:
			_fail("cannot load playtest verifier")
			return
		await probe.new().run(self)

func _place(parent: Node3D, row: Dictionary) -> Node3D:
	var id: String = row.id
	var model := (MODELS[row.ar] as PackedScene).instantiate() as Node3D
	var plot := Node3D.new()
	plot.name = id
	var p := Ground.xz(row.p)
	plot.position = Vector3(p.x, float(row.y), p.y)
	plot.rotation.y = deg_to_rad(float(row.yaw))
	plot.set_meta(&"display_name", row.name)
	model.name = row.ar
	model.set_meta(&"forkland_site_id", id)
	model.set_meta(&"preview_size", Vector3(float(row.w), 5.5, float(row.d)))
	if model is Shop:
		model.store_id = id
		model.set_meta(&"entrance_id", id + "/D01")
		if row.mode == "地标":
			model.set_meta(&"forkland_closed_landmark", true)
		else:
			model.set_meta(&"fixed_search_stock", true)
			_stores.append(model)
	parent.add_child(plot)
	plot.add_child(model)
	DoorFrames.install(model)
	_door_installer.install_doors(model)
	Rear.install(model, follow)
	storey.register(model)
	return model

func _add_crates(model: Node3D, row: Dictionary) -> void:
	for spec: Array in row.get("crates", []):
		var c := Crate.new()
		c.name = "Supply%02d" % (outdoor_count + 1)
		model.add_child(c)
		var point := model.to_global(Vector3(float(spec[0]), 0.0, float(spec[1])))
		var xz := Vector2(point.x, point.z)
		# Use the real apron/floor on open shelters, not the arbitrary plan Y.
		if row.ar in ["MARKET01", "WARE02"]:
			point.y = model.global_position.y + (0.05 if row.ar == "MARKET01" else 0.07)
		else:
			point.y = ground.ground_at(xz) + 0.025
		c.global_position = point
		c.set_meta(&"forkland_site_id", row.id)
		var goods: Array[Stack] = []
		for id: String in spec[3]:
			goods.append(Stack.new(Items.item_by_id(id), 1))
		c.setup(Items.item_by_id("container_s"), goods)
		c.search.label = str(spec[2])
		c.rotation = Vector3.ZERO
		outdoor_count += 1

func _setup_ui(streets: Array) -> bool:
	if DisplayServer.get_name() != "headless":
		ReviewSkin.install_cursor()
	var inv := player.get_inventory()
	var weapon := player.get_weapon()
	StartingKit.ensure(inv, "Forkland MVP")
	weapon.setup_from_equipment(inv.equipment)
	var hud_layer := HudScene.instantiate()
	add_child(hud_layer)
	var hud: Node = hud_layer.get_node("Panel")
	hud.setup(player, weapon, follow)
	player.set_hud(hud)
	var vitals := VitalsScene.instantiate()
	add_child(vitals)
	vitals.get_node("Panel").setup(player.get_attributes())
	var inventory := InventoryScene.instantiate()
	add_child(inventory)
	inventory.get_node("Panel").setup(inv)
	var map_layer := MapScene.instantiate()
	var panel := map_layer.get_node("Panel")
	panel.set_script(ForklandMap)
	map_hud = panel as ForklandMap
	add_child(map_layer)
	if not map_hud.setup_forkland(player, specs, streets, spawn):
		return false

	var info := CanvasLayer.new()
	info.name = "OldStreetInfo"
	add_child(info)
	var box := PanelContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.10, 0.075, 0.89)
	style.set_corner_radius_all(5)
	style.set_content_margin_all(11.0)
	box.add_theme_stylebox_override("panel", style)
	info.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	box.offset_bottom = -124
	box.offset_top = -124
	box.offset_left = 24
	box.offset_right = 24
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_readout = Label.new()
	_readout.add_theme_color_override("font_color", Color("#e7edcf"))
	_readout.add_theme_font_size_override("font_size", 15)
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_readout)
	_manages_mouse = DisplayServer.get_name() != "headless"
	if _manages_mouse:
		_previous_mouse_mode = Input.mouse_mode
		_update_mouse_mode(false)
	return true

func _place_player(p: Vector3) -> void:
	player.global_position = p
	player.set_spawn(p)
	player.velocity = Vector3.ZERO
	player.set("_fall_apex", p.y)
	player.set("_was_on_floor", true)
	player.reset_physics_interpolation()
	var aim := p + Vector3(0, Feel.AIM_PLANE_OFFSET, 3)
	player.set_aim_point(aim)
	follow.set_aim_point(aim)
	follow.snap_follow(p)
	_last_ground = p

func _physics_process(_dt: float) -> void:
	if not running:
		return
	if not driving_test:
		input_frame.poll(player.get_aim_point(), Ui.mouse_over_ui(get_viewport()), false, player.is_downed() or player.is_dead())
	var p := player.global_position
	if maxf(absf(p.x), absf(p.z)) > 1023.0 or p.y < -40.0:
		_place_player(_last_ground)
	elif player.is_on_floor():
		_last_ground = p
	land.set("focus", Vector2(p.x, p.z))
	land.call("scatter")

func _process(delta: float) -> void:
	if not running:
		return
	storey.update(player.global_position, follow, true, delta)
	for shop in _stores:
		shop.is_inside = storey.occupied == shop
	_exclusions.assign(storey.exclusions)
	var ui_open := Ui.mouse_taken()
	_update_mouse_mode(ui_open)
	if not driving_test and not ui_open:
		var mouse := get_viewport().get_mouse_position()
		var from := follow.project_ray_origin(mouse)
		var ray := follow.project_ray_normal(mouse)
		if ray.y < -0.0001:
			var aim := from + ray * ((player.global_position.y + Feel.AIM_PLANE_OFFSET - from.y) / ray.y)
			player.set_aim_point(aim)
			follow.set_aim_point(aim)
	_timer -= delta
	_readout.get_parent().visible = not ui_open
	if _timer <= 0.0:
		_timer = 0.12
		var p := player.global_position
		_readout.text = "岔口集旧街  /  %s\nWASD 移动 · E 交互 · Tab 背包 · M 地图\nX %.1f   Z %.1f   高程 %.1f m   ·   F6 回岔路  F7 到集市" % [_zone_hint(), p.x, p.z, p.y]

func _update_mouse_mode(ui_open: bool) -> void:
	if not _manages_mouse:
		return
	# Hide only the cursor image; keep the absolute pointer for aiming and the minimap.
	var mode := Input.MOUSE_MODE_VISIBLE if ui_open else Input.MOUSE_MODE_HIDDEN
	if Input.mouse_mode != mode:
		Input.mouse_mode = mode

func _zone_hint() -> String:
	if is_instance_valid(storey.occupied):
		return str(storey.occupied.get_parent().get_meta(&"display_name")) + " · " + storey.zone_label
	for zone in storey.sites:
		if zone.in_open_zone:
			return str(zone.root.get_parent().get_meta(&"display_name")) + " · " + zone.label
	return "室外"

func _unhandled_key_input(event: InputEvent) -> void:
	if not running or not event.pressed or event.echo:
		return
	if event.keycode == KEY_F6:
		_place_player(spawn)
	elif event.keycode == KEY_F7:
		_place_player(ground.at(Vector2(26.0, 96.0), 0.05))
	else:
		return
	get_viewport().set_input_as_handled()

func _fail(why: String) -> void:
	push_error("FORKLAND_MVP_FAIL " + why)
	get_tree().quit(3)

