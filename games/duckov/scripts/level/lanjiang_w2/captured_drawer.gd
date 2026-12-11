extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_fixture.gd"
## Fixed Tripo carcass, original moving face and separately generated open insert.
## The existing search lease is authoritative. Its projection moves just the drawer.
var carriage:AnimatableBody3D
var panel:MeshInstance3D
var insert:MeshInstance3D
var _closed_reach:=0.
var _stroke:=0.
var _amount:=0.

func build(owner_body:StaticBody3D,face_mesh:ArrayMesh,insert_mesh:ArrayMesh,data:Dictionary)->void:
	carriage=AnimatableBody3D.new();carriage.name="Slide";carriage.sync_to_physics=false
	carriage.collision_layer=1;carriage.collision_mask=0;owner_body.add_child(carriage)
	panel=MeshInstance3D.new();panel.name="DrawerFront";panel.mesh=face_mesh;carriage.add_child(panel)
	insert=MeshInstance3D.new();insert.name="OpenTray";insert.mesh=insert_mesh;carriage.add_child(insert)
	for bounds:Array in data.moving_boxes:
		var c:=CollisionShape3D.new();var box:=BoxShape3D.new();box.size=Vector3(bounds[3],bounds[4],bounds[5]);c.shape=box
		c.position=Vector3(bounds[0],bounds[1],bounds[2]);carriage.add_child(c)
	_face_x=float(data.grasp[0]);_closed_reach=float(data.grasp[2]);_stroke=float(data.travel)
	set_process(false)
	set_physics_process(false)

func _animate(previous:int)->void:
	super._animate(previous)
	if is_instance_valid(carriage):set_physics_process(true)

func _physics_process(dt:float)->void:
	var endpoint:=_stroke if user_id!=0 else 0.
	_amount=move_toward(_amount,endpoint,dt*.60)
	carriage.position.z=_amount
	_depth=_closed_reach+_amount
	if is_equal_approx(_amount,endpoint):set_physics_process(false)

func building_focus_roots()->Array:
	return [panel] if is_instance_valid(panel) else []
