extends RefCounted
## Costume-side art for the three archived box props. The strap is attached
## to both instances, so the parked, carried and seated meshes are identical.
const STRAP := &"WarducksCanvasGrip"
var sk:Skeleton3D
var wrist:= -1
var middle:= -1
var index:= -1
var pinky:= -1
var digits:Array=[]
var thumb:Array[int]=[]
var contact:=Vector3.ZERO
var bar:=Vector3.ZERO
var half_width:=0.
var curl_axis:=Vector3.ZERO

func assign(s:Skeleton3D,source:MeshInstance3D,peer:MeshInstance3D)->void:
	sk=s;wrist=s.find_bone("lefthand");middle=s.find_bone("lefthandmiddle1");index=s.find_bone("lefthandindex1");pinky=s.find_bone("lefthandpinky1")
	for name_ in ["index","middle","ring","pinky"]:
		var chain:Array[int]=[]
		for i in range(1,4):chain.append(s.find_bone("lefthand"+name_+str(i)))
		digits.append(chain)
	for i in range(1,4):thumb.append(s.find_bone("lefthandthumb"+str(i)))
	var dir:Vector3=sk.get_bone_global_rest(middle).origin-sk.get_bone_global_rest(wrist).origin
	var wide:Vector3=sk.get_bone_global_rest(index).origin-sk.get_bone_global_rest(pinky).origin
	curl_axis=-(wide.normalized()-dir.normalized()*wide.normalized().dot(dir.normalized())).normalized()
	var src:=source.mesh.get_aabb()
	half_width=clampf(src.size.x*.37,.042,.062)
	var y:=src.get_center().y+src.size.y*.01
	var z:=src.end.z+.001
	bar=Vector3(src.get_center().x,y,z+.046)
	contact=bar+Vector3(0,.024,.029)
	var textile:=StandardMaterial3D.new();textile.albedo_color=Color("#41402f");textile.roughness=.97
	var piping:=StandardMaterial3D.new();piping.albedo_color=Color("#797358");piping.roughness=.85
	var assembly:=Node3D.new();assembly.name=STRAP
	for side:float in [-1.,1.]:
		var foot:=Vector3(side*half_width+bar.x,y,z-.007)
		var bend:=Vector3(side*(half_width-.003)+bar.x,y,z+.035)
		_strip(assembly,foot,bend,.019,.009,textile)
		_strip(assembly,bend,bar+Vector3(side*(half_width-.012),0,0),.018,.009,textile)
	_strip(assembly,bar-Vector3.RIGHT*(half_width-.012),bar+Vector3.RIGHT*(half_width-.012),.019,.012,textile)
	for side:float in [-1.,1.]:
		var seam:=bar+Vector3(0,side*.006,.006)
		_strip(assembly,seam-Vector3.RIGHT*(half_width-.012),seam+Vector3.RIGHT*(half_width-.012),.0014,.0017,piping)
	for mi in [source,peer]:
		mi.add_child(assembly.duplicate(0))
	assembly.free()

static func clear_from(mi:MeshInstance3D)->void:
	if mi==null:return
	var item:=mi.get_node_or_null(NodePath(STRAP))
	if item!=null:mi.remove_child(item);item.queue_free()

func _strip(parent:Node3D,a:Vector3,b:Vector3,width:float,thick:float,mat:Material)->void:
	var part:=MeshInstance3D.new();var m:=BoxMesh.new();m.size=Vector3(a.distance_to(b)+.001,width,thick);m.material=mat;part.mesh=m;parent.add_child(part)
	var x:=(b-a).normalized();part.transform=Transform3D(Basis(x,Vector3.UP,x.cross(Vector3.UP)),(a+b)*.5)

func global_point(i:int)->Vector3:return (sk.global_transform*sk.get_bone_global_pose(i)).origin
func carry_basis()->Basis:
	var y:=(global_point(wrist)-global_point(middle)).normalized()
	var width:=(global_point(pinky)-global_point(index)).normalized()
	var x:=(width-y*width.dot(y)).normalized()
	return Basis(x,y,x.cross(y))

func _set_skeleton_rotation(b:int,world:Basis,w:float)->void:
	var parent:=sk.get_bone_global_pose(sk.get_bone_parent(b)).basis.orthonormalized()
	var q:Quaternion=(parent.transposed()*world).get_rotation_quaternion().normalized()
	sk.set_bone_pose_rotation(b,sk.get_bone_pose_rotation(b).slerp(q,w))

func close_digits(w:float,bar_world:Vector3)->void:
	if w<=0.:return
	var skin:=sk.get_bone_global_pose(wrist).basis.orthonormalized()*sk.get_bone_global_rest(wrist).basis.orthonormalized().transposed()
	var i:=0
	for chain:Array in digits:
		for j in chain.size():
			var id:int=chain[j]
			var angle:=([25.,100.,165.] as Array)[j] as float
			if i==3:angle+=4.
			_set_skeleton_rotation(id,skin*Basis(curl_axis,deg_to_rad(angle))*sk.get_bone_global_rest(id).basis.orthonormalized(),w)
		i+=1
	var goal:=sk.to_local(bar_world+carry_basis()*Vector3(-half_width*.32,.000,.000))
	for pass_ in 2:
		for j in [2,1,0]:
			var id:int=thumb[j];var base:=sk.get_bone_global_pose(id)
			var root_tip:=sk.get_bone_global_rest(thumb[2]);var tail:=root_tip.basis.inverse()*(root_tip.origin-sk.get_bone_global_rest(thumb[1]).origin).normalized()*.018
			var end:=sk.get_bone_global_pose(thumb[2])*tail
			var distal:=end-base.origin
			var t:=goal-base.origin
			if t.length_squared()<.00001 or distal.length_squared()<.00001:continue
			var a:=distal.normalized().angle_to(t.normalized())
			if a<.001:continue
			var turn:=Quaternion.IDENTITY.slerp(Quaternion(distal.normalized(),t.normalized()),minf(1.,.55/a)*w)
			_set_skeleton_rotation(id,Basis(turn)*base.basis.orthonormalized(),1.)
	sk.force_update_all_bone_transforms()
