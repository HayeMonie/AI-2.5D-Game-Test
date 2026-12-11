extends Node3D
## Six independent lifts in the original core positions. A landing has physical
## doors even when its cab is elsewhere. The player boards the car and travels
## continuously with it: choosing a floor never teleports to an unrelated room.
const Geo:=preload("res://games/duckov/scripts/level/qijuan_stair_geometry.gd")
const Visuals:=preload("res://games/duckov/scripts/level/lift/building_lift_visuals.gd")
const Net:=preload("res://games/duckov/scripts/net/net_service.gd")
const NetDefs:=preload("res://games/duckov/scripts/net/net_defs.gd")
const FRAME:=Color("#596b68")
const PANELS:=Color("#a7b1a7")
const TRIM:=Color("#d1b471")
const BASE:=Color("#6d7e76")
const LIGHT:=Color("#dce9d0")
enum Motion {CLOSED,OPENING,OPEN,CLOSING,TRAVEL}
const OPEN_DWELL:=3.0

class Car:
	var key:String
	var service:bool
	var rect:Rect2
	var opening:float
	var body:AnimatableBody3D
	var labels:Array=[]
	var doors:Array=[]
	var panel:Vector3
	var mode:=0
	var dock:=1
	var target:=1
	var aperture:=0.
	var start_y:=0.
	var y:=0.
	var elapsed:=0.
	var duration:=1.
	var rider:CharacterBody3D
	var rider_offset:=Vector3.ZERO
	var sign_state:=""
	var dwell:=OPEN_DWELL
	var cab_leaves:Array=[]
	var cab_guard:CollisionShape3D
	var skin:Visuals
	# Accepted hall calls stay here through dispatch and opening, until their doors fully open.
	var hall_queue:Array[int]=[]
	var last_cut_floor:=0
	var render_meshes:Array=[]
	var presentation_alpha:=1.

var geo:Geo
var cars:Array=[]
var heights:Array=[]
## Building-owned authority check for service lifts. Existing public previews are unrestricted unless opted in.
var service_access_required:=false
var service_access_filter:Callable
var _dialog:CanvasLayer
var _chooser:CharacterBody3D
var _floor_input:LineEdit
var _interior:=false
var _view_floor:=0
var _optical_rids:Dictionary={}
var _shaft_wall_tops:Dictionary={}
var _observed:Car
var _highlight:Node3D

func build(g:Geo,floors:Array,cores:Array,bases:Array)->void:
	for job in build_jobs(g,floors,cores,bases):job.call()

func build_jobs(g:Geo,floors:Array,cores:Array,bases:Array)->Array[Callable]:
	var jobs:Array[Callable]=[]
	geo=g;heights=bases.duplicate();process_physics_priority=105
	for spec:Dictionary in cores:
		if str(spec.kind) not in ["lift","service"]:continue
		var c:=Car.new();c.key=str(spec.id);c.service=str(spec.kind)=="service"
		c.rect=Rect2(float(spec.x),float(spec.z),float(spec.w),float(spec.d))
		c.opening=1.83 if c.service else 1.46
		c.panel=Vector3(c.rect.get_center().x+c.opening*.5+.185,1.09,c.rect.position.y-.10)
		c.skin=Visuals.new(geo)
		for i in floors.size():
			var rise:float=float(bases[i+1])-float(bases[i]) if i+1<floors.size() else 4.8
			jobs.append(_landing.bind(c,floors[i],i+1,rise))
		jobs.append(_cabin.bind(c))
		jobs.append(c.skin.shaft.bind(self,c.key,c.rect,bases))
		jobs.append(_register_car.bind(c))
	return jobs

func _register_car(c:Car)->void:
	c.render_meshes=c.body.find_children("*","GeometryInstance3D",true,false)
	_door_pose(c);_signs(c)
	# A half-built landing must not enter dispatch or receive a passenger.
	cars.append(c)

func _landing(c:Car,floor:Node3D,n:int,rise:float)->void:
	var g:=geo.group(floor,c.key+"_Landing")
	var p:=c.rect.position;var e:=c.rect.end;var cx:=c.rect.get_center().x
	var ww:=c.rect.size.x;var dd:=c.rect.size.y
	var wall:=geo.solid(g,"ClosedShaftWalls");var pieces:Array=[]
	_shaft_wall_tops[wall.get_rid()]=float(heights[n-1])+2.74
	c.skin.landing_parts.append(pieces)
	for xx:float in [p.x+.035,e.x-.035]:
		geo.box_shape(wall,Vector3(xx,rise*.5,c.rect.get_center().y),Vector3(.07,rise,dd))
		c.skin.wall(g,pieces,"ShaftSide",Vector3(xx,1.32,c.rect.get_center().y),Vector3(.072,2.64,dd),BASE)
		c.skin.outward[pieces.back()]=Vector3.RIGHT*signf(xx-cx)
	geo.box_shape(wall,Vector3(cx,rise*.5,e.y-.035),Vector3(ww,rise,.07))
	c.skin.landing_skin(g,pieces,c.rect,c.service)
	var jamb:=(ww-c.opening)*.5
	for xx:float in [p.x+jamb*.5,e.x-jamb*.5]:
		geo.box_shape(wall,Vector3(xx,1.20,p.y+.05),Vector3(jamb,2.4,.10))
		c.skin.wall(g,pieces,"DoorJamb",Vector3(xx,1.2,p.y+.04),Vector3(jamb,2.4,.12),FRAME)
	var lintel:=geo.one(g,"Lintel",Vector3(cx,2.42,p.y+.035),Vector3(ww,.28,.15),FRAME)
	pieces.append(lintel)
	c.skin.mount(lintel,geo.one(g,"IndicatorBezel",Vector3(cx,2.44,p.y-.05),Vector3(.68,.19,.045),Visuals.DARK))
	var top:=.02 if n==1 else 0.
	geo.box_shape(wall,Vector3(cx,top-.075,p.y+.13),Vector3(ww,.15,.32))
	geo.one(g,"Threshold",Vector3(cx,top-.035,p.y+.13),Vector3(ww,.07,.32),TRIM)
	var gate:=geo.solid(g,"LandingDoorBlocker")
	var guard:=geo.box_shape(gate,Vector3(cx,1.14,p.y+.11),Vector3(c.opening,2.28,.085))
	var left:=c.skin.sliding_leaf(g,pieces,"LeftSlidingDoor",c.opening*.5,false,true)
	var right:=c.skin.sliding_leaf(g,pieces,"RightSlidingDoor",c.opening*.5,false,false)
	# A front label and two raised call buttons identify a landing without an always-on HUD.
	geo.one(g,"CallPlate",c.panel,Vector3(.15,.36,.044),FRAME)
	for yoff:float in [-.07,.07]:geo.one(g,"CallButton",c.panel+Vector3(0,yoff,-.033),Vector3(.074,.068,.029),TRIM)
	var indicator:=geo.note(g,"ArrivalIndicator",c.key+"  01",Vector3(cx,2.44,p.y-.081),PI,.003)
	c.skin.mount(lintel,indicator)
	var plate:=geo.note(g,"HallFloorInlay",c.key+"  /  F%02d"%n,Vector3(cx,top+.028,p.y-.56),0.,.0032)
	plate.rotation.x=-PI*.5;plate.outline_size=0;plate.modulate=Color("#42564e")
	c.labels.append(indicator)
	var entry:=c.skin.hall_highlight(g,cx,p.y+.085,c.opening,c.panel)
	entry.merge({"left":left,"right":right,"faces":[left.get_node("FoldedSteel"),right.get_node("FoldedSteel")],
		"guard":guard,"wall_rid":wall.get_rid(),"gate_rid":gate.get_rid()})
	c.doors.append(entry)
	_set_door(c,n,0.)

func _cabin(c:Car)->void:
	var cab:=AnimatableBody3D.new()
	cab.name=c.key+"_Cab"
	cab.sync_to_physics=false;cab.collision_layer=1;cab.collision_mask=0
	add_child(cab);c.body=cab;cab.position.y=c.y
	var r:=c.rect;var center:=r.get_center();var w:=r.size.x-.18;var d:=r.size.y-.25
	var floor_pos:=Vector3(center.x,-.055,center.y+.035)
	geo.box_shape(cab,floor_pos,Vector3(w,.14,d))
	geo.one(cab,"CabFloor",floor_pos,Vector3(w,.14,d),Color("#cbc8b5"))
	for dx:float in [-.5,.5]:
		var x:=center.x+w*dx
		geo.box_shape(cab,Vector3(x,1.13,center.y+.045),Vector3(.045,2.26,d))
	var rear:=r.end.y-.105
	geo.box_shape(cab,Vector3(center.x,1.13,rear),Vector3(w,2.26,.055))
	c.cab_guard=geo.box_shape(cab,Vector3(center.x,1.14,r.position.y+.195),Vector3(c.opening,2.26,.052))
	c.skin.cabin(c)
	var panel:=_inside_panel(c)
	geo.one(cab,"ConsoleStanchion",Vector3(panel.x+.027,.57,panel.z),Vector3(.047,1.12,.14),FRAME)
	var rows:=ceili(heights.size()*.5)
	var upper:=.093 if rows<=3 else (rows-1)*.046
	geo.one(cab,"FloorControlPlate",panel,Vector3(.055,maxf(.35,(rows-1)*.092+.112),.24),FRAME)
	for j in heights.size():geo.one(cab,"CabButton",panel+Vector3(-.04,upper-.092*floori(j/2.),-.055+.11*(j%2)),Vector3(.025,.045,.055),LIGHT)

func _inside_panel(c:Car)->Vector3:
	return Vector3(c.rect.end.x-.17,1.10,c.rect.position.y+.72)

func _set_door(c:Car,n:int,t:float)->void:
	var d:Dictionary=c.doors[n-1];var cx:=c.rect.get_center().x
	var spread:=c.opening*(.25+.5*t);var z:=c.rect.position.y+.085
	(d.left as Node3D).position=Vector3(cx-spread,1.14,z)
	(d.right as Node3D).position=Vector3(cx+spread,1.14,z)
	(d.seams[0] as Node3D).position=d.left.position
	(d.seams[1] as Node3D).position=d.right.position
	var coll:=d.guard as CollisionShape3D
	var disabled:=c.opening*t>1.04
	if coll.disabled!=disabled:coll.disabled=disabled

func _door_pose(c:Car)->void:
	_set_door(c,c.dock,c.aperture)
	var cx:=c.rect.get_center().x;var spread:=c.opening*(.25+.5*c.aperture)
	for i in c.cab_leaves.size():
		(c.cab_leaves[i] as Node3D).position=Vector3(cx+spread*(-1. if i==0 else 1.),1.14,c.rect.position.y+.196)
	var passable:=c.opening*c.aperture>1.04
	if c.cab_guard.disabled!=passable:c.cab_guard.disabled=passable

func _nearest_height(y:float)->int:
	var found:=1
	for i in heights.size():
		if absf(y-float(heights[i]))<absf(y-float(heights[found-1])):found=i+1
	return found

func _in_car(c:Car,at:Vector3)->bool:
	return absf(at.y-c.y)<.47 and at.x>c.rect.position.x+.14 and at.x<c.rect.end.x-.14 and at.z>c.rect.position.y+.27 and at.z<c.rect.end.y-.12

func occupant_state(actor:Node3D)->Dictionary:
	var at:=to_local(actor.global_position)
	for c:Car in cars:
		if c.rider==actor or _in_car(c,at):
			var f:=c.dock
			return {"floor":f,"lower_floor":f,"upper_floor":f,"on_lift":true,"riding":c.mode==Motion.TRAVEL,
				"lobby_alpha":smoothstep(0.,1.,c.aperture),"indicator_floor":_nearest_height(c.y),
				"lift":c.key,"destination":c.target,"can_interact":false}
	return {}

func _permits_service(actor:Node3D,c:Car,floor_num:int,action:StringName)->bool:
	return not c.service or not service_access_required or (service_access_filter.is_valid() and bool(service_access_filter.call(actor,c.key,floor_num,action)))

func _candidate(actor:Node3D)->Dictionary:
	if not is_instance_valid(actor) or not _interior:return {}
	var at:=to_local(actor.global_position);var eye:=at+Vector3.UP*1.03
	for c:Car in cars:
		if _in_car(c,at):
			if c.mode not in [Motion.OPEN,Motion.CLOSED] or not _permits_service(actor,c,c.dock,&"panel"):return {}
			var panel:=_inside_panel(c)+Vector3.UP*c.y
			if eye.distance_to(panel)<=1.63:return {"car":c,"floor":c.dock,"in":true,"local":panel}
			return {}
	var winner:Dictionary={};var dist:=1.55
	var f:=_nearest_height(at.y)
	if absf(at.y-float(heights[f-1]))>.32:return {}
	for c:Car in cars:
		if not _permits_service(actor,c,f,&"hall"):continue
		if at.z>c.rect.position.y+.12 or at.z<c.rect.position.y-1.66:continue
		var point:=c.panel+Vector3.UP*float(heights[f-1]);var d:=eye.distance_to(point)
		if d<dist:
			dist=d;winner={"car":c,"floor":f,"in":false,"local":point}
	return winner

func anchor(actor:Node3D)->Vector3:
	var c:=_candidate(actor)
	return to_global(c.local) if not c.is_empty() else Vector3.INF

func prompt(actor:Node3D)->String:
	return str(prompt_data(actor).get("label",""))

func prompt_data(actor:Node3D)->Dictionary:
	var d:=_candidate(actor)
	if d.is_empty():return {}
	var c:Car=d.car
	if d["in"]:return {"label":"%s · 选择目的楼层"%c.key}
	if d.floor==c.dock and c.mode==Motion.OPEN:return {"label":"%s · 请进入轿厢选层"%c.key}
	if int(d.floor) in c.hall_queue:return {"label":"正在呼叫电梯","status_only":true}
	return {"label":"%s · 呼叫%s"%[c.key,"服务梯" if c.service else "客梯"]}

func interact(actor:Node3D)->bool:
	if not Net.simulates(get_tree()) or not actor is CharacterBody3D:return false
	var d:=_candidate(actor)
	if d.is_empty():return false
	var c:Car=d.car
	if d["in"]:
		_open_dialog(actor,c);return true
	var n:=int(d.floor)
	if n==c.dock and c.mode!=Motion.TRAVEL:
		c.dwell=OPEN_DWELL
		if c.mode==Motion.OPEN:return true
		c.mode=Motion.OPENING
	if n not in c.hall_queue:c.hall_queue.append(n)
	return true

func select_destination(actor:Node3D,n:int)->bool:
	if not Net.simulates(get_tree()) or n<1 or n>heights.size() or not actor is CharacterBody3D:return false
	var at:=to_local(actor.global_position)
	for c:Car in cars:
		if c.mode not in [Motion.OPEN,Motion.CLOSED] or not _in_car(c,at):continue
		if at.z<c.rect.position.y+.62 or _threshold_busy(c):return false
		# An occupant can always release the door at the current stop.
		if n!=c.dock and not _permits_service(actor,c,n,&"ride"):return false
		if n==c.dock:c.mode=Motion.OPENING;c.dwell=OPEN_DWELL;_close_dialog();return true
		c.rider=actor;c.rider_offset=Vector3(at.x,.024,at.z);c.target=n
		c.mode=Motion.CLOSING;_close_dialog();return true
	return false

func _threshold_busy(c:Car)->bool:
	for p in get_tree().get_nodes_in_group(NetDefs.GROUP_AVATAR):
		if p is CharacterBody3D:
			var pos:=to_local(p.global_position)
			if absf(pos.y-c.y)<.43 and absf(pos.z-c.rect.position.y-.08)<.50 and absf(pos.x-c.rect.get_center().x)<c.opening*.5+.42:return true
	return false

func _occupied(c:Car)->bool:
	for p in get_tree().get_nodes_in_group(NetDefs.GROUP_AVATAR):
		if p is CharacterBody3D and _in_car(c,to_local(p.global_position)):return true
	return false

func _begin_travel(c:Car)->void:
	c.start_y=c.y;c.elapsed=0.;c.duration=.62+absf(float(heights[c.target-1])-c.start_y)/4.5;c.mode=Motion.TRAVEL

func _physics_process(dt:float)->void:
	if not Net.simulates(get_tree()):return
	for c:Car in cars:
		if is_instance_valid(c.rider):
			var expected:=to_global(c.rider_offset+Vector3.UP*c.y)
			if c.rider.global_position.distance_to(expected)>2.3:c.rider=null
		match c.mode:
			Motion.CLOSED:
				if not c.hall_queue.is_empty() and not _occupied(c):
					c.target=c.hall_queue.front()
					if c.target==c.dock:c.mode=Motion.OPENING
					else:_begin_travel(c)
			Motion.OPENING:
				c.aperture=move_toward(c.aperture,1.,dt*1.65);_door_pose(c)
				if c.aperture>=1.:
					c.mode=Motion.OPEN;c.dwell=OPEN_DWELL;c.hall_queue.erase(c.dock)
			Motion.OPEN:
				if _threshold_busy(c) or (is_instance_valid(_dialog) and is_instance_valid(_chooser) and _in_car(c,to_local(_chooser.global_position))):
					c.dwell=OPEN_DWELL
				else:
					c.dwell-=dt
					if c.dwell<=0.:c.mode=Motion.CLOSING
			Motion.CLOSING:
				if _threshold_busy(c):
					c.mode=Motion.OPENING
				else:
					c.aperture=move_toward(c.aperture,0.,dt*1.65);_door_pose(c)
					if c.aperture<=0.:
						if c.target!=c.dock:
							if is_instance_valid(c.rider) and not _in_car(c,to_local(c.rider.global_position)):c.rider=null
							_begin_travel(c)
						else:c.mode=Motion.CLOSED
			Motion.TRAVEL:
				c.elapsed=minf(c.duration,c.elapsed+dt)
				var u:=c.elapsed/c.duration
				c.y=lerpf(c.start_y,float(heights[c.target-1]),u*u*(3.-2.*u))
				c.body.position.y=c.y
				if is_instance_valid(c.rider):
					c.rider.global_position=to_global(c.rider_offset+Vector3.UP*c.y)
					c.rider.velocity=Vector3.ZERO
				if u>=1.:
					c.dock=c.target;c.mode=Motion.OPENING
					c.rider=null
		if c.mode==Motion.TRAVEL or c.mode==Motion.OPENING:_show_car(c)
		_signs(c)
	if is_instance_valid(_dialog) and (not is_instance_valid(_chooser) or _candidate(_chooser).is_empty()):_close_dialog()

func _signs(c:Car)->void:
	var mark:=(" ↑" if c.target>c.dock else " ↓") if c.mode==Motion.TRAVEL else ""
	var display:="%s  %02d%s"%[c.key,_nearest_height(c.y),mark]
	if display==c.sign_state:return
	c.sign_state=display
	for label:Label3D in c.labels:label.text=display

func _show_car(c:Car)->void:
	c.body.visible=_interior and (c==_observed or (c.mode!=Motion.TRAVEL and c.dock==_view_floor) or is_instance_valid(c.rider))

func review_spawn()->Vector3:
	var c:Car=cars[0]
	return to_global(Vector3(c.panel.x-.62,float(heights[0])+.07,c.rect.position.y-1.12))

func _set_highlight(target:Node3D)->void:
	if _highlight==target:return
	if is_instance_valid(_highlight):_highlight.visible=false
	_highlight=target
	if is_instance_valid(_highlight):_highlight.visible=true

func review_camera(actor:Node3D,camera:Camera3D,surface:Dictionary,hall_focus:=false)->void:
	var local:=to_local(actor.global_position);var ray:=camera.global_basis.z.normalized()
	var key:=str(surface.get("lift",""))
	var lobby:=float(surface.get("lobby_alpha",1.))
	var door_sight:Array[Vector3]=[]
	var focus_faces:Array=[]
	var next:Node3D=null
	if hall_focus and key.is_empty() and not is_instance_valid(_dialog):
		var focus:=_candidate(actor)
		if not focus.is_empty() and not focus["in"] and focus.floor==_view_floor:
			var car:Car=focus.car
			next=car.doors[_view_floor-1].highlight
			focus_faces=car.doors[_view_floor-1].faces
			for x:float in [-.5,0.,.5]:
				for y:float in [.25,1.18,2.23]:
					door_sight.append(to_global(Vector3(car.rect.get_center().x+x*car.opening,float(heights[_view_floor-1])+y,car.rect.position.y+.085)))
	_set_highlight(next)
	_optical_rids.clear();_observed=null
	for c:Car in cars:
		var onboard:=_interior and key==c.key
		if onboard:_observed=c
		c.skin.track_view(onboard and lobby<.999,c.body.global_position.y,1.-lobby)
		var alpha:=1. if onboard else lobby
		if not is_equal_approx(alpha,c.presentation_alpha):
			c.presentation_alpha=alpha
			for m:GeometryInstance3D in c.render_meshes:m.transparency=1.-alpha
		var close_by:=_interior and c.rect.grow(11.).has_point(Vector2(local.x,local.z))
		var layer:=_view_floor if close_by else 0
		if layer!=c.last_cut_floor or not close_by:c.skin.restore()
		c.last_cut_floor=layer
		_show_car(c)
		if not close_by:continue
		var approach:=layer>0 and absf(local.x-c.rect.get_center().x)<c.opening*.5+.27 and local.z<c.rect.position.y+.28 and local.z>c.rect.position.y-1.65
		if c.body.visible and c.skin.cut(c.skin.cab_parts,actor.global_position,ray,onboard or approach,key.is_empty(),door_sight):
			_optical_rids[c.body.get_rid()]=true
		if layer<1 or layer>heights.size():continue
		var parts:Array=c.skin.landing_parts[layer-1]
		if c.skin.cut(parts,actor.global_position,ray,onboard or approach,key.is_empty(),door_sight,focus_faces):
			var landing:Dictionary=c.doors[layer-1]
			_optical_rids[landing.wall_rid]=true;_optical_rids[landing.gate_rid]=true

func is_optical_cut(body:CollisionObject3D,hit_at:Vector3)->bool:
	var rid:=body.get_rid()
	# The continuous safety collider extends to the next slab; above the visible
	# landing enclosure there is no opaque surface to replace the player with a silhouette.
	return _optical_rids.has(rid) or (_shaft_wall_tops.has(rid) and to_local(hit_at).y>float(_shaft_wall_tops[rid]))

func show_interior(v:bool,floor_number:int)->void:
	_interior=v;_view_floor=floor_number
	if not v:
		_set_highlight(null)
		_optical_rids.clear();_observed=null
		for c:Car in cars:
			c.skin.restore();c.last_cut_floor=0;c.skin.track_view(false,0.)
	for c:Car in cars:_show_car(c)
	if not v:_close_dialog()

func _open_dialog(actor:CharacterBody3D,c:Car)->void:
	_close_dialog();_chooser=actor
	_dialog=CanvasLayer.new();_dialog.layer=94;_dialog.name="LiftConsole"
	add_child(_dialog)
	var panel:=PanelContainer.new();_dialog.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.offset_left=-146;panel.offset_right=146;panel.offset_top=-90;panel.offset_bottom=90
	var margin:=MarginContainer.new();panel.add_child(margin)
	for side in ["left","right","top","bottom"]:margin.add_theme_constant_override("margin_"+side,12)
	var col:=VBoxContainer.new();margin.add_child(col)
	var title:=Label.new();title.text="%s  %s   ·   %02d层"%["服务梯" if c.service else "客梯",c.key,c.dock];col.add_child(title)
	if heights.size()>6:
		_floor_input=LineEdit.new()
		_floor_input.placeholder_text="输入楼层 1–%d，按回车确认"%heights.size()
		_floor_input.max_length=str(heights.size()).length()
		_floor_input.text_submitted.connect(_submit_floor_number)
		col.add_child(_floor_input);_floor_input.grab_focus()
	var grid:=GridContainer.new();grid.columns=3;col.add_child(grid)
	for n in range(1,heights.size()+1):
		var b:=Button.new();b.text=("%02d · 开门" if n==c.dock else "%02d 层")%n;b.custom_minimum_size=Vector2(78,36)
		grid.add_child(b);b.pressed.connect(select_destination.bind(actor,n))
	var close:=Button.new();close.text="取消  Esc";col.add_child(close);close.pressed.connect(_close_dialog)

func _unhandled_key_input(event:InputEvent)->void:
	if not is_instance_valid(_dialog) or not event is InputEventKey or not event.pressed or event.echo:return
	if event.keycode==KEY_ESCAPE:
		_close_dialog();get_viewport().set_input_as_handled()
	elif not is_instance_valid(_floor_input) and event.keycode>=KEY_1 and event.keycode<=KEY_6:
		select_destination(_chooser,event.keycode-KEY_1+1);get_viewport().set_input_as_handled()

func _submit_floor_number(value:String)->void:
	if not is_instance_valid(_floor_input):return
	if not value.is_valid_int() or value.to_int()<1 or value.to_int()>heights.size():
		_floor_input.clear()
		_floor_input.placeholder_text="请选择 1–%d 层"%heights.size()
	elif not select_destination(_chooser,value.to_int()):
		_floor_input.clear()
		_floor_input.placeholder_text="当前不能前往该楼层"

func _close_dialog()->void:
	if is_instance_valid(_dialog):_dialog.hide();_dialog.queue_free()
	_dialog=null;_chooser=null;_floor_input=null
