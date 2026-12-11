extends Node3D
## Survey surfaces are site infrastructure. Building art comes exclusively from registered PackedScenes.
const Plan := preload("res://games/duckov/data/visuals/uni01_campus/site_plan.json")
const Paving := preload("res://games/duckov/scripts/level/lanjiang_site/campus_paving.gdshader")
const GradeCuts:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_grade_cuts.gd")
const HallGrade:=preload("res://games/duckov/data/visuals/uni01_campus/prototypes/02_site_cut.json")
const TeachingSideFrontage:=preload("res://games/duckov/data/visuals/uni01_campus/prototypes/04A_side_frontage.json")
@export var access_registry:JSON=preload("res://games/duckov/data/visuals/uni01_campus/campus_access.json")
var _excavations:Dictionary={}
var _hall_finishes:Dictionary={}
const ORIGIN := Vector2(800,500)
const COLORS := {"lawn":"#95a481","water":"#769e9f","bank":"#acb29a","road":"#919393","mark":"#dbd6bc","paving":"#d7cdba","garden":"#84997e","allee":"#a4ae8d","gravel":"#c2b69e","survey":"#b8b4a3","rim":"#61776c","landing":"#c6bc9f","sports":"#779188"}
var _surfaces:Dictionary={}
var _ground_faces:=PackedVector3Array()
var _rail:=StaticBody3D.new()
var _boundary:=StaticBody3D.new()
static func v2(pair:Array)->Vector2:return Vector2(float(pair[0]),float(pair[1]))
static func world(pair:Array,height:=0.)->Vector3:
	var p:=v2(pair)-ORIGIN
	return Vector3(p.x,height,p.y)
static func map_point(pos:Vector3)->Vector2:return Vector2(pos.x,pos.z)+ORIGIN
static func door(s:Dictionary)->Vector2:return v2(s.center)+v2(s.entrance)

func _ready()->void:
	var d:Dictionary=Plan.data
	for site:Dictionary in d.sites:
		var key:=str(site.id)
		var entry:Dictionary=access_registry.data.instances.get(key,{})
		if not (entry.get("floors",[]) as Array).any(func(n:Variant)->bool:return int(n)==1):continue
		if str(site.proto) in ["02","13"]:
			var x:=float(site.dimensions[0])*.5;var z:=float(site.dimensions[1])*.5
			var footprint:=GradeCuts.site_polygon(site,[[-x,-z],[x,-z],[x,z],[-x,z]])
			_hall_finishes[key]={"poly":footprint,"bounds":GradeCuts.bounds(footprint),"layers":{}}
		if key!=str(HallGrade.data.approved_instance) or not entry.get("surveyed_grade",false):continue
		var opening:=GradeCuts.site_polygon(site,HallGrade.data.polygon_xz)
		_excavations[key]={"poly":opening,"bounds":GradeCuts.bounds(opening),"layers":{},"faces":PackedVector3Array()}
	var shore:Array=d.shore
	var land:Array=[[0,0]]
	land.append_array(shore);land.append([0,1000])
	_patch(land,0.,"lawn",true)
	var river:Array=shore.duplicate();river.append_array([[1600,1000],[1600,0]])
	_patch(river,-.46,"water")
	_stroke(shore,3.,.002,"bank")
	_stroke(d.road,12.,.003,"road",true)
	_stroke(d.axis,49.,.004,"allee")
	_stroke(d.axis,34.,.005,"paving")
	for path:Array in d.walks:
		_stroke(path,5.4,.006,"paving")
	for path:Array in d.links:
		_stroke(path,5.4,.006,"paving")
	for route:Array in d.frontage_links.values():
		_stroke(route,3.2,.006,"paving")
	_pave_teaching_side_exits()
	_stroke(d.green,18.,.007,"allee");_stroke(d.green,7.0,.008,"paving")
	for b:Array in d.gardens:
		_rect(b[0]-3.,b[1]-3.,b[2]+6.,b[3]+6.,.009,"paving")
		_rect(b[0],b[1],b[2],b[3],.010,"garden")
	for b:Array in d.plazas:_rect(b[0],b[1],b[2],b[3],.011,"gravel")
	# The formal lawn splits the promenade into two paved sides; maintain a continuous centre crossing.
	_rect(774,619,27,101,.012,"garden")
	_rect(783,613,8,110,.013,"paving")
	for i in 3:
		var u:=1136+i*38
		_rect(u,867,31,54,.009,"sports")
		_stroke([[u+1,894],[u+30,894]],.08,.012,"mark")
	for site:Dictionary in d.sites:
		if str(site.proto)!="01":_survey(site)
	_make_shore(shore,d.road)
	_rail.name="WaterfrontGuards";add_child(_rail)
	_boundary.name="CampusLimit";add_child(_boundary)
	_fence(Vector2(0,0),Vector2(1600,0),false)
	_fence(Vector2(0,1000),Vector2(1600,1000),false)
	_fence(Vector2(0,0),Vector2(0,1000),false)
	var ground:=StaticBody3D.new();ground.name="LandAndWalkableCauseways";ground.collision_layer=1;ground.collision_mask=0;add_child(ground)
	var shape:=ConcavePolygonShape3D.new();shape.backface_collision=true;shape.set_faces(_ground_faces)
	var collider:=CollisionShape3D.new();collider.shape=shape;ground.add_child(collider)
	for key:String in _surfaces:
		var st:=_surfaces[key] as SurfaceTool
		var mesh:=MeshInstance3D.new();mesh.name=key;mesh.mesh=st.commit()
		mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;add_child(mesh)
	_surfaces.clear();_ground_faces.clear()
	for id:String in _hall_finishes:
		var finish:Dictionary=_hall_finishes[id]
		finish["cap"]=_commit_cap(id+"_CampusFinish",finish.layers)
		finish.erase("layers")
	for id:String in _excavations:
		var cut:Dictionary=_excavations[id];var cap:=_commit_cap(id+"_GradeCap",cut.layers)
		var body:=StaticBody3D.new();body.collision_layer=1;body.collision_mask=0;cap.add_child(body)
		var tri:=ConcavePolygonShape3D.new();tri.backface_collision=true;tri.set_faces(cut.faces)
		var col:=CollisionShape3D.new();col.shape=tri;body.add_child(col)
		cut["cap"]=cap;cut["body"]=body;cut.erase("faces");cut.erase("layers")

func _commit_cap(title:String,layers:Dictionary)->Node3D:
	var cap:=Node3D.new();cap.name=title;add_child(cap)
	for key:String in layers:
		var finish:=MeshInstance3D.new();finish.name=key;finish.mesh=(layers[key] as SurfaceTool).commit()
		finish.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;cap.add_child(finish)
	return cap

func _pave_teaching_side_exits()->void:
	var frontage:Dictionary=TeachingSideFrontage.data
	if not access_registry.data.instances.has(frontage.instance):return
	var grade:=float(frontage.site_grade_m)
	var depth:=float(frontage.platform_depth_m)
	var half_span:=float(frontage.platform_span_m)*.5
	for exit:Dictionary in frontage.exits:
		var outer:=v2(exit.out)
		var door_at:=v2(exit.threshold)
		var outer_edge:=door_at+outer*depth
		# Follow the grade of the existing sidewalks; leave the door swing area open.
		_rect(minf(door_at.x,outer_edge.x),door_at.y-half_span,depth,half_span*2.,grade+.016,"landing")
		_stroke([[outer_edge.x,outer_edge.y],exit.connection],float(frontage.path_width_m),grade+.008,"paving")

func building_grade_ready(id:String,ready:bool)->void:
	building_finish_visible(id,ready)
	if not _excavations.has(id):return
	var cut:Dictionary=_excavations[id]
	(cut.body as StaticBody3D).collision_layer=0 if ready else 1

func building_finish_visible(id:String,building_visible:bool)->void:
	if _hall_finishes.has(id):(_hall_finishes[id].cap as Node3D).visible=not building_visible
	if _excavations.has(id):(_excavations[id].cap as Node3D).visible=not building_visible

func _survey(s:Dictionary)->void:
	var c:=v2(s.center);var dim:Array=s.dimensions
	var half:=Vector2(dim[0],dim[1])*.5
	var l:=c-half;var r:=c+half
	# A cadastral boundary at grade never pretends to be a finished exterior.
	for path:Array in [[[l.x,l.y],[r.x,l.y],[r.x,r.y]],[[r.x-3,r.y],[c.x+3.,r.y]],[[c.x-3.,r.y],[l.x,r.y],[l.x,l.y]]]:
		_stroke(path,.30,.015,"survey")
	var entry:=door(s)
	var front:=v2(s.get("frontage_normal",[0,1]))
	var landing:=entry+front*2.2
	var w:=3. if absf(front.x)>.5 else 4.2
	var d:=4.2 if absf(front.x)>.5 else 3.
	_rect(landing.x-w*.5,landing.y-d*.5,w,d,.016,"landing")
	# Unbuilt plots use their at-grade outline and atlas record. An 82 m
	# planning wire would cross every playable section despite having no floor.

func _surface(key:String,pool:Dictionary)->SurfaceTool:
	if pool.has(key):return pool[key]
	var material:=ShaderMaterial.new();material.shader=Paving
	material.set_shader_parameter("tone",Color(COLORS[key]))
	var finish:=1 if key in ["paving","gravel","landing"] else (2 if key in ["lawn","garden","allee"] else (3 if key=="water" else 0))
	material.set_shader_parameter("finish",finish)
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES);st.set_material(material);pool[key]=st
	return st
func _tris(poly:PackedVector2Array,y:float,key:String,solid:=false)->void:
	var indices:=Geometry2D.triangulate_polygon(poly)
	for j in range(0,indices.size(),3):
		var a:=poly[indices[j]];var b:=poly[indices[j+1]];var c:=poly[indices[j+2]]
		var pieces:Array[PackedVector2Array]=[PackedVector2Array([a,b,c])]
		for id:String in _excavations:
			var cut:Dictionary=_excavations[id];var next:Array[PackedVector2Array]=[]
			for piece:PackedVector2Array in pieces:
				if not GradeCuts.bounds(piece).intersects(cut.bounds,true) or y<-.02 or y>.10:
					next.append(piece);continue
				var half:=GradeCuts.split(piece,cut.poly)
				next.append_array(half.outside)
				_emit_grade(half.inside,y,key,solid,cut)
			pieces=next
		for piece:PackedVector2Array in pieces:_emit_grade(piece,y,key,solid,{})

func _emit_grade(poly:PackedVector2Array,y:float,key:String,solid:bool,cap:Dictionary)->void:
	if poly.size()<3:return
	if cap.is_empty():
		var pieces:Array[PackedVector2Array]=[poly]
		for finish:Dictionary in _hall_finishes.values():
			if y<-.02 or y>.10 or not GradeCuts.bounds(poly).intersects(finish.bounds):continue
			var next:Array[PackedVector2Array]=[]
			for piece:PackedVector2Array in pieces:
				var halves:=GradeCuts.split(piece,finish.poly)
				next.append_array(halves.outside)
				_emit_finish(halves.inside,y,key,finish.layers)
			pieces=next
		for piece:PackedVector2Array in pieces:_emit_finish(piece,y,key,_surfaces)
	else:_emit_finish(poly,y,key,cap.layers)
	# Finish clipping is visual only. The independently surveyed pit is the only
	# part of the walkable campus collider that changes with venue streaming.
	if not solid:return
	var faces:PackedVector3Array=_grade_faces(poly,y)
	if cap.is_empty():_ground_faces.append_array(faces)
	else:cap.faces.append_array(faces)

func _emit_finish(poly:PackedVector2Array,y:float,key:String,pool:Dictionary)->void:
	if poly.size()<3:return
	var faces:=_grade_faces(poly,y)
	if faces.is_empty():return
	var st:=_surface(key,pool)
	for v:Vector3 in faces:st.set_normal(Vector3.UP);st.add_vertex(v)

func _grade_faces(poly:PackedVector2Array,y:float)->PackedVector3Array:
	var faces:=PackedVector3Array()
	for j in range(1,poly.size()-1):
		var a:=poly[0];var b:=poly[j];var c:=poly[j+1]
		var cross:=(b-a).cross(c-a)
		if absf(cross)<.000001:continue
		if cross<0.:
			var temp:=b;b=c;c=temp
		for point:Vector2 in [a,b,c]:
			faces.append(Vector3(point.x-ORIGIN.x,y,point.y-ORIGIN.y))
	return faces
func _patch(points:Array,y:float,key:String,solid:=false)->void:
	var v:=PackedVector2Array()
	for p:Array in points:v.append(v2(p))
	_tris(v,y,key,solid)
func _rect(x:float,z:float,w:float,d:float,y:float,key:String)->void:
	_patch([[x,z],[x+w,z],[x+w,z+d],[x,z+d]],y,key)
func _stroke(points:Array,width:float,y:float,key:String,solid:=false)->void:
	# Bisect corners into joined quads: no gaps and no overlapping coplanar junction faces.
	var prev_l:=Vector2.ZERO;var prev_r:=Vector2.ZERO
	for i in points.size():
		var pt:=v2(points[i]);var a:=pt-v2(points[maxi(0,i-1)]);var b:=v2(points[mini(i+1,points.size()-1)])-pt
		if a.length_squared()<.00001:a=b
		if b.length_squared()<.00001:b=a
		var an:=a.normalized().orthogonal();var bn:=b.normalized().orthogonal()
		var bis:=(an+bn).normalized();var off:=bis*(width*.5/maxf(.4,bis.dot(an)))
		if i>0:_tris(PackedVector2Array([prev_l,prev_r,pt-off,pt+off]),y,key,solid)
		prev_l=pt+off;prev_r=pt-off

func _make_shore(shore:Array,road:Array)->void:
	for i in range(1,shore.size()):
		var a:=v2(shore[i-1]);var b:=v2(shore[i]);var n:=ceili(a.distance_to(b)/8.)
		for j in n:
			var p:=a.lerp(b,float(j)/n);var q:=a.lerp(b,float(j+1)/n);var mid:=(p+q)*.5
			var d:=INF
			for k in range(1,road.size()):
				d=minf(d,mid.distance_to(Geometry2D.get_closest_point_to_segment(mid,v2(road[k-1]),v2(road[k]))))
			if d>8.5:_fence(p,q,true)
	# Where the logistics ring is a causeway, the open water gets a visible side rail.
	for i in range(2,6):
		var a:=v2(road[i-1]);var b:=v2(road[i]);var n:=ceili(a.distance_to(b)/7.)
		for j in n:
			var p:=a.lerp(b,float(j)/n);var q:=a.lerp(b,float(j+1)/n);var mid:=(p+q)*.5
			var sx:=1600.
			for k in range(1,shore.size()):
				var v:=v2(shore[k-1]);var w:=v2(shore[k])
				if mid.y>=v.y and mid.y<=w.y:sx=lerpf(v.x,w.x,inverse_lerp(v.y,w.y,mid.y));break
			for side in [-1,1]:
				var off:=(b-a).normalized().orthogonal()*5.8*int(side)
				if mid.x+off.x>sx-.2:_fence(p+off,q+off,true)
func _fence(p:Vector2,q:Vector2,visible_guard:bool)->void:
	var parent:=_rail if visible_guard else _boundary
	parent.collision_layer=1;parent.collision_mask=0
	var delta:=q-p;var mid:=(p+q)*.5-ORIGIN
	var box:=BoxShape3D.new();box.size=Vector3(.21,1.3,delta.length()+.02)
	var collision:=CollisionShape3D.new();collision.shape=box;collision.position=Vector3(mid.x,.60,mid.y);collision.rotation.y=atan2(delta.x,delta.y);parent.add_child(collision)
	if visible_guard:
		# Surveyed built edge: continuous stone coping and upper rail above a recessed river surface.
		for h:float in [.13,.92]:_stroke([[p.x,p.y],[q.x,q.y]],.24,h,"rim")
