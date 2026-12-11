extends "res://games/duckov/scripts/level/qijuan_room_walls.gd"
## Reuse the tested collision/render split and room plates but do not copy the library's south wall/portals.
var _floor_doors:Dictionary={}
func install(parent:Node3D,f:Dictionary,pid:String)->void:
	begin_floor(parent,f)
	for room:Dictionary in f.rooms:install_room(room,f)
	end_floor(f,pid)

func begin_floor(parent:Node3D,f:Dictionary)->void:
	_number=int(f.number);_top=minf(float(f.height)-.23,3.45)
	_level=Node3D.new();_level.name="Partitions";parent.add_child(_level)
	_main_body=StaticBody3D.new();_main_body.name="RoomWalls";_main_body.collision_layer=1;_main_body.collision_mask=0;_level.add_child(_main_body)
	_low=[];_section_rows=[]
	_floor_doors={}
	for d:Dictionary in f.doors:
		if not _floor_doors.has(d.room):_floor_doors[d.room]=[]
		_floor_doors[d.room].append(d)

func install_room(source:Dictionary,f:Dictionary)->void:
	var room:=source.duplicate(false)
	var kind:=_room_type(room)
	var apertures_for_room:Array=_floor_doors[room.id].duplicate()
	for passage:Dictionary in f.get("portals",[]):
		if passage.room==room.id:apertures_for_room.append(passage)
	var x:=float(room.x);var z:=float(room.z);var e:=x+float(room.w);var b:=z+float(room.d)
	var wall_map:Dictionary={}
	for side:String in ["N","S","W","E"]:
		var along_x:=side in ["N","S"]
		var line:float={"N":z,"S":b,"W":x,"E":e}[side]
		var lo:=x if along_x else z;var hi:=e if along_x else b
		var cuts:Array=[]
		for door:Dictionary in apertures_for_room:
			if side==str(door.side):
				var mid:=float(door.x) if along_x else float(door.z)
				cuts.append([mid-float(door.width)*.5,mid+float(door.width)*.5])
		cuts.sort_custom(func(a,b):return a[0]<b[0])
		wall_map[side]={"line":line,"a":lo,"b":hi}
		_wall(str(room.id),side,line,lo,hi,cuts,kind,_paint(room),true)
	room["walls"]=wall_map
	for door:Dictionary in _floor_doors[room.id]:
		room.side=door.side;_plaque(room,door)
	_room_floor(_level,room,kind)

func end_floor(f:Dictionary,pid:String)->void:
	var hw:=float(f.width)*.5;var hd:=float(f.depth)*.5
	for side:String in ["N","S","W","E"]:
		var line:float={"N":-hd,"S":hd,"W":-hw,"E":hw}[side]
		var lo:float=-hw if side in ["N","S"] else -hd
		var hi:float=-lo
		if pid=="10" and side=="S":
			var cursor:=lo
			for p:Dictionary in f.portals:
				if p.room!="" or p.side!=side:continue
				var begin:=float(p.x)-float(p.width)*.5
				_wall("",side,line,cursor,begin,[],"perimeter",Color("#80988c"),true)
				cursor=float(p.x)+float(p.width)*.5
			_wall("",side,line,cursor,hi,[],"perimeter",Color("#80988c"),true)
			continue
		var apertures:Array=[[-1.6,1.6]] if side=="S" and _number==1 else []
		_wall("",side,line,lo,hi,apertures,"perimeter",Color("#80988c"),true)
	_boxes(_level,"FloorInlays",_low);_finish_faces()
