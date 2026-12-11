extends Node3D
const RhsShells := preload("res://games/duckov/data/visuals/arma_rig_pilot/m4_bench_art/m4_workbench.tres")
## Isolated third-person art study. All geometry and animation data live in the local research package.
var root_dir:String
var slug:String
var clip:Dictionary
var visual:Dictionary
var rf:Dictionary
var vals:PackedFloat32Array
var grip:Dictionary
var grip_vals:PackedFloat32Array
const GRIP_SHOT:=3.6
const LEAD:=0.66
const REST:=0.76
var names:Array
var ids:Array[int]=[]
var body:=Node3D.new()
var actor:Node3D
var sk:Skeleton3D
var weapon:Node3D
var old:Node3D
var spare:Node3D
var parts:Dictionary={}
var keys:Dictionary={}
var feed_parts:Dictionary={}
var mag_center:=Vector3.ZERO
var attachment:=Transform3D.IDENTITY
var grip_rel:=Basis.IDENTITY
var pocket:=Transform3D.IDENTITY
var drop_stand:=Transform3D.IDENTITY
var drop_walk:=Transform3D.IDENTITY
var native_poses:Array=[]
var native_ref:Array=[]
var secs:Array[float]=[]
var dur:=0.
var frame:=0
var total:=0
var cam:Camera3D
var tags:Dictionary={}
var active_section:=-1
var recording:=false
var capture_rate:=30
var current:=0.
var stats:Dictionary={}
var extents:Array=[]
var eye_targets:Array=[]
var args:Dictionary={}
## Host-owned visual rigs sample the same motion without starting their own film, camera or input loop.
var host_preview:Dictionary={}
var valid:=false
var blocked:=false
var manual_yaw:=0.
var paused:=false
func _ready()->void:
	for a in OS.get_cmdline_user_args():
		var sp:=a.trim_prefix("--").split("=",true,1);args[sp[0]]=sp[1] if sp.size()>1 else "1"
	args.merge(host_preview,true)
	var fallback:=ProjectSettings.globalize_path("res://").path_join("../WarducksAnimationLab/collection/items").simplify_path()
	for candidate:String in [ProjectSettings.globalize_path("res://items"),ProjectSettings.globalize_path("res://").path_join("../items").simplify_path()]:
		if FileAccess.file_exists(candidate.path_join("AK47/clip.json")):fallback=candidate;break
	root_dir=String(args.get("assets",fallback)).simplify_path()
	slug=args.get("gun","AK47");var dir:=root_dir.path_join(slug)
	clip=_read(dir+"/clip.json");visual=_read(dir+"/visual.json")
	if clip.is_empty() or visual.is_empty():_fail("Missing clip or source mesh");return
	dur=clip.duration;names=clip.bones;vals=FileAccess.get_file_as_bytes(dir+"/motion.bin").to_float32_array()
	if vals.size()!=2*clip.phase.size()*names.size()*7:_fail("Invalid bone sample count");return
	grip=_read(dir+"/grip.json")
	if grip.is_empty():_fail("No sourced grip pose");return
	grip_vals=FileAccess.get_file_as_bytes(dir+"/grip.bin").to_float32_array()
	if grip_vals.size()!=(1+grip.walk_phase.size())*names.size()*7:_fail("Invalid grip sample count");return
	add_child(body)
	var char_path:=root_dir.path_join("../Traveler_OFP2.glb").simplify_path()
	if not FileAccess.file_exists(char_path):char_path=root_dir.path_join("../../assets/Traveler_OFP2.glb").simplify_path()
	actor=_glb(args.get("character",char_path))
	if actor==null:return
	body.add_child(actor);sk=actor.find_children("*","Skeleton3D",true,false)[0]
	var players:=actor.find_children("*","AnimationPlayer",true,false)
	for ap:AnimationPlayer in players:ap.stop();ap.active=false
	for key:String in names:
		var id:=sk.find_bone(key);if id<0:_fail("Missing bone "+key);return
		ids.append(id)
	weapon=_glb(dir+"/prop.glb");if weapon==null:return
	body.add_child(weapon);attachment=_tr(visual.attachment)
	for k:String in visual.parts:
		var node:=weapon.find_child(k,true,false) as Node3D
		if node==null:_fail("Missing group "+k);return
		parts[k]=node;var times:Array=[];var xf:Array=[];var vis:Array=[]
		for key:Dictionary in visual.parts[k]:
			times.append(key.p);xf.append(_tr(key.m));vis.append(key.v)
		keys[k]=[times,xf,vis]
	if String(visual.mag_node)!="":
		old=weapon.find_child(visual.mag_node,true,false)
		if old==null:_fail("No rendered magazine");return
		if visual.kind=="rf01":
			rf=_read(dir+"/m4_rf01.json")
			if FileAccess.get_sha256(dir+"/prop.glb")!=rf.glb_sha256:_fail("Archive M4 mismatch");return
			if not RhsShells.bind_stock_core(weapon):_fail("Incomplete M4 display layers");return
			for i:int in rf.frames.size():
				_pose(false,clip.phase[i],false);var row:Array=rf.frames[i]
				var to_clip := body.global_transform.affine_inverse()
				native_poses.append([_seven(row[0]),_seven(row[1]),_seven(row[2])])
				native_ref.append([to_clip*_bone("weapon"),to_clip*_bone("lefthand"),to_clip*_bone("pelvis")])
		else:mag_center=_v(visual.mag_center)
		for name_:String in visual.get("mag_children",[]):
			var part:=weapon.find_child(name_,true,false) as Node3D
			if part==null:_fail("Missing magazine child "+name_);return
			part.reparent(old)
		spare=old.duplicate() as Node3D;body.add_child(spare);old.reparent(body)
		for name_:String in visual.get("mag_children",[]):
			feed_parts[name_]=[old.find_child(name_,true,false),spare.find_child(name_,true,false)]
		if visual.kind!="rf01":_fit()
	secs.assign([0.,GRIP_SHOT,GRIP_SHOT+dur+LEAD+REST,GRIP_SHOT+dur*2.25+2.*(LEAD+REST),GRIP_SHOT+dur*3.25+3.*(LEAD+REST)])
	total=ceili(secs[4]*30.);recording=args.has("film")
	if not host_preview.is_empty():return
	if not _audit():_fail("Source pose check failed");return
	var audit_dir:String=args.get("audit-dir","")
	if audit_dir!="":
		var f:=FileAccess.open(audit_dir.path_join(slug+".json"),FileAccess.WRITE)
		if f!=null:f.store_string(JSON.stringify(stats));f.close()
	if args.has("audit-only"):get_tree().quit();return
	_stage();_camera_limits();_hud();valid=true;_draw(0.)
func _read(f:String)->Dictionary:
	if not FileAccess.file_exists(f):return {}
	return JSON.parse_string(FileAccess.get_file_as_string(f))
func _fail(s:String)->void:
	blocked=true;push_error(slug+": "+s);get_tree().quit(2)
func _glb(path:String)->Node3D:
	var g:=GLTFDocument.new();var s:=GLTFState.new()
	if g.append_from_file(path,s)!=OK:_fail("Cannot open "+path);return null
	return g.generate_scene(s) as Node3D
func _v(a:Array)->Vector3:return Vector3(a[0],a[1],a[2])
func _tr(v:Array)->Transform3D:
	return Transform3D(Basis(Vector3(v[0],v[4],v[8]),Vector3(v[1],v[5],v[9]),Vector3(v[2],v[6],v[10])),Vector3(v[3],v[7],v[11]))
func _seven(v:Array)->Transform3D:return Transform3D(Basis(Quaternion(v[3],v[4],v[5],v[6]).normalized()),_v(v))
func _bone(key:String)->Transform3D:return sk.global_transform*sk.get_bone_global_pose(sk.find_bone(key))
func _palm()->Transform3D:
	var h:=_bone("lefthand");h.origin=h.origin.lerp(_bone("lefthandmiddle1").origin,.68);return h
func _idx(times:Array,p:float)->int:return clampi(times.bsearch(p,false)-1,0,times.size()-2)
func _lerp(times:Array,n:int,p:float)->float:return clampf((p-float(times[n]))/maxf(.000001,float(times[n+1])-float(times[n])),0,1)
func _pose(walk:bool,p:float,correct:bool=true,walk_phase:float=-100.)->void:
	var times:Array=clip.phase;var n:=_idx(times,p);var mix:=_lerp(times,n,p);var stride:=names.size()*7;var bias:=int(walk)*times.size()*stride
	var weight:=maxf(1.-smoothstep(0.,grip.blend_in_phase,p),smoothstep(1.-float(grip.blend_out_phase),1.,p)) if correct else 0.
	var gi:=0;var gj:=0;var gm:=0.
	if walk and weight>0.:
		var u:=fposmod(walk_phase if walk_phase> -90. else p*dur*.85,1.)
		var gt:Array=grip.walk_phase;var m:=_idx(gt,u);gi=(1+m)*stride;gj=(2+m)*stride;gm=_lerp(gt,m,u)
	for z:int in ids.size():
		var a:=bias+n*stride+z*7;var b:=a+stride
		var pa:=Vector3(vals[a],vals[a+1],vals[a+2]);var pb:=Vector3(vals[b],vals[b+1],vals[b+2])
		var qa:=Quaternion(vals[a+3],vals[a+4],vals[a+5],vals[a+6]).normalized();var qb:=Quaternion(vals[b+3],vals[b+4],vals[b+5],vals[b+6]).normalized()
		var pos:=pa.lerp(pb,mix);var rot:=qa.slerp(qb,mix)
		if weight>0.:
			a=gi+z*7;b=gj+z*7
			pa=Vector3(grip_vals[a],grip_vals[a+1],grip_vals[a+2]);qa=Quaternion(grip_vals[a+3],grip_vals[a+4],grip_vals[a+5],grip_vals[a+6]).normalized()
			if walk:
				pb=Vector3(grip_vals[b],grip_vals[b+1],grip_vals[b+2]);qb=Quaternion(grip_vals[b+3],grip_vals[b+4],grip_vals[b+5],grip_vals[b+6]).normalized()
				pa=pa.lerp(pb,gm);qa=qa.slerp(qb,gm)
			pos=pos.lerp(pa,weight);rot=rot.slerp(qa,weight)
		sk.set_bone_pose_position(ids[z],pos);sk.set_bone_pose_rotation(ids[z],rot)
	sk.force_update_all_bone_transforms()
func _native_part(node:String,p:float)->Transform3D:
	if not keys.has(node):return Transform3D.IDENTITY
	var data:Array=keys[node];var times:Array=data[0];var n:=_idx(times,p);var mix:=_lerp(times,n,p)
	return data[1][n].interpolate_with(data[1][n+1],mix)
func _gun()->Transform3D:return _bone(visual.bone)*attachment
func _seat(p:float)->Transform3D:
	return _gun()*_native_part(visual.mag_node,p)*Transform3D(Basis.IDENTITY,mag_center)
func _fit()->void:
	var h:Dictionary=clip.hold
	_pose(false,h["in"]);grip_rel=_palm().basis.inverse()*_seat(h["in"]).basis
	_pose(false,h.pick);var hand:=_palm();var carry:=Transform3D(hand.basis*grip_rel,hand.origin)
	pocket=_bone("pelvis").affine_inverse()*carry
	_pose(false,h.drop);drop_stand=_seat(h.drop)
	_pose(true,h.drop);drop_walk=_seat(h.drop)
func _rfprops(p:float,walk:bool)->void:
	var i:=_idx(clip.phase,p);var a:=_lerp(clip.phase,i,p)
	var bones:Array=[_bone("weapon"),_bone("lefthand"),_bone("pelvis")];var props:Array=[weapon,old,spare]
	for t:int in 3:
		var original:Transform3D=native_poses[i][t].interpolate_with(native_poses[i+1][t],a)
		var anchor:=0 if t!=2 or p>=.55 else (2 if p<.194 else 1)
		var base:Transform3D=native_ref[i][anchor].interpolate_with(native_ref[i+1][anchor],a)
		var correction:Transform3D=bones[anchor]*base.affine_inverse()
		if t==1 and p>.184:
			correction=body.global_transform
			if walk:
				var parent_frame: Transform3D=body.get_parent_node_3d().global_transform
				correction.origin=parent_frame*(Vector3.BACK*(.184*dur*.85*float(clip.walk_stride)))
		props[t].global_transform=correction*original
func _apply(p:float,walk:bool,correct:bool=true,walk_clock:float=-100.)->void:
	var stride_t:=walk_clock if walk_clock> -90. else p*dur
	body.position=Vector3.BACK*(stride_t*.85*float(clip.walk_stride) if walk else 0.)
	_pose(walk,p,correct,stride_t*.85)
	if visual.kind=="rf01":_rfprops(p,walk);return
	weapon.global_transform=_gun()
	for k:String in parts:
		if k==visual.mag_node or feed_parts.has(k):continue
		var data:Array=keys[k];var n:=clampi(data[0].bsearch(p,false)-1,0,data[0].size()-1)
		parts[k].transform=_native_part(k,p);parts[k].visible=data[2][n]
	if old==null:return
	var h:Dictionary=clip.hold;var seat:=_seat(p);var ph_in:float=h["in"]
	old.visible=true;spare.visible=true
	if p<=float(h.drop):old.global_transform=seat
	else:
		var tr:=drop_walk if walk else drop_stand
		if walk:tr.origin+=Vector3.BACK*(float(h.drop)*dur*.85*float(clip.walk_stride))
		var secs_:float=(p-float(h.drop))*dur
		tr.origin+=Vector3(.13*secs_,-.34*secs_-3.7*secs_*secs_,-.06*secs_);tr.basis=tr.basis.rotated(Vector3.FORWARD,minf(secs_,.5))
		old.global_transform=tr;old.visible=tr.origin.y>.07
	var palm:=_palm();var held:=Transform3D(palm.basis*grip_rel,palm.origin)
	var pocket_pose:=_bone("pelvis")*pocket
	var enter:float=h.pick
	spare.global_transform=pocket_pose.interpolate_with(held,smoothstep(enter-.03,enter,p))
	spare.visible=p>enter-.038
	if p>=ph_in:spare.global_transform=held.interpolate_with(seat,smoothstep(ph_in,h.seat_t,p))
	for nm:String in feed_parts:
		for i:int in 2:
			var prop:Node3D=feed_parts[nm][i]
			var q:=minf(p,h.drop) if i==0 else (p if p>=h.seat_t else 1.)
			var seated:=_native_part(visual.mag_node,q)*Transform3D(Basis.IDENTITY,mag_center)
			prop.transform=seated.affine_inverse()*_native_part(nm,q)
			if keys.has(nm):
				var track:Array=keys[nm];prop.visible=track[2][clampi(track[0].bsearch(q,false)-1,0,track[0].size()-1)]
func _audit()->bool:
	var err:=0.;var src_count:=0;var foot1:=Vector3.ZERO;var span:=0.;var swap_error:=0.
	var end_error:=0.;var ends:=0;var centered:=0.;var core_n:=0;var local_err:=0.
	for i:int in range(0,clip.phase.size(),maxi(1,floori(clip.phase.size()/24.))):
		_apply(clip.phase[i],false,false)
		var n:=0
		for k:String in ["pelvis","righthand","lefthand",String(visual.bone)]:
			err=maxf(err,_bone(k).origin.distance_to(_v(clip.refs[i][n])));n+=1;src_count+=1
		if old!=null and visual.kind!="rf01" and clip.phase[i]>=float(clip.hold.seat_t):swap_error=maxf(swap_error,spare.global_position.distance_to(_seat(clip.phase[i]).origin))
		if clip.phase[i]>grip.blend_in_phase and clip.phase[i]<1.-float(grip.blend_out_phase):
			_apply(clip.phase[i],false,true)
			centered=maxf(centered,_bone("lefthand").origin.distance_to(_v(clip.refs[i][2])));core_n+=1
	for p:float in [0.,1.]:
		_apply(p,false)
		for k:String in grip.reference:
			end_error=maxf(end_error,_bone(k).origin.distance_to(_v(grip.reference[k])));ends+=1
		for k:String in grip.hand_weapon_local:
			var pt:=_bone(String(visual.bone)).affine_inverse()*_bone(k).origin
			local_err=maxf(local_err,pt.distance_to(_v(grip.hand_weapon_local[k])))
		for u:float in [.14,.48,.87]:
			_apply(p,true,true,u)
			for k:String in grip.hand_weapon_local:
				var pt:=_bone(String(visual.bone)).affine_inverse()*_bone(k).origin
				local_err=maxf(local_err,pt.distance_to(_v(grip.hand_weapon_local[k])))
	body.position=Vector3.ZERO
	for i:int in 20:
		_pose(true,i/19.);var foot:=_bone("leftfoot").origin
		if i==0:foot1=foot
		span=maxf(span,foot.distance_to(foot1))
	stats={"slug":slug,"checks":src_count,"max_source_error_m":err,"walk_foot_span_m":span,"replacement_seat_error_m":swap_error,"frames":total,"source_frames":clip.phase.size(),"native_prop_groups":visual.parts.size(),"kind":visual.kind,"model_sha256":clip.model_sha256,"motion_sha256":clip.motion_sha256,"grip_source":grip.source,"grip_kind":grip.kind,"grip_source_sha256":grip.sha256,"grip_endpoint_checks":ends,"grip_endpoint_error_m":end_error,"hand_relative_error_m":local_err,"core_checks":core_n,"core_error_m":centered,"chapters":secs.slice(0,4)}
	print("[collection-audit] ",JSON.stringify(stats));return err<.004 and span>.05 and swap_error<.002 and end_error<.004 and local_err<.004 and core_n>0 and centered<.004
func _stage()->void:
	cam=Camera3D.new()
	var w:=WorldEnvironment.new();var e:=Environment.new();w.environment=e
	e.background_mode=Environment.BG_COLOR;e.background_color=Color("#536b73");e.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR;e.ambient_light_color=Color("#d8e3eb");e.ambient_light_energy=.65;e.tonemap_mode=Environment.TONE_MAPPER_FILMIC;e.tonemap_white=3.;add_child(w)
	for x:Array in [[Vector3(1.4,5.,3.7),1.1,Color("#fff2dc")],[Vector3(-2.,2.,-.8),.72,Color("#dfebff")],[Vector3(2.,3.,-3.),.39,Color.WHITE]]:
		var li:=DirectionalLight3D.new();add_child(li);li.position=x[0];li.look_at(Vector3.ZERO);li.light_energy=x[1];li.light_color=x[2];li.shadow_enabled=float(x[1])>1.
	var floor_mesh:=MeshInstance3D.new();var plane:=PlaneMesh.new();plane.size=Vector2(100,100);floor_mesh.mesh=plane;add_child(floor_mesh)
	var shader:=Shader.new();shader.code="shader_type spatial;void fragment(){vec2 p=UV*200.0; vec2 g=abs(fract(p-.5)-.5)/max(vec2(.001),fwidth(p));float f=1.0-min(1.0,min(g.x,g.y));ALBEDO=mix(vec3(.060,.085,.094),vec3(.112,.145,.15),f*.6);ROUGHNESS=.98;}"
	var mat:=ShaderMaterial.new();mat.shader=shader;floor_mesh.material_override=mat;add_child(cam);cam.current=true;cam.projection=Camera3D.PROJECTION_ORTHOGONAL;cam.near=.025;cam.far=70.
func _camera_limits()->void:
	var meshes:=weapon.find_children("*","MeshInstance3D",true,false)
	for s:int in 3:
		var dir:=Vector3(2.75,.46,1.55).normalized() if s!=1 else Vector3(2.9,.64,.82).normalized()
		var bb:=Basis.looking_at(-dir,Vector3.UP);var mi:=Vector3(1000,1000,1000);var ma:=-mi
		for q:int in 21:
			var p:=q/20.;_apply(p,s==2)
			var pts:Array[Vector3]=[_bone("head").origin+Vector3.UP*.22,_bone("righthand").origin,_bone("lefthand").origin,_bone("pelvis").origin]
			if s!=1:
				pts.append(_bone("leftfoot").origin+Vector3.DOWN*.14);pts.append(_bone("rightfoot").origin+Vector3.DOWN*.14)
			for m:MeshInstance3D in meshes:
				if not m.is_visible_in_tree():continue
				for j:int in 8:pts.append(m.global_transform*m.get_aabb().get_endpoint(j))
			if spare!=null and spare.visible:pts.append(spare.global_position)
			for pt:Vector3 in pts:
				var ref:=bb.inverse()*(pt-body.position);mi=mi.min(ref);ma=ma.max(ref)
		var center:=bb*((ma+mi)*.5);var h:=maxf((ma.y-mi.y)*1.15,(ma.x-mi.x)*.5625*1.20)
		eye_targets.append([center,dir,maxf(h,1.05 if s==1 else 1.85)])
func _hud()->void:
	var c:=CanvasLayer.new();add_child(c);var b:=ColorRect.new();b.position=Vector2(22,22);b.size=Vector2(352,83);b.color=Color("#13272bdd");c.add_child(b)
	var font:=SystemFont.new();font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Segoe UI"])
	for x:Array in [["over",Vector2(38,28),12,"WARDUCKS    /    MOTION ARCHIVE"],["title",Vector2(37,46),25,String(clip.name)],["mode",Vector2(38,80),13,""],["take",Vector2(1001,668),16,""]]:
		var l:=Label.new();l.position=x[1];l.text=x[3];l.add_theme_font_override("font",font);l.add_theme_font_size_override("font_size",x[2]);l.add_theme_color_override("font_color",Color("#b8e3c9") if x[0]=="over" else Color("#f0f4eb"));l.add_theme_color_override("font_outline_color",Color("#1e353b"));l.add_theme_constant_override("outline_size",2);c.add_child(l);tags[x[0]]=l
func _draw(t:float)->void:
	var s:=3 if t>=secs[3] else (2 if t>=secs[2] else (1 if t>=secs[1] else 0));active_section=s
	var play_t:=t-float(secs[s])-LEAD
	var phase:=clampf(play_t/(dur*(1.25 if s==2 else 1.)),0.,1.)
	var cap:String
	if s==0:
		var v:=clampi(floori(t/(GRIP_SHOT/3.)),0,2)
		_apply(1. if v==2 else 0.,false)
		var lp:=_palm().origin;var rp:=_bone("righthand").origin.lerp(_bone("righthandmiddle1").origin,.68)
		var center:Vector3=(lp+rp)*.5+Vector3.UP*.035
		var f:=_gun().basis.z.normalized() if visual.bone=="weapon" else Vector3.BACK
		f.y=0.;f=f.normalized();var side:=Vector3.UP.cross(f).normalized()
		var dir:Vector3=(side*(-2.4 if v==1 else 2.4)+f*1.15+Vector3.UP*.70).normalized().rotated(Vector3.UP,manual_yaw)
		cam.global_position=center+dir*3.;cam.look_at(center);cam.size=clampf(.53+.45*lp.distance_to(rp),.53,.79)
		cap=["握持 · 换弹前 / 左侧","握持 · 换弹前 / 右侧","握持 · 回位后 / 左侧"][v]
		tags.take.text="01 / 04     ·     GRIP"
	else:
		_apply(phase,s==3,true,play_t)
		var a:Array=eye_targets[s-1];var center:Vector3=a[0]+body.position;var dir:Vector3=a[1].rotated(Vector3.UP,manual_yaw)
		cam.global_position=center+dir*4.;cam.look_at(center);cam.size=a[2]
		cap=["站姿全身","手部与道具 · 0.8×","行进换弹"][s-1]
		tags.take.text="0%d / 04     ·     %03d %%"%[s+1,roundi(phase*100)]
	tags.mode.text=String(clip.category)+"    /    "+cap
func _process(dt:float)->void:
	if not valid or blocked:return
	if recording:current=frame/30.;frame+=1
	elif not paused:current+=dt
	if current>=secs[4]:
		if recording:print("[collection-film] ",slug," ",frame-1," frames");get_tree().quit();return
		current=fmod(current,secs[4])
	_draw(current)
func _unhandled_key_input(ev:InputEvent)->void:
	if not host_preview.is_empty():return
	if ev is InputEventKey and ev.pressed and not ev.echo:
		match ev.keycode:
			KEY_SPACE:paused=not paused
			KEY_A:manual_yaw-=.15
			KEY_D:manual_yaw+=.15
			KEY_LEFT:current=maxf(0.,current-.1);paused=true
			KEY_RIGHT:current=minf(secs[4]-.03,current+.1);paused=true
			KEY_1,KEY_2,KEY_3,KEY_4:current=secs[ev.keycode-KEY_1];paused=false

