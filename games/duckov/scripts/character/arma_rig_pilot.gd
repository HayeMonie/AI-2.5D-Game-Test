extends Node3D
const RhsShells := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/m4_workbench.tres")
## Opt-in research scene. Runtime GLBs are external so release exports do not acquire third-party motion.
## Paired Arma 3 visual study: RF-01 archive and CUP Weapons AK47.
const DUR := {"M4":2.8, "AK":4.2}
const GAME := {"M4":2.1, "AK":3.0}
const SHOTS := [0.,4.,8.4,14.6,20.,24.6]
const PROFILES := {
	"M4":{"pick":.204,"join":.56,"seat_t":.67},
	"AK":{"seat":Vector3(.0002525,-.022635165,.03689632),"hold":Vector3.ZERO,"pick":.245,"join":.465,"seat_t":.54,"drop":.432}}
var rig:Node3D
var sk:Skeleton3D
var anim:AnimationPlayer
var pivot:=Node3D.new()
var weapons:Dictionary={}
var zone_pairs:Array=[]
var bones:Dictionary={}
var anchors:Dictionary={}
var seen_clips:Dictionary={}
var camera:Camera3D
var labels:Dictionary={}
var now:=0.
var paused:=false
var end_time:float=SHOTS.back()
var ticks:=0
var args:Dictionary={}
var meta:Dictionary
var rf01:Dictionary
var archive_poses:Array=[]
var archive_rests:Array=[]
var archive_seat:=Transform3D.IDENTITY
var archive_label_point:=Vector3.ZERO
var rf01_view_corners:Array[Vector3]=[]
var rf01_frame_margin:=10000.
var display_env:Environment
var pose_walking:=false
var recorded_switch:Array=[]
var role:=""
var live:=false
var received:=0
var peer_ready:=false
var net_phase:=-1.
var ready_ok:=false
var validation:Dictionary={}
var previous_drop:Dictionary={}
var current_key:=""
var floor_step:=.50
var close_angle:=0.
var manual_yaw:=0.
var last_phase:=0.
var last_section:=-1
var id_count:=0
var shot_start_t:=0.
var root_walk:=0.
func _ready()->void:
	for a in OS.get_cmdline_user_args():
		var v:=a.trim_prefix("--").split("=",true,1)
		args[v[0]]=v[1] if v.size()>1 else "1"
	var default_assets:=ProjectSettings.globalize_path("res://assets") if FileAccess.file_exists("res://assets/source.json") else ProjectSettings.globalize_path("res://").path_join("../WarducksAnimationLab/assets").simplify_path()
	var root_path:String=args.get("assets",default_assets)
	var raw:=FileAccess.get_file_as_string(root_path.path_join("source.json"))
	if raw.is_empty():
		_fail("未找到研究资产；通过 -- --assets=目录 指定。");return
	meta=JSON.parse_string(raw)
	var manifest:=root_path.path_join("m4_rf01.json")
	if not FileAccess.file_exists(manifest):_fail("Missing RHS RF-01 provenance manifest");return
	rf01=JSON.parse_string(FileAccess.get_file_as_string(manifest))
	if rf01.get("class","")!="rhs_weap_m4a1_handguard_car" or FileAccess.get_sha256(root_path.path_join("M4.glb"))!=rf01.get("glb_sha256",""):
		_fail("M4.glb does not match the RF-01 archive export");return
	var ak_manifest:=root_path.path_join("ak_cup.json")
	if not FileAccess.file_exists(ak_manifest):_fail("Missing CUP AK47 source manifest");return
	var ak_source:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ak_manifest))
	if ak_source.get("class","")!="CUP_arifle_AK47" or FileAccess.get_sha256(root_path.path_join("AK.glb"))!=ak_source.get("mesh_sha256",""):
		_fail("AK.glb does not match the CUP Weapons AK47 export");return
	var trace_path:=root_path.path_join("weapon_state.json")
	if FileAccess.file_exists(trace_path):
		var trace:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(trace_path))
		recorded_switch=trace.get("samples",[])
	if args.has("movie") and recorded_switch.is_empty():
		_fail("Capture requires an actual Warducks Weapon state trace.");return
	add_child(pivot)
	rig=_load_glb(root_path.path_join("Traveler_OFP2.glb"))
	if rig==null:return
	pivot.add_child(rig)
	sk=rig.find_children("*","Skeleton3D",true,false)[0] as Skeleton3D
	anim=rig.find_children("*","AnimationPlayer",true,false)[0] as AnimationPlayer
	anim.callback_mode_process=AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for n in sk.get_bone_count():bones[String(sk.get_bone_name(n)).to_lower()]=n
	for c in anim.get_animation_list():seen_clips[String(c).to_lower()]=c
	for k:String in ["M4","AK"]:
		var model:=_load_glb(root_path.path_join(k+".glb"))
		if model==null:return
		if k=="M4" and not RhsShells.bind_stock_core(model):_fail("Incomplete M4 display layers");return
		pivot.add_child(model)
		var clip:Node3D=model.find_child("RHS_MAG" if k=="M4" else "MagSource",true,false)
		if clip==null:_fail("No magazine mesh: "+k);return
		var alt:=clip.duplicate() as Node3D
		pivot.add_child(alt)
		clip.reparent(pivot);weapons[k]={"body":model,"old":clip,"new":alt}
		model.visible=false;clip.visible=false;alt.visible=false
		if k=="M4":
			for mesh:MeshInstance3D in model.find_children("*","MeshInstance3D",true,false):
				var rel:=model.global_transform.affine_inverse()*mesh.global_transform
				for n:int in 8:rf01_view_corners.append(rel*mesh.get_aabb().get_endpoint(n))
			_prepare_rf01()
		else:_calibrate(k)
	_zones()
	if args.has("audit"):
		_audit()
		if not bool(validation.ok):_fail("Rig audit failed");return
		if not args.has("net") and not args.has("movie"):
			get_tree().quit();return
	role=String(args.get("net",""))
	if role!="":
		var peer:=ENetMultiplayerPeer.new()
		var port:=int(args.get("port","47265"));var err:=peer.create_server(port,2) if role=="server" else peer.create_client("127.0.0.1",port)
		if err!=OK:_fail("ENet %s"%err);return
		multiplayer.multiplayer_peer=peer
		multiplayer.peer_connected.connect(func(_id:int):peer_ready=true)
	if not args.has("netonly"):
		_stage();_overlay()
	live=true;ready_ok=true;_show_frame(0.)
	print("[rig] ready bones=",bones.size()," clips=",seen_clips.keys()," sources=M4:98 AK:144")
func _fail(message:String)->void:
	push_error(message);set_process(false);get_tree().quit(2)
func _load_glb(path:String)->Node3D:
	var doc:=GLTFDocument.new();var state:=GLTFState.new()
	if doc.append_from_file(path,state)!=OK:_fail("glTF import failed "+path);return null
	return doc.generate_scene(state,240. if path.ends_with("Traveler_OFP2.glb") else 30.) as Node3D
func _pose(k:String,walk:bool,phase:float)->void:
	pose_walking=walk
	var name_:StringName=seen_clips[(k+("_walk" if walk else "_stand")).to_lower()]
	if anim.current_animation!=name_:anim.play(name_)
	anim.seek(clampf(phase,0.,1.)*float(DUR[k]),true)
	sk.force_update_all_bone_transforms()
func _bone(key:String)->Transform3D:
	return sk.global_transform*sk.get_bone_global_pose(int(bones[key]))
func _archive_tr(v:Array)->Transform3D:
	return Transform3D(Basis(Quaternion(v[3],v[4],v[5],v[6]).normalized()),Vector3(v[0],v[1],v[2]))
func _prepare_rf01()->void:
	archive_seat=_archive_tr(rf01.seat)
	var c:Array=rf01.mag_center;archive_label_point=Vector3(c[0],c[1],c[2])
	for i:int in rf01.frames.size():
		_pose("M4",false,meta.M4.phases[i])
		var f:Array=rf01.frames[i]
		archive_poses.append([_archive_tr(f[0]),_archive_tr(f[1]),_archive_tr(f[2])])
		archive_rests.append([_bone("weapon"),_bone("lefthand"),_bone("pelvis")])
func _rf01_props(phase:float,aborted:bool)->void:
	var obj:Dictionary=weapons.M4
	var ph:Array=meta.M4.phases
	var hi:=clampi(ph.bsearch(phase),1,ph.size()-1);var lo:=hi-1
	var w:=clampf(inverse_lerp(float(ph[lo]),float(ph[hi]),phase),0.,1.)
	var bodies:Array=[_bone("weapon"),_bone("lefthand"),_bone("pelvis")]
	var props:Array=[obj.body,obj.old,obj.new]
	for j:int in 3:
		var original:Transform3D=archive_poses[lo][j].interpolate_with(archive_poses[hi][j],w)
		var anchor:=0 if j!=2 or phase>=.55 else (2 if phase<.194 else 1)
		var base:Transform3D=archive_rests[lo][anchor].interpolate_with(archive_rests[hi][anchor],w)
		var correction:Transform3D=bodies[anchor]*base.affine_inverse()
		if j==1 and phase>.184:
			correction=pivot.global_transform
			if pose_walking:
				correction.origin-=Vector3.BACK*((phase-.184)*float(DUR.M4)*.85*1.624455)
		props[j].global_transform=correction*original
	if aborted:
		obj.old.global_transform=obj.body.global_transform*archive_seat
		obj.new.visible=false
func _palm(left:bool)->Transform3D:
	var n:="left" if left else "right"
	var tr:=_bone(n+"hand")
	tr.origin=tr.origin.lerp(_bone(n+"handmiddle1").origin,.68)
	return tr
func _calibrate(k:String)->void:
	_pose(k,false,0)
	var p:Dictionary=PROFILES[k]
	var socket:=Transform3D(Basis.IDENTITY,Vector3(-.0000044,-.0000100,.0000062))
	_pose(k,false,float(p.join))
	var b:=(_bone("weapon")*socket).basis
	var rel:=_palm(true).basis.inverse()*b
	var drop_at:float=p.drop
	_pose(k,false,drop_at)
	var drop:=_bone("weapon")*socket*Transform3D(Basis.IDENTITY,p.seat)
	_pose(k,false,p.pick)
	var h:=_palm(true);var pelvis:=_bone("pelvis")
	var initial:=Transform3D(h.basis*rel,h.origin-h.basis*rel*Vector3(p.hold))
	anchors[k]={"socket":socket,"relative":rel,"drop":drop,"pocket":pelvis.affine_inverse()*initial}
func _zones()->void:
	for pair in [["head","head","neck1",.084],["chest","spine3","spine1",.133],["pelvis","pelvis","spine",.110],["left_arm","leftarm","leftforearm",.052],["right_arm","rightarm","rightforearm",.052],["left_leg","leftupleg","leftleg",.066],["right_leg","rightupleg","rightleg",.066]]:
		var ar:=Area3D.new();ar.name=pair[0];ar.collision_layer=0;ar.collision_mask=0
		var col:=CollisionShape3D.new();var cap:=CapsuleShape3D.new();cap.radius=pair[3];col.shape=cap;ar.add_child(col);add_child(ar)
		zone_pairs.append([ar,pair[1],pair[2],cap])
func _update_zones()->void:
	for z:Array in zone_pairs:
		var a:=_bone(z[1]).origin;var b:=_bone(z[2]).origin
		var d:=a-b
		z[0].global_transform=Transform3D(Basis(Quaternion(Vector3.UP,d.normalized())) if d.length()>.00001 else Basis.IDENTITY,(a+b)*.5)
		z[3].height=maxf(z[3].radius*2,d.length()+z[3].radius*1.1)
func _props(k:String,phase:float,section:int,aborted:bool)->void:
	var p:Dictionary=PROFILES[k];var obj:Dictionary=weapons[k]
	for key:String in weapons:
		var active:=key==k
		for o:Node3D in weapons[key].values():o.visible=active
	if k=="M4":
		_rf01_props(phase,aborted);last_phase=phase;last_section=section;return
	var a:Dictionary=anchors[k]
	var gun:Transform3D=_bone("weapon")*Transform3D(a.socket)
	obj.body.global_transform=gun
	var installed:=gun*Transform3D(Basis.IDENTITY,p.seat)
	var h:=_palm(true);var carried:=Transform3D(h.basis*Basis(a.relative),Vector3.ZERO)
	carried.origin=h.origin-carried.basis*Vector3(p.hold)
	var seated:=float(p.seat_t)
	if aborted:
		obj.old.global_transform=installed;obj.new.visible=false;return
	var pocket:Transform3D=_bone("pelvis")*Transform3D(a.pocket)
	var pickup:float=p.pick
	var incoming:=pocket.interpolate_with(carried,smoothstep(pickup-.045,pickup,phase))
	if phase>float(p.join):incoming=carried.interpolate_with(installed,smoothstep(p.join,seated,phase))
	obj.new.global_transform=incoming;obj.new.visible=phase>pickup-.056
	if phase<float(p.drop):
		obj.old.global_transform=installed
	else:
		if not previous_drop.has(k) or last_section!=section or last_phase>phase:
			previous_drop[k]=installed
		var dt:float=(phase-float(p.drop))*float(DUR[k])
		var release:Transform3D=previous_drop[k]
		release.origin+=Vector3(.15*dt,-.40*dt-3.8*dt*dt,-.08*dt)
		release.basis=release.basis.rotated(Vector3.FORWARD,minf(dt,.48)*1.45)
		obj.old.global_transform=release
		obj.old.visible=release.origin.y>.07 and dt<.65
	last_phase=phase;last_section=section
func _state(t:float)->Dictionary:
	var sec:=0
	while sec<4 and t>=float(SHOTS[sec+1]):sec+=1
	var st:=t-float(SHOTS[sec]);var k:="M4" if sec<2 else "AK"
	var walking:=sec in [1,3]
	var aborted:=false;var phase:=0.;var progress:=0.
	if sec==4:
		if not recorded_switch.is_empty():
			var sample:Dictionary=recorded_switch[clampi(roundi(st*30.),0,recorded_switch.size()-1)]
			k=sample.k;phase=sample.ph;aborted=sample.cancelled
		elif st<1.36:phase=clampf((st-.18)/3.,0,1)
		else:k="M4";aborted=true
	else:
		var length:float=[2.1,2.8,4.8,4.2][sec]
		progress=clampf((st-.49)/length,0.,1.);phase=progress
	return {"sec":sec,"st":st,"k":k,"walk":walking,"aborted":aborted,"ph":phase,"move":progress*float(DUR[k])*.85*1.624455 if walking else 0.}
func _show_frame(t:float)->void:
	var s:=_state(t);var ph:float=s.ph;var sec:int=s.sec;var k:String=s.k
	if sec!=last_section:previous_drop.clear()
	pivot.position=Vector3(0,0,s.move)
	_pose(k,s.walk,ph);_props(k,ph,sec,s.aborted);_update_zones()
	last_section=sec;last_phase=ph;current_key=k
	if labels.is_empty():return
	var center:=pivot.global_position+Vector3(-.12,.95,.25)
	var eye:=Vector3(2.68,.54,1.40)
	var fov:=42.
	match sec:
		1:
			center+=Vector3(-.01,.31,.17);eye=Vector3(1.74,.36,1.16);fov=41.
		2:
			center+=Vector3(.025,.26,.09);eye=Vector3(1.52,.29,.80);fov=39.
		3:
			eye=Vector3(2.66,.57,1.42)
		4:
			center+=Vector3(0,.18,.06);eye=Vector3(2.0,.37,1.03)
	eye=eye.rotated(Vector3.UP,manual_yaw)
	if k=="M4":
		if sec==1:center.y+=.14;fov=43.
		elif sec==0:center.y+=.055
	display_env.background_color=Color("#536a72") if k=="M4" else Color("#253139")
	camera.global_position=center+eye;camera.look_at(center,Vector3.UP);camera.fov=fov
	if k=="M4" and args.has("movie"):
		var sz:=get_viewport().get_visible_rect().size
		for art:Vector3 in rf01_view_corners:
			var pt:=camera.unproject_position(weapons.M4.body.global_transform*art)
			rf01_frame_margin=minf(rf01_frame_margin,minf(minf(pt.x,sz.x-pt.x),minf(pt.y,sz.y-pt.y)))
	labels.title.text=["M4A1   /   站姿换弹","M4A1   /   行进换弹","AK47   /   手部近景","AK47   /   行进换弹","中断验证   /   AK47 → M4A1"][sec]
	labels.step.text="0%d  /  05" % (sec+1)
	labels.line.text=["全身 · 游戏基础时长 2.1 秒","叠加步行 · 原动作时长 2.8 秒","慢放观察 · 两个独立弹匣","全身 · 同一套骨架","切枪取消 · 保留在用弹匣"][sec]
	if k=="M4":labels.line.text="Arma 3  /  RHS RF-01 枪模 · CUP 人物动作"
	elif k=="AK":labels.line.text="Arma 3  /  CUP Weapons 枪模 · CUP 人物动作"
	var state:="持枪" if ph<.01 else ("归位" if ph>.98 else ("备用弹匣随手" if ph>=float(PROFILES[k].pick) and ph<float(PROFILES[k].join) else "换弹中"))
	if s.aborted:state="已取消 · M4A1 待机"
	labels.state.text=state
	labels.time.text="%05.2f s  /  24.60 s"%t
	labels.bar.size.x=290*ph
	for id:String in ["old","new"]:
		var prop:Node3D=weapons[k][id];var marker:Label=labels[id+"_tag"];var lead:Line2D=labels[id+"_lead"]
		var loc:Vector3=prop.global_transform*(archive_label_point if k=="M4" else Vector3(PROFILES[k].hold))
		var active:=sec in [1,2,4] and prop.visible and not camera.is_position_behind(loc)
		if active and k=="M4":active=get_viewport().get_visible_rect().has_point(camera.unproject_position(loc)) and not (id=="old" and ph>.48)
		marker.visible=active;lead.visible=active
		if active:
			var pt:=camera.unproject_position(loc)
			var off:=Vector2(-81,40) if id=="old" else Vector2(56,52)
			var tail:=pt+off
			marker.text=("A · 原匣" if id=="old" else ("B · 已就位" if ph>=float(PROFILES[k].seat_t) else "B · 备用匣"))
			marker.position=Vector2(clampf(tail.x-30,10,1165),clampf(tail.y,12,644))
			lead.points=PackedVector2Array([pt,marker.position+Vector2(28,0)])
func _audit()->void:
	var max_err:=0.;var samples:=0;var worst:Dictionary={}
	var archive_position_error:=0.;var archive_rotation_error:=0.;var archive_checks:=0
	var verdict:=bones.size()==int(meta.rig.native)+int(meta.rig.auxiliary) and bones.has("weapon") and sk.get_bone_name(sk.get_bone_parent(bones.weapon))==&"spine1"
	for k:String in ["M4","AK"]:
		var record:Dictionary=meta[k];var phases:Array=record.phases
		for i in range(0,phases.size(),3):
			_pose(k,false,phases[i])
			for bone:String in ["pelvis","lefthand","righthand","weapon"]:
				var xyz:Array=record.points[i][bone];var dst:=Vector3(xyz[0],xyz[1],xyz[2])
				var error:=_bone(bone).origin.distance_to(dst)
				if error>max_err:
					max_err=error;worst={"clip":k,"phase":phases[i],"bone":bone,"actual":str(_bone(bone).origin),"reference":str(dst)}
				samples+=1
		_pose(k,true,.28);var foot:=_bone("leftfoot").origin;_pose(k,true,.53)
		verdict=verdict and foot.distance_to(_bone("leftfoot").origin)>.08
		_pose(k,true,.99);_props(k,.99,0,false)
		var local_seat:=archive_seat if k=="M4" else Transform3D(Basis.IDENTITY,PROFILES[k].seat)
		var seat:Transform3D=weapons[k].body.global_transform*local_seat
		verdict=verdict and seat.origin.distance_to(weapons[k].new.global_position)<.0005
		if k=="M4":
			for n:int in archive_poses.size():
				var ph:float=phases[n];_pose(k,false,ph);_props(k,ph,0,false)
				var objects:Array=[weapons[k].body,weapons[k].old,weapons[k].new]
				for j:int in 3:
					var expect:Transform3D=archive_poses[n][j];var observed:Transform3D=objects[j].global_transform
					archive_position_error=maxf(archive_position_error,expect.origin.distance_to(observed.origin))
					archive_rotation_error=maxf(archive_rotation_error,expect.basis.get_rotation_quaternion().angle_to(observed.basis.get_rotation_quaternion()))
					archive_checks+=1
			verdict=verdict and archive_checks==294 and archive_position_error<.001 and archive_rotation_error<.0025
		else:verdict=verdict and not weapons[k].old.visible
		_pose(k,false,.36);_props(k,.36,0,false)
		if k!="M4" and .36>float(PROFILES[k].pick) and .36<float(PROFILES[k].join):
			var grip:Vector3=weapons[k].new.global_transform*Vector3(PROFILES[k].hold)
			verdict=verdict and _palm(true).origin.distance_to(grip)<.001
		_props(k,.36,0,true);verdict=verdict and not weapons[k].new.visible and weapons[k].old.visible
		_update_zones()
		for z:Array in zone_pairs:
			var midpoint:=(_bone(z[1]).origin+_bone(z[2]).origin)*.5
			verdict=verdict and z[0].global_position.distance_to(midpoint)<.001
	validation={"ok":verdict and max_err<.003,"source_checks":samples,"max_error_m":max_err,"worst":worst,"bone_count":bones.size(),"hit_zones_visual":zone_pairs.size(),"both_props_seated_and_carried":verdict,"rf01_object_checks":archive_checks,"rf01_max_position_m":archive_position_error,"rf01_max_rotation_rad":archive_rotation_error}
	print("[pilot-audit] ",JSON.stringify(validation));previous_drop.clear();last_section=-1
func _stage()->void:
	var we:=WorldEnvironment.new();var en:=Environment.new()
	display_env=en
	en.background_mode=Environment.BG_COLOR;en.background_color=Color("#253139");en.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	en.ambient_light_color=Color("#dee1e8");en.ambient_light_energy=.67;en.tonemap_mode=Environment.TONE_MAPPER_FILMIC;en.tonemap_white=3.;we.environment=en;add_child(we)
	for spec in [[Vector3(-3.3,6.8,4.),1.13,Color("#fff2df")],[Vector3(2.3,2.9,3.),.43,Color("#dce9ff")],[Vector3(-1.5,3.,-3.5),.62,Color("#edf7ff")]]:
		var li:=DirectionalLight3D.new();add_child(li);li.position=spec[0];li.look_at(Vector3.ZERO);li.light_energy=spec[1];li.light_color=spec[2];li.shadow_enabled=li.light_energy>1.
	var mi:=MeshInstance3D.new();var plane:=PlaneMesh.new();plane.size=Vector2(120,120);mi.mesh=plane;add_child(mi)
	var sh:=Shader.new();sh.code="shader_type spatial; void fragment(){vec2 xyz=UV*240.0;vec2 g=abs(fract(xyz-0.5)-0.5)/max(fwidth(xyz),vec2(0.001));float line=1.0-min(min(g.x,g.y),1.0);ALBEDO=mix(vec3(0.060,0.088,0.102),vec3(0.091,0.132,0.149),line*0.62);ROUGHNESS=0.92;}"
	var mat:=ShaderMaterial.new();mat.shader=sh;mi.material_override=mat
	camera=Camera3D.new();add_child(camera);camera.current=true;camera.near=.04;camera.far=80
func _overlay()->void:
	var can:=CanvasLayer.new();add_child(can);var ui:=Control.new();can.add_child(ui)
	var font:=SystemFont.new();font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Segoe UI"]);font.font_weight=550
	_rect(ui,Vector2(844,26),Vector2(4,99),Color("#a5dfba"))
	_rect(ui,Vector2(848,26),Vector2(406,99),Color("#102126ec"))
	labels.step=_label(ui,Vector2(866,34),14,"",Color("#a5dfba"),font)
	_label(ui,Vector2(941,34),14,"WARDUCKS    /    MOTION LAB",Color("#b9c8c9"),font)
	labels.title=_label(ui,Vector2(865,53),28,"",Color.WHITE,font)
	labels.line=_label(ui,Vector2(866,95),15,"",Color("#d1d9d9"),font)
	_rect(ui,Vector2(26,635),Vector2(333,63),Color("#102126ed"))
	labels.state=_label(ui,Vector2(46,642),16,"",Color.WHITE,font)
	labels.time=_label(ui,Vector2(185,644),13,"",Color("#c3d3d2"),font)
	_rect(ui,Vector2(46,680),Vector2(290,3),Color("#567677"))
	labels.bar=_rect(ui,Vector2(46,680),Vector2(0,3),Color("#a5dfba"))
	_label(ui,Vector2(944,664),15,"GODOT  /  TRAVELER × OFP2",Color("#dce8e7"),font)
	for id:String in ["old","new"]:
		var col:=Color("#ffd9a6") if id=="old" else Color("#adf3ce")
		var wire:=Line2D.new();wire.default_color=Color(col,.80);wire.width=1.5;wire.antialiased=true;ui.add_child(wire)
		var tag:=_label(ui,Vector2.ZERO,14,"",col,font);tag.add_theme_color_override("font_outline_color",Color("#142328"));tag.add_theme_constant_override("outline_size",5)
		labels[id+"_tag"]=tag;labels[id+"_lead"]=wire
func _rect(parent:Control,pos:Vector2,dim:Vector2,c:Color)->ColorRect:
	var r:=ColorRect.new();r.position=pos;r.size=dim;r.color=c;parent.add_child(r);return r
func _label(parent:Control,pos:Vector2,size_:int,txt:String,col:Color,font:Font)->Label:
	var l:=Label.new();l.text=txt;l.position=pos;l.add_theme_color_override("font_color",col);l.add_theme_font_override("font",font);l.add_theme_font_size_override("font_size",size_);parent.add_child(l);return l
@rpc("authority","call_remote","reliable")
func receive_pose(k:String,phase:float,walk:bool,dist:float,section:int,aborted:bool,expected:Vector3,mag_pos:Vector3,mag_visible:bool)->void:
	if role!="client" or not ready_ok:return
	pivot.position=Vector3(0,0,dist)
	_pose(k,walk,phase);_props(k,phase,section,aborted);_update_zones()
	current_key=k;last_phase=phase;last_section=section
	var diff:=_bone("lefthand").origin.distance_to(expected)
	var prop:Node3D=weapons[k].new
	if diff>.006 or prop.visible!=mag_visible or (prop.visible and prop.global_position.distance_to(mag_pos)>.006):_fail("Remote pose discrepancy %s"%diff);return
	received+=1
	if received>=24:
		print("[pilot-net] remote checks=",received," hand_error_m=",diff)
		acknowledge.rpc_id(1)
@rpc("any_peer","call_remote","reliable")
func acknowledge()->void:
	if role=="server" and multiplayer.get_remote_sender_id()>1:
		print("[pilot-net] authority confirmed remote playback");finish_net.rpc();get_tree().create_timer(.4).timeout.connect(func():get_tree().quit())
@rpc("authority","call_remote","reliable")
func finish_net()->void:
	if role=="client":get_tree().quit()
func _process(delta:float)->void:
	if not live:return
	if role!="":
		if role=="server" and peer_ready and ticks<24:
			var t:=float(ticks)/23.*(end_time-.2);_show_frame(t)
			var s:=_state(t);var mag:Node3D=weapons[current_key].new
			receive_pose.rpc(current_key,last_phase,bool(s.walk),float(s.move),int(s.sec),bool(s.aborted),_bone("lefthand").origin,mag.global_position,mag.visible);ticks+=1
		return
	if not paused:
		if args.has("movie"):now=float(ticks)/30.;ticks+=1
		else:now+=delta
		if now>=end_time:
			if args.has("movie"):
				print("[pilot-film] RF-01 bounds margin px: ",rf01_frame_margin)
				if rf01_frame_margin<8.:_fail("RF-01 leaves the safe camera frame");return
				print("[pilot-film] captured ",ticks-1," timeline frames");get_tree().quit();return
			now=fmod(now,end_time)
	_show_frame(now)
func _unhandled_key_input(e:InputEvent)->void:
	if e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_SPACE:paused=not paused
			KEY_LEFT:now=maxf(0.,now-.1);paused=true
			KEY_RIGHT:now=minf(end_time-.01,now+.1);paused=true
			KEY_A:manual_yaw-=.16
			KEY_D:manual_yaw+=.16
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:now=SHOTS[e.keycode-KEY_1];paused=false
