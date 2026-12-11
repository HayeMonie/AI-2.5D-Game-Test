extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_building.gd"
const W2Walls:=preload("res://games/duckov/scripts/level/lanjiang_w2/walls.gd")
const W2Shell:=preload("res://games/duckov/scripts/level/lanjiang_w2/shell.gd")
const W2Sliding:=preload("res://games/duckov/scripts/level/lanjiang_w2/pocket_door.gd")
const Mounts:=preload("res://games/duckov/scripts/level/lanjiang_w2/release_mounts.gd")
const Drawer:=preload("res://games/duckov/scripts/level/lanjiang_w2/captured_drawer.gd")
@export var engineering_sections:PackedScene
@export var northlight_placeholder:Mesh
@export var approved_parts:Resource
@export var drawer_rigs:Resource

func _ready()->void:
	walls=W2Walls.new()
	var visual:=W2Shell.new();visual.wall_sections=engineering_sections;visual.northlight_study=northlight_placeholder;shell=visual
	if approved_parts!=null and approved_parts.get_meta(&"parts",{}).has("UNI07_N01"):
		visual.northlight_release=approved_parts
	var stream_mode:=bool(get_meta(&"campus_stream_build",false))
	set_meta(&"campus_stream_build",true)
	super._ready()
	if approved_parts!=null:
		var mounts:=Mounts.new();mounts.name="ReleasedParts";add_child(mounts)
		var completion:Callable=_build_queue.pop_back()
		_build_queue.append_array(mounts.jobs(self,approved_parts,shell,floors[0]))
		_build_queue.append(completion)
	set_meta(&"campus_stream_build",stream_mode)
	if not stream_mode:
		while not campus_build_slice(0):pass

func _install_door(root:Node3D,d:Dictionary,i:int)->void:
	var node:=W2Sliding.new();node.name=str(d.id)+"_Door"
	if d.kind=="entrance":add_child(node);_entrances.append(node)
	else:root.add_child(node)
	node.position=Vector3(d.x,0,d.z);node.rotation.y=deg_to_rad(float({"N":180,"S":0,"W":-90,"E":90}[d.side]))
	var key:="%s/F%d/%s/Door"%[instance_key,i+1,d.id]
	node.build(key,float(d.width),float(d.height),"utility" if "卫" in d.name or "洁" in d.name else "room",d.kind=="entrance",d.room)
	doors[key]=node

func _install_search(root:Node3D,furniture:Node3D,f:Dictionary,prop:Dictionary,i:int)->void:
	if not prop.has("drawer_slot"):
		super._install_search(root,furniture,f,prop,i);return
	if drawer_rigs==null or not drawer_rigs.get_meta(&"rigs",{}).has(str(prop.asset)):
		push_error("Missing registered campus drawer parts: "+str(prop.asset));return
	var rig:Dictionary=drawer_rigs.get_meta(&"rigs")[str(prop.asset)]
	var resources:Dictionary=drawer_rigs.get_meta(&"meshes")
	var owner_body:=furniture.get_node("%s/%s"%[prop.room,prop.id]) as StaticBody3D
	var target:=Drawer.new();target.name="Search";owner_body.add_child(target)
	target.build(owner_body,resources[rig.face_mesh],resources[rig.insert_mesh],rig)
	var key:="%s/F%d/%s/%s"%[instance_key,i+1,prop.room,prop.drawer_slot]
	var use:Array=prop.use
	var area:=Rect2(float(use[0])-float(plan.size[0])*.5,float(use[1])-float(plan.size[1])*.5,float(use[2])-float(use[0]),float(use[3])-float(use[1]))
	target.setup(key,"room_drawer",prop.name,1.35,_stock(key,prop.search_pool),root,Rect2(),{"rects":[area],"floor_y":0.,"floor_gate":_allow_search.bind(i+1),"sides":[1],"half_width":float(rig.grip_half_width),"depth":float(rig.grasp[2]),"hand_y":float(rig.grasp[1]),"hint_y":float(rig.grasp[1])+.05,"empty_once":true})
	fixtures[key]=target

func _props(n:int,current:String,who:Node3D,where:Vector2,_up:bool)->void:
	var eye:=who.global_position+Vector3.UP*1.17
	for room:Dictionary in plan.floors[n-1].rooms:
		var show_room:bool=room.id==current
		if not show_room and Rect2(room.x,room.z,room.w,room.d).grow(26.).has_point(where):
			for p:Dictionary in plan.floors[n-1].portals:
				if p.room!=room.id:continue
				if not p.open:
					var leaf:Node=doors.get("%s/F%d/%s/Door"%[instance_key,n,p.control])
					if leaf==null or float(leaf.get("door_fraction"))<.26:continue
				var inward:Vector3={"N":Vector3.BACK,"S":Vector3.FORWARD,"W":Vector3.RIGHT,"E":Vector3.LEFT}[p.side]
				var target:=to_global(Vector3(p.x,1.17,p.z)+inward*.47)
				if eye.distance_squared_to(target)>26.*26.:continue
				var ray:=PhysicsRayQueryParameters3D.create(eye,target,1)
				if who is CollisionObject3D:ray.exclude=[who.get_rid()]
				if get_world_3d().direct_space_state.intersect_ray(ray).is_empty():show_room=true;break
		var r:=_fixture_roots[n-1].get_node_or_null(NodePath(str(room.id))) as Node3D
		if r!=null:r.visible=show_room
