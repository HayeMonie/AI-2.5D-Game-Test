extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_partitions.gd"
## The shared wall policy handles every teaching wall. Only the approved wing
## exits need a different cut in the authored wall and its physical lintel.
var _custom_exit_slots:=false

func _seg(room:String,side:String,at:float,a:float,b:float,is_door:bool,kind:String,paint:Color,hit:bool)->void:
	if _custom_exit_slots and is_door:return
	super._seg(room,side,at,a,b,is_door,kind,paint,hit)

func _wall(room:String,side:String,line:float,a:float,b:float,cuts:Array,kind:String,col:Color,hit:bool)->void:
	var openings:=cuts
	if room.is_empty() and _number==1 and side in ["W","E"]:
		for record:Dictionary in _floor_doors.get("",[]):
			if record.get("door_type","")=="wing_exit" and record.side==side:
				if not _custom_exit_slots:openings=cuts.duplicate()
				_custom_exit_slots=true;openings.append(record.opening_z)
		if _custom_exit_slots:openings.sort_custom(func(l,r):return l[0]<r[0])
	if _custom_exit_slots:_connect_face(side,line,a,b)
	super._wall(room,side,line,a,b,openings,kind,col,hit)
	_custom_exit_slots=false
