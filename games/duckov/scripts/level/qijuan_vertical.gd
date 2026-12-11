extends RefCounted
## The six real walking stories are independent of camera cutaways.
const Geo:=preload("res://games/duckov/scripts/level/qijuan_stair_geometry.gd")
const Stair:=preload("res://games/duckov/scripts/level/qijuan_stair_core.gd")
const Lift:=preload("res://games/duckov/scripts/level/qijuan_lift.gd")
const Support:=preload("res://games/duckov/scripts/level/building_floor_layout.gd")
const COURT_GUARD:=Color("#5a7169")
# CampusGround remains visible at Y=0, including beneath the ground-floor stair shafts.
const GROUND_FINISH_RISE:=0.02
var geo:=Geo.new()
var walk:=Support.new()
var stairs:Dictionary={}
var lifts:Lift
var runtime:Node3D
var bases:Array=[]
var plans:Array=[]
var _links:Dictionary={}
var _view_key:=""
var _route_meshes:Array[GeometryInstance3D]=[]
var _route_opacity:=1.
var play_storey:=0
var _last_state:Dictionary={}
var _last_inside:=false

func storey_during_play(actor:Node3D,state:Dictionary)->int:
	var number:=int(state.get("floor",0))
	if play_storey<=0 or not state.get("on_stair",false):return number
	var lower:=int(state.get("lower_floor",number))
	var upper:=int(state.get("upper_floor",number))
	var from:=str(walk.from_floor(actor))
	# Keep the departure level for both directions until the real landing
	# commits. When attached mid-flight use the segment under the actor.
	if from=="F%d"%lower:return lower
	if from=="F%d"%upper:return upper
	return upper if state.get("part")==Stair.UPPER else lower

func set_play_storey(number:int,own:bool)->void:
	if play_storey==number and _last_inside==own:return
	play_storey=number
	update_view(_last_state,own)

func build(parent:Node3D,floor_roots:Array,layout:Dictionary) -> void:
	var floors:Array=layout.get("floors",[])
	assert(floors.size()==6 and floor_roots.size()==floors.size())
	runtime=geo.group(parent,"VerticalRoutes")
	var first_cores:Array=floors[0].cores
	var walking_heights:Array[float]=[]
	for f:Dictionary in floors:
		var key:=StringName("F%d"%int(f.number))
		var bounds:=Rect2(-float(f.width)*.5,-float(f.depth)*.5,float(f.width),float(f.depth))
		bases.append(float(f.base));plans.append(bounds)
		var surface_y:=float(f.base)+(GROUND_FINISH_RISE if int(f.number)==1 else 0.0)
		walking_heights.append(surface_y)
		walk.floors[key]={"height":surface_y,"plan":bounds}
		if int(f.number)<floors.size():
			for c:Dictionary in first_cores:
				if c.kind!="stair":continue
				var stair_key:=StringName("%s_F%d"%[str(c.id),int(f.number)])
				_links[stair_key]={"id":str(c.id),"from":int(f.number)}
				walk.stairs[stair_key]=[key,StringName("F%d"%(int(f.number)+1))]
	walk.name="WalkingSupport";runtime.add_child(walk)
	for i in floors.size():
		_floor(floor_roots[i],floors[i],plans[i],walking_heights[i]-float(bases[i]))
	for c:Dictionary in first_cores:
		if str(c.kind)!="stair":continue
		var stair:=Stair.new()
		stair.build(geo,walk,runtime,floor_roots,c,walking_heights)
		stairs[str(c.id)]=stair
		for piece:GeometryInstance3D in runtime.get_node(NodePath(str(c.id))).find_children("*","GeometryInstance3D",true,false):
			_route_meshes.append(piece)
	lifts=Lift.new();lifts.name="Lifts";runtime.add_child(lifts)
	lifts.build(geo,floor_roots,first_cores,bases)
	update_view({"floor":0},false)

func _rect(c:Dictionary)->Rect2:
	return Rect2(float(c.x),float(c.z),float(c.w),float(c.d))

func _subtract(src:Array,hole:Rect2)->Array:
	var result:Array=[]
	for r:Rect2 in src:
		if not r.intersects(hole):result.append(r);continue
		var s:=r.intersection(hole)
		for piece:Rect2 in [
				Rect2(r.position,Vector2(r.size.x,s.position.y-r.position.y)),
				Rect2(r.position.x,s.end.y,r.size.x,r.end.y-s.end.y),
				Rect2(r.position.x,s.position.y,s.position.x-r.position.x,s.size.y),
				Rect2(s.end.x,s.position.y,r.end.x-s.end.x,s.size.y)]:
			if piece.size.x>.004 and piece.size.y>.004:result.append(piece)
	return result

func _floor(parent:Node3D,f:Dictionary,plan:Rect2,top:float)->void:
	var id:=int(f.number)
	var rects:Array=[plan]
	var guard_rects:Array=[]
	for core:Dictionary in f.cores:rects=_subtract(rects,_rect(core))
	if id>1:
		for gap:Dictionary in f.voids:
			var cut:=_rect(gap)
			rects=_subtract(rects,cut);guard_rects.append(cut)
	var group:=geo.group(parent,"WalkableFloor")
	var body:=geo.solid(group,"PhysicalDeck");walk.tag_surface(body,StringName("F%d"%id))
	var deck:Array=[];var depth:=.17
	for r:Rect2 in rects:
		var c:=r.get_center();var at:=Vector3(c.x,top-depth*.5,c.y)
		var dim:=Vector3(r.size.x,depth,r.size.y)
		deck.append(geo.box_xf(at,dim))
		geo.box_shape(body,at,dim)
	geo.batches(group,"FloorFinish",deck,Geo.floor_finish(id))
	if not guard_rects.is_empty():
		var edges:=geo.solid(group,"AtriumGuards");var visible_rails:Array=[]
		for rect:Rect2 in guard_rects:
			var p:=rect.position;var e:=rect.end
			var corners:=[Vector3(p.x,0,p.y),Vector3(e.x,0,p.y),Vector3(e.x,0,e.y),Vector3(p.x,0,e.y)]
			for k in 4:
				var a:Vector3=corners[k];var b:Vector3=corners[(k+1)%4]
				var span:Vector3=(a-b).abs()
				geo.box_shape(edges,(a+b)*.5+Vector3.UP*.56,Vector3(maxf(.075,span.x),1.12,maxf(.075,span.z)))
				for h:float in [.53,1.10]:visible_rails.append(geo.bar(a+Vector3.UP*h,b+Vector3.UP*h,.075))
				var count:=ceili(a.distance_to(b)/1.36)
				for j in range(count):
					var p3:=a.lerp(b,float(j)/count)+Vector3.UP*.54
					visible_rails.append(geo.box_xf(p3,Vector3(.052,1.08,.052)))
		geo.batches(group,"AtriumBalustrade",visible_rails,COURT_GUARD)

func _fallback_surface(actor:CharacterBody3D)->Dictionary:
	var ray:=PhysicsRayQueryParameters3D.create(actor.global_position+Vector3.UP*.17,actor.global_position-Vector3.UP*.42,1,[actor.get_rid()])
	var hit:=actor.get_world_3d().direct_space_state.intersect_ray(ray)
	var b:=hit.get("collider") as CollisionObject3D
	if b!=null and b.get_meta(Support.OWNER,0)==walk.get_instance_id():
		return {"surface":b.get_meta(Support.SURFACE,&""),"part":b.get_meta(Support.STAIR_PART,&"")}
	return {}

func actor_state(actor:Node3D)->Dictionary:
	var result:={"floor":0,"on_stair":false,"on_lift":false,"riding":false,"part":&"","stair":"","lower_floor":0,
		"upper_floor":0,"preview_floor":0,"preview_alpha":0.0,"can_interact":false}
	if not is_instance_valid(actor) or not is_instance_valid(runtime):return result
	var feet:=runtime.to_local(actor.global_position)
	if absf(feet.x)>72.8 or absf(feet.z)>42.8 or feet.y<-.9 or feet.y>31.:return result
	if lifts!=null:
		var lift_state:=lifts.occupant_state(actor)
		if not lift_state.is_empty():
			result.merge(lift_state,true);return result
	var id:=walk.surface_of(actor)
	var part:=walk.stair_part_of(actor)
	if id==&"" and actor is CharacterBody3D:
		var contact:=_fallback_surface(actor)
		id=contact.get("surface",&"");part=contact.get("part",&"")
	if _links.has(id):
		var link:Dictionary=_links[id];var bottom:=int(link.from)
		result.merge({"floor":bottom,"lower_floor":bottom,"upper_floor":bottom+1,"stair":link.id,
			"on_stair":true,"part":part,"preview_floor":bottom+1 if part==Stair.UPPER else 0,
			"preview_alpha":.32 if part==Stair.UPPER else 0.0},true)
	elif walk.floors.has(id):
		var n:=int(String(id).trim_prefix("F"))
		result.merge({"floor":n,"lower_floor":n,"upper_floor":n,"can_interact":walk.can_use(actor,id)},true)
	else:
		# A floor state is not established in mid-air. Keep the nearest floor
		# below visible for the camera, but do not unlock its interactions.
		for i in range(bases.size()-1,-1,-1):
			if feet.y>=float(bases[i])-.22 and (plans[i] as Rect2).has_point(Vector2(feet.x,feet.z)):
				result.floor=i+1;result.lower_floor=i+1;result.upper_floor=i+1;break
	return result

func update_view(state:Dictionary,inside:bool)->void:
	_last_state=state;_last_inside=inside
	var f:=int(state.get("floor",0));var p:StringName=state.get("part",&"");var s:=str(state.get("stair",""))
	if play_storey>0:f=play_storey
	var lobby:=float(state.get("lobby_alpha",1.))
	if lobby<=.002:f=0
	if not is_equal_approx(lobby,_route_opacity):
		_route_opacity=lobby
		for m in _route_meshes:m.transparency=1.-lobby
	var bottom:=int(state.get("lower_floor",0))
	var key:="%s:%d:%s:%s:%d:%d"%[inside,f,p,s,bottom,play_storey]
	if key==_view_key:return
	_view_key=key
	for stair:Stair in stairs.values():stair.display(f,p,s,bottom,inside,play_storey>0)
	if lifts!=null:lifts.show_interior(inside,f)

func lift_anchor(actor:Node3D)->Vector3:
	return lifts.anchor(actor) if is_instance_valid(lifts) else Vector3.INF

func lift_prompt(actor:Node3D)->String:
	return lifts.prompt(actor) if is_instance_valid(lifts) else ""

func lift_prompt_data(actor:Node3D)->Dictionary:
	return lifts.prompt_data(actor) if is_instance_valid(lifts) else {}

func interact_lift(actor:Node3D)->bool:
	return lifts.interact(actor) if is_instance_valid(lifts) else false

func select_lift_floor(actor:Node3D,destination:int)->bool:
	return lifts.select_destination(actor,destination) if is_instance_valid(lifts) else false
