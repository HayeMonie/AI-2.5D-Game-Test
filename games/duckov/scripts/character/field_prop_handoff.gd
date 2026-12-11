extends RefCounted
const SmallGrip := preload("res://games/duckov/scripts/character/field_small_grip.gd")
var small_grip
const ArmPose := preload("res://games/duckov/scripts/character/field_arm_pose.gd")
const CaseGrip := preload("res://games/duckov/scripts/character/field_case_grip.gd")
## Stable game-prop custody: parked on the costume, touched by the hand,
## carried, then seated. Nothing changes visibility at the pickup event.
var rack := Transform3D.IDENTITY
var parked_basis := Basis.IDENTITY
var root: Node3D
var sk: Skeleton3D
var gun: Node3D
var hand: Array[int]=[]
var fingers: Array[int]=[]
var pelvis := -1
var contact := Vector3.ZERO
var bbox := AABB()
var socket: MeshInstance3D
var solver
var transfer_arm
var other_arm
var waist_bias := false
var torso_bones := PackedInt32Array()
var is_tube := false
var native_packet := false
var side := 1.0
var packet_target := Vector3.ZERO
var seated_local := Transform3D.IDENTITY
var grip_hint := Vector3.ZERO
var round_props: Array[MeshInstance3D]=[]
var shells_rot := Basis(Vector3.RIGHT,PI*.5)
var staggered_rounds := false
var box_feed := false
var case_grip
var archive_bundle: Array[MeshInstance3D]=[]
var bundle_seat:MeshInstance3D
var bundle_center:=Vector3.ZERO
var reserve_seen := -1
var spent_visible := 0
var chosen_round := 0
var deep_reserve := false
var socket_height := 0.0
var has_reserve := true
var tip_bone := -1
var pinch := 0.0
var round_contact := Vector3.ZERO
var round_was_active := false
var round_prev_spent := 0
var round_prev_phase := 0.0
var round_last_pos := Vector3.ZERO
var round_last_hand := Vector3.ZERO
var rewind_t := -1.0
var rewind_item_now := Vector3.ZERO
var rewind_hand_now := Vector3.ZERO
var restart_t := -1.0
var restart_pos := Vector3.ZERO
var restart_hand := Vector3.ZERO

func attach(p:Node3D,s:Skeleton3D,mesh_node:MeshInstance3D,seat:Transform3D,solve,loose:bool,grip:Vector3,packet:String="",profile:String="")->bool:
	root=p;sk=s;solver=solve;gun=p.get_node("Gun");seated_local=seat;is_tube=loose;grip_hint=grip
	native_packet=not packet.is_empty()
	waist_bias=profile in ["mp155","a3_zubr","a3_spmg"]
	box_feed=profile in ["a3_lim85","a3_spmg","a3_mk200"]
	staggered_rounds=loose and packet!="a3_kozlice"
	if staggered_rounds:shells_rot=Basis(Vector3.FORWARD,-.28)
	var prefix:="right" if packet=="a3_kozlice" else "left"
	transfer_arm=ArmPose.new()
	other_arm=ArmPose.new()
	if not transfer_arm.bind(s,prefix) or not other_arm.bind(s,"right" if prefix=="left" else "left"):
		transfer_arm=null
		other_arm=null
	for n in ["leftshoulder","rightshoulder","spine3","pelvis"]:torso_bones.append(s.find_bone(n))
	side=-1.0 if prefix=="right" else 1.0
	pelvis=sk.find_bone("pelvis")
	for n in ["arm","forearm","hand","handmiddle1"]:hand.append(sk.find_bone(prefix+n))
	tip_bone=sk.find_bone(prefix+"handindex3")
	for n in ["handindex1","handindex2","handmiddle1","handmiddle2","handring1","handring2","handpinky1","handpinky2"]:fingers.append(sk.find_bone(prefix+n))
	sk.force_update_all_bone_transforms()
	if grip_hint==Vector3.ZERO:grip_hint=gun.to_local(palm())
	if native_packet:
		packet_target=grip_hint+Vector3(.042*side,.042,-.025) if prefix=="right" else grip_hint+Vector3(.013,.062,.004)
	if not is_tube:
		if box_feed:
			CaseGrip.clear_from(mesh_node)
			CaseGrip.clear_from(root.get_node_or_null("Fresh/Prop"))
		if not read_outfit_mesh(mesh_node):return false
		if box_feed and mesh_node.mesh!=null:
			case_grip=CaseGrip.new()
			case_grip.assign(sk,mesh_node,root.get_node("Fresh/Prop"))
			contact=case_grip.contact
		elif not box_feed:
			small_grip=SmallGrip.new()
			small_grip.bind(sk,bbox)
			contact=small_grip.contact
	else:
		var material:=StandardMaterial3D.new();material.albedo_color=Color("#ac6242");material.roughness=.63
		var capmat:=StandardMaterial3D.new();capmat.albedo_color=Color("#c8aa65");capmat.metallic=.35
		var mesh:=CylinderMesh.new();mesh.height=.066 if packet!="a3_zubr" else .030;mesh.top_radius=.012 if packet!="a3_zubr" else .008;mesh.bottom_radius=mesh.top_radius*1.04;mesh.radial_segments=16;mesh.material=material
		# Use the edge of the item. Aligning its centre with the base knuckle
		# buries the entire mesh in the fist even when the paths are exact.
		round_contact=Vector3(-side*mesh.bottom_radius,-mesh.height*.41,0.)
		if staggered_rounds:round_contact=Vector3(mesh.bottom_radius,.34*mesh.height,0.)
		var item_mesh:Mesh=mesh
		if packet=="a3_zubr":
			# This archive carries its animated ammunition beneath the gun mesh
			# (not the generic Old/Fresh holders). Retain that original art.
			var archive:Node3D=gun.get_node("ArchiveProp")
			bundle_seat=archive.get_node("Visual_000")
			for n in [2,3,4,5,6,7,9]:archive_bundle.append(archive.get_node("Visual_%03d"%n))
			bundle_center=archive_bundle.back().get_aabb().get_center()
			var combined:=ArrayMesh.new()
			for src:MeshInstance3D in archive_bundle:
				for idx in src.mesh.get_surface_count():
					var arrays:=src.mesh.surface_get_arrays(idx)
					var verts:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX].duplicate()
					for j in verts.size():verts[j]-=bundle_center
					arrays[Mesh.ARRAY_VERTEX]=verts
					combined.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
					combined.surface_set_material(combined.get_surface_count()-1,src.mesh.surface_get_material(idx))
			item_mesh=combined;shells_rot=Basis(Vector3.RIGHT,-PI*.38)
			round_contact=Vector3(-.014,.007,.014)
		for i in 8:
			var obj:=MeshInstance3D.new();obj.name="WarducksLooseRound%d"%i;obj.mesh=item_mesh;p.add_child(obj);round_props.append(obj)
			if bundle_seat!=null:continue
			var button:=MeshInstance3D.new();var tip:=CylinderMesh.new();tip.height=mesh.height*.16;tip.top_radius=mesh.bottom_radius;tip.bottom_radius=mesh.bottom_radius;tip.material=capmat;button.mesh=tip;obj.add_child(button);button.position.y=-mesh.height*.42
		bbox=round_props[0].get_aabb()
	socket=MeshInstance3D.new();socket.name="CostumeReservePocket"
	var size:=Vector3(.115,.065,.145) if is_tube else Vector3(maxf(bbox.size.x+.019,.055),maxf(bbox.size.y+.010,.055),maxf(bbox.size.z+.019,.065))
	socket_height=size.y
	var textile:=StandardMaterial3D.new();textile.albedo_color=Color("#534934");textile.roughness=.96;textile.cull_mode=BaseMaterial3D.CULL_DISABLED
	var edge:=textile.duplicate() as StandardMaterial3D;edge.albedo_color=Color("#746345")
	socket.mesh=pouch_mesh(size,[Vector2(-.50,.83),Vector2(-.43,.96),Vector2(-.18,1.02),Vector2(.28,1.00),Vector2(.50,.97)],textile)
	p.add_child(socket)
	var lip:=MeshInstance3D.new();lip.mesh=pouch_mesh(size,[Vector2(.40,.98),Vector2(.43,1.01),Vector2(.49,1.01),Vector2(.50,.96)],edge);socket.add_child(lip)
	for i in 2:
		var tab:=MeshInstance3D.new();var strip:=BoxMesh.new();strip.size=Vector3(.065,.048,.016);strip.material=edge;tab.mesh=strip;socket.add_child(tab)
		tab.position=Vector3(-side*(size.x*.40+.019),size.y*.30,(-.27 if i==0 else .27)*size.z)
		tab.rotation.z=-side*.16
	return true

func read_outfit_mesh(source:MeshInstance3D)->bool:
	if not is_instance_valid(source):return false
	var parts:Array=[source];parts.append_array(source.find_children("*","MeshInstance3D",true,false))
	var relative:=source.global_transform.affine_inverse()
	if source.get_parent().name in [&"Old",&"Fresh"]:relative=source.transform*relative
	var faces:=PackedVector3Array()
	var ready:=false
	for mi:MeshInstance3D in parts:
		if mi.mesh==null:continue
		var xf:Transform3D=relative*mi.global_transform
		var extent:=xf*mi.mesh.get_aabb()
		if extent.size.length_squared()<=.00000001:continue
		bbox=bbox.merge(extent) if ready else extent;ready=true
		if box_feed:
			var points:=mi.mesh.get_faces()
			for i in points.size():points[i]=xf*points[i]
			faces.append_array(points)
	if ready:
		contact=bbox.get_center()+Vector3(0,bbox.size.y*.14,0)
		contact.x=bbox.position.x+bbox.size.x*.22
		if box_feed and not faces.is_empty():contact=outer_fabric_contact(faces)
	return ready

func outer_fabric_contact(faces:PackedVector3Array)->Vector3:
	# Cast at the outside of the lower compartment: its protruding top ribbon
	# can extend well beyond the fabric and does not define the grip surface.
	for z in [.67,.53,.39,.77]:
		var start:=Vector3(bbox.end.x+.02,bbox.position.y+bbox.size.y*.39,bbox.position.z+bbox.size.z*z)
		var best:Vector3=Vector3(-INF,0.,0.)
		for i in range(0,faces.size(),3):
			var hit=Geometry3D.ray_intersects_triangle(start,Vector3.LEFT,faces[i],faces[i+1],faces[i+2])
			if hit!=null and hit.x>best.x:best=hit
		if is_finite(best.x):return best+Vector3.RIGHT*.003
	return Vector3(bbox.end.x+.003,bbox.get_center().y,bbox.get_center().z)

func pouch_mesh(size:Vector3,rings:Array,color:Material)->ArrayMesh:
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES);st.set_material(color)
	var rows:Array[PackedVector3Array]=[]
	for ring:Vector2 in rings:
		var contour:=PackedVector3Array()
		for corner in 4:
			var a:=PI*.5*corner
			var rad:=minf(size.x,size.z)*.23
			var center:=Vector2(size.x*.5-rad,size.z*.5-rad)*Vector2(signf(cos(a+PI*.25)),signf(sin(a+PI*.25)))
			for j in 6:
				var angle:=a+PI*.5*j/5.;var pt:=(center+Vector2(cos(angle),sin(angle))*rad)*ring.y
				contour.append(Vector3(pt.x,size.y*ring.x,pt.y))
		rows.append(contour)
	for j in rows.size()-1:
		for i in rows[j].size():
			var b:=(i+1)%rows[j].size()
			for pt:Vector3 in [rows[j][i],rows[j][b],rows[j+1][i],rows[j][b],rows[j+1][b],rows[j+1][i]]:
				st.set_normal(Vector3(pt.x/size.x,0.,pt.z/size.z).normalized());st.add_vertex(pt)
	return st.commit()

func bone(i:int)->Transform3D:return sk.global_transform*sk.get_bone_global_pose(i)

func update_rack()->void:
	var hip:Vector3=bone(pelvis).origin
	var floor_y:=root.global_position.y
	if hip.y<floor_y+.40 or hip.y>floor_y+1.35:
		hip=root.global_position+Vector3.UP*.92
	var basis:=root.global_basis.orthonormalized()
	var at:=hip+basis*Vector3(.158*side,.088,.094)
	if waist_bias:
		# Keep the reachable slot on the outer belt, below the bend in the
		# arm. A target at the lower ribs forces the elbow up to shoulder level.
		at+=basis*Vector3(.030*side,-.108,-.028)
	parked_basis=basis*(shells_rot if is_tube else Basis.IDENTITY)
	rack=Transform3D(parked_basis,at-parked_basis*bbox.get_center())
	socket.global_transform=Transform3D(basis,at+Vector3.DOWN*(.043 if is_tube else socket_height*.54))
	if deep_reserve and not is_tube:rack.origin+=socket.global_position-at

func palm()->Vector3:
	var base:=bone(hand[3]).origin
	return base.lerp(bone(tip_bone).origin,pinch) if pinch>0. and tip_bone>=0 else base
func current_loose_prop()->MeshInstance3D:return round_props[chosen_round]
func sync_reserve(value:int)->void:
	has_reserve=value>0
	if reserve_seen>=0 and is_tube:
		if reserve_seen>value:spent_visible+=(1 if bundle_seat!=null else reserve_seen-value)
		elif reserve_seen<value:spent_visible=maxi(0,spent_visible-(value-reserve_seen))
	reserve_seen=value

func reach(desired:Vector3,weight:float)->Vector3:
	sk.force_update_all_bone_transforms()
	var before:=palm()
	if weight>0:
		if transfer_arm!=null:
			var lateral:Vector3=(sk.get_bone_global_pose(torso_bones[0]).origin-sk.get_bone_global_pose(torso_bones[1]).origin).normalized()
			var up:Vector3=(sk.get_bone_global_pose(torso_bones[2]).origin-sk.get_bone_global_pose(torso_bones[3]).origin).normalized()
			var front:=lateral.cross(up).normalized()
			var chest:=Basis(lateral,front.cross(lateral),front)
			var other_contact:Vector3=bone(other_arm.ids[6]).origin
			other_arm.solve(other_contact,bone(other_arm.ids[5]).affine_inverse()*other_contact,chest,true)
			transfer_arm.solve(before.lerp(desired,weight),bone(hand[2]).affine_inverse()*before,chest,false)
		else:
			var finger_offset:=before-bone(hand[3]).origin
			solver.solve_support_hand(sk,hand[0],hand[1],hand[2],hand[3],before.lerp(desired,weight)-finger_offset)
	sk.force_update_all_bone_transforms()
	return palm()

func curved(a:Vector3,b:Vector3,t:float,lift:=.045)->Vector3:
	# The costume is under the shoulder. Bow out and down on the way past
	# the ribs instead of raising the hand through its own upper-arm socket.
	return a.lerp(b,t)+root.global_basis*Vector3(.075*side,-.11-lift,.125)*sin(PI*t)

func travel_time(a:float,b:float,p:float)->float:
	var t:=clampf((p-a)/(b-a),0.,1.)
	const E:=.17
	if t<E:return t*t/(2.*E*(1.-E))
	if t>1.-E:return 1.-pow(1.-t,2)/(2.*E*(1.-E))
	return (t-E*.5)/(1.-E)

func fingers_close(weight:float)->void:
	if weight<=0:return
	for i in fingers.size():
		if fingers[i]<0:continue
		var q:=sk.get_bone_pose_rotation(fingers[i]);sk.set_bone_pose_rotation(fingers[i],q*Quaternion(Vector3.FORWARD,.20*weight))
	sk.force_update_all_bone_transforms()

func present_pair(old:Node3D,fresh:Node3D,seat:Transform3D,active:bool,p:float,dur:float,drop,floor_y:float)->void:
	update_rack()
	if transfer_arm!=null:transfer_arm.low_pocket=smoothstep(.17,.40,p)*(1.-smoothstep(.65,.89,p)) if active and (waist_bias or small_grip!=null) else 0.
	if transfer_arm!=null and case_grip!=null:
		transfer_arm.rigid_carry=smoothstep(.36,.48,p)*(1.-smoothstep(.80,.91,p)) if active else 0.
	var parked:=rack
	if not active:
		old.global_transform=seat;fresh.global_transform=parked;fresh.visible=has_reserve;old.show()
		if grip_hint!=Vector3.ZERO:reach(gun.to_global(grip_hint),1.0)
		return
	# One continuous route, with a short stationary contact at the carrier before lifting.
	var start_hand:=gun.to_global(grip_hint) if grip_hint!=Vector3.ZERO else (seat*contact+gun.global_basis*Vector3(.01,.035,.13))
	var detach:=smoothstep(.075,.215,p)
	var in_hand:=seat;in_hand.origin+=Vector3.DOWN*.067*detach+gun.global_basis.x.normalized()*.022*detach
	drop.sample(old,in_hand,p,dur,.225,floor_y)
	var here:=parked*contact;var goal:=seat*contact
	var guide:=start_hand.lerp(in_hand*contact,smoothstep(.015,.12,p))
	if p>=.205:guide=curved(in_hand*contact,here,smoothstep(.205,.43,p),.012)
	var carry:=smoothstep(.47,.84,p)
	var moving:=parked.interpolate_with(seat,carry)
	var mid:=curved(here,goal,carry,.055)
	moving.origin=mid-moving.basis*contact
	if p>=.43:guide=mid
	if case_grip!=null:
		# At seating the articulated fingers follow the outside arc while
		# the rigid carrier turns back into its socket beside the ribbon.
		guide+=moving.basis.z*.080*smoothstep(.75,.785,p)*(1.-smoothstep(.825,.905,p))
	guide=guide.lerp(start_hand,smoothstep(.84,.98,p))
	var actual:=reach(guide,1.0)
	if case_grip!=null:
		var turn:=smoothstep(.465,.535,p)*(1.-smoothstep(.735,.84,p))
		var base_rotation:=moving.basis.orthonormalized()
		var carry_rotation:Basis=case_grip.carry_basis()
		moving.basis=base_rotation.slerp(carry_rotation.orthonormalized(),turn)*Basis.from_scale(moving.basis.get_scale())
		moving.origin=mid-moving.basis*contact
		case_grip.close_digits(smoothstep(.405,.49,p)*(1.-smoothstep(.82,.90,p)),moving*case_grip.bar)
	elif small_grip!=null:
		var grasp:=smoothstep(.43,.52,p)*(1.-smoothstep(.74,.85,p))
		moving.basis=moving.basis.slerp(small_grip.held_basis(),grasp)
		moving.origin=mid-moving.basis*contact
		small_grip.close_digits(smoothstep(.395,.49,p)*(1.-smoothstep(.83,.93,p)))
	else:fingers_close(smoothstep(.39,.48,p)*(1.-smoothstep(.82,.91,p)))
	moving.origin+=(actual-mid)*smoothstep(.45,.52,p)*(1.-smoothstep(.70,.76,p) if case_grip!=null else 1.-smoothstep(.78,.85,p))
	fresh.global_transform=moving;fresh.show()

func present_rounds(active:bool,p:float)->void:
	update_rack()
	if transfer_arm!=null:transfer_arm.low_pocket=smoothstep(.015,.19,p)*(1.-smoothstep(.64,.89,p)) if active and waist_bias else 0.
	if active and not round_was_active and rewind_t>=0.:
		restart_t=0.;restart_pos=rewind_item_now;restart_hand=rewind_hand_now;rewind_t=-1.
	if not active and round_was_active:
		# Interrupted between two commits: return the unspent item from its last
		# visible position. A completed transfer stays consumed.
		if spent_visible==round_prev_spent and round_prev_phase>.30:rewind_t=0.
		restart_t=-1.
	round_was_active=active
	pinch=smoothstep(.03,.22,p)*(1.-smoothstep(.79,.98,p)) if active else 0.
	var source:=socket.global_position+Vector3.UP*.05
	var target:=gun.to_global(packet_target if native_packet else Vector3(0,.017,.016))
	chosen_round=mini(spent_visible,round_props.size()-1)
	if bundle_seat!=null:
		target=bundle_seat.to_global(bundle_center)
		if spent_visible>=2:chosen_round=round_props.size()-1
		# The native reload also contains a second copy that follows the old
		# hand trajectory behind the gun. Hand ownership now has one presenter.
		for src in archive_bundle:
			if not active or p>=.81:src.show()
			elif p>=.24:src.hide()
	var chosen:=chosen_round
	var contact_pos:=source
	for i in round_props.size():
		var prop:=round_props[i];prop.visible=i>=spent_visible and i-spent_visible<reserve_seen and i<round_props.size()-1
		var at:=source+root.global_basis*Vector3(.014*side,(i%2)*.02,(i/2)*.026-.045)
		if staggered_rounds:
			# Two nonintersecting rows. Draw the exposed top row from front to
			# back before using the inward row.
			var step_z:=.032
			at=source+root.global_basis*Vector3(.030 if i<4 else -.003,.013 if i<4 else -.003,.048-(i%4)*step_z)
		if bundle_seat!=null:
			prop.visible=i>=spent_visible and i<2 and i-spent_visible<ceili(float(reserve_seen)/6.)
			at=source+root.global_basis*Vector3(.027,.008,.036-i*.067)
		if i==round_props.size()-1:at=socket.global_position
		prop.global_transform=Transform3D(parked_basis,at)
		if i==chosen:contact_pos=at+parked_basis*round_contact
	if not active:
		if rewind_t>=0.:
			var u:=clampf(rewind_t,0.,1.)
			var point:=root.to_global(round_last_pos).lerp(contact_pos,travel_time(.10,.66,u))
			var home_hand:=gun.to_global(grip_hint)
			var effector:=root.to_global(round_last_hand).lerp(point,smoothstep(0.,.14,u)).lerp(home_hand,travel_time(.67,1.,u))
			pinch=1.-smoothstep(.66,.96,u)
			var item:=round_props[chosen]
			item.global_position=point-parked_basis*round_contact
			rewind_item_now=root.to_local(point);rewind_hand_now=root.to_local(reach(effector,1.))
			rewind_t+=root.get_process_delta_time()/.48
			if rewind_t>=1.:rewind_t=-1.
			return
		reach(gun.to_global(grip_hint),1.0);return
	var home:=gun.to_global(grip_hint)
	var take:=travel_time(.31,.78,p)
	var item_basis:=parked_basis
	if bundle_seat!=null:
		item_basis=parked_basis.slerp(bundle_seat.global_basis.orthonormalized(),take)
		target+=bundle_seat.global_basis*round_contact
	else:target+=parked_basis*round_contact
	var grip:=curved(contact_pos,target,take,.035)
	var guide:=home.lerp(contact_pos,travel_time(0.,.26,p)) if p<.28 else grip
	if p>.79:guide=target.lerp(home,travel_time(.79,1.,p))
	if restart_t>=0.:
		var mix_in:=smoothstep(0.,1.,restart_t)
		grip=root.to_global(restart_pos).lerp(grip,mix_in)
		guide=root.to_global(restart_hand).lerp(guide,mix_in)
		restart_t+=root.get_process_delta_time()/.20
		if restart_t>=1.:restart_t=-1.
	fingers_close(smoothstep(.22,.34,p)*(1.-smoothstep(.72,.83,p)))
	var actual:=reach(guide,1.)
	var prop:=round_props[chosen];prop.global_basis=item_basis;prop.global_position=grip-item_basis*round_contact+(actual-grip)*smoothstep(.28,.38,p)*(1.-smoothstep(.70,.79,p))
	prop.visible=p<.81 and has_reserve
	round_prev_spent=spent_visible;round_prev_phase=p
	round_last_pos=root.to_local(prop.global_position+parked_basis*round_contact);round_last_hand=root.to_local(actual)
