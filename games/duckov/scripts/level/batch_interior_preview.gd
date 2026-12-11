extends RefCounted
## Local presentation for the AssetsPreview interior batch. Room surfaces and gameplay
## bodies have separate responsibilities: cutaway never toggles collision or process state.
const Sight := preload("res://games/duckov/scripts/level/building_body_sight.gd")
const SwingDoor := preload("res://games/duckov/scripts/level/building_swing_door.gd")
const FacingSight := preload("res://games/duckov/scripts/level/building_facing_sight.gd")
const Glazing := preload("res://games/duckov/scripts/level/building_glazing.gd")
const PARTITION_SHADER := preload("res://games/duckov/scripts/level/building_blocker_cutaway.gdshader")

const LEAVE_MARGIN := 0.10
const FADE_TIME := 0.12
const RESTORE_TIME := 0.16
var _zones: Array[Zone] = []
var _buildings: Array[Node3D] = []
var _sight := Sight.new()
var _room: Zone
var _multi_rooms: Array[Zone] = []
var _projection_shader: Shader
var _subject: Node3D
var _optical_sites := {}
var active_facing: FacingSight
const PROJECTION_SOURCE := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D base_map : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec2 tex_scale = vec2(1.0);
uniform vec2 tex_offset;
uniform float rough = .8;
uniform float metal = 0.0;
uniform bool vertex_tint;
uniform vec3 site_origin;
uniform mat3 inverse_basis;
uniform vec3 local_eye;
uniform vec3 parallel_forward;
uniform bool parallel_view;
uniform vec4 occupied_0;
uniform vec4 occupied_1;
uniform float occupied_floor;
uniform bool solid_wall;
uniform bool shell_wall;
uniform bool slab_surface;
uniform bool cut_whole_wall;
uniform bool use_occupied_prism;
uniform bool facing_enabled;
uniform vec2 sight_eye;
uniform vec2 sight_forward;
uniform float sight_half;
uniform sampler2D sight_depth : filter_nearest, repeat_disable;
varying vec3 building_p;
varying float upward_normal;
// Intersect the whole occupied prism along the sightline. Sampling three separate
// height planes left strips of roof suspended across perfectly walkable openings.
bool hits_room(vec3 p,vec3 direction,vec4 rect){
	if(rect.z<=0.0 || rect.w<=0.0){return false;}
	vec3 lo=vec3(rect.x-.06,occupied_floor+.01,rect.y-.06);
	vec3 hi=vec3(rect.x+rect.z+.06,occupied_floor+1.75,rect.y+rect.w+.06);
	vec3 d=mix(vec3(-1.0),vec3(1.0),step(vec3(0.0),direction))*max(abs(direction),vec3(.000001));
	vec3 a=(lo-p)/d; vec3 b=(hi-p)/d;
	vec3 enter=min(a,b); vec3 leave=max(a,b);
	return min(min(leave.x,leave.y),leave.z)>=max(max(max(enter.x,enter.y),enter.z),0.0);
}
void vertex(){
	building_p=inverse_basis*((MODEL_MATRIX*vec4(VERTEX,1.0)).xyz-site_origin);
	upward_normal=normalize(inverse_basis*MODEL_NORMAL_MATRIX*NORMAL).y;
}
bool in_rect(vec2 at, vec4 r){
	return r.z>0.0 && r.w>0.0 && all(greaterThanEqual(at,r.xy-vec2(.04))) && all(lessThanEqual(at,r.xy+r.zw+vec2(.04)));
}
bool projects_on_observed_ground(vec3 p,vec3 dir){
	if(!facing_enabled || dir.y>=-.0001){return false;}
	float t=(occupied_floor+.08-p.y)/dir.y;
	if(t<=0.0){return false;}
	vec2 target=p.xz+dir.xz*t;
	// A solid room wall should not disappear simply because the occupant looks at it.
	if(in_rect(target,occupied_0) || in_rect(target,occupied_1)){return false;}
	vec2 off=target-sight_eye;
	float a=atan(sight_forward.x*off.y-sight_forward.y*off.x,dot(off,sight_forward));
	if(abs(a)>=sight_half){return false;}
	int n=textureSize(sight_depth,0).x;
	float u=(a/sight_half*.5+.5)*float(n-1);
	int idx=clamp(int(u),0,n-2);
	float l=texelFetch(sight_depth,ivec2(idx,0),0).r;
	float r=texelFetch(sight_depth,ivec2(idx+1,0),0).r;
	float reach=abs(l-r)<.45?mix(l,r,fract(u)):min(l,r);
	return length(off)<reach;
}
void fragment(){
	vec3 dir=parallel_view?parallel_forward:building_p-local_eye;
	// Some exported "wall" submeshes include the entire bay's ceiling. Open the
	// overhead surface as a roof, without cutting upright room partitions or jambs.
	bool overhead=(abs(upward_normal)>.62 || slab_surface) && building_p.y>occupied_floor+2.02;
	// Keep the far facade and its window surrounds intact. Glass transmits there;
	// a viewing direction is never a reason to erase the masonry around that pane.
	bool camera_side=dot(building_p.xz-sight_eye,dir.xz)<0.0;
	bool facing_cut=(!shell_wall || overhead || camera_side) && projects_on_observed_ground(building_p,dir);
	bool cut=cut_whole_wall || ((use_occupied_prism || overhead) && (hits_room(building_p,dir,occupied_0) || hits_room(building_p,dir,occupied_1))) || facing_cut;
	float above_floor=building_p.y-occupied_floor;
	if(cut && (!solid_wall || above_floor>.34)){discard;}
	vec4 base=texture(base_map,UV*tex_scale+tex_offset)*tint;
	ALBEDO=base.rgb*(vertex_tint?COLOR.rgb:vec3(1.0));
	// Highlight the cut edge of the actual geometry. Never draw across a door opening.
	if(cut && above_floor>.29){ALBEDO=mix(ALBEDO,vec3(.72,.66,.48),.48);}
	ROUGHNESS=rough; METALLIC=metal;
}
"""
var _was_active := false
var zone_label := ""
var zone_building: Node3D
var cutaway_active := false
var exclusions: Array[RID] = []


class GroupVisual:
	var surfaces: Array[Sight.Surface] = []
	var meshes: Array[MeshInstance3D] = []
	var initial_visibility: Array[bool] = []
	var entries: Array[Dictionary] = []
	var collisions: Array[RID] = []
	var alpha := 1.0
	var _fading := false
	var _materials_ready := false
	var _surfaces_ready := false
	var project_slots:Array[Dictionary]=[]
	var projected:=false
	var partition := false
	var ghosted := false

	func _init(root: Node3D) -> void:
		# B02 exports independent room partitions as SITE_P<number>_segment, in
		# contrast with external SITE_M<number> modules. Allow an explicit author tag.
		var part_id := String(root.name).get_slice("_",1)
		partition = root.get_meta(&"cutaway_partition", part_id.begins_with("P") and part_id.substr(1).is_valid_int())
		if root is MeshInstance3D:
			_add_mesh(root)
		for child in root.find_children("*", "MeshInstance3D", true, false):
			_add_mesh(child)
		if root is CollisionObject3D:
			collisions.append(root.get_rid())
		for body in root.find_children("*", "CollisionObject3D", true, false):
			collisions.append(body.get_rid())
		for path in root.get_meta(&"cutaway_collision_paths", []):
			var body := root.get_node_or_null(NodePath(path)) as CollisionObject3D
			if body != null and not collisions.has(body.get_rid()):
				collisions.append(body.get_rid())

	func _add_mesh(mesh: MeshInstance3D) -> void:
		if mesh.mesh != null and mesh.visible:
			meshes.append(mesh)
			initial_visibility.append(mesh.visible)
			for i in mesh.mesh.get_surface_count():
				var src:=mesh.get_active_material(i) as BaseMaterial3D
				if src!=null and not Glazing.is_clear(mesh, i):
					project_slots.append({"mesh":mesh,"index":i,"restore":mesh.get_surface_override_material(i),"source":src,"clip":null,"ghost":null})

	func end_projection() -> void:
		if not projected and not ghosted:return
		for slot in project_slots:
			slot.mesh.set_surface_override_material(slot.index,slot.restore)
		projected=false
		ghosted=false

	func show_partition(floor_height: float, feet: Vector3) -> void:
		for slot in project_slots:
			var mat: ShaderMaterial = slot.ghost
			if mat == null:
				mat = _view_material(PARTITION_SHADER, slot.source)
				var bounds: AABB = slot.mesh.get_aabb()
				mat.set_shader_parameter("mesh_min", bounds.position)
				mat.set_shader_parameter("mesh_max", bounds.end)
				slot.ghost = mat
			mat.set_shader_parameter("subject_feet", feet)
			if not ghosted:
				mat.set_shader_parameter("floor_height", floor_height)
				slot.mesh.set_surface_override_material(slot.index, mat)
		projected = false
		ghosted = true

	func _view_material(shader: Shader, source: BaseMaterial3D) -> ShaderMaterial:
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("tint", source.albedo_color)
		mat.set_shader_parameter("base_map", source.albedo_texture)
		mat.set_shader_parameter("tex_scale", Vector2(source.uv1_scale.x,source.uv1_scale.y))
		mat.set_shader_parameter("tex_offset", Vector2(source.uv1_offset.x,source.uv1_offset.y))
		mat.set_shader_parameter("rough", source.roughness)
		mat.set_shader_parameter("metal", source.metallic)
		mat.set_shader_parameter("vertex_tint", source.vertex_color_use_as_albedo)
		return mat

	func _is_wide_slab(mesh: MeshInstance3D, index: int) -> bool:
		# One wall mesh can contain both plaster and a separate, thick ceiling
		# surface. Include that surface's vertical rim in the overhead cut.
		var extent := mesh.get_aabb().size
		if minf(extent.x, extent.z) < 1.1: return false
		if extent.y < .55: return true
		var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(index)[Mesh.ARRAY_VERTEX]
		if vertices.is_empty(): return false
		var lo := vertices[0]
		var hi := vertices[0]
		for v in vertices:
			lo = lo.min(v)
			hi = hi.max(v)
		extent = hi - lo
		return extent.y < .55 and minf(extent.x, extent.z) > 1.1

	func project_window(shader:Shader, site:Node3D, zone, camera:Camera3D, wall := false, whole_wall := false, field: FacingSight = null, use_prism := true) -> void:
		if alpha<1.0:return
		var frame:=camera.get_camera_transform()
		var inv:=site.global_transform.basis.inverse()
		for slot in project_slots:
			var mat:ShaderMaterial=slot.clip
			if mat==null:
				mat = _view_material(shader, slot.source)
				mat.set_shader_parameter("slab_surface", wall and _is_wide_slab(slot.mesh, slot.index))
				slot.clip=mat
			if not projected:slot.mesh.set_surface_override_material(slot.index,mat)
			mat.set_shader_parameter("site_origin",site.global_position)
			mat.set_shader_parameter("inverse_basis",inv)
			mat.set_shader_parameter("local_eye",site.to_local(frame.origin))
			mat.set_shader_parameter("parallel_view",camera.projection==Camera3D.PROJECTION_ORTHOGONAL)
			mat.set_shader_parameter("parallel_forward",inv*(-frame.basis.z))
			mat.set_shader_parameter("occupied_floor",zone.floor_y)
			mat.set_shader_parameter("solid_wall",wall and not collisions.is_empty())
			mat.set_shader_parameter("shell_wall", wall)
			mat.set_shader_parameter("cut_whole_wall",whole_wall)
			mat.set_shader_parameter("use_occupied_prism", use_prism)
			mat.set_shader_parameter("facing_enabled", field != null)
			if field != null:
				mat.set_shader_parameter("sight_depth", field.texture)
				mat.set_shader_parameter("sight_eye", field.eye)
				mat.set_shader_parameter("sight_forward", field.forward)
				mat.set_shader_parameter("sight_half", FacingSight.HALF_ANGLE)
			for i in 2:
				var r:Rect2=zone.rects[i] if i<zone.rects.size() else Rect2()
				mat.set_shader_parameter("occupied_0" if i==0 else "occupied_1",Vector4(r.position.x,r.position.y,r.size.x,r.size.y))
		projected=true
		ghosted=false

	func blocked(samples: PackedVector3Array, camera: Camera3D) -> int:
		if not _surfaces_ready:
			for mesh in meshes:
				if mesh.mesh.get_surface_count() > 0:
					surfaces.append(Sight.Surface.new(mesh))
			_surfaces_ready = true
		var result := 0
		for surface in surfaces:
			result |= surface.blocked_mask(samples, camera)
		return result

	func _make_fades() -> void:
		for mesh in meshes:
			for i in mesh.mesh.get_surface_count():
				var source := mesh.get_active_material(i) as BaseMaterial3D
				if source == null:
					continue
				var fade := source.duplicate() as BaseMaterial3D
				fade.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
				entries.append({"mesh":mesh, "i":i, "restore":mesh.get_surface_override_material(i),
						"fade":fade, "alpha":source.albedo_color.a})
		_materials_ready = true

	func set_hidden(hide: bool, dt: float, snap: bool) -> void:
		var goal := 0.0 if hide else 1.0
		if alpha == goal:
			return
		alpha = goal if snap else move_toward(alpha, goal, dt / (FADE_TIME if hide else RESTORE_TIME))
		for i in meshes.size():
			meshes[i].visible = initial_visibility[i] and alpha > 0.0
		var fading := alpha > 0.0 and alpha < 1.0
		if fading and not _materials_ready:
			_make_fades()
		for row in entries:
			var mesh: MeshInstance3D = row.mesh
			if fading:
				var mat: BaseMaterial3D = row.fade
				mat.albedo_color.a = alpha * float(row.alpha)
				if not _fading:
					mesh.set_surface_override_material(row.i, mat)
			elif _fading:
				mesh.set_surface_override_material(row.i, row.restore)
		_fading = fading


class Zone:
	var root: Node3D
	var id: String
	var caption: String
	var room: bool
	var rects: Array[Rect2] = []
	var floor_y: float
	var contents: Array[Node3D] = []
	var prop_bounds: Array[Rect2] = []
	var neighbor_hidden := false
	var roofs: Array[GroupVisual] = []
	var walls: Array[GroupVisual] = []
	var live := false

	func contains(local: Vector3, margin := 0.0) -> bool:
		if local.y < floor_y - 0.65 or local.y > floor_y + 2.1:
			return false
		for r in rects:
			if r.grow(margin).has_point(Vector2(local.x, local.z)):
				return true
		return false


## Kept out of the level and network until installed by this preview's local registry.
## Subclassing preserves the Player's typed BuildingDoor action, input rebinding and HUD.
class PreviewDoor:
	extends SwingDoor
	var mount: Node3D
	var leaves: Array[Node3D] = []
	var closed: Array[Transform3D] = []
	var mode := ""
	var open_vector := Vector3.ZERO
	var swing_degrees := 90.0
	var inside_direction := Vector3.ZERO
	var reach := 1.65
	var second_vector := Vector3.ZERO
	var second_swing := -90.0
	var roll_proxies: Array[Dictionary] = []
	var roll_tops: Array[float] = []

	func install(node: Node3D, id: String) -> void:
		mount = node
		mode = str(node.get_meta(&"batch_door_kind"))
		open_vector = node.get_meta(&"batch_open_offset", Vector3.ZERO)
		swing_degrees = float(node.get_meta(&"batch_open_angle", 90.0))
		second_vector = node.get_meta(&"batch_open_offset2", -open_vector)
		second_swing = float(node.get_meta(&"batch_open_angle2", -swing_degrees))
		inside_direction = node.get_meta(&"batch_entry_side", Vector3.ZERO)
		reach = float(node.get_meta(&"batch_door_reach", 1.65))
		for leaf_name in ["Leaf", "Leaf2"]:
			var leaf := node.get_node_or_null(leaf_name) as Node3D
			if leaf == null:
				continue
			var idx := leaves.size()
			leaves.append(leaf)
			closed.append(leaf.transform)
			if mode != "roll":
				_pusher.add_leaf(leaf, idx)
				continue
			var panel_bounds := AABB()
			var seen_bounds := false
			var original_body: CollisionObject3D
			for child in leaf.find_children("*", "CollisionShape3D", true, false):
				var shape := child as CollisionShape3D
				if shape.disabled or shape.shape == null:
					continue
				var bounds: AABB
				if shape.shape is BoxShape3D:
					var size := (shape.shape as BoxShape3D).size
					bounds = AABB(-size * 0.5, size)
				else:
					# Imported decorative doors retain their accurate triangle collider.
					# The conservative swept volume keeps handles and leaf edges off the avatar.
					var debug_mesh := shape.shape.get_debug_mesh()
					if debug_mesh == null:
						continue
					bounds = debug_mesh.get_aabb()
				var world_box := (node.global_transform.affine_inverse() * shape.global_transform) * bounds
				panel_bounds = panel_bounds.merge(world_box) if seen_bounds else world_box
				seen_bounds = true
				original_body = shape.get_parent() as CollisionObject3D
				# A roll-up curtain changes shape; do not nonuniformly scale a physics mesh.
				shape.disabled = true
			if seen_bounds:
				_pusher.add_box(idx, leaf.global_transform.affine_inverse() * node.global_transform, panel_bounds)
				var top := panel_bounds.end.y
				for visual in leaf.find_children("*","MeshInstance3D",true,false):
					if visual.mesh != null:
						var vb: AABB = (node.global_transform.affine_inverse() * visual.global_transform) * visual.get_aabb()
						top = maxf(top,vb.end.y)
				roll_tops.append(top)
				var body := StaticBody3D.new()
				body.name = "RollBarrier" + str(idx)
				body.collision_layer = original_body.collision_layer if original_body != null else 1
				body.collision_mask = original_body.collision_mask if original_body != null else 0
				node.add_child(body)
				_pusher.add_body(body)
				var shape_node := CollisionShape3D.new()
				var proxy := BoxShape3D.new()
				proxy.size = panel_bounds.size.max(Vector3(.015,.015,.015))
				shape_node.shape = proxy
				shape_node.position = panel_bounds.get_center()
				body.add_child(shape_node)
				roll_proxies.append({"node":shape_node,"shape":proxy,"box":panel_bounds, "top":top})
			else:
				roll_tops.append(0.0)
		setup(id, node, node)
		if node.get_meta(&"batch_start_open", false):
			door_open = true
			_set_fraction(1.0)

	func _within_operating_area(p: Vector3) -> bool:
		if absf(p.y) > 1.15 or Vector2(p.x, p.z).length() > reach:
			return false
		if inside_direction != Vector3.ZERO and inside_direction.normalized().dot(Vector3(p.x, 0, p.z)) < 0.0:
			return false
		return true

	func building_focus_roots()->Array:
		return leaves

	func in_reach(who: Node3D) -> bool:
		var floor_gate := mount.get_meta(&"floor_use_gate", Callable()) as Callable
		if floor_gate.is_valid() and not bool(floor_gate.call(who)):
			return false
		return super.in_reach(who)

	func _middle() -> Vector3:
		# Some single-panel mounts have their origin on a physical jamb.
		if mount.has_meta(&"batch_operating_anchor"):
			return to_local(mount.to_global(mount.get_meta(&"batch_operating_anchor")))
		return super._middle()

	func _pose(index: int, fraction: float) -> Transform3D:
		var t := smoothstep(0.0, 1.0, fraction)
		var pose := closed[index]
		if mode == "roll" and index < roll_tops.size():
			# Wind the existing slats into the existing head box. The authored top edge
			# never moves; the last few centimetres read as the bottom bar at the lintel.
			var scale_y := lerpf(1.0, 0.015, t)
			pose.basis = Basis.from_scale(Vector3(1,scale_y,1)) * pose.basis
			pose.origin.y = roll_tops[index] + (pose.origin.y - roll_tops[index]) * scale_y
		elif mode == "swing":
			var ang := swing_degrees if index == 0 else second_swing
			pose.basis = Basis(Vector3.UP, deg_to_rad(ang) * t) * pose.basis
		else:
			pose.origin += (open_vector if index == 0 else second_vector) * t
		return pose

	func _set_fraction(value: float) -> void:
		door_fraction = clampf(value, 0.0, 1.0)
		for i in leaves.size():
			leaves[i].transform = _pose(i, door_fraction)
		for proxy in roll_proxies:
			var box: AABB = proxy.box
			var scale_y := lerpf(1.0, .015, smoothstep(0,1,door_fraction))
			var lower := float(proxy.top) + (box.position.y - float(proxy.top)) * scale_y
			var upper := float(proxy.top) + (box.end.y - float(proxy.top)) * scale_y
			var body_shape: BoxShape3D = proxy.shape
			body_shape.size = Vector3(maxf(.015,box.size.x),maxf(.015,upper-lower),maxf(.015,box.size.z))
			var shape_node: CollisionShape3D = proxy.node
			shape_node.position = Vector3(box.get_center().x,(lower+upper)*.5,box.get_center().z)

	func _panel_poses(fraction: float) -> Array[Transform3D]:
		var poses: Array[Transform3D] = []
		for i in leaves.size():
			poses.append(mount.global_transform * _pose(i, fraction))
		return poses


func bind_subject(player: Node3D) -> void:
	_subject = player
	# BodySight can sample a standing capsule even before the animated model loads.
	if player.get_node_or_null("ModelPivot/Duck") != null:
		_sight.bind(player)

## The fixed orthographic gallery owns its presentation separately from door motion.
func install_doors(building: Node3D) -> void:
	if not building.has_meta(&"batch_interior_zones"):return
	for node in building.find_children("*","Node3D",true,false):
		if node.has_meta(&"batch_door_kind") and node.get_node_or_null("Leaf")!=null:
			_install_door(building,node)

func _install_door(building:Node3D, node:Node3D) -> void:
	var door:=PreviewDoor.new()
	door.name="PreviewDoorMotion"
	node.add_child(door)
	var site_id := str(building.get_meta(&"forkland_site_id", building.name))
	door.install(node, site_id + "/" + str(building.get_path_to(node)))

func install(building: Node3D) -> void:
	if not building.has_meta(&"batch_interior_zones"):
		return
	var declarations: Dictionary = building.get_meta(&"batch_interior_zones")
	var map := {}
	for key in declarations:
		var source: Dictionary = declarations[key]
		var zone := Zone.new()
		zone.root = building
		zone.id = str(key)
		zone.caption = str(source.get("label", key))
		zone.room = str(source.get("kind", "room")) == "room"
		zone.floor_y = float(source.get("floor_y", 0.0))
		for r in source.get("rects", []):
			if r is Rect2:
				zone.rects.append(r)
		if not zone.rects.is_empty():
			_zones.append(zone)
			map[str(key)] = zone
	if map.is_empty():
		return
	_buildings.append(building)
	if _projection_shader == null:
		_projection_shader = Shader.new()
		_projection_shader.code = PROJECTION_SOURCE
	var room_count := 0
	for candidate: Zone in map.values():
		if candidate.room:
			room_count += 1
	for node in building.find_children("*", "Node3D", true, false):
		if room_count > 1 and node.has_meta(&"batch_room_owner") and node.visible:
			var owned: Zone = map.get(str(node.get_meta(&"batch_room_owner")))
			if owned != null and owned.room:
				owned.contents.append(node)
				var box := _furnishing_bounds(building, node)
				owned.prop_bounds.append(Rect2(Vector2(box.position.x, box.position.z), Vector2(box.size.x, box.size.z)))
		if node.has_meta(&"cutaway_owner") and node.has_meta(&"cutaway_role"):
			var zone: Zone = map.get(str(node.get_meta(&"cutaway_owner")))
			if zone != null:
				var role := str(node.get_meta(&"cutaway_role"))
				if role == "roof":
					zone.roofs.append(GroupVisual.new(node))
				elif role == "near_wall":
					zone.walls.append(GroupVisual.new(node))
		if node.has_meta(&"batch_door_kind") and node.get_node_or_null("Leaf") != null:
			_install_door(building,node)
	if room_count > 1:
		for candidate: Zone in map.values():
			if candidate.room:
				_multi_rooms.append(candidate)


func _furnishing_bounds(site: Node3D, node: Node3D) -> AABB:
	var visual := node as MeshInstance3D
	var inv := site.global_transform.affine_inverse()
	if visual != null and visual.mesh != null:
		return (inv * visual.global_transform) * visual.get_aabb()
	var bounds := AABB()
	for child: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if child.mesh == null: continue
		var part := (inv * child.global_transform) * child.get_aabb()
		bounds = bounds.merge(part) if bounds.has_volume() else part
	return bounds

func _sample_facing(feet_local: Vector3, dt: float, snap: bool) -> void:
	active_facing = null
	if _room == null or not is_instance_valid(_subject): return
	var site := _room.root
	if not _optical_sites.has(site):
		var surfaces: Array[MeshInstance3D] = []
		for section in ["Structure", "Doors", "Fixtures"]:
			var root := site.get_node_or_null(section)
			if root != null:
				for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
					surfaces.append(mesh)
		var field := FacingSight.new()
		field.setup(site, surfaces, _room.floor_y)
		_optical_sites[site] = field
	active_facing = _optical_sites[site]
	var forward := _subject.global_basis.z
	if _subject.has_method("get_facing_yaw"):
		var yaw := float(_subject.call("get_facing_yaw"))
		forward = Vector3(sin(yaw), 0.0, cos(yaw))
	active_facing.sample(feet_local, site.global_basis.inverse() * forward, dt, snap)

## A neighboring room never becomes completely exposed via one open door. Reveal
## only furnishings reached by the avatar's rays through real openings.
func _neighbor_views() -> void:
	for zone in _multi_rooms:
		var hide := _room != null and zone.root == _room.root and zone != _room
		if hide or zone.neighbor_hidden:
			for i in zone.contents.size():
				zone.contents[i].visible = not hide or (active_facing != null and active_facing.sees_bounds(zone.prop_bounds[i]))
		zone.neighbor_hidden = hide


func update(feet: Vector3, camera: Camera3D, playing: bool, dt: float, snap: bool = false) -> void:
	if _buildings.is_empty():
		return
	if not playing and not _was_active:
		return
	_was_active = playing
	exclusions.clear()
	zone_label = ""
	zone_building = null
	cutaway_active = false
	if playing:
		_sight.sample(feet)
	var previous := _room
	_room = null
	var positions := {}
	for building in _buildings:
		positions[building] = building.to_local(feet)
	if playing:
		for zone in _zones:
			if zone.room and zone.contains(positions[zone.root]):
				_room = zone
				if zone == previous:
					break
		# Allow a few centimetres of movement inside the doorway before restoring.
		# Adjacent occupied rooms always take precedence over the previous room's margin.
		if _room == null and previous != null and not snap and previous.contains(positions[previous.root], LEAVE_MARGIN):
			_room = previous
	if previous!=_room:
		for zone in _zones:
			if not ((previous != null and zone.root == previous.root) or (_room != null and zone.root == _room.root)): continue
			for group in zone.roofs:group.end_projection()
			for group in zone.walls:group.end_projection()
	_sample_facing(positions[_room.root] if _room != null else Vector3.ZERO, dt, snap or previous != _room)
	_neighbor_views()
	for zone in _zones:
		var local: Vector3 = positions[zone.root]
		# A canopy is allowed to cover the actor from outside its footprint. Broad
		# phase conservatively includes the sightline offset from a normal game camera.
		var close := playing and zone.contains(local, 14.0)
		var hidden_room := playing and zone == _room
		if hidden_room:
			zone_label = zone.caption
			zone_building = zone.root
		elif playing and _room == null and not zone.room and zone.contains(local):
			zone_label = zone.caption
			zone_building = zone.root
		if not close and not zone.live:
			continue
		var any_changing := false
		# The roof, edging, signs and lights of a single canopy bay move together.
		# Visibility is selected per bay, never per individual surface of its attachments.
		var hide_roof := hidden_room
		var urgent := hidden_room
		if not zone.room and close:
			var mask := 0
			for group in zone.roofs:
				mask |= group.blocked(_sight.points, camera)
			var coverage := Sight.fraction(mask, _sight.points.size())
			hide_roof = mask != 0
			urgent = coverage >= 0.5 or ((mask & 3) == 3 and coverage >= 0.3)
		for group in zone.roofs:
			if hide_roof: group.end_projection()
			group.set_hidden(hide_roof, dt, snap or not playing or urgent or (zone==previous and zone!=_room))
			any_changing = any_changing or group.alpha < 1.0
			if group.alpha < 0.5:
				exclusions.append_array(group.collisions)
		for wall in zone.walls:
			if wall.partition:
				# A shared partition has one authoring owner but separates two rooms.
				# Never feed it to the adjacent roof's occupied-volume clipping pass.
				if _room != null and zone.root == _room.root and wall.blocked(_sight.points, camera) != 0:
					wall.show_partition(zone.root.to_global(Vector3.UP * zone.floor_y).y, feet)
					exclusions.append_array(wall.collisions)
					any_changing = true
				else:
					wall.end_projection()
				continue
			var blocked := hidden_room and wall.blocked(_sight.points, camera) != 0
			if blocked:
				wall.project_window(_projection_shader, zone.root, zone, camera, true, true, active_facing)
				exclusions.append_array(wall.collisions)
				any_changing = true
			elif _room != null and zone.root == _room.root:
				wall.project_window(_projection_shader, zone.root, _room, camera, true, false, active_facing, zone.room and zone != _room)
				if zone.room and zone != _room and not wall.collisions.is_empty() and wall.blocked(_sight.points, camera) != 0:
					exclusions.append_array(wall.collisions)
				any_changing = true
			else:
				wall.end_projection()
		# Neighboring roofs and entry canopies yield only where their screen pixels
		# cover the occupied room or the visible floor beyond an actual aperture.
		if _room!=null and zone.root==_room.root and zone!=_room and not hide_roof:
			for group in zone.roofs:
				group.project_window(_projection_shader,zone.root,_room,camera,false,false,active_facing,zone.room)
				if zone.room and not group.collisions.is_empty() and group.blocked(_sight.points,camera) != 0:
					exclusions.append_array(group.collisions)
			any_changing = true
		zone.live = any_changing
		cutaway_active = cutaway_active or hidden_room
