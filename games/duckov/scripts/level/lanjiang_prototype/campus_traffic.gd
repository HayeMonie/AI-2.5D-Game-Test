extends "res://games/duckov/scripts/level/qijuan_vertical.gd"
## Keep the proven physical stairs, service cars, lift doors and mid-flight opacity;
## configure limits from THIS instance's working storeys, never from the six-storey library.

func build_jobs(parent:Node3D, roots:Array, layout:Dictionary)->Array[Callable]:
	var jobs:Array[Callable]=[]
	var floors:Array = layout.floors
	assert(not floors.is_empty() and roots.size()==floors.size())
	runtime=geo.group(parent,"VerticalRoutes")
	var levels:Array[float]=[]
	var core_list:Array=floors[0].cores
	for f:Dictionary in floors:
		var n:=int(f.number)
		var key:=StringName("F%d"%n)
		var plan:=Rect2(-float(f.width)*.5,-float(f.depth)*.5,float(f.width),float(f.depth))
		var top:=float(f.base)+(GROUND_FINISH_RISE if n==1 else 0.)
		bases.append(float(f.base));plans.append(plan);levels.append(top)
		walk.floors[key]={"height":top,"plan":plan}
		if n>=floors.size():continue
		for c:Dictionary in core_list:
			if c.kind!="stair":continue
			var k:=StringName("%s_F%d"%[c.id,n])
			_links[k]={"id":c.id,"from":n}
			walk.stairs[k]=[key,StringName("F%d"%(n+1))]
	walk.name="WalkingSupport";runtime.add_child(walk)
	for i in floors.size():
		var floor_info:Dictionary=floors[i]
		if floors.size()==1:
			# Closed shafts are not holes into the void; keep a continuous underside.
			floor_info=floor_info.duplicate(false);floor_info.cores=[]
		jobs.append(_floor.bind(roots[i],floor_info,plans[i],levels[i]-float(bases[i])))
	if floors.size()>1:
		for c:Dictionary in core_list:
			if c.kind!="stair":continue
			jobs.append(_build_stair.bind(roots,c,levels))
		lifts=Lift.new();lifts.name="Lifts";runtime.add_child(lifts)
		jobs.append_array(lifts.build_jobs(geo,roots,core_list,bases))
	else:
		var dead:=geo.solid(roots[0],"ClosedTransportCores")
		for c:Dictionary in core_list:
			if str(layout.id)=="12":jobs.append(_market_core.bind(roots[0],dead,c))
			else:
				jobs.append(_closed_core_faces.bind(roots[0],dead,c))
	jobs.append(update_view.bind({"floor":0},false))
	return jobs

func _closed_core_faces(root:Node3D,body:StaticBody3D,c:Dictionary)->void:
	# Keep the engineering enclosure and its solid exactly where authored. Split
	# the existing six box surfaces so cutaways affect just the obstructing side.
	var size:=Vector3(c.w,2.6,c.d)
	var mid:=Vector3(c.x+size.x*.5,size.y*.5,c.z+size.z*.5)
	geo.box_shape(body,mid,size)
	var core:=geo.group(root,"ReservedCore_"+str(c.id))
	var rows:Array=root.get_meta(&"additional_wall_faces",[])
	for side:String in ["W","E","N","S","top","bottom"]:
		var vector:Vector3={"W":Vector3.LEFT,"E":Vector3.RIGHT,"N":Vector3.FORWARD,"S":Vector3.BACK,"top":Vector3.UP,"bottom":Vector3.DOWN}[side]
		var axis:=0 if side in ["W","E"] else (2 if side in ["N","S"] else 1)
		var center:=mid+vector*size[axis]*.5
		var quad:=QuadMesh.new()
		quad.size=Vector2(size.x,size.z) if axis==1 else Vector2(size[2-axis],size.y)
		var panel:=MeshInstance3D.new();panel.name=side;panel.mesh=quad
		panel.material_override=geo.material(Color("#8a9794"))
		core.add_child(panel);panel.position=center
		if axis==1:
			panel.rotation.x=-vector.y*PI*.5
			continue
		panel.rotation.y=atan2(vector.x,vector.z)
		var extent:=size;extent[axis]=.02
		rows.append({"node":panel,"box":AABB(center-extent*.5,extent),"side":side,"line":center[axis],"a":mid[2-axis]-size[2-axis]*.5,"b":mid[2-axis]+size[2-axis]*.5,"room":"Core_"+str(c.id)})
	root.set_meta(&"additional_wall_faces",rows)

func _market_core(floor_root:Node3D,body:StaticBody3D,c:Dictionary)->void:
	# The existing footprint is a closed stair or shaft, not usable public floor.
	# Model the partition and sealed door as seen in the F1 cutaway, with no slab on top.
	var core:=geo.group(floor_root,"ClosedCore_"+str(c.id))
	var w:=float(c.w);var d:=float(c.d);var h:=2.60;var t:=.16
	var stair:bool=c.kind=="stair";var service:bool=c.kind=="service"
	var side:=1. if stair else -1.
	core.position=Vector3(float(c.x)+w*.5,0,float(c.z)+d*.5)
	var wall:=Color("#d6d0bc");var plinth:=Color("#61746c");var rim:=Color("#a49776")
	var front:=side*(d-t)*.5;var door_width:=1.20 if stair else 1.38
	var jamb:=(w-door_width)*.5
	var faces:Array=[
		[Vector3(-(w-t)*.5,h*.5,0),Vector3(t,h,d-2.*t)],
		[Vector3((w-t)*.5,h*.5,0),Vector3(t,h,d-2.*t)],
		[Vector3(0,h*.5,-front),Vector3(w,h,t)],
		[Vector3(-(w-jamb)*.5,h*.5,front),Vector3(jamb,h,t)],
		[Vector3((w-jamb)*.5,h*.5,front),Vector3(jamb,h,t)]]
	var wall_rows:Array=[]
	var by_face:Array=[]
	for i in 4:by_face.append(geo.group(core,"Face%d"%i))
	for i in faces.size():
		var row:Array=faces[i]
		var surface:Node3D=by_face[mini(i,3)]
		var at:Vector3=row[0];var sz:Vector3=row[1]
		geo.box_shape(body,core.position+at,sz)
		geo.one(surface,"Plaster",Vector3(at.x,(h+.14)*.5,at.z),Vector3(sz.x,h-.24,sz.z),wall)
		geo.one(surface,"Skirting",Vector3(at.x,.105,at.z),Vector3(sz.x,.17,sz.z),plinth)
		geo.one(surface,"CutEdge",Vector3(at.x,h-.025,at.z),Vector3(sz.x,.05,sz.z),rim)
		if i>3:continue
		var ax:=0 if i<2 else 2
		var dim:=sz if i!=3 else Vector3(w,h,t)
		var mid:=core.position+at
		if i==3:mid.x=core.position.x
		wall_rows.append({"node":surface,"box":AABB(mid-dim*.5,dim),"side":"E" if ax==0 else "S","line":mid[ax],"a":mid[2-ax]-dim[2-ax]*.5,"b":mid[2-ax]+dim[2-ax]*.5,"room":"Core_"+str(c.id)})
	var facade:Node3D=by_face[3]
	geo.one(facade,"Lintel",Vector3(0,2.455,front),Vector3(door_width,.19,t),wall)
	geo.one(facade,"LintelCap",Vector3(0,h-.025,front),Vector3(door_width,.05,t),rim)
	var leaf_at:=Vector3(0,1.20,front-side*.035)
	geo.box_shape(body,core.position+Vector3(0,h*.5,front),Vector3(door_width,h,t))
	geo.one(facade,"DoorFrame",leaf_at,Vector3(door_width,2.32,.10),Color("#394b49"))
	var leaf_color:=Color("#508078") if stair else (Color("#65736e") if service else Color("#899997"))
	var leaves:=1 if stair else 2
	for i in leaves:
		var panel_w:=(door_width-.10)/leaves
		var x:=(float(i)+.5-float(leaves)*.5)*panel_w
		geo.one(facade,"SealedDoor",leaf_at+Vector3(x,0,side*.055),Vector3(panel_w-.015,2.22,.045),leaf_color)
	if stair:
		geo.one(facade,"DoorPull",leaf_at+Vector3(.38,-.10,side*.091),Vector3(.043,.18,.038),Color("#c6c4b1"))
		var treads:Array=[]
		for i in 7:
			var rise:=.14*float(i+1)
			treads.append(geo.box_xf(Vector3(0,.02+rise*.5,d*.5-1.25-float(i)*.30),Vector3(1.32,rise,.30)))
		geo.batches(core,"LowerStairFlight",treads,Color("#aaa69a"))
	else:
		geo.one(facade,"BlankCallPlate",leaf_at+Vector3(door_width*.5+.18,.07,side*.115),Vector3(.10,.21,.025),Color("#465754"))
	var title:="楼梯" if stair else ("货梯" if service else "客梯")
	var caption:="%s %s · 未开放"%[c.id,title]
	_market_core_sign(facade,"ClosedNotice",caption,d,side)
	# The rear faces the public corridor on the east bank, so it needs an ID too.
	if not stair:_market_core_sign(by_face[2],"CoreDirectory",caption,d,-side)
	var extra:Array=floor_root.get_meta(&"additional_wall_faces",[])
	extra.append_array(wall_rows);floor_root.set_meta(&"additional_wall_faces",extra)

func _market_core_sign(core:Node3D,title:String,caption:String,depth:float,side:float)->void:
	var plaque_at:=Vector3(0,2.42,side*(depth*.5+.018))
	geo.one(core,title+"Plate",plaque_at,Vector3(1.49,.25,.032),Color("#294843"))
	var label:=geo.note(core,title,caption,plaque_at+Vector3.BACK*side*.022,0. if side>0. else PI,.004)
	label.outline_size=0;label.modulate=Color("#faf1d8")

func _build_stair(roots:Array,c:Dictionary,levels:Array[float])->void:
	var s:=Stair.new()
	s.build(geo,walk,runtime,roots,c,levels)
	stairs[str(c.id)]=s
	for piece:GeometryInstance3D in runtime.get_node(NodePath(str(c.id))).find_children("*","GeometryInstance3D",true,false):
		_route_meshes.append(piece)

func build(parent:Node3D,roots:Array,layout:Dictionary)->void:
	for job in build_jobs(parent,roots,layout):job.call()

func actor_state(actor:Node3D)->Dictionary:
	var data:={"floor":0,"on_stair":false,"on_lift":false,"riding":false,"part":&"","stair":"","lower_floor":0,"upper_floor":0,"preview_floor":0,"preview_alpha":0.,"can_interact":false}
	if not is_instance_valid(actor):return data
	var p:=runtime.to_local(actor.global_position)
	if not (plans[0] as Rect2).grow(.15).has_point(Vector2(p.x,p.z)) or p.y<-.55 or p.y>bases.back()+4.5:return data
	if lifts!=null:
		var cab:=lifts.occupant_state(actor)
		if not cab.is_empty():data.merge(cab,true);return data
	var id:=walk.surface_of(actor)
	var part:=walk.stair_part_of(actor)
	if id==&"" and actor is CharacterBody3D:
		var s:=_fallback_surface(actor)
		id=s.get("surface",&"");part=s.get("part",&"")
	if _links.has(id):
		var l:Dictionary=_links[id];var n:=int(l.from)
		data.merge({"floor":n,"lower_floor":n,"upper_floor":n+1,"stair":l.id,"on_stair":true,"part":part,"preview_floor":n+1 if part==Stair.UPPER else 0,"preview_alpha":.32 if part==Stair.UPPER else 0.},true)
	elif walk.floors.has(id):
		var n:=int(String(id).substr(1));data.merge({"floor":n,"lower_floor":n,"upper_floor":n,"can_interact":walk.can_use(actor,id)},true)
	else:
		for i in range(bases.size()-1,-1,-1):
			if p.y>=float(bases[i])-.19 and (plans[i] as Rect2).has_point(Vector2(p.x,p.z)):
				data.floor=i+1;data.lower_floor=i+1;data.upper_floor=i+1;break
	return data
