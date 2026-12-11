extends Node3D
## Existing metric runtime meshes. Both cloud masters declare https://tripo3d.ai in asset.generator.
const MapStand:=preload("res://games/duckov/data/visuals/uni01_library/furnishings/A02.res")
const Bench:=preload("res://games/duckov/data/visuals/uni01_library/furnishings/A10.res")
const G:=preload("res://games/duckov/scripts/level/lanjiang_site/campus_grounds.gd")
var cells:Dictionary={}
var physical:=StaticBody3D.new()
func _ready()->void:
	physical.name="PublicFixtures";physical.collision_layer=1;physical.collision_mask=0;add_child(physical)
	# Put rest stops at the sides rather than directly on the desire line; keep southern entrance aisles free.
	var stations:=[[[783,940],0],[[799,913],-90],[[776,853],90],[[800,766],-90],[[782,713],90],[[808,651],-90],[[782,584],90],[[807,532],-90],[[786,489],90],[[801,472],-90],[[753,484],180],[[654,489],180],[[514,490],180],[[514,368],90],[[575,364],-90],[[573,645],-90],[[637,655],90],[[1187,584],90],[[1453,477],0],[[1414,562],90],[[1498,496],90],[[1495,502],90],[[1390,447],90],[[332,570],-90],[[1258,494],180],[[1192,708],0]]
	for station:Array in stations:
		var p:=G.v2(station[0]);var yaw:=float(station[1])
		_add(false,p,yaw)
	# Map lecterns accompany campus decision points, not every bench.
	for point:Array in [[[782,943],30],[[798,915],0],[[788,496],35],[[511.8,489],0],[[638.8,654],60],[[1187,586],25],[[1453,479],35],[[1495,504],65]]:
		_add(true,G.v2(point[0]),float(point[1]))
	for ids in cells:
		var record:Dictionary=cells[ids];var b:=MultiMesh.new();b.transform_format=MultiMesh.TRANSFORM_3D;b.mesh=record.mesh;b.instance_count=record.transforms.size()
		for i in b.instance_count:b.set_instance_transform(i,record.transforms[i])
		var node:=MultiMeshInstance3D.new();node.name=ids;node.multimesh=b;node.visibility_range_end=75;node.visibility_range_end_margin=8;add_child(node)
	cells.clear()
func _add(stand:bool,p:Vector2,yaw:float)->void:
	var mesh:ArrayMesh=MapStand if stand else Bench
	var local:=p-G.ORIGIN
	var tf:=Transform3D(Basis(Vector3.UP,deg_to_rad(yaw)),Vector3(local.x,.016,local.y))
	var key:=("%s_%d_%d"%["A02" if stand else "A10",floori(p.x/75.),floori(p.y/75.)])
	if not cells.has(key):cells[key]={"mesh":mesh,"transforms":[]}
	cells[key].transforms.append(tf)
	var b:=mesh.get_aabb();var body_shape:=BoxShape3D.new();body_shape.size=b.size
	var c:=CollisionShape3D.new();c.shape=body_shape;c.transform=tf*Transform3D(Basis.IDENTITY,b.get_center());physical.add_child(c)
