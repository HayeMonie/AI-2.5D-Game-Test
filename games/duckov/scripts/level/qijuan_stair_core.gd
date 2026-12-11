extends RefCounted
## One aligned return stair. Floor landings remain on the story deck; flight visibility
## is separate so revealing a destination never removes support underneath the player.
const Geometry:=preload("res://games/duckov/scripts/level/qijuan_stair_geometry.gd")
const Support:=preload("res://games/duckov/scripts/level/building_floor_layout.gd")
const LOWER:=&"LowerRun"
const TURN:=&"HalfLanding"
const UPPER:=&"UpperRun"
const LEVEL_DEPTH:=1.35
const TURN_DEPTH:=1.50
const STONE:=Color("#bcb6a5")
const EDGE:=Color("#ceb67e")
const METAL:=Color("#37534d")
const LIGHT:=Color("#dcddcc")
var g:Geometry
var support:Support
var id:String
var region:Rect2
var dir:float
var front:float
var lower_x:float
var upper_x:float
var start_z:float
var end_z:float
var width:float
var levels:Array=[]
var runs:Array=[]
var exit_hints:Array=[]

func build(geo:Geometry,track:Support,runtime:Node3D,floor_roots:Array,core:Dictionary,walking_heights:Array) -> void:
	g=geo;support=track;id=str(core.id)
	region=Rect2(float(core.x),float(core.z),float(core.w),float(core.d))
	dir=-1.0 if id in ["S1","S2"] else 1.0
	front=region.end.y if dir<0 else region.position.y
	width=(region.size.x-0.30)/2.0
	lower_x=region.position.x+0.10+width/2.0
	upper_x=region.end.x-0.10-width/2.0
	start_z=front+dir*LEVEL_DEPTH
	end_z=front+dir*(region.size.y-TURN_DEPTH)
	var stair_root:=g.group(runtime,id)
	for fi in floor_roots.size():
		var floor_key:=StringName("F%d"%(fi+1))
		var level:=g.group(floor_roots[fi],id+"_FloorLanding")
		# Floor roots use structural elevations; the slab, landing and ramp meet at the finish.
		level.position.y=float(walking_heights[fi])-(floor_roots[fi] as Node3D).position.y
		levels.append(level)
		_landing(level,Vector3(region.get_center().x,0,front+dir*LEVEL_DEPTH/2.0),Vector3(region.size.x,.18,LEVEL_DEPTH),floor_key,&"",Geometry.floor_finish(fi+1))
		var rails:Array=[];var edge_body:=g.solid(level,"ShaftEdgeGuards")
		for xx:float in [region.position.x+0.035,region.end.x-0.035]:
			_flat_rail(edge_body,rails,Vector3(xx,0,start_z),Vector3(xx,0,front+dir*(region.size.y-.04)))
		_flat_rail(edge_body,rails,Vector3(region.position.x+.035,0,front+dir*(region.size.y-.04)),
			Vector3(region.end.x-.035,0,front+dir*(region.size.y-.04)))
		# The terminal wrong-way ends are guarded. At intermediate floors BOTH
		# lanes are open: one continues up, the other really descends.
		if fi==0 or fi==floor_roots.size()-1:
			var x:=upper_x if fi==0 else lower_x
			_flat_rail(edge_body,rails,Vector3(x-width/2.0,0,start_z),Vector3(x+width/2.0,0,start_z))
		g.batches(level,"FloorEdgeHandrails",rails,METAL)
		var badge:=g.one(level,"CoreMarker",Vector3(region.position.x+.115,1.12,front+dir*(LEVEL_DEPTH+.35)),Vector3(.10,.43,.58),METAL)
		badge.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		g.note(level,"StairFloorNumber","%s  •  %02d"%[id,fi+1],Vector3(region.position.x+.18,1.14,front+dir*(LEVEL_DEPTH+.35)),PI*.5,.005)
		if fi+1>=floor_roots.size():continue
		var surface_key:=StringName("%s_F%d"%[id,fi+1])
		var base:=float(walking_heights[fi]);var top:=float(walking_heights[fi+1]);var mid:=(base+top)*.5
		var parts:Dictionary={}
		for title:StringName in [LOWER,TURN,UPPER]:
			parts[title]=g.group(stair_root,"F%d_%s"%[fi+1,title])
		_flight(parts[LOWER],lower_x,start_z,base,end_z,mid,surface_key,LOWER)
		var turn_pos:=Vector3(region.get_center().x,mid,end_z+dir*TURN_DEPTH*.5)
		_landing(parts[TURN],turn_pos,Vector3(region.size.x-.10,.18,TURN_DEPTH),surface_key,TURN)
		var turn_body:=g.solid(parts[TURN],"TurnGuards");var turnrails:Array=[]
		_flat_rail(turn_body,turnrails,Vector3(region.position.x+.06,mid,end_z),Vector3(region.position.x+.06,mid,front+dir*(region.size.y-.07)))
		_flat_rail(turn_body,turnrails,Vector3(region.end.x-.06,mid,end_z),Vector3(region.end.x-.06,mid,front+dir*(region.size.y-.07)))
		_flat_rail(turn_body,turnrails,Vector3(region.position.x+.06,mid,front+dir*(region.size.y-.07)),Vector3(region.end.x-.06,mid,front+dir*(region.size.y-.07)))
		g.batches(parts[TURN],"TurnRails",turnrails,METAL)
		_flight(parts[UPPER],upper_x,end_z,mid,start_z,top,surface_key,UPPER)
		runs.append(parts)
		# This is presentation only. The actual upper landing lives inside
		# its storey root and may still be hidden when the player is at the turn.
		var exit_hint:=g.group(stair_root,"F%d_ExitPlatformHint"%(fi+2))
		var pp:=Vector3(region.get_center().x,top-.09,front+dir*LEVEL_DEPTH*.5)
		g.one(exit_hint,"DestinationLandingPreview",pp,Vector3(region.size.x,.18,LEVEL_DEPTH),Color(Geometry.floor_finish(fi+2),.32)).cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		exit_hint.visible=false
		exit_hints.append(exit_hint)

func _landing(parent:Node3D,at:Vector3,size:Vector3,key:StringName,part:StringName,finish:Color=STONE) -> void:
	var center:=at-Vector3.UP*size.y*.5
	var body:=g.solid(parent,"LevelSurface");support.tag_surface(body,key,part)
	g.box_shape(body,center,size)
	g.one(parent,"StoneLanding",center,size,finish)

func _flat_rail(body:StaticBody3D,visual:Array,a:Vector3,b:Vector3) -> void:
	var mid:=(a+b)*.5;var delta:=(b-a).abs()
	g.box_shape(body,mid+Vector3.UP*.54,Vector3(maxf(.072,delta.x),1.08,maxf(.072,delta.z)))
	for h:float in [.56,1.05]:
		visual.append(g.bar(a+Vector3.UP*h,b+Vector3.UP*h,.055 if h<1 else .082))
	var count:=maxi(1,ceili(a.distance_to(b)/.94))
	for j in range(count+1):
		var foot:=a.lerp(b,float(j)/count)
		visual.append(g.box_xf(foot+Vector3.UP*.51,Vector3(.048,1.02,.048)))

func _flight(parent:Node3D,x:float,z0:float,y0:float,z1:float,y1:float,key:StringName,part:StringName) -> void:
	var a:=Vector3(x,y0,z0);var b:=Vector3(x,y1,z1)
	var axis:=Basis(Vector3.RIGHT,-atan((y1-y0)/(z1-z0)))
	var center:=(a+b)*.5-axis.y*.085
	var ramp:=g.solid(parent,"ContinuousWalkingRamp");support.tag_surface(ramp,key,part)
	g.box_shape(ramp,center,Vector3(width,.17,a.distance_to(b)+.018),axis)
	var treads:Array=[];var nosings:Array=[];var rails:Array=[]
	var count:=ceili((y1-y0)/.17)
	for j in range(count):
		var p:=a.lerp(b,float(j)/count);var q:=a.lerp(b,float(j+1)/count)
		var step_height:=q.y-p.y
		treads.append(g.box_xf(Vector3(x,q.y-step_height*.5-.024,(p.z+q.z)*.5),
			Vector3(width,step_height+.048,absf(p.z-q.z)+.002)))
		nosings.append(g.box_xf(Vector3(x,q.y+.003,p.z+signf(z1-z0)*.026),Vector3(width-.08,.010,.046)))
	treads.append(g.box_xf(center,Vector3(width,.17,a.distance_to(b)),axis))
	g.batches(parent,"TerrazzoTreads",treads,STONE)
	g.batches(parent,"AntiSlipNosings",nosings,EDGE)
	var guards:=g.solid(parent,"FlightEdgeGuards")
	for side:float in [-1.,1.]:
		var offset:=Vector3.RIGHT*side*(width*.5-.025)
		g.ramp_guard(guards,a+offset,b+offset,.074,1.10)
		for h:float in [.54,1.06]: rails.append(g.bar(a+offset+Vector3.UP*h,b+offset+Vector3.UP*h,.075 if h>1. else .045))
		var posts:=ceili(absf(z1-z0)/.8)
		for i in range(posts+1):
			var foot:=a.lerp(b,float(i)/posts)+offset
			rails.append(g.box_xf(foot+Vector3.UP*.51,Vector3(.053,1.02,.053)))
	g.batches(parent,"FlightStringersAndRails",rails,METAL)

func display(active_floor:int,part:StringName,active_core:String,on_link:int,indoor:bool,one_storey:=false) -> void:
	for i in runs.size():
		var bits:Array=[0,0,0];var f:=i+1
		(exit_hints[i] as Node3D).visible=indoor and id==active_core and f==on_link and part==TURN
		if indoor:
			if f==active_floor-1 and not one_storey:bits=[2,2,2]
			if f==active_floor:bits=[1,0,0]
			if id==active_core and f==on_link:
				# During descent the occupied stair can lie below the departure
				# slab: keep this route readable without publishing that building floor.
				match part:
					LOWER:bits=[2,2,0]
					TURN:bits=[2,2,1]
					UPPER:bits=[2,2,2]
		var k:=0
		for section:StringName in [LOWER,TURN,UPPER]:
			var node:Node3D=runs[i][section]
			var mode:int=bits[k];k+=1
			if int(node.get_meta(&"current_section_mode",-1))==mode:continue
			node.set_meta(&"current_section_mode",mode);node.visible=mode!=0
			if mode==0:continue
			for child in node.get_children():
				if child is MeshInstance3D:
					child.material_override=g.material(child.get_meta(&"qijuan_vertical_tint"),mode==1)
					child.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if mode==1 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
