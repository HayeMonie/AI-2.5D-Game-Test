extends Node3D
## Per-library instance. Rooms and furniture positions come from the same layout
## as the physical openings; inventory/search transactions belong to ShopSearchFixture.
const Door := preload("res://games/duckov/scripts/level/qijuan_door.gd")
const LiftControl := preload("res://games/duckov/scripts/level/qijuan_lift_control.gd")
const Fixture := preload("res://games/duckov/scripts/level/qijuan_search_fixture.gd")
const Pools := preload("res://games/duckov/scripts/level/preview_room_search_specs.gd")
const FIRST_SEED := 20261127
const CABINETS := {
	"1/R01/A07": ["服务台后收纳 · 抽屉","personal",.55],
	"1/R02/A08": ["寄存柜 · 004 号格","personal",.84],
	"2/R02/A09": ["研讨用品柜","electric",.54],
}
var doors: Dictionary = {}
var fixtures: Dictionary = {}
var _floors: Dictionary = {}
var _rooms: Dictionary = {}
var _pending: Dictionary = {}
var _seed := FIRST_SEED
var _south: Node3D
var _lift: LiftControl


func install_floor(floor_root: Node3D, number: int, floor_info: Dictionary) -> void:
	if _floors.has(number): return
	_floors[number] = floor_root
	for record: Dictionary in floor_info.get("rooms",[]):
		_rooms["%d/%s" % [number,record.id]] = Rect2(float(record.x),float(record.z),float(record.w),float(record.d))
	var group := Node3D.new()
	group.name = "RoomDoors"
	floor_root.add_child(group)
	for record: Dictionary in floor_info.get("doors",[]):
		var id := str(record.id)
		var key := "UNI01_LIBRARY/F%d/%s" % [number,id]
		if doors.has(key): continue
		var kind := str(record.get("kind","room")).to_lower()
		var entrance := number==1 and (id.begins_with("SOUTH_") or kind in ["entrance","entry"])
		var owner_root := group
		if entrance:
			if _south == null:
				_south = Node3D.new()
				_south.name = "SouthEntrances"
				add_child(_south)
			owner_root = _south
		var door := Door.new()
		door.name = id.validate_node_name()
		owner_root.add_child(door)
		door.position = Vector3(float(record.x),0,float(record.z))
		door.rotation.y = deg_to_rad(float({"N":180,"S":0,"E":90,"W":-90}.get(str(record.side).to_upper(),0)))
		door.set_meta(&"qijuan_floor",number)
		var room_name:=str(record.get("name",""))
		var finish:="utility" if ("卫生" in room_name or "清洁" in room_name or "加工" in room_name) else kind
		door.build(key,float(record.width),2.80 if entrance else 2.25,finish,entrance,str(record.get("room","")))
		doors[key] = door
	for key: String in _pending.keys():
		var p: Array = _pending[key]
		if p[0] == number:
			_pending.erase(key)
			bind_search(p[0],p[1],p[2],p[3],p[4],p[5])


func bind_vertical(vertical: Object) -> void:
	if _lift != null: return
	_lift = LiftControl.new()
	_lift.name = "LiftControl"
	add_child(_lift)
	_lift.bind_vertical(vertical)


func hall_panel_focused(who:Node3D)->bool:
	return who.has_method(&"review_interaction_node") and who.call(&"review_interaction_node")==_lift and _lift.in_reach(who)


func bind_search(number: int, room: String, asset_id: String, furniture: Node3D, size_xz: Vector2, face_yaw_degrees := 0.0) -> void:
	var key := "%d/%s/%s" % [number,room,asset_id]
	if not CABINETS.has(key) or fixtures.has(key) or not is_instance_valid(furniture):
		return
	if not _floors.has(number):
		_pending[key] = [number,room,asset_id,furniture,size_xz,face_yaw_degrees]
		return
	var rect: Rect2 = _rooms.get("%d/%s" % [number,room],Rect2())
	if not rect.has_area():
		push_error("Qijuan searchable has no room: "+key)
		return
	var f := Fixture.new()
	f.name = "SearchFixture"
	furniture.add_child(f)
	# Ignore any retained art scaling: approach widths/ray heights are in meters.
	var axes := furniture.global_basis.orthonormalized()*Basis(Vector3.UP,deg_to_rad(face_yaw_degrees))
	var at := furniture.global_position
	var floor_root := _floors[number] as Node3D
	at.y = floor_root.global_position.y
	f.global_transform = Transform3D(axes,at)
	var half := maxf(.12,size_xz.x*.5-.035)
	var depth := maxf(.06,size_xz.y*.5)
	var spec: Array = CABINETS[key]
	var hand_y := float(spec[2])
	# Gallery furniture supplies the extents of the *actual* metric mesh and
	# the face of the numbered compartment. The plan footprint includes use space.
	if furniture.has_meta(&"fixture_front_local") and furniture.has_meta(&"fixture_bounds_local"):
		var front: Vector3 = furniture.get_meta(&"fixture_front_local")
		var bounds: AABB = furniture.get_meta(&"fixture_bounds_local")
		half = maxf(.12,bounds.size.x*(.235 if asset_id=="A08" else .5)-.02)
		depth = maxf(.06,front.z)
		hand_y = clampf(front.y,.26,1.16)
		f.global_position += f.global_basis.x * front.x
	elif asset_id == "A08":
		f.global_position += f.global_basis.x * (size_xz.x*.25)
		half = maxf(.12,size_xz.x*.235)
	if asset_id == "A08":
		f.bind_locker_hinge(furniture.get_node_or_null("A08_Door_004_Hinge") as Node3D)
	var stock := _stock(key)
	f.setup("UNI01_LIBRARY/F%d/%s/%s" % [number,room,asset_id],"room_drawer",spec[0],1.35,stock,floor_root,Rect2(),
		{"rects":[rect],"floor_y":0.0,"floor_gate":_on_floor.bind(number),"sides":[1],
		"half_width":half,"depth":depth,"hand_y":hand_y,"hint_y":hand_y+.12,"empty_once":true})
	fixtures[key] = f


func _on_floor(who: Node3D, number: int) -> bool:
	var building := get_parent()
	if building.has_method(&"is_player_on_library_floor"):
		return bool(building.call(&"is_player_on_library_floor",who,number))
	return false


func _stock(key: String) -> Array:
	# All three physical cabinets stay usable. Rotate the empty one per seeded
	# round; F1 always has something, but checking a particular drawer can fail.
	var candidates := ["1/R01/A07","1/R02/A08","2/R02/A09"]
	var empty_index := posmod(_seed-FIRST_SEED+1, candidates.size())
	if key == candidates[empty_index]:
		return []
	var rng := RandomNumberGenerator.new()
	rng.seed = ("%d/UNI01_LIBRARY/%s" % [_seed,key]).hash()
	var pool := str(CABINETS[key][1])
	var choices: Array = Pools.POOLS[pool].duplicate()
	var rows: Array = []
	for slot in rng.randi_range(1,2):
		var total := 0
		for row: Array in choices: total += int(row[1])
		var ticket := rng.randi_range(1,total)
		for j in choices.size():
			ticket -= int(choices[j][1])
			if ticket<=0:
				var item_id := str(choices[j][0])
				rows.append([slot+1,item_id,rng.randi_range(8,30) if item_id=="cash" else 1,pool])
				choices.remove_at(j)
				break
	return rows


func restock(seed_value: int) -> void:
	_seed = seed_value
	for key: String in fixtures:
		(fixtures[key] as Fixture).replace_preview_stock(_stock(key),true)
