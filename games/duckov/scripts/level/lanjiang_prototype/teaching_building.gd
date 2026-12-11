extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_building.gd"
## The A-only overlay is independent of the shared F1/F2 resource, including while A/B coexist.
const WingData:=preload("res://games/duckov/data/visuals/uni01_campus/prototypes/04A_wing_exits.json")
const WingDoor:=preload("res://games/duckov/scripts/level/lanjiang_prototype/teaching_wing_door.gd")
const WingShell:=preload("res://games/duckov/scripts/level/lanjiang_prototype/teaching_wing_shell.gd")
func _ready()->void:
	var shared:Dictionary=plan_resource.get_meta(&"plan")
	if str(shared.id)=="04" and str(get_meta(&"campus_instance_id",name))==str(WingData.data.instance):
		var local:=shared.duplicate(false)
		local.floors=(shared.floors as Array).duplicate()
		var first:Dictionary=shared.floors[0].duplicate(false)
		first.doors=(first.doors as Array).duplicate()
		first.doors.append_array(WingData.data.exits);local.floors[0]=first
		var res:=Resource.new();res.set_meta(&"plan",local);plan_resource=res
		var revised:=WingShell.new();revised.wing_openings=WingData.data.exits;shell=revised
	super._ready()
func _install_door(root:Node3D,d:Dictionary,i:int)->void:
	if str(d.get("door_type",""))!="wing_exit":super._install_door(root,d,i);return
	var leaf:=WingDoor.new();leaf.name=str(d.id)+"_Door";add_child(leaf);_entrances.append(leaf)
	leaf.position=Vector3(d.x,d.finish_rise,d.z);leaf.rotation.y=PI*.5 if d.side=="E" else -PI*.5
	var key:="%s/F%d/%s/Door"%[instance_key,i+1,d.id]
	leaf.assemble(key,d);doors[key]=leaf

