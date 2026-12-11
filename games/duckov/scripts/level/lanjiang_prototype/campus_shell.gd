extends Node3D
## Engineering envelope, not production art. Thicknesses reveal where the same building
## takes its place at each setback. Leave the courtyard open to the sky and at ground level.
const Geo:=preload("res://games/duckov/scripts/level/qijuan_stair_geometry.gd")
const FacadeView:=preload("res://games/duckov/scripts/level/campus_facade_view.gd")
var faces:=FacadeView.new()
var _current_face:=""
var play_storey:=0
var geo:=Geo.new()
var samples:Array=[]
var _pieces:Array[AABB]=[]
var roof_color:=Color("#a5afa5")
var _cut:=false
var _bounds:=AABB()

func install(p:Dictionary)->void:
	var base:=0.
	var hw:=float(p.size[0])*.5;var hd:=float(p.size[1])*.5;var height:=float(p.size[2])
	_bounds=AABB(Vector3(-hw,0,-hd),Vector3(hw*2.,height,hd*2.))
	for i in p.storeys.size():
		var f:Dictionary=p.storeys[i];var h:=float(f.h)
		var x:=float(f.w)*.5;var z:=float(f.d)*.5
		var palette:=Color("#adb6ab") if i%2==0 else Color("#a1aba5")
		for line:float in [-x,x]:
			_current_face="F%d/X%.2f"%[i+1,line];_panel(Vector3(line,base+h*.5,0),Vector3(.23,h,z*2.),palette)
		_current_face="F%d/Z%.2f"%[i+1,-z]
		_panel(Vector3(0,base+h*.5,-z),Vector3(2*x,h,.25),palette)
		_current_face="F%d/Z%.2f"%[i+1,z]
		if str(p.id)=="10":
			var west:float=-hw+8.;var east:float=hw-8.
			for span:Array in [[-x,west-1.32],[west+1.32,-26.4],[26.4,east-1.32],[east+1.32,x]]:
				var l:=float(span[0]);var r:=float(span[1])
				_current_face="F%d/S%s"%[i+1,"W" if l<0 else "E"]
				if r-l>.1:_panel(Vector3((l+r)*.5,base+h*.5,z),Vector3(r-l,h,.25),palette)
		elif i==0:
			for s:float in [-1.,1.]:_panel(Vector3(s*(x+1.6)*.5,h*.5,z),Vector3(x-1.6,h,.25),palette)
			_panel(Vector3(0,(h+2.25)*.5,z),Vector3(3.2,h-2.25,.25),palette)
		else:_panel(Vector3(0,base+h*.5,z),Vector3(x*2.,h,.25),palette)
		for line:float in [-x,x]:
			_current_face="F%d/X%.2f"%[i+1,line];_panel(Vector3(line,base+h-.12,0),Vector3(.40,.20,2*z+.25),roof_color)
		_current_face="F%d/Z%.2f"%[i+1,-z]
		_panel(Vector3(0,base+h-.12,-z),Vector3(2*x,.20,.40),roof_color)
		_current_face=""
		if i==p.storeys.size()-1:
			var last:Dictionary=p.floors[0];var cut:Dictionary=last.voids[0] if not last.voids.is_empty() else {}
			if cut.is_empty():_panel(Vector3(0,base+h,0),Vector3(2*x,.22,2*z),roof_color)
			else:
				var left:=clampf(float(cut.x),-x,x);var right:=clampf(float(cut.x)+float(cut.w),-x,x)
				var front:=clampf(float(cut.z),-z,z);var back:=clampf(float(cut.z)+float(cut.d),-z,z)
				if str(p.id)=="10":back=z
				for q:Array in [[-x,-z,left,z],[right,-z,x,z],[left,-z,right,front],[left,back,right,z]]:
					var w:=float(q[2])-float(q[0]);var d:=float(q[3])-float(q[1])
					if w>.08 and d>.08:_panel(Vector3((q[2]+q[0])*.5,base+h,(q[3]+q[1])*.5),Vector3(w,.22,d),roof_color)
		base+=h

func _panel(pos:Vector3,size:Vector3,col:Color)->void:
	var m:=geo.one(self,"PlanningEnvelope",pos,size,col)
	samples.append(m)
	m.set_meta(&"storey",int(_current_face.get_slice("/",0).trim_prefix("F")) if not _current_face.is_empty() else 0)
	var bounds:=AABB(pos-size*.5,size)
	_pieces.append(bounds)
	faces.add(_current_face,m,[bounds])

func set_play_storey(number:int)->void:
	if play_storey==number:return
	play_storey=number
	for m:GeometryInstance3D in samples:m.visible=int(m.get_meta(&"storey",0))==number
	for body:Node in get_children():
		if body is StaticBody3D and body.has_meta(&"storey"):body.visible=int(body.get_meta(&"storey"))==number

func view(exterior:bool,feet:Vector3,camera:Camera3D)->void:
	visible=exterior
	if not exterior or not is_instance_valid(camera):
		_cut=faces.sample(feet,feet,false);return
	var head:=feet+Vector3.UP*.95
	var eye:=to_local(camera.project_ray_origin(camera.unproject_position(to_global(head)))) if camera.projection==Camera3D.PROJECTION_ORTHOGONAL else to_local(camera.global_position)
	_cut=faces.sample(feet,eye)
