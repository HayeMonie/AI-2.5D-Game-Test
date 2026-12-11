extends "res://games/duckov/scripts/character/m4_hybrid_acceptance.gd"
## The same offline player / workbench used by the optic trial. No simulation parameters
## are changed for the shots: record the selected, actually played engine sound stream.
const Audio := preload("res://games/duckov/scripts/procedural_sfx.gd")
const COUNT:=840
var shots_log:Array=[]
var accepted_samples:Array=[]
var fired_count:=0
var sample_id:=0
var source_mesh

func _ledger()->Dictionary:
	return {"instance":main_id,"qty":inv.backpack.count_of(_item(Gate.SUPPRESSOR)),"links":inv.backpack.count_of(_item(Gate.MUZZLE_LINK)),"equipped":sess.part("M4A1","muzzle"),"link":sess.part("M4A1","muzzle_link"),"actor":art.attachments.silencer.is_visible_in_tree(),"silenced":weapon.is_silenced(),"sound_range":weapon.get_stats().sound_range,"ammo":weapon.get_ammo(),"signals":txn_signals,"parts":Session.Store.serialize_parts(build).duplicate(true)}

func _check_look(on:bool,inspect_panel:bool)->bool:
	var model:MeshInstance3D=art.attachments.silencer
	if not _test(model.get_instance_id()==sample_id and rig.weapon.is_ancestor_of(model),"RHS mesh not on same weapon"):return false
	if not _test(model.is_visible_in_tree()==on and model.mesh==source_mesh and model.transform.is_equal_approx(build.data.workbench_visual.candidate(Gate.SUPPRESSOR).pose),"character muzzle does not match art record"):return false
	if inspect_panel:
		var seen:=0
		for child in panel._preview_model.get_children():
			if child is MeshInstance3D and child.visible and child!=panel._ghost and child.mesh==source_mesh:seen+=1
		if not _test(seen==int(on),"bare preview or doubled muzzle art"):return false
	return _test(weapon.get_build()==build and Tx.find_stack(inv,main_id)==target and weapon.is_silenced()==on,"game audio selection or build identity")

func _edit(id:String,ok:bool,context:String,remove:=false)->void:
	var before:=_ledger();var images:=_visible_bench();var previous:=outcomes.size()
	if remove:
		var selected:Button
		for b in panel._part_box.find_children("*","Button",true,false):
			if b.text=="卸下当前配件":selected=b;break
		if not _test(selected!=null and not selected.disabled,"remove action unavailable"):return
		selected.pressed.emit()
	else:
		var button=panel.find_child("Candidate_"+id,true,false) as Button
		if not _test(button!=null and not button.disabled,"install action unavailable: "+id):return
		button.pressed.emit()
	var after:=_ledger()
	if not _test(outcomes.size()==previous+1 and last_reply.get("ok")==ok and not last_reply.get("pending",false),"wrong UI verdict "+str(last_reply)):return
	if not context.is_empty() and not _test(last_reply.get("reference",{}).get("context")==context and last_reply.get("reference",{}).get("policy_sha256")==Gate.MUZZLE_SHA,"wrong reference context"):return
	if not _test(after.signals-before.signals==int(ok) and after.qty+int(after.equipped==Gate.SUPPRESSOR)==1 and after.links+int(after.link==Gate.MUZZLE_LINK)==1,"stock not conserved"):return
	if not ok and not _test(before==after and images==_visible_bench() and panel._notice.text==last_reply.message,"rejection changed the equipment, inventory or appearance"):return
	if not _check_look(after.equipped==Gate.SUPPRESSOR,true):return
	var port=panel._preview_model.get_node_or_null("HybridMuzzleLink")
	var linked:bool=after.link==Gate.MUZZLE_LINK
	if not _test(art.attachments.muzzle_link.visible==linked and (port!=null)==linked and (not linked or port.mesh==art.attachments.muzzle_link.mesh),"workbench/actor interface display mismatch"):return
	accepted_samples.append({"tick":tick,"item":id,"remove":remove,"ok":ok,"context":context,"before":before,"after":after})

func _game_shot(expected:bool)->void:
	var prior:=fired_count;var before:int=weapon.get_ammo()
	# Exactly one fire event from the player's own Godot Weapon; no targets or damage assertions.
	weapon._fire()
	if not _test(fired_count==prior+1 and weapon.get_ammo()==before-1 and weapon.is_silenced()==expected,"shot did not use expected audio mode"):return
	var stats=weapon.get_stats()
	var key:="%d_%.1f_%.1f_%s"%[stats.get_instance_id(),stats.damage,stats.pellets,"sil" if expected else "raw"]
	var stream=Audio._shots.get(key) as AudioStreamWAV
	var source:AudioStreamPlayer
	for snd:AudioStreamPlayer in Audio._players:
		if is_instance_valid(snd) and snd.stream==stream and snd.playing:source=snd
	if not _test(stream!=null and source!=null,"shot did not reach game audio player"):return
	var name_:="sfx_%02d.wav"%shots_log.size()
	if not _test(stream.save_to_wav(directory.path_join(name_))==OK,"cannot save played stream"):return
	shots_log.append({"tick":tick,"asset":name_,"sha256":FileAccess.get_sha256(directory.path_join(name_)),"silenced":expected,"sound_range":stats.sound_range,"mix_gain_db":source.volume_db,"mix_pitch":source.pitch_scale,"ammo_before":before,"ammo_after":weapon.get_ammo()})

func _open_slot(slot:int,id:String)->void:
	if not panel.visible:
		if not _test(panel.open_data(build.data,inv,target),"cannot reopen real workbench"):return
	_pick(slot,id)

func _show_actor()->void:
	panel.close()
	art.actor("M4A1",0.);rig.spare.visible=false
	_framing()

func _stage_tick()->void:
	match tick:
		0:_show_actor()
		60:_game_shot(false)
		105:_open_slot(Session.WD.SlotType.MUZZLE,Gate.SUPPRESSOR)
		155:_edit(Gate.SUPPRESSOR,false,"default")
		238:_open_slot(Session.WD.SlotType.MUZZLE_LINK,Gate.MUZZLE_LINK)
		278:_edit(Gate.MUZZLE_LINK,true,"")
		327:_open_slot(Session.WD.SlotType.MUZZLE,Gate.SUPPRESSOR)
		368:_edit(Gate.SUPPRESSOR,true,"witnessed")
		443:_show_actor()
		501:_game_shot(true)
		554:_select_remove(Session.WD.SlotType.MUZZLE_LINK)
		578:_edit(Gate.MUZZLE_LINK,false,"default",true)
		635:_select_remove(Session.WD.SlotType.MUZZLE)
		684:_edit(Gate.SUPPRESSOR,true,"",true)
		724:_show_actor()
		774:_game_shot(false)
	if not failed.is_empty():return
	var st:=_ledger()
	if not panel.visible:
		art.actor("M4A1",0.);rig.spare.visible=false
		var center:Vector3=rig.weapon.to_global(Vector3(0,.08,.16))
		var az:=Vector3(3.,.53,1.0).normalized();cam.global_position=center+az*3.3;cam.look_at(center);cam.size=.96;cam.current=true
		if not _check_look(st.equipped==Gate.SUPPRESSOR,false):return
		if st.actor:
			var point:Vector3=art.attachments.silencer.to_global(source_mesh.get_aabb().get_center())
			if not _test(cam.is_position_in_frustum(point) and Rect2(8,4,1424,708).has_point(cam.unproject_position(point)),"equipped muzzle outside camera"):return
	if tick<105:header.text="01  /  原始枪声";detail.text="枪口槽为空。听第 1 声：尚未装备消音器。"
	elif tick<238:header.text="02  /  默认配装下尝试安装";detail.text="背包中有消音器" if tick<155 else panel._notice.text+"  ·  库存和模型均未改变"
	elif tick<327:header.text="03  /  切换游戏配置";detail.text="选择枪口配装接口" if tick<278 else "接口已提交，消音器仍在背包。"
	elif tick<443:header.text="04  /  再次安装同一件";detail.text="再次选择步枪消音器" if tick<368 else "EFT 参考配置通过  ·  消音器已从背包转到枪上"
	elif tick<554:header.text="05  /  角色持枪与消音枪声";detail.text="游戏枪口外观随同一把枪移动。听第 2 声。"
	elif tick<635:header.text="06  /  检查依赖";detail.text="先尝试取下仍被占用的接口" if tick<578 else "接口未被取下，消音器仍在枪上。"
	elif tick<724:header.text="07  /  卸下消音器";detail.text="选择卸下当前配件" if tick<684 else "消音器已退回背包，枪口恢复。"
	else:header.text="08  /  恢复原始枪声";detail.text="听第 3 声：同一把枪，消音音效已关闭。"
	tally.text="消音器   背包 ×%d     枪上 ×%d"%[st.qty,int(st.actor)]

func _select_remove(slot:int)->void:
	if not panel.visible:panel.open_data(build.data,inv,target)
	var opt:OptionButton=panel._slot_option
	for i in opt.item_count:
		if opt.get_item_metadata(i)[0]==slot:
			opt.select(i);opt.item_selected.emit(i);panel._clear_preview();return
	_test(false,"slot not available")

func _film()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):directory=arg.trim_prefix("--out=")
		if arg.begins_with("--tag="):tag=arg.trim_prefix("--tag=")
		if arg=="--check":check_only=true
	if not directory.is_absolute_path() or not tag.is_valid_filename():get_tree().quit(2);return
	await _prepare()
	if not failed.is_empty():get_tree().quit(2);return
	_pack_one(Gate.SUPPRESSOR);_pack_one(Gate.MUZZLE_LINK);txn_signals=0
	if not failed.is_empty():get_tree().quit(2);return
	source_mesh=build.data.workbench_visual.candidate(Gate.SUPPRESSOR).mesh;sample_id=art.attachments.silencer.get_instance_id()
	weapon.fired.connect(func(_stats):fired_count+=1)
	if not _check_look(false,true):get_tree().quit(2);return
	var stream:FileAccess
	if not check_only:
		stream=FileAccess.open(directory.path_join(tag+".mjpeg"),FileAccess.WRITE)
		if not _test(stream!=null,"cannot open movie stream"):get_tree().quit(2);return
	for i in COUNT:
		tick=i;_stage_tick()
		if not failed.is_empty():break
		await get_tree().process_frame
		if not check_only:
			RenderingServer.force_draw(false,1./FPS)
			var img:=vp.get_texture().get_image()
			if not _test(img!=null and img.get_size()==SIZE,"framebuffer disappeared"):break
			stream.store_buffer(img.save_jpg_to_buffer(.95))
	if stream:stream.close()
	var final:=_ledger()
	_test(outcomes.size()==5 and shots_log.size()==3 and final.qty==1 and not final.actor and not final.silenced and accepted_samples[0].before.sound_range==final.sound_range and target.weapon_build_id==main_id,"final control state")
	var payload={"ok":failed.is_empty(),"failure":failed,"checks":checks,"build":main_id,"scene":game.scene_file_path,"role":"offline","source_art":target_artist,"policy_sha256":Gate.MUZZLE_SHA,"frames":COUNT,"fps":FPS,"edits":accepted_samples,"results":outcomes,"shots":shots_log,"final":final}
	var out:=FileAccess.open(directory.path_join(tag+".json"),FileAccess.WRITE)
	if out==null:get_tree().quit(2);return
	out.store_string(JSON.stringify(payload,"\t"));out.close()
	print("[muzzle-accept] ","PASS" if failed.is_empty() else "FAIL"," ops=",outcomes.size()," shots=",shots_log.size()," frames=",COUNT," error=",failed)
	vp.queue_free();await get_tree().process_frame
	get_tree().quit(0 if failed.is_empty() else 2)
