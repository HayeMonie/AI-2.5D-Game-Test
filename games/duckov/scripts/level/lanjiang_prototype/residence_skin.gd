extends "res://games/duckov/scripts/level/lanjiang_prototype/campus_module_skin.gd"
## 10-A: static authored envelope. Moving doors, searches and supports remain separate.
const Faces:=preload("res://games/duckov/scripts/level/building_wall_faces.gd")
var placed:Dictionary={}
var legacy_count:=0
var camera_ray:=Vector3.ZERO
var cut_count:=0
var _meshbank:Dictionary={}
var _engineering:Dictionary={}
var _opaque_map:Dictionary={}
var _cells:Array[Dictionary]=[]
var _physical:Dictionary={}
var _cut_rids:Array[RID]=[]
var _cached_feet:=Vector3.INF
var _cached_ray:=Vector3.ZERO
var _cached_mode:=-100
var _shadow_cube:=BoxMesh.new()
var _photo_band:=""
var camera_span:=11.98
var _last_span:=-1.

func configure(kit:Resource)->Array[Callable]:
	var jobs:Array[Callable]=[]
	_meshbank=kit.get_meta(&"native");_engineering=kit.get_meta(&"engineering");_opaque_map=kit.get_meta(&"opaque")
	for key:String in _engineering:
		var mat:=StandardMaterial3D.new();mat.albedo_color=Color(_engineering[key]);mat.roughness=.88
		var box:=BoxMesh.new();box.size=Vector3.ONE;box.material=mat;_meshbank[key]=box
	for group:Array in kit.get_meta(&"groups"):jobs.append(_build_cell.bind(group))
	var coll:Dictionary={}
	for row:Array in kit.get_meta(&"phys"):
		var cell:=_cell(row[0],row[2])+"/F"+str(_physics_storey(float(row[1])+float(row[5])*.5))
		if not coll.has(cell):coll[cell]=[]
		coll[cell].append(row)
	for cell:String in coll:jobs.append(_build_collision.bind(cell,coll[cell]))
	return jobs

func _cell(x:float,z:float)->String:return "%d_%d"%[floori(x/12.),floori(z/12.)]

func _physics_storey(y:float)->int:return 1 if y<4.20 else 2+floori((y-4.20)/3.3)

func _build_collision(cell:String,rows:Array)->void:
	var body:=StaticBody3D.new();body.name="ExteriorBody_"+cell.replace("/","_");body.collision_layer=1;body.collision_mask=0
	body.set_meta(&"storey",int(cell.get_slice("/F",1)))
	add_child(body);_physical[cell]=body
	for r:Array in rows:
		var n:=CollisionShape3D.new();var b:=BoxShape3D.new();b.size=Vector3(r[4],r[5],r[6]);n.shape=b;n.position=Vector3(r[0],r[1]+r[5]*.5,r[2]);n.rotation.y=deg_to_rad(r[3]);body.add_child(n)

func _build_cell(g:Array)->void:
	var key:=str(g[0]);var floor_num:=int(g[1]);var op:=str(g[2]);var toc:=bool(g[4]);var legacy:=bool(g[5]);var rows:Array=g[6]
	var src:Mesh=_meshbank[key]
	var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D;mm.mesh=src;mm.instance_count=rows.size()
	var shadow:MultiMesh
	# The documented wall/slab extents cast the daylight shadow cheaply. Glazing and openings are never filled.
	if key in ["DECK","WALL","LAND"] and (op=="ROOF_GROUP" or op=="NEAR_FACADE" or op=="FIXED"):
		shadow=MultiMesh.new();shadow.transform_format=MultiMesh.TRANSFORM_3D;shadow.mesh=_shadow_cube;shadow.instance_count=rows.size()
	var extent:=AABB();var boxes:Array[AABB]=[]
	var retain_submission:bool="--signed-revision" in OS.get_cmdline_user_args()
	var verified_transforms:Array[Transform3D]=[]
	var local_opaque:Array=_opaque_map.get(key,[])
	for i:int in rows.size():
		var v:Array=rows[i];var pose:=Basis(Vector3.UP,deg_to_rad(v[3]))
		if v.size()>7:pose=pose*Basis(Vector3.BACK,PI*.5)
		var t:=Transform3D(pose*Basis.from_scale(Vector3(v[4],v[5],v[6])),Vector3(v[0],v[1]+(v[5]*.5 if legacy else 0.),v[2]));mm.set_instance_transform(i,t)
		if retain_submission:verified_transforms.append(t)
		var a:=t*src.get_aabb();extent=a if i==0 else extent.merge(a)
		if shadow:
			var local:=src.get_aabb()
			shadow.set_instance_transform(i,t*Transform3D(Basis.from_scale(local.size),local.get_center()))
		if toc:
			for rect:Array in local_opaque:boxes.append(t*AABB(Vector3(rect[0],rect[1]-(.5 if legacy else 0.),rect[2]),Vector3(rect[3],rect[4],rect[5])))
	mm.custom_aabb=extent
	var draw:=MultiMeshInstance3D.new();draw.multimesh=mm;draw.name="%s_%d_%d"%[key,floor_num,_cells.size()];draw.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	draw.set_meta(&"campus_asset",key);draw.set_meta(&"placed_count",rows.size());draw.set_meta(&"engineering_control",legacy)
	add_child(draw)
	var caster:MultiMeshInstance3D
	if shadow:
		shadow.custom_aabb=extent;caster=MultiMeshInstance3D.new();caster.name="DaylightShadow";caster.multimesh=shadow;caster.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY;draw.add_child(caster)
	if legacy:legacy_count+=rows.size()
	else:placed[key]=int(placed.get(key,0))+rows.size()
	var xy:=extent.get_center();var cell:=_cell(xy.x,xy.z)
	# The kit stores a named elevation independently of its rendering cells:
	# outer/court walls and the two separate south wings must never share a cut.
	var face:="%d/%s"%[floor_num,g[3]] if op=="NEAR_FACADE" else ""
	if not face.is_empty():draw.set_meta(&"wall_face",face)
	var row:={"mesh":key,"node":draw,"shadow":caster,"floor":floor_num,"op":op,"face":face,"extent":extent,"boxes":boxes,"cell":cell,"band":"near"}
	if retain_submission:row["verification_transforms"]=verified_transforms
	_cells.append(row)

func _ray_hits(cell:Dictionary,from:Vector3,to:Vector3)->bool:
	var bounds:AABB=cell.extent
	if bounds.intersects_segment(from,to)==null:return false
	for solid:AABB in cell.boxes:
		if solid.intersects_segment(from,to)!=null:return true
	return false

func set_play_storey(number:int)->void:
	if play_storey==number:return
	play_storey=number;_cached_mode=-100
	for entry:Dictionary in _cells:
		entry.node.visible=int(entry.floor)==number and str(entry.op) not in ["ROOF_GROUP","INTERIOR_CLOSED"]

	for body:StaticBody3D in _physical.values():body.visible=int(body.get_meta(&"storey"))==number

func update_view(exterior:bool,floor_num:int,feet:Vector3,eye:Vector3)->bool:
	var mode:=0 if exterior else floor_num;var dir:=camera_ray if camera_ray.length_squared()>.9 else (eye-feet).normalized()
	if mode==_cached_mode and feet.distance_squared_to(_cached_feet)<.035 and dir.dot(_cached_ray)>.999 and absf(_last_span-camera_span)<.2:return not _cut_rids.is_empty() or cut_count>0
	_cached_mode=mode;_cached_feet=feet;_cached_ray=dir;_last_span=camera_span;cut_count=0;_cut_rids.clear()
	var origin:=feet+Vector3.UP*.95;var end:=origin+dir*minf(160.,maxf(18.,origin.distance_to(eye)))
	var blocked:={}
	for entry:Dictionary in _cells:
		if play_storey>0 and entry.floor!=play_storey:continue
		if entry.face=="" or blocked.has(entry.face) or (not exterior and entry.floor>floor_num):continue
		for h:float in [-.73,-.03,.65]:
			if _ray_hits(entry,origin+Vector3.UP*h,end+Vector3.UP*h):
				blocked[entry.face]=true;break
	for entry:Dictionary in _cells:
		var node:MultiMeshInstance3D=entry.node;var opt:=str(entry.op);var level:=int(entry.floor)
		var show_it:=exterior or (level<=floor_num and opt not in ["ROOF_GROUP","INTERIOR_CLOSED"])
		if play_storey>0:show_it=level==play_storey and opt not in ["ROOF_GROUP","INTERIOR_CLOSED"]
		if node.visible!=show_it:node.visible=show_it
		if not show_it:
			if entry.shadow!=null:entry.shadow.visible=true
			node.transparency=0.;continue
		var bounds:AABB=entry.extent;var key:=str(entry.mesh);var mid:=bounds.get_center();var distance:=Vector2(mid.x-feet.x,mid.z-feet.z).length()
		if _meshbank.has(key+"_mid"):
			var band:="near" if distance<8. else ("far" if distance>40. else "mid")
			if camera_span>43.:band="far"
			elif camera_span<7.:band="near"
			if not _photo_band.is_empty():band=_photo_band
			if str(entry.band)!=band:
				node.multimesh.mesh=_meshbank[key if band=="near" else key+"_"+band];entry.band=band
		var cut:=blocked.has(entry.face)
		var loss:=1.-Faces.OPACITY if cut else 0.
		if entry.shadow!=null:entry.shadow.visible=not cut
		if not is_equal_approx(node.transparency,loss):node.transparency=loss
		if cut:
			cut_count+=1
			var phys_key:="%s/F%d"%[entry.cell,entry.floor]
			if _physical.has(phys_key) and _ray_hits(entry,origin,end):
				var rid:RID=(_physical[phys_key] as StaticBody3D).get_rid()
				if not _cut_rids.has(rid):_cut_rids.append(rid)
	return cut_count>0

func camera_only_rids()->Array[RID]:return _cut_rids

func inspection_band(band:String)->void:
	_photo_band=band if band in ["near","mid","far"] else "";_cached_mode=-100
