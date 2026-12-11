extends Node3D
## Independently playable F1 engineering slice. The roof/cut walls are optical only:
## solid door panels, raked floor and seat rows always remain in the physics world.
const Pocket:=preload("res://games/duckov/scripts/level/lanjiang_w2/pocket_door.gd")
const Furniture:=preload("res://games/duckov/scripts/level/qijuan_furnishings.gd")
const Net:=preload("res://games/duckov/scripts/net/net_service.gd")
const Optics:=preload("res://games/duckov/scripts/level/lanjiang_halls/hall_optics.gd")
@export var plan_resource:Resource
var plan:Dictionary
var instance_key:String
var doors:Dictionary={}
var fixtures:Dictionary={} # New dedicated cabinets stay unsearchable until a source-approved fit-out.
var floors:Array[Node3D]=[]
var room_views:Dictionary={}
var room_list:Dictionary={}
var _faces:Dictionary={}
var _upper_faces:Dictionary={}
var _sections:Array=[]
var _section_roots:Dictionary={}
var _upper:Node3D
var _all_meshes:Dictionary={}
var _play_storey:=-1 # Negative: independent model/exterior inspection. Campus defaults to F1.
var _applied:=-99
var _subject:Node3D
var _fronts:Dictionary={}
var _jobs:Array[Callable]=[]
var _step:=0
var _shared:Node3D
var _interior:Node3D
var _roof:MeshInstance3D
var _seen:=""
var _label:=""
var _last:=Vector3.INF
var _next_update:=-1
var optics:=Optics.new()
var _last_look:=Vector3.ZERO
var _last_camera:=Vector3.INF
var _shared_ids:Dictionary={}
var _hidden_rids:Dictionary={}
var _in_building:=false
var campus_costliest_step:=""
var campus_costliest_us:=0

func _ready()->void:
	plan=plan_resource.get_meta(&"plan")
	_sections=plan_resource.get_meta(&"storey_sections",[])
	_play_storey=1 if get_meta(&"campus_stream_build",false) else -1
	for i in _sections.size():
		for key:String in _sections[i]:_section_roots[_sections[i][key]]=key
	optics.start()
	instance_key=str(get_meta(&"campus_instance_id",name))
	set_meta(&"campus_art_approved",false)
	_interior=Node3D.new();_interior.name="F1";add_child(_interior);floors.append(_interior)
	_upper=Node3D.new();_upper.name="UpperStoreyVisuals";add_child(_upper)
	_shared=Node3D.new();_shared.name="SharedTripoFurnishings";_interior.add_child(_shared)
	for r:Dictionary in plan.floors[0].rooms:
		room_list[r.id]=r
		var root:=Node3D.new();root.name="Fit_"+str(r.id);_interior.add_child(root);room_views[r.id]=root
	var meshes:Dictionary=plan_resource.get_meta(&"meshes")
	var campus_ground:=bool(get_meta(&"campus_stream_build",false))
	for key:String in meshes:
		# In the campus scene its surveyed paving already owns the exterior grade.
		if campus_ground and key=="SiteGround":continue
		_jobs.append(_mesh.bind(key,meshes[key]))
	var solid:Dictionary=plan_resource.get_meta(&"solids")
	for key:String in solid:
		_jobs.append(_solid.bind(key,solid[key]))
	var camera_shapes:Dictionary=plan_resource.get_meta(&"camera_surfaces")
	for key:String in camera_shapes:_jobs.append(optics.attach.bind(key,camera_shapes[key]))
	_jobs.append(optics.prepare_faces)
	for d:Dictionary in plan.doors:_jobs.append(_door.bind(d))
	var members:Dictionary={}
	for a:Dictionary in plan.shared:
		if not members.has(a.room):members[a.room]=[]
		var yaw:=float({"N":180.,"S":0.,"E":90.,"W":-90.}[a.face])
		members[a.room].append({"id":a.id,"room":a.room,"asset":a.asset,"x":a.x,"z":a.z,"yaw":yaw,"search_pool":""})
	for key:String in members:_jobs.append(_mount_shared.bind(key,members[key]))
	_jobs.append(_apply_view_layer.bind(true))
	if not bool(get_meta(&"campus_stream_build",false)):
		while not campus_build_slice(0):pass

func campus_build_slice(budget:int)->bool:
	var end:=Time.get_ticks_usec()+budget
	while _step<_jobs.size():
		var job:=_jobs[_step];_step+=1
		var t:=Time.get_ticks_usec();job.call();var spent:=Time.get_ticks_usec()-t
		if spent>campus_costliest_us:campus_costliest_us=spent;campus_costliest_step=str(job.get_method())
		if budget>0 and Time.get_ticks_usec()>=end and _step<_jobs.size():return false
	_jobs.clear();return true

func _mesh(key:String,data:Mesh)->void:
	var mi:=MeshInstance3D.new();mi.name=key;mi.mesh=data
	mi.set_meta(&"engineering_control",true)
	var root_key:String=_section_roots.get(key,key)
	if root_key.begins_with("Props_"):
		(room_views[root_key.trim_prefix("Props_")] as Node3D).add_child(mi)
	elif key.begins_with("Section2_") or key.begins_with("Section3_") or root_key.begins_with("Slab_") or root_key.begins_with("Wall_F2_") or root_key.begins_with("Wall_F3_"):_upper.add_child(mi)
	else:_interior.add_child(mi)
	_all_meshes[key]=mi
	if key=="Overhead":_roof=mi
	if key.begins_with("Wall_"):
		if key.begins_with("Wall_F2_") or key.begins_with("Wall_F3_"):_upper_faces[key]=mi
		else:_faces[key]=mi
		optics.add_face(key,mi)
	if key.begins_with("Section"):mi.hide()

func _solid(key:String,shape:Shape3D)->void:
	var body:=StaticBody3D.new();body.name="Physics_"+key;body.collision_layer=1;body.collision_mask=0
	if key.begins_with("Fit_"):body.add_to_group(&"no_auto_step")
	var cs:=CollisionShape3D.new();cs.shape=shape;body.add_child(cs);_interior.add_child(body)
	optics.real_ids[body.get_rid()]=key
	optics.real_by_key[key]=body.get_rid()

func _door(d:Dictionary)->void:
	var leaf:=Pocket.new();leaf.name=str(d.id);_interior.add_child(leaf)
	leaf.position=Vector3(d.x,0,d.z);leaf.rotation.y=deg_to_rad(float({"N":180,"S":0,"E":90,"W":-90}[d.side]))
	var key:="%s/F1/%s/Door"%[instance_key,d.id]
	leaf.build(key,d.w,d.h,"utility" if "卫" in d.name else "room","SHELL" in d.rings,str(d.rings[0]))
	doors[key]=leaf
	for id:String in d.rings:
		if not _fronts.has(id):_fronts[id]=[]
		_fronts[id].append([d,leaf])

func _mount_shared(id:String,items:Array)->void:
	Furniture.build_room(_shared,id,items)
	var mounted:=_shared.get_node(NodePath(id)) as Node3D
	mounted.reparent(room_views[id],false)
	var ids:Array=[]
	for child:Node in mounted.find_children("*","CollisionObject3D",true,false):ids.append((child as CollisionObject3D).get_rid())
	_shared_ids[id]=ids

func current_room(pos:Vector3)->String:
	for id:String in room_list:
		var r:Dictionary=room_list[id]
		if Rect2(r.x,r.z,r.w,r.d).has_point(Vector2(pos.x,pos.z)):return id
	return ""

func campus_bind(who:Node3D,camera:Camera3D)->void:
	campus_view(who,camera)

func campus_set_play_storey(number:int,_own:bool)->void:
	if _play_storey==number:return
	_play_storey=number;_last=Vector3.INF
	if _jobs.is_empty() and _roof!=null:_apply_view_layer(true)

func _contains(pos:Vector3)->bool:
	var extent:=Vector2(float(plan.size[0]),float(plan.size[1]))
	return pos.y>=-1.65 and pos.y<5. and Rect2(-extent*.5+Vector2(.42,.42),extent-Vector2(.84,.84)).has_point(Vector2(pos.x,pos.z))

func campus_current_storey()->int:
	return 1 if is_instance_valid(_subject) and _contains(to_local(_subject.global_position)) else 0

func _apply_view_layer(force:=false)->void:
	var layer:=_play_storey if _play_storey>=0 else (1 if _in_building and not _sections.is_empty() else -1)
	if layer==_applied and not force:return
	_applied=layer
	var mapping:Dictionary={}
	if layer<0:
		for key:String in _all_meshes:
			if not key.begins_with("Section"):mapping[key]=key
	elif layer>0 and layer<=_sections.size():
		mapping=_sections[layer-1]
	_interior.visible=layer<0 or layer==1
	optics.set_projection(mapping,_all_meshes,_section_roots,layer)
	var visible_keys:Dictionary={}
	for value:String in mapping.values():visible_keys[value]=true
	for key:String in _all_meshes:
		(_all_meshes[key] as MeshInstance3D).visible=visible_keys.has(key)

func campus_view(who:Node3D,camera:Camera3D)->void:
	if not is_instance_valid(who) or not is_instance_valid(camera) or _roof==null:return
	_subject=who
	var pos:=to_local(who.global_position)
	var now:=Time.get_ticks_msec()
	var look:=camera.global_basis.z
	if _last.distance_squared_to(pos)<.09 and _last_look.dot(look)>.9999 and _last_camera.distance_squared_to(camera.global_position)<.04 and now<_next_update:return
	_last=pos;_next_update=now+110
	_last_look=look;_last_camera=camera.global_position
	var inside:=_contains(pos)
	var current:=current_room(pos) if inside else ""
	_in_building=inside
	_seen=current
	_label=("F1 · "+str(room_list[current].name) if not current.is_empty() else "F1 · 通廊") if inside else ""
	_apply_view_layer()
	var eye:=who.global_position+Vector3.UP*1.15
	optics.update(self,who,camera,inside)
	_hidden_rids.clear()
	for id:String in room_views:
		var show_room:=id==current
		if not show_room and not optics.front_obstructed:
			for row:Array in _fronts.get(id,[]):
				var portal:Dictionary=row[0];var leaf:Pocket=row[1]
				if leaf.door_fraction<.45:continue
				var normal:Vector3={"N":Vector3.FORWARD,"S":Vector3.BACK,"W":Vector3.LEFT,"E":Vector3.RIGHT}[portal.side]
				# Portal pairs across thin walls share one leaf and one sight line.
				var destination:=leaf.global_position+Vector3.UP*1.15-global_basis*normal*.65
				if eye.distance_squared_to(destination)>24.*24.:continue
				var ray:=PhysicsRayQueryParameters3D.create(eye,destination,1)
				if who is CollisionObject3D:ray.exclude=[who.get_rid()]
				if get_world_3d().direct_space_state.intersect_ray(ray).is_empty():show_room=true;break
		(room_views[id] as Node3D).visible=show_room
		if not show_room:
			var solid:=_interior.get_node_or_null(NodePath("Physics_Fit_"+id)) as CollisionObject3D
			if solid!=null:_hidden_rids[solid.get_rid()]=true
			for rid:RID in _shared_ids.get(id,[]):_hidden_rids[rid]=true

func campus_label(_who:Node3D)->String:return _label
func campus_sight_exclusions(who:Node3D,camera:Camera3D)->Array[RID]:
	if _applied<0 and not _in_building and optics.active.is_empty():return []
	return optics.trace_visible(self,who,camera,_hidden_rids)
func campus_render_obstructed()->bool:return optics.exterior_overhead
func _exit_tree()->void:
	optics.finish()
func campus_can_unload()->bool:
	for leaf:Pocket in doors.values():
		if not is_equal_approx(leaf.door_fraction,float(leaf.door_open)):return false
	return true
func campus_save()->Dictionary:
	var s:Dictionary={}
	for key:String in doors:s[key]=(doors[key] as Pocket).snapshot()
	return {"id":instance_key,"version":1,"doors":s}
func campus_restore(s:Dictionary)->void:
	if not Net.simulates(get_tree()) or s.get("id","")!=instance_key or s.get("version",0)!=1:return
	for key:String in s.get("doors",{}):
		if doors.has(key):
			var leaf:Pocket=doors[key];var state:Array=s.doors[key];leaf.door_open=bool(state[1]);leaf._set_fraction(float(state[2]));leaf.set_physics_process(not is_equal_approx(leaf.door_fraction,float(leaf.door_open)))
