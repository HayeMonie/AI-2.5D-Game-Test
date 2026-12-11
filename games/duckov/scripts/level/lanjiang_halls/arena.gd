extends "res://games/duckov/scripts/level/lanjiang_halls/hall.gd"
## 13-A: F1 fit-out; labels attach to wall plaques and do not claim an E action.
const INTERIOR_DATA:=preload("res://games/duckov/data/visuals/uni01_campus/prototypes/arena_13/F1.json")
const ARENA_CATALOG:=preload("res://games/duckov/data/visuals/uni01_campus/prototypes/arena_13/Furniture.tres")
const GLASS_GREEN:=Color("#275759")
const OCHRE:=Color("#785639")
const TEAM:=Color("#455a73")
var _arena_materials:Dictionary={}
var _last_panel:Pocket
var _wall_signs:Array[Node3D]=[]
var _backings:Array=[]
const CURRENT_FOCUS:=preload("res://games/duckov/scripts/level/building_interaction_focus.gd")
const FACE_RULE:=preload("res://games/duckov/scripts/level/building_wall_faces.gd")

func _door(d:Dictionary)->void:
	super._door(d)
	if d.id not in ["D01","D03","D07","D13","D14","D19"]:return
	# Public and athlete portals have safety glazing with a real frame and kick
	# plate. Keep the original physical panels, runners, handles and reach ray.
	var keyed:Pocket=doors["%s/F1/%s/Door"%[instance_key,d.id]]
	for runner:Node3D in [keyed._left,keyed._right]:
		var panel:=runner.get_node("DoorFace") as MeshInstance3D
		var size:Vector3=(panel.mesh as BoxMesh).size
		var glass:=StandardMaterial3D.new();glass.albedo_color=Color(.47,.64,.66,.28)
		glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA;glass.roughness=.30
		panel.material_override=glass;panel.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for x:float in [-1.,1.]:
			_trim(runner,Vector3(x*(size.x*.5-.025),panel.position.y,0.),Vector3(.05,size.y,.068),GLASS_GREEN)
		for y:float in [.15,1.06,size.y-.065]:
			_trim(runner,Vector3(0,y,0.),Vector3(size.x,.055 if y>1. else .08,.069),GLASS_GREEN)
		_trim(runner,Vector3(0,1.37,.001),Vector3(size.x-.1,.028,.055),Color("#d6bb7c"))

func campus_view(who:Node3D,camera:Camera3D)->void:
	super.campus_view(who,camera)
	_last_panel=null
	if not is_instance_valid(who) or not is_instance_valid(camera):return
	for plaque:Node3D in _wall_signs:
		# A wall-mounted sign has no printed back. From the opposite side the
		# wall hides it in reality; cutaway must not leave a floating blank bar.
		plaque.visible=plaque.global_basis.z.dot(camera.global_basis.z)>.02
	var door:=CURRENT_FOCUS.selected(who) as Pocket
	if door==null or not is_ancestor_of(door) or door.name not in [&"D01",&"D03",&"D07",&"D13",&"D14",&"D19"]:return
	var eye:=door.to_local(who.global_position+camera.global_basis.z*90.)
	var feet:=door.to_local(who.global_position)
	if FACE_RULE.blocks(2,0.,-door._opening*.5,door._opening*.5,0.,door._clear_height,feet,eye):_last_panel=door

func campus_sight_exclusions(who:Node3D,camera:Camera3D)->Array[RID]:
	var ids:Array[RID]=super.campus_sight_exclusions(who,camera)
	if is_instance_valid(_last_panel):
		for id:RID in _last_panel._pusher.panel_body_rids():
			if id not in ids:ids.append(id)
	return ids

func _ready()->void:
	var streamed:=bool(get_meta(&"campus_stream_build",false))
	set_meta(&"campus_stream_build",true)
	super._ready()
	if not streamed:
		# Batching the additional jobs must not turn an independent exterior
		# inspection into a campus projection, nor take away its surveyed paving.
		_play_storey=-1
		var site_mesh:=plan_resource.get_meta(&"meshes").get("SiteGround") as Mesh
		if site_mesh!=null:_jobs.append(_mesh.bind("SiteGround",site_mesh))
	plan=plan.duplicate(true)
	for room:Dictionary in plan.floors[0].rooms:
		if INTERIOR_DATA.data.room_names.has(room.id):
			room.name=INTERIOR_DATA.data.room_names[room.id];room_list[room.id]=room
	var members:Dictionary={}
	for item:Dictionary in INTERIOR_DATA.data.items:
		if not members.has(item.room):members[item.room]=[]
		members[item.room].append(item)
		plan.shared.append(item)
	for id:String in members:_jobs.append(_mount_arena_room.bind(id,members[id]))
	_jobs.append(_signs_and_wings)
	_jobs.append(_apply_view_layer.bind(true))
	set_meta(&"campus_stream_build",streamed)
	if not streamed:
		while not campus_build_slice(0):pass

func _mount_arena_room(id:String,items:Array)->void:
	var root:=room_views[id] as Node3D
	Furniture.build_room(root,"SportsFitout",items,ARENA_CATALOG)
	var installed:=root.get_node("SportsFitout") as Node3D
	for body:Node in installed.find_children("*","CollisionObject3D",true,false):
		if not _shared_ids.has(id):_shared_ids[id]=[]
		_shared_ids[id].append((body as CollisionObject3D).get_rid())
		body.add_to_group(&"no_auto_step")

func _mat(colour:Color)->StandardMaterial3D:
	if not _arena_materials.has(colour):
		var mat:=StandardMaterial3D.new();mat.albedo_color=colour;mat.roughness=.78
		_arena_materials[colour]=mat
	return _arena_materials[colour]

func _trim(parent:Node3D,pos:Vector3,size:Vector3,colour:Color)->void:
	var node:=MeshInstance3D.new();node.mesh=BoxMesh.new()
	(node.mesh as BoxMesh).size=size;node.material_override=_mat(colour);node.position=pos;parent.add_child(node)

func _plaque(parent:Node3D,key:String,pos:Vector3,yaw:float,title:String,sub:String,tint:Color)->void:
	var plate:=Node3D.new();plate.name=key;parent.add_child(plate)
	plate.position=pos;plate.rotation_degrees.y=yaw
	_wall_signs.append(plate)
	var w:=maxf(1.65,title.length()*.257+.34)
	plate.set_meta(&"width",w)
	_trim(plate,Vector3.ZERO,Vector3(w,.60,.043),tint)
	_trim(plate,Vector3(-w*.5+.055,0,.022),Vector3(.064,.49,.01),Color("#e4bd6c"))
	for j in 2:
		var caption:=Label3D.new();caption.name="Name" if j==0 else "Detail"
		caption.text=title if j==0 else sub;caption.font_size=54 if j==0 else 32;caption.pixel_size=.00425
		caption.outline_size=0;caption.double_sided=false;caption.no_depth_test=false;caption.modulate=Color("#fff5da")
		caption.position=Vector3(.045,.095 if j==0 else -.14,.03);plate.add_child(caption)

func _signs_and_wings()->void:
	var signs:=Node3D.new();signs.name="Wayfinding";_interior.add_child(signs)
	# These are the same triangles the physical world uses. Read them directly
	# so standalone _ready and a streamed build give exactly the same plaques,
	# even when the physics broadphase hasn't registered this instance yet.
	var solids:Dictionary=plan_resource.get_meta(&"solids")
	for k:String in _faces:
		if solids.has(k):_backings.append([(_faces[k] as MeshInstance3D).get_aabb().grow(.002),(solids[k] as ConcavePolygonShape3D).get_faces()])
	for d:Dictionary in plan.doors:
		var leaf:Pocket=doors["%s/F1/%s/Door"%[instance_key,d.id]]
		var tint:=TEAM if d.id in ["D14","D15","D16","D17","D18","D19","D26","D28","D30","D31","D32","D33"] else OCHRE if d.id in ["D20","D22","D24","D25","D37"] else GLASS_GREEN
		var title:=str(d.name)
		var rid:=""
		for ring:String in d.rings:
			if room_list.has(ring):rid=ring;break
		if title in ["西卫","东卫"]:title="公共卫生间"
		if title=="无障碍卫":title="无障碍卫生间"
		if d.id=="D01":title="风帆体育馆 · 观众入口"
		if d.id=="D14":title="运动员入口"
		if d.id=="D20":title="器材收发入口"
		var sub:=str(d.id)+"   /   "+(rid if not rid.is_empty() else "F1")+"   /   "+("TEAM" if tint==TEAM else "SERVICE" if tint==OCHRE else "ARENA")
		# Attach to structural wall beside the jamb, not across the player's head.
		for sign_dir:float in [1.,-1.]:
			# Put the reverse plaque on the opposite jamb, not behind the first
			# one: a faded wall must not reveal two overlapping sign backs.
			var pos:=_jamb_plaque_pose(leaf,d,sign_dir,maxf(1.65,title.length()*.257+.34))
			if not pos.is_finite():continue
			_plaque(signs,"Door_%s_%s"%[d.id,"B" if sign_dir<0 else "A"],pos,leaf.rotation_degrees.y+(180. if sign_dir<0 else 0.),title,sub,tint)
	for o:Dictionary in INTERIOR_DATA.data.cores:
		var x:float=o.x+o.w*.5;var z:float=o.z
		if o.kind=="stair":
			_plaque(signs,o.id,Vector3(x,2.50,z+float(o.d)+.145),0.,str(o.id)+"   楼梯","非开放楼层   /   STAFF ONLY",TEAM)
		else:
			var model:=MeshInstance3D.new();model.name="Lift_"+str(o.id)
			model.mesh=ARENA_CATALOG.get_meta(&"native_meshes")["U10_LIFT"];model.position=Vector3(x,0,z-.20);model.rotation.y=PI;signs.add_child(model)
			_plaque(signs,o.id,Vector3(x,2.52,z-.145),180.,str(o.id)+("   货梯" if o.kind=="service" else "   客梯"),"本层停运   /   OUT OF SERVICE",OCHRE if o.kind=="service" else TEAM)
	_backings.clear()
	# Mark the three distinct threshold routes in their own floor finishes.
	for spec:Array in [["Spectators",-50.4,13.2,3.6,.1,GLASS_GREEN],["Teams",50.,17.,5.2,.10,TEAM],["Stores",45.15,-36.3,.10,8.0,OCHRE]]:
		_trim(signs,Vector3(spec[1],.014,spec[2]),Vector3(spec[3],.006,spec[4]),spec[5])
	# Training and warm-up rooms have open practice lanes with metres, not
	# furniture boxes pretending to be equipment that has not been modelled.
	for r:String in ["R01","R02"]:
		var holder:=room_views[r] as Node3D
		var mid:float=-53.6 if r=="R01" else -46.25
		for z:float in [-25.,-4.0]:
			for row in 9:
				_trim(holder,Vector3(mid,.012,z-float(row)*.71),Vector3(1.08,.005,.045),Color("#a3794d"))
			for sx:float in [-.56,.56]:_trim(holder,Vector3(mid+sx,.012,z-2.84),Vector3(.044,.005,5.73),Color("#a3794d"))

func _jamb_plaque_pose(door:Pocket,spec:Dictionary,side:float,width:float)->Vector3:
	var plate_y:=1.88
	# Find both real wall faces even when two surveyed rings share one door.
	# Check both ends, so the plaque doesn't straddle a window or a corner.
	for hand:float in [side,-side]:
		for extra:float in [.18,.44,.78,1.16]:
			var x:float=hand*(float(spec.w)*.5+extra+width*.5)
			for level:float in [plate_y,2.48]:
				var local:=Vector3(x,level,0.)
				var impact:=Vector3.INF
				var valid:=true
				for dx:float in [0.,-width*.48,width*.48]:
					var at:=local+Vector3.RIGHT*dx
					var a:=door.transform*(at+Vector3.BACK*side*.85)
					var b:=door.transform*(at-Vector3.BACK*side*.73)
					var hit:=_backing_hit(a,b)
					if not hit.is_finite():valid=false;break
					var tp:=door.transform.affine_inverse()*hit
					if impact.is_finite() and absf(impact.z-tp.z)>.055:valid=false;break
					if not impact.is_finite():impact=tp
				if valid:return to_local(door.to_global(impact+Vector3.BACK*side*.035))
	return Vector3.INF

func _backing_hit(a:Vector3,b:Vector3)->Vector3:
	var first:=Vector3.INF;var distance:=INF
	var dir:=a.direction_to(b)
	for row:Array in _backings:
		var bound:AABB=row[0]
		if bound.intersects_segment(a,b)==null:continue
		var vertices:PackedVector3Array=row[1]
		for i in range(0,vertices.size(),3):
			var v:=vertices[i];var w:=vertices[i+1];var t:=vertices[i+2]
			if absf((w-v).cross(t-v).normalized().dot(dir))<.93:continue
			var h:Variant=Geometry3D.segment_intersects_triangle(a,b,v,w,t)
			if h!=null and a.distance_squared_to(h)<distance:
				first=h;distance=a.distance_squared_to(h)
	return first
