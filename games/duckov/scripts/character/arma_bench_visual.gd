extends RefCounted
## Binds the isolated gunsmith transaction's committed IDs to the archived art. The optic has ONE scene instance.
const Rig := preload("res://games/duckov/scripts/character/arma_reload_collection.gd")
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const RhsAppearance := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/m4_workbench.tres")
var rigs:Dictionary={}
var attachments:Dictionary={}
var models:Dictionary={}
var stock_mesh:Dictionary={}
var carriers:Dictionary={}
var bound_mag:Dictionary={}
var committed:Dictionary={}
var stock_hand:PackedFloat32Array
var afg_hand:PackedFloat32Array
var aim:Node3D
var cfg:Dictionary
var session
var bench_folder:String
var markers:Dictionary={}
var failed:=""
func _error(s:String)->bool:failed=s;return false
func _t(a:Array)->Transform3D:
	return Transform3D(Basis(Vector3(a[0],a[4],a[8]),Vector3(a[1],a[5],a[9]),Vector3(a[2],a[6],a[10])),Vector3(a[3],a[7],a[11]))
func _mesh(f:String):
	var doc:=GLTFDocument.new();var state:=GLTFState.new()
	if doc.append_from_file(bench_folder.path_join(f+".glb"),state)!=OK:return null
	var node:=doc.generate_scene(state) as Node3D
	var meshes:=node.find_children("*","MeshInstance3D",true,false)
	var out:Mesh=node.mesh if node is MeshInstance3D else (meshes[0].mesh if meshes.size()==1 else null)
	node.free();return out
func _instance(m:Mesh,parent:Node3D,n:String)->MeshInstance3D:
	var out:=MeshInstance3D.new();out.name=n;out.mesh=m;parent.add_child(out);return out
func setup(parent:Node3D,s,items:String,assets:String)->bool:
	session=s;bench_folder=assets;cfg=JSON.parse_string(FileAccess.get_file_as_string(assets.path_join("catalog.json")))
	for id:String in ["scope","afg","m4short","akdrum","ak_rail_diff"]:
		if FileAccess.get_sha256(assets.path_join(id+".glb"))!=str(cfg.sources[id].output_sha256):return _error("外观校验失败 "+id)
		models[id]=_mesh(id)
		if models[id]==null:return _error("不能加载外观 "+id)
	for k:String in ["M4A1","AK47"]:
		var r:=Rig.new();r.name=k
		r.host_preview={"assets":items,"gun":k};parent.add_child(r);rigs[k]=r
		if r.blocked or not (r.old is MeshInstance3D) or not (r.spare is MeshInstance3D):return _error("独立弹匣未接入 "+k)
		stock_mesh[k]=r.old.mesh;carriers[k]=[]
		for node:MeshInstance3D in [r.old,r.spare]:
			var child:=_instance(models.m4short if k=="M4A1" else models.akdrum,node,"InventoryMagazine")
			if k=="AK47":child.transform=_t(cfg.sockets.drum_visual)
			child.visible=false;carriers[k].append(child)
		var sample:MeshInstance3D=carriers[k][0]
		var hint:=Vector3(.012,-.018,-.026) if k=="M4A1" else Vector3(.047,.005,-.021)
		var best:=1e8;var pt:=Vector3.ZERO
		for surf:int in sample.mesh.get_surface_count():
			var arr:Array=sample.mesh.surface_get_arrays(surf)
			for v:Vector3 in arr[Mesh.ARRAY_VERTEX]:
				var vert:Vector3=sample.transform*v;var dist:=hint.distance_squared_to(vert)
				if dist<best:best=dist;pt=vert
		markers[k]=pt
	var m4=rigs.M4A1;stock_hand=m4.grip_vals
	afg_hand=FileAccess.get_file_as_bytes(assets.path_join("m4_afg.bin")).to_float32_array()
	if afg_hand.size()!=stock_hand.size():return _error("替换手型尺寸不一致")
	# Keep the source rig node for animation, but never draw its baked rail cover
	# together with the independent factory shell. Both views use the packaged core.
	var optic_core:Mesh=RhsAppearance.body_mesh_named(true,"m4_plastic_flat")
	if optic_core==null:return _error("RHS 外观缺少独立枪身")
	attachments.m4_plastic_flat=_instance(optic_core,m4.weapon,"m4_plastic_flat")
	attachments.guard=_instance(null,m4.weapon,"EquippedHandguard")
	var silencer: Dictionary = RhsAppearance.candidate("muzzle_ar_sil_1")
	var muzzle_visual := m4.weapon.find_child("RHS_A16",true,false) as MeshInstance3D
	if muzzle_visual==null or silencer.is_empty():return _error("RHS 消音器外观缺失")
	muzzle_visual.mesh=silencer.mesh
	muzzle_visual.transform=silencer.pose
	attachments.silencer=muzzle_visual
	var link_art: Dictionary=RhsAppearance.candidate("muzzle_ref_link")
	attachments.muzzle_link=_instance(link_art.mesh,m4.weapon,"HybridMuzzleLink")
	attachments.muzzle_link.transform=link_art.pose
	var base_art: Dictionary = RhsAppearance.candidate("optic_ref_base")
	attachments.reference_base=_instance(base_art.mesh,m4.weapon,"HybridRefBase")
	attachments.reference_base.transform=base_art.pose
	attachments.afg=_instance(models.afg,m4.weapon,"AFG");attachments.afg.transform=_t(cfg.sockets.m4_grip)
	attachments.bridge=_instance(models.ak_rail_diff,rigs.AK47.weapon,"CUP_RailVariant")
	aim=_instance(models.scope,parent,"SharedSight");sync();return true
func sync()->void:
	var m4=rigs.M4A1;var ak=rigs.AK47
	var optic_m4:bool=session.part("M4A1","optic")==Session.DOT
	var has_reference:bool=session.part("M4A1","optic_mount")=="optic_ref_base"
	var optic_ak:bool=session.part("AK47","optic")==Session.DOT
	var afg:bool=session.part("M4A1","foregrip")==Session.SUPPORT
	m4.weapon.find_child("RHS_RF01",true,false).visible=not (optic_m4 or has_reference)
	attachments.m4_plastic_flat.visible=optic_m4 or has_reference
	attachments.reference_base.visible=has_reference
	attachments.silencer.visible=session.part("M4A1","muzzle")=="muzzle_ar_sil_1"
	attachments.muzzle_link.visible=session.part("M4A1","muzzle_link")=="muzzle_ref_link"
	var equipped: Resource=session.builds.M4A1.get_node_part("handguard")
	var shell: Dictionary=RhsAppearance.handguard_row(equipped)
	m4.weapon.find_child("RHS_A32",true,false).visible=equipped==null
	attachments.guard.visible=equipped!=null and not shell.is_empty()
	attachments.guard.mesh=shell.get("mesh") if attachments.guard.visible else null
	if attachments.guard.visible:attachments.guard.transform=shell.pose
	attachments.afg.visible=afg; m4.grip_vals=afg_hand if afg else stock_hand
	attachments.bridge.visible=session.part("AK47","optic_mount")==Session.BRIDGE
	aim.visible=optic_m4 or optic_ak
	if aim.visible:
		var owner:Node3D=m4.weapon if optic_m4 else ak.weapon
		if aim.get_parent()!=owner:aim.reparent(owner,false)
		aim.transform=_t(cfg.sockets.m4_optic if optic_m4 else cfg.sockets.ak_optic)
	for k:String in ["M4A1","AK47"]:
		var id:String=session.part(k,"magazine")
		var changed:bool=id==("mag_ar_20" if k=="M4A1" else "mag_ak_drum")
		var r=rigs[k];bound_mag[k]=id
		for pair:Array in [[r.old,carriers[k][0]],[r.spare,carriers[k][1]]]:
			pair[0].mesh=null if changed else stock_mesh[k];pair[1].visible=changed
func bench()->void:
	for k:String in ["M4A1","AK47"]:
		var r=rigs[k];r.visible=true;r.actor.visible=false
		r.weapon.global_transform=Transform3D(Basis.IDENTITY,Vector3(0.,1.24 if k=="M4A1" else .84,0.))
		var local:Transform3D=r._seven(r.rf.seat) if k=="M4A1" else Transform3D(Basis.IDENTITY,r.mag_center)
		var newer:bool=bool(committed.get(k,false))
		r.old.visible=not newer;r.spare.visible=newer
		var installed:Node3D=r.spare if newer else r.old
		installed.global_transform=r.weapon.global_transform*local
func begin_cycle(k:String)->void:
	if bool(committed.get(k,false)):
		var r=rigs[k];var was:Node3D=r.old;r.old=r.spare;r.spare=was
		carriers[k]=[carriers[k][1],carriers[k][0]]
	committed[k]=false
func actor(k:String,p:float)->void:
	for key:String in rigs:rigs[key].visible=key==k
	var r=rigs[k];r.actor.visible=true
	if k=="M4A1":r.old.visible=true;r.spare.visible=true
	r._apply(p,false)
	var swapped:bool=carriers[k][1].visible
	if swapped:
		var a:=.204 if k=="M4A1" else float(r.clip.hold.pick)
		var z:=.55 if k=="M4A1" else float(r.clip.hold["in"])
		var weight:=smoothstep(a-.015,a+.027,p)*(1.-smoothstep(z-.023,z+.055,p))
		if weight>0. and r.spare.visible:
			var applied:Transform3D=r.spare.global_transform
			applied.origin+=(r._palm().origin-(applied*Vector3(markers[k])))*weight
			r.spare.global_transform=applied
func seat_error(k:String,pos:float)->float:
	var r=rigs[k];var seat:Transform3D=r.weapon.global_transform*r._seven(r.rf.seat) if k=="M4A1" else r._seat(pos)
	return seat.origin.distance_to(r.spare.global_position)
func grip_contact(k:String)->float:
	var r=rigs[k];return r._palm().origin.distance_to(r.spare.global_transform*Vector3(markers[k]))
func hand(k:String)->Vector3:
	var r=rigs[k];return r._bone("weapon").affine_inverse()*r._bone("lefthand").origin
func right(k:String)->Vector3:
	var r=rigs[k];return r._bone("weapon").affine_inverse()*r._bone("righthand").origin
func geometry_ok(k:String)->bool:
	if k=="M4A1":
		var weapon:Node3D=rigs[k].weapon
		var actor_factory:MeshInstance3D=weapon.find_child("RHS_A32",true,false)
		var guard: Resource=session.builds[k].get_node_part("handguard")
		if actor_factory.visible!=(guard==null) or attachments.guard.visible!=(guard!=null):return false
		if guard!=null and attachments.guard.mesh!=RhsAppearance.handguard_row(guard).get("mesh"):return false
	var r=rigs[k];var alt:bool=carriers[k][0].visible
	if carriers[k][1].visible!=alt or r.old==r.spare:return false
	if (r.old.mesh==null)!=alt or (r.spare.mesh==null)!=alt:return false
	if alt and (carriers[k][0].mesh!=carriers[k][1].mesh or not carriers[k][0].get_parent()==r.old or not carriers[k][1].get_parent()==r.spare):return false
	var sight:bool=session.part(k,"optic")==Session.DOT
	if sight and (not aim.visible or aim.get_parent()!=r.weapon):return false
	if k=="AK47" and sight and not attachments.bridge.visible:return false
	return true

