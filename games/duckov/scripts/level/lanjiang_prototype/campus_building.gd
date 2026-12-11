extends Node3D
## Campus engineering slice; entrance and room IDs belong to an INSTANCE, never the reusable prototype.
const Traffic:=preload("res://games/duckov/scripts/level/lanjiang_prototype/campus_traffic.gd")
const Partitions:=preload("res://games/duckov/scripts/level/lanjiang_prototype/campus_partitions.gd")
const TeachingPartitions:=preload("res://games/duckov/scripts/level/lanjiang_prototype/teaching_partitions.gd")
const Shell:=preload("res://games/duckov/scripts/level/lanjiang_prototype/campus_shell.gd")
const ModuleSkin:=preload("res://games/duckov/scripts/level/lanjiang_prototype/campus_module_skin.gd")
const Sections:=preload("res://games/duckov/scripts/level/campus_storey_sections.gd")
const Fixture:=preload("res://games/duckov/scripts/level/lanjiang_prototype/campus_fixture.gd")
const Door:=preload("res://games/duckov/scripts/level/qijuan_door.gd")
const TeachingDoor:=preload("res://games/duckov/scripts/level/lanjiang_prototype/teaching_door.gd")
const LiftControl:=preload("res://games/duckov/scripts/level/qijuan_lift_control.gd")
const Furnish:=preload("res://games/duckov/scripts/level/qijuan_furnishings.gd")
const Pools:=preload("res://games/duckov/scripts/level/preview_room_search_specs.gd")
const Rules:=preload("res://games/duckov/scripts/net/net_defs.gd")
const Net:=preload("res://games/duckov/scripts/net/net_service.gd")
@export var plan_resource:Resource
@export var fixture_catalog:Resource
@export var exterior_kit:Resource
var _production_skin:ModuleSkin
var _play_storey:=0
var _section_decks:=Sections.new()
var _last_room_floor:=0
var plan:Dictionary
var instance_key:String
var traffic:=Traffic.new()
var walls:=Partitions.new()
var shell:Shell
var floors:Array[Node3D]=[]
var doors:Dictionary={}
var fixtures:Dictionary={}
var lift_control:LiftControl
var _visible_floor:=-1
var _preview_floor:=-1
var _floor_meshes:Array=[]
var _fixture_roots:Array[Node3D]=[]
var _entrances:Array[Node3D]=[]
var _opacity:Array[float]=[]
var _room:Dictionary={}
var _last_label:=""
var _actor:Node3D
var _sample_key:=""
var _sample_pos:=Vector3.INF
var _sample_camera:=Vector3.ZERO
var _sample_ms:=-1000
var _sight_cache:Array[RID]=[]
var _sight_key:=""
var _sight_eye:=Vector3.INF
var _sight_chest:=Vector3.INF
var _sight_ms:=-1000

var _build_queue:Array[Callable]=[]
var _build_cursor:=0
var campus_costliest_step:=""
var campus_costliest_us:=0

func _ready()->void:
	# Streaming can dispose this building between any two jobs. Its shell must
	# already be an owned child even before the final assembly step.
	if shell==null:shell=Shell.new()
	shell.name="EngineeringEnvelope";add_child(shell)
	plan=plan_resource.get_meta(&"plan")
	if str(plan.id)=="04":walls=TeachingPartitions.new()
	instance_key=str(get_meta(&"campus_instance_id",name))
	set_meta(&"campus_art_approved",false)
	for f:Dictionary in plan.floors:
		var n:=Node3D.new();n.name="F%d"%int(f.number);n.position.y=float(f.base);add_child(n);floors.append(n)
	# Use identical assembly operations in the stand-alone and streaming cases.
	# The campus scheduler yields between rooms, doors and circulation cores.
	_build_queue.append_array(traffic.build_jobs(self,floors,plan))
	for i in floors.size():
		var f:Dictionary=plan.floors[i];var root:=floors[i]
		root.hide()
		_build_queue.append(walls.begin_floor.bind(root,f))
		for room:Dictionary in f.rooms:_build_queue.append(walls.install_room.bind(room,f))
		_build_queue.append(walls.end_floor.bind(f,str(plan.id)))
		for d:Dictionary in f.doors:_build_queue.append(_install_door.bind(root,d,i))
		var furniture:=Furnish.make_floor_root(root);_fixture_roots.append(furniture)
		var by_room:=Furnish.fixtures_by_room(f)
		for id:String in by_room:
			_build_queue.append(Furnish.build_room.bind(furniture,id,by_room[id],fixture_catalog))
		for prop:Dictionary in f.fixtures:
			if not str(prop.search_pool).is_empty():
				_build_queue.append(_install_search.bind(root,furniture,f,prop,i))
		_build_queue.append(_finish_floor.bind(root))
	if exterior_kit!=null:
		_production_skin=ModuleSkin.new();_production_skin.name="CampusArchitecture";add_child(_production_skin)
		var skin_jobs:=_production_skin.configure(exterior_kit)
		if skin_jobs.is_empty():
			set_meta(&"campus_build_error","invalid or empty release skin");_build_queue.clear();return
		_build_queue.append_array(skin_jobs)
	_build_queue.append(_finish_building)
	if not bool(get_meta(&"campus_stream_build",false)):
		while not campus_build_slice(0):pass

func campus_build_slice(microseconds:int)->bool:
	var end:=Time.get_ticks_usec()+microseconds
	while _build_cursor<_build_queue.size():
		var op:=_build_queue[_build_cursor];_build_cursor+=1
		var before:=Time.get_ticks_usec();op.call()
		var spent:=Time.get_ticks_usec()-before
		if spent>campus_costliest_us:campus_costliest_us=spent;campus_costliest_step=str(op.get_method())
		if microseconds>0 and Time.get_ticks_usec()>=end and _build_cursor<_build_queue.size():return false
	_build_queue.clear();return true

func _install_door(root:Node3D,d:Dictionary,i:int)->void:
	var node:Door=TeachingDoor.new() if str(plan.id)=="04" else Door.new()
	node.name=str(d.id)+"_Door"
	if d.kind=="entrance":add_child(node);_entrances.append(node)
	else:root.add_child(node)
	node.position=Vector3(d.x,0,d.z);node.rotation.y=deg_to_rad(float({"N":180,"S":0,"E":90,"W":-90}[d.side])+(180. if d.get("swing","in")=="out" else 0.))
	var key:="%s/F%d/%s/Door"%[instance_key,i+1,d.id]
	var kind:="utility" if "卫生" in str(d.name) or "清洁" in str(d.name) else str(d.kind)
	node.build(key,float(d.width),2.25,kind,d.kind=="entrance",d.room)
	doors[key]=node

func _install_search(root:Node3D,furniture:Node3D,f:Dictionary,prop:Dictionary,i:int)->void:
	var owner_mesh:=furniture.get_node("%s/%s"%[prop.room,prop.id]) as Node3D
	var source:Dictionary={}
	for rec:Dictionary in f.rooms:
		if rec.id==prop.room:source=rec;break
	var box:AABB=owner_mesh.get_meta(&"fixture_bounds_local")
	var face:Vector3=owner_mesh.get_meta(&"fixture_front_local")
	var key:="%s/F%d/%s/%s"%[instance_key,i+1,prop.room,prop.id]
	var target:=Fixture.new();target.name="Search";owner_mesh.add_child(target)
	target.setup(key,"room_drawer",prop.name,1.35,_stock(key,prop.search_pool),root,Rect2(),{"rects":[Rect2(source.x,source.z,source.w,source.d)],"floor_y":0.,"floor_gate":_allow_search.bind(i+1),"sides":[1],"half_width":maxf(.12,box.size.x*.5-.03),"depth":maxf(.06,face.z),"hand_y":clampf(face.y,.26,1.16),"hint_y":face.y+.10,"empty_once":true})
	fixtures[key]=target

func _finish_floor(root:Node3D)->void:
	_floor_meshes.append(root.find_children("*","GeometryInstance3D",true,false))
	_opacity.append(0.)

func _finish_building()->void:
	if traffic.lifts!=null:
		lift_control=LiftControl.new();lift_control.name="OperatingPanel";add_child(lift_control);lift_control.bind_vertical(traffic)
		lift_control.entrance_id=instance_key+"/LiftControl"
	if _production_skin==null:
		shell.install(plan)
		_section_decks.install(self,floors)
	else:
		# Keep only the optical state holder for existing sight query consumers.
		shell.name="OpticsState"

func _stock(key:String,pool:String)->Array:
	if not Net.simulates(get_tree()):return []
	var opts:Array=Pools.POOLS[pool]
	var rng:=RandomNumberGenerator.new();rng.seed=("%s/%d"%[key,int(get_meta(&"campus_round_seed",20261127))]).hash()
	var total:=0
	for row:Array in opts:total+=int(row[1])
	var num:=rng.randi_range(1,total)
	for row:Array in opts:
		num-=int(row[1])
		if num<=0:return [[1,str(row[0]),1,pool]]
	return []

func _allow_search(who:Node3D,n:int)->bool:
	# Cheap per-instance rejection first; avoid physics queries for far-away shelves.
	var p:=to_local(who.global_position)
	if absf(p.y-float(plan.floors[n-1].base))>.4 or not (traffic.plans[n-1] as Rect2).has_point(Vector2(p.x,p.z)):return false
	return traffic.walk.can_use(who,StringName("F%d"%n))

func campus_bind(actor:Node3D,camera:Camera3D)->void:
	_actor=actor;campus_view(actor,camera)

func _fade(n:int,value:float)->void:
	if is_equal_approx(_opacity[n-1],value):return
	_opacity[n-1]=value
	for m:GeometryInstance3D in _floor_meshes[n-1]:m.transparency=value

func _props(n:int,current:String,who:Node3D,where:Vector2,upstairs:bool)->void:
	var at:=who.global_position+Vector3.UP*1.18
	for room:Dictionary in plan.floors[n-1].rooms:
		var show_room:bool=current==room.id
		if upstairs:
			show_room=Rect2(room.x,room.z,room.w,room.d).grow(10.).has_point(where)
		elif not show_room:
			for opening:Dictionary in plan.floors[n-1].doors:
				if opening.room!=room.id:continue
				var d:Door=doors.get("%s/F%d/%s/Door"%[instance_key,n,opening.id])
				if d==null or d.door_fraction<=.22:continue
				var inside:=d.to_global(Vector3(0,1.18,.5 if opening.get("swing","in")=="out" else -.5))
				if at.distance_squared_to(inside)>=26.*26.:continue
				var ray:=PhysicsRayQueryParameters3D.create(at,inside,1)
				if who is CollisionObject3D:ray.exclude=[who.get_rid()]
				show_room=get_world_3d().direct_space_state.intersect_ray(ray).is_empty()
				if show_room:break
		var g:=_fixture_roots[n-1].get_node_or_null(NodePath(str(room.id))) as Node3D
		if g!=null:g.visible=show_room

func campus_view(actor:Node3D,camera:Camera3D)->void:
	if actor==null:return
	var feet:=to_local(actor.global_position)
	var s:=traffic.actor_state(actor)
	if _play_storey>0:
		s=s.duplicate();s.floor=traffic.storey_during_play(actor,s)
	var n:=int(s.floor)
	var near:=n>0
	if str(plan.id)=="10" and near:
		var court:Dictionary=plan.floors[0].voids[0]
		if Rect2(court.x,court.z,court.w,plan.size[1]/2.-float(court.z)).has_point(Vector2(feet.x,feet.z)):near=false;n=0
	_last_room_floor=n
	var alpha:=float(s.get("lobby_alpha",1.))
	var floor_n:=n if alpha>.002 else 0
	var preview:=int(s.get("preview_floor",0)) if near else 0
	if _play_storey>0:preview=0
	if not near:floor_n=0
	if floor_n!=_visible_floor or preview!=_preview_floor:
		if _visible_floor>0:walls.restore(_visible_floor)
		for i in floors.size():
			floors[i].visible=i+1 in [floor_n,preview]
		_visible_floor=floor_n;_preview_floor=preview
		for d:Node3D in _entrances:d.visible=n<=1
	if floor_n>0:_fade(floor_n,1.-alpha)
	if preview>0:_fade(preview,1.-float(s.preview_alpha))
	_room={}
	if floor_n>0:
		for r:Dictionary in plan.floors[floor_n-1].rooms:
			if Rect2(r.x,r.z,r.w,r.d).has_point(Vector2(feet.x,feet.z)):_room=r;break
		if is_instance_valid(camera):
			var key:="%d/%d/%s"%[floor_n,preview,_room.get("id","")]
			var now:=Time.get_ticks_msec()
			var ray:Vector3=(global_basis.inverse()*camera.global_basis.z).normalized()
			if key!=_sample_key or now-_sample_ms>=140 or _sample_pos.distance_squared_to(feet)>.13 or ray.dot(_sample_camera)<.997:
				_sample_key=key;_sample_ms=now;_sample_pos=feet;_sample_camera=ray
				var offset:=Vector3.UP*float(plan.floors[floor_n-1].base)
				var foot:=feet-offset;var eye:=to_local(camera.global_position)-offset
				if camera.projection==Camera3D.PROJECTION_ORTHOGONAL:eye=foot+ray*maxf((eye-foot).dot(ray),0.)
				walls.update_cut(floor_n,_room,foot,eye)
				_props(floor_n,str(_room.get("id","")),actor,Vector2(feet.x,feet.z),false)
				if preview>0:_props(preview,"",actor,Vector2(feet.x,feet.z),true)
	else:_sample_key=""
	var focused:bool=lift_control!=null and actor.has_method(&"review_interaction_node") and actor.call(&"review_interaction_node")==lift_control
	traffic.update_view(s,near)
	if traffic.lifts!=null and is_instance_valid(camera):traffic.lifts.review_camera(actor,camera,s,focused)
	if _production_skin!=null and is_instance_valid(camera):
		var head:=actor.global_position+Vector3.UP*.95
		var eye_pos:=camera.project_ray_origin(camera.unproject_position(head)) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else camera.global_position
		shell._cut=_production_skin.update_view(not near,n,feet,to_local(eye_pos))
	else:shell.view(not near,feet,camera)
	_last_label=("%s · F%d · %s"%[plan.name,n,_room.get("name","公共走廊")]) if near else ""
	if near and s.get("on_stair",false):_last_label="%s · %s 转折楼梯"%[plan.name,s.stair]
	elif near and s.get("on_lift",false):_last_label="%s · %s · F%d"%[plan.name,s.lift,s.get("indicator_floor",n)]

func campus_current_storey()->int:return _last_room_floor

func campus_set_play_storey(number:int,own:bool)->void:
	_play_storey=number
	shell.set_play_storey(number)
	if _production_skin!=null:_production_skin.set_play_storey(number)
	for i in floors.size():floors[i].visible=own and i+1==number and i+1==_visible_floor
	for d:Node3D in _entrances:d.visible=number==1
	var exterior:=not own
	_section_decks.show_deck(number,exterior)
	traffic.set_play_storey(number,own)

func campus_label(_who:Node3D)->String:return _last_label

func campus_sight_exclusions(who:Node3D,camera:Camera3D)->Array[RID]:
	if _play_storey==0 and _visible_floor<=0 and not shell._cut:return []
	var chest:=who.global_position+Vector3.UP*.9
	var eye:=camera.project_ray_origin(camera.unproject_position(chest)) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else camera.global_position
	var stamp:=Time.get_ticks_msec()
	var key:="%d/%d/%s"%[_visible_floor,_preview_floor,_room.get("id","")]
	if key==_sight_key and stamp-_sight_ms<105 and eye.distance_squared_to(_sight_eye)<.012 and chest.distance_squared_to(_sight_chest)<.012:return _sight_cache
	_sight_ms=stamp;_sight_key=key;_sight_eye=eye;_sight_chest=chest;_sight_cache.clear()
	var q:=PhysicsRayQueryParameters3D.create(eye,chest,1)
	for j in 36:
		q.exclude=_sight_cache
		var hit:=get_world_3d().direct_space_state.intersect_ray(q)
		var body:=hit.get("collider") as CollisionObject3D
		if body==null or not is_ancestor_of(body):break
		var skip:=not body.is_visible_in_tree()
		if not skip and traffic.lifts!=null:skip=traffic.lifts.is_optical_cut(body,hit.position)
		if not skip and _visible_floor>0 and body.name in [&"RoomWalls",&"ClosedTransportCores"] and floors[_visible_floor-1].is_ancestor_of(body):
			skip=walls.hit_in_cut(_visible_floor,floors[_visible_floor-1].to_local(hit.position))
		if _preview_floor>0 and floors[_preview_floor-1].is_ancestor_of(body):skip=true
		var parent:=body.get_parent_node_3d()
		while not skip and parent!=null and parent!=self:
			if int(parent.get_meta(&"current_section_mode",-1))==1:skip=true
			parent=parent.get_parent_node_3d()
		if not skip:break
		_sight_cache.append(body.get_rid())
	return _sight_cache

func campus_can_unload()->bool:
	for actor:Node in get_tree().get_nodes_in_group(Rules.GROUP_AVATAR):
		if actor is Node3D and traffic.actor_state(actor).floor>0:return false
	for d:Door in doors.values():
		if not is_equal_approx(d.door_fraction,float(d.door_open)):return false
	for f:Fixture in fixtures.values():
		if f.user_id!=0:return false
	if traffic.lifts!=null:
		for c in traffic.lifts.cars:
			if c.mode!=0 or not c.hall_queue.is_empty() or is_instance_valid(c.rider):return false
	return true

func campus_save()->Dictionary:
	var out:={"id":instance_key,"version":1,"doors":{},"fixtures":{},"cars":{}}
	for key:String in doors:out.doors[key]=(doors[key] as Door).snapshot()
	for key:String in fixtures:out.fixtures[key]=(fixtures[key] as Fixture).campus_snapshot()
	if traffic.lifts!=null:
		for c in traffic.lifts.cars:out.cars[c.key]=c.dock
	return out

func campus_restore(snapshot:Dictionary)->void:
	if snapshot.get("id","")!=instance_key or int(snapshot.get("version",0))!=1 or not Net.simulates(get_tree()):return
	for key:String in snapshot.doors:
		if doors.has(key):
			var n:Door=doors[key];var row:Array=snapshot.doors[key]
			n.door_open=bool(row[1]);n._set_fraction(float(row[2]))
	for key:String in snapshot.fixtures:
		if fixtures.has(key):(fixtures[key] as Fixture).campus_restore(snapshot.fixtures[key])
	if traffic.lifts!=null:
		for c in traffic.lifts.cars:
			var dock:=clampi(int(snapshot.cars.get(c.key,1)),1,floors.size())
			c.dock=dock;c.target=dock;c.y=float(traffic.bases[dock-1]);c.body.position.y=c.y
			traffic.lifts._door_pose(c);traffic.lifts._signs(c)
