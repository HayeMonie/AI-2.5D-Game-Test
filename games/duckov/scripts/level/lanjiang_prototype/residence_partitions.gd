extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_partitions.gd"
## Signed facade has its own exact openings and wall/glass physical shapes. Do not build the old perimeter again.
var glass:Array=[]
func end_floor(_floor:Dictionary,_id:String)->void:
	_boxes(_level,"FloorInlays",_low);_finish_faces()

func _wall(room:String,side:String,line:float,a:float,b:float,cuts:Array,kind:String,col:Color,hit:bool)->void:
	var edges:Array=[]
	var along:=side=="N" or side=="S"
	for gl:Array in glass:
		var face:=str(gl[0])
		if not ((along and face in ["N","CN","WS","ES"]) or (not along and face in ["CW","CE","OW","OE"])):continue
		var at:=float(gl[3] if along else gl[1]);var u:=float(gl[1] if along else gl[3])
		if absf(line-at)>.94 or u+float(gl[4])*.5<=a or u-float(gl[4])*.5>=b:continue
		edges.append([maxf(a,u-float(gl[4])*.5),minf(b,u+float(gl[4])*.5)])
	if edges.is_empty():super._wall(room,side,line,a,b,cuts,kind,col,hit);return
	_connect_face(side,line,a,b)
	# The outer shell supplies sill, head and sealed glass here. Cut only that corresponding back wall's span.
	edges.sort_custom(func(l,r):return l[0]<r[0])
	var cursor:=a
	for gap:Array in edges:
		if float(gap[0])>cursor+.009:_wall_segment(room,side,line,cursor,gap[0],cuts,kind,col,hit)
		cursor=maxf(cursor,gap[1])
	if cursor<b-.009:_wall_segment(room,side,line,cursor,b,cuts,kind,col,hit)

func _wall_segment(room:String,side:String,line:float,a:float,b:float,cuts:Array,kind:String,col:Color,hit:bool)->void:
	var sub:Array=[]
	for d:Array in cuts:
		if minf(b,d[1])-maxf(a,d[0])>.009:sub.append([maxf(a,d[0]),minf(b,d[1])])
	super._wall(room,side,line,a,b,sub,kind,col,hit)
