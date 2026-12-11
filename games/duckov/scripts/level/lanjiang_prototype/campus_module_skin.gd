extends Node3D
## Presentation for signed building modules. Structural collision is installed by
## the floor/door systems and stays active when a camera-facing mesh is hidden.
const FacadeView:=preload("res://games/duckov/scripts/level/campus_facade_view.gd")
var module_faces:=FacadeView.new()
var play_storey:=0
var _draws:Array[MultiMeshInstance3D]=[]
var _groups:Array[Dictionary]=[]
var _box:AABB
var _outside_cut:=false
var _last_floor:=-99
var _last_pos:=Vector3.INF
var _last_eye:=Vector3.INF

func set_play_storey(number:int)->void:
	if play_storey==number:return
	play_storey=number;_last_floor=-99
	for i in _draws.size():
		var g:Dictionary=_groups[i]
		_draws[i].visible=int(g.floor)==number and str(g.optics)!="ROOF_GROUP"

func configure(kit:Resource)->Array[Callable]:
	var meshes:Dictionary=kit.get_meta(&"native_meshes",{})
	var batches:Array=kit.get_meta(&"batches",[])
	if meshes.is_empty() or batches.is_empty():push_error("Empty campus module skin");return []
	var jobs:Array[Callable]=[]
	for b:Dictionary in batches:
		var id:=str(b.mesh)
		if str(b.optics)=="NEAR_FACADE" and str(b.get("wall_face","")).is_empty():
			push_error("Campus facade has no continuous face id: "+id);return []
		if not meshes.has(id) or not meshes[id] is ArrayMesh or b.transforms.is_empty():
			push_error("Bad campus module batch: "+id);return []
		jobs.append(_add_group.bind(b,meshes[id]))
	return jobs

func _add_group(b:Dictionary,mesh:ArrayMesh)->void:
	var batch:=MultiMesh.new();batch.transform_format=MultiMesh.TRANSFORM_3D
	batch.mesh=mesh;batch.instance_count=b.transforms.size()
	var bound:=AABB()
	var pieces:Array[AABB]=[]
	for i in b.transforms.size():
		var a:Array=b.transforms[i]
		# Basis columns encode the approved cut/repeat orientation, not a guessed pivot.
		var t:=Transform3D(Basis(Vector3(a[0],a[1],a[2]),Vector3(a[3],a[4],a[5]),Vector3(a[6],a[7],a[8])),Vector3(a[9],a[10],a[11]))
		batch.set_instance_transform(i,t)
		var extent:AABB=t*mesh.get_aabb()
		bound=extent if i==0 else bound.merge(extent)
		if bool(b.get("rear_occluder",false)):
			# Preserve gaps between instances. A bounding box around a whole
			# repeated facade cell must not turn an open passage into a wall.
			for v:Array in b.get("local_opaque",[]):
				pieces.append(t*AABB(Vector3(v[0],v[1],v[2]),Vector3(v[3],v[4],v[5])))
	batch.custom_aabb=bound
	var n:=MultiMeshInstance3D.new();n.name=str(b.id).validate_node_name();n.multimesh=batch
	n.set_meta(&"campus_asset",b.mesh);n.set_meta(&"placed_count",batch.instance_count)
	add_child(n)
	_box=bound if _draws.is_empty() else _box.merge(bound)
	_draws.append(n);_groups.append({"box":bound,"floor":int(b.floor),"optics":str(b.optics),"opaque":pieces})
	if str(b.optics)=="NEAR_FACADE":module_faces.add("F%d/%s"%[int(b.floor),b.wall_face],n,pieces)

func update_view(exterior:bool,active:int,feet:Vector3,eye:Vector3)->bool:
	var mode:=0 if exterior else active
	if _last_floor==mode and feet.distance_squared_to(_last_pos)<.008 and eye.distance_squared_to(_last_eye)<.025:return _outside_cut
	_last_floor=mode;_last_eye=eye;_last_pos=feet;_outside_cut=false
	for i in _draws.size():
		var g:Dictionary=_groups[i];var n:=_draws[i];var optic:=str(g.optics)
		var show_group:=exterior or (int(g.floor)<=active and optic!="ROOF_GROUP")
		if play_storey>0:show_group=show_group and int(g.floor)==play_storey and optic!="ROOF_GROUP"
		if n.visible!=show_group:n.visible=show_group
	_outside_cut=module_faces.sample(feet,eye)
	return _outside_cut
