extends "res://games/duckov/scripts/level/qijuan_door.gd"
## N64 uses the ordinary replicated four-field door state. Its embedded drive animates actual handles and bolt.
var assembly:Node3D
var pivot:Node3D
var far_anchor:Node3D
var signed_angle:=90.
var last_touch:=""
var last_blocked_reason:=""
var operations:=0
var _checked_operator:Node3D
var last_reach:Dictionary={}
var last_drive:Dictionary={}

func mount_native(id:String,room:String,rec:Dictionary,template:PackedScene)->void:
	_clear_width=float(rec.opening_m);_clear_height=2.16;set_meta(&"qijuan_room",room)
	assembly=template.instantiate() as Node3D;assembly.name="NativeFrameAndLeaf"
	add_child(assembly)
	var h:Array=rec.hinge_xyz;var tangent:Array=rec.closed_tangent_xz
	var parent_floor:=get_parent_node_3d()
	assembly.global_transform=parent_floor.global_transform*Transform3D(Basis(Vector3.UP,-atan2(float(tangent[1]),float(tangent[0]))),Vector3(h[0],h[1],h[2]))
	var width:=float(rec.leaf_width_m);var trim:=float(rec.frame_side_m);var thickness:=float(rec.leaf_thick_m)
	var x:=_clear_width*.5-trim-.008
	signed_angle=float(rec.angle_deg);assembly.set("width",width);assembly.set("face",x+(_clear_width*.5-trim));assembly.set("full_angle",signed_angle)
	var fixed:=assembly.get_node("FixedFrame") as MeshInstance3D
	fixed.position=Vector3(x,-.012,0);fixed.scale=Vector3((_clear_width-2*trim)/1.19,2.16/2.18,.122/.16)
	pivot=assembly.get_node("Hinge");var leaf:=pivot.get_node("Leaf") as Node3D;leaf.scale=Vector3(width/1.24,2.079/2.10,thickness/.067)
	var body:=pivot.get_node("LeafBlock") as AnimatableBody3D;body.add_to_group(&"no_auto_step")
	var solid:=body.get_child(0) as CollisionShape3D;var rect:=BoxShape3D.new();rect.size=Vector3(width-.018,2.079,thickness*.72);solid.shape=rect;solid.position=Vector3(width*.5+.009,1.0395,0)
	far_anchor=Node3D.new();far_anchor.name="OppositeJamb";assembly.add_child(far_anchor);far_anchor.position.x=width
	# Only the real moving panel pushes avatars. Handle interaction areas are deliberately not physical pushers.
	setup(id,pivot,pivot);_right=far_anchor
	_pusher.add_box(0,pivot.global_transform.affine_inverse()*solid.global_transform,AABB(-rect.size*.5,rect.size));_pusher.add_body(body)
	var framebody:=StaticBody3D.new();framebody.name="FixedReturns";framebody.collision_layer=1;framebody.collision_mask=0;assembly.add_child(framebody)
	for side:float in [-1.,1.]:_jamb_shape(framebody,Vector3(x+side*(_clear_width-trim)*.5,1.068,0),Vector3(trim,2.16,.122))
	_jamb_shape(framebody,Vector3(x,2.118,0),Vector3(_clear_width-2*trim,.060,.122))
	_set_fraction(0.);set_physics_process(false)

func _jamb_shape(parent:StaticBody3D,at:Vector3,size:Vector3)->void:
	var c:=CollisionShape3D.new();var b:=BoxShape3D.new();b.size=size;c.shape=b;c.position=at;parent.add_child(c)

func _handle(who:Node3D,press:bool)->Dictionary:
	if not is_instance_valid(assembly) or not is_instance_valid(who) or absf(assembly.to_local(who.global_position).y)>.76:return {}
	var hand:=who.global_position+Vector3.UP*.99
	var ln:=pivot.get_node("Leaf") as Node3D;var side:=1 if ln.to_local(hand).z>=0. else -1
	var arm:=ln.get_node("Front" if side==1 else "Back") as Node3D
	var grip:=arm.get_node("Grip") as MeshInstance3D
	var grip_box:=grip.mesh.get_aabb()
	# A coarse distance/side check precedes actual solid-world and hardware surface queries.
	var pos:=arm.to_global(Vector3(-.063,0,0))
	last_reach={"side":side,"distance":hand.distance_to(pos),"hardware":str(arm.get_path()),"handle_xz":Vector2(pos.x,pos.z),"operator_xz":Vector2(hand.x,hand.z)}
	if pos.distance_squared_to(hand)>2.05*2.05:last_reach.reason="distance";return {}
	var ignore:=_pusher.panel_body_rids()
	if who is CollisionObject3D:ignore.append((who as CollisionObject3D).get_rid())
	var world_q:=PhysicsRayQueryParameters3D.create(hand,pos,1,ignore);world_q.hit_from_inside=true
	var obstruction:=get_world_3d().direct_space_state.intersect_ray(world_q)
	if not obstruction.is_empty():last_reach.reason="solid";last_reach.collider=str(obstruction.collider.get_path());return {}
	var normal:=ln.global_basis.z.normalized()*float(side)
	var signed_hit:Dictionary=assembly.call("operate_from",pos+normal*.22,pos-normal*.045,press)
	if not signed_hit.is_empty():last_reach.reason="signed_contact";return signed_hit
	for rx:float in [.36,.50,.62,.75]:
		var local:=grip_box.position+Vector3(grip_box.size.x*rx,grip_box.size.y*.5,grip_box.size.z*.5)
		var target:=grip.to_global(local)
		# Test the actual selected handle from its accessible side; its small contact ray must hit this door's own Area.
		var hit:Dictionary=assembly.call("operate_from",target+normal*.18,target-normal*.06,press)
		if not hit.is_empty():last_reach.reason="mesh_contact";return hit
	last_reach.reason="no_hardware_contact"
	return {}

func in_reach(who:Node3D)->bool:
	if who==_checked_operator and is_instance_valid(who):return true
	if not is_instance_valid(pivot) or pivot.global_position.distance_squared_to(who.global_position)>3.0*3.0:return false
	return not _handle(who,false).is_empty()

func request_use(who:Node3D)->void:
	if not _authority() or not is_equal_approx(door_fraction,float(door_open)):return
	var bolt:=assembly.get_node("Hinge/Bolt") as Node3D
	var was:=bool(assembly.get("state_latched"));var before:=bolt.position.x
	var hit:=_handle(who,true)
	if hit.is_empty():last_blocked_reason="out_of_reach_or_solid";return
	last_touch=str(hit.name);last_blocked_reason="";operations+=1
	last_drive={"side":last_touch,"latched_before":was,"latched_after_press":bool(assembly.get("state_latched")),"bolt_x_before":before,"bolt_x_after":bolt.position.x}
	# Preserve BuildingSwingDoor.request_use -> authority, door_open, network publish and snapshot key.
	_checked_operator=who;super.request_use(who);_checked_operator=null

func _panel_poses(fraction:float)->Array[Transform3D]:
	var b:=assembly.global_basis*Basis(Vector3.UP,deg_to_rad(signed_angle)*smoothstep(0.,1.,fraction))
	return [Transform3D(b,pivot.global_position),far_anchor.global_transform]

func _set_fraction(value:float)->void:
	door_fraction=clampf(value,0.,1.)
	if not is_instance_valid(assembly):return
	# Incoming four-field snapshots can begin a swing on a sleeping replica. The inherited
	# advance path animates replicas and reserves physical pushing for the simulating side.
	if not is_equal_approx(door_fraction,float(door_open)):set_physics_process(true)
	assembly.call("set_press",1.)
	assembly.call("set_swing",smoothstep(0.,1.,door_fraction))
	if is_zero_approx(door_fraction):assembly.call("set_press",0.)
	elif is_equal_approx(door_fraction,1.):
		assembly.call("set_press",0.);assembly.set("state_latched",false) # released lever; strike is across the opening
