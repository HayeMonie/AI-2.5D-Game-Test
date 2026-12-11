extends Node3D
## Images are not collision. The approved component ships as one native mesh + its own measured support shapes.
## Queue order is independent of the directory/selection state. Upper roof parts never become a visitable storey.
var _shared_shapes:Dictionary={}
var _batches:Dictionary={}

func jobs(building:Node3D,info:Resource,visual:Node3D,level:Node3D)->Array[Callable]:
	var steps:Array[Callable]=[]
	if info==null:return steps
	var parts:Dictionary=info.get_meta(&"parts",{})
	for key:String in parts:
		var item:Dictionary=parts[key];var mesh:Mesh=info.get_meta(StringName(key))
		var list:Array=item.mounts;var holder:Node3D=visual if item.optics=="roof" else level
		steps.append(_batch.bind(key,mesh,list,holder,visual,item.optics,str(item.get("room",""))))
		for start in range(0,list.size(),10):
			steps.append(_physical.bind(key,holder,list.slice(start,mini(start+10,list.size())),item.boxes))
	return steps

func _transform(p:Array)->Transform3D:
	return Transform3D(Basis(Vector3.UP,deg_to_rad(float(p[3]))),Vector3(p[0],p[1],p[2]))

func _batch(key:String,mesh:Mesh,list:Array,parent:Node3D,visual:Node3D,optics:String,room:String)->void:
	if not room.is_empty():
		var store:=parent.get_node("FixtureRooms")
		var node:=store.get_node_or_null(NodePath(room)) as Node3D
		if node==null:
			node=Node3D.new();node.name=room;store.add_child(node)
		parent=node
	var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D;mm.mesh=mesh;mm.instance_count=list.size()
	var merged:=AABB()
	for i in list.size():
		var pose:=_transform(list[i]);mm.set_instance_transform(i,pose)
		var bound:AABB=pose*mesh.get_aabb();merged=bound if i==0 else merged.merge(bound)
	mm.custom_aabb=merged
	var n:=MultiMeshInstance3D.new();n.name=key;n.multimesh=mm;parent.add_child(n)
	n.set_meta(&"campus_asset",key);n.set_meta(&"placed_count",list.size());n.set_meta(&"optical_partition",optics)
	if parent==visual:visual.samples.append(n)
	_batches[key]=n

func _physical(key:String,building:Node3D,list:Array,boxes:Array)->void:
	# Native service sleeve stays solid along its four lips; glazing uses real sloped frames and panes.
	if not _shared_shapes.has(key):
		var shapes:Array=[]
		for row:Array in boxes:
			var box:=BoxShape3D.new();box.size=Vector3(row[3],row[4],row[5]);shapes.append(box)
		_shared_shapes[key]=shapes
	var group:=StaticBody3D.new();group.name=key+"_Collisions";group.collision_layer=1;group.collision_mask=0;building.add_child(group,true)
	group.set_meta(&"campus_asset",key)
	# Roof-mounted solid supports still block gameplay rays, but do not replace
	# the avatar silhouette when that roof is absent from the storey being drawn.
	if building.has_method(&"set_play_storey"):group.set_meta(&"storey",0)
	for p:Array in list:
		var pose:=_transform(p)
		for i in boxes.size():
			var row:Array=boxes[i]
			var s:=CollisionShape3D.new();s.shape=_shared_shapes[key][i]
			var pivot:=Basis(Vector3.RIGHT,float(row[6])) if row.size()>6 else Basis.IDENTITY
			s.transform=pose*Transform3D(pivot,Vector3(row[0],row[1],row[2]));group.add_child(s)
