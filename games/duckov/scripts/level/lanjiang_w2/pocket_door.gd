extends "res://games/duckov/scripts/level/qijuan_door.gd"
## A D0 side-sliding opening. Standard E target, line of sight, push solver, networking and snapshot;
## only the two actual panel poses differ from the inherited swing door. Frame lives outside the clear width.
var _opening:=1.25
func building_focus_roots()->Array:
	# The open panels disappear into their wall pockets. The exposed transom
	# stays at the actual opening when E can be used to close the door again.
	if is_equal_approx(door_fraction,1.):
		return [get_node("Frame/TopTrack")]
	return super.building_focus_roots()

func build(id:String,aperture:float,height:float,kind:String,outside:bool,room:String)->void:
	_opening=aperture;_clear_width=aperture;_clear_height=height
	set_meta(&"qijuan_room",room);set_meta(&"door_action","physical_pocket_slide")
	var fixed:=Node3D.new();fixed.name="Frame";add_child(fixed)
	for s:float in [-1.,1.]:
		_box(fixed,"PocketJamb",Vector3(s*(aperture*.5+.027),height*.5,0),Vector3(.054,height,.15),FRAME)
	_box(fixed,"TopTrack",Vector3(0,height+.025,0),Vector3(aperture+.108,.050,.15),FRAME)
	var l:=_pivot("LeftRunner",-aperture*.25);var r:=_pivot("RightRunner",aperture*.25)
	for pivot:Node3D in [l,r]:
		var sign_x:float=1. if pivot==l else -1.
		var w:=aperture*.5-.004;var h:=height-.035
		_box(pivot,"DoorFace",Vector3(0,.014+h*.5,0),Vector3(w,h,.052),PAINT if kind=="utility" else OAK)
		_box(pivot,"KickPlate",Vector3(0,.135,.028),Vector3(w-.03,.195,.006),HARDWARE)
		for face:float in [-1.,1.]:
			_box(pivot,"FlushPull",Vector3(sign_x*(w*.5-.09),1.07,face*.030),Vector3(.045,.162,.008),FRAME)
		var moving:=AnimatableBody3D.new();moving.name="PanelBody";moving.sync_to_physics=false;moving.collision_layer=1;moving.collision_mask=0;pivot.add_child(moving)
		var cs:=CollisionShape3D.new();var box:=BoxShape3D.new();box.size=Vector3(w,h,.056);cs.shape=box;cs.position.y=.014+h*.5;moving.add_child(cs)
	setup(id,l,r);set_physics_process(false)
func _panel_poses(fraction:float)->Array[Transform3D]:
	var spread:=_opening*(.25+.5*smoothstep(0.,1.,fraction))
	return [global_transform*Transform3D(Basis.IDENTITY,Vector3.LEFT*spread),global_transform*Transform3D(Basis.IDENTITY,Vector3.RIGHT*spread)]
func _set_fraction(value:float)->void:
	door_fraction=clampf(value,0.,1.)
	var spread:=_opening*(.25+.5*smoothstep(0.,1.,door_fraction))
	_left.position.x=-spread;_right.position.x=spread
