extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_building.gd"
const ResidenceSkin:=preload("res://games/duckov/scripts/level/lanjiang_prototype/residence_skin.gd")
const ResidencePartitions:=preload("res://games/duckov/scripts/level/lanjiang_prototype/residence_partitions.gd")
const ResidenceDoor:=preload("res://games/duckov/scripts/level/lanjiang_prototype/residence_door.gd")
@export var residence_kit:Resource
var residence_skin:ResidenceSkin
@export var table_kit:Resource

func _apply_table_kit()->void:
	var manifest:Dictionary=(table_kit.get_meta(&"bindings") as JSON).data
	var instance:=str(get_meta(&"campus_instance_id",name))
	if instance!=str(manifest.instance):return
	# Keep the prototype's R3 Resource immutable even when two instances coexist.
	var copy:=Resource.new()
	var data:Dictionary=plan_resource.get_meta(&"plan").duplicate(true)
	var f:Dictionary=data.floors[int(manifest.floor)-1]
	var pending:Array=[]
	var matches:=0
	for slot:Dictionary in f.planned_fixtures:
		var key:=str(slot.room)+"/"+str(slot.id)
		if not manifest.placements.has(key):
			pending.append(slot);continue
		var mount:Dictionary=manifest.placements[key]
		slot.asset=mount.asset;slot.y=mount.y;slot.status="F32 单件已放行 · 10-A 原位实装"
		slot.erase("requires");f.fixtures.append(slot);matches+=1
	if matches!=manifest.placements.size():
		set_meta(&"campus_build_error","10-A F32 mount does not match the base floor plan")
		return
	f.planned_fixtures=pending
	copy.set_meta(&"plan",data);plan_resource=copy;fixture_catalog=table_kit


func _ready()->void:
	var key:=str(get_meta(&"campus_instance_id",name))
	if table_kit!=null:
		_apply_table_kit()
		if has_meta(&"campus_build_error"):return
	if key=="UNI01-10-A" and residence_kit!=null:
		var split:=ResidencePartitions.new();split.glass=residence_kit.get_meta(&"windows",[]);walls=split
		residence_skin=ResidenceSkin.new();residence_skin.name="Residence10A";add_child(residence_skin);_production_skin=residence_skin
		_build_queue.append_array(residence_skin.configure(residence_kit))
	super._ready()

func _finish_building()->void:
	super._finish_building()
	if residence_skin==null:return
	# Keep the authoritative walking support and locked cores. Only suppress the duplicate generic floor drawing.
	for floor_node:Node3D in floors:
		var deck:=floor_node.get_node_or_null("WalkableFloor")
		if deck:
			for n:Node in deck.find_children("FloorFinish*","GeometryInstance3D",true,false):(n as GeometryInstance3D).visible=false
	set_meta(&"residence_native_placements",residence_skin.placed.duplicate())
	set_meta(&"residence_engineering_placements",residence_skin.legacy_count)

func _install_door(floor_node:Node3D,d:Dictionary,i:int)->void:
	if residence_skin==null or not residence_kit.has_meta(&"door_mounts") or d.kind=="entrance":
		super._install_door(floor_node,d,i);return
	var mounts:Dictionary=residence_kit.get_meta(&"door_mounts");var rec:Dictionary=mounts.get(d.id,{})
	if rec.is_empty():super._install_door(floor_node,d,i);return
	var templates:Dictionary=residence_kit.get_meta(&"door_templates");var which:="D1" if float(rec.angle_deg)>0. else "D2"
	var door:=ResidenceDoor.new();door.name=str(d.id)+"_Door";floor_node.add_child(door)
	door.position=Vector3(d.x,0,d.z);door.rotation.y=deg_to_rad(float({"N":180,"S":0,"E":90,"W":-90}[d.side])+(180. if d.get("swing","in")=="out" else 0.))
	var key:="%s/F%d/%s/Door"%[instance_key,i+1,d.id]
	door.mount_native(key,str(d.id),rec,templates[which]);doors[key]=door

func campus_view(actor:Node3D,camera:Camera3D)->void:
	if residence_skin!=null and is_instance_valid(camera):
		residence_skin.camera_span=camera.size if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else 11.98
		residence_skin.camera_ray=(global_basis.inverse()*camera.global_basis.z).normalized() if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else Vector3.ZERO
	super.campus_view(actor,camera)

func campus_sight_exclusions(who:Node3D,camera:Camera3D)->Array[RID]:
	var result:Array[RID]=super.campus_sight_exclusions(who,camera).duplicate()
	if residence_skin!=null:
		for rid:RID in residence_skin.camera_only_rids():
			if not result.has(rid):result.append(rid)
	return result
