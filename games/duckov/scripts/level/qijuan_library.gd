extends "res://games/duckov/scripts/level/preview_library_exterior.gd"
## The gallery building owns a single physical library. Render cuts only change presentation.
const Plan := preload("res://games/duckov/data/visuals/uni01_library/layout.json")
const Walls := preload("res://games/duckov/scripts/level/qijuan_room_walls.gd")
const Furnish := preload("res://games/duckov/scripts/level/qijuan_furnishings.gd")
const Vertical := preload("res://games/duckov/scripts/level/qijuan_vertical.gd")
const Interact := preload("res://games/duckov/scripts/level/qijuan_interactions.gd")
const Directory := preload("res://games/duckov/scripts/level/qijuan_directory.gd")
const Sections:=preload("res://games/duckov/scripts/level/campus_storey_sections.gd")
var _section_decks:=Sections.new()
var traffic:=Vertical.new()
var partitions:=Walls.new()
var floor_roots:Array[Node3D]=[]
var interactions:=Interact.new()
var _room_fixtures:Array=[]
var _floor_meshes:Array=[]
var _floor_opacity:Array[float]=[]
var _shell_pieces:Array[MeshInstance3D]=[]
var _in_library:=false
var _layer_key:=""
var _inside_surface:Dictionary={}
var _room:Dictionary={}
var _label:=""
var _sample_pos:=Vector3.INF
var _partition_sight:=Vector3.ZERO
var _sample_ms:=-100
var _directory:=Directory.new()
var _outer_glimpse:=false

func _ready()->void:
	super._ready()
	var inner:=Node3D.new();inner.name="Interior";add_child(inner)
	interactions.name="Interactions";add_child(interactions)
	var floors:Array=Plan.data.floors
	for f:Dictionary in floors:
		var root:=Node3D.new();root.name="F%d"%int(f.number);root.position.y=float(f.base)
		inner.add_child(root)
		floor_roots.append(root)
		root.visible=false
		partitions.build_floor(root,f)
		var furniture:=Furnish.build_floor(root,f)
		_room_fixtures.append(furniture)
		interactions.install_floor(root,int(f.number),f)
		for record:Dictionary in f.fixtures:
			if not record.has("search_pool"):continue
			var fixture:=furniture.get_node("%s/%s"%[record.room,record.id]) as StaticBody3D
			var bounds:AABB=fixture.get_meta(&"fixture_bounds_local")
			interactions.bind_search(int(f.number),str(record.room),str(record.asset),fixture,Vector2(bounds.size.x,bounds.size.z))
	traffic.build(inner,floor_roots,Plan.data)
	_section_decks.install(self,floor_roots)
	interactions.bind_vertical(traffic)
	for root:Node3D in floor_roots:
		_floor_meshes.append(root.find_children("*","GeometryInstance3D",true,false))
		_floor_opacity.append(0.)
	for mesh in $Architecture.find_children("*","MeshInstance3D",true,false):_shell_pieces.append(mesh)
	_directory.name="LibraryDirectory";add_child(_directory);_directory.setup(floors)
	_court_solids()

func campus_baseline_complete()->bool:
	var expected:int=Plan.data.floors.size()
	return expected>0 and floor_roots.size()==expected and _room_fixtures.size()==expected and _floor_meshes.size()==expected and _floor_opacity.size()==expected and _directory.is_inside_tree()

func _court_solids()->void:
	var b:=StaticBody3D.new();b.name="CourtFurnitureSolids";b.collision_layer=1;b.collision_mask=0;add_child(b)
	for item in [[Vector3(-13.6,.165,11.6),Vector3(6.1,.33,6.)],[Vector3(-13.8,1.55,11.4),Vector3(.47,3.1,.47)],[Vector3(-9.55,.24,11.7),Vector3(.61,.48,4.7)]]:
		var s:=BoxShape3D.new();s.size=item[1];var c:=CollisionShape3D.new();c.shape=s;c.position=item[0];b.add_child(c)

func _contains_foot(local:Vector3,hysteresis:bool=false)->bool:
	if local.y<-.55 or local.y>32.45:return false
	var floors:Array=Plan.data.floors
	var floor_index:=0
	for i in range(floors.size()-1,0,-1):
		if local.y>=float(floors[i].base)-.35:floor_index=i;break
	var f:Dictionary=floors[floor_index]
	var margin:=.06 if hysteresis else 0.
	if absf(local.x)>float(f.width)*.5-.25+margin or absf(local.z)>float(f.depth)*.5-.25+margin:return false
	if floor_index==0 and absf(local.x)<60.10 and local.z>(36.12 if hysteresis else 35.68):return false
	return true

func is_player_on_library_floor(who:Node3D,number:int)->bool:
	if not is_instance_valid(who) or not _contains_foot(to_local(who.global_position),true):return false
	var s:=traffic.actor_state(who)
	return int(s.floor)==number and bool(s.can_interact)

func review_room_label(_player:Node3D)->String:
	return _label if _in_library else ""

func review_play_spawn()->Vector3:
	return traffic.lifts.review_spawn()

func _room_at(f:Dictionary,p:Vector2)->Dictionary:
	for r:Dictionary in f.rooms:
		if Rect2(r.x,r.z,r.w,r.d).grow(.048).has_point(p):return r
	return {}

func _display_shell(open_view:bool)->void:
	# South door leaves and fixtures are separate from the shell; the fixed entry arch
	# has actual holes in both the render mesh and the wall collision.
	_reset_exterior()
	for mesh:MeshInstance3D in _shell_pieces:
		mesh.visible=not open_view or mesh.name in [&"SouthArcadePiers",&"CourtGarden"]
		mesh.transparency=0.
	_ghost=false
	_roof_off=open_view

func _fade(floor_num:int,alpha_loss:float)->void:
	if is_equal_approx(_floor_opacity[floor_num-1],alpha_loss):return
	_floor_opacity[floor_num-1]=alpha_loss
	for m:GeometryInstance3D in _floor_meshes[floor_num-1]:
		m.transparency=alpha_loss

func _floors(active:int,ghost:int,lower_atrium:bool,glimpse:bool)->void:
	var key:="%d/%d/%s/%s"%[active,ghost,lower_atrium,glimpse]
	if key==_layer_key:return
	_layer_key=key
	for i in floor_roots.size():
		var n:=i+1
		var show_floor:=n==active or n==ghost or (lower_atrium and n==1) or (glimpse and n==1)
		floor_roots[i].visible=show_floor
		_fade(n,.68 if n==ghost else 0.)
		if show_floor:partitions.restore(n)
	var south:=interactions.get_node_or_null("SouthEntrances") as Node3D
	if south:south.visible=active<=1

func _open_entry()->bool:
	for i in range(1,4):
		var leaf:Variant=interactions.doors.get("UNI01_LIBRARY/F1/SOUTH_%d"%i)
		if leaf!=null and float(leaf.door_fraction)>.08:return true
	return false

func _line_in(who:Node3D, door:Dictionary, floor_num:int)->bool:
	var from:=who.global_position+Vector3.UP*1.18
	var off:Vector3={"S":Vector3.FORWARD,"N":Vector3.BACK,"E":Vector3.LEFT,"W":Vector3.RIGHT}[str(door.side)]
	var dest:=to_global(Vector3(float(door.x),float(Plan.data.floors[floor_num-1].base)+1.18,float(door.z))+off*.51)
	if from.distance_squared_to(dest)>27.*27.:return false
	var query:=PhysicsRayQueryParameters3D.create(from,dest,1)
	if who is CollisionObject3D:query.exclude=[(who as CollisionObject3D).get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func _props(n:int,active_room:String,p:Vector2,who:Node3D,mode:int)->void:
	# Once in a room its stationary objects stay there even when the player turns.
	# Neighbouring rooms may only disclose a view through their real, unobstructed door.
	var root:=_room_fixtures[n-1] as Node3D;var f:Dictionary=Plan.data.floors[n-1]
	for record:Dictionary in f.rooms:
		var visible_room:bool=record.id==active_room
		if mode==1:
			var near:=Rect2(record.x,record.z,record.w,record.d).grow(13.).has_point(p)
			visible_room=near
		elif mode==2:visible_room=record.id=="R07"
		elif mode==3:visible_room=record.id=="R08"
		elif not visible_room:
			var controls:Variant=interactions.doors.get("UNI01_LIBRARY/F%d/D_%s"%[n,record.id])
			if controls!=null and controls.door_fraction>.15:
				for door:Dictionary in f.doors:
					if door.id=="D_"+str(record.id):
						visible_room=_line_in(who,door,n);break
		var group:=root.get_node_or_null(NodePath(str(record.id))) as Node3D
		if group:group.visible=visible_room
	for s:Dictionary in f.shared:
		var group:=root.get_node_or_null(NodePath(str(s.id))) as Node3D
		if group:group.visible=mode<2 and Rect2(s.x,s.z,s.w,s.d).grow(25.).has_point(p)

func update_exterior_review(player:Node3D,camera:Camera3D,playing:bool)->void:
	if not is_instance_valid(player) or not is_instance_valid(camera):return
	var feet:=to_local(player.global_position)
	var inside:=playing and _contains_foot(feet,_in_library)
	var p:=Vector2(feet.x,feet.z)
	if _in_library!=inside:
		_display_shell(inside)
		_sample_pos=Vector3.INF
		_last_feet=Vector3.INF
	_in_library=inside
	_directory.set_available(playing and absf(feet.x)<92 and absf(feet.z)<65)
	if not inside:
		_label="";_room={};_inside_surface={}
		traffic.update_view({},false)
		super.update_exterior_review(player,camera,playing)
		var glimpse:=not _ghost and playing and absf(feet.x-9)<12 and feet.z>=35.6 and feet.z<46 and _open_entry()
		_floors(0,0,false,glimpse)
		if glimpse and not _outer_glimpse:_props(1,"R08",p,player,3)
		_outer_glimpse=glimpse
		if playing:_directory.locate(p,1)
		return
	_outer_glimpse=false
	var surface:=traffic.actor_state(player)
	if exterior_storey>0:
		surface=surface.duplicate();surface.floor=traffic.storey_during_play(player,surface)
	var n:=clampi(int(surface.floor),1,6);var f:Dictionary=Plan.data.floors[n-1]
	var hint:=int(surface.preview_floor)
	var lower:=n==2 and Rect2(-19.7,-38.4,39.4,36.).grow(8.).has_point(p)
	if exterior_storey>0:hint=0;lower=false
	var now:=Time.get_ticks_msec()
	var r:=_room_at(f,p)
	var id:=str(r.get("id",""))
	var in_car:=bool(surface.on_lift)
	var changed:=bool(_inside_surface.get("on_lift",false))!=in_car or int(_inside_surface.get("floor",-1))!=n or int(_inside_surface.get("preview_floor",-1))!=hint or id!=str(_room.get("id",""))
	if in_car:
		# Only the two real landings participate: the departure fades behind the
		# closing doors, the arrival appears as its doors open. No intermediate interiors.
		var lobby:=float(surface.lobby_alpha)
		_floors(n if lobby>.002 else 0,0,false,false)
		if lobby>.002:_fade(n,1.-lobby)
	else:
		_floors(n,hint,lower,false)
		if bool(_inside_surface.get("on_lift",false)):_fade(n,0.)
	traffic.update_view(surface,true)
	var hall_focus:=not in_car and not _directory.is_reading() and interactions.hall_panel_focused(player)
	traffic.lifts.review_camera(player,camera,surface,hall_focus)
	_inside_surface=surface
	_room=r
	_label="启卷图书馆 · F%d　%s"%[n,str(r.get("name","公共走廊"))]
	if bool(surface.on_stair):_label="启卷图书馆 · %s 楼梯　F%d ↔ F%d"%[str(surface.stair),surface.lower_floor,surface.upper_floor]
	elif in_car:
		_label="启卷图书馆 · %s　F%d"%[str(surface.lift),int(surface.indicator_floor)]
		if bool(surface.riding):_label+=" → F%d"%int(surface.destination)
	_directory.locate(p,n)
	if in_car and float(surface.lobby_alpha)<=.002:return
	var sight:Vector3=(global_basis.inverse()*camera.global_basis.z).normalized() if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else feet.direction_to(to_local(camera.global_position))
	if not changed and now-_sample_ms<140 and feet.distance_squared_to(_sample_pos)<.09 and sight.dot(_partition_sight)>.9999:return
	_partition_sight=sight
	_sample_ms=now;_sample_pos=feet
	var foot_local:=feet-Vector3.UP*float(f.base)
	var eye:=to_local(camera.global_position)-Vector3.UP*float(f.base)
	if camera.projection==Camera3D.PROJECTION_ORTHOGONAL:
		eye=foot_local+sight*maxf((eye-foot_local).dot(sight),0.)
	partitions.update_cut(n,r,foot_local,eye)
	_props(n,id,p,player,0)
	if hint>0:_props(hint,"",p,player,1)
	if lower:_props(1,"",p,player,2)

func campus_current_storey()->int:return int(_inside_surface.get("floor",0)) if _in_library else 0

func campus_set_play_storey(number:int,own:bool)->void:
	if exterior_storey!=number:_last_feet=Vector3.INF;_last_sight_ms=-1000
	exterior_storey=number
	for piece:MeshInstance3D in _shell_pieces:
		var key:=str(piece.get_meta(&"wall_face",""))
		piece.visible=(_face_storey(key)==number and not own) if not key.is_empty() else (number==1 and piece.name in [&"CourtGarden",&"SouthArcadePiers"])
	var show_entrance:=not own and _outer_glimpse and number==1
	var lobby:=float(_inside_surface.get("lobby_alpha",1.))
	for i in floor_roots.size():floor_roots[i].visible=(own and lobby>.002 and i+1==number) or (show_entrance and i==0)
	_section_decks.show_deck(number,not own and not show_entrance)
	var south:=interactions.get_node_or_null("SouthEntrances") as Node3D
	if south:south.visible=number==1
	$Forecourt.visible=number==1
	$CourtFurnitureSolids.visible=number==1
	traffic.set_play_storey(number,own)

var _sight_rids: Array[RID] = []
var _last_sight_from := Vector3.INF
var _last_sight_to := Vector3.INF
var _last_sight_key := ""
var _last_sight_ms := -1000

## Feed the fallback avatar silhouette only RIDs of actual optical cuts on its own ray.
## Furniture at the same location retains collision and can still legitimately occlude the actor.
func library_sight_exclusions(who:Node3D, camera:Camera3D) -> Array[RID]:
	if not is_instance_valid(who) or not is_instance_valid(camera):return []
	if not _in_library and not _ghost and exterior_storey==0:return []
	var chest:=who.global_position+Vector3.UP*.9
	var eye:=camera.global_position
	if camera.projection==Camera3D.PROJECTION_ORTHOGONAL:
		eye=camera.project_ray_origin(camera.unproject_position(chest))
	var stamp:=Time.get_ticks_msec()
	if _layer_key==_last_sight_key and eye.distance_squared_to(_last_sight_from)<.01 and chest.distance_squared_to(_last_sight_to)<.01 and stamp-_last_sight_ms<100:
		return _sight_rids
	_sight_rids.clear()
	_last_sight_from=eye;_last_sight_to=chest;_last_sight_key=_layer_key;_last_sight_ms=stamp
	var state:=get_world_3d().direct_space_state
	var q:=PhysicsRayQueryParameters3D.create(eye,chest,1)
	for _j in 32:
		q.exclude=_sight_rids
		var h:=state.intersect_ray(q)
		if h.is_empty():break
		var c:=h.get("collider") as CollisionObject3D
		if c==null or not is_ancestor_of(c):break
		var skipped:=not c.is_visible_in_tree()
		if not skipped and c==$Solids:
			var child:=c.shape_owner_get_owner(c.shape_find_owner(int(h.shape))) as Node3D
			skipped=child!=null and (child.has_meta(&"exterior_wall") or exterior_storey>1) and _can_skip_shell_ray(to_local(eye),to_local(chest),_in_library)
		if not skipped and _in_library:
			if traffic.lifts.is_optical_cut(c,h.position):
				_sight_rids.append(c.get_rid());continue
			var n:=clampi(int(_inside_surface.get("floor",1)),1,6)
			if c.name==&"FixedRoomWalls" and floor_roots[n-1].is_ancestor_of(c):
				skipped=partitions.hit_in_cut(n,to_local(h.position)-Vector3.UP*float(Plan.data.floors[n-1].base))
			elif int(_inside_surface.get("preview_floor",0))>0:
				var k:=int(_inside_surface.preview_floor)
				skipped=floor_roots[k-1].is_ancestor_of(c)
			var ancestor:=c.get_parent_node_3d()
			while not skipped and ancestor!=null and ancestor!=self:
				if int(ancestor.get_meta(&"current_section_mode",-1))==1:skipped=true
				ancestor=ancestor.get_parent_node_3d()
		if not skipped:break
		_sight_rids.append(c.get_rid())
	return _sight_rids

func directory_is_open()->bool:
	return _directory.is_reading()
