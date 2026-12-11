extends Node3D
## Z01: SHOP01 sales floor. Local camera cutaway never changes collision or door authority.
const SwingDoor := preload("res://games/duckov/scripts/level/building_swing_door.gd")
const BodySight := preload("res://games/duckov/scripts/level/building_body_sight.gd")
const Glazing := preload("res://games/duckov/scripts/level/building_glazing.gd")
const StoreLayout := preload("res://games/duckov/scripts/level/shop_fixture_layout.gd")
@export var store_id := "SHOP01"
const FADE_START := 0.30
const HALF_BODY := 0.50
const RESTORE_BELOW := 0.15
const CLEAR_HOLD := 0.12
# The solid shopfront and its swinging leaves must still show where passage is blocked.
const BLOCKER_OPACITY := 0.32
var is_inside := false
## In the asset gallery a separate, camera-local aperture handles the rear and sides.
## Keep the shop's early entrance cutaway in the doorway approach, including both leaves.
var local_exterior_window := false
var cutaway_active := false
var _clear_time := 0.0
var _sight := BodySight.new()
var _door := SwingDoor.new()
var door_open: bool:
	get: return _door.door_open
var door_fraction: float:
	get: return _door.door_fraction

var _hide_on_enter: Array[FadeGroup] = []
var _near_walls: Array[FadeGroup] = []
var cutaway_exclusions: Array[RID] = []
var _groups: Array[FadeGroup] = []
@onready var _room: Rect2 = get_meta(&"zone_rect")


## Compatibility renderer does not implement GeometryInstance3D.transparency. Only use
## material copies during the transition; the original opaque materials are restored at rest.
class FadeGroup:
	var root: Node3D
	var alpha := 1.0
	var body: CollisionObject3D
	var panels: Array[AABB] = []
	var surfaces: Array[BodySight.Surface] = []
	var hit_mask := 0
	var _meshes: Array[MeshInstance3D] = []
	var _original: Array = []
	var _fade: Array = []
	var _clear_panes: Array[bool] = []
	var _swapped := false

	func _init(node: Node3D) -> void:
		root = node
		body = node.get_node_or_null("Body") as CollisionObject3D
		if body != null:
			for child in body.get_children():
				var collider := child as CollisionShape3D
				if collider != null and collider.shape is BoxShape3D:
					var size := (collider.shape as BoxShape3D).size
					panels.append(body.transform * collider.transform * AABB(-size * 0.5, size))
		for child in node.find_children("*", "MeshInstance3D", true, false):
			var mesh := child as MeshInstance3D
			surfaces.append(BodySight.Surface.new(mesh))
			for i in mesh.mesh.get_surface_count():
				var base := mesh.get_active_material(i)
				if base is BaseMaterial3D:
					var copy := base.duplicate() as BaseMaterial3D
					copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
					_meshes.append(mesh)
					_original.append([i, mesh.get_surface_override_material(i), base.albedo_color.a])
					_fade.append(copy)
					_clear_panes.append(Glazing.is_clear(mesh,i))

	func measure(samples: PackedVector3Array, camera: Camera3D) -> int:
		hit_mask = 0
		for surface in surfaces:
			hit_mask |= surface.blocked_mask(samples, camera)
		return hit_mask

	func update(hide: bool, delta: float, snap: bool, minimum := 0.0, optical_panes := false) -> void:
		var value := minimum if hide else 1.0
		if alpha == value:
			return
		alpha = value if snap else move_toward(alpha, value, delta / (0.08 if hide else 0.23))
		root.visible = alpha > 0.0
		var transition := alpha > 0.0 and alpha < 1.0
		for i in _meshes.size():
			if optical_panes and _clear_panes[i]:
				continue
			if transition:
				var mat: BaseMaterial3D = _fade[i]
				mat.albedo_color.a = alpha * float(_original[i][2])
				if not _swapped:
					_meshes[i].set_surface_override_material(_original[i][0], mat)
			elif _swapped:
				_meshes[i].set_surface_override_material(_original[i][0], _original[i][1])
		_swapped = transition


func _install_fixtures() -> void:
	if bool(get_meta(&"forkland_closed_landmark", false)):
		return
	var parent: Node = self
	while parent != null and parent.scene_file_path != "res://games/duckov/scenes/AssetsPreview.tscn":
		parent = parent.get_parent()
	StoreLayout.install(self, _room, parent != null or bool(get_meta("fixed_search_stock", false)), store_id)
func _ready() -> void:
	# The level's NetService chooses its authority in the parent ready callback.
	_install_fixtures.call_deferred()
	_door.name = "SwingMechanism"
	_door.setup(str(get_meta(&"entrance_id")), $Door/Left, $Door/Right)
	$Door.add_child(_door)
	if bool(get_meta(&"forkland_closed_landmark", false)):
		_door.remove_from_group(SwingDoor.GROUP)
	for path: String in get_meta(&"hide_on_enter"):
		_hide_on_enter.append(FadeGroup.new(get_node(path) as Node3D))
	for path: String in get_meta(&"near_walls"):
		_near_walls.append(FadeGroup.new(get_node(path) as Node3D))
	_groups.append_array(_hide_on_enter)
	_groups.append_array(_near_walls)
	# The card's always_visible groups keep their original materials and visibility.


func entry_spawn() -> Vector3:
	return to_global(get_meta(&"entry_spawn"))


func bind_view_subject(actor: Node3D) -> void:
	_sight.bind(actor)


func update_view(feet_global: Vector3, camera: Camera3D, playing: bool, delta: float, snap := false) -> void:
	var feet := to_local(feet_global)
	# The room starts at the inner edge of the entrance. The wider exit bounds prevent flicker.
	var margin := 0.13 if is_inside else 0.0
	is_inside = playing and _room.grow(margin).has_point(Vector2(feet.x, feet.z)) \
		and feet.y > -0.15 and feet.y < 2.25
	var mask := 0
	if playing:
		_sight.sample(feet_global)
		for group in _groups:
			mask |= group.measure(_sight.points, camera)
	var cover := BodySight.fraction(mask, _sight.points.size()) if playing else 0.0
	if local_exterior_window and not is_inside:
		var entry: Vector3 = get_meta(&"entry_spawn")
		if absf(feet.x-entry.x) > 1.65 or feet.z < _room.end.y-.12 or feet.z > entry.z+1.0:
			cover = 0.0
	# At half coverage clear the blockers this very frame. A waist AND upper-torso hit
	# with substantive coverage catches a running stride before the feet enter the room.
	var urgent := cover >= HALF_BODY or ((mask & 3) == 3 and cover >= FADE_START)
	if not playing or snap:
		cutaway_active = false
		_clear_time = 0.0
	if is_inside or cover >= FADE_START:
		cutaway_active = true
		_clear_time = 0.0
	elif cutaway_active:
		_clear_time = _clear_time + delta if cover <= RESTORE_BELOW else 0.0
		if _clear_time >= CLEAR_HOLD:
			cutaway_active = false
	for group in _hide_on_enter:
		group.update(cutaway_active, delta, snap or urgent)
	var chest := to_global(feet + Vector3.UP * 0.72)
	for group in _near_walls:
		var blocked := false
		if cutaway_active:
			# Local panel bounds follow their wall or swinging hinge and leave the open doorway clear.
			var from := group.root.to_local(chest)
			var to := group.root.to_local(camera.global_position)
			for panel in group.panels:
				if _blocks(from, to, panel):
					blocked = true
					break
			blocked = blocked or BodySight.fraction(group.hit_mask, _sight.points.size()) >= FADE_START
		group.update(blocked, delta, snap or (urgent and blocked), BLOCKER_OPACITY if group.body != null else 0.0, local_exterior_window)
	cutaway_exclusions.clear()
	for group in _groups:
		if group.body != null and group.alpha < 0.5:
			cutaway_exclusions.append(group.body.get_rid())


func _blocks(from: Vector3, to: Vector3, bounds: AABB) -> bool:
	var near := 0.0
	var far := 1.0
	var padded := bounds.grow(0.16)
	var line := to - from
	for axis in 3:
		if absf(line[axis]) < 0.0001:
			if from[axis] < padded.position[axis] or from[axis] > padded.end[axis]:
				return false
			continue
		var lo := (padded.position[axis] - from[axis]) / line[axis]
		var hi := (padded.end[axis] - from[axis]) / line[axis]
		near = maxf(near, minf(lo, hi))
		far = minf(far, maxf(lo, hi))
		if far < near:
			return false
	return true
