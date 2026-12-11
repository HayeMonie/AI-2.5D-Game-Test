extends "res://games/duckov/scripts/level/lanjiang_prototype/teaching_door.gd"
## A single glazed outward-opening leaf. Local +Z is the platform and -Z is the corridor.
## Each leaf's hinge is on the outer jamb of the two adjacent openings.
var hinge_sign:=1.0
var rough_width:=1.32
const JAMB:=.04
const PANIC_PROJECTION:=.080
func assemble(key:String,rec:Dictionary)->void:
	hinge_sign=float(rec.hinge_sign)
	rough_width=float(rec.width);_clear_width=float(rec.clear_width);_clear_height=float(rec.clear_height)
	var top:=float(rec.upper_lite_top);var half:=rough_width*.5-JAMB
	var frame:=Node3D.new();frame.name="FixedCasing";add_child(frame)
	var solid:=StaticBody3D.new();solid.name="FixedReturnsAndUpperLite";solid.collision_layer=1;solid.collision_mask=0;frame.add_child(solid)
	for dir:float in [-1.,1.]:
		_fixed(frame,solid,"Jamb",Vector3(dir*(rough_width-JAMB)*.5,_clear_height*.5,0),Vector3(JAMB,_clear_height,.11),FRAME)
	var lite_h:=top-_clear_height-.07
	var reveal:=-.46  # Original recessed E47 facade datum; door threshold remains on the platform line.
	_fixed(frame,solid,"FixedGreyGreenUpperLite",Vector3(0,top-lite_h*.5,reveal-.055),Vector3(rough_width-.06,lite_h,.035),GLASS)
	for u:float in [-1.,1.]:
		_fixed(frame,solid,"UpperMullion",Vector3(u*(rough_width-.03)*.5,top-lite_h*.5,reveal),Vector3(.03,lite_h,.10),FRAME)
	_fixed(frame,solid,"UpperCap",Vector3(0,top+.03,reveal),Vector3(rough_width,.06,.13),FRAME)
	# The cropped facade fin stops above the inhabited door sweep; neither hand nor leaf hits it.
	_box(frame,"UpperFin",Vector3(0,(top+_clear_height+.08)*.5,-.145),Vector3(.055,lite_h,.25),FRAME)
	var sill_depth:=absf(reveal)+.12
	_fixed(frame,solid,"RecessedUpperSill",Vector3(0,_clear_height+.035,reveal*.5),Vector3(rough_width,.07,sill_depth),FRAME)
	var guide:=Label3D.new();guide.name="CorridorExitSign"
	guide.text="西翼出口  ·  推" if rec.side=="W" else "东翼出口  ·  推"
	guide.font_size=40;guide.pixel_size=.0038;guide.double_sided=false;guide.outline_size=0
	guide.modulate=Color("#f1eee0");guide.rotation.y=PI;guide.position=Vector3(0,2.64,reveal-.112)
	_box(frame,"IndoorSignBoard",Vector3(0,2.64,reveal-.086),Vector3(1.16,.26,.03),Color("#26463c"));frame.add_child(guide)
	var pivot:=_pivot("OuterHinge",hinge_sign*half)
	var other:=_pivot("ClosingJamb",-hinge_sign*half)
	var dir:=-hinge_sign;var length:=half*2.-.007
	_leaf(pivot,length,_clear_height-.032,dir,true,"exit")
	# Retain standard glass, stiles, actual PanelBody and the shared anti-crush mechanism.
	for handle:MeshInstance3D in pivot.find_children("Pull*","MeshInstance3D",false,false):handle.free()
	var at:=Vector3(dir*length*.50,1.01,-.069)
	var size:=Vector3(length*.75,.068,.022)
	_box(pivot,"InteriorPanicBar",at,size,HARDWARE)
	for u:float in [.18,.82]:
		_box(pivot,"BarMount",Vector3(dir*length*u,at.y,-.051),Vector3(.035,.050,.038),HARDWARE)
	_shape(pivot.get_node("PanelBody"),at,size)
	setup(key,pivot,other);set_physics_process(false)
func _shape(body:CollisionObject3D,at:Vector3,size:Vector3)->void:
	var collider:=CollisionShape3D.new();var shape:=BoxShape3D.new();shape.size=size;collider.shape=shape;collider.position=at;body.add_child(collider)
func _fixed(parent:Node3D,body:StaticBody3D,label:String,at:Vector3,size:Vector3,colour:Color)->void:
	_box(parent,label,at,size,colour);_shape(body,at,size)
func _within_operating_area(local:Vector3)->bool:
	return local.z<-.025 and absf(local.x)<rough_width*.5+.055 and super._within_operating_area(local)
func _panel_poses(fraction:float)->Array[Transform3D]:
	var pose:=_left.global_transform
	pose.basis=global_basis*Basis(Vector3.UP,hinge_sign*smoothstep(0.,1.,fraction)*PI*.5)
	return [pose,_right.global_transform]
func _set_fraction(value:float)->void:
	door_fraction=clampf(value,0.,1.);_left.rotation.y=hinge_sign*smoothstep(0.,1.,door_fraction)*PI*.5

