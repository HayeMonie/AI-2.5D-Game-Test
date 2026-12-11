extends RefCounted
const PropDrop := preload("res://games/duckov/scripts/character/field_prop_drop.gd")
var outgoing_drop := PropDrop.new()
## Visible props for the project mesh + original Traveler category clips.
## The two mesh instances only change roles when the weapon actually receives ammo.
var props: Array[MeshInstance3D] = []
var local_seat := Transform3D.IDENTITY
var active := false
var initial_ammo := 0
var shell_only := false
var gun: MeshInstance3D
var hand_contact := Vector3.ZERO

func clear() -> void:
	for m in props:
		if is_instance_valid(m):
			m.hide()
			m.queue_free()
	props.clear()
	gun = null
	active = false
	outgoing_drop.reset()

func configure(model: MeshInstance3D, data, mounted: MeshInstance3D) -> void:
	if not data.field_motion_asset.is_empty():return
	if data.reload_prop == null and not data.loose_shell_reload:return
	gun = model
	shell_only = data.loose_shell_reload
	local_seat = Transform3D(Basis.IDENTITY,data.reload_prop_center)
	var mesh: Mesh = data.reload_prop
	var mat: Material = model.material_override
	if shell_only:
		mesh = _shell_mesh()
		mat = null
	else:
		model.mesh = data.field_without_mag
		if mounted != null and mounted.mesh != null:
			local_seat = model.global_transform.affine_inverse()*mounted.global_transform
			mesh = mounted.mesh
			mat = mounted.material_override
			mounted.hide()
	var box := mesh.get_aabb()
	hand_contact = box.get_center()
	hand_contact.x = box.position.x + box.size.x*.18
	for i in (1 if shell_only else 2):
		var prop := MeshInstance3D.new()
		prop.name="CarriedRound" if shell_only else ("SeatedFeed" if i==0 else "ReserveFeed")
		prop.mesh=mesh;prop.material_override=mat
		model.add_child(prop);prop.transform=local_seat
		prop.visible=not shell_only and i==0
		props.append(prop)

func _shell_mesh()->Mesh:
	var shape:=ArrayMesh.new()
	for i in 2:
		var cylinder:=CylinderMesh.new()
		cylinder.height=.060 if i==0 else .011
		cylinder.top_radius=.012 if i==0 else .013
		cylinder.bottom_radius=cylinder.top_radius
		cylinder.radial_segments=16
		var material:=StandardMaterial3D.new()
		material.albedo_color=Color("#ac4733") if i==0 else Color("#ad9565")
		var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES);st.set_material(material)
		st.append_from(cylinder,0,Transform3D(Basis(Vector3.RIGHT,PI*.5),Vector3(0,0,0 if i==0 else -.035)))
		st.commit(shape)
	return shape

func sample(weapon, sk:Skeleton3D, bones:Array[int], solver, reload_:bool, p:float)->void:
	if props.is_empty() or not is_instance_valid(gun) or bones.size()!=4 or bones.has(-1):return
	if reload_ and not active:
		initial_ammo=weapon.get_ammo()
		outgoing_drop.reset()
	if active and not reload_ and not shell_only and weapon.get_ammo()>initial_ammo:
		var was:=props[0];props[0]=props[1];props[1]=was
	active=reload_
	var seat:=gun.global_transform*local_seat
	if not reload_:
		outgoing_drop.reset()
		props[0].transform=local_seat;props[0].visible=not shell_only
		if not shell_only:props[1].hide()
		return
	var shoulder:Vector3=(sk.global_transform*sk.get_bone_global_pose(bones[0])).origin
	var outside:=shoulder-sk.global_position;outside.y=0.0
	if outside.length_squared()<.001:outside=gun.global_basis.x
	outside=outside.normalized()
	var duration:float=weapon.reload_duration()
	var t:=smoothstep(-.115,0.0,(p-.32)*duration)
	var old:=Transform3D(Basis(gun.global_basis.x.normalized(),-.18*t)*seat.basis,
		seat.origin+Vector3.DOWN*.065*t+outside*.025*t)
	if not shell_only:
		var host:=weapon.owner as Node3D
		var floor_y:float=host.global_position.y if host!=null else sk.global_position.y
		outgoing_drop.sample(props[0],old,p,duration,.32,floor_y)
	var carry:=seat
	var blend:=smoothstep(.43,.84,p)
	carry.origin += (outside*.20 + Vector3.DOWN*.18 - gun.global_basis.z.normalized()*.08)*(1.-blend)
	carry.basis=Basis(gun.global_basis.z.normalized(),.22*(1.-blend))*seat.basis
	var fresh:=props[0] if shell_only else props[1]
	fresh.visible=p>=.16 and (not shell_only or p<.87)
	var palm:Vector3=(sk.global_transform*sk.get_bone_global_pose(bones[3])).origin
	var contact:=carry*hand_contact
	var hand:=contact if shell_only else (old*hand_contact).lerp(contact,smoothstep(.22,.39,p))
	var weight:=smoothstep(.035,.15,p)*(1.-smoothstep(.80,.97,p))
	solver.solve_support_hand(sk,bones[0],bones[1],bones[2],bones[3],palm.lerp(hand,weight))
	sk.force_update_all_bone_transforms()
	var real:Vector3=(sk.global_transform*sk.get_bone_global_pose(bones[3])).origin
	carry.origin+=(real-contact)*smoothstep(.29,.41,p)*(1.-smoothstep(.70,.84,p))
	fresh.global_transform=carry
