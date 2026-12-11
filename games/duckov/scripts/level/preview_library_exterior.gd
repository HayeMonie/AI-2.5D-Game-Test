extends Node3D
## Each playable elevation is partitioned into its actual coplanar wall runs.
## Roofs and the south canopy keep their own existing policy.
const FacadeView:=preload("res://games/duckov/scripts/level/campus_facade_view.gd")
const ARCADE:=Rect2(-60,36,120,6)
var exterior_faces:=FacadeView.new()
var _canopy:MeshInstance3D
var _last_feet:=Vector3.INF
var _last_eye:=Vector3.INF
var _roof_off:=false
var _ghost:=false
var _solid_sections:Array[Dictionary]=[]
var exterior_storey:=0

func _face_storey(key:String)->int:
	return int(key.get_slice("_",1).trim_prefix("F")) if key.begins_with("Court_") else int(key.get_slice("_",0).trim_prefix("F"))

func _ready()->void:
	for piece:MeshInstance3D in $Architecture.find_children("*","MeshInstance3D",true,false):
		if piece.name==&"SouthArcadeRoof":_canopy=piece
		if piece.has_meta(&"wall_face"):
			exterior_faces.add(piece.get_meta(&"wall_face"),piece,piece.get_meta(&"face_boxes"))
	for child:CollisionShape3D in $Solids.get_children():
		var box:=child.shape as BoxShape3D
		if box==null:continue
		var key:=""
		if child.has_meta(&"exterior_wall"):
			var label:=str(child.name)
			key=label.rsplit("_",true,1)[0] if label.begins_with("F") else ("F1_S_Arcade" if label.begins_with("SouthSolid") else "F1_"+label.split("_")[0])
		_solid_sections.append({"box":AABB(child.position-box.size*.5,box.size),"key":key})

func update_exterior_review(player:Node3D,camera:Camera3D,playing:bool)->void:
	if not playing or not is_instance_valid(player) or not is_instance_valid(camera):
		_reset_exterior();return
	var feet:=to_local(player.global_position)
	if absf(feet.x)>106. or absf(feet.z)>78.:
		_reset_exterior();return
	var head:=feet+Vector3.UP*.95
	var eye:=to_local(camera.project_ray_origin(camera.unproject_position(to_global(head)))) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else to_local(camera.global_position)
	if feet.distance_squared_to(_last_feet)<.0009 and eye.distance_squared_to(_last_eye)<.0036:return
	_last_feet=feet;_last_eye=eye
	_ghost=exterior_faces.sample(feet,eye)
	var p:=Vector2(feet.x,feet.z);var below:=ARCADE.has_point(p) and feet.y<6.
	var roof_hit:=AABB(Vector3(-60,6.03,36),Vector3(120,.57,6)).intersects_segment(head,eye)!=null
	var outside:=p-p.clamp(Vector2(-72,-42),Vector2(72,42))
	var behind:=outside.dot(Vector2(eye.x-head.x,eye.z-head.z))<-.01
	_set_canopy(below or (roof_hit and not behind))

func _reset_exterior()->void:
	_last_feet=Vector3.INF
	_ghost=exterior_faces.sample(Vector3.ZERO,Vector3.ZERO,false)
	_set_canopy(false)

func _set_canopy(hidden:bool)->void:
	if _roof_off!=hidden and is_instance_valid(_canopy):_canopy.visible=not hidden
	_roof_off=hidden

func _can_skip_shell_ray(from:Vector3,to:Vector3,inside:bool)->bool:
	# All these shapes share one RID. Only release that RID if *every* physical
	# shape on this sightline belongs to a cut face (never skip a pier/bench).
	for part:Dictionary in _solid_sections:
		if (part.box as AABB).intersects_segment(from,to)==null:continue
		if exterior_storey>0 and not str(part.key).is_empty() and _face_storey(part.key)!=exterior_storey:continue
		if exterior_storey>1 and part.key=="":continue
		if part.key=="" or (not inside and not exterior_faces.active.has(part.key)):return false
	return true
