extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_partitions.gd"
## The published room, shell and internal service wall lists share exactly the D0 holes.
## A handoff is an opening at counter height. The sill is physical even while the upper wall is cut away.
func _band(room:String,side:String,at:float,a:float,b:float,h0:float,h1:float,low:bool)->void:
	if h1-h0<.006 or b-a<.01:return
	_solid(side,at,a,b,h0,h1)
	var rows:Array=[]
	_add(rows,side,at,a,b,h0,h1,.14,Color("#82948c") if low else Color("#cfcec0"))
	if low:_add(rows,side,at,a,b,h1-.04,h1,.17,Color("#adb2a8"))
	var node:=_boxes(_level,"OpeningSill" if low else "OpeningHeader",rows);var g:=_sized(side,at,a,b,h0,h1,.14)
	_section_rows.append({"node":node,"box":AABB(g[0]-g[1]*.5,g[1]),"side":side,"line":at,"a":a,"b":b,"room":room})

func _spans(room:String,side:String,at:float,a:float,b:float,ap:Array,f:Dictionary,col:Color,kind:String)->void:
	var vertical:=side in ["E","W"]
	var cuts:Array=[]
	for p:Dictionary in ap:
		if p.side!=side:continue
		var u:=float(p.z) if vertical else float(p.x)
		cuts.append([u-p.width*.5,u+p.width*.5,0.,float(p.height)])
	for h:Dictionary in f.hatches:
		if (h.side=="E")!=vertical or absf(float(h.line)-at)>.045:continue
		var u:=float(h.center)
		if u+h.width*.5<a+.003 or u-h.width*.5>b-.003:continue
		cuts.append([maxf(a,u-h.width*.5),minf(b,u+h.width*.5),float(h.sill),float(h.head)])
	cuts.sort_custom(func(l,r):return l[0]<r[0])
	var cursor:=a
	for c:Array in cuts:
		var l:=maxf(cursor,c[0]);var end:=minf(b,c[1])
		if end<=l:continue
		_seg(room,side,at,cursor,l,false,kind,col,true)
		_band(room,side,at,l,end,0,c[2],true)
		_band(room,side,at,l,end,c[3],_top,false)
		cursor=end
	_seg(room,side,at,cursor,b,false,kind,col,true)

func install_room(source:Dictionary,f:Dictionary)->void:
	var room:=source.duplicate(false)
	var kind:=_room_type(room)
	var ap:Array=[]
	for q:Dictionary in f.portals:
		if q.room==room.id:ap.append(q)
	var x:=float(room.x);var z:=float(room.z);var e:=x+float(room.w);var b:=z+float(room.d)
	var info:Dictionary={}
	for side:String in ["N","S","E","W"]:
		var hor:=side in ["N","S"];var at:float={"N":z,"S":b,"W":x,"E":e}[side]
		var lo:=x if hor else z;var hi:=e if hor else b
		_spans(str(room.id),side,at,lo,hi,ap,f,_paint(room),kind)
		info[side]={"line":at,"a":lo,"b":hi}
	room.walls=info
	for q:Dictionary in ap:room.side=q.side;_plaque(room,q)
	_room_floor(_level,room,kind)

func end_floor(f:Dictionary,_pid:String)->void:
	var ex:=float(f.width)*.5-.40;var ez:=float(f.depth)*.5-.40
	for side:String in ["N","S","E","W"]:
		var h:=side in ["N","S"];var v:=ex if h else ez
		var at:float={"N":-ez,"S":ez,"W":-ex,"E":ex}[side]
		var ap:Array=[]
		for p:Dictionary in f.portals:
			if p.room=="":ap.append(p)
		_spans("",side,at,-v,v,ap,f,Color("#798982"),"perimeter")
	for q:Dictionary in f.partitions:
		var ap:Array=[]
		for gap:Dictionary in q.gaps:
			ap.append({"side":q.side,"width":gap.width,"height":gap.head,"x":gap.center,"z":gap.center})
		_spans("",q.side,q.line,q.a,q.b,ap,f,Color("#768e88"),"staff")
	# Pillars retain their footprint while the outer engineering mesh is hidden.
	for p:Dictionary in f.structural_posts:
		var v:Array=p.bounds;var l:=float(v[0]);var z:=float(v[2]);var dx:=float(v[3]);var dz:=float(v[5])
		var h:=minf(_top,float(v[4]))
		if h<.12:continue
		var shape:=BoxShape3D.new();shape.size=Vector3(dx,h,dz);var collision:=CollisionShape3D.new();collision.shape=shape
		collision.position=Vector3(l+dx*.5,h*.5,z+dz*.5);_main_body.add_child(collision)
		var centre:=Vector3(l+dx*.5,0,z+dz*.5)
		var column:Array=[[_xf(centre+Vector3.UP*minf(.5,h)*.5,Vector3(dx,minf(.5,h),dz)),Color("#60716b")]]
		if h>.5:
			var sz:=Vector3(dx,h-.5,dz);var at:=centre+Vector3.UP*(.5+sz.y*.5)
			column.append([_xf(at,sz),Color("#85948b")])
		var upper:=_boxes(_level,"IndependentColumn",column)
		_section_rows.append({"node":upper,"box":AABB(Vector3(l,0,z),Vector3(dx,h,dz)),"side":"N","line":z+dz*.5,"a":l,"b":l+dx,"room":"","column":true})
	_finish_faces()
