extends Node3D
## Two-storey acceptance piece. Geometry and colliders share measured dimensions.
const FloorLayout := preload("res://games/duckov/scripts/level/building_floor_layout.gd")
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const BodySight := preload("res://games/duckov/scripts/level/building_body_sight.gd")

const F1 := &"F1"
const F2 := &"F2"
const STAIR := &"S01"
const LOWER_RUN := &"LowerRun"
const HALF_LANDING := &"HalfLanding"
const UPPER_RUN := &"UpperRun"
const STAIR_HINT_ALPHA := 0.38
const FLOOR_HINT_ALPHA := 0.32
enum SectionDisplay { HIDDEN, HINT, SOLID }

class SectionVisual:
	var root: Node3D
	var pieces: Array[Dictionary] = []
	var bodies: Array[RID] = []
	var mode := -1

	func display(next: SectionDisplay, exclusions: Array[RID]) -> void:
		if next == SectionDisplay.HINT:
			exclusions.append_array(bodies)
		if next == mode:
			return
		mode = next
		root.visible = next != SectionDisplay.HIDDEN
		if not root.visible:
			return
		var hint := next == SectionDisplay.HINT
		for piece in pieces:
			var mesh: MeshInstance3D = piece.mesh
			mesh.material_override = piece.hint if hint else piece.solid
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if hint else piece.shadow

const BASE := 0.15
const UPPER := 3.15
const TURN := 1.65
const PLAN := Rect2(-6.0, -4.5, 12.0, 9.0)
const HOLE := Rect2(-5.10, -3.87, 3.40, 4.22)
const FLIGHT_START := 0.35
const FLIGHT_TURN := -2.17
const LOWER_X := -4.25
const UPPER_X := -2.55
const ROOM := Rect2(1.36, -0.75, 4.46, 5.08)

const CONCRETE := Color("#a9a8a0")
const ROOF := Color("#626e73")
const LOWER_PAVING := Color("#b8ab92")
const UPPER_PAVING := Color("#9fb7b6")
const DOOR_COLOR := Color("#4c6c70")
const STEPS := Color("#c1a471")
const GUARD := Color("#5f5750")
const FRAME := Color("#495456")
const GLASS := Color(0.62, 0.80, 0.85, 0.33)

var layout := FloorLayout.new()
var zone_label := ""
var exterior_cut := false
var exclusions: Array[RID] = []
var cabinets: Dictionary = {}
var _levels: Dictionary = {}
var _private: Dictionary = {}
var _roof: Node3D
var _stair: Node3D
var _upper_landing: Node3D
var _lower_run_view: SectionVisual
var _turn_view: SectionVisual
var _upper_run_view: SectionVisual
var _exit_view: SectionVisual
var _upper_floor_view: SectionVisual
var _surfaces: Array[Dictionary] = []
var _bodies: Array[StaticBody3D] = []
var _materials: Dictionary = {}
var _body := BodySight.new()
var _subject: Node3D
var _rendered_mode := &"uninitialized"
var _ms := 0.0


func _ready() -> void:
	layout.name = "FloorLayout"
	layout.floors = {
		F1: {"height": BASE, "plan": PLAN, "label": "一楼"},
		F2: {"height": UPPER, "plan": PLAN, "label": "二楼"},
	}
	layout.stairs = {STAIR: [F1, F2]}
	add_child(layout)
	set_meta(&"batch_interior_zones", {
		"F1_Lobby": {"kind": "room", "floor_y": BASE, "label": "首层公共区", "rects": [PLAN]},
		"F2_Lobby": {"kind": "room", "floor_y": UPPER, "label": "二层公共区", "rects": [PLAN]},
	})
	for id in [F1, F2]:
		_levels[id] = _group(self, String(id))
		_private[id] = _group(_levels[id], "RoomContents")
		_shell(_levels[id], id, float(layout.floors[id].height))
	_roof = _group(self, "Roof")
	var roof := _box(_roof, "RoofSlab", Vector3(0, 6.01, 0), Vector3(12.32, 0.22, 9.32), ROOF)
	_surface(roof, null, &"roof", Vector3.ZERO)
	_stair = _group(self, "S01")
	_upper_landing = _group(self, "F2ExitLanding")
	_decks()
	_build_stairs()
	_furnish(F1, BASE)
	_furnish(F2, UPPER)
	_upper_floor_view = _capture_visual(_levels[F2], FLOOR_HINT_ALPHA)
	restock()


func restock() -> void:
	if cabinets.has(F1):
		cabinets[F1].replace_preview_stock([[1, "food_biscuit", 1, "sample_f1"]], false)
		cabinets[F2].replace_preview_stock([[1, "med_bandage", 1, "sample_f2"]], false)


func bind_subject(actor: Node3D) -> void:
	_subject = actor
	_body.bind(actor)


func _group(parent: Node3D, id: String) -> Node3D:
	var node := Node3D.new()
	node.name = id
	parent.add_child(node)
	return node


func _material(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 0.93
		if color.a < 1.0:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_materials[color] = mat
	return _materials[color]


func _collision(parent: Node3D, label: String, at: Vector3, size: Vector3,
		support: StringName = &"", basis := Basis.IDENTITY) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.transform = Transform3D(basis, at)
	body.collision_layer = 1
	body.collision_mask = 0
	if support != &"":
		layout.tag_surface(body, support, parent.get_meta(FloorLayout.STAIR_PART, &""))
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	parent.add_child(body)
	_bodies.append(body)
	return body


func _box(parent: Node3D, label: String, at: Vector3, size: Vector3, color: Color,
		solid := true, support: StringName = &"") -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var visual := MeshInstance3D.new()
	visual.name = label
	visual.mesh = mesh
	visual.material_override = _material(color)
	visual.position = at
	parent.add_child(visual)
	if color.a < 1.0:
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if solid:
		var body := _collision(parent, label + "Body", at, size, support)
		visual.set_meta(&"body_rid", body.get_rid())
		if color == GLASS:
			body.set_meta(&"pilot_clear_glass", true)
	return visual


func _surface(full: MeshInstance3D, low: MeshInstance3D, floor_id: StringName,
		outward: Vector3, interior := false) -> void:
	var original := full.material_override as StandardMaterial3D
	var tint := original.albedo_color
	tint.a = minf(tint.a, 0.31)
	_surfaces.append({"full": full, "low": low, "floor": floor_id, "outward": outward,
		"interior": interior, "caster": BodySight.Surface.new(full),
		"original": original, "ghost": _material(tint)})


func _wall(parent: Node3D, label: String, at: Vector3, size: Vector3,
		id: StringName, outward: Vector3, interior := false, color := CONCRETE) -> void:
	var full := _box(parent, label, at, size, color)
	var low: MeshInstance3D
	var y := 0.24 if absf(outward.x) > 0.9 else 0.11
	if size.y > 0.65 and at.y - size.y * 0.5 <= float(layout.floors[id].height) + 0.04:
		low = _box(parent, label + "Sill", at - Vector3.UP * (size.y - y) * 0.5,
			Vector3(size.x, y, size.z), color, false)
		low.visible = false
	_surface(full, low, id, outward, interior)


func _shell(parent: Node3D, id: StringName, y: float) -> void:
	const H := 2.78
	const T := 0.20
	const DOOR_H := 2.18
	var middle := y + H * 0.5
	for side in [-1.0, 1.0]:
		var normal := Vector3(side, 0, 0)
		_wall(parent, "Side", Vector3(side * 5.9, middle, 0), Vector3(T, H, 8.65), id, normal)
		var z: float = side * 4.4
		var normal_z := Vector3(0, 0, side)
		if id == F1:
			_wall(parent, "EntranceWest", Vector3(-3.43, middle, z), Vector3(5.14, H, T), id, normal_z)
			_wall(parent, "Lintel", Vector3(0, y + (H + DOOR_H) * 0.5, z),
				Vector3(1.72, H - DOOR_H, T), id, normal_z)
			_door(parent, "Street" if side > 0.0 else "Yard", Vector3(-0.86, y, z),
				0.0, 91.0, id, true)
		else:
			_wall(parent, "FacadeWest", Vector3(-2.49, middle, z), Vector3(7.02, H, T), id, normal_z)
		# Fixed window has a real opening in the wall and its own glass collider.
		if id == F1:
			_wall(parent, "FacadePier", Vector3(0.94, middle, z), Vector3(0.16, H, T), id, normal_z)
		_wall(parent, "FacadeMullion", Vector3(1.88, middle, z), Vector3(1.72, H, T), id, normal_z)
		_wall(parent, "FacadeEast", Vector3(5.23, middle, z), Vector3(1.54, H, T), id, normal_z)
		_wall(parent, "WindowBase", Vector3(3.59, y + 0.53, z),
			Vector3(1.70, 1.06, T), id, normal_z)
		_wall(parent, "WindowHead", Vector3(3.59, y + 2.495, z),
			Vector3(1.70, 0.57, T), id, normal_z)
		_wall(parent, "FixedGlass", Vector3(3.59, y + 1.635, z),
			Vector3(1.70, 1.15, 0.065), id, normal_z, false, GLASS)
	# Both test doors are at the same XZ. A rear opening in the hall leads to the small alcove.
	const X := 1.25
	_wall(parent, "RoomWallMiddle", Vector3(X, middle, -0.715), Vector3(T, H, 2.53), id, Vector3.RIGHT, true)
	_wall(parent, "RoomWallBack", Vector3(X, middle, -4.025), Vector3(T, H, 0.95), id, Vector3.RIGHT, true)
	_wall(parent, "RoomWallFront", Vector3(X, middle, 3.44), Vector3(T, H, 2.34), id, Vector3.RIGHT, true)
	_wall(parent, "RoomLintel", Vector3(X, y + (H + DOOR_H) * 0.5, 1.41),
		Vector3(T, H - DOOR_H, 1.72), id, Vector3.RIGHT, true)
	_door(parent, "TestRoomDoor", Vector3(X, y, 0.55), -PI * 0.5, 91.0, id)
	_wall(parent, "RoomBackWall", Vector3(3.60, middle, -0.85),
		Vector3(4.70, H, T), id, Vector3.BACK, true)


func _door(parent: Node3D, label: String, hinge: Vector3, yaw: float, angle: float,
		id: StringName, exterior_entry := false) -> void:
	var mount := _group(parent, label)
	mount.position = hinge
	mount.rotation.y = yaw
	mount.set_meta(&"batch_door_kind", "swing")
	mount.set_meta(&"batch_open_angle", angle)
	mount.set_meta(&"batch_door_reach", 1.55)
	mount.set_meta(&"batch_operating_anchor", Vector3(0.86, 0, 0))
	mount.set_meta(&"floor_use_gate", layout.can_use.bind(id, exterior_entry))
	var leaf := _group(mount, "Leaf")
	var panel := _box(leaf, "DoorPanel", Vector3(0.85, 1.087, 0), Vector3(1.64, 2.156, 0.09), DOOR_COLOR)
	# No persistent glow: the real frame, contrasting pull and landing mark the entrance.
	_box(leaf, "Pull", Vector3(1.48, 1.03, 0), Vector3(0.16, 0.06, 0.20), STEPS, false)
	_box(mount, "NearJamb", Vector3(0, 1.09, 0), Vector3(0.08, 2.18, 0.22), FRAME)
	_box(mount, "FarJamb", Vector3(1.72, 1.09, 0), Vector3(0.08, 2.18, 0.22), FRAME)
	_box(mount, "Head", Vector3(0.86, 2.20, 0), Vector3(1.80, 0.08, 0.22), FRAME)
	_surface(panel, null, id, Vector3.ZERO, not exterior_entry)


func _deck(parent: Node3D, label: String, r: Rect2, y: float, depth: float,
		tint: Color, support: StringName) -> MeshInstance3D:
	var p := r.get_center()
	var slab:=_box(parent,label,Vector3(p.x,y-depth*.5,p.y),Vector3(r.size.x,depth,r.size.y),tint,true,support)
	if support==F2 and parent==_levels[F2]:_surface(slab,null,F2,Vector3.ZERO)
	return slab


func _decks() -> void:
	_deck(_levels[F1], "GroundSlab", PLAN, BASE, BASE, LOWER_PAVING, F1)
	for side in [-1.0, 1.0]:
		var from := Vector3(0, 0, float(side) * 5.22)
		var to := Vector3(0, BASE, float(side) * 4.50)
		var axis := Basis(Vector3.RIGHT, -atan(BASE / (to.z - from.z)))
		var at := (from + to) * 0.5 - axis.y * 0.055
		var size := Vector3(2.20, 0.11, from.distance_to(to))
		_collision(_levels[F1], "DoorApproachBody", at, size, &"", axis)
		var apron := _box(_levels[F1], "DoorApproach", at, size, LOWER_PAVING, false)
		apron.basis = axis
	var west := HOLE.position.x
	var east := HOLE.end.x
	var back := HOLE.position.y
	var front := HOLE.end.y
	_deck(_levels[F2], "WestEdge", Rect2(-6.0, -4.5, west + 6.0, 9.0), UPPER, 0.22, UPPER_PAVING, F2)
	_deck(_levels[F2], "MainFloor", Rect2(east, -4.5, 6.0 - east, 9.0), UPPER, 0.22, UPPER_PAVING, F2)
	_deck(_levels[F2], "NorthEdge", Rect2(west, -4.5, HOLE.size.x, back + 4.5), UPPER, 0.22, UPPER_PAVING, F2)
	_deck(_levels[F2], "SouthFloor", Rect2(west, 2.05, HOLE.size.x, 2.45), UPPER, 0.22, UPPER_PAVING, F2)
	_deck(_upper_landing, "ExitPad", Rect2(west, front, HOLE.size.x, 2.05 - front),
		UPPER, 0.22, UPPER_PAVING, F2)


func _build_stairs() -> void:
	var lower := _stair_part(LOWER_RUN)
	var middle := _stair_part(HALF_LANDING)
	var upper := _stair_part(UPPER_RUN)
	_flight(lower, "UpWest", LOWER_X, FLIGHT_START, BASE, FLIGHT_TURN, TURN)
	_flight(upper, "UpEast", UPPER_X, FLIGHT_TURN, TURN, FLIGHT_START, UPPER)
	var turn := Rect2(HOLE.position, Vector2(HOLE.size.x, FLIGHT_TURN - HOLE.position.y))
	_deck(middle, "TurnLanding", turn, TURN, 0.20, STEPS, STAIR)
	_rail(middle, "TurnBack", Vector3(-3.4, TURN, turn.position.y), Vector3(3.46, 1.07, 0.08))
	for x in [HOLE.position.x, HOLE.end.x]:
		_rail(middle, "TurnSide", Vector3(x, TURN, turn.get_center().y), Vector3(0.08, 1.07, turn.size.y))
		_rail(_levels[F2], "HoleSide", Vector3(x, UPPER, HOLE.get_center().y), Vector3(0.08, 1.07, HOLE.size.y))
	_rail(_levels[F2], "HoleBack", Vector3(-3.4, UPPER, HOLE.position.y), Vector3(3.46, 1.07, 0.08))
	_rail(_upper_landing, "WrongWayGuard", Vector3(-4.23, UPPER, FLIGHT_START), Vector3(1.74, 1.07, 0.08))
	# Low headroom below the stairs is not a route. These stay solid even when cut.
	_wall(_levels[F1], "UndercroftSide", Vector3(-1.64, 1.45, -1.76),
		Vector3(0.12, 2.6, 4.22), F1, Vector3.RIGHT, true)
	_wall(_levels[F1], "UndercroftFace", Vector3(-2.54, 1.16, FLIGHT_START - 0.03),
		Vector3(1.66, 2.02, 0.12), F1, Vector3.BACK, true)
	_lower_run_view = _capture_visual(lower, STAIR_HINT_ALPHA)
	_turn_view = _capture_visual(middle, STAIR_HINT_ALPHA)
	_upper_run_view = _capture_visual(upper, STAIR_HINT_ALPHA)
	_exit_view = _capture_visual(_upper_landing, FLOOR_HINT_ALPHA)


func _stair_part(id: StringName) -> Node3D:
	var group := _group(_stair, String(id))
	group.set_meta(FloorLayout.STAIR_PART, id)
	return group


func _capture_visual(group: Node3D, opacity: float) -> SectionVisual:
	var view := SectionVisual.new()
	view.root = group
	for child in group.find_children("*", "MeshInstance3D", true, false):
		var mesh := child as MeshInstance3D
		var original := mesh.material_override as StandardMaterial3D
		# Interaction markers own their materials and do not belong to the architecture.
		if original == null:
			continue
		var color := original.albedo_color
		color.a *= opacity
		view.pieces.append({"mesh": mesh, "solid": original, "hint": _material(color),
			"shadow": mesh.cast_shadow})
	for child in group.find_children("*", "StaticBody3D", true, false):
		view.bodies.append((child as StaticBody3D).get_rid())
	return view


func _rail(parent: Node3D, label: String, foot: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
	var post := foot + basis.y * size.y * 0.5
	_collision(parent, label + "Body", post, size, &"", basis)
	var rail := _box(parent, label, foot + basis.y * (size.y - 0.06),
		Vector3(maxf(size.x, 0.08), 0.12, maxf(size.z, 0.08)), GUARD, false)
	rail.basis = basis
	var axis := basis.x if size.x > size.z else basis.z
	for offset in [-0.42, 0.0, 0.42]:
		_box(parent, "RailPost", post + axis * (offset * maxf(size.x, size.z)),
			Vector3(0.06, size.y * 0.92, 0.06), GUARD, false)


func _flight(group: Node3D, label: String, x: float, z0: float, y0: float, z1: float, y1: float) -> void:
	var from := Vector3(x, y0, z0)
	var to := Vector3(x, y1, z1)
	var center := from.lerp(to, 0.5)
	var angle := -atan((y1 - y0) / (z1 - z0))
	var ramp := Basis(Vector3.RIGHT, angle)
	const THICKNESS := 0.16
	var run := from.distance_to(to)
	_collision(group, label + "WalkSurface", center - ramp.y * (THICKNESS * 0.5),
		Vector3(1.50, THICKNESS, run), STAIR, ramp)
	for i in 9:
		var a := from.lerp(to, float(i) / 9.0)
		var b := from.lerp(to, float(i + 1) / 9.0)
		_box(group, "Tread", Vector3(x, b.y - 0.10, (a.z + b.z) * 0.5),
			Vector3(1.53, 0.20, absf(a.z - b.z) + 0.005), STEPS, false)
	for side in [-1.0, 1.0]:
		_flight_guard(group, from, to, float(side) * 0.79, ramp, run)


func _flight_guard(group: Node3D, from: Vector3, to: Vector3, offset: float, ramp: Basis, run: float) -> void:
	# The ends of the rail are vertical. A tilted box would extend into the turn
	# landing, narrowing the space needed by the player's capsule.
	const HEIGHT := 1.12
	var shift := Vector3.RIGHT * offset
	var vertices := PackedVector3Array()
	for at in [from + shift, to + shift]:
		for x in [-0.04, 0.04]:
			for y in [-0.04, HEIGHT]:
				vertices.append(at + Vector3(x, y, 0))
	var shape := ConvexPolygonShape3D.new()
	shape.points = vertices
	var body := StaticBody3D.new()
	body.name = "FlightGuardBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	group.add_child(body)
	_bodies.append(body)
	var bar := _box(group, "FlightGuard", (from + to) * 0.5 + shift + Vector3.UP * HEIGHT,
		Vector3(0.08, 0.12, run), GUARD, false)
	bar.basis = ramp
	for i in [0.06, 0.50, 0.94]:
		var foot := from.lerp(to, i) + shift
		_box(group, "Upright", foot + Vector3.UP * (HEIGHT * 0.5),
			Vector3(0.065, HEIGHT, 0.065), GUARD, false)


func _furnish(id: StringName, y: float) -> void:
	var parts := _private[id] as Node3D
	var box := _group(parts, "CAB01")
	box.position = Vector3(3.45, y, 0.12)
	var tint := Color("#8b6b4f") if id == F1 else Color("#4d7b80")
	_box(box, "Cabinet", Vector3(0, 0.44, 0), Vector3(1.12, 0.88, 0.62), tint)
	for h in [0.29, 0.65]:
		_box(box, "DrawerPull", Vector3(0, h, 0.33), Vector3(0.26, 0.05, 0.07), FRAME, false)
	_box(parts, "Table", Vector3(4.85, y + 0.39, 2.86), Vector3(0.96, 0.78, 0.78), tint)
	var fixture := Fixture.new()
	fixture.name = "RoomSearch"
	box.add_child(fixture)
	fixture.setup("%s/%s/R01/CAB01" % [name, id], "room_drawer",
		"一楼生活物资柜" if id == F1 else "二楼医疗物资柜", 1.25, [], self, Rect2(),
		{"rects": [ROOM], "floor_y": y, "sides": [1], "half_width": 0.56, "depth": 0.31,
			"hand_y": 0.64, "hint_y": 0.92, "floor_gate": layout.can_use.bind(id)})
	cabinets[id] = fixture


func _can_see_cabinet(id: StringName, actor: Node3D) -> bool:
	var target := cabinets[id] as Node3D
	var feet := to_local(actor.global_position)
	if ROOM.has_point(Vector2(feet.x, feet.z)):
		return true
	var hand := actor.global_position + Vector3.UP * 1.03
	var around := target.to_global(Vector3(0, 0.64, 0.37))
	return _optical_path(hand, around)


func can_observe(target: Node3D) -> bool:
	# Used by the gallery's one visibility owner, so F7 can restore actors once.
	var at := to_local(target.global_position)
	var indoors := PLAN.has_point(Vector2(at.x, at.z)) and at.y >= BASE - 0.12 and at.y < 5.93
	var subject_surface := layout.surface_of(_subject)
	if not indoors and subject_surface == &"":
		return true
	if indoors:
		if exterior_cut:
			return false
		var other_surface := layout.surface_of(target)
		if other_surface == &"":
			other_surface = F2 if at.y >= UPPER - 0.24 else F1
		if subject_surface != &"" and subject_surface != other_surface:
			return false
	var eye := _subject.global_position + Vector3.UP * 1.03
	var visible_point := target.global_position + Vector3.UP * (0.85 if target is CharacterBody3D else 0.18)
	var ignore := (target as CollisionObject3D).get_rid() if target is CollisionObject3D else RID()
	return _optical_path(eye, visible_point, ignore)


func _optical_path(from: Vector3, to: Vector3, ignore := RID()) -> bool:
	var space := get_world_3d().direct_space_state
	var excluded: Array[RID] = [(_subject as CollisionObject3D).get_rid()]
	if ignore.is_valid():
		excluded.append(ignore)
	for i in 4:
		var ray := PhysicsRayQueryParameters3D.create(from, to, 1, excluded)
		var hit := space.intersect_ray(ray)
		if hit.is_empty():
			return true
		var collider := hit.get("collider") as CollisionObject3D
		if collider == null or not collider.get_meta(&"pilot_clear_glass", false):
			return false
		excluded.append(collider.get_rid())
	return false


func _display_stairs(id: StringName, part: StringName) -> void:
	# The same footing gives the same view after a U-turn. On the descent the
	# lower run is already solid, and the upper run fades behind at the landing.
	var lower := SectionDisplay.SOLID
	var middle := SectionDisplay.SOLID
	var upper := SectionDisplay.SOLID
	if id == F1:
		lower = SectionDisplay.HINT
		middle = SectionDisplay.HIDDEN
		upper = SectionDisplay.HIDDEN
	elif id == STAIR:
		if part == LOWER_RUN:
			upper = SectionDisplay.HIDDEN
		elif part == HALF_LANDING:
			upper = SectionDisplay.HINT
	_lower_run_view.display(lower, exclusions)
	_turn_view.display(middle, exclusions)
	_upper_run_view.display(upper, exclusions)
	_exit_view.display(SectionDisplay.HINT if part == UPPER_RUN else upper, exclusions)


func update_storey_view(camera: Camera3D, playing: bool, dt: float, snap := false) -> void:
	if _subject == null:
		return
	var at := to_local(_subject.global_position)
	var id := layout.surface_of(_subject) if playing else &""
	var stair_part := layout.stair_part_of(_subject) if id == STAIR else &""
	var near_building := absf(at.x) < 25.0 and absf(at.z) < 25.0
	var mode := (id if id != &"" else &"outside") if playing else &"inspect"
	if id == STAIR:
		mode = stair_part
	_ms += dt
	if not snap and mode == _rendered_mode and (_ms < 1.0 / 30.0
			or (mode == &"outside" and not near_building and not exterior_cut)):
		return
	_ms = 0.0
	_rendered_mode = mode
	zone_label = ""
	exclusions.clear()
	_levels[F1].visible = true
	var preview_upper := id == STAIR and stair_part == UPPER_RUN
	var upper_mode := SectionDisplay.SOLID if id == &"" or id == F2 else SectionDisplay.HIDDEN
	_upper_floor_view.display(SectionDisplay.HINT if preview_upper else upper_mode, exclusions)
	_roof.visible = id == &""
	_stair.visible = true
	for key in [F1, F2]:
		_private[key].visible = not playing or (preview_upper and key == F2) or (id == key and _can_see_cabinet(key, _subject))
	# Reveal fixed furnishings only. The fixture's hint and availability belong to
	# the actual floor, and the support-based gate still governs every interaction.
	cabinets[F2].visible = not preview_upper
	if id == F1 or id == F2:
		zone_label = ("%s · %s" % [layout.floors[id].label,
			"测试房" if ROOM.has_point(Vector2(at.x, at.z)) else "公共走廊"])
	elif id == STAIR:
		zone_label = "折返楼梯 · 到达平台后切层"
	# Visibility only: mesh relief never changes the floor, wall or door bodies.
	var axis := global_basis.inverse() * camera.get_camera_transform().basis.z
	_body.sample(_subject.global_position)
	_display_stairs(id, stair_part)
	var masks := PackedInt32Array()
	var outside_mask := 0
	for part in _surfaces:
		var mask: int = 0
		if playing and near_building and ((id == &"" and not part.interior)
				or part.floor == id or (id == STAIR and part.floor == F1) or (preview_upper and part.floor == F2)):
			mask = part.caster.blocked_mask(_body.points, camera)
		if id == &"" and not part.interior:
			outside_mask |= mask
		masks.append(mask)
	var fraction := BodySight.fraction(outside_mask, _body.points.size())
	var point:=Vector2(at.x,at.z)
	var beyond:=point-point.clamp(PLAN.position,PLAN.end)
	var rear:=beyond.dot(Vector2(axis.x,axis.z)) < -.015
	exterior_cut = playing and id == &"" and rear and fraction >= (0.22 if exterior_cut else 0.45)
	if exterior_cut:
		_stair.visible=false
		_exit_view.display(SectionDisplay.HIDDEN,exclusions)
	for i in _surfaces.size():
		var part := _surfaces[i]
		var full := part.full as MeshInstance3D
		var low := part.low as MeshInstance3D
		var near := axis.dot(part.outward) > 0.33
		var floor_hint: bool = preview_upper and part.floor == F2
		var in_active_layer: bool = part.floor == id or (id == STAIR and part.floor == F1) or floor_hint
		var cut: bool = playing and in_active_layer and near and (not part.interior or masks[i] != 0)
		var shade: bool = (exterior_cut and masks[i] != 0) or (playing and in_active_layer
			and part.outward == Vector3.ZERO and masks[i] != 0)
		full.visible = not cut and not (exterior_cut and part.interior)
		# Keep sectional wall cuts, but do not repaint preview walls as opaque.
		if not floor_hint:
			full.material_override = part.ghost if shade else part.original
		if low != null:
			low.visible = cut
		if cut or shade:
			var rid: RID = full.get_meta(&"body_rid", RID())
			if rid.is_valid():
				exclusions.append(rid)
	if playing:
		for body in _bodies:
			if not body.is_visible_in_tree():
				exclusions.append(body.get_rid())
