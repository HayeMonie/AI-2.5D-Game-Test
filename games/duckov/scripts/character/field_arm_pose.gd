extends RefCounted
## Two anatomical segments, with one weighted roll bone inside each segment.
## All axes come from this skin's bind pose. Godot bone Y is not its long axis.
var sk: Skeleton3D
var ids := PackedInt32Array()
var rest := PackedVector3Array()
var side := 1.0
var previous_aim := Vector3.ZERO
var previous_pole := Vector3.ZERO
var shoulder_relief := 0.0
var has_relief := false
var low_pocket := 0.0
var rigid_carry := 0.0
var previous_proximal := Vector3.ZERO
var previous_up_dir := Vector3.ZERO
var last_error := 0.0

func bind(skeleton: Skeleton3D, prefix: String) -> bool:
	sk = skeleton
	side = 1.0 if prefix == "left" else -1.0
	for suffix in ["shoulder","arm","armroll","forearm","forearmroll","hand","handmiddle1","handindex1","handpinky1"]:
		var i := sk.find_bone(prefix + suffix)
		if i < 0: return false
		ids.append(i)
		rest.append(sk.get_bone_global_rest(i).origin)
	for i in range(2,6):
		if sk.get_bone_parent(ids[i]) != ids[i-1]: return false
	return true

func _pos(n: int) -> Vector3:
	return sk.get_bone_global_pose(ids[n]).origin

func _flat(v: Vector3, axis: Vector3) -> Vector3:
	return v - axis * v.dot(axis)

func _axes(axis: Vector3, toward: Vector3) -> Basis:
	var x := axis.normalized()
	var y := _flat(toward,x).normalized()
	return Basis(x,y,x.cross(y))

func _write(n: int, skin_rotation: Basis) -> void:
	var b := ids[n]
	var parent := sk.get_bone_parent(b)
	var world := skin_rotation * sk.get_bone_global_rest(b).basis.orthonormalized()
	var local := sk.get_bone_global_pose(parent).basis.orthonormalized().transposed() * world
	sk.set_bone_pose_rotation(b,local.get_rotation_quaternion().normalized())

func _guide(aim: Vector3, chest: Basis, authored: Vector3, preserve_grip: bool) -> Vector3:
	var down := (sk.global_basis.inverse() * Vector3.DOWN).normalized()
	var low := smoothstep(.18,.82,aim.dot(down))
	var preferred := down*1.25 + chest.x*side*lerpf(.26,.15,low) + chest.z*lerpf(-.12,.78,low)
	if low_pocket>0. and not preserve_grip:
		# At this pocket the elbow must fall beside the ribs. The generic
		# forward pole brings the elbow up beside the gripping hand.
		var outward:=_flat(chest.x*side,aim).normalized()
		var lowest:=_flat(down,aim)
		if lowest.length_squared()>.0001:
			lowest=lowest.normalized()
			# Do not cross the torso. Keep the lower of the two reachable
			# solutions with enough lateral clearance for the sleeve.
			outward=_flat(outward,lowest).normalized()
			preferred=preferred.lerp(lowest+outward*.26,low_pocket)
	if preserve_grip:
		preferred=preferred.lerp(authored.normalized(),.77)
	var pole := _flat(preferred,aim)
	var transported := Vector3.ZERO
	if previous_aim.length_squared()>.5:
		transported = _flat(Quaternion(previous_aim,aim) * previous_pole,aim)
	if pole.length_squared()<.07:
		if transported.length_squared()>.2: return transported.normalized()
		pole = _flat(chest.z,aim)
	if pole.length_squared()<.0001: pole = _flat(chest.y,aim)
	pole = pole.normalized()
	if transported.length_squared()>.2:
		transported=transported.normalized()
		var change:=transported.signed_angle_to(pole,aim)
		pole = transported.rotated(aim,clampf(change,-.16,.16))
	return pole

func _elbow(origin: Vector3, wrist: Vector3, a: float, b: float, pole: Vector3) -> Vector3:
	var dir := wrist-origin
	var d := clampf(dir.length(),absf(a-b)+.0005,a+b-.0005)
	var along := (a*a-b*b+d*d)/(2.*d)
	return origin + dir.normalized()*along + pole*sqrt(maxf(0.,a*a-along*along))

func solve(world_contact: Vector3, contact_local: Vector3, chest: Basis, preserve_grip: bool) -> void:
	var inv := sk.global_transform.affine_inverse()
	var target := inv * world_contact
	var a := rest[1].distance_to(rest[3])
	var b := rest[3].distance_to(rest[5])
	var root := _pos(1)
	if target.distance_squared_to(root)<.00001: return
	var arm_rest := (rest[3]-rest[1]).normalized()
	var fore_rest := (rest[5]-rest[3]).normalized()
	var palm_axis := (rest[6]-rest[5]).normalized()
	var width := (rest[7]-rest[8]).normalized()
	var forward := Vector3.BACK # shoulder flexion in this rig's bind frame
	var authored := sk.get_bone_global_pose(ids[5]).basis.orthonormalized() * sk.get_bone_global_rest(ids[5]).basis.orthonormalized().transposed()
	var authored_elbow := _pos(3)-root
	var shoulder_skin := sk.get_bone_global_pose(ids[0]).basis.orthonormalized()*sk.get_bone_global_rest(ids[0]).basis.orthonormalized().transposed()
	# Some archived frames key arbitrary offsets on twist bones. The skin's
	# vertices were bound at the rest lengths. Leave root and fingers keyed.
	for n in range(2,6):
		sk.set_bone_pose_position(ids[n], sk.get_bone_rest(ids[n]).origin)
	var distal_length := b + contact_local.length()
	var fore_basis := Basis.IDENTITY
	var hand_basis := Basis.IDENTITY
	var elbow := Vector3.ZERO
	var dir1 := Vector3.ZERO
	var dir2 := Vector3.ZERO
	var normal := Vector3.ZERO
	var pole := Vector3.ZERO
	var aim := Vector3.ZERO
	var roll := 0.0
	aim=(target-root).normalized()
	pole=_guide(aim,chest,authored_elbow,preserve_grip)
	normal=pole.cross(aim).normalized()
	for pass_index in 4:
		# Solve to the actual knuckle/pinch, including the hand length in the
		# distal segment. Subtracting the moving hand first can put the virtual
		# wrist on the shoulder, where the bend plane flips 180 degrees.
		var min_d:=sqrt(a*a+distal_length*distal_length+2.*a*distal_length*cos(deg_to_rad(137.)))
		var endpoint:=root+aim*clampf(root.distance_to(target),min_d,a+distal_length-.0005)
		elbow=_elbow(root,endpoint,a,distal_length,pole)
		dir1=(elbow-root).normalized()
		dir2=(endpoint-elbow).normalized()
		fore_basis=_axes(dir2,normal.cross(dir2))*_axes(fore_rest,forward).transposed()
		if low_pocket>0.:
			# The skin's elbow ring mixes the proximal arm and forearm bones.
			# Transport the rotation across that hinge before adding forearm
			# roll. Otherwise freeing the shoulder simply moves the pinch to
			# the elbow. This also participates in the finger-contact solve.
			var upper_hang:=Basis(Quaternion((shoulder_skin*arm_rest).normalized(),dir1))*shoulder_skin
			var hinge_hang:=Basis(Quaternion((upper_hang*fore_rest).normalized(),dir2))*upper_hang
			var fwd0:=_flat(hinge_hang*forward,dir2).normalized()
			var fwd1:=_flat(fore_basis*forward,dir2).normalized()
			var frame_roll:=fwd0.signed_angle_to(fwd1,dir2)
			fore_basis=fore_basis.slerp(Basis(dir2,sin(frame_roll)*.21)*hinge_hang,low_pocket)
		var from := _flat(fore_basis*width,dir2)
		var to := _flat(authored*width,dir2)
		var angle := 0.0
		if from.length_squared()>.00001 and to.length_squared()>.00001:
			angle = from.normalized().signed_angle_to(to.normalized(),dir2)
		# Sine has no branch cut at +/-PI. Do not pass a quaternion sign flip
		# from an unrelated archived hand key on to the new elbow plane.
		roll=sin(angle)*deg_to_rad(64. if preserve_grip else 52.)
		# While carrying a rigid game prop, retain the roll carried by the
		# solved forearm. The archive hand key may reference a different prop.
		if not preserve_grip:roll*=1.-rigid_carry
		hand_basis=Basis(dir2,roll)*fore_basis
		var finger_axis := (hand_basis*palm_axis).normalized()
		var authored_axis := (authored*palm_axis).normalized()
		var tilt := finger_axis.angle_to(authored_axis)
		if tilt>.0001 and tilt<PI-.0001:
			var allowed := deg_to_rad(25. if preserve_grip else lerpf(13.,2.,rigid_carry))
			hand_basis=Basis(Quaternion(finger_axis,authored_axis).slerp(Quaternion.IDENTITY,1.-minf(1.,allowed/tilt))) * hand_basis
		var combined:=fore_basis*(rest[5]-rest[3])+hand_basis*sk.get_bone_global_rest(ids[5]).basis*contact_local
		var correct:=Basis(Quaternion(combined.normalized(),dir2))
		fore_basis=correct*fore_basis
		hand_basis=correct*hand_basis
		dir2=fore_basis*fore_rest
		if absf(combined.length()-distal_length)<.0001:break
		distal_length=combined.length()
	previous_aim=aim
	previous_pole=pole
	var arm_basis := _axes(dir1,normal.cross(dir1))*_axes(arm_rest,forward).transposed()
	# The elbow hinge has no axial twist. Shoulder twist accumulates from
	# the upper arm to its roll bone, pronation from elbow to forearm roll.
	var parallel := Basis(Quaternion((shoulder_skin*arm_rest).normalized(),dir1))*shoulder_skin
	var axis_roll := _flat(parallel*forward,dir1).normalized().signed_angle_to(_flat(arm_basis*forward,dir1).normalized(),dir1)
	# The proximal sleeve is shared with the clavicle. Do not apply an entire
	# mirrored wrist/elbow orientation there: rotating the shoulder seam by
	# 150 degrees collapses linear skinning even when its centre is correct.
	var relief:=clampf(-axis_roll,-.84,.84)
	if has_relief:
		if absf(axis_roll)>deg_to_rad(144.) and absf(shoulder_relief)>.20:relief=signf(shoulder_relief)*.84
		shoulder_relief=move_toward(shoulder_relief,relief,.095)
	else:
		shoulder_relief=relief
		has_relief=true
	var prox:=Basis(dir1,shoulder_relief)*arm_basis
	var roll_basis:=Basis(dir1,shoulder_relief*.24)*arm_basis
	if low_pocket>0.:
		# A near-vertical hanging arm needs very little rotation relative to
		# the clavicle. Share what remains farther down the skin, away from
		# the shoulder seam, and transport the roll through wraparound.
		var loose:=Basis(dir1,sin(axis_roll)*.24)*parallel
		prox=prox.slerp(loose,low_pocket)
		roll_basis=roll_basis.slerp(loose,low_pocket*.60)
		if previous_up_dir.length_squared()>.5:
			var from:=_flat(Quaternion(previous_up_dir,dir1)*previous_proximal,dir1).normalized()
			var to:=_flat(prox*forward,dir1).normalized()
			var change:=from.signed_angle_to(to,dir1)
			prox=Basis(dir1,clampf(change,-.19,.19)-change)*prox
	previous_proximal=_flat(prox*forward,dir1).normalized()
	previous_up_dir=dir1
	_write(1,prox)
	_write(2,roll_basis)
	_write(3,Basis(dir2,roll*.16)*fore_basis)
	_write(4,Basis(dir2,roll*.80)*fore_basis)
	_write(5,hand_basis)
	last_error=(sk.get_bone_global_pose(ids[5])*contact_local).distance_to(target)
