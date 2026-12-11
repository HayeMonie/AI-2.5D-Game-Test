extends RefCounted
## Finger pose for carrying a small game prop. Work in the skin's rest frame;
## the carry basis keeps the hard mesh on the palm side of the fingers.
var sk: Skeleton3D
var wrist: int
var middle: int
var index: int
var pinky: int
var thumb: Array[int]=[]
var chains: Array=[]
var curl_axis:=Vector3.ZERO
var contact:=Vector3.ZERO
var depth:=.025

func bind(s:Skeleton3D, bounds:AABB)->void:
	sk=s;wrist=s.find_bone("lefthand");middle=s.find_bone("lefthandmiddle1")
	index=s.find_bone("lefthandindex1");pinky=s.find_bone("lefthandpinky1")
	for digit in ["index","middle","ring","pinky"]:
		var chain:Array[int]=[]
		for i in range(1,4):chain.append(s.find_bone("lefthand"+digit+str(i)))
		chains.append(chain)
	for i in range(1,4):thumb.append(s.find_bone("lefthandthumb"+str(i)))
	var f:Vector3=(s.get_bone_global_rest(middle).origin-s.get_bone_global_rest(wrist).origin).normalized()
	var across:Vector3=(s.get_bone_global_rest(index).origin-s.get_bone_global_rest(pinky).origin).normalized()
	curl_axis=-(across-f*across.dot(f)).normalized()
	depth=clampf(bounds.size.x,.012,.08)
	contact=bounds.get_center()
	contact.y=bounds.position.y+minf(bounds.size.y*.55,.089)
	contact.x=bounds.end.x+.004
	contact.z=bounds.position.z+bounds.size.z*.20

func pt(id:int)->Vector3:return (sk.global_transform*sk.get_bone_global_pose(id)).origin

func held_basis()->Basis:
	var f:Vector3=(pt(middle)-pt(wrist)).normalized()
	var a:Vector3=(pt(index)-pt(pinky)).normalized()
	var palm:Vector3=f.cross(a).normalized()
	# Local -X faces into the palm, +Z follows the length of the fingers.
	var x:=-palm
	var z:=(f-x*f.dot(x)).normalized()
	return Basis(x,z.cross(x),z)

func _write(id:int,world:Basis,w:float)->void:
	var parent:=sk.get_bone_global_pose(sk.get_bone_parent(id)).basis.orthonormalized()
	var q:=(parent.transposed()*world).get_rotation_quaternion().normalized()
	sk.set_bone_pose_rotation(id,sk.get_bone_pose_rotation(id).slerp(q,w))

func close_digits(w:float)->void:
	if w<=.0:return
	var skin:=sk.get_bone_global_pose(wrist).basis.orthonormalized()*sk.get_bone_global_rest(wrist).basis.orthonormalized().transposed()
	var s:=clampf((depth-.015)/.045,0.,1.)
	var angles:=[lerpf(17.,12.,s),lerpf(77.,56.,s),lerpf(132.,108.,s)]
	var lane:=0
	for chain:Array in chains:
		for i in 3:
			var id:int=chain[i]
			_write(id,skin*Basis(curl_axis,deg_to_rad(float(angles[i])+lane*2.))*sk.get_bone_global_rest(id).basis.orthonormalized(),w)
		lane+=1
	# Oppose the thumb to the four fingers on the other side of the narrow mesh.
	var by:=held_basis()
	var goal:Vector3=sk.to_local(pt(middle)+by*Vector3(-depth-.004,.022,.028))
	for step in 2:
		for k in [1,0]:
			var id:int=thumb[k];var xf:=sk.get_bone_global_pose(id)
			var cur:=sk.get_bone_global_pose(thumb[2]).origin-xf.origin
			var to:=goal-xf.origin
			if cur.length_squared()<.00001 or to.length_squared()<.00001:continue
			var ang:=cur.angle_to(to)
			if ang>.001:_write(id,Basis(Quaternion.IDENTITY.slerp(Quaternion(cur.normalized(),to.normalized()),minf(1.,.45/ang)*w))*xf.basis.orthonormalized(),1.)
	sk.force_update_all_bone_transforms()
