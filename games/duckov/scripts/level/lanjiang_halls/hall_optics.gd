extends RefCounted
## Raycast exact camera blockers in an isolated physics space. Those camera-only
## triangles never enter weapon, walking, visibility, or interaction collision masks.
const WallFaces:=preload("res://games/duckov/scripts/level/building_wall_faces.gd")
var space:RID
var bindings:Dictionary={}
var lenses:Dictionary={}
var active:Dictionary={}
var visuals:Dictionary={}
var materials:Dictionary={}
var real_ids:Dictionary={}
var real_by_key:Dictionary={}
var camera_exclusions:Array[RID]=[]
var front_obstructed:=false
var exterior_overhead:=false
var last_local_ray:=Vector3.ZERO
var _spans:Dictionary={}
var _face_runs:Dictionary={}
var _visible_lenses:Dictionary={}
var _hidden_lenses:Array[RID]=[]
var _slice:=-1

func set_projection(mapping:Dictionary,meshes:Dictionary,canonical:Dictionary,slice:int)->void:
	for key:String in active:_fade(key,false)
	active.clear();_visible_lenses.clear();_hidden_lenses.clear();visuals.clear()
	_slice=slice;front_obstructed=false;exterior_overhead=false
	for key:String in mapping:
		if meshes.has(mapping[key]):visuals[key]=meshes[mapping[key]]
	for source:String in lenses:
		var key:String=canonical.get(source,source)
		var id:RID=lenses[source]
		if mapping.get(key,"")==source:_visible_lenses[id]=key
		else:_hidden_lenses.append(id)

func add_face(key:String,mesh:MeshInstance3D)->void:
	var b:=mesh.get_aabb()
	var axis:=0 if b.size.x<b.size.z else 2
	var along:=2-axis
	var story:=2 if key.begins_with("Wall_F2_") else (3 if key.begins_with("Wall_F3_") else 1)
	if not _spans.has(story):_spans[story]=[]
	_spans[story].append({"key":key,"axis":axis,"line":b.get_center()[axis],"lo":b.position[along],"hi":b.end[along],"low":b.position.y,"high":b.end.y})

func prepare_faces()->void:
	for spans:Array in _spans.values():
		for run:Array in WallFaces.groups(spans):
			var members:Array[String]=[]
			for i:int in run:members.append(spans[i].key)
			for key:String in members:_face_runs[key]=members

func start()->void:
	space=PhysicsServer3D.space_create();PhysicsServer3D.space_set_active(space,true)

func attach(key:String,shape:Shape3D)->void:
	var rid:=PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(rid,PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_space(rid,space);PhysicsServer3D.body_set_collision_layer(rid,1);PhysicsServer3D.body_set_collision_mask(rid,0)
	PhysicsServer3D.body_add_shape(rid,shape.get_rid());bindings[rid]=key;lenses[key]=rid

func finish()->void:
	for rid:RID in bindings:PhysicsServer3D.free_rid(rid)
	bindings.clear()
	if space.is_valid():PhysicsServer3D.free_rid(space);space=RID()

func _fade(key:String,on:bool)->void:
	var mesh:=visuals.get(key) as MeshInstance3D
	if mesh==null:return
	var mats:Array=materials.get(mesh.mesh,[])
	if on and mats.is_empty():
		for i in mesh.mesh.get_surface_count():
			var base:=mesh.mesh.surface_get_material(i) as StandardMaterial3D
			var mat:=base.duplicate() as StandardMaterial3D
			mat.albedo_color=Color(base.albedo_color,WallFaces.OPACITY)
			mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.cull_mode=BaseMaterial3D.CULL_BACK
			mats.append(mat)
		materials[mesh.mesh]=mats
	for i in mesh.mesh.get_surface_count():mesh.set_surface_override_material(i,mats[i] if on else null)
	mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON

func update(hall:Node3D,who:Node3D,camera:Camera3D,inside:bool)->void:
	if not space.is_valid():return
	var state:=PhysicsServer3D.space_get_direct_state(space)
	if state==null:return
	var next:Dictionary={};var feet:=who.global_position
	front_obstructed=false;exterior_overhead=false
	last_local_ray=(hall.global_basis.inverse()*camera.global_basis.z).normalized()
	var local_feet:=hall.to_local(feet)
	var local_eye:=hall.to_local(camera.global_position)
	if camera.projection==Camera3D.PROJECTION_ORTHOGONAL:
		local_eye=local_feet+last_local_ray*maxf((local_eye-local_feet).dot(last_local_ray),0.)
	for story:int in _spans:
		for wall:Dictionary in _spans[story]:
			if not visuals.has(wall.key):continue
			var bounds:AABB=visuals[wall.key].get_aabb()
			# A door below a continuous lintel belongs to the same visible face.
			# Its operability and its solid leaf still use real world physics.
			if WallFaces.blocks(wall.axis,wall.line,wall.lo,wall.hi,bounds.position.y,bounds.end.y,local_feet,local_eye):
				for member:String in _face_runs[wall.key]:
					if visuals.has(member):next[member]=true
	for h:float in [.46,.95,1.50]:
		var anchor:=feet+Vector3.UP*h
		# The viewport centre is not the ray origin for an arbitrary orthographically projected subject.
		var eye:=camera.project_ray_origin(camera.unproject_position(anchor)) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else camera.global_position
		var a:=hall.to_local(eye);var b:=hall.to_local(anchor)
		if a.distance_squared_to(b)<.01:continue
		var ray:=PhysicsRayQueryParameters3D.create(a,b,1)
		var ignore:Array[RID]=_hidden_lenses.duplicate()
		ray.hit_back_faces=true
		for j in 28:
			ray.exclude=ignore
			var hit:=state.intersect_ray(ray)
			if hit.is_empty():break
			var rid:RID=hit.rid;ignore.append(rid);var key:String=_visible_lenses[rid]
			if _face_runs.has(key):
				for member:String in _face_runs[key]:
					if visuals.has(member):next[member]=true
			elif key.begins_with("CoreDeck_"):
				# One lift/stair enclosure lid, independent of adjacent banks.
				# An exact ray intersection fades it; the closed shaft stays solid.
				next[key]=true
			if not inside:
				front_obstructed=true
				# The roof/slab batch stays opaque outdoors. The real-world ray
				# has no collision surface for it, so the actor still needs a silhouette.
				if (key=="Overhead" or key.begins_with("Slab_")) and h==.95:exterior_overhead=true
	for key:String in active:
		if not next.has(key):_fade(key,false)
	for key:String in next:
		if not active.has(key):_fade(key,true)
	active=next

func trace_visible(hall:Node3D,who:Node3D,camera:Camera3D,hidden:Dictionary)->Array[RID]:
	camera_exclusions.clear()
	# All real collision batches that belong exclusively to a currently
	# translucent face/lid are optical exceptions. Passing only the .95 m hit
	# missed the neighbouring .9 m camera tracking ray along the lid's edge.
	for key:String in active:
		if real_by_key.has(key):camera_exclusions.append(real_by_key[key])
	var target:=who.global_position+Vector3.UP*.95
	var eye:=camera.project_ray_origin(camera.unproject_position(target)) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else camera.global_position
	if eye.distance_squared_to(target)<.01:return camera_exclusions
	var ray:=PhysicsRayQueryParameters3D.create(eye,target,1)
	var local_eye:=hall.to_local(eye);var local_target:=hall.to_local(target)
	var visible_hits:Dictionary={}
	if _slice>=0 and not _visible_lenses.is_empty():
		# The real collision mesh remains whole. Probe the clipped render shapes
		# separately to distinguish e.g. a visible leg from its removed 17m shaft.
		var state:=PhysicsServer3D.space_get_direct_state(space)
		var q:=PhysicsRayQueryParameters3D.create(local_eye,local_target,1)
		q.hit_back_faces=true
		var skip:Array[RID]=_hidden_lenses.duplicate()
		if state!=null:
			for i in 32:
				q.exclude=skip
				var h:=state.intersect_ray(q)
				if h.is_empty():break
				var id:RID=h.rid;skip.append(id);visible_hits[_visible_lenses[id]]=true
	for j in 40:
		ray.exclude=camera_exclusions
		var hit:=hall.get_world_3d().direct_space_state.intersect_ray(ray)
		var obj:=hit.get("collider") as CollisionObject3D
		if obj==null or not hall.is_ancestor_of(obj):break
		var rid:=obj.get_rid();var key:String=real_ids.get(rid,"")
		var missing:=(_slice>=0 and key!="" and lenses.has(key) and not visible_hits.has(key))
		if not active.has(key) and not missing and not hidden.has(rid) and obj.is_visible_in_tree():break
		camera_exclusions.append(rid)
	return camera_exclusions
