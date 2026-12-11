extends RefCounted
## Walls retain their solid physics. A floor's authored panels, baseboards,
## lintels and plaques share one optical decision per connected wall face.
const WallFaces:=preload("res://games/duckov/scripts/level/building_wall_faces.gd")
const FINISH := preload("res://games/duckov/scripts/level/qijuan_floor_finish.gdshader")
const WALL_THICK := 0.14
const KNEE := 0.61
const OPENING := 2.25
const COLORS := [Color("#a48d6c"),Color("#839689"),Color("#879a9f"),Color("#a49782"),Color("#817c6a"),Color("#7d858a")]
var _cube := BoxMesh.new()
var _mat := StandardMaterial3D.new()
var _finish := {}
var _sections: Array = []
var _main_body: StaticBody3D
var _level: Node3D
var _low: Array = []
var _section_rows: Array = []
var _number := 0
var _top := 0.0
var _runs:Dictionary={}
var _faded_materials:Dictionary={}
var _connections:Array=[]

func _init() -> void:
	_cube.size=Vector3.ONE
	_mat.vertex_color_use_as_albedo=true
	_mat.roughness=.83
	_cube.material=_mat

func _xf(pos:Vector3, size:Vector3) -> Transform3D:
	return Transform3D(Basis.from_scale(size),pos)

func _boxes(parent:Node3D, title:String, rows:Array) -> MultiMeshInstance3D:
	if rows.is_empty(): return null
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_colors=true
	mm.mesh=_cube
	mm.instance_count=rows.size()
	for i in rows.size():
		mm.set_instance_transform(i,rows[i][0])
		mm.set_instance_color(i,(rows[i][1] as Color).srgb_to_linear())
	var node:=MultiMeshInstance3D.new()
	node.name=title
	node.multimesh=mm
	parent.add_child(node)
	return node

func _sized(side:String, at:float, a:float, b:float, lo:float, hi:float, deep:float) -> Array:
	var centre:=(a+b)*.5
	var along_z:=side=="E" or side=="W"
	var pos:=Vector3(at,(lo+hi)*.5,centre) if along_z else Vector3(centre,(lo+hi)*.5,at)
	var size:=Vector3(deep,hi-lo,b-a) if along_z else Vector3(b-a,hi-lo,deep)
	return [pos,size]

func _add(rows:Array, side:String, at:float, a:float,b:float,lo:float,hi:float,depth:float,col:Color) -> void:
	if b-a<=.008 or hi-lo<=.008:return
	var p:=_sized(side,at,a,b,lo,hi,depth)
	rows.append([_xf(p[0],p[1]),col])

func _solid(side:String, at:float,a:float,b:float,lo:float,hi:float) -> void:
	if b-a<=.015 or hi-lo<=.015:return
	var g:=_sized(side,at,a,b,lo,hi,WALL_THICK)
	var collision:=CollisionShape3D.new()
	var box:=BoxShape3D.new()
	box.size=g[1];collision.shape=box;collision.position=g[0]
	_main_body.add_child(collision)

func _room_type(r:Dictionary)->String:
	var label:=str(r.name)
	if "卫生" in label or "清洁" in label:return "wash"
	if "收" in label or "寄存" in label or "准备" in label or "加工" in label or "档案" in label or "馆员" in label or "编目" in label:return "staff"
	if "展" in label or "特藏" in label or "校本" in label:return "archive"
	if "研讨" in label or "讨论" in label or "辅导" in label:return "seminar"
	if "数字" in label or "媒体" in label:return "media"
	return "study"

func _paint(room:Dictionary)->Color:
	var kind:=_room_type(room)
	var c:Color=COLORS[_number-1]
	if kind=="wash":return Color("#98ada6")
	if kind=="archive":return Color("#907d62")
	if kind=="staff":return Color("#87928d")
	if kind=="media":return Color("#688589")
	return c

func _seg(room:String,side:String,at:float,a:float,b:float,is_door:bool,kind:String,paint:Color,hit:bool) -> void:
	if b-a<.008:return
	var aperture_top:=2.80 if kind=="perimeter" and _number==1 and side=="S" and absf(at-35.79)<.05 else OPENING
	if hit:_solid(side,at,a,b,aperture_top if is_door else 0.0,_top)
	# Keep trim spacing independent of the length of the connected wall.
	var n:=maxi(1,ceili((b-a)/7.5))
	for j in n:
		var l:=lerpf(a,b,float(j)/n); var h:=lerpf(a,b,float(j+1)/n)
		var upper:Array=[]
		if is_door:
			_add(upper,side,at,l,h,aperture_top,_top-.07,.14,Color("#cfccb9"))
		else:
			var lower:Array=upper
			_add(lower,side,at,l,h,.025,.12,.171,Color("#554f43"))
			_add(lower,side,at,l,h,.12,KNEE-.035,.148,paint)
			_add(lower,side,at,l,h,KNEE-.035,KNEE,.17,Color("#9b8767"))
			_add(upper,side,at,l,h,KNEE,1.01,.142,paint)
			_add(upper,side,at,l,h,1.01,1.055,.166,Color("#ae9571"))
			if kind=="perimeter":
				# The real exterior is retained outside. Inside use a glazed window, mullions
				# and a spandrel so the campus can be seen through the window.
				_add(upper,side,at,l,h,1.055,1.13,.20,Color("#afa786"))
				_add(upper,side,at,l,h,_top-.39,_top,.155,Color("#c3c4af"))
				var cnt:=maxi(1,ceili((h-l)/2.5))
				for k in cnt:
					var at_u:=lerpf(l,h,float(k)/cnt)
					_add(upper,side,at,at_u,minf(h,at_u+.075),1.12,_top-.38,.14,Color("#526a66"))
			else:
				var wall:=Color("#c6cdbe") if kind=="seminar" else Color("#d9d9c9")
				if kind=="wash":wall=Color("#d4dfd8")
				_add(upper,side,at,l,h,1.055,_top-.07,.14,wall)
				if kind in ["archive","media"]:
					var start:=l+.16
					while start<h-.08:
						_add(upper,side,at,start,minf(h,start+.06),_top-1.13,_top-.13,.17,paint);start+=.32
		_add(upper,side,at,l,h,_top-.075,_top,.18,Color("#a4987d"))
		var upper_node:=_boxes(_level,"Panel",upper)
		var g:=_sized(side,at,l,h,0.,_top,.15)
		_section_rows.append({"node":upper_node,"box":AABB((g[0] as Vector3)-(g[1] as Vector3)*.5,g[1]),"side":side,"line":at,"a":l,"b":h,"room":room})

func _wall(room:String,side:String,line:float,a:float,b:float,cuts:Array,kind:String,col:Color,hit:bool) -> void:
	var cursor:=a
	for gap:Array in cuts:
		_seg(room,side,line,cursor,float(gap[0]),false,kind,col,hit)
		_seg(room,side,line,float(gap[0]),float(gap[1]),true,kind,col,hit)
		cursor=float(gap[1])
	_seg(room,side,line,cursor,b,false,kind,col,hit)

func _text(parent:Node3D,text:String,pos:Vector3,yaw:float,size:float,ink:Color,flat:=false) -> Label3D:
	var l:=Label3D.new()
	l.text=text;l.font_size=48
	l.pixel_size=size/48.0
	l.modulate=ink;l.outline_size=0;l.double_sided=false
	l.position=pos;l.rotation=Vector3(-PI*.5 if flat else 0.,yaw,0)
	l.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The orthographic campus camera sits 88 m from its subject. Distance-based
	# renderer culling would make a door plaque unreadable even at arm's length.
	parent.add_child(l)
	return l

func _plaque(r:Dictionary,door:Dictionary) -> void:
	if not r.has("walls") or not r.walls.has(r.side):return
	var side:=str(r.side);var info:Dictionary=r.walls[side]
	var centre:float=float(door.x) if side in ["N","S"] else float(door.z)
	var width:=minf(1.1,maxf(.60,(float(info.b)-float(info.a)-float(door.width))*.44))
	var u:=clampf(centre+float(door.width)*.5+.12+width*.5,float(info.a)+width*.5,float(info.b)-width*.5)
	var norm:Vector3={"N":Vector3.FORWARD,"S":Vector3.BACK,"W":Vector3.LEFT,"E":Vector3.RIGHT}[side]
	var pos:=Vector3(u,1.55,float(info.line)) if side in ["N","S"] else Vector3(float(info.line),1.55,u)
	pos+=norm*.10
	var dim:=Vector3(.038,.41,width) if side in ["W","E"] else Vector3(width,.41,.038)
	var node:=Node3D.new();node.name="RoomPlate_"+str(r.id);_level.add_child(node)
	_boxes(node,"Backing",[[_xf(pos,dim),Color("#3e6059")]])
	var yaw:=atan2(norm.x,norm.z)
	var label:=_text(node,"F%d · %s\n%s"%[_number,r.id,r.name],pos+norm*.032,yaw,minf(.132,width/maxf(5.,float(str(r.name).length()))*.90),Color("#fff0cc"))
	label.line_spacing=-4
	var plate_box:=AABB(pos-dim*.5,dim).grow(.08)
	_section_rows.append({"node":node,"box":plate_box,"side":side,"line":float(info.line),"a":u-width*.5,"b":u+width*.5,"room":str(r.id)})

func _room_floor(parent:Node3D,r:Dictionary,kind:String) -> void:
	var key:=kind+str(_number)
	if not _finish.has(key):
		var mat:=ShaderMaterial.new();mat.shader=FINISH
		var pat:=1 if kind in ["study","seminar","archive"] else (2 if kind=="wash" else 0)
		var tone:=Color("#c2ab8c") if pat==1 else Color("#b0bbb4")
		if kind=="archive":tone=Color("#b5a18d")
		if kind=="media":tone=Color("#a2b5b1")
		if _number>=5 and pat==1:tone=Color("#b4a690")
		mat.set_shader_parameter("finish",tone);mat.set_shader_parameter("pattern",pat)
		_finish[key]=mat
	var mesh:=PlaneMesh.new();mesh.size=Vector2(float(r.w)-.12,float(r.d)-.12);mesh.material=_finish[key]
	var floor_mesh:=MeshInstance3D.new();floor_mesh.mesh=mesh;floor_mesh.name="Finish_"+str(r.id)
	floor_mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	floor_mesh.position=Vector3(float(r.x)+float(r.w)*.5,.033 if _number==1 else .014,float(r.z)+float(r.d)*.5)
	parent.add_child(floor_mesh)

func build_floor(parent:Node3D,floor:Dictionary) -> void:
	_number=int(floor.number);_top=minf(float(floor.height)-.23,3.65 if _number==1 else 3.18)
	_level=Node3D.new();_level.name="Partitions";parent.add_child(_level)
	_main_body=StaticBody3D.new();_main_body.name="FixedRoomWalls";_main_body.collision_layer=1;_main_body.collision_mask=0;_level.add_child(_main_body)
	_low=[];_section_rows=[]
	var doors:Dictionary={}
	for d:Dictionary in floor.doors:
		if d.kind=="room":doors[d.room]=d
	for room:Dictionary in floor.rooms:
		var kind:=_room_type(room)
		_room_floor(_level,room,kind)
		for side:String in room.walls:
			var wall:Dictionary=room.walls[side]
			_wall(room.id,side,wall.line,wall.a,wall.b,wall.cuts,kind,_paint(room),true)
		if doors.has(room.id):_plaque(room,doors[room.id])
	# Perimeter window backs while the shell is cut away, with open thresholds at all three south doors.
	var hw:=float(floor.width)*.5-.24;var hd:=float(floor.depth)*.5-.24
	for s in ["W","E"]:_wall("",s,-hw if s=="W" else hw,-hd,hd,[],"perimeter",Color("#9ca99b"),false)
	_wall("","N",-hd,-hw,hw,[],"perimeter",Color("#9ca99b"),false)
	if _number==1:
		_wall("","S",hd,-hw,-60.,[],"perimeter",Color("#9ca99b"),false)
		_wall("","S",hd,60.,hw,[],"perimeter",Color("#9ca99b"),false)
		_wall("","S",35.79,-60.,60.,[[1.25,4.75],[7.25,10.75],[13.25,16.75]],"perimeter",Color("#8a9b8e"),false)
		for xx in [-60.,60.]:_wall("","E",xx,36.,hd,[],"perimeter",Color("#9ca99b"),false)
	else:_wall("","S",hd,-hw,hw,[],"perimeter",Color("#9ca99b"),false)
	# Wayfinding lives in the floor finish; it cannot obstruct the route to a stair or a door.
	var y:=.039 if _number==1 else .022
	for xx in [-31.6,-12.,8.,29.5]:
		for zz in [-1.97,1.97]:_low.append([_xf(Vector3(xx,y,zz),Vector3(4.9,.008,.08)),Color("#bc9e6b")])
		_text(_level,"F%d   /   %s"%[_number,"学习街" if _number==1 else str(floor.title)],Vector3(xx,y+.008,0),0,.37,Color("#4a6159"),true)
	if _number==1:
		_text(_level,"楼梯  /  客梯　↑\nSTAIRS   ·   LIFTS",Vector3(8,y+.012,28.4),0,.44,Color("#405e52"),true)
	_boxes(_level,"PermanentWainscotAndInlay",_low)
	_finish_faces()

func _connect_face(side:String,line:float,a:float,b:float)->void:
	# A separately installed window or wing door can split one physical
	# wall into several batches without creating a break in the facade.
	_connections.append({"side":side,"line":line,"a":a,"b":b})

func _finish_faces()->void:
	var root:=_level.get_parent()
	if root.has_meta(&"additional_wall_faces"):
		_section_rows.append_array(root.get_meta(&"additional_wall_faces"))
		root.remove_meta(&"additional_wall_faces")
	_sections.append(_section_rows)
	var spans:Array=[]
	var items:Array=[]
	var singles:Array=[]
	for row:Dictionary in _section_rows:
		var span:={"axis":0 if row.side in ["E","W"] else 2,"line":float(row.line),"lo":float(row.a),"hi":float(row.b)}
		if row.get("column",false):singles.append([row]);continue
		spans.append(span);items.append(row)
	for row:Dictionary in _connections:
		spans.append({"axis":0 if row.side in ["E","W"] else 2,"line":row.line,"lo":row.a,"hi":row.b});items.append(row)
	_connections.clear()
	var runs:Array=[]
	for indices:Array in WallFaces.groups(spans):
		var batch:Array=[]
		for index:int in indices:batch.append(items[index])
		runs.append(_make_run(batch))
	for batch:Array in singles:runs.append(_make_run(batch))
	_runs[_number]=runs

func _make_run(rows:Array)->Dictionary:
	var planes:Dictionary={};var members:Array=[]
	for row:Dictionary in rows:
		if not row.has("node"):continue
		var box:AABB=row.box
		var key:=Vector2(float(row.line),0. if row.side in ["E","W"] else 2.)
		if not planes.has(key):planes[key]=Rect2(row.a,box.position.y,float(row.b)-float(row.a),box.size.y)
		else:planes[key]=(planes[key] as Rect2).merge(Rect2(row.a,box.position.y,float(row.b)-float(row.a),box.size.y))
		var node:Node3D=row.node
		for part:Node in ([node] if node is GeometryInstance3D else node.get_children()):
			if part is Label3D:members.append([part,part.modulate])
			elif part is GeometryInstance3D:members.append([part,part.material_override,part.cast_shadow])
	return {"planes":planes,"members":members,"ghost":false}

func _ghost(original:Material)->Material:
	if _faded_materials.has(original):return _faded_materials[original]
	var mat:=original.duplicate() as BaseMaterial3D
	mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color.a*=WallFaces.OPACITY
	_faded_materials[original]=mat
	return mat

func _set_ghost(run:Dictionary,on:bool)->void:
	if bool(run.ghost)==on:return
	run.ghost=on
	for rec:Array in run.members:
		var node:GeometryInstance3D=rec[0]
		if node is Label3D:
			var ink:Color=rec[1];ink.a*=WallFaces.OPACITY if on else 1.
			node.modulate=ink
		else:
			var original:Material=rec[1]
			node.material_override=_ghost(original if original!=null else _mat) if on else original
			node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if on else rec[2]

func update_cut(floor_num:int,_room:Dictionary,feet:Vector3,eye:Vector3)->void:
	for run:Dictionary in _runs.get(floor_num,[]):
		var behind:=false
		for key:Vector2 in run.planes:
			var bounds:Rect2=run.planes[key]
			if WallFaces.blocks(int(key.y),key.x,bounds.position.x,bounds.end.x,bounds.position.y,bounds.end.y,feet,eye):
				behind=true;break
		_set_ghost(run,behind)

func restore(floor_num:int) -> void:
	for run:Dictionary in _runs.get(floor_num,[]):_set_ghost(run,false)

func hit_in_cut(n:int,p:Vector3)->bool:
	for run:Dictionary in _runs.get(n,[]):
		if not run.ghost:continue
		for key:Vector2 in run.planes:
			var axis:=int(key.y)
			if absf(p[axis]-key.x)>.12:continue
			var bounds:Rect2=run.planes[key]
			if bounds.grow(.015).has_point(Vector2(p[2-axis],p.y)):return true
	return false
