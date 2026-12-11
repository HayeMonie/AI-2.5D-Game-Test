extends Node3D
## One physical fixture, one lease and one stock list. The two island faces share all three.
const Search := preload("res://games/duckov/scripts/level/shop_fixture_search.gd")
const Stack := preload("res://games/duckov/scripts/item_stack.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const GridInventory := preload("res://games/duckov/scripts/inventory.gd")
const GridLayout := preload("res://games/duckov/scripts/search_grid_layout.gd")
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const Sfx := preload("res://games/duckov/scripts/procedural_sfx.gd")
const GROUP := &"store_search_fixtures"
const REACH := 1.0

var fixture_id: String
var kind: String
var title: String
var search := Search.new()
var user_id := 0
var session := 0
var known_done := false
var remaining := 0
var touched := false
var _actor: Node3D
var _rows: Array = [] # [stable key, item id, count, display family]; keys are never recycled.
var _storage: GridInventory
var _stock_tags := {} # ItemStack -> [stable key, display family]
var _next_key := 1
var _view_keys: Array[int] = []
var _face_x := 0.0
var _half_width := 0.5
var _depth := 0.3
var _signs: Array = [1]
var _front: Node3D
var _glass: Node3D
var _marker: Node3D
var _highlight: MeshInstance3D
var _caption: Label3D
var _initial: Dictionary = {}
var _store: Node3D
var _fixed_bounds: Rect2
var _room_rects: Array = []
var _floor_y := 0.0
var _floor_gate: Callable
var _hand_y := 0.91
var _hint_y := 1.18
var _room_fixture := false
var _allow_empty := false
var _show_empty := false
var _stock_time := 0.0

func setup(id: String, type: String, caption: String, seconds: float, rows: Array, store: Node3D, room: Rect2, access: Dictionary = {}) -> void:
	fixture_id = id
	kind = type
	title = caption
	_store = store
	_fixed_bounds = room
	_front = get_parent() as Node3D
	_stock_time = seconds
	_allow_empty = type == "till"
	search.name = "SearchState"
	add_child(search)
	var dims := _grid_size()
	search.setup(self, title, seconds, dims.x, dims.x * dims.y)
	search.remove_from_group(Search.GROUP) # Radius-only selection is for legacy boxes and corpses.
	match kind:
		"pantry": _half_width = 0.795; _depth = 0.255
		"island": _half_width = 0.74; _depth = 0.435; _signs = [1, -1]
		"cooler":
			_half_width = 0.55; _depth = 0.315
			_glass = _front.get_node("GlassDoor")
		"till":
			_half_width = 0.24; _depth = 0.33; _signs = [-1]
			_face_x = (_front.get_node("CashRegister") as Node3D).position.x
	if not access.is_empty():
		_room_fixture = true
		_room_rects = access.rects
		_floor_y = access.floor_y
		_floor_gate = access.get("floor_gate", Callable())
		_signs = access.sides
		_half_width = access.half_width
		_depth = access.depth
		_hand_y = access.hand_y
		_hint_y = access.hint_y
		_allow_empty = access.get("empty_once", false)
		_show_empty = access.get("open_stock", false)
		search.base_time = 0.7 if rows.is_empty() and _allow_empty else seconds
	_set_rows(rows)
	_create_marker()
	add_to_group(GROUP)
	set_process(false)
	var service := _service()
	if service != null: service.call("register_store_fixture", self)

func _set_rows(rows: Array) -> void:
	_rows.clear()
	_initial.clear()
	for row in rows:
		_rows.append(row.duplicate())
		_initial[row[3]] = int(_initial.get(row[3], 0)) + 1
	if kind != "till":
		_build_storage()
	remaining = _rows.size()


func _build_storage() -> void:
	var dims := _grid_size()
	var layout := GridLayout.new()
	layout.reset(dims.x, dims.y)
	_stock_tags.clear()
	_next_key = 1
	for row in _rows:
		var item := Items.item_by_id(str(row[1]))
		if item == null:
			continue
		var key := int(row[0])
		layout.place(key, item.grid_size())
		_stock_tags[Stack.new(item, int(row[2]))] = [key, row[3]]
		_next_key = maxi(_next_key, key + 1)
	_storage = GridInventory.new(layout.columns * layout.rows, layout.columns)
	for stack: Stack in _stock_tags:
		var place: Array = layout.placements[_stock_tags[stack][0]]
		_storage.cells[place[0]] = stack
		_storage.set_rotated(place[0], place[2])
	_sync_storage_rows()


func _sync_storage_rows() -> void:
	if _storage == null:
		return
	_rows.clear()
	var tags := {}
	for stack: Stack in _storage.cells:
		if stack == null or stack.is_empty():
			continue
		var tag: Array = _stock_tags.get(stack, [])
		if tag.is_empty():
			# A player's deposited item counts as loot but does not add a display prop.
			tag = [_next_key, ""]
			_next_key += 1
		tags[stack] = tag
		_rows.append([tag[0], stack.data.id, stack.count, tag[1]])
	_stock_tags = tags


## Only the offline gallery starts a new round in the same scene.
func replace_preview_stock(rows: Array, empty_once: bool) -> void:
	if not authority() or _service() != null:
		return
	_replace_stock(rows, empty_once)


func replace_raid_stock(rows: Array, empty_once: bool) -> void:
	if _service() == null or not authority():
		return
	_replace_stock(rows, empty_once)
	_publish()


func _replace_stock(rows: Array, empty_once: bool) -> void:
	if is_instance_valid(_actor):
		_actor.call("finish_store_search")
	session += 1
	known_done = false
	touched = false
	_allow_empty = empty_once
	search.abort()
	var dims := _grid_size()
	search.reset_grid(dims.x, dims.x * dims.y)
	search.base_time = 0.7 if _room_fixture and rows.is_empty() and empty_once else _stock_time
	_set_rows(rows)
	mark(null, false, "")

func _create_marker() -> void:
	# Follow the fixture's visibility, including the exterior privacy view.
	_marker = Node3D.new()
	_marker.name = "Hint_" + str(_front.name)
	add_child(_marker)
	_highlight = MeshInstance3D.new()
	var strip := BoxMesh.new()
	strip.size = Vector3(_half_width * 1.65, 0.033, 0.022)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("#ffe4a1")
	strip.material = mat
	_highlight.mesh = strip
	_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_highlight.visible = false
	_marker.add_child(_highlight)
	_caption = Label3D.new()
	_caption.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_caption.modulate = Color("#cdd3d8")
	_caption.font_size = 38
	_caption.pixel_size = 0.004
	_marker.add_child(_caption)
	mark(null, false, "")

func set_building_focus(active:bool)->void:
	_highlight.visible=active

func mark(who: Node3D, _selected: bool, note: String) -> void:
	_caption.visible = not note.is_empty()
	if who == null:
		return
	_marker.global_transform = global_transform
	var side := signf(to_local(who.global_position).z) if _signs.size() > 1 else float(_signs[0])
	var h := 1.035 if kind == "till" else _hint_y
	_highlight.position = Vector3(_face_x, h, side * (_depth + 0.016))
	_caption.position = _highlight.position + Vector3.UP * 0.22
	_caption.text = note

func building_focus_roots()->Array:
	if kind=="till":return [_front.get_node("CashRegister")]
	return [_front]

func _family_levels() -> Dictionary:
	var live := {}
	for row in _rows:
		if _initial.has(row[3]):
			live[row[3]] = int(live.get(row[3], 0)) + 1
	var levels := {}
	for family in live:
		levels[family] = 2 if int(live[family]) == int(_initial[family]) else 1
	return levels

func _process(delta: float) -> void:
	var target := -0.30 if user_id != 0 else 0.0
	_glass.rotation.y = move_toward(_glass.rotation.y, target, delta * 1.5)
	if is_equal_approx(_glass.rotation.y, target):
		set_process(false)

func _animate(previous: int) -> void:
	if _glass != null:
		set_process(true)
	if previous == 0 and user_id != 0 and DisplayServer.get_name() != "headless":
		var local := get_tree().get_first_node_in_group(Rules.GROUP_LOCAL) as Node3D
		if local != null and local.global_position.distance_squared_to(global_position) < 12.25:
			if kind in ["till", "room_drawer"]: Sfx.play_click()
			elif kind in ["cooler", "room_cooler"]: Sfx.play_open()
			else: Sfx.play_pack()

## The observation ray is from the character's hand, not the camera (a hidden wall still blocks it).
## Return INF for an invalid side, floor, reach or sight line; smaller scores mean nearer crosshair.
func score(who: Node3D, aim_required := true, aim_at := Vector3.INF) -> float:
	if _floor_gate.is_valid() and not bool(_floor_gate.call(who)):
		return INF
	var feet := to_local(who.global_position)
	if absf(feet.y) > 0.65 or absf(feet.x - _face_x) > _half_width + REACH or absf(feet.z) > _depth + REACH + 0.03:
		return INF
	var local_feet := _store.to_local(who.global_position)
	var on_plan := Vector2(local_feet.x, local_feet.z)
	if _room_fixture:
		if absf(local_feet.y - _floor_y) > 0.46 or not _room_rects.any(func(r: Rect2) -> bool: return r.has_point(on_plan)):
			return INF
	elif not _fixed_bounds.has_point(on_plan):
		return INF
	var side := 1 if feet.z > 0 else -1
	if not _signs.has(side) or absf(feet.z) < _depth - 0.025:
		return INF
	var edge_x := clampf(feet.x, _face_x - _half_width, _face_x + _half_width)
	var reach := Vector2(feet.x - edge_x, absf(feet.z) - _depth).length()
	if reach > REACH:
		return INF
	var penalty := 0.0
	if aim_required:
		var aim := to_local(aim_at if aim_at.is_finite() else who.call("get_aim_point"))
		var dir := Vector2(aim.x - feet.x, aim.z - feet.z).normalized()
		if -dir.y * side < 0.34:
			return INF
		var yaw: float = who.call("get_facing_yaw")
		var front := global_basis.inverse() * Vector3(sin(yaw), 0, cos(yaw))
		# At point-blank range the player controller deliberately stops turning to the cursor.
		if -front.z * side < 0.05 and Vector2(aim.x-feet.x, aim.z-feet.z).length() >= 0.6:
			return INF
		var aimed_x := feet.x + dir.x * (side * _depth - feet.z) / dir.y
		var off := absf(aimed_x - _face_x)
		if off > _half_width + 0.22:
			return INF
		penalty = maxf(0.0, off - _half_width) * 5.0 + off * 0.38
	var then := to_global(Vector3(edge_x, _hand_y, side * (_depth + 0.025)))
	var ray := PhysicsRayQueryParameters3D.create(who.global_position + Vector3.UP * 0.94, then, 1)
	ray.hit_from_inside = _room_fixture
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if not hit.is_empty() and not _front.is_ancestor_of(hit.collider):
		return INF
	return penalty + 0.15 * reach

func available() -> bool:
	return user_id == 0 and (remaining > 0 or _allow_empty or known_done)

func action_label() -> String:
	if remaining == 0 and known_done:
		return "E · 查看%s（空）" % title
	return "E · " + ("翻找" if kind in ["till","island","room_bag"] else "搜索") + title

func _grid_size() -> Vector2i:
	match kind:
		"till": return Vector2i(2, 2)
		"island", "room_island": return Vector2i(4, 2)
		"pantry", "cooler", "room_cooler", "room_shelf": return Vector2i(3, 3)
	return Vector2i(3, 2)

func status_note() -> String:
	if user_id != 0: return "有人正在翻找"
	if _room_fixture:
		if known_done: return "已搜过：里面是空的" if _allow_empty else "已搜空"
		return "无可搜物资" if _show_empty else ""
	if kind == "till": return "钱箱是空的"
	if touched: return "已搜空"
	return "没有可搜物资"

func _service() -> Node:
	if not is_inside_tree(): return null
	return get_tree().get_first_node_in_group(Rules.GROUP_SERVICE)

func authority() -> bool:
	if not is_inside_tree(): return false
	var svc := _service()
	return Rules.simulates(int(svc.get("role"))) if svc != null else multiplayer.is_server()

func acquire(p: Node3D, aim_at := Vector3.INF) -> bool:
	if not authority() or not available() or p.get("_search") != null or p.call("is_downed") or p.call("is_dead") or p.call("is_riding") or p.call("is_manual_locked") or not is_finite(score(p, true, aim_at)):
		return false
	_actor = p
	user_id = maxi(1, int(p.get("net_id")))
	session += 1
	_actor.tree_exiting.connect(_owner_exiting, CONNECT_ONE_SHOT)
	search.mirror = false
	search.searched = known_done
	p.call("_begin_search", search)
	_animate(0)
	_publish()
	_send_view("open")
	return true

func _owner_exiting() -> void:
	release(_actor, false)

func release(p: Node3D, notify := true) -> void:
	if not authority() or _actor == null or _actor != p:
		return
	if notify: _send_view("close")
	if _actor.tree_exiting.is_connected(_owner_exiting):
		_actor.tree_exiting.disconnect(_owner_exiting)
	var prev := user_id
	_actor = null
	user_id = 0
	search.cancel()
	_animate(prev)
	_publish()

func holds(p: Node3D, token: int) -> bool:
	return _actor == p and token == session and p != null and p.get("_search") == search


func search_grid_inventory() -> GridInventory:
	return null if search.mirror else _storage


func search_entries() -> Array[Stack]:
	var entries: Array[Stack] = []
	if search.mirror:
		return entries
	if _storage != null:
		for stack: Stack in _storage.cells:
			if stack != null and not stack.is_empty():
				entries.append(stack)
		return entries
	for row in _rows:
		entries.append(Stack.new(Items.item_by_id(row[1]), int(row[2])))
	return entries

func search_grid_keys() -> Array[int]:
	var keys: Array[int] = []
	for row in _rows:
		keys.append(int(row[0]))
	return keys

func search_take(index: int, comp: Node) -> bool:
	if not authority() or not is_instance_valid(_actor) or _actor.call("get_inventory") != comp or not is_finite(score(_actor, false)) or index < 0 or index >= _rows.size():
		return false
	var row: Array = _rows[index]
	# Existing pickup can partially insert a stack. Preflight every unit, so failure debits neither ledger.
	var item = Items.item_by_id(row[1])
	if item == null or int(row[2]) > item.max_stack or not comp.backpack.can_fit(item):
		return false
	if int(row[2]) > 1 and int(comp.backpack.find_spot_for(item.grid_size()).get("x", -1)) < 0:
		var room := 0
		for current in comp.backpack.cells:
			if current != null and current.data == item:
				room += item.max_stack - int(current.count)
		if room < int(row[2]): return false
	if not comp.pickup_stack(Stack.new(item, row[2])):
		return false
	_rows.remove_at(index)
	return true

func slot_key(i: int) -> int:
	if search.mirror:
		return _view_keys[i] if i >= 0 and i < _view_keys.size() else -1
	return int(_rows[i][0]) if i >= 0 and i < _rows.size() else -1

func transfer_items(p: Node3D, token: int, into_search: bool, from: int, to: int,
		source_stamp: Array, dest_stamp: Array) -> String:
	if not _can_exchange(p, token):
		return "搜索已结束或容器超出交互范围"
	var reason := search.transfer(p.call("get_inventory"), into_search, from, to, source_stamp, dest_stamp)
	if reason.is_empty():
		stock_changed()
	return reason

func _can_exchange(p: Node3D, token: int) -> bool:
	return authority() and holds(p, token) and not p.call("is_downed") and not p.call("is_dead") \
		and not p.call("is_manual_locked") and not p.call("is_riding") and is_finite(score(p, false))

func take_keys(p: Node3D, token: int, keys: Array) -> int:
	if not _can_exchange(p, token):
		return 0
	var got := 0
	for k in keys:
		for i in _rows.size():
			if slot_key(i) == k:
				if search.take(i, p.call("get_inventory")): got += 1
				break
	return got

func checkpoint() -> void:
	if search.searched and not known_done:
		known_done = true
		touched = true
		_publish()
	_send_view("sync")

func stock_changed() -> void:
	_sync_storage_rows()
	remaining = _rows.size()
	touched = true
	if remaining == 0:
		known_done = true
		search.searched = true
		search.progress = 1.0
	_publish()
	_send_view("sync")

func public_state() -> Array:
	return [fixture_id, session, user_id, remaining, touched, known_done, _family_levels()]

func _publish() -> void:
	var svc := _service()
	if svc != null:
		svc.call("publish_store_fixture", public_state())

func apply_public(state: Array) -> void:
	var prev := user_id
	session = int(state[1]); user_id = int(state[2]); remaining = int(state[3])
	touched = state[4]; known_done = state[5]
	if prev != user_id: _animate(prev)

func _send_view(op: String) -> void:
	var svc := _service()
	if svc != null and user_id > 1:
		var data := []
		if op != "close":
			var keys: Array[int] = []
			for i in search.slot_count():
				keys.append(slot_key(i) if search.is_revealed(i) else -1)
			data = [keys, search.view_snapshot()]
		svc.call("send_store_view", user_id, fixture_id, session, op, data)

func apply_view(p: Node3D, token: int, op: String, data: Array) -> void:
	if authority() or token != session:
		return
	if op == "close":
		if p.get("_search") == search: p.call("finish_store_search", false)
		return
	if user_id != int(p.get("net_id")) or data.size() != 2:
		return
	if op == "sync" and p.get("_search") != search: return
	search.mirror = true
	if op == "open" and p.get("_search") == null:
		p.call("_begin_search", search)
	if p.get("_search") != search: return
	_view_keys.assign(data[0])
	search.apply_view_snapshot(data[1])

static func find(tree: SceneTree, id: String) -> Node:
	for target in tree.get_nodes_in_group(GROUP):
		if target.fixture_id == id: return target
	return null
