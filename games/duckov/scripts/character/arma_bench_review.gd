extends Node3D
## Optional offline acceptance scene; hands/props are sampled from Warducks' Arma collection.
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const Art := preload("res://games/duckov/scripts/character/arma_bench_visual.gd")
const TIMES:=[0.,2.,4.8,7.6,10.3,13.3,15.7,18.3,22.4,25.3,28.2,31.1,34.7,37.6,40.3,42.6,48.4]
const FINISH:=52.4
const EVENTS:=["initial","m4_before","m4_optic","duplicate","m4_foregrip","m4_short","m4_hold","m4_reload","m4_reject","remove","no_mount","ak_optic","ak_reject","ak_drum","ak_hold","ak_reload","summary"]
var sess=Session.new()
var art=Art.new()
var scene_clock:=0.
var tick:=0
var step:=-1
var opts:Dictionary={}
var mode:="bench"
var owner_gun:="M4A1"
var title:="";var subtitle:="";var receipt:="";var badge:=""
var recording:=false
var checking:=false
var stopped:=false
var auto_run:=true
var ui:Control;var camera:Camera3D
var labels:Dictionary={};var pins:Array=[]
var mag_tags:Array=[]
var header_nodes:Array=[]
var stock:Dictionary={}
var live_reload:Dictionary={};var reloads:Array=[];var probes:Dictionary={}
var ledger_ref:=0
var look_yaw:=0.
var fail_message:=""
func _ready()->void:
	for s in OS.get_cmdline_user_args():
		var v:=s.trim_prefix("--").split("=",true,1);opts[v[0]]=v[1] if v.size()>1 else "1"
	recording=opts.has("capture");checking=opts.has("check");auto_run=not opts.has("manual")
	var lab:=ProjectSettings.globalize_path("res://").path_join("../WarducksAnimationLab").simplify_path()
	if not sess.setup(self):_fail("事务台初始化失败："+sess.failed);return
	if not art.setup(self,sess,opts.get("items",lab.path_join("collection/items")),opts.get("bench-assets",lab.path_join("armory_validation/assets"))):_fail("外观导入失败："+art.failed);return
	for k:String in ["M4A1","AK47"]:
		art.actor(k,0.);var r=art.rigs[k]
		stock[k]=[art.hand(k),art.right(k),(r._palm().origin+r._bone("righthand").origin)*.5+Vector3.UP*.017]
	ledger_ref=art.aim.get_instance_id()
	if not checking:_stage();_hud()
	if checking:
		while tick<ceili(FINISH*30.) and not stopped:_advance()
		if not stopped:_end()
	else:
		_event(0);_render()
		if not auto_run:subtitle="手动复核：使用下方操作按钮"
func _fail(reason:String)->void:
	if stopped:return
	fail_message=reason;stopped=true;push_error("[bench-fail] "+reason);_report(false);get_tree().quit(2)
func _test(ok:bool,what:String)->void:
	if not ok:_fail(what)
func _report(success:bool)->void:
	var path:String=opts.get("report","")
	if path.is_empty():return
	var payload:Dictionary={"ok":success,"failure":fail_message,"shared_optic_object":str(ledger_ref),"receipts":sess.receipts,"reloads":reloads,"checks":probes}
	var f:=FileAccess.open(path,FileAccess.WRITE);if f:f.store_string(JSON.stringify(payload,"\t"));f.close()
func _event(index:int)->void:
	if stopped:return
	step=index;var event:String=EVENTS[index];var tx:Dictionary={};mode="bench";badge="配装台";receipt="";owner_gun="M4A1"
	match event:
		"initial":
			title="双枪初始状态";subtitle="同一背包 · 一件共享红点";receipt="两把枪均保留各自的标准弹匣"
		"m4_before":
			title="M4 原厂握持";subtitle="原护木与标准弹匣";badge="持握基准";mode="hold";receipt="原护木 · 原手型，稍后在同机位复核改装结果"
		"m4_optic":
			title="红点装上 M4A1";subtitle="共享件 01  /  背包 → M4A1"
			tx=sess.mount("M4A1","optic",Session.DOT,true,event)
		"duplicate":
			owner_gun="AK47";title="同一件红点不能装两次";subtitle="M4 尚未卸下 · AK 提交支座 + 红点"
			tx=sess.preset("AK47",{"optic_mount":Session.BRIDGE,"optic":Session.DOT},event,false)
			_test("背包缺少" in str(tx.message) and sess.count(Session.BRIDGE)==1 and sess.part("AK47","optic_mount")=="","缺库存的整套操作没有回滚")
		"m4_foregrip":
			title="切换 M4 前端配置";subtitle="同一笔预设事务 · 护木与斜握把一起装入"
			tx=sess.preset("M4A1",{"handguard":Session.GUARD,"foregrip":Session.SUPPORT},event)
		"m4_short":
			title="M4 换用短弹匣";subtitle="装上专用 20 发弹匣 · 原匣退回背包"
			tx=sess.mount("M4A1","magazine","mag_ar_20",true,event)
		"m4_hold":
			title="M4 改装后握持";subtitle="当前前握把驱动对应的 RHS 手型";badge="持握复核";mode="hold";receipt="校对左手接触位置，主手保持原姿势"
		"m4_reload","ak_reload":
			owner_gun="M4A1" if event=="m4_reload" else "AK47";mode="reload";badge="换弹实机"
			title=owner_gun+" 改装后换弹";subtitle="两个道具实例均读取当前弹匣外观"
			art.begin_cycle(owner_gun);live_reload=sess.start(owner_gun);live_reload["held_samples"]=0;live_reload["held_error_m"]=0.;live_reload["two_visible_samples"]=0
			_test(live_reload.began,"正式武器未启动换弹 "+owner_gun)
		"m4_reject":
			title="M4 拒绝 AK 弹鼓";subtitle="弹鼓确实在背包中 · 尝试跨枪装入"
			_test(sess.count("mag_ak_drum")==1,"被拒物品并不在背包")
			tx=sess.mount("M4A1","magazine","mag_ak_drum",false,event)
		"remove":
			title="从 M4 卸下同一件红点";subtitle="共享件 01  /  M4A1 → 背包"
			tx=sess.edit("M4A1",{"op":"remove","node":"optic"},true,event)
		"no_mount":
			owner_gun="AK47";title="AK 缺少支座";subtitle="共享红点仍在背包 · 不允许悬空安装"
			tx=sess.mount("AK47","optic",Session.DOT,false,event)
		"ak_optic":
			owner_gun="AK47";title="同一件红点移装到 AK";subtitle="一键连装 · CUP 支座与共享红点"
			tx=sess.preset("AK47",{"optic_mount":Session.BRIDGE,"optic":Session.DOT},event)
		"ak_reject":
			owner_gun="AK47";title="AK 拒绝 M4 标准弹匣";subtitle="选择 M4 刚退回背包的标准弹匣"
			_test(sess.count("mag_ar_30")==1,"被拒物品并不在背包")
			tx=sess.mount("AK47","magazine","mag_ar_30",false,event)
		"ak_drum":
			owner_gun="AK47";title="AK 换用专用弹鼓";subtitle="标准弯匣退回背包 · 当前容量读取自构建"
			tx=sess.mount("AK47","magazine","mag_ak_drum",true,event)
		"ak_hold":
			owner_gun="AK47";title="AK 改装后握持";subtitle="前端未换，CUP 原握姿应保持一致";badge="持握复核";mode="hold"
		"summary":
			title="双枪验证结果";subtitle="共享瞄具只有一件 · 专用弹匣双向隔离";badge="验收";receipt="查看最终外观与背包归属"
	if stopped:return
	if not tx.is_empty():
		badge="已提交" if bool(tx.ok) else "已拒绝"
		receipt="库存与枪实例已提交" if bool(tx.ok) else ("未扣件、未改装  /  "+str(tx.message))
		art.sync()
	_test(sess.failed.is_empty(),sess.failed)
	for k:String in ["M4A1","AK47"]:_test(art.geometry_ok(k),"构建与外观不一致 "+k)
	if event=="m4_optic" or event=="ak_optic":
		_test(art.aim.get_instance_id()==ledger_ref and art.aim.get_parent()==art.rigs[owner_gun].weapon,"红点身份或宿主不一致")
	if event=="m4_hold" or event=="ak_hold":
		art.actor(owner_gun,0.);var delta:float=art.hand(owner_gun).distance_to(stock[owner_gun][0])
		var rdelta:float=art.right(owner_gun).distance_to(stock[owner_gun][1])
		var r=art.rigs[owner_gun];var rel=r._bone("weapon").affine_inverse()*r._bone("lefthand").origin
		var ref:Array=art.cfg.grip.afg.lefthand if event=="m4_hold" else r.grip.hand_weapon_local.lefthand
		var err:float=rel.distance_to(Vector3(ref[0],ref[1],ref[2]))
		probes[event]={"left_change_m":delta,"right_change_m":rdelta,"source_wrist_error_m":err}
		_test(err<.002 and rdelta<.002 and (delta>.015 if event=="m4_hold" else delta<.002),"手型未按配置切换")
	if event=="summary":_test(reloads.size()==2 and sess.count(Session.DOT)==0 and sess.part("AK47","optic")==Session.DOT and sess.part("M4A1","optic")=="","最终状态未闭环")
func _sample()->void:
	if mode=="bench":art.bench();return
	if mode=="hold":
		art.actor(owner_gun,0.)
		art.rigs[owner_gun].spare.visible=false
		return
	var r=art.rigs[owner_gun]
	var active:bool=sess.w.is_reloading();var phase:float=sess.w.reload_progress() if active else 1.
	art.actor(owner_gun,phase)
	if live_reload.is_empty():return
	if active:
		if r.old.is_visible_in_tree() and r.spare.is_visible_in_tree():live_reload.two_visible_samples+=1
		if phase>.30 and phase<.41:
			live_reload.held_samples+=1;live_reload.held_error_m=maxf(live_reload.held_error_m,art.grip_contact(owner_gun))
	else:
		var now:int=sess.w.get_ammo();var reserve:int=sess.w.get_reserve()
		var err:float=art.seat_error(owner_gun,1.)
		var delta:int=now-int(live_reload.ammo_before)
		var ref:Array=art.cfg.grip.afg.lefthand if owner_gun=="M4A1" else r.grip.hand_weapon_local.lefthand
		var return_error:float=art.hand(owner_gun).distance_to(Vector3(ref[0],ref[1],ref[2]))
		live_reload.merge({"ammo_after":now,"reserve_after":reserve,"seat_error_m":err,"visible_mag_id":art.bound_mag[owner_gun],"old_carrier":str(r.old.get_instance_id()),"installed_carrier":str(r.spare.get_instance_id()),"return_wrist_error_m":return_error})
		var cap:=20 if owner_gun=="M4A1" else 75
		_test(now==cap and now==live_reload.capacity and delta>0 and delta==int(live_reload.reserve_before)-reserve,"备弹账本或改装容量错误："+str(live_reload))
		_test(live_reload.held_samples>=3 and live_reload.two_visible_samples>=1 and live_reload.held_error_m<.003 and err<.002 and return_error<.002 and r.spare.is_visible_in_tree(),"弹匣随手、入位或握姿回位未通过："+str(live_reload))
		art.committed[owner_gun]=true;reloads.append(live_reload.duplicate(true));live_reload={}
func _advance()->void:
	if stopped:return
	var t:=tick/30.;scene_clock=t
	var n:=0;while n+1<TIMES.size() and t>=float(TIMES[n+1]):n+=1
	if n!=step:_event(n)
	if stopped:return
	if mode=="reload" and sess.w.is_reloading():sess.w.update(1./30.,false,false)
	_sample()
	if not checking:_render()
	tick+=1
func _end()->void:
	if stopped:return
	_test(reloads.size()==2 and sess.receipts.size()==10,"事务或换弹覆盖不完整")
	if stopped:return
	_report(true);print("[arma-bench] PASS receipts=",sess.receipts.size()," reloads=",reloads.size()," frames=",tick)
	stopped=true;get_tree().quit()
func _process(dt:float)->void:
	if stopped or checking or art.rigs.is_empty():return
	if auto_run:
		if tick>=ceili(FINISH*30.):_end();return
		_advance()
	else:
		if mode=="reload" and sess.w.is_reloading():sess.w.update(dt,false,false)
		_sample();_render()
func _stage()->void:
	var world:=WorldEnvironment.new();var env:=Environment.new();world.environment=env;add_child(world)
	env.background_mode=Environment.BG_COLOR;env.background_color=Color("#50676c");env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR;env.ambient_light_color=Color("#e3ebed");env.ambient_light_energy=.9;env.tonemap_mode=Environment.TONE_MAPPER_FILMIC;env.tonemap_white=3.
	for spec:Array in [[Vector3(2.5,5,3),1.20,Color("#fff2de")],[Vector3(-2,3,-2),.88,Color("#e3f2ff")],[Vector3(3,2,-3),.5,Color.WHITE]]:
		var light:=DirectionalLight3D.new();add_child(light);light.position=spec[0];light.look_at(Vector3.ZERO);light.light_energy=spec[1];light.light_color=spec[2];light.shadow_enabled=spec[1]>1.
	var floor_mesh:=MeshInstance3D.new();var plane:=PlaneMesh.new();plane.size=Vector2(120,120);floor_mesh.mesh=plane;add_child(floor_mesh)
	var s:=Shader.new();s.code="shader_type spatial;void fragment(){vec2 p=UV*240.;vec2 g=abs(fract(p-.5)-.5)/max(fwidth(p),vec2(.001)); float l=1.-min(1.,min(g.x,g.y));ALBEDO=mix(vec3(.070,.100,.112),vec3(.13,.16,.17),.6*l);ROUGHNESS=.92;}"
	var m:=ShaderMaterial.new();m.shader=s;floor_mesh.material_override=m
	camera=Camera3D.new();camera.projection=Camera3D.PROJECTION_ORTHOGONAL;add_child(camera);camera.current=true
func _block(p:Vector2,d:Vector2,color:Color)->ColorRect:
	var b:=ColorRect.new();b.position=p;b.size=d;b.color=color;ui.add_child(b);return b
var font:=SystemFont.new()
func _lbl(id:String,pos:Vector2,sz:int,col:Color=Color.WHITE)->Label:
	var l:=Label.new();l.position=pos;l.add_theme_font_override("font",font);l.add_theme_font_size_override("font_size",sz);l.add_theme_color_override("font_color",col);ui.add_child(l);labels[id]=l;return l
func _hud()->void:
	var layer:=CanvasLayer.new();add_child(layer);ui=Control.new();layer.add_child(ui)
	font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Segoe UI"])
	var mint:=Color("#abdfc0");var grey:=Color("#c2d1cf")
	header_nodes.append(_block(Vector2(24,23),Vector2(565,89),Color("#132529ed")));header_nodes.append(_block(Vector2(24,23),Vector2(4,89),mint))
	_lbl("micro",Vector2(44,30),13,mint).text="WARDUCKS     /     GUNSMITH LAB     /     实机验收"
	_lbl("title",Vector2(42,47),26);_lbl("sub",Vector2(44,84),15,grey)
	header_nodes.append_array([labels.micro,labels.title,labels.sub])
	_block(Vector2(948,23),Vector2(308,532),Color("#112126f2"))
	_lbl("panel",Vector2(971,41),18,mint).text="共享库存  /  01"
	for i:int in 3:
		var x:=974.+i*94.
		_lbl("col"+str(i),Vector2(x,77),14,grey).text=["M4A1","AK47","背包"][i]
		_lbl("qty"+str(i),Vector2(x+3,99),29)
	_block(Vector2(971,153),Vector2(260,1),Color("#516968"))
	_lbl("m4head",Vector2(971,169),17,mint).text="01   RHS M4A1"
	_lbl("m4parts",Vector2(971,203),16)
	_lbl("akhead",Vector2(971,300),17,mint).text="02   CUP AK47"
	_lbl("akparts",Vector2(971,334),16)
	_block(Vector2(971,418),Vector2(260,1),Color("#516968"))
	_lbl("ledger",Vector2(971,437),15,grey);_lbl("counter",Vector2(971,491),15,mint)
	_block(Vector2(24,626),Vector2(1232,68),Color("#122429ee"));_lbl("badge",Vector2(44,641),20,mint);_lbl("status",Vector2(184,643),18)
	for name_ in ["M4A1","AK47"]:pins.append(_lbl("pin"+name_,Vector2.ZERO,15,Color("#d6eddf")))
	for i:int in 2:
		var col:=Color("#ffdbab") if i==0 else mint
		var wire:=Line2D.new();wire.width=1.7;wire.antialiased=true;wire.default_color=col;ui.add_child(wire)
		var tag:=_lbl("mag"+str(i),Vector2.ZERO,15,col)
		tag.add_theme_color_override("font_outline_color",Color("#14252b"));tag.add_theme_constant_override("outline_size",5)
		mag_tags.append([tag,wire])
	if not recording and not auto_run:
		var b:=Button.new();b.position=Vector2(972,568);b.size=Vector2(262,41);b.text="执行下一步改装 / 验收";ui.add_child(b)
		b.pressed.connect(_manual_step)
func _manual_step()->void:
	if stopped or not live_reload.is_empty():return
	if step+1<EVENTS.size():_event(step+1)
func _render()->void:
	var logical:=get_viewport().get_visible_rect().size;ui.scale=logical/Vector2(1280,720)
	var center:Vector3;var dir:Vector3;var size_:float
	if mode=="bench":
		art.bench();center=Vector3(0.,1.07,.13);dir=Vector3(3.,.50,1.05).normalized();size_=1.07
	else:
		var r=art.rigs[owner_gun]
		if mode=="hold":
			center=stock[owner_gun][2];dir=Vector3(-2.55,.60,1.45).normalized();size_=.83
		else:center=r.body.position+Vector3(-.11,1.33,.34);dir=Vector3(2.6,.48,1.25).normalized();size_=1.55
	dir=dir.rotated(Vector3.UP,look_yaw);center+=Basis.looking_at(-dir,Vector3.UP).x*size_*(.265 if mode=="bench" else .205)
	camera.position=center+dir*4.2;camera.look_at(center);camera.size=size_
	labels.title.text=title;labels.sub.text=subtitle;labels.badge.text=badge
	for node:Control in header_nodes:node.visible=mode=="bench"
	labels.panel.text="共享库存  /  01" if mode=="bench" else title
	var m:bool=sess.part("M4A1","optic")==Session.DOT;var a:bool=sess.part("AK47","optic")==Session.DOT
	for i:int in 3:labels["qty"+str(i)].text=str([int(m),int(a),sess.count(Session.DOT)][i])
	labels.m4parts.text=("共享红点" if m else "原厂提把")+"　·　"+("短匣 20" if sess.part("M4A1","magazine")=="mag_ar_20" else "标准匣 30")+"\n"+("导轨护木 + AFG" if sess.part("M4A1","foregrip")==Session.SUPPORT else "原厂护木 / 原握姿")
	labels.akparts.text=("共享红点" if a else "未装瞄具")+"　·　"+("弹鼓 75" if sess.part("AK47","magazine")=="mag_ak_drum" else "弯匣 30")+"\n"+("CUP 支座已装" if sess.part("AK47","optic_mount")==Session.BRIDGE else "无支座")
	labels.ledger.text="背包  ·  M4 短匣 ×%d\n背包  ·  AK 弹鼓 ×%d"%[sess.count("mag_ar_20"),sess.count("mag_ak_drum")]
	labels.counter.text="事务 %02d   /   完成换弹 %d"%[sess.receipts.size(),reloads.size()]
	labels.status.text=receipt;labels.badge.modulate=Color("#ffd694") if badge=="已拒绝" else Color.WHITE
	if mode=="reload":
		var id_:String="短弹匣" if owner_gun=="M4A1" else "弹鼓"
		labels.status.text="%s   ·   弹量 %d / %d   ·   备弹 %d   ·   %s"%[id_,sess.w.get_ammo(),sess.w.get_magazine_size(),sess.w.get_reserve(),"备用件已就位" if live_reload.is_empty() else ("换弹 %d%%"%roundi(sess.w.reload_progress()*100))]
	for i:int in 2:
		var k:String=["M4A1","AK47"][i];pins[i].visible=mode=="bench"
		if mode=="bench":
			var pt:=camera.unproject_position(Vector3(0,1.38 if i==0 else .98,-.30))/ui.scale
			pins[i].position=pt+Vector2(12,-8);pins[i].text=k
	for i:int in 2:
		var tag:Label=mag_tags[i][0];var wire:Line2D=mag_tags[i][1];var r=art.rigs[owner_gun]
		var prop:Node3D=r.old if i==0 else r.spare
		var mark:Vector3=prop.global_transform*Vector3(art.markers[owner_gun])
		var pt:=camera.unproject_position(mark)/ui.scale
		var show_tag:bool=mode=="reload" and prop.is_visible_in_tree() and Rect2(30,125,875,459).has_point(pt) and (i==1 or sess.w.is_reloading())
		tag.visible=show_tag;wire.visible=show_tag
		if show_tag:
			tag.text="A · 原匣" if i==0 else ("B · 已就位" if live_reload.is_empty() else "B · 备用")
			tag.position=pt+(Vector2(-83,39) if i==0 else Vector2(40,49))
			wire.points=PackedVector2Array([pt,tag.position+Vector2(26,2)])
func _unhandled_key_input(e:InputEvent)->void:
	if e is InputEventKey and e.pressed and not e.echo and not auto_run:
		match e.keycode:
			KEY_SPACE:_manual_step()
			KEY_A:look_yaw-=.14
			KEY_D:look_yaw+=.14

