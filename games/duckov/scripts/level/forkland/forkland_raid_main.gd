extends "res://games/duckov/scripts/main.gd"
## Keeps the shared raid services and the Main/NetService RPC path.
const ForklandTerrain := preload("res://games/duckov/scripts/level/forkland/forkland_terrain.gd")
const Buildings := preload("res://games/duckov/scripts/level/forkland/forkland_buildings.gd")
const RoomSearch := preload("res://games/duckov/scripts/level/preview_room_search.gd")
const LocalMap := preload("res://games/duckov/scripts/level/forkland_mvp_map.gd")
const Avatar := preload("res://games/duckov/scripts/player.gd")
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const Factions := preload("res://games/duckov/scripts/raid/faction_defs.gd")
const Door := preload("res://games/duckov/scripts/level/building_swing_door.gd")
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const Zones := preload("res://games/duckov/scripts/ai/rust/zone_map.gd")
const Fog := preload("res://games/duckov/scripts/ai/rust/rust_fog.gd")
const Wire := preload("res://games/duckov/scripts/ai/rust/rust_wire.gd")
const Guard := preload("res://games/duckov/scripts/ui_guard.gd")
const FieldOrders := preload("res://games/duckov/scripts/ai/offline_field_orders.gd")
const FieldArsenal := preload("res://games/duckov/scripts/level/forkland/field_arsenal.gd")
const FieldVisual := preload("res://games/duckov/scripts/character/field_m4_visual.gd")
const FieldItems := preload("res://games/duckov/scripts/item_registry.gd")
const SITE_DATA := preload("res://games/duckov/data/levels/forkland_old_street_layout.tres")
const FACTION_DATA := preload("res://games/duckov/data/faction_forkland.tres")
## Old builds with the Rust raid must not join this different world layout.
const NETWORK_MAP_ID := "forkland-terrain-v2"

var _map_hud: LocalMap
var _buildings := Buildings.new()
var _rooms := RoomSearch.new()
var _capsule: CapsuleShape3D
var _local_cutaway: Array[RID] = []
var _previous_level_id := ""
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _owns_cursor := false
var _street_box_count := 0
var _orders: FieldOrders

func _enter_tree() -> void:
	_previous_level_id = LEVEL_REGISTRY.current_id()
	LEVEL_REGISTRY.set_current("forkland")
	Factions.set_level_data(FACTION_DATA)
	# These registries outlive scenes; a trip back from the legacy world must
	# not carry its rust damage, wire growth or zones into the terrain rebuild.
	Zones.clear()
	Fog.clear()
	Wire.clear()

func _exit_tree() -> void:
	Factions.set_level_data(null)
	LEVEL_REGISTRY.set_current(_previous_level_id)
	Zones.clear()
	NetSession.raid_map_id = "world"
	if _owns_cursor:
		Input.mouse_mode = _previous_mouse_mode

func _ready() -> void:
	var land := _terrain as ForklandTerrain
	if not land.build(SITE_DATA.data.sites, SITE_DATA.data.streets):
		_abort("terrain")
		return
	var site_root := Node3D.new()
	site_root.name = "OldStreetBuildings"
	add_child(site_root)
	if not _buildings.place(site_root, SITE_DATA.data.sites, _camera, false):
		_abort("buildings")
		return
	var spawn := Factions.respawn_circle(Factions.ALLY)
	_level.spawn_position = land.ground.at(Vector2(spawn.x, spawn.z))
	_level.collision_bodies = 1 + site_root.find_children("*", "StaticBody3D", true, false).size()
	var shape := (get_node("Player/CollisionShape3D") as CollisionShape3D).shape
	_capsule = shape as CapsuleShape3D
	_camera.cutaway_exclusions = _local_cutaway
	if DisplayServer.get_name() != "headless":
		_previous_mouse_mode = Input.mouse_mode
		_owns_cursor = true
		get_window().title = "Warducks · 岔口集旧街"
	NetSession.raid_map_id = NETWORK_MAP_ID
	super._ready()
	if _net.role in [Rules.Role.CLIENT, Rules.Role.LISTEN]:
		for child in get_children():
			_bind_network_visual(child)
		child_entered_tree.connect(_bind_network_visual)

func _bind_network_visual(child: Node) -> void:
	if child is Avatar:
		# NetService assigns id and role after add_child(); do not bind a discarded preset.
		_add_field_visual.call_deferred(child.get_instance_id())

func _add_field_visual(instance: int) -> void:
	var unit := instance_from_id(instance) as Avatar
	if not is_instance_valid(unit) or unit.is_queued_for_deletion() or unit.net_id <= 0 or _net.avatar(unit.net_id) != unit or unit.has_node("FieldM4Visual"):
		return
	var visual := FieldVisual.new()
	visual.name = "FieldM4Visual"
	unit.add_child(visual)
	visual.bind(unit)

func _setup_environment() -> void:
	# Keep the approved terrain sky and the regular WeatherView profile.
	pass

func grant_map_starting_supplies(inv: Node) -> void:
	# Called only by the fresh-kit grant. Reconnection, control swaps and the client
	# mirror must not grant a second item. Other maps retain their usual grid layout.
	if _net != null and Rules.simulates(_net.role):
		var item := FieldItems.item_by_id("acc_muzzle_ref_link")
		if item != null:
			inv.call("pickup", item, 1)

func _bind_local(p: Avatar) -> void:
	var changed := is_instance_valid(p) and p != _player
	super._bind_local(p)
	if not changed:
		return
	_buildings.view.setup(p, null)
	p.zone_hint_provider = _local_zone
	p.get_node("Silhouette").cutaway_exclusions = _local_cutaway

func _setup_map_hud() -> void:
	var layer := MAP_SCENE.instantiate()
	var panel := layer.get_node("Panel")
	panel.set_script(LocalMap)
	add_child(layer)
	_map_hud = panel as LocalMap
	if not _map_hud.setup_forkland(_player, SITE_DATA.data.sites, SITE_DATA.data.streets, _level.spawn_position):
		_abort("map")

func _setup_world() -> void:
	# Build only the contents explicitly placed on this map. The default raid
	# also generates placeholder landmarks, training targets and zone loot.
	get_node("WeatherView").call("set_profile", LEVEL_REGISTRY.current().weather_profile)
	_spawn_vehicles()
	if Rules.simulates(_net.role):
		_street_box_count = _buildings.add_supplies(SITE_DATA.data.sites, (_terrain as ForklandTerrain).ground)
		_net.note_loot()
	if _net.role == Rules.Role.OFFLINE and is_instance_valid(_player):
		var arsenal := FieldArsenal.new()
		arsenal.name = "FieldArsenal"
		add_child(arsenal)
		if not arsenal.install((_terrain as ForklandTerrain).ground, _level.spawn_position, _net.role):
			arsenal.queue_free()
			push_error("Forkland trial supplies failed to initialize")
		_add_field_visual(_player.get_instance_id())
		_orders = FieldOrders.new()
		_orders.name = "FieldOrders"
		add_child(_orders)
		_orders.bind(_player, _camera, _terrain)
	# Static bodies enter the broadphase before the search stances are tested.
	for i in 2:
		await get_tree().physics_frame
	_rooms.install_geometry(_buildings.interiors, _capsule, _player)
	if Rules.simulates(_net.role):
		_restock_rooms()
	var fixtures := get_tree().get_nodes_in_group(Fixture.GROUP).size()
	print("FORKLAND_RAID_READY role=%s sites=%d tiles=%d doors=%d fixtures=%d supplies=%d" % [
		Rules.Role.keys()[_net.role], _buildings.sites.size(), (_terrain as ForklandTerrain).draw_tiles.get_child_count(),
		get_tree().get_nodes_in_group(Door.GROUP).size(), fixtures, _street_box_count])

func _spawn_targets() -> void:
	pass

func _setup_raid_service() -> void:
	pass

func _setup_raid_panel() -> void:
	pass

func _spawn_core() -> void:
	# A late multiplayer digest also calls ensure_core(), which calls here.
	pass

func _restock_rooms() -> void:
	if Rules.simulates(_net.role):
		_rooms.restock(NetSession.round_seed, true)

func _process(delta: float) -> void:
	super._process(delta)
	if not is_instance_valid(_player) or _terrain == null:
		return
	(_terrain as ForklandTerrain).scatter(_player.global_position)
	if _owns_cursor:
		var mode := Input.MOUSE_MODE_VISIBLE if Guard.mouse_taken() or (_orders != null and _orders.commanding) else Input.MOUSE_MODE_HIDDEN
		if Input.mouse_mode != mode:
			Input.mouse_mode = mode

func _update_occlusion() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var view := _buildings.view
	view.update(_player.global_position, _camera, true, get_process_delta_time())
	_local_cutaway.assign(view.exclusions)
	for shop in _buildings.shops:
		shop.is_inside = view.occupied == shop

func _local_zone() -> String:
	var view := _buildings.view
	if is_instance_valid(view.occupied):
		return str(view.occupied.get_parent().get_meta(&"display_name")) + " · " + view.zone_label
	for zone in view.sites:
		if zone.in_open_zone:
			return str(zone.root.get_parent().get_meta(&"display_name")) + " · " + zone.label
	return ""

func _abort(step: String) -> void:
	push_error("FORKLAND_RAID_FAILED " + step)
	set_process(false)
	get_tree().quit(4)
